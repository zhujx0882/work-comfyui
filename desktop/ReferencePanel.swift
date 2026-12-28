import SwiftUI
import UniformTypeIdentifiers

struct GuideButton:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let e:Int,i:Int
    var primary:UUID?
    @State private var show=false
    var body:some View {
        Button {show=true} label:{
            Label(primary==nil ? "参考图工作台":"增强参考图",systemImage:"rectangle.on.rectangle.angled")
        }.tint(iris).help(primary==nil ? "制作参考图，或按镜头版本查看 AddGuide 实际引导帧":"人像多角度、双图一致性、换装与高清放大")
        .sheet(isPresented:$show) {
            ReferencePanel(d:d,s:s,e:e,i:i,first:primary,showHistory:primary==nil)
                .frame(width:900,height:620).background(graphite).tint(iris)
        }
    }
}

private struct GuideRequest:Identifiable {
    let id=UUID()
    let recipes:[GuideRecipe]
    var resume:UUID?
}
struct ReferencePanel:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let e:Int,i:Int
    @State var first:UUID?
    var showHistory=true
    @State private var second:UUID?
    @State var mode=GuideKind.angle
    @State var viewPins=false
    @State private var garment:URL?
    @State private var painter:MaskSource?
    @State private var painted:GuideInput?
    @State private var strokes=[MaskStroke]()
    @State private var compare=false
    @State private var sceneRequest:WardrobeScope?
    @State private var angle=PortraitView.left
    @State private var set=false
    @State private var amount=1
    @State private var noteText=""
    @State private var warning=""
    @State private var original:String?
    @State private var request:GuideRequest?
    @State private var keyframes=[ReferenceMedia.Frame]()
    @State private var keyIndex:Int?
    @State private var selected:UUID?
    @Environment(\.dismiss) private var dismiss

    private var shot:Reel? {
        guard d.book.parts.indices.contains(e),d.book.parts[e].shots.indices.contains(i) else{return nil}
        return d.book.parts[e].shots[i]
    }
    @ViewBuilder private var workspace:some View {
            Picker("方式",selection:$mode) {
                ForEach(GuideKind.allCases,id:\.self){Text($0.rawValue).tag($0)}
            }.pickerStyle(.segmented).labelsHidden()
            HStack(alignment:.top,spacing:16) {
                ScrollView{VStack(alignment:.leading,spacing:12){settings}.padding(14)}.frame(width:370).background(soft,in:RoundedRectangle(cornerRadius:16))
                results
                    .alert(item:$sceneRequest) {scope in
                        Alert(title:Text("将换装图用于本场待拍镜头？"),message:Text(scope.message),primaryButton:.default(Text("应用到 \(scope.ids.count) 镜")){
                            s.perform(stage:"换装身份质检") {
                                d.stop=false
                                try await d.reviewGuide(s,scope.guide)
                                try d.book.applyWardrobe(scope.guide,e,i,expected:scope.ids)
                                try d.save()
                            }
                        },secondaryButton:.cancel(Text("取消")))
                    }
            }
            if !warning.isEmpty {Text(warning).foregroundStyle(.orange).lineLimit(2)}
            if s.busy {
                HStack{ProgressView().controlSize(.small);Text(s.status).lineLimit(1);Spacer()
                    if s.directing {Button("暂停后续"){d.stop=true;s.pause=true}}
                }
            }
            if let pending,!d.queueing(s) {
                recovery(pending)
            }else {
                HStack {
                    Text(mode == .wardrobe ? "FLUX.2 Klein · 8 步 · 局部合成":mode == .upscale ? "Real-ESRGAN · 保留原图":(d.book.qwen==nil ? "千问 2.1 Turbo · 8 步":QwenStill.label)+" · 先预览再使用").foregroundStyle(.secondary)
                    Spacer()
                    Button((d.queueing(s) ? "排队生成":"生成")+" \(count) 张候选图…"){attempt{request=GuideRequest(recipes:try plan())}}.solid()
                        .disabled(first==nil || (mode == .pair && second==nil) || (mode == .board && shot==nil) || (mode == .wardrobe && (garment==nil || painted==nil)))
                }
            }
    }
    private var assets:[ArtItem] {
        let all=shot.map{d.book.styledArt($0)} ?? d.book.art
        let ids=Set(shot?.refs ?? [])
        let available=all.filter{$0.kind != "声线" && !$0.needsStandard}
        return available.filter{ids.contains($0.id)}+available.filter{!ids.contains($0.id)}
    }
    private var primaries:[ArtItem] {assets.filter{$0.kind=="角色" || mode == .upscale || mode == .board}}
    private var others:[ArtItem] {assets.filter{$0.id != first}}
    private var records:[GuideRecord] {d.book.guides ?? []}
    private var pending:GuideRecord? {records.first(where:\.pending)}
    private var candidates:[GuideRecord] {records.filter{!$0.pending && (mode != .wardrobe || $0.recipe.kind == .wardrobe)}}
    private var current:GuideRecord? {candidates.first{$0.id==selected} ?? candidates.last}
    private var count:Int {mode == .angle && set ? 5:mode == .board ? amount:1}
    private func selectDefaults(){
        if !primaries.contains(where:{$0.id==first}){first=primaries.first?.id}
        if !others.contains(where:{$0.id==second}){second=mode == .pair ? others.first?.id:nil}
        if mode == .pair && second==nil {second=others.first?.id}
        if mode != .board {keyIndex=nil;amount=1}
        warning=""
    }
    private func attempt(_ f:()throws->Void){
        do{warning="";try f()}catch{warning=error.localizedDescription}
    }
    private func plan()throws->[GuideRecipe] {
        guard let first else{throw Issue("请先绑定可用的标准图。")}
        let book=d.book
        if mode == .wardrobe {
            guard let garment,let painted,let actor=primaries.first(where:{$0.id==first}),painted.matches(actor) else{throw Issue("请选择服装图并为当前角色绘制遮罩。")}
            let folder=FileManager.default.temporaryDirectory
            let mask=try MaskStroke.save(strokes,source:painted.file,folder:folder)
            do {
                return [try book.makeWardrobe(first,garment:garment,mask:mask,shot:shot,instruction:noteText,seed:Int.random(in:1...2147483647))]
            }catch{try? FileManager.default.removeItem(at:mask);throw error}
        }
        if mode == .board,amount>1 {
            return try book.boardBatch(e,i,count:amount,instruction:noteText)
        }
        var ids=[first],frame:URL?
        if mode == .pair || mode == .board {
            if mode == .board,let keyIndex,keyframes.indices.contains(keyIndex) {
                let folder=book.directory.appendingPathComponent("素材")
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let url=folder.appendingPathComponent(UUID().uuidString+".jpg")
                try keyframes[keyIndex].jpeg.write(to:url,options:.atomic)
                frame=url
            }else if let second {ids.append(second)}
        }
        let views:[PortraitView]=mode == .angle && set ? PortraitView.allCases:[angle]
        return try views.map{try book.makeGuide(mode,ids,shot:shot,angle:$0,instruction:noteText,frame:frame)}
    }

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack{
                Label("参考图工作台",systemImage:"square.stack.3d.up").font(.title2.bold())
                Text(shot==nil ? "全剧资产":d.book.parts[e].name+" · 第 \(i+1) 镜").lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                Button("完成"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            if showHistory,shot != nil {
                Picker("查看内容",selection:$viewPins){
                    Text("制作参考图").tag(false)
                    Text("AddGuide 引导帧").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth:400)
            }
            if showHistory,let shot,viewPins {
                FrameDecisionButtons(d:d,s:s,e:e,i:i)
                ShotGuideBrowser(choices:ShotGuideVersion.list(shot,s.guideJobs)).id(shot.id)
            }else{
                workspace
            }
        }.padding(20)
        .onAppear{if let first,assets.first(where:{$0.id==first})?.kind != "角色" {mode = .upscale};selectDefaults()}
        .onChange(of:mode){_,_ in selectDefaults();noteText="";original=nil}
        .onChange(of:first){_,_ in selectDefaults();painted=nil;strokes=[]}
        .onChange(of:current?.id){_,_ in compare=false}
        .sheet(item:$painter){source in
            MaskPainter(image:source.image,aspect:source.aspect,strokes:source.actor==painted ? strokes:[]){edits in
                _=try MaskStroke.raster(edits,aspect:source.aspect)
                painted=source.actor;strokes=edits
            }
        }
        .onChange(of:records.compactMap(\.image)){_,_ in selected=records.last(where:{!$0.pending})?.id}
        .alert(item:$request){choice in
            let names=choice.recipes.map{$0.title+" · "+$0.label}.joined(separator:"\n")
            return Alert(title:Text(choice.resume==nil ? "生成参考图？":"核对并继续原任务？"),
                message:Text(names+"\n将向烟火 AI 发送所选图片和对应提示词，可能启动优云并计费。只生成候选图。"),
                primaryButton:.default(Text(choice.resume==nil && d.queueing(s) ? "确认排队":"继续")){
                    warning=""
                    attempt {
                        let recipes=try choice.persist(in:d.book)
                        if let resume=choice.resume {
                            guard !d.queueing(s) else{throw Issue("原任务有回执，请等队列结束后核对。")}
                            s.perform(stage:"生成参考图",production:true){try await d.createGuides(s,recipes,resume:resume)}
                        }else{
                            let hashes=try recipes.flatMap(\.files).map(PictureReview.hash)
                            try d.productionLine.submit(.reference(recipes,hashes),d,s)
                            warning="已加入生成队列 · \(recipes.count) 张候选图，可关闭工作台。"
                        }
                    }
                },secondaryButton:.cancel(Text("取消")){choice.discardDraft()})
        }
        .onChange(of:s.error){_,error in if !error.isEmpty{warning=error}}
    }

    @ViewBuilder private var settings:some View {
        if mode == .board {
            Stepper("从本镜起 · \(amount) 张",value:$amount,in:1...5)
            if amount>1 {
                Text("按顺序预演本集入选镜头，优先角色。超过两位角色的镜头需单独选图。").font(.caption)
            }
        }
        if mode != .board || amount==1 {
            if primaries.isEmpty {
                Text(mode == .pair || mode == .angle ? "请在资产制作中先为角色生成或绑定标准图。":"请先绑定一张可用的资产图。").font(.callout).foregroundStyle(.orange)
            }
            if mode == .pair && others.isEmpty {Text("还需要另一张角色、造型、场景或道具图。").font(.callout)}
            assetPicker("主图",items:primaries,value:$first,optional:false)
            if mode == .pair || (mode == .board && keyIndex==nil) {
                assetPicker("辅图",items:others,value:$second,optional:mode == .board)
            }
            HStack{
                sourcePreview(first)
                if mode == .wardrobe,let garment {
                    AssetThumbnail(file:ExhibitAsset(url:garment,label:"服装图"),pixels:360)
                        .frame(maxWidth:.infinity).frame(height:104).clipped()
                }
                if mode == .pair || (mode == .board && keyIndex==nil){sourcePreview(second)}
            }
        }
        switch mode {
        case .angle:
            Toggle("五视角套图 · 左右前、侧面、背面、特写",isOn:$set)
            if !set {Picker("角度",selection:$angle){ForEach(PortraitView.allCases,id:\.self){Text($0.rawValue).tag($0)}}}
            Text("从同一张角色图分别生成单视角照片。\(d.book.portraitQuality.rawValue)"+(d.book.portraitQuality == .two ? " · 经超分放大":""))
        case .wardrobe:wardrobeSettings
        case .pair:
            Text("角色与角色分别保留身份。配合造型、场景或道具时只借用对应元素。输出 2K 超分图。")
        case .upscale:
            Text("增强原图细节，等比例放大至 2 倍以内，长边最多 4096 像素。请核对五官、文字和细纹。")
        case .board:
            if amount==1 {moviePicker}
            Text("沿用分镜、景别和连续性设定。只预演开场构图，输出 2K 超分图。")
        }
        if mode != .upscale {
            TextField(mode == .wardrobe ? "衣服细节，如领口、材质和颜色（可选）":"补充构图或动作要求（可选）",text:$noteText,axis:.vertical).lineLimit(2...6)
            HStack{
                Button("优化提示词"){rewrite()}.disabled(noteText.clean.isEmpty || optimizing)
                if let original {Button("还原"){noteText=original;self.original=nil}}
            }
            Text("优化只将补充文字发送到统一写作模型。").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func assetPicker(_ label:String,items:[ArtItem],value:Binding<UUID?>,optional:Bool)->some View {
        Picker(label,selection:value) {
            Text(optional ? "不用辅图":"请选择已绑定的资产").tag(UUID?.none)
            ForEach(items){a in Text((shot?.refs.contains(a.id)==true ? "本镜 · ":"")+a.name+" · "+a.kind+" v\(a.version)").tag(Optional(a.id))}
        }
    }
    @ViewBuilder private func sourcePreview(_ id:UUID?)->some View {
        if let a=assets.first(where:{$0.id==id}),let file=a.image {
            AssetThumbnail(file:ExhibitAsset(url:file,label:a.name),pixels:360).frame(maxWidth:.infinity).frame(height:104).clipped()
        }
    }
    @State private var optimizing=false
    private func rewrite(){
        let before=noteText,context=mode.rawValue
        optimizing=true
        Task { @MainActor in
            defer {optimizing=false}
            do {
                let writer=try s.unifiedWriter()
                let text=try await writer.client.rewrite(before,model:writer.model,picture:true,context:context)
                guard noteText==before,mode.rawValue==context else{return}
                original=before;noteText=text
            }catch {warning=error.localizedDescription}
        }
    }
    @ViewBuilder private var moviePicker:some View {
        Button("从本地视频选取构图…"){
            let panel=NSOpenPanel();panel.allowedContentTypes=[.movie,.mpeg4Movie,.quickTimeMovie]
            if panel.runModal() == .OK,let url=panel.url {
                Task { @MainActor in
                    do {
                        let media=try await ReferenceMedia.extract(url,audio:false)
                        keyframes=media.frames;keyIndex=nil
                    }catch {warning=error.localizedDescription}
                }
            }
        }
        if !keyframes.isEmpty {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:84),spacing:6)],spacing:6){
                    ForEach(keyframes.indices,id:\.self){n in
                        if let pic=NSImage(data:keyframes[n].jpeg){
                            Button{keyIndex=keyIndex==n ? nil:n}label:{
                                Image(nsImage:pic).resizable().scaledToFit().frame(width:80,height:54)
                                    .border(keyIndex==n ? iris:Color.clear,width:2)
                            }.buttonStyle(.plain)
                        }
                    }
            }
            Text("只发送选中的关键帧作构图参考，点击已选帧可取消。").font(.caption)
        }
    }

    @ViewBuilder private func recovery(_ row:GuideRecord)->some View {
        let job=s.jobs.first(where:{$0.id==row.id})
        let failed=job?.receipt != nil && job?.receipt==job?.confirmedFailure
        HStack{
            Text(row.recipe.title+" · "+(failed ? "云端明确失败":"待核对")).lineLimit(1)
            Spacer()
            if job?.receipt==nil || failed {
                Button("移出待办"){attempt{
                    if let latest=Project.read().first(where:{$0.id==row.id}) {
                        if let receipt=latest.receipt,latest.confirmedFailure != receipt {throw Issue("已有回执，请核对并继续，避免重复生成。")}
                        if latest.localStill != nil {try d.collectGuide(latest);return}
                    }
                    d.book.guides?.removeAll{$0.id==row.id};try d.save()
                }}
            }
            if !failed {Button("核对并继续…"){request=GuideRequest(recipes:[row.recipe],resume:row.id)}}
        }
    }

    private var results:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("候选图").font(.headline)
                Spacer()
                if let r=shot,r.guideID != nil {
                    Button("移除本镜辅助图"){attempt{try d.book.selectGuide(nil,e,i);try d.save()}}.disabled(s.busy || r.job != nil)
                }
            }
            if let current,let output=current.image {
                let url=compare ? current.recipe.sources.first?.file ?? output:output
                if current.recipe.kind == .wardrobe {
                    Picker("对比",selection:$compare) {
                        Text("换装效果").tag(false);Text("原角色图").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                AssetThumbnail(file:ExhibitAsset(url:url,label:compare ? "原角色图":current.recipe.title),pixels:1200)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                Text(current.recipe.title+" · "+current.recipe.label).lineLimit(1)
                ScrollView(.vertical){
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:78),spacing:5)],spacing:6){
                        ForEach(candidates.reversed()){g in
                            if let f=g.image {
                                Button{selected=g.id}label:{
                                    GalleryImage(file:ExhibitAsset(url:f,label:g.recipe.title),pixels:200,fit:true).frame(width:76,height:54).clipped()
                                        .border(current.id==g.id ? iris:Color.clear,width:2)
                                }.buttonStyle(.plain).help(g.recipe.title)
                            }
                        }
                    }
                }.frame(height:candidates.count>4 ? 124:62)
                if let shot {
                    if compare {
                        Text("正在查看原图，切回换装效果后可应用。").foregroundStyle(.secondary)
                    }else if !d.book.usableGuide(current,for:shot) {
                        Text("请核对镜头、分镜内容、资产版本和风格。").foregroundStyle(.orange)
                    }else if shot.job != nil {
                        Text("本镜已有任务，保留原提交。").foregroundStyle(.secondary)
                    }else{
                        HStack {
                            Button(shot.guideID==current.id ? "已加入本镜参考":"加入第 \(i+1) 镜参考"){
                                let row=current
                                s.perform(stage:"辅助图身份质检"){
                                    d.stop=false
                                    try await d.reviewGuide(s,row)
                                    try d.book.selectGuide(row.id,e,i);try d.save()
                                }
                            }.disabled(s.busy || shot.guideID==current.id)
                            let rows=d.book.wardrobeRows(current,e,i)
                            if !rows.isEmpty && rows != [i] {
                                Button("用于同场待拍 \(rows.count) 镜…"){
                                    sceneRequest=WardrobeScope(guide:current,ids:rows.map{d.book.parts[e].shots[$0].id},rows:rows)
                                }.disabled(s.busy)
                            }
                        }
                        if let check=d.book.lastCheck(d.book.costume(current)?.id ?? current.id),check.file==current.image {
                            Text(check.statusText).foregroundStyle(check.admitted ? Color.green:Color.orange)
                        }
                        Text(current.recipe.kind == .wardrobe ? "按镜头替换角色参考，保留全剧标准图。移除后恢复原造型。":"保留人物标准图和尾帧。更换辅助图会影响本镜，下次拍摄保留旧候选片。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }else{
                Spacer()
                Label("候选图保存在当前项目",systemImage:"photo.on.rectangle.angled").font(.headline)
                Text("生成后对比身份、服饰和构图，再选择加入本镜。").foregroundStyle(.secondary)
                Spacer()
            }
        }.padding(14).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            .background(soft,in:RoundedRectangle(cornerRadius:16))
    }
}

