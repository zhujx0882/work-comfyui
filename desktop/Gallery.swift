import SwiftUI
import AVKit
import ImageIO

struct ExhibitAsset:Identifiable,Codable {
    let url:URL
    let label:String
    var id:URL {url}
    var video:Bool {["mp4","mov","m4v"].contains(url.pathExtension.lowercased())}
    var available:Bool {
        guard url.isFileURL,video || ["png","jpeg","jpg"].contains(url.pathExtension.lowercased()),
              let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]) else{return false}
        return info.isRegularFile==true && info.isSymbolicLink != true && (info.fileSize ?? 0)>12
    }
}

struct Exhibit:Identifiable {
    let id:String
    let title:String
    let date:Date
    let source:String
    let goal:String
    let caption:String
    let assets:[ExhibitAsset]
    var videos:Int {assets.filter(\.video).count}
    var summary:String {["\(videos) 视频","\(assets.count-videos) 图片"].filter{!$0.hasPrefix("0 ")}.joined(separator:"  ·  ")}
    struct Archive:Codable {
        let title:String
        let note:String
        let assets:[ExhibitAsset]
    }
    static func project(_ p:Project)->Exhibit? {
        var files=[ExhibitAsset]()
        if p.completed {files.append(ExhibitAsset(url:p.finalURL,label:p.png==true ? "成图":"成片"))}
        if p.api==nil && p.png != true {
            for i in p.shots.indices {
                if p.usesBoards && (i<p.cursor || (i==p.cursor && p.boardReady==true)) {
                    files.append(ExhibitAsset(url:p.board(i),label:(p.drawsMiddle ? "中间站位帧":p.drawsEnd ? "目标尾帧 ":"分镜图 ")+String(i+1)))
                }
                if i<p.cursor {files.append(ExhibitAsset(url:p.clip(i),label:"片段 \(i+1)"))}
            }
        }
        files=files.filter(\.available)
        guard !files.isEmpty else{return nil}
        let goal=p.creationGoal?.clean ?? ""
        let fallback=p.mode=="API 工作流" ? p.workflowStep:(p.adaptation ?? p.shots.joined(separator:"\n"))
        let text=goal.isEmpty ? fallback:goal
        let label=goal.isEmpty ? (p.mode=="API 工作流" ? "工作流文件":p.adaptation==nil ? "生成提示词":"改编稿"):"创作需求"
        return Exhibit(id:p.id.uuidString,title:(p.revision == nil ? p.mode:(p.revision!.selected.isEmpty ? "剪辑版":"重做版"))+" · "+p.prefix,date:p.created,source:p.workflowLine,goal:text,caption:label,assets:files)
    }
    static func collect(_ projects:[Project],root:URL,film:FilmSnapshot?)async->[Exhibit] {
        var rows=projects.compactMap(Self.project)+CutRecord.entries(root)
        var seen=Set(rows.flatMap{$0.assets.map(\.url)})
        func append(_ title:String,_ note:String,_ files:[ExhibitAsset],_ origin:String){
            let kept=files.filter{$0.available && seen.insert($0.url).inserted}
            guard let first=kept.first else{return}
            let date=(try? first.url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            rows.append(Exhibit(id:first.url.path,title:title,date:date,source:origin,goal:note,caption:"作品说明",assets:kept))
        }
        let file=root.appendingPathComponent("展馆索引.json")
        if let data=try? Data(contentsOf:file),let entries=try? JSONDecoder().decode([Archive].self,from:data) {
            for entry in entries {append(entry.title,entry.note,entry.assets,"历史作品")}
        }
        if let film {
            let dir=film.folder
            var list=[ExhibitAsset]()
            if film.done {list.append(ExhibitAsset(url:film.movie,label:"成片"))}
            for (name,count,ext) in [("标准图",film.actors,"png"),("分镜图",film.boards,"png"),("片段",film.videos,"mp4")] {
                for i in 0..<count {
                    list.append(ExhibitAsset(url:dir.appendingPathComponent(String(format:"%@/%02d.%@",name,i+1,ext)),label:name+" "+String(i+1)))
                }
            }
            append(film.title,"\(film.seconds) 秒 · \(film.total) 镜",list,"独立批次")
        }
        return rows.sorted{$0.date>$1.date}
    }
    func section(video:Bool)->Exhibit? {
        let group=assets.filter{$0.video==video}
        guard !group.isEmpty else{return nil}
        return Exhibit(id:id,title:title,date:date,source:source,goal:goal,caption:caption,assets:group)
    }
    func matches(_ term:String,filter:Int)->Bool {
        let text=term.clean
        return (filter==0 || assets.contains{$0.video==(filter==1)}) &&
            (text.isEmpty || [title,source,goal].contains{$0.localizedCaseInsensitiveContains(text)})
    }
}

struct GalleryImage:View {
    let file:ExhibitAsset
    var pixels=560
    var fit=false
    @State private var thumbnail:CGImage?
    @State private var failed=false
    static func load(_ item:ExhibitAsset,_ pixels:Int)async throws ->CGImage {
        if item.video {
            let asset=AVURLAsset(url:item.url)
            let generator=AVAssetImageGenerator(asset:asset)
            generator.appliesPreferredTrackTransform=true
            generator.maximumSize=CGSize(width:pixels,height:pixels)
            let duration=try await asset.load(.duration).seconds
            return try await generator.image(at:CMTime(seconds:duration.isFinite ? duration*0.35:0,preferredTimescale:600)).image
        }
        guard let src=CGImageSourceCreateWithURL(item.url as CFURL,nil),
            let frame=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:pixels] as CFDictionary) else{throw Issue("无法预览")}
        return frame
    }
    var body:some View {
        ZStack {
            Color.black.opacity(0.93)
            if let thumbnail {
                Image(decorative:thumbnail,scale:1).resizable().aspectRatio(contentMode:fit || pixels>600 ? .fit:.fill)
            }else if failed {Text("无法预览").foregroundStyle(.white)}else{ProgressView().controlSize(.small)}
        }.clipped().task(id:file.id){
            thumbnail=nil;failed=false
            do{
                let result=try await Self.load(file,pixels)
                if !Task.isCancelled {thumbnail=result}
            }catch{if !Task.isCancelled {failed=true}}
        }
    }
}

