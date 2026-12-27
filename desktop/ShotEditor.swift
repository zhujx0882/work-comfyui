import SwiftUI
import AVFoundation

struct ShotRevision:Codable {
    let source:String
    let selected:[Int]
    let redraw:[Int]
    var summary:String {
        if selected.isEmpty {return "本机剪辑 · 来自 "+source}
        return "来自 "+source+" · 重做第 "+selected.map{String($0+1)}.joined(separator:"、")+" 镜"
    }
}

extension Project {
    // cursor always points to the next cloud job, or to local assembly.
    mutating func skipReusedShots(){
        guard let revision,receipt==nil else{return}
        while cursor<shots.count && !revision.selected.contains(cursor) {cursor+=1}
        if usesBoards,cursor<shots.count,!revision.redraw.contains(cursor){boardReady=true}
    }
    var remainingShots:Int {
        revision?.selected.filter{$0>=cursor}.count ?? (shots.count-cursor)
    }
    func validateRevision()throws {
        guard let revision else{return}
        let selected=Set(revision.selected)
        if let cuts {try ShotCut.check(cuts,count:shots.count,seconds:totalSeconds)}
        guard (!selected.isEmpty || (completed && cursor==shots.count)),selected.isSubset(of:Set(shots.indices)),
              Set(revision.redraw).isSubset(of:selected),api==nil,png != true,
              cursor==shots.count || selected.contains(cursor) else{throw Issue("重做记录不完整，请从原版重新选择镜头。")}
        for i in shots.indices {
            if i<cursor || !selected.contains(i) {
                guard ExhibitAsset(url:clip(i),label:"").available else{throw Issue("第 \(i+1) 镜复用文件缺失，已停止提交。")}
            }
            if usesBoards && (!revision.redraw.contains(i) || i<cursor || (cursor==i && boardReady==true)) {
                guard ExhibitAsset(url:board(i),label:"").available else{throw Issue("缺少第 \(i+1) 镜首帧，请从原版选择重画。")}
            }
        }
    }
}