private struct WardrobeScope:Identifiable {
    let id=UUID()
    let guide:GuideRecord
    let ids:[UUID]
    let rows:[Int]
    var message:String {
        let list=rows.map{String($0+1)}.joined(separator:"、")
        return guide.recipe.title+" · 第 "+list+" 镜\n仅更新出场角色匹配、未拍摄、未提交且未单独选图的镜头。保留标准图，不提交生成任务。"
    }
}

private struct MaskSource:Identifiable {
    let id=UUID()
    let image:NSImage
    let aspect:CGFloat
    let actor:GuideInput
    init(_ item:ArtItem)throws {
        actor=try GuideInput(item)
        let (w,h)=try GuideRecipe.pixels(actor.file)
        aspect=CGFloat(w)/CGFloat(h)
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
                                    kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1600]
        guard let src=CGImageSourceCreateWithURL(actor.file as CFURL,nil),
              let cg=CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else{throw Issue("无法读取角色图。")}
        image=NSImage(cgImage:cg,size:NSSize(width:w,height:h))
    }
}

private extension GuideRequest {
    // Only newly painted masks are temporary. Recovery uses project files.
    func discardDraft() {
        if resume==nil,let recipe=recipes.first,recipe.kind == .wardrobe,let mask=recipe.mask,
           mask.deletingLastPathComponent().standardizedFileURL==FileManager.default.temporaryDirectory.standardizedFileURL {
            try? FileManager.default.removeItem(at:mask)
        }
    }
    func persist(in book:Drama)throws->[GuideRecipe] {
        guard resume==nil,var recipe=recipes.first,recipe.kind == .wardrobe,let mask=recipe.mask,let file=recipe.frame else{return recipes}
        defer{discardDraft()}
        recipe.frame=try book.copyIn(file)
        recipe.mask=try book.copyIn(mask)
        return [recipe]
    }
}

