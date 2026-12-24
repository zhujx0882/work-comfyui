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
        }.tint(iris).help("人像多角度、双图一致性、FLUX 换装、分镜预演与高清放大")
        .sheet(isPresented:$show) {
            ReferencePanel(d:d,s:s,e:e,i:i,first:primary)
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
    @State private var second:UUID?
    @State var mode=GuideKind.angle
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
            Picker("方式",selection:$mode) {
                ForEach(GuideKind.allCases,id:\.self){Text($0.rawValue).tag($0)}
            }.pickerStyle(.segmented).labelsHidden().disabled(s.busy)
            HStack(alignment:.top,spacing:16) {
                ScrollView{VStack(alignment:.leading,spacing:12){settings}.padding(14)}.frame(width:370).background(soft,in:RoundedRectangle(cornerRadius:16))
                    .disabled(s.busy)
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
            }else if let pending {
                recovery(pending)
            }else {
                HStack {
                    Text(mode == .wardrobe ? "FLUX.2 Klein · 8 步 · 局部合成":mode == .upscale ? "Real-ESRGAN · 保留原图":"千问 2.1 Turbo · 8 步 · 先预览再使用").foregroundStyle(.secondary)
                    Spacer()
                    Button("生成 \(count) 张候选图…"){attempt{request=GuideRequest(recipes:try plan())}}.solid()
                        .disabled(first==nil || (mode == .pair && second==nil) || (mode == .board && shot==nil) || (mode == .wardrobe && (garment==nil || painted==nil)))
                }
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
                primaryButton:.default(Text("继续")){
                    warning=""
                    attempt {
                        let recipes=try choice.persist(in:d.book)
                        s.perform(stage:"生成参考图",production:true){try await d.createGuides(s,recipes,resume:choice.resume)}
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
                Button("优化提示词"){rewrite()}.disabled(noteText.clean.isEmpty)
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
    private func rewrite(){
        let before=noteText,context=mode.rawValue
        s.perform {
            let writer=try s.unifiedWriter()
            let text=try await writer.client.rewrite(before,model:writer.model,picture:true,context:context)
            original=before;noteText=text
        }
    }
    @ViewBuilder private var moviePicker:some View {
        Button("从本地视频选取构图…"){
            let panel=NSOpenPanel();panel.allowedContentTypes=[.movie,.mpeg4Movie,.quickTimeMovie]
            if panel.runModal() == .OK,let url=panel.url {
                s.perform {
                    let media=try await ReferenceMedia.extract(url,audio:false)
                    keyframes=media.frames;keyIndex=nil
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
                            Text(check.result.label).foregroundStyle(check.result.approved ? Color.green:Color.orange)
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