struct LocationPlayer:View {
    let url:URL
    var cut:ShotCut?=nil
    var playOnOpen=false
    let guarded:Bool
    var allowAudience=false
    private struct Request:Hashable {let url:URL,guarded:Bool,allowAudience:Bool}
    private var request:Request {Request(url:url,guarded:guarded,allowAudience:allowAudience)}
    @State private var ready:(Request,AVAsset,String?)?
    @State private var error:String?

    var body:some View {
        Group {
            if !guarded {
                GalleryPlayer(url:url,cut:cut,playOnOpen:playOnOpen)
            }else if let ready,ready.0==request {
                VStack(spacing:4) {
                    GalleryPlayer(url:url,cut:cut,playOnOpen:playOnOpen,prepared:ready.1)
                    if let note=ready.2 {Text(note).font(.caption).foregroundStyle(.secondary)}
                }
            }else if let error {Text(error)}
            else {ProgressView("正在检查无台词镜头的原声")}
        }.task(id:request) {
            ready=nil;error=nil
            guard guarded else{return}
            do {
                let (asset,note)=try await LocationSpeech.protectedAsset(url,allowAudience:allowAudience)
                try Task.checkCancellation()
                ready=(request,asset,note)
            }catch {
                if !Task.isCancelled {self.error="原声检查失败，未播放。"+error.localizedDescription}
            }
        }
    }
}

// Use AVKit directly. The SwiftUI VideoPlayer overlay aborts during metadata
// initialization on the affected macOS build, before the media is opened.
struct GalleryPlayer:NSViewRepresentable {
    let url:URL
    var cut:ShotCut? = nil
    var playOnOpen=false
    var prepared:AVAsset?=nil
    final class AudioSettings {
        private var observers=[NSKeyValueObservation]()
        func connect(_ player:AVPlayer) {
            let defaults=UserDefaults.standard
            let mute="studio.preview.mute",level="studio.preview.volume"
            player.isMuted=defaults.bool(forKey:mute)
            player.volume=(defaults.object(forKey:level) as? NSNumber)?.floatValue ?? 1
            observers=[
                player.observe(\.isMuted,options:[.new]) { _,change in
                    if let value=change.newValue {UserDefaults.standard.set(value,forKey:"studio.preview.mute")}
                },
                player.observe(\.volume,options:[.new]) { _,change in
                    if let value=change.newValue {UserDefaults.standard.set(value,forKey:"studio.preview.volume")}
                }
            ]
        }
        func disconnect(){observers.removeAll()}
    }
    func makeCoordinator()->AudioSettings {AudioSettings()}
    func makeNSView(context:Context)->AVPlayerView {
        let view=AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        let player=AVPlayer()
        context.coordinator.connect(player)
        view.player=player
        return view
    }
    func updateNSView(_ view:AVPlayerView,context:Context){
        guard let player=view.player else{return}
        let changed=prepared.map{player.currentItem?.asset !== $0} ?? ((player.currentItem?.asset as? AVURLAsset)?.url != url)
        if changed {
            player.pause()
            player.replaceCurrentItem(with:AVPlayerItem(asset:prepared ?? AVURLAsset(url:url)))
            if playOnOpen {player.play()}
        }
        guard let item=player.currentItem else{return}
        if let cut {
            let begin=CMTime(value:Int64(cut.start),timescale:24),end=CMTime(value:Int64(cut.end),timescale:24)
            if item.forwardPlaybackEndTime != end || item.reversePlaybackEndTime != begin {
                player.pause()
                let preview=item.reversePlaybackEndTime==begin && item.forwardPlaybackEndTime.isValid
                    ? CMTime(value:Int64(cut.end-1),timescale:24):begin
                item.forwardPlaybackEndTime=end;item.reversePlaybackEndTime=begin
                player.seek(to:preview,toleranceBefore:.zero,toleranceAfter:.zero)
            }
        } else if item.forwardPlaybackEndTime.isValid {
            item.forwardPlaybackEndTime = .invalid;item.reversePlaybackEndTime = .invalid
            player.seek(to:.zero)
        }
    }
    static func dismantleNSView(_ view:AVPlayerView,coordinator:AudioSettings){
        coordinator.disconnect()
        view.player?.pause()
        view.player?.replaceCurrentItem(with:nil)
        view.player=nil
    }
}

