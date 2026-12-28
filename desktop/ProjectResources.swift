import SwiftUI

struct ResourceLink:Identifiable {
    let id:UUID
    let chapter:UUID?
    init(_ book:Drama,_ episode:Int=0) {
        id=book.id
        chapter=book.parts.indices.contains(episode) ? book.parts[episode].id:nil
    }
}

struct ResourceTarget:Identifiable {
    let project:UUID
    let chapter:UUID
    let id:UUID
    let job:UUID?
    let choice:UUID?
    init(_ book:Drama,_ e:Int,_ i:Int) {
        let r=book.parts[e].shots[i]
        project=book.id;chapter=book.parts[e].id;id=r.id;job=r.job;choice=r.choice
    }
}

extension Drama {
    func indices(_ target:ResourceTarget)->(Int,Int)? {
        guard target.project==id,let e=parts.firstIndex(where:{$0.id==target.chapter}),
              let i=parts[e].shots.firstIndex(where:{$0.id==target.id}) else{return nil}
        return (e,i)
    }
    func usedArt(_ part:Chapter)->Set<UUID> {
        var ids=Set(part.shots.flatMap(\.refs))
        for r in part.shots {
            if let speaker=r.speakerID {ids.insert(speaker)}
            if let photo=r.photo {ids.insert(photo)}
            ids.formUnion(pictures(r).map(\.id))
        }
        return ids
    }
    func exportChapters(_ url:URL)->[UUID] {
        let path=url.deletingLastPathComponent().appendingPathComponent("时间线.json")
        guard let data=try? Data(contentsOf:path),
              let rows=try? JSONDecoder().decode([[String:String]].self,from:data) else{return []}
        let chapters=Set(rows.compactMap{$0["chapterID"]})
        let clips=Set(rows.filter{$0["chapterID"]==nil}.compactMap{$0["shot"]})
        return parts.filter{chapters.contains($0.id.uuidString) || $0.shots.contains{clips.contains($0.id.uuidString)}}.map(\.id)
    }
}

@MainActor extension Director {
    var resourceBooks:[Drama] {
        if library.contains(where:{$0.id==book.id}) {return library.map{$0.id==book.id ? book:$0}}
        return saved ? library:[book]+library
    }
    func locate(_ project:UUID,_ chapter:UUID,_ shot:UUID?,step stage:Int)throws {
        guard let item=resourceBooks.first(where:{$0.id==project}),
              let e=item.parts.firstIndex(where:{$0.id==chapter}) else{throw Issue("分集已变动，请重新打开项目资源。")}
        let i=shot.flatMap{id in item.parts[e].shots.firstIndex{$0.id==id}}
        guard shot==nil || i != nil else{throw Issue("原镜头已变动，请重新选择。")}
        if book.id != item.id {try open(item)}
        all=false;episode=e;focus=i ?? 0;step=stage
    }
    func shootOne(_ s:Studio,_ target:ResourceTarget)async throws {
        guard let (e,i)=book.indices(target) else{throw Issue("原镜头已变动，请重新选择。")}
        let r=book.parts[e].shots[i]
        guard r.job==target.job,r.choice==target.choice,r.included,book.sceneSelection?.contains(r.id) != false else{
            throw Issue("镜头状态或选片范围已变化，请重新核对。")
        }
        try await run(s,rows:[(e,i)])
    }
}