struct ShotSource:Identifiable {
    let base:Project
    let legacy:Bool
    let name:String
    let clips:[URL]
    let boards:[URL]
    var id:UUID {base.id}
    var partial:Bool {clips.count<base.shots.count}
    var seconds:Int {min(base.totalSeconds,clips.count==1 && base.shots.count==1 ? 15:clips.count*5)}
    var prompts:[String] {Array(base.shots.prefix(clips.count))}
    init?(_ p:Project){
        guard p.api==nil,p.png != true,p.cursor>0,p.cursor<=p.shots.count else{return nil}
        legacy=false;base=p;name=p.prefix
        clips=(0..<p.cursor).map(p.clip)
        boards=p.usesBoards ? (0..<p.cursor).map(p.board):[]
    }
    // Older FilmRunner batches have numbered local clips, boards and an ordered manifest.
    init?(folder:URL,address:String,cloudID:String?){
        struct Manifest:Decodable {
            struct Row:Decodable {let index:Int;let prompt:String}
            let seconds,width,height:Int
            let shots:[Row]
        }
        let manifest=folder.appendingPathComponent("镜头清单.json")
        guard let data=try? Data(contentsOf:manifest),data.count<5_000_000,
              let m=try? JSONDecoder().decode(Manifest.self,from:data),
              (1...600).contains(m.seconds),m.shots.count==(m.seconds+4)/5,
              VideoFormat(rawValue:m.width)?.height==m.height,
              m.shots.enumerated().allSatisfy({$0.element.index==$0.offset+1 && !$0.element.prompt.clean.isEmpty}) else{return nil}
        legacy=true;name=folder.lastPathComponent
        clips=m.shots.map{folder.appendingPathComponent(String(format:"片段/%02d.mp4",$0.index))}
        boards=m.shots.map{folder.appendingPathComponent(String(format:"分镜图/%02d.png",$0.index))}
        guard clips.allSatisfy({ExhibitAsset(url:$0,label:"").available}) else{return nil}
        var p=Project(address:address,shots:m.shots.map(\.prompt),width:m.width,seconds:m.seconds,mode:"分镜视频")
        p.stillQwen=QwenStill()
        p.cursor=m.shots.count;p.completed=true;p.creationGoal=folder.lastPathComponent;p.cloudID=cloudID
        base=p
    }
    func hasBoard(_ i:Int)->Bool {
        boards.indices.contains(i) && ExhibitAsset(url:boards[i],label:"").available
    }
    func fork(text:[String],selected:Set<Int>,redraw:Set<Int>,cuts:[ShotCut]?=nil)async throws ->Project {
        let fm=FileManager.default
        let timeline=cuts ?? originalCuts
        try ShotCut.check(timeline,count:clips.count,seconds:seconds)
        guard base.motionGuides==nil else{throw Issue("此版本使用了按动作时刻绑定的引导图。请回到分镜修改或重拍，重新核对帧号。")}
        let edits=text.map{$0.clean}
        guard text.count==clips.count,!selected.isEmpty,selected.isSubset(of:Set(clips.indices)),
              redraw.isSubset(of:selected),base.usesBoards || redraw.isEmpty,
              selected.allSatisfy({!edits[$0].isEmpty && edits[$0].count<=16000}),
              seconds>5*(clips.count-1) else{throw Issue("请选中要重做的镜头并补齐提示词，每镜最多 16000 字。")}
        var p=Project(address:base.address,shots:prompts,width:base.width,seconds:seconds,mode:base.mode)
        p.h3Writing=base.h3Writing
        p.shotRoute=base.shotRoute
        p.extraPictures=base.extraPictures;p.visualGuide=base.visualGuide;p.storyAssets=base.storyAssets;p.creationGoal=base.creationGoal;p.adaptation=base.adaptation;p.cloudID=base.cloudID
        p.middleGuide=base.middleGuide;p.nativeFrames=base.nativeFrames;p.endGuide=updatedGuide(timeline)
        p.dispatchInfo=base.dispatchInfo
        p.stillQwen=base.stillQwen
        if p.drawsMiddle,let guide=p.middleGuide {p.middleGuide=EndGuide(file:p.board(0),index:guide.index)}
        if p.drawsEnd,let guide=p.endGuide {p.endGuide=EndGuide(file:p.board(0),index:guide.index)}
        p.cuts=timeline
        p.revision=ShotRevision(source:name,selected:selected.sorted(),redraw:redraw.sorted())
        for i in selected {p.shots[i]=edits[i]}
        if redraw.contains(0),p.dispatchInfo?.text != nil,edits[0] != prompts[0] {
            let updated=edits[0].components(separatedBy:"\n").filter{!$0.hasPrefix("<Picture ")}.joined(separator:"\n")
            let prompt=(p.drawsMiddle ? "Single mid-action pose. ":p.drawsEnd ? "Cinematic final frame. ":"Cinematic opening frame. ")+p.guided(updated)
            p.dispatchInfo?.text=prompt
        }
        try fm.createDirectory(at:p.folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        do {
            if let path=base.picture {
                let from=URL(fileURLWithPath:path)
                guard ExhibitAsset(url:from,label:"").available else{throw Issue("原参考图已移走，请恢复原图再重做。")}
                let local=p.folder.appendingPathComponent("参考图").appendingPathExtension(from.pathExtension)
                try fm.copyItem(at:from,to:local);p.picture=local.path
                if var info=p.dispatchInfo {
                    info.inputs=info.inputs?.map{$0==path ? local.path:$0}
                    p.dispatchInfo=info
                }
            }
            for i in clips.indices {
                try Task.checkCancellation()
                if !selected.contains(i) {
                    guard ExhibitAsset(url:clips[i],label:"").available else{throw Issue("第 \(i+1) 镜缺失，可将该镜一起选中重做。")}
                    let a=AVURLAsset(url:clips[i])
                    guard let track=try await a.loadTracks(withMediaType:.video).first,
                          try await track.load(.timeRange).duration.seconds>=Double(ShotCut.capacity(i,clips.count,seconds))/24 else{throw Issue("第 \(i+1) 镜无法复用，请一起选中重做。")}
                    try fm.copyItem(at:clips[i],to:p.clip(i))
                }
                if base.usesBoards && !redraw.contains(i) {
                    guard hasBoard(i) else{throw Issue("第 \(i+1) 镜缺少首帧，请选中该镜并重画。")}
                    try fm.copyItem(at:boards[i],to:p.board(i))
                }
            }
            p.inheritImageReview(base)
            try p.verifyImages(boardOnly:true)
            p.skipReusedShots()
            p.status="重做草稿 · 待生成 \(selected.count) 镜"
            try p.validateRevision()
            try p.save()
            return p
        }catch{
            try? fm.removeItem(at:p.folder)
            throw error
        }
    }
}

struct ShotCut:Codable,Equatable,Identifiable {
    let index:Int
    var start=0
    var end:Int
    var included=true
    var id:Int {index}
    var frames:Int {included ? end-start:0}
    static func capacity(_ index:Int,_ count:Int,_ seconds:Int)->Int {
        count==1 ? min(15,seconds)*24:min(5,seconds-5*index)*24
    }
    static func full(_ count:Int,_ seconds:Int)->[Self] {
        (0..<count).map{Self(index:$0,end:capacity($0,count,seconds))}
    }
    static func check(_ cuts:[Self],count:Int,seconds:Int)throws {
        guard count>0,seconds>5*(count-1),seconds<=(count==1 ? 15:5*count),cuts.count==count,
              Set(cuts.map(\.index))==Set(0..<count),cuts.contains(where:{$0.included}),
              cuts.allSatisfy({$0.start>=0 && $0.start<$0.end && $0.end<=capacity($0.index,count,seconds)})
        else{throw Issue("剪辑时间线无效，请保留至少一个片段并检查入点和出点。")}
    }
}
extension Array where Element==ShotCut {
    var cutDuration:String {String(format:"%.2f 秒",Double(reduce(0){$0+$1.frames})/24)}
}

extension ShotSource {
    var originalCuts:[ShotCut] {
        if let cuts=base.cuts,(try? ShotCut.check(cuts,count:clips.count,seconds:seconds)) != nil{return cuts}
        return ShotCut.full(clips.count,seconds)
    }
    private func updatedGuide(_ cuts:[ShotCut])->EndGuide? {
        guard let guide=base.endGuide,cuts.count==1,let end=cuts.first?.end,
              end != originalCuts.first?.end else{return base.endGuide}
        return EndGuide(file:guide.file,index:end-1)
    }
    func localExport(_ cuts:[ShotCut])async throws ->Project {
        try ShotCut.check(cuts,count:clips.count,seconds:seconds)
        let fm=FileManager.default
        var p=Project(address:base.address,shots:prompts,width:base.width,seconds:seconds,mode:base.mode)
        p.middleGuide=base.middleGuide;p.nativeFrames=base.nativeFrames;p.endGuide=updatedGuide(cuts)
        p.dispatchInfo=base.dispatchInfo
        p.stillQwen=base.stillQwen
        if p.drawsMiddle,let guide=p.middleGuide {p.middleGuide=EndGuide(file:p.board(0),index:guide.index)}
        if p.drawsEnd,let guide=p.endGuide {p.endGuide=EndGuide(file:p.board(0),index:guide.index)}
        p.motionGuides=base.motionGuides
        p.cuts=cuts;p.extraPictures=base.extraPictures;p.visualGuide=base.visualGuide;p.storyAssets=base.storyAssets;p.creationGoal=base.creationGoal;p.adaptation=base.adaptation
        p.cloudID=base.cloudID;p.cursor=clips.count
        p.revision=ShotRevision(source:name,selected:[],redraw:[])
        try fm.createDirectory(at:p.folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        do {
            if let path=base.picture {
                let from=URL(fileURLWithPath:path)
                let local=p.folder.appendingPathComponent("参考图").appendingPathExtension(from.pathExtension)
                if ExhibitAsset(url:from,label:"").available {
                    try fm.copyItem(at:from,to:local);p.picture=local.path
                    if var info=p.dispatchInfo {
                        info.inputs=info.inputs?.map{$0==path ? local.path:$0}
                        p.dispatchInfo=info
                    }
                }else {p.picture=path}
            }
            for i in clips.indices {
                try Task.checkCancellation()
                guard ExhibitAsset(url:clips[i],label:"").available else{throw Issue("第 \(i+1) 镜源文件缺失。")}
                try fm.copyItem(at:clips[i],to:p.clip(i))
                if hasBoard(i){try fm.copyItem(at:boards[i],to:p.board(i))}
            }
            p.inheritImageReview(base)
            try await Film.assemble(clips.indices.map(p.clip),width:p.width,seconds:seconds,cuts:cuts,destination:p.finalURL)
            p.completed=true;p.status="本机剪辑完成 · "+cuts.cutDuration
            try p.save()
            return p
        }catch{try? fm.removeItem(at:p.folder);throw error}
    }
}

@MainActor extension Studio {
    func archivedSource(_ folder:URL)->ShotSource? {
        let endpoint=client?.root.absoluteString ?? (managed ? Self.loop:address)
        return ShotSource(folder:folder,address:endpoint,cloudID:managed ? boundID:nil)
    }
    func prepareCharacter(quality:AssetQuality = .two)throws {
        let subject=assets.roles.clean.isEmpty ? visualGuide.clean:assets.roles.clean
        guard (ready || managed),!subject.isEmpty else{throw Issue("请先填写人物设定并检查云端连接。")}
        let prompt="Character reference, one consistent identity, full-length neutral pose, clean background, natural light, no typography. "+subject
        var p=Project(address:client?.root.absoluteString ?? Self.loop,shots:[prompt],width:width,mode:"文生图")
        if !ready || (managed && connectedHost != nil && connectedHost==(try? cloudAPI().account.binding)){p.cloudID=boundID}
        let format=quality.format("角色")
        p.png=true;p.stillFormat=format;p.creationGoal=subject
        p.stillQwen=QwenStill(stillExclusions)
        p.api=try json(format.graph(prompt,seed:Int.random(in:1...2147483647),qwen:p.qwen))
        pending=p
    }
}

struct ShotPlan:Codable {
    var text:[String]
    var selected=Set<Int>()
    var redraw=Set<Int>()
    var cuts:[ShotCut]
    static func file(_ source:ShotSource)->URL {
        let key=source.legacy ? source.name:source.id.uuidString
        return Project.library.appendingPathComponent("剪辑草稿").appendingPathComponent(key+".json")
    }
    static func load(_ source:ShotSource)->ShotPlan {
        if let data=try? Data(contentsOf:file(source)),let d=try? JSONDecoder().decode(Self.self,from:data),
           d.text.count==source.clips.count,d.redraw.isSubset(of:d.selected),d.selected.isSubset(of:Set(d.text.indices)),
           (try? ShotCut.check(d.cuts,count:d.text.count,seconds:source.seconds)) != nil {return d}
        return ShotPlan(text:source.prompts,cuts:source.originalCuts)
    }
    func save(_ source:ShotSource)throws {
        let url=Self.file(source)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(self).write(to:url,options:.atomic)
    }
}

struct ShotEditor:View {
    let source:ShotSource
    @ObservedObject var studio:Studio
    let closeParent:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var plan:ShotPlan
    @State private var current:Int
    @State private var slicing=false
    @State private var showFrame=false
    @State private var confirm=false
    @State private var info=""
    init(source:ShotSource,studio:Studio,start:Int=0,closeParent:@escaping ()->Void={}){
        self.source=source;self.studio=studio;self.closeParent=closeParent
        _plan=State(initialValue:ShotPlan.load(source))
        _current=State(initialValue:source.clips.indices.contains(start) ? start:0)
    }
    private var position:Int {plan.cuts.firstIndex{$0.index==current} ?? 0}
    private var part:ShotCut {plan.cuts[position]}
    private var maxFrame:Int {ShotCut.capacity(current,source.clips.count,source.seconds)}
    private var included:Int {plan.cuts.filter(\.included).count}
    private var canLaunch:Bool {
        if let id=source.base.cloudID {return studio.managed && studio.boundID==id}
        return studio.ready && source.base.address==studio.client?.root.absoluteString
    }
    private func select(_ i:Int,_ yes:Bool){
        if yes {plan.selected.insert(i);if source.base.usesBoards && !source.hasBoard(i){plan.redraw.insert(i)}}
        else {plan.selected.remove(i);plan.redraw.remove(i)}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text(source.name).font(.title3.bold()).lineLimit(1)
                Spacer()
                Picker("操作",selection:$slicing){
                    Text("分镜编辑").tag(false)
                    Text("剪辑合成").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width:224)
                Spacer()
                Button("保存草稿"){save()}
                Button("关闭"){dismiss()}
            }
            if source.partial {
                Text("只处理已下载的前 \(source.clips.count) 镜，导出独立预览版。原任务和剩余镜头保持不变。").foregroundStyle(.orange)
            }
            HStack(alignment:.top,spacing:16) {
                timeline.frame(width:255)
                VStack(alignment:.leading,spacing:10){
                    HStack {
                        Text("第 \(current+1) 镜").font(.headline)
                        Text("成片顺序 \(position+1)").foregroundStyle(.secondary)
                        Spacer()
                        if source.hasBoard(current) && !slicing {
                            Button(showFrame ? "看片段":"看分镜图"){showFrame.toggle()}
                        }
                    }
                    Group {
                        if !slicing && showFrame && source.hasBoard(current) {
                            GalleryImage(file:ExhibitAsset(url:source.boards[current],label:"首帧"),pixels:1100)
                        } else {
                            GalleryPlayer(url:source.clips[current],cut:slicing ? part:nil).id(current)
                        }
                    }.frame(maxWidth:.infinity).frame(height:228).background(.black).clipShape(RoundedRectangle(cornerRadius:12))
                    if slicing {trimPanel} else {promptPanel}
                }
            }
            Divider()
            HStack {
                VStack(alignment:.leading){
                    Text("\(included) 段 · \(plan.cuts.cutDuration) · \(source.base.formatLabel)").bold()
                    Text(info.isEmpty ? "另存新版，原片保留。已选重做 \(plan.selected.count) 镜。":info).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("仅剪辑导出"){run(false)}.disabled(studio.busy || included==0)
                    .help("使用当前原片，按时间线导出，不调用云端")
                Button("重做并合成…"){confirm=true}.solid()
                    .disabled(studio.busy || included==0 || plan.selected.isEmpty || !canLaunch)
            }
            if !canLaunch {Text("重做需连接原网关或绑定原优云实例。剪辑导出不需要联网。").font(.caption).foregroundStyle(.secondary)}
        }.padding(20).frame(width:880,height:645).preferredColorScheme(.dark).tint(iris)
        .alert("确认重做并合成新版？",isPresented:$confirm){
            Button("取消",role:.cancel){}
            Button("确认生成"){run(true)}
        }message:{
            Text("重做第 "+plan.selected.sorted().map{String($0+1)}.joined(separator:"、")+" 镜。生成 \(plan.selected.count) 段视频，重画 \(plan.redraw.count) 张首帧。向原网关发送所选提示词及相应图片。项目引导帧会发送缩图给图文模型复核。可能启动优云并产生费用。按当前时间线合成，不自动发布。")
        }
    }
    private var timeline:some View {
        VStack(alignment:.leading){
            Text("片段顺序").font(.headline)
            ScrollView {
                LazyVStack(spacing:6){
                    ForEach(plan.cuts){item in
                        let i=item.index
                        Button{current=i;showFrame=false}label:{
                            HStack(spacing:9){
                                GalleryImage(file:ExhibitAsset(url:source.clips[i],label:"片段"),pixels:180)
                                    .frame(width:83,height:50).clipShape(RoundedRectangle(cornerRadius:7))
                                VStack(alignment:.leading,spacing:4) {
                                    Text("镜头 \(i+1) · "+String(format:"%.2fs",Double(item.frames)/24)).font(.callout.bold())
                                    Text(!item.included ? "已移出成片":plan.selected.contains(i) ? "将重新生成":plan.text[i])
                                        .lineLimit(1).font(.caption).foregroundStyle(plan.selected.contains(i) ? iris:.secondary)
                                }
                                Spacer(minLength:0)
                            }.padding(7).background(current==i ? iris.opacity(0.13):soft,in:RoundedRectangle(cornerRadius:10))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    private var promptPanel:some View {
        VStack(alignment:.leading,spacing:7){
            HStack {
                Toggle("重做此镜",isOn:Binding(get:{plan.selected.contains(current)},set:{select(current,$0)}))
                if source.base.usesBoards {
                    Toggle("重画首帧",isOn:Binding(get:{plan.redraw.contains(current)},set:{value in
                        if value {select(current,true);plan.redraw.insert(current)}else{plan.redraw.remove(current)}
                    })).disabled(!source.hasBoard(current))
                }
                Spacer()
                Button("还原本镜"){plan.text[current]=source.base.shots[current];select(current,false)}
            }
            TextEditor(text:Binding(get:{plan.text[current]},set:{value in
                plan.text[current]=value;select(current,true);info=""
            })).font(.body).padding(4).overlay(RoundedRectangle(cornerRadius:7).stroke(.quaternary))
                .frame(height:112).id(current)
            Text(source.base.usesBoards ? "默认沿用分镜图。重画时第一行用于绘图，其余行描述动作与运镜。":"修改提示词会自动选中。也可保留原文，勾选重做此镜。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var trimPanel:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Button("前移"){let i=position;plan.cuts.swapAt(i,i-1)}.disabled(position==0)
                Button("后移"){let i=position;plan.cuts.swapAt(i,i+1)}.disabled(position+1==plan.cuts.count)
                Button(part.included ? "移出成片":"恢复片段"){plan.cuts[position].included.toggle()}
                Spacer()
                Button("恢复完整时长"){plan.cuts[position].start=0;plan.cuts[position].end=maxFrame}
            }
            trimSlider(true)
            trimSlider(false)
            Text("按 24 帧/秒裁剪，同步保留片段音频。仅剪辑导出使用原视频，不生成新画面。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func trimSlider(_ start:Bool)->some View {
        HStack{
            Text(start ? "入点":"出点")
            Slider(value:Binding(get:{Double(start ? part.start:part.end)},set:{value in
                if start {plan.cuts[position].start=min(Int(value),part.end-1)}
                else {plan.cuts[position].end=max(Int(value),part.start+1)}
            }),in:0...Double(maxFrame),step:1)
            Text(String(format:"%.2f 秒",Double(start ? part.start:part.end)/24)).monospacedDigit().frame(width:78)
        }
    }
    private func save(){
        do{try plan.save(source);info="草稿已保存到本机"}catch{info=error.localizedDescription}
    }
    private func run(_ generate:Bool){
        guard !studio.busy else{return}
        let edit=plan,session=studio,origin=source
        do{try edit.save(origin)}catch{info=error.localizedDescription;return}
        dismiss();closeParent()
        session.tab=1
        session.perform(stage:generate ? "片段重拍":"本机剪辑",production:generate) {
            if generate {
                session.status="正在准备选中的镜头"
                let project=try await origin.fork(text:edit.text,selected:edit.selected,redraw:edit.redraw,cuts:edit.cuts)
                session.jobs=Project.read()
                try await session.launch(project)
            }else{
                session.status="正在本机剪辑合成"
                let project=try await origin.localExport(edit.cuts)
                session.jobs=Project.read();session.status=project.status
                NSWorkspace.shared.activateFileViewerSelecting([project.finalURL])
            }
        }
    }
}