// Only a registered export identifies a finished project movie. Single shot
// jobs can also have a file labelled 成片, and a cut folder can contain masters.
struct GalleryMovie:Identifiable {
    let entry:Exhibit
    let video:ExhibitAsset
    let project:String
    let chapters:[UUID]
    let title:String
    let report:URL?
    let review:String?
    var version=1
    var count=1
    var id:String {video.url.standardizedFileURL.path}
    var stamp:String {
        entry.date == .distantPast ? "时间未知":entry.date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute().second())
    }
    init(book:Drama,chapters:[UUID],source:Exhibit,video:ExhibitAsset) {
        self.video=video
        self.project=book.title
        self.chapters=chapters
        let parts=book.parts.filter{chapters.contains($0.id)}.map(\.name)
        if parts.count>1 {title="合辑 · "+parts.joined(separator:" / ")}
        else {title=parts.first ?? (source.source=="发布前剪辑" ? source.title:"项目成片")}
        let date=(try? video.url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? source.date
        let poster=source.assets.filter{!$0.video && $0.url.lastPathComponent=="封面.jpg" && $0.url.deletingLastPathComponent()==video.url.deletingLastPathComponent()}
        entry=Exhibit(id:source.id,title:source.source=="发布前剪辑" ? source.title:book.title+" · "+title,
                      date:date,source:source.source,goal:source.goal,caption:source.caption,assets:[video]+poster)
        let url=video.url.deletingLastPathComponent().appendingPathComponent("成片质检.txt")
        if let data=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
           data.isRegularFile==true,data.isSymbolicLink != true,let text=try? String(contentsOf:url,encoding:.utf8) {
            report=url
            if text.contains("画内文字待复核") {review="待复核"}
            else if let row=text.split(whereSeparator:\.isNewline).first(where:{$0.hasPrefix("待复核 ")}) {review=String(row)}
            else if text.contains("待复核") {review="待复核"}
            else {review=text.contains("已通过上述检查") ? "合成检查通过":nil}
        }else{report=nil;review=nil}
    }
    // Keep multi-episode compilations separate from single-episode versions.
    // With a missing timeline we cannot infer that two cuts supersede each other.
    static func versions(_ movies:[Self])->[Self] {
        var sorted=movies.sorted{$0.entry.date==$1.entry.date ? $0.id<$1.id:$0.entry.date<$1.entry.date}
        let groups=Dictionary(grouping:sorted.indices.filter{!sorted[$0].chapters.isEmpty},by:{sorted[$0].chapters})
        for group in groups.values {
            for (index,i) in group.enumerated(){sorted[i].version=index+1;sorted[i].count=group.count}
        }
        return sorted.reversed()
    }
}

