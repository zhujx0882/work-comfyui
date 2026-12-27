import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers

enum GalleryExport {
    static func safe(_ text:String)->String {
        let bad=CharacterSet(charactersIn:"/:\\?%*|\"<>").union(.newlines)
        return text.components(separatedBy:bad).joined(separator:"-").clean
    }
    static func episodeName(_ book:Drama,_ part:Chapter)->String {
        let name=[book.title,part.name].map{safe($0)}.filter{!$0.isEmpty}.joined(separator:"-")
        return (name.isEmpty ? "智驾AI-成片":name)+".mp4"
    }
    static func shotName(_ book:Drama,_ part:Chapter,_ shot:Int,_ version:Int)->String {
        let base=[book.title,part.name].map{safe($0)}.filter{!$0.isEmpty}.joined(separator:"-")
        return (base.isEmpty ? "智驾AI":base)+"-第\(shot+1)镜-版本\(version+1).mp4"
    }
    @MainActor static func destination(_ name:String)->URL? {
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.mpeg4Movie]
        panel.canCreateDirectories=true
        panel.nameFieldStringValue=name
        panel.title="导出视频"
        panel.prompt="导出"
        return panel.runModal() == .OK ? panel.url:nil
    }
    static func install(_ file:URL,to destination:URL)throws {
        let fm=FileManager.default
        guard file.isFileURL,fm.fileExists(atPath:file.path) else{throw Issue("导出文件不存在或已被移动")}
        if file.standardizedFileURL.path==destination.standardizedFileURL.path {return}
        if fm.fileExists(atPath:destination.path) {try fm.removeItem(at:destination)}
        try fm.copyItem(at:file,to:destination)
    }
}

enum ShotClipExport {
    static func export(_ book:Drama,_ e:Int,_ i:Int,to destination:URL)async throws {
        guard book.parts.indices.contains(e),book.parts[e].shots.indices.contains(i) else{throw Issue("镜头已不存在，请刷新作品库。")}
        let r=book.parts[e].shots[i]
        guard let take=r.media else{throw Issue("第 \(i+1) 镜尚未选中版本")}
        guard r.start>=0,r.end>r.start,r.end<=r.usableFrames else{throw Issue("第 \(i+1) 镜的裁剪范围无效")}
        guard FileManager.default.fileExists(atPath:take.url.path) else{throw Issue("第 \(i+1) 镜所选版本文件缺失")}
        let asset:AVAsset
        if r.guardLocationSound(take) {asset=try await LocationSpeech.protectedAsset(take.url,allowAudience:r.scriptedAudience).0}
        else {asset=AVURLAsset(url:take.url)}
        guard let video=try await asset.loadTracks(withMediaType:.video).first else{throw Issue("所选版本不是可导出的视频")}
        let vr=try await video.load(.timeRange)
        let cut=CMTimeRange(start:CMTimeAdd(vr.start,SeriesMix.time(r.start)),duration:SeriesMix.time(r.frames))
        guard CMTimeRangeGetEnd(cut)<=CMTimeRangeGetEnd(vr) else{throw Issue("第 \(i+1) 镜所选版本时长不足")}
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("gallery-clip-"+UUID().uuidString+".mp4")
        defer{try? FileManager.default.removeItem(at:tmp)}
        var exported=false
        if let session=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetPassthrough) {
            session.timeRange=cut
            do {
                try await session.export(to:tmp,as:.mp4)
                exported=true
            }catch{
                try? FileManager.default.removeItem(at:tmp)
            }
        }
        if !exported {try await encode(asset:asset,cut:cut,to:tmp)}
        try GalleryExport.install(tmp,to:destination)
    }
    private static func encode(asset:AVAsset,cut:CMTimeRange,to url:URL)async throws {
        let composition=AVMutableComposition()
        guard let video=try await asset.loadTracks(withMediaType:.video).first,
              let out=composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw Issue("无法创建片段导出轨道")}
        try out.insertTimeRange(cut,of:video,at:.zero)
        out.preferredTransform=try await video.load(.preferredTransform)
        if let audio=try await asset.loadTracks(withMediaType:.audio).first {
            let ar=try await audio.load(.timeRange)
            let overlap=CMTimeRangeGetIntersection(ar,otherRange:cut)
            if overlap.duration.seconds>0,let outAudio=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) {
                try outAudio.insertTimeRange(overlap,of:audio,at:CMTimeSubtract(overlap.start,cut.start))
            }
        }
        guard let session=AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetHighestQuality) else{throw Issue("无法创建片段导出任务")}
        try await session.export(to:url,as:.mp4)
    }
}