private extension ReferencePanel {
    @ViewBuilder var wardrobeSettings:some View {
        HStack {
            Button("选服装图…"){
                let dialog=NSOpenPanel();dialog.allowedContentTypes=[.jpeg,.png]
                if dialog.runModal() == .OK,let file=dialog.url {
                    attempt{_=try GuideRecipe.pixels(file);garment=file}
                }
            }
            let outfits=others.filter{$0.kind=="造型" || $0.kind=="道具"}
            if !outfits.isEmpty {
                Menu("从项目选") {
                    ForEach(outfits){item in Button(item.name){garment=item.image}}
                }.fixedSize()
            }
            if garment != nil {Button("移除"){garment=nil}}
        }
        if let garment {Text(garment.lastPathComponent).font(.caption).lineLimit(1).truncationMode(.middle)}
        if let item=primaries.first(where:{$0.id==first}) {
            Button {
                attempt{painter=try MaskSource(item)}
            }label:{
                Label(painted?.matches(item)==true ? "已绘制 · 修改遮罩…":"绘制换装区域…",systemImage:"paintbrush.pointed")
            }
        }
        Text("选一张衣服照片，只涂需要更换的部分。遮罩外保留原图。\(d.book.portraitQuality.rawValue) 角色图，生成后可与原图对比。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
}


// Only connected AddGuide inputs, in the order of the submitted conditioning chain.
// Ordinary reference slots and H3's native first_frame have different semantics.
struct GuideTrace {
    struct Pin:Identifiable {
        let port:Int,index:Int?,label:String,source:String
        let original:URL?,copy:URL?,digest:String?
        var id:Int {port}
        var clock:String {
            guard let index else{return "帧号未记录"}
            return "第 \(index) 帧 · "+String(format:"%.2f 秒",Double(index)/24)
        }
        var key:String {[String(port),clock,digest ?? "",original?.path ?? "",copy?.path ?? ""].joined(separator:"|")}
        func resolve()async->(URL?,String) {
            for url in [copy,original].compactMap({$0}) where url.isFileURL {
                guard !Task.isCancelled,FileManager.default.isReadableFile(atPath:url.path) else{continue}
                if let digest, (try? PictureReview.hash(url)) != digest {continue}
                guard ExhibitAsset(url:url,label:label).available,let src=CGImageSourceCreateWithURL(url as CFURL,nil),CGImageSourceGetCount(src)>0 else{continue}
                return (url,digest==nil ? "旧记录 · 无原图校验值":"")
            }
            return (nil,"原图缺失或已变化")
        }
    }
    let pins:[Pin],references:Int
    let status:String,taskID:String?
    let nativeFirst:Bool,verified:Bool
    private static func saved(_ folder:URL,_ hash:String,_ source:URL?)->URL? {
        guard hash.count==64,hash.allSatisfy(\.isHexDigit) else{return nil}
        let suffix=["jpg","jpeg"].contains(source?.pathExtension.lowercased() ?? "") ? ".jpg":".png"
        return folder.appendingPathComponent("AddGuide",isDirectory:true).appendingPathComponent(hash+suffix)
    }
    init(_ project:Project,_ call:WorkflowCall,_ input:PromptDelivery) {
        status=input.state.rawValue;verified=input.verified;taskID=input.taskID
        references=input.pictures.filter{$0.hasPrefix(H3Inputs.prefix)}.count
        nativeFirst=input.pictures.contains{$0.hasPrefix("first_frame=")}
        var frames=[Pin]()
        for (position,slot) in input.pictures.enumerated() {
            guard let first=slot.split(separator:"=",maxSplits:1).first,let port=Int(first),
                  MotionGuides.ports.contains(port) else{continue}
            let path=input.originals?.count==input.pictures.count ? input.originals?[position]:nil
            let original=path.flatMap{$0.hasPrefix("/") ? URL(fileURLWithPath:$0):nil}
            let n=[90,92,94].firstIndex(of:port).map{$0+1} ?? 0
            let index:Int?
            if port==86 {index=0}
            else if port==88 {index=input.endIndex}
            else if let ids=input.motionIndices,n>0,n<ids.count-1 {index=ids[n]}
            else {index=port==90 ? input.middleIndex:nil}
            let title=port==86 ? "首帧":port==88 ? "尾帧":"动作帧 "+String(n)
            let fileHash=path.flatMap{project.imageSeals?[$0] ?? project.motionGuides?.seals?[$0]}
            let snapshot=call.guideCopies?[String(port)]
            let digest=snapshot ?? fileHash
            let copy=snapshot.flatMap{Self.saved(project.folder,$0,original)}
            let source:String
            if let plan=project.motionGuides,plan.frames.contains(where:{$0.index==index && $0.file.path==path}) {
                source=original?.lastPathComponent.hasPrefix("source-")==true ? "原片选帧":"千问校正"
            }else if port==86 && project.dispatchInfo?.anchorPrior==true {source="上镜接续"}
            else if (port==86 && project.drawsRefStart) || (port==90 && project.drawsMiddle) || (port==88 && project.drawsEnd) {source="生成引导图"}
            else{source="任务绑定"}
            frames.append(Pin(port:port,index:index,label:title,source:source,original:original,copy:copy,digest:digest))
        }
        pins=frames.sorted{($0.index ?? Int.max)<($1.index ?? Int.max)}
    }

    // The frame file can be edited or removed after a shoot. Archive a byte-for-byte
    // copy per job, deduplicated by hash. No change to upload order or generation.
    static func archive(_ project:Project,_ call:WorkflowCall)->[String:String]? {
        guard project.directorKey != nil,let input=call.delivery,input.isVideo else{return nil}
        var digests=[String:String]()
        for pin in Self(project,call,input).pins {
            guard let url=pin.original,let hash=pin.digest,let target=saved(project.folder,hash,url),
                  let data=try? Data(contentsOf:url),PictureReview.hashBytes(data)==hash else{continue}
            do {
                try FileManager.default.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
                if (try? PictureReview.hash(target)) != hash {try data.write(to:target,options:.atomic)}
                digests[String(pin.port)]=hash
            }catch{continue}
        }
        return digests.isEmpty ? nil:digests
    }
    static func latest(_ project:Project)->Self? {
        guard project.shots.count==1,let call=project.workflowCalls?.last(where:{$0.shot==1 && $0.delivery?.isVideo==true}),
              let input=call.delivery else{return nil}
        return Self(project,call,input)
    }
}

struct ShotGuideVersion:Identifiable {
    let id:String,title:String,job:UUID?,trace:GuideTrace?,indices:[Int],current:Bool
    static func list(_ r:Reel,_ jobs:[Project])->[Self] {
        var versions=[Self]()
        func append(_ id:String,_ title:String,_ job:UUID?,_ active:Bool,_ take:Take?=nil) {
            let project=job.flatMap{key in jobs.first{$0.id==key}}
            let trace=project.flatMap(GuideTrace.latest)
            let date=(take?.generatedAt ?? project?.created).map{" · "+$0.formatted(date:.abbreviated,time:.shortened)} ?? ""
            versions.append(Self(id:id,title:title+date,job:job,trace:trace,
                                 indices:take?.motionIndices ?? [],current:active))
        }
        if let job=r.job {append(job.uuidString,"本次任务",job,true)}
        for (n,take) in r.takes.enumerated().reversed() {
            let current=take.id==r.choice
            let name="第 \(n+1) 版"+(current ? " · 当前选片":"")
            if let start=take.repairStartJob,start != take.job {
                append(take.id.uuidString+"/start",name+" · 前段",start,false)
            }
            append(take.id.uuidString,name+(take.repairStartJob==nil ? "":" · 后段"),take.job,current,take)
        }
        return versions
    }
}

private struct GuidePinCard:View {
    let pin:GuideTrace.Pin
    let compact:Bool
    @State private var url:URL?
    @State private var warning=""
    @State private var checked=false
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            Group {
                if let url {
                    AssetThumbnail(file:ExhibitAsset(url:url,label:pin.label+" · "+pin.clock),pixels:compact ? 320:680)
                }else if checked {
                    Label("原图不可用",systemImage:"photo.badge.exclamationmark").font(.caption).foregroundStyle(.secondary)
                }else{ProgressView().controlSize(.small)}
            }.frame(maxWidth:.infinity).frame(height:compact ? 76:124)
                .background(Color.black.opacity(0.45)).clipShape(RoundedRectangle(cornerRadius:8))
            HStack(spacing:5) {
                Text(pin.label).bold().foregroundStyle(iris)
                if !compact {Spacer();Text(pin.source).foregroundStyle(.secondary)}
            }
            HStack(spacing:6){
                Text(pin.clock).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                if !compact,let url {
                    Spacer(minLength:0)
                    Button("定位原图"){NSWorkspace.shared.activateFileViewerSelecting([url])}
                        .controlSize(.small).fixedSize().help(url.path)
                }
            }
            if !warning.isEmpty {Text(warning).foregroundStyle(.orange)}
        }.font(compact ? .caption:.callout)
            .task(id:pin.key) {
                url=nil;warning="";checked=false
                let result=await pin.resolve()
                guard !Task.isCancelled else{return}
                url=result.0;warning=result.1;checked=true
            }
    }
}