struct ProjectResources:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @State private var project:UUID
    @State private var chapter:UUID?
    @State private var section=0
    @State private var localOnly=false
    @State private var requested:ResourceTarget?
    @State private var preview:ExhibitAsset?
    @State private var error=""
    @Environment(\.dismiss) private var dismiss
    init(d:Director,s:Studio,link:ResourceLink){
        self.d=d;self.s=s
        _project=State(initialValue:link.id)
        _chapter=State(initialValue:link.chapter)
    }
    private var book:Drama {d.resourceBooks.first{$0.id==project} ?? d.book}
    private var e:Int {book.parts.firstIndex{$0.id==chapter} ?? 0}
    private var part:Chapter {book.parts[e]}
    private var unit:String {book.long ? "章":"集"}
    private func enter(_ stage:Int,_ id:UUID?=nil,shoot:ResourceTarget?=nil){
        do {
            if d.queueing(s) {
                guard d.book.id==book.id,shoot==nil,let e=d.book.parts.firstIndex(where:{$0.id==part.id}) else{
                    throw Issue("生成中请从当前项目选择其他镜头排队。")
                }
                let i=id.flatMap{key in d.book.parts[e].shots.firstIndex{$0.id==key}}
                guard id==nil || i != nil else{throw Issue("原镜头已变化。")}
                d.browse(e,i ?? 0,whileWorking:true);d.step=stage;s.tab=5;dismiss()
                return
            }
            try d.locate(book.id,part.id,id,step:stage)
            s.tab=5
            dismiss()
            if let shoot {s.perform(stage:"单镜重拍",production:true){try await d.shootOne(s,shoot)}}
        }catch{self.error=error.localizedDescription}
    }
    var body:some View {
        VStack(spacing:16){
            HStack(spacing:14){
                Label("项目资源",systemImage:"film.stack").font(.title2.bold())
                Picker("作品",selection:$project){
                    ForEach(d.resourceBooks){item in
                        Text(item.title+" · "+item.id.uuidString.prefix(5)).tag(item.id)
                    }
                }.labelsHidden().frame(maxWidth:380)
                Spacer()
                Button("完成"){dismiss()}.keyboardShortcut(.cancelAction)
            }.onChange(of:project){chapter=book.parts.first?.id;error=""}
            HStack(alignment:.top,spacing:18){
                chapters.frame(width:204)
                VStack(alignment:.leading,spacing:14){
                    Picker("资源分类",selection:$section){
                        Text("镜头与版本").tag(0);Text("分镜与首帧").tag(1)
                        Text("创作资产").tag(2);Text("导出成片").tag(3)
                    }.pickerStyle(.segmented).labelsHidden()
                    HStack {
                        Text(part.name).font(.title3.bold()).lineLimit(1)
                        Spacer()
                        if section>=2 {Toggle("仅本"+unit,isOn:$localOnly)}
                        Button(["分镜与拍摄","编辑分镜","管理资产","剪辑与导出"][section]){
                            enter(section==3 ? 3:section==2 ? 1:2)
                        }.disabled(d.queueing(s) && d.book.id != book.id)
                    }
                    ScrollView {
                        if section==0 {shots}
                        else if section==1 {boards}
                        else if section==2 {art}
                        else {exports}
                    }.id(part.id.uuidString+String(section))
                }
            }
            if !error.isEmpty {Text(error).foregroundStyle(.orange)}
        }.padding(20).frame(width:1000,height:620).background(graphite).preferredColorScheme(.dark).tint(iris)
        .sheet(item:$preview){item in
            VStack(alignment:.leading){
                HStack{Text(item.label).bold();Spacer();Button("关闭"){preview=nil}.keyboardShortcut(.cancelAction)}
                if item.video {GalleryPlayer(url:item.url,playOnOpen:true)}else{GalleryImage(file:item,pixels:1440)}
            }.padding(16).frame(width:800,height:520).background(graphite)
        }
        .alert(requested?.job==nil ? "只生成这一镜？":"核对并续跑这一镜？",
               isPresented:Binding(get:{requested != nil},set:{if !$0{requested=nil}}),presenting:requested){target in
            Button("取消",role:.cancel){}
            Button("确认"){enter(2,target.id,shoot:target)}
        }message:{target in
            if let (ep,i)=book.indices(target) {
                Text(book.parts[ep].name+" · 第 \(i+1) 镜 · "+book.previewSchedule([(ep,i)]).routeSummary([(ep,i)])+"\n可能开启优云并计费。已有任务先核对，成功后选用新版本，旧片保留。"+(book.retry ? "明确失败最多额外重试 3 次。":""))
            }
        }
    }
    private var chapters:some View {
        VStack(alignment:.leading,spacing:12){
            Text("\(book.parts.count) "+unit+" · "+(book.long ? "长视频":book.quick==true ? "快速成片":"连续短剧"))
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing:8){
                    ForEach(book.parts.indices,id:\.self){n in
                        let ch=book.parts[n]
                        Button{chapter=ch.id;error=""}label:{
                            VStack(alignment:.leading,spacing:8){
                                Text(ch.name).bold().lineLimit(2)
                                Text("\(ch.shots.count) 镜 · \(ch.shots.reduce(0){$0+$1.takes.count}) 个版本").font(.caption)
                            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                                .foregroundStyle(e==n ? graphite:ink)
                                .background(e==n ? iris:surface,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    private func placeholder(_ title:String)->some View {
        Text(title).foregroundStyle(.secondary).padding(30).frame(maxWidth:.infinity)
    }
    private func thumb(_ file:ExhibitAsset?,width:CGFloat)->some View {
        Button{if let file,file.available {preview=file}}label:{
            ZStack{
                if let file,file.available {
                    GalleryImage(file:file,pixels:450)
                    if file.video {Image(systemName:"play.circle.fill").font(.title).foregroundStyle(.white).shadow(radius:4)}
                }else{Image(systemName:"film").foregroundStyle(.secondary)}
            }.frame(width:width,height:width*9/16).background(graphite).clipShape(RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).disabled(file?.available != true).help(file?.label ?? "暂无预览")
    }
    private var shots:some View {
        LazyVStack(spacing:10) {
            if part.shots.isEmpty {placeholder("本"+unit+"还没有镜头，可前往分镜与拍摄编排。")}
            ForEach(part.shots.indices,id:\.self){i in
                let r=part.shots[i]
                HStack(spacing:14){
                    thumb(r.media.map{ExhibitAsset(url:$0.url,label:"第 \(i+1) 镜")},width:144)
                    VStack(alignment:.leading,spacing:8) {
                        HStack {
                            Text("第 \(i+1) 镜").font(.headline)
                            Text(String(format:"%.2f 秒",Double(r.frames)/24)).foregroundStyle(.secondary)
                            Spacer()
                            Text(r.included ? r.stage(book.fresh(e,i)):"未入选").foregroundStyle(iris)
                        }
                        Text(r.scene.clean.isEmpty ? r.prompt:r.scene+" · "+r.prompt).lineLimit(2).font(.callout)
                        HStack {
                            Menu("\(r.takes.count) 个版本"){
                                ForEach(r.takes.indices.reversed(),id:\.self){j in
                                    let item=ExhibitAsset(url:r.takes[j].url,label:"第 \(i+1) 镜 · 版本 \(j+1)")
                                    Button((r.takes[j].id==r.choice ? "✓ ":"")+"预览版本 \(j+1)"){preview=item}.disabled(!item.available)
                                }
                            }.frame(width:112).disabled(r.takes.isEmpty)
                            Spacer()
                            Button(d.queueing(s) ? "查看分镜":"修改分镜"){enter(2,r.id)}
                                .disabled(d.queueing(s) && d.book.id != book.id)
                            Button("剪辑"){enter(3,r.id)}.disabled(d.queueing(s) && d.book.id != book.id)
                            if d.queueing(s),d.book.id==book.id {
                                InlineOrder(d:d,s:s,line:d.productionLine,orders:[ProductionOrder(book,.video(SingleCapture(book,e,i)))],
                                            label:r.takes.isEmpty ? "排队拍摄":"排队重拍")
                                    .disabled(book.sceneSelection?.contains(r.id)==false)
                            }else{
                                Button(r.job != nil ? "核对续跑…":r.takes.isEmpty ? "生成此镜…":"重拍此镜…"){
                                    requested=ResourceTarget(book,e,i)
                                }.disabled(d.queueing(s) || !r.included || book.sceneSelection?.contains(r.id)==false)
                            }
                        }
                    }
                }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:12))
            }
        }
    }
    private var boards:some View {
        let jobs=Dictionary(grouping:s.jobs,by:\.id)
        var images=[ExhibitAsset]()
        for (index,r) in part.shots.enumerated() {
            let name="第 \(index+1) 镜"
            for g in book.guides ?? [] where g.recipe.target==r.id || g.id==r.guideID {
                if let url=g.image {images.append(ExhibitAsset(url:url,label:name+" · "+(g.id==r.guideID ? "已选辅助图":"预演候选")))}
            }
            if let url=r.middleGuide?.file {images.append(ExhibitAsset(url:url,label:name+" · 中间关键帧"))}
            if let url=r.lastFrame {images.append(ExhibitAsset(url:url,label:name+" · 目标尾帧"))}
            if let url=r.firstFrame {images.append(ExhibitAsset(url:url,label:name+" · 指定首帧"))}
            let ids=r.relatedJobs
            for (j,id) in ids.enumerated() {
                guard let job=jobs[id]?.first else{continue}
                if job.usesBoards {images.append(ExhibitAsset(url:job.board(0),label:name+(job.drawsMiddle ? " · 中间站位帧 ":job.drawsEnd ? " · 目标尾帧 ":" · 分镜 ")+String(j+1)))}
                else if let path=job.picture,job.mode=="首帧视频" {
                    let url=URL(fileURLWithPath:path)
                    if url != r.firstFrame {images.append(ExhibitAsset(url:url,label:name+" · 首帧 \(j+1)"))}
                }
            }
        }
        return files(images.filter(\.available),"本"+unit+"还没有独立的分镜图或首帧。参考图可在创作资产中查看。")
    }
    private var art:some View {
        let used=book.usedArt(part)
        let items=book.art.filter{!localOnly || used.contains($0.id)}
        return LazyVStack(spacing:8){
            if items.isEmpty {placeholder(localOnly ? "本"+unit+"暂无关联资产。":"此项目暂无资产。")}
            ForEach(items){asset in
                HStack(spacing:14){
                    thumb(asset.image.map{ExhibitAsset(url:$0,label:asset.name)},width:116)
                    VStack(alignment:.leading,spacing:6){
                        Text(asset.kind+" · "+asset.name).bold()
                        Text(asset.detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        if let voice=asset.qwenSpeaker ?? asset.speaker {Text("音色 · "+voice).font(.caption)}
                    }
                    Spacer()
                    if used.contains(asset.id){Text("本"+unit+"使用").font(.caption).foregroundStyle(iris)}
                    if let url=asset.image {Button("定位"){NSWorkspace.shared.activateFileViewerSelecting([url])}}
                }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:12))
            }
        }
    }
    private var exports:some View {
        let items=book.exports.reversed().compactMap{url -> ExhibitAsset? in
            let ids=book.exportChapters(url)
            guard !localOnly || ids.contains(part.id) else{return nil}
            let names=book.parts.filter{ids.contains($0.id)}.map(\.name)
            let title=names.isEmpty ? "历史导出":names.joined(separator:"、")
            return ExhibitAsset(url:url,label:title)
        }
        return files(items,"暂无对应成片，可在剪辑与导出中合成。")
    }
    private func files(_ items:[ExhibitAsset],_ empty:String)->some View {
        VStack(alignment:.leading){
            if items.isEmpty {placeholder(empty)}
            LazyVGrid(columns:[GridItem(.adaptive(minimum:206),spacing:12)],spacing:14){
                ForEach(items.indices,id:\.self){i in
                    let item=items[i]
                    VStack(alignment:.leading,spacing:8){
                        thumb(item,width:196)
                        Text(item.label).bold().lineLimit(2).help(item.label)
                        HStack {
                            if let date=(try? item.url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate {
                                Text(date.formatted(date:.numeric,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(item.available ? "定位":"文件缺失"){
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                            }.disabled(!item.available)
                        }
                    }.padding(10).background(surface,in:RoundedRectangle(cornerRadius:12))
                }
            }
        }
    }
}