@MainActor extension Director {
    func galleryBook(_ id:UUID)->Drama? {
        if book.id==id {return book}
        return library.first{$0.id==id}
    }
    func persistGallery(_ next:Drama)throws {
        if next.id==book.id {
            if next != book {book=next}
            try save()
        }else if let index=library.firstIndex(where:{$0.id==next.id}) {
            try DramaDB.save(next)
            library[index]=next
        }else{throw Issue("项目已不在作品库中，请刷新作品库。")}
    }
    func chooseGalleryTake(project:UUID,chapter:UUID,shot:UUID,take:UUID)throws {
        guard var target=galleryBook(project),
              let e=target.parts.firstIndex(where:{$0.id==chapter}),
              let i=target.parts[e].shots.firstIndex(where:{$0.id==shot}) else{throw Issue("镜头已变化，请刷新作品库。")}
        guard target.parts[e].shots[i].takes.contains(where:{$0.id==take}) else{throw Issue("版本已不存在，请刷新作品库。")}
        guard target.parts[e].shots[i].choice != take else{return}
        target.parts[e].shots[i].chooseTake(take)
        try persistGallery(target)
    }
    // 作品库人工验收：选用该版本并标记验收，之后不再复拍；accept=false 时撤销。
    func acceptGalleryTake(project:UUID,chapter:UUID,shot:UUID,take:UUID,accept:Bool)throws {
        guard !automated else{throw Issue("自动化运行中，请暂停后再验收。")}
        guard var target=galleryBook(project),
              let e=target.parts.firstIndex(where:{$0.id==chapter}),
              let i=target.parts[e].shots.firstIndex(where:{$0.id==shot}) else{throw Issue("镜头已变化，请刷新作品库。")}
        guard target.parts[e].shots[i].job==nil else{throw Issue("本镜还有未核对的任务，请先到任务中心核对。")}
        guard let n=target.parts[e].shots[i].takes.firstIndex(where:{$0.id==take}) else{throw Issue("版本已不存在，请刷新作品库。")}
        if accept {
            guard FileManager.default.fileExists(atPath:target.parts[e].shots[i].takes[n].url.path) else{throw Issue("该版本文件缺失，不能验收。")}
            if target.parts[e].shots[i].choice != take {target.parts[e].shots[i].chooseTake(take)}
            target.parts[e].shots[i].acceptManually(n+1)
        }else{
            guard target.parts[e].shots[i].manualOK==take else{return}
            target.parts[e].shots[i].revokeManualAcceptance()
        }
        try persistGallery(target)
    }
    func composeGalleryEpisode(project:UUID,chapter:UUID,burn:Bool=true)async throws->URL {
        guard let source=galleryBook(project),let e=source.parts.firstIndex(where:{$0.id==chapter}) else{throw Issue("分集已变化，请刷新作品库。")}
        let snapshot=source
        let file=try await SeriesMix.export(snapshot,e..<(e+1),burn:burn)
        guard let current=galleryBook(project),current==snapshot else{
            throw Issue("合成期间工程已被修改，已保留本次导出文件，请按当前选片重新合成。")
        }
        if !current.exports.contains(file) {
            var updated=current
            updated.exports.append(file)
            try persistGallery(updated)
        }
        return file
    }
}

struct GalleryVersion:Identifiable {
    let take:Take
    let index:Int
    var id:UUID {take.id}