private struct GuidePinGrid:View {
    let trace:GuideTrace
    var compact=false
    var body:some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:compact ? 122:244,maximum:compact ? 180:320),spacing:12,alignment:.topLeading)],alignment:.leading,spacing:14){
            ForEach(trace.pins){pin in GuidePinCard(pin:pin,compact:compact).id(pin.key)}
        }
    }
}

struct ShotGuideStrip:View {
    @ObservedObject var s:Studio
    let r:Reel
    @State private var open=false
    var body:some View {
        let choices=ShotGuideVersion.list(r,s.guideJobs)
        if choices.contains(where:{$0.trace?.pins.isEmpty==false || !$0.indices.isEmpty}) {
            let current=choices.first{$0.current}
            let trace=current?.trace
            VStack(alignment:.leading,spacing:8){
                HStack{
                    Label("AddGuide 引导帧",systemImage:"film.stack").font(.callout.bold()).foregroundStyle(iris)
                    Spacer()
                    Button("查看各版"){open=true}.controlSize(.small)
                }
                if let trace,!trace.pins.isEmpty {
                    Text("\(trace.pins.count) 帧 · "+trace.status).font(.caption).foregroundStyle(trace.verified ? aqua:.orange)
                    GuidePinGrid(trace:trace,compact:true)
                }else{
                    Text(trace == nil ? "可查看历史版本的引导帧。":"当前版本没有使用 AddGuide，可查看历史版本。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.environment(\.isEnabled,true)
                .sheet(isPresented:$open){ShotGuideBrowser(choices:choices,standalone:true).padding(20).frame(width:900,height:620).background(graphite)}
        }
    }
}

@MainActor extension Studio {
    var guideJobs:[Project] {[active,preparingJob].compactMap{$0}+jobs}
}

struct ShotGuideBrowser:View {
    let choices:[ShotGuideVersion]
    var standalone=false
    @State private var selected:String?
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        let item=choices.first{$0.id==selected} ?? choices.first{$0.current} ?? choices.first
        VStack(alignment:.leading,spacing:12) {
            if standalone {
                HStack{Label("AddGuide 引导帧",systemImage:"film.stack").font(.title2.bold());Spacer();Button("完成"){dismiss()}.keyboardShortcut(.cancelAction)}
            }
            if let item {
                HStack{
                    Picker("镜头版本",selection:Binding(get:{item.id},set:{selected=$0})) {
                        ForEach(choices){choice in Text(choice.title).tag(choice.id)}
                    }.frame(maxWidth:480)
                    Spacer()
                    if let id=item.trace?.taskID ?? item.job?.uuidString {
                        Text((item.trace?.taskID==nil ? "本机任务 ":"H3 任务 ")+id.prefix(8))
                            .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).help(id)
                    }
                }
                ScrollView {
                    VStack(alignment:.leading,spacing:10) {
                        if let trace=item.trace {
                            HStack {
                                Text("AddGuide · \(trace.pins.count) 帧").font(.headline)
                                Text("主体参考图 · \(trace.references)/9").foregroundStyle(.secondary)
                                Spacer()
                                Text(trace.status).foregroundStyle(trace.verified ? aqua:.orange).font(.callout)
                            }
                            if trace.pins.isEmpty {
                                Text(trace.nativeFirst ? "本版使用 H3 原生首帧，未使用 AddGuide。":"本版任务没有绑定 AddGuide 引导帧。").foregroundStyle(.secondary)
                            }else{
                                Text("按 H3 输入时间排列，从第 0 帧起算，24 帧/秒。点击图片查看大图。").font(.callout).foregroundStyle(.secondary)
                                GuidePinGrid(trace:trace)
                            }
                        }else{
                            if !item.indices.isEmpty {Text("保留的帧号 · "+item.indices.map{String($0)}.joined(separator:"、"))}
                            Text("暂无这版视频的 H3 输入记录，无法核对实际引导图。").foregroundStyle(.secondary)
                        }
                    }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(surface,in:RoundedRectangle(cornerRadius:14))
                }.id(item.id)
            }else{
                Text("本镜暂无视频任务。提交 H3 后可在这里查看实际绑定的引导帧。").foregroundStyle(.secondary)
                Spacer()
            }
            Text("仅查看本镜的送出记录。切换版本不会更改选片或重新生成。").font(.caption).foregroundStyle(.secondary)
        }
    }
}