struct GalleryFolder:Identifiable {
    let id:UUID
    let title:String
    var unit="集"
    var ids:Set<String>
    var children:[GalleryFolder]=[]
    var movies:[GalleryMovie]=[]
    static func supplement(_ books:[Drama],entries:[Exhibit])->[Exhibit] {
        var result=entries
        let known=Set(entries.map(\.id))
        var seen=Set(entries.flatMap{$0.assets.map{$0.url.standardizedFileURL.path}})
        func add(_ url:URL?,_ name:String,_ goal:String){
            guard let url,url.isFileURL,seen.insert(url.standardizedFileURL.path).inserted else{return}
            let asset=ExhibitAsset(url:url,label:name)
            guard asset.available else{return}
            let date=(try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            result.append(Exhibit(id:"source/"+url.path,title:name,date:date,source:"项目资源",goal:goal,caption:"所属项目",assets:[asset]))
        }
        for book in books {
            for guide in book.guides ?? [] where !known.contains(guide.id.uuidString) {add(guide.image,guide.recipe.title,book.title)}
            for item in book.art {
                add(item.image,item.kind+" · "+item.name,book.title)
                for (name,url) in item.variants ?? [:] {add(url,item.name+" · "+name,book.title)}
            }
            for chapter in book.parts {
                let goal=book.title+" · "+chapter.name
                for (i,r) in chapter.shots.enumerated(){
                    add(r.middleGuide?.file,"中间关键帧",goal)
                    add(r.lastFrame,"第 \(i+1) 镜 · 目标尾帧",goal)
                    add(r.firstFrame,"第 \(i+1) 镜 · 首帧",goal)
                    for (j,t) in r.takes.enumerated(){add(t.url,"第 \(i+1) 镜 · 版本 \(j+1)",goal)}
                }
            }
            for url in book.exports {add(url,"导出成片",book.title)}
        }
        return result.sorted{$0.date>$1.date}
    }
    static func build(_ books:[Drama],entries:[Exhibit])->[Self] {
        var paths=[String:Set<String>]()
        let exports=Set(books.flatMap(\.exports).map{$0.standardizedFileURL.path})
        var sources=[String:(Exhibit,ExhibitAsset)]()
        for entry in entries {
            for asset in entry.assets {
                let path=asset.url.standardizedFileURL.path
                paths[path,default:[]].insert(entry.id)
                if asset.video,exports.contains(path),sources[path]==nil || entry.source=="发布前剪辑" {
                    sources[path]=(entry,asset)
                }
            }
        }
        let known=Set(entries.map(\.id))
        return books.compactMap{book in
            var chapters=book.parts.map{GalleryFolder(id:$0.id,title:$0.name,ids:[])}
            var shared=Set<String>()
            func files(_ url:URL?)->Set<String> {
                guard let url else{return []}
                return paths[url.standardizedFileURL.path] ?? []
            }
            var images=[UUID:Set<String>]()
            for art in book.art {
                var ids=files(art.image)
                if let variants=art.variants {for url in variants.values {ids.formUnion(files(url))}}
                images[art.id]=ids;shared.formUnion(ids)
            }
            let guides=book.guides ?? []
            func guideFiles(_ guide:GuideRecord)->Set<String> {
                known.contains(guide.id.uuidString) ? [guide.id.uuidString]:files(guide.image)
            }
            for guide in guides {shared.formUnion(guideFiles(guide))}
            for (i,part) in book.parts.enumerated() {
                var ids=Set<String>()
                for key in book.usedArt(part){ids.formUnion(images[key] ?? [])}
                for shot in part.shots {
                    ids.formUnion(files(shot.firstFrame));ids.formUnion(files(shot.lastFrame));ids.formUnion(files(shot.middleGuide?.file))
                    for guide in guides where guide.id==shot.guideID || guide.recipe.target==shot.id {
                        ids.formUnion(guideFiles(guide))
                    }
                    if let job=shot.job {ids.insert(job.uuidString)}
                    for take in shot.takes {
                        if let job=take.job {ids.insert(job.uuidString)}
                        ids.formUnion(files(take.url))
                    }
                }
                chapters[i].ids=ids.intersection(known)
            }
            var movies=[GalleryMovie](),seen=Set<String>()
            for export in book.exports {
                let path=export.standardizedFileURL.path
                guard seen.insert(path).inserted else{continue}
                let ids=files(export)
                shared.formUnion(ids)
                let linked=book.exportChapters(export)
                if let (source,video)=sources[path],video.available {
                    movies.append(GalleryMovie(book:book,chapters:linked,source:source,video:video))
                }
                for chapter in linked {
                    if let i=chapters.firstIndex(where:{$0.id==chapter}) {chapters[i].ids.formUnion(ids)}
                }
            }
            for group in chapters {shared.formUnion(group.ids)}
            guard !shared.isEmpty else{return nil}
            return GalleryFolder(id:book.id,title:book.title,unit:book.long ? "章":"集",ids:shared,children:chapters,movies:GalleryMovie.versions(movies))
        }
    }
}

private struct GalleryFolderTile:View {
    let title:String
    let subtitle:String
    let cover:ExhibitAsset?
    var body:some View {
        HStack(spacing:12){
            ZStack {
                RoundedRectangle(cornerRadius:9).fill(iris.opacity(0.13))
                if let cover {GalleryImage(file:cover,pixels:240).clipped()}
                else {Image(systemName:"folder.fill").foregroundStyle(iris).font(.title)}
            }.frame(width:84,height:64).clipShape(RoundedRectangle(cornerRadius:9))
            VStack(alignment:.leading,spacing:7) {
                Label(title,systemImage:"folder.fill").foregroundStyle(iris).font(.headline).lineLimit(2)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength:0)
            Image(systemName:"chevron.right").foregroundStyle(.secondary)
        }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:14)).contentShape(Rectangle()).help(title)
    }
}