    static func ordered(_ takes:[Take],newestFirst:Bool)->[GalleryVersion] {
        // Keep the stored version number and identity when reversing display order.
        let indices=newestFirst ? Array(takes.indices.reversed()):Array(takes.indices)
        return indices.map{GalleryVersion(take:takes[$0],index:$0)}
    }
    private static let formatter:DateFormatter = {
        let f=DateFormatter()
        f.locale=Locale(identifier:"en_US_POSIX")
        f.timeZone = .autoupdatingCurrent
        f.dateFormat="yyyy-MM-dd HH:mm:ss"
        return f
    }()
    var stamp:String {
        if let exact=take.generatedAt {
            return (take.editedFrom?.isEmpty==false ? "本地修复 ":"生成 ")+Self.formatter.string(from:exact)
        }
        if take.url.isFileURL,
           let info=try? take.url.resourceValues(forKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey]),
           info.isRegularFile==true,info.isSymbolicLink != true,let date=info.contentModificationDate {
            return "生成约 "+Self.formatter.string(from:date)
        }
        return "生成时间未知"
    }
}

struct GalleryEpisodeShots:View {
    @ObservedObject var director:Director
    @ObservedObject var studio:Studio
    let project:UUID
    let chapter:UUID
    let query:String
    let refresh:()->Void
    @State private var preview:ExhibitAsset?
    @State private var busy=false
    @State private var message=""
    @State private var error=""
    @State private var burn=true
    @State private var pendingAccept:(Reel,Take)?
    @State private var newestFirst=true
    private let columns=[GridItem(.adaptive(minimum:200,maximum:260),spacing:12,alignment:.topLeading)]

    private var book:Drama? {director.resourceBooks.first{$0.id==project}}
    private var part:Chapter? {book?.parts.first{$0.id==chapter}}
    private var episodeIndex:Int? {book?.parts.firstIndex{$0.id==chapter}}
    private var visible:some View {
        Group {
            if let book,let part,let e=episodeIndex {content(book,part,e)}
            else {ContentUnavailableView("分集不存在",systemImage:"film",description:Text("请返回上一级重新选择分集。"))}
        }
    }
    var body:some View {visible
        .sheet(item:$preview){item in
            VStack(alignment:.leading,spacing:12){
                HStack{Text(item.label).bold().lineLimit(2);Spacer();Button("关闭"){preview=nil}.keyboardShortcut(.cancelAction)}
                if item.video {
                    let shot=part?.shots.first{r in r.takes.contains{$0.url==item.url && r.guardLocationSound($0)}}
                    LocationPlayer(url:item.url,playOnOpen:true,guarded:shot != nil,allowAudience:shot?.scriptedAudience ?? false)
                }else{GalleryImage(file:item,pixels:1440)}
            }.padding(16).frame(width:860,height:560).background(graphite).preferredColorScheme(.dark)
        }
        .alert("人工验收版本 \(pendingAccept.map{versionNumber($0.0,$0.1)} ?? 0)？",
               isPresented:Binding(get:{pendingAccept != nil},set:{if !$0 {pendingAccept=nil}})){
            Button("取消",role:.cancel){pendingAccept=nil}
            Button("验收，不再复拍"){
                if let (r,take)=pendingAccept {accept(r,take,true)}
                pendingAccept=nil
            }
        }message:{
            Text("该版本将作为本镜成片并用于按集合成，跳过视觉质检结论，之后不会再自动复拍或修复。依赖本镜尾帧的下游镜头会按这个版本续拍。")
        }
    }
    private func content(_ book:Drama,_ part:Chapter,_ e:Int)->some View {
        VStack(alignment:.leading,spacing:14){
            header(book,part)
            if !message.isEmpty {status(message,color:iris)}
            if !error.isEmpty {status(error,color:.orange)}
            let indices=visibleShots(part)
            if part.shots.isEmpty {
                ContentUnavailableView("本集还没有镜头",systemImage:"film",description:Text("可前往「修改与重拍」编排分镜并生成片段。"))
            }else if indices.isEmpty {
                ContentUnavailableView("没有匹配的镜头",systemImage:"magnifyingglass",description:Text("可清空搜索后查看本集全部镜头。"))
            }else{
                ForEach(indices,id:\.self){i in shotCard(book,part,e,i,part.shots[i])}
            }
            exportSection(book,part)
        }
    }
    private func header(_ book:Drama,_ part:Chapter)->some View {
        let versions=part.shots.reduce(0){$0+$1.takes.count}
        let included=part.shots.filter(\.included).count
        let selected=part.shots.filter{$0.included && $0.media != nil}.count
        return VStack(alignment:.leading,spacing:9){
            HStack(spacing:12){
                Text(part.name).font(.title2.bold())
                Text("\(part.shots.count) 镜 · \(versions) 个版本 · 已选 \(selected)/\(included)").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Toggle("压制字幕",isOn:$burn).toggleStyle(.checkbox)
                Button("按集合成"){compose(download:false)}.solid().disabled(busy || studio.busy || included==0)
                Button("合成本集并导出…"){compose(download:true)}.disabled(busy || studio.busy || included==0)
            }
            if busy {ProgressView().controlSize(.small)}
            HStack {
                Text("点击缩略图预览，点击版本号选用。标有「约」的时间根据本机文件修改时间估算。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:4)
                Picker("版本顺序",selection:$newestFirst){
                    Text("新版在前").tag(true)
                    Text("旧版在前").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width:172)
            }
        }
    }
    private func status(_ text:String,color:Color)->some View {
        Text(text).font(.callout).foregroundStyle(color).textSelection(.enabled)
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(9).background(color.opacity(0.1),in:RoundedRectangle(cornerRadius:9))
    }
    private func visibleShots(_ part:Chapter)->[Int] {
        let term=query.clean
        guard !term.isEmpty else{return Array(part.shots.indices)}
        return part.shots.indices.filter{i in
            let r=part.shots[i]
            return "第 \(i+1) 镜".localizedCaseInsensitiveContains(term) ||
                r.scene.localizedCaseInsensitiveContains(term) || r.prompt.localizedCaseInsensitiveContains(term) ||
                r.takes.indices.contains(where:{i in r.takes[i].url.lastPathComponent.localizedCaseInsensitiveContains(term)})
        }
    }
    private func versionNumber(_ r:Reel,_ take:Take)->Int {
        (r.takes.firstIndex{$0.id==take.id} ?? 0)+1
    }
    private func takeStatus(_ take:Take)->(text:String,color:Color)? {
        if take.qcRepair != nil {return ("待修复",.orange)}
        guard let inspection=take.inspection else{return nil}
        if inspection.approved {return ("质检通过",aqua)}
        return ("需复核 · "+(inspection.reason.clean.isEmpty ? inspection.verdict:inspection.reason.clean),.orange)
    }
    private func takeStatus(_ r:Reel,_ take:Take)->(text:String,color:Color)? {
        if r.manualOK==take.id && r.choice==take.id {return ("人工验收 · 不再复拍",aqua)}
        return takeStatus(take)
    }
    private func accept(_ r:Reel,_ take:Take,_ on:Bool) {
        guard !busy else{return}
        do {
            try director.acceptGalleryTake(project:project,chapter:chapter,shot:r.id,take:take.id,accept:on)
            message=on ? "已人工验收版本 \(versionNumber(r,take))，该镜不再复拍。":"已撤销人工验收，该镜会按质检与修复设置处理。"
            error=""
        }catch{self.error=error.localizedDescription}
    }
    private func shotCard(_ book:Drama,_ part:Chapter,_ e:Int,_ i:Int,_ r:Reel)->some View {
        let selected=r.media
        return VStack(alignment:.leading,spacing:10){
            HStack(spacing:10){
                Text("第 \(i+1) 镜").font(.headline)
                Text("\(r.takes.count) 版").font(.caption.bold()).foregroundStyle(iris)
                Text(String(format:"%.2f 秒",Double(r.frames)/24)).font(.caption).foregroundStyle(.secondary)
                if !r.included {Text("未入选").font(.caption).foregroundStyle(.orange)}
                Spacer()
                if r.manuallyAccepted {Label("人工验收",systemImage:"checkmark.seal.fill").font(.caption.bold()).foregroundStyle(aqua)}
                if let selected {Text("合成使用版本 \(versionNumber(r,selected))").font(.caption.bold()).foregroundStyle(iris)}
                Button("导出选中片段…"){downloadShot(book,part,e,i,r)}
                    .disabled(busy || studio.busy || selected==nil)
                    .help("按当前选中版本与入出点导出 MP4，可选择保存位置")
            }
            Text(r.scene.clean.isEmpty ? r.prompt:r.scene+" · "+r.prompt)
                .font(.callout).foregroundStyle(.secondary).lineLimit(2)
            if r.takes.isEmpty {
                Text("暂无生成版本。生成或重拍后可在这里预览各版。")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical,6)
            }else{
                LazyVGrid(columns:columns,alignment:.leading,spacing:12){
                    ForEach(GalleryVersion.ordered(r.takes,newestFirst:newestFirst)){version in
                        takeCard(book,part,e,i,r,version)
                    }
                }.frame(minWidth:0,maxWidth:.infinity,alignment:.leading)
            }
        }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:14))
    }
    private func takeCard(_ book:Drama,_ part:Chapter,_ e:Int,_ i:Int,_ r:Reel,_ version:GalleryVersion)->some View {
        let take=version.take,j=version.index,stamp=version.stamp
        let chosen=take.id==r.choice
        let file=ExhibitAsset(url:take.url,label:"\(part.name) · 第 \(i+1) 镜 · 版本 \(j+1) · "+stamp)
        let available=file.available
        let status=takeStatus(r,take)
        let acceptedHere=r.manualOK==take.id && chosen
        let canAccept=available && !busy && !studio.busy && !studio.directing && !director.automated && r.job==nil
        return VStack(alignment:.leading,spacing:7){
            Button{preview=file}label:{
                ZStack(alignment:.topTrailing){
                    GalleryImage(file:file,pixels:500).aspectRatio(16.0/9,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:8))
                    if chosen {
                        Label("已选",systemImage:"checkmark.circle.fill").font(.caption2.bold()).foregroundStyle(graphite)
                            .padding(.horizontal,6).padding(.vertical,4).background(iris,in:Capsule()).padding(6)
                    }
                    if !available {Text("文件缺失").font(.caption2.bold()).foregroundStyle(.white).padding(4).background(.black.opacity(0.7),in:RoundedRectangle(cornerRadius:5)).padding(6)}
                }
            }.buttonStyle(.plain).disabled(!available).accessibilityLabel(file.label)
            HStack(spacing:8){
                Button{select(book,part,e,i,r,take)}label:{
                    Label("版本 \(j+1)",systemImage:chosen ? "checkmark.circle.fill":"circle")
                }.buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(chosen ? iris:ink)
                 .disabled(!available || busy)
                Spacer(minLength:0)
                Button("预览"){preview=file}.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).disabled(!available)
            }
            Text(stamp).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.85).help(stamp)
            if let method=take.editMethod {Text(method).font(.caption2).lineLimit(2).help(method)}
            if let status {Text(status.text).font(.caption2).foregroundStyle(status.color).lineLimit(1).help(status.text)}
            if acceptedHere {
                Button("撤销验收"){accept(r,take,false)}.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                    .disabled(!canAccept)
                    .help("撤销后按当前质检与修复设置处理本镜，可能重新拍摄。")
            }else{
                Button{pendingAccept=(r,take)}label:{Label("人工验收",systemImage:"checkmark.seal")}
                    .buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(aqua)
                    .disabled(!canAccept)
                    .help(r.job != nil ? "本镜有未核对的任务，请先到任务中心核对。":"选用该版本作为成片，之后批次、一键修复和设定变化都不再复拍。")
            }
        }.padding(8).frame(minWidth:0,maxWidth:.infinity,alignment:.leading)
            .background(chosen ? iris.opacity(0.12):graphite.opacity(0.6),in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(chosen ? iris:Color.white.opacity(0.08),lineWidth:chosen ? 2:1))
    }
    private func exportSection(_ book:Drama,_ part:Chapter)->some View {
        let list=partExports(book,part)
        return VStack(alignment:.leading,spacing:10){
            HStack{Text("本集成片").font(.headline);Text("\(list.count) 个导出").font(.callout).foregroundStyle(.secondary);Spacer()}
            if list.isEmpty {
                Text("尚未按集合成。点击上方「按集合成」会使用每个镜头当前选中的版本生成成片；「合成本集并导出…」可直接保存到所选位置。")
                    .font(.callout).foregroundStyle(.secondary)
            }else{
                LazyVGrid(columns:columns,alignment:.leading,spacing:12){
                    ForEach(list,id:\.self){url in exportCard(url,book,part)}
                }
            }
        }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:14))
    }
    private func partExports(_ book:Drama,_ part:Chapter)->[URL] {
        book.exports.reversed().filter{book.exportChapters($0).contains(part.id)}
    }
    private func exportCard(_ url:URL,_ book:Drama,_ part:Chapter)->some View {
        let file=ExhibitAsset(url:url,label:book.title+" · "+part.name)
        let available=file.available
        let date=(try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate
        return VStack(alignment:.leading,spacing:7){
            Button{preview=file}label:{
                ZStack{
                    GalleryImage(file:file,pixels:420).frame(width:184,height:104).clipped().clipShape(RoundedRectangle(cornerRadius:8))
                    Image(systemName:"play.circle.fill").font(.title).foregroundStyle(.white).shadow(radius:3)
                }
            }.buttonStyle(.plain).disabled(!available)
            Text(part.name+" · 合成成片").font(.caption.weight(.semibold)).lineLimit(1)
            if let date {Text(date.formatted(date:.numeric,time:.shortened)).font(.caption2).foregroundStyle(.secondary)}
            HStack(spacing:8){
                Button("导出…"){saveExport(url,book,part)}.buttonStyle(.plain).font(.caption).foregroundStyle(iris).disabled(!available || busy)
                Spacer(minLength:0)
                Button("定位"){NSWorkspace.shared.activateFileViewerSelecting([url])}.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).disabled(!available)
            }
        }.padding(8).frame(width:200,alignment:.leading)
            .background(graphite.opacity(0.6),in:RoundedRectangle(cornerRadius:12))
    }
    private func select(_ book:Drama,_ part:Chapter,_ e:Int,_ i:Int,_ r:Reel,_ take:Take) {
        guard !busy else{return}
        do {
            try director.chooseGalleryTake(project:project,chapter:chapter,shot:r.id,take:take.id)
            let number=(r.takes.firstIndex{$0.id==take.id} ?? 0)+1
            message="第 \(i+1) 镜已选用版本 \(number)，按集合成将使用该版本。"
            error=""
        }catch{self.error=error.localizedDescription}
    }
    private func compose(download:Bool) {
        guard !busy,let book,let part else{return}
        busy=true;error="";message="正在按选中版本合成 "+(part.name)+"…"
        let name=GalleryExport.episodeName(book,part)
        Task { @MainActor in
            defer{busy=false}
            do {
                let file=try await director.composeGalleryEpisode(project:project,chapter:chapter,burn:burn)
                refresh()
                if download {
                    if let destination=GalleryExport.destination(name) {
                        try GalleryExport.install(file,to:destination)
                        message="已导出本集："+destination.path
                        NSWorkspace.shared.activateFileViewerSelecting([destination])
                    }else{message="已合成本集，未选择保存位置。"}
                }else{
                    message="已合成本集："+file.deletingLastPathComponent().lastPathComponent
                }
            }catch{
                self.error=error.localizedDescription
                self.message=""
            }
        }
    }
    private func saveExport(_ file:URL,_ book:Drama,_ part:Chapter) {
        guard !busy else{return}
        guard let destination=GalleryExport.destination(GalleryExport.episodeName(book,part)) else{return}
        do {
            try GalleryExport.install(file,to:destination)
            message="已导出本集："+destination.path
            error=""
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        }catch{self.error=error.localizedDescription}
    }
    private func downloadShot(_ book:Drama,_ part:Chapter,_ e:Int,_ i:Int,_ r:Reel) {
        guard !busy,let take=r.media else{return}
        let number=versionNumber(r,take)
        guard let destination=GalleryExport.destination(GalleryExport.shotName(book,part,i,number-1)) else{return}
        busy=true;error="";message="正在导出第 \(i+1) 镜 · 版本 \(number)…"
        let snapshot=book
        Task { @MainActor in
            defer{busy=false}
            do {
                try await ShotClipExport.export(snapshot,e,i,to:destination)
                message="已导出片段："+destination.path
                NSWorkspace.shared.activateFileViewerSelecting([destination])
            }catch{
                self.error=error.localizedDescription
                self.message=""
            }
        }
    }
}