private struct GalleryMovieCard:View {
    let movie:GalleryMovie
    let open:()->Void
    @State private var duration=""
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            Button(action:open){
                HStack(spacing:12){
                    Color.black.frame(width:118,height:80)
                        .overlay{GalleryImage(file:movie.video,pixels:360)}
                        .overlay{Image(systemName:"play.fill").foregroundStyle(.white).padding(9).background(.black.opacity(0.55),in:Circle())}
                        .overlay(alignment:.bottomTrailing){
                            if !duration.isEmpty {Text(duration).font(.caption2.monospacedDigit()).foregroundStyle(.white).padding(3).background(.black.opacity(0.72),in:RoundedRectangle(cornerRadius:4)).padding(4)}
                        }
                        .clipShape(RoundedRectangle(cornerRadius:9))
                    VStack(alignment:.leading,spacing:5){
                        Text(movie.project).foregroundStyle(iris).font(.callout).lineLimit(1)
                        Text(movie.title).font(.headline).foregroundStyle(ink).lineLimit(2)
                        Text(movie.stamp).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(movie.project+" · "+movie.title+" · "+movie.stamp)
            HStack(spacing:8){
                Text(movie.version==movie.count ? "最新版 · v\(movie.version)":"v\(movie.version) / \(movie.count)").foregroundStyle(.secondary)
                if let report=movie.report {
                    Button{NSWorkspace.shared.open(report)}label:{
                        Label(movie.review ?? "质检报告",systemImage:"doc.text")
                    }.buttonStyle(.plain).foregroundStyle(movie.review?.contains("待复核")==true ? Color.orange:iris).help("打开此版本的成片质检报告")
                }
                Spacer(minLength:0)
                Button("查看与发布 ↗",action:open).buttonStyle(.plain).foregroundStyle(iris).fixedSize()
            }.font(.caption.bold()).lineLimit(1)
        }
        .padding(13).background(surface,in:RoundedRectangle(cornerRadius:14))
        .task(id:movie.id){
            duration=""
            if let seconds=try? await AVURLAsset(url:movie.video.url).load(.duration).seconds,seconds.isFinite,seconds>0,!Task.isCancelled {
                let n=Int(seconds.rounded())
                duration=String(format:"%02d:%02d",n/60,n%60)
            }
        }
    }
}

struct Gallery:View {
    @ObservedObject var studio:Studio
    @ObservedObject var posts:PublisherStore
    @ObservedObject var feed:FilmFeed
    @State private var entries=[Exhibit]()
    @State private var query=""
    @State private var filter=0
    @State private var open:Exhibit?
    @State private var revision=0
    @State private var loading=true
    @ObservedObject var director:Director
    @State private var folders=[GalleryFolder]()
    @State private var project:UUID?
    @State private var episode:UUID?
    @State private var standalone=false
    @State private var flat=false
    @State private var showFiles=false
    @State private var moviesOnly=false
    private var folder:GalleryFolder? {folders.first{$0.id==project}}
    private var chapter:GalleryFolder? {folder?.children.first{$0.id==episode}}
    private var independent:Set<String> {
        Set(entries.map(\.id)).subtracting(folders.flatMap(\.ids))
    }
    private var root:Bool {folder==nil && !standalone && !flat}
    private var episodeShots:Bool {chapter != nil && !flat && !standalone && !showFiles}
    private func reset(){
        filter=0;flat=false;standalone=false;project=nil;episode=nil;query="";showFiles=false;moviesOnly=false
    }
    private var movies:[GalleryMovie] {
        var seen=Set<String>()
        let term=query.clean
        return (folder?.movies ?? folders.flatMap(\.movies)).filter{movie in
            (episode.map{movie.chapters.contains($0)} ?? true)
                && (term.isEmpty || [movie.project,movie.title,movie.entry.title,movie.stamp].contains{$0.localizedCaseInsensitiveContains(term)})
                && seen.insert(movie.id).inserted
        }.sorted{$0.entry.date>$1.entry.date}
    }
    @ViewBuilder private var movieShelf:some View {
        let all=movies
        if moviesOnly || !all.isEmpty {
            let visible=moviesOnly ? all:Array(all.lazy.filter{$0.version==$0.count}.prefix(3))
            VStack(alignment:.leading,spacing:12){
                HStack{
                    Label("合成成片",systemImage:"film.stack").font(.title3.bold()).foregroundStyle(ink)
                    Text(moviesOnly ? "共 \(all.count) 版 · 按合成时间倒序":"近期导出 · 每集显示最新版").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(moviesOnly ? "返回作品库":"查看全部 \(all.count) 版 ›"){
                        query="";filter=0;moviesOnly.toggle()
                    }.foregroundStyle(iris)
                }
                if moviesOnly && all.isEmpty {
                    if loading {ProgressView("正在读取成片")}
                    else if query.clean.isEmpty {
                        ContentUnavailableView("暂无合成成片",systemImage:"film",description:Text("在「影视创作 → 04 剪辑与导出」完成合成后，成片会自动出现在这里。"))
                    }else{ContentUnavailableView.search(text:query)}
                }
                LazyVGrid(columns:[GridItem(.adaptive(minimum:310),spacing:12)],spacing:12){
                    ForEach(visible){movie in
                        GalleryMovieCard(movie:movie){open=movie.entry}
                    }
                }
            }
        }
    }
    private func tile(_ title:String,_ ids:Set<String>,_ prefix:String,go:@escaping ()->Void)->some View {
        let works=entries.filter{ids.contains($0.id)}
        let files=works.flatMap(\.assets)
        let videos=files.filter(\.video).count
        return Button(action:go){
            GalleryFolderTile(title:title,subtitle:prefix+"\(videos) 视频 · \(files.count-videos) 图片",cover:files.first)
        }.buttonStyle(.plain)
    }
    private var directory:some View {
        VStack(alignment:.leading,spacing:14){
            HStack(spacing:12) {
                Button{reset()}label:{Label("剧集文件夹",systemImage:"folder")}.foregroundStyle(iris)
                if let folder {
                    Image(systemName:"chevron.right").foregroundStyle(.secondary)
                    Button(folder.title){episode=nil;query="";showFiles=false}.foregroundStyle(iris).lineLimit(1)
                    if let chapter {Text(" /  "+chapter.title).lineLimit(1)}
                    Spacer()
                    if chapter != nil && !flat && !standalone {
                        Button(showFiles ? "按镜头版本":"全部素材"){showFiles.toggle();query=""}.foregroundStyle(iris)
                    }
                    Button("修改与重拍 ↗"){
                        if let book=director.resourceBooks.first(where:{$0.id==folder.id}) {
                            director.resources=ResourceLink(book,book.parts.firstIndex{$0.id==episode} ?? 0)
                        }
                    }.foregroundStyle(iris)
                }else if standalone {Text("/   独立作品")}
                else if flat {Text("/   全部作品")}
                Spacer(minLength:0)
                if !flat {Button("全部作品"){reset();flat=true}}
            }.buttonStyle(.plain).font(.headline)
            if !flat && !standalone && chapter==nil {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:295),spacing:12)],spacing:12){
                    if let folder {
                        ForEach(folder.children){child in
                            tile(child.title,child.ids,""){episode=child.id;query="";filter=0;showFiles=false}
                        }
                    }else{
                        ForEach(folders.filter{query.clean.isEmpty || $0.title.localizedCaseInsensitiveContains(query.clean) || $0.children.contains(where:{$0.title.localizedCaseInsensitiveContains(query.clean)})}){item in
                            tile(item.title,item.ids,"\(item.children.count) \(item.unit) · "){project=item.id;query="";filter=0;showFiles=false}
                        }
                        if !independent.isEmpty && query.clean.isEmpty {
                            tile("独立作品",independent,""){standalone=true;filter=0}
                        }
                    }
                }
            }
        }
    }
    private var rows:[Exhibit] {
        let ids=standalone ? independent:(chapter ?? folder)?.ids
        return entries.filter{ids?.contains($0.id) ?? true}
            .compactMap{filter==0 ? $0:$0.section(video:filter==1)}
            .filter{$0.matches(query,filter:filter)}
    }
    var body:some View {
        let rows:[Exhibit]=moviesOnly ? []:self.rows
        let shotsView=episodeShots
        let list = !root || !query.clean.isEmpty || folders.isEmpty && independent.isEmpty
        VStack(alignment:.leading,spacing:16){
            HStack{
                Button("作品复盘"){Evo.open(studio,"",2)}
                TextField(moviesOnly ? "搜索成片、项目、集名或合成时间":root ? "搜索作品名、剧集或创作需求":shotsView ? "搜索本集镜号、场景或提示词":"在当前目录搜索作品或创作需求",text:$query).textFieldStyle(.roundedBorder)
                if !moviesOnly && list && !shotsView {
                    Picker("类型",selection:$filter){
                        Text("全部").tag(0);Text("视频").tag(1);Text("图片").tag(2)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:208)
                }
                Button {revision+=1} label:{Image(systemName:"arrow.clockwise")}.help("重新读取本机作品")
            }.controlSize(.large)
            if moviesOnly || (!flat && !standalone && query.clean.isEmpty && filter != 2) {movieShelf}
            if !moviesOnly {directory}
            if !director.galleryWarnings.isEmpty {
                HStack {
                    Text(director.galleryWarnings.joined(separator:"\n")).foregroundStyle(.orange).textSelection(.enabled)
                    Spacer()
                    Button("知道了"){director.galleryWarnings=[]}
                }
            }
            if moviesOnly {EmptyView()}
            else if shotsView,let project,let episode {
                GalleryEpisodeShots(director:director,studio:studio,project:project,chapter:episode,query:query){revision+=1}
            } else if list {
            Text("\(rows.count) 组作品  ·  点击封面查看素材和发布选项").font(.callout).foregroundStyle(.secondary)
            if root && folders.contains(where:{$0.title.localizedCaseInsensitiveContains(query.clean) || $0.children.contains(where:{$0.title.localizedCaseInsensitiveContains(query.clean)})}) && rows.isEmpty {EmptyView()}
            else if loading && rows.isEmpty {ProgressView()}
            else if rows.isEmpty {
                ContentUnavailableView("暂无匹配作品",systemImage:"photo.stack",description:Text("生成后，已下载的作品会自动收录到这里。"))
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:245),spacing:16)],spacing:18){
                ForEach(rows){entry in
                    if let file=entry.assets.first(where:{filter==0 || $0.video==(filter==1)}) {
                        Button {open=entry} label:{
                            VStack(alignment:.leading,spacing:0){
                                Color.black.aspectRatio(16/9,contentMode:.fit)
                                    .overlay{GalleryImage(file:file)}.clipped()
                                    .overlay(alignment:.bottomLeading){
                                        Label(entry.summary,systemImage:file.video ? "play.fill":"photo")
                                            .font(.caption.bold()).foregroundStyle(.white).padding(7)
                                            .background(.black.opacity(0.63),in:Capsule()).padding(10)
                                    }
                                VStack(alignment:.leading,spacing:6){
                                    Text(entry.title).font(.headline).foregroundStyle(ink).lineLimit(1)
                                    Text(entry.goal).lineLimit(2,reservesSpace:true).font(.callout).foregroundStyle(.secondary)
                                    ForEach(posts.statuses(entry)){job in
                                        Text(job.target.rawValue+" · "+job.visibleStatus).font(.caption.bold()).foregroundStyle(job.observation?.outcome.color ?? iris)
                                    }
                                    HStack{
                                        Text(entry.date.formatted(date:.abbreviated,time:.omitted)).foregroundStyle(.secondary)
                                        Spacer();Text("查看与发布  ↗").foregroundStyle(iris)
                                    }.font(.caption)
                                }.padding(13)
                            }.background(surface,in:RoundedRectangle(cornerRadius:16))
                             .clipShape(RoundedRectangle(cornerRadius:16))
                        }.buttonStyle(.plain)
                    }
                }
            }
            }
        }
        .onAppear{
            if posts.browseMovies {reset();moviesOnly=true;posts.browseMovies=false}
        }
        .task(id:revision){
            let originals=await Exhibit.collect(studio.jobs,root:Project.library,film:feed.item)
            let books=director.resourceBooks
            let (result,index)=await Task.detached{
                let entries=GalleryFolder.supplement(books,entries:originals)
                return (entries,GalleryFolder.build(books,entries:entries))
            }.value
            if !Task.isCancelled {folders=index;entries=result;loading=false;await posts.indexLegacy(result)}
        }
        .onChange(of:studio.jobs.map{"\($0.id)-\($0.cursor)-\($0.boardReady==true)-\($0.completed)"}){_,_ in revision+=1}
        .onChange(of:director.resourceBooks.map(\.exports)){_,_ in revision+=1}
        .onChange(of:feed.item.map{"\($0.title)-\($0.actors)-\($0.boards)-\($0.videos)-\($0.done)"}){_,_ in revision+=1}
        .sheet(item:$open,onDismiss:{revision+=1}){entry in
            GalleryDetail(director:director,entry:entry,filter:filter,posts:posts,studio:studio,all:entries.first{$0.id==entry.id} ?? entry){studio.tab=3}
        }
    }
}

struct GalleryDetail:View {
    let director:Director?
    let entry:Exhibit
    @ObservedObject var posts:PublisherStore
    let studio:Studio
    let all:Exhibit
    @State private var shotSource:ShotSource?
    private func sourceForEdit()->ShotSource? {
        if let p=studio.jobs.first(where:{$0.id.uuidString==entry.id}) {return ShotSource(p)}
        if let movie=all.assets.first(where:{$0.video && $0.label=="成片"}){
            return studio.archivedSource(movie.url.deletingLastPathComponent())
        }
        return nil
    }
    @State private var editingVideo=false
    @State private var edited:ExhibitAsset?
    let proceed:()->Void
    @Environment(\.dismiss) var dismiss
    @State private var selected:ExhibitAsset
    @State private var photos=[URL]()
    @State private var replace=false
    @State private var target:Destination?
    @State private var error=""
    init(director:Director?=nil,entry:Exhibit,filter:Int,posts:PublisherStore,studio:Studio,all:Exhibit,proceed:@escaping ()->Void){
        self.director=director;self.entry=entry;self.posts=posts;self.studio=studio;self.all=all;self.proceed=proceed
        _selected=State(initialValue:entry.assets.first(where:{filter==0 || $0.video==(filter==1)}) ?? entry.assets[0])
    }
    var body:some View {
        VStack(alignment:.leading,spacing:11){
            HStack{
                Text(entry.title).font(.title2.bold())
                Text(selected.label).foregroundStyle(iris)
                Spacer()
                if let source=sourceForEdit(){
                    Button("分镜编辑与剪辑合成"){shotSource=source}.disabled(studio.busy)
                }
                if let director,selected.video {
                    GalleryAssetAcceptance(director:director,studio:studio,url:selected.url)
                }
                Button("评价"){dismiss();Evo.openFile(studio,selected.url)}
                Button("定位文件"){NSWorkspace.shared.activateFileViewerSelecting([selected.url])}
                Button("关闭"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            HStack(spacing:16){
                Group{
                    if selected.video {GalleryPlayer(url:selected.url).id(selected.url)}
                    else{GalleryImage(file:selected,pixels:1920)}
                }.frame(maxWidth:.infinity,maxHeight:.infinity).background(.black).clipShape(RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:8){
                    Text(entry.caption).bold()
                    ScrollView{Text(entry.goal).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
                    Text(entry.source).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }.frame(width:210)
            }
            ScrollView(.horizontal){
                LazyHStack(spacing:8){
                    ForEach(entry.assets+(edited.map{[$0]} ?? [])){item in
                        Button{selected=item}label:{
                            GalleryImage(file:item,pixels:240).frame(width:98,height:64).clipped()
                                .overlay(alignment:.bottomLeading){Text(item.label).font(.caption2).foregroundStyle(.white).padding(3).background(.black.opacity(0.7))}
                                .overlay(alignment:.topTrailing){
                                    if let i=photos.firstIndex(of:item.url){
                                        Text(String(i+1)).font(.caption.bold()).foregroundStyle(.white).padding(5).background(iris,in:Circle())
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius:8))
                                .overlay(RoundedRectangle(cornerRadius:8).stroke(selected.id==item.id ? iris:.clear,lineWidth:3))
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(height:78)
            HStack{
                if selected.video{
                    Button("自动剪辑"){editingVideo=true}
                    Menu("选择视频平台"){
                        ForEach([Destination.douyin,.bili,.red]){t in Button(t.rawValue){request(t)}}
                    }.frame(width:155)
                    Button("转小红书图文"){request(.album)}
                    Spacer()
                    Button("多平台发布"){request(nil)}.solid()
                }else{
                    let included=photos.contains(selected.url)
                    Button(included ? "从组图移除":"加入组图"){
                        if included {photos.removeAll{$0==selected.url}}else{photos.append(selected.url)}
                    }.disabled(!included && photos.count>=9)
                    if !photos.isEmpty {Button("清空组图"){photos=[]}}
                    Spacer()
                    Button("发布当前图片"){request(.album)}
                    if !photos.isEmpty {Button("发布组图 · \(photos.count)/9"){request(.album,group:true)}.solid()}
                }
            }.disabled(posts.busy)
            Text(posts.busy ? "发布中心正在准备其他作品，请稍后再试。":"进入发布中心后可编辑文案、选择平台并预览。此处不会上传或公开作品。")
                .font(.callout).foregroundStyle(.secondary)
        }.padding(20).frame(width:820,height:565)
        .sheet(item:$shotSource){source in
            ShotEditor(source:source,studio:studio,start:source.clips.firstIndex(of:selected.url) ?? source.boards.firstIndex(of:selected.url) ?? 0){dismiss()}
        }
        .sheet(isPresented:$editingVideo){
            GalleryEditor(asset:selected,entry:all,studio:studio){url in
                let edit=ExhibitAsset(url:url,label:"剪辑成片")
                edited=edit;selected=edit
            }
        }
        .alert("替换发布中心当前的编辑内容？",isPresented:$replace){
            Button("取消",role:.cancel){}
            Button("替换并继续"){transfer()}
        }message:{Text("未保存的文案将被替换，已保存的发布包和任务不受影响。")}
        .alert("无法准备发布",isPresented:Binding(get:{!error.isEmpty},set:{if !$0{error=""}})){
            Button("知道了"){error=""}
        }message:{Text(error)}
    }
    @State private var group=false
    func request(_ platform:Destination?,group:Bool=false){
        self.group=group;target=platform
        if !posts.urls.isEmpty {replace=true}else{transfer()}
    }
    func transfer(){
        let files=group ? photos:[selected.url]
        do {
            var source=entry
            if let edited,edited.id==selected.id {
                source=Exhibit(id:entry.id,title:entry.title,date:entry.date,source:"发布前剪辑",goal:entry.goal,caption:entry.caption,assets:[edited])
            }
            try posts.useExhibit(source,files:files,target:target)
            dismiss();proceed()
        }catch{self.error=error.localizedDescription}
    }
}

@MainActor extension PublisherStore {
    func useExhibit(_ entry:Exhibit,files:[URL],target:Destination?)throws{
        guard !busy,!blocked else{throw Issue("发布中心暂不可用。")}
        let media=files.compactMap{file in entry.assets.first{
            file.isFileURL && $0.url.resolvingSymlinksInPath().path==file.resolvingSymlinksInPath().path && $0.available
        }}
        guard let first=media.first,media.count==files.count,Set(media.map(\.id)).count==files.count,
              first.video ? files.count==1 : (target == .album && files.count<=9 && !media.contains(where:\.video))
        else{throw Issue("请检查文件是否存在。一次可选一个视频或最多九张图片。")}
        use(media.map(\.url),movie:first.video,description:entry.goal)
        if first.video && entry.source=="发布前剪辑" {
            let poster=first.url.deletingLastPathComponent().appendingPathComponent("封面.jpg")
            if FileManager.default.fileExists(atPath:poster.path){cover=poster}
        }
        if let target {targets=[target];selected=target}
    }
}

extension PublisherStore {
    func statuses(_ entry:Exhibit)->[PostJob] {
        let paths=Set(entry.assets.map{$0.url.standardizedFileURL.path})
        return book.jobs.filter {job in
            let files=job.originals ?? legacy[job.fingerprint].map{[$0]} ?? []
            return job.stage != .cancelled && files.contains{paths.contains($0.standardizedFileURL.path)}
        }
    }
    func indexLegacy(_ entries:[Exhibit])async {
        var keys=Set(book.jobs.filter{$0.originals==nil && legacy[$0.fingerprint]==nil && $0.stage != .cancelled}.map{$0.fingerprint})
        for entry in entries {
            for file in entry.assets where file.video {
                if Task.isCancelled || keys.isEmpty{return}
                guard book.jobs.contains(where:{keys.contains($0.fingerprint) && (entry.title.contains($0.copy.title) || file.url.lastPathComponent.contains($0.copy.title))}) else{continue}
                let src=PostSource(urls:[file.url],movie:true,adapt:false,cover:nil,ai:false,targets:[.bili],drafts:[:],date:Date())
                if let key=try? await src.key(),keys.remove(key) != nil {legacy[key]=file.url}
            }
        }
    }
}

private struct GalleryAssetAcceptance:View {
    @ObservedObject var director:Director
    let studio:Studio
    let url:URL
    var body:some View {
        let targets=director.galleryDecisions(url)
        if targets.count==1,let target=targets.first {
            GalleryAcceptButton(director:director,studio:studio,item:target)
        }else if targets.count>1 {
            Text("多镜共用，请到分集版本卡验收").font(.caption)
        }
    }
}
