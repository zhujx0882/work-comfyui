import SwiftUI

// Keep the original string as the only stored prompt. A subtitle and a recorded
// generation prompt may legitimately disagree after a cut has been edited.
extension Reel {
    func forThisShot(_ a:ArtItem)->ArtItem {
        guard let detail=assetDetails?[a.id] else{return a}
        var local=a
        local.detail=detail
        return local
    }
    mutating func overrideDetail(_ a:ArtItem,_ text:String?) {
        guard job==nil else{return}
        var edits=assetDetails ?? [:]
        edits[a.id]=(text==a.neutral.detail ? nil:text)
        assetDetails=edits.isEmpty ? nil:edits
    }
    var openingText:String {
        get {String(framePrompt.prefix(while:{!$0.isNewline}))}
        set {
            guard job==nil else{return}
            let first=newValue.components(separatedBy:.newlines).joined(separator:" ")
            prompt=first+String(prompt.dropFirst(openingText.count))
        }
    }
    var movementText:String {
        get {String(framePrompt.dropFirst(openingText.count+1))}
        set {
            guard job==nil else{return}
            let tail=prompt.dropFirst(framePrompt.count)
            prompt=openingText+(newValue.isEmpty ? "":"\n"+newValue)+tail
        }
    }
    var dialogueNote:String {
        get {String(prompt.dropFirst(framePrompt.count).dropFirst("\n对白：".count))}
        set {
            guard job==nil else{return}
            prompt=framePrompt+(newValue.isEmpty ? "":"\n对白："+newValue)
        }
    }
}

extension Drama {
    // Use the same label order, dispatch and guide assembly as makeJob. No
    // capture, upload, ledger write or model call is made for a text preview.
    func previewPrompts(_ e:Int,_ i:Int)throws->Project {
        var copy=self;copy.assignViews(e,i)
        let (view,index)=try copy.renderStage(e,i)
        return try view.previewStage(e,index)
    }
    private func previewStage(_ e:Int,_ i:Int)throws->Project {
        let r=parts[e].shots[i],plan=dispatch(e,i)
        var check=captureCheck(e,i)
        if plan.mode != "参考图视频" {check.refs=[]}
        var draft=Project(address:"",shots:[],width:width,mode:plan.mode)
        // The path only reserves the prior frame's position in the reference list.
        let anchor=r.tail ? directory.appendingPathComponent("前镜尾帧.jpg"):r.firstFrame
        try stageCapture(&draft,check,e,i,anchor:anchor,plan:plan)
        draft.seconds=r.shootSeconds
        if r.shootSeconds>5 {draft.nativeFrames=H3Timing.length(r.shootSeconds)}
        return draft
    }
}

extension Project {
    func promptForBoard(_ i:Int)->String? {
        guard usesBoards,shots.indices.contains(i) else{return nil}
        return ScreenLanguage.apply(dispatchInfo?.text ?? firstFrameText(i))
    }
    func promptForVideo(_ i:Int)->String {
        if let spec=h3Writing {return h3Text(i,spec)}
        return Models.h3Prompt(guided(shots[i]))
    }
    // Older standard images are copies with random filenames. Names and prompt
    // similarity alone cannot prove which job produced the bound image.
    static func matchingStill(_ url:URL,jobs:[Project],root:URL=library)->UUID? {
        let fm=FileManager.default
        guard let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0 else{return nil}
        for p in jobs where p.png==true && p.shots.count==1 && p.completed {
            if Task.isCancelled {return nil}
            let folder=root.appendingPathComponent(p.id.uuidString)
            for name in [p.finalURL.lastPathComponent,p.clip(0).lastPathComponent] {
                let file=folder.appendingPathComponent(name)
                if (try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize)==size,
                   fm.contentsEqual(atPath:url.path,andPath:file.path) {return p.id}
            }
        }
        return nil
    }
}

struct PromptField:View {
    let title:String
    @Binding var text:String
    var placeholder="填写提示词"
    var frozen=false
    var lines=2
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(title).font(.callout.bold()).foregroundStyle(iris)
                Spacer()
                Button("复制"){copyPost(text)}.controlSize(.small).disabled(text.isEmpty)
            }
            if frozen {
                Text(text.isEmpty ? "未填写":text).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
            }else{
                TextField(placeholder,text:$text,axis:.vertical).textFieldStyle(.plain)
                    .lineLimit(lines...12).padding(9)
                    .background(graphite,in:RoundedRectangle(cornerRadius:8))
                    .overlay(RoundedRectangle(cornerRadius:8).stroke(iris.opacity(0.18)))
                    .accessibilityLabel(title)
            }
        }
    }
}

private struct StagedPortraitPreview:View {
    let p:Project
    var body:some View {
        if let plan=p.dispatchInfo,let n=plan.stillEdition,StillEdition.labels.indices.contains(n),let layout=plan.layout {
            Text(StillEdition.labels[n]+" · 第 "+String(layout.frame)+" 帧").font(.caption.bold()).foregroundStyle(iris)
            if n>=2,!layout.people.isEmpty {
                HStack(alignment:.top,spacing:6) {
                    ForEach(["左","中","右"],id:\.self){zone in
                        VStack(alignment:.leading,spacing:4){
                            Text("画面"+zone).foregroundStyle(.secondary)
                            ForEach(layout.people.filter{$0.zone.hasPrefix(zone)},id:\.name){actor in
                                Text((actor.zone.hasSuffix("后") ? "后景 · ":"")+actor.name).bold()
                                Text(actor.pose+" · "+actor.hands).fixedSize(horizontal:false,vertical:true)
                            }
                        }.padding(7).frame(maxWidth:.infinity,alignment:.leading).background(iris.opacity(0.09),in:RoundedRectangle(cornerRadius:8))
                    }
                }.font(.caption)
            }
            ForEach(layout.objects,id:\.name){obj in
                Text(obj.name+" × "+String(obj.count)+" · "+obj.location).font(.caption)
            }
            if let omitted=plan.omitted,!omitted.isEmpty {Text("文字约束 · "+omitted.joined(separator:"、")).font(.caption)}
        }else if let id=p.flowProject,StillEdition.current(id)>0,p.dispatchInfo?.draw != nil,p.workflowCalls==nil {
            Text("当前为定格前草稿，提交后可查看实际送绘文本和图序。").font(.caption)
        }
        if let label=p.blockingLabel {Text(label).font(.caption).foregroundStyle(iris)}
        if let motion=p.motionGuides {
            Text("动作引导 · \(motion.frames.count) 帧 · 另有 \(p.h3Count)/9 张参考图")
                .font(.caption.bold()).foregroundStyle(iris)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:136,maximum:192),spacing:10)],alignment:.leading) {
                ForEach(motion.frames,id:\.index){ frame in
                    VStack(alignment:.leading,spacing:4) {
                        let label="第 \(frame.index) 帧 · "+String(format:"%.2f 秒",Double(frame.index)/24)
                        AssetThumbnail(file:ExhibitAsset(url:frame.file,label:label),pixels:360)
                            .frame(height:90).clipped()
                        Text(label).monospacedDigit()
                        Text(frame.file.lastPathComponent.hasPrefix("source-") ? "原片选帧":"千问校正")
                            .foregroundStyle(.secondary)
                    }.font(.caption)
                }
            }
        }
        if let slots=p.h3Writing?.sheetSlots,!slots.isEmpty {
            let numbers=slots.map{String($0)}.joined(separator:"、")
            Text("人物组合图 · 参考位 \(numbers) · 共用 \(p.h3Count)/9 个参考位").font(.caption.bold()).foregroundStyle(iris)
            ForEach(slots,id:\.self){slot in
                let paths=[p.picture].compactMap{$0}+(p.extraPictures ?? [])
                if paths.indices.contains(slot-1) {
                    let file=ExhibitAsset(url:URL(fileURLWithPath:paths[slot-1]),label:"参考位 \(slot) · 人物组合图")
                    AssetThumbnail(file:file,pixels:300).frame(width:155,height:96)
                }
            }
        }
    }
}

struct TaskPrompts:View {
    let p:Project
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            StagedPortraitPreview(p:p)
            ForEach(p.shots.indices,id:\.self){i in
                let records=(p.workflowCalls ?? []).filter{$0.shot==i+1}.compactMap(\.delivery)
                ForEach(records.indices,id:\.self){k in
                    let delivery=records[k]
                    Text((delivery.isVideo ? "H3":p.drawingName)+" · "+delivery.state.rawValue+" · "+String(delivery.text.count)+" 字符")
                        .foregroundStyle(delivery.verified ? Color.mint:Color.orange).font(.caption.bold())
                }
                let label=p.shots.count>1 ? "第 \(i+1) 镜 · ":""
                if let negative=records.last(where:{!$0.isVideo})?.negative ?? p.qwen?.negative {
                    if let feedback=p.qwen?.feedback,p.qwen?.negative==negative {
                        DisclosureGroup("本图质检修正 · "+feedback.line) {
                            Text(feedback.reason).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    PromptField(title:label+"负面提示词 · #18 → #4 → #9",text:.constant(negative),frozen:true)
                }
                if p.png==true || p.api != nil || p.guideRecipe != nil {
                    PromptField(title:label+(p.png==true ? "绘图提示词":"工作流提示词"),text:.constant(p.shots[i]),frozen:true)
                }else{
                    if let still=records.last(where:{!$0.isVideo})?.text ?? p.promptForBoard(i) {
                        PromptField(title:label+p.drawingName+" "+(p.drawsMiddle ? "中间站位帧":p.drawsEnd ? "尾帧":"首帧"),text:.constant(still),frozen:true)
                    }
                    PromptField(title:label+"H3 视频"+(p.h3Writing == nil ? "":" · "+p.h3Mode),text:.constant(records.last(where:{$0.isVideo})?.text ?? p.promptForVideo(i)),frozen:true)
                }
            }
        }.font(.callout)
    }
}

struct PromptHistory:View {
    let title:String,id:UUID,jobs:[Project]
    @State private var open=false
    var body:some View {
        DisclosureGroup(title,isExpanded:$open){
            if open {
                if let p=jobs.first(where:{$0.id==id}) {
                    TaskPrompts(p:p).padding(.top,6)
                }else{
                    Text("本机未找到该任务的提示词记录。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct ShotPromptEditor:View {
    @Binding var r:Reel
    let index:Int
    var readOnly=false
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            let frozen=readOnly || r.job != nil
            PromptField(title:"第 \(index+1) 镜 · 起始画面",text:$r.openingText,
                        placeholder:"主体、场景、光线和构图",frozen:frozen,lines:3)
            PromptField(title:"动作与运镜",text:$r.movementText,
                        placeholder:"动作如何发生，镜头如何跟随、停在哪里",frozen:frozen,lines:3)
            if r.link != nil {
                PromptField(title:"入镜状态",text:Binding(get:{r.link?.entry ?? ""},set:{r.link?.entry=$0}),
                            placeholder:"承接前镜的位置、姿态、视线与持物",frozen:frozen,lines:1)
                if r.link?.valid==false {Text("接续卡无效。入镜状态需为 1–180 字的单行文本。").font(.caption).foregroundStyle(.orange)}
            }
            if !r.dialogueNote.isEmpty {
                DisclosureGroup("原分镜对白备注"){
                    PromptField(title:"对白备注 · 字幕与配音在剪辑页调整",text:$r.dialogueNote,frozen:frozen)
                }
            }
            if frozen {
                Text(readOnly ? "制作中可查看和复制，结束后可修改。":"本镜有待核对的任务，原提示词已锁定。").foregroundStyle(.orange).font(.caption)
            }else if r.framePrompt.clean.isEmpty {
                Text("补充画面或动作后才可生成。").foregroundStyle(.orange).font(.caption)
            }else{
                Text("自动保存。改动用于下次生成，原片保留。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct ShotPromptInspector:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @Binding var r:Reel
    let e:Int,i:Int
    @State private var preview=false
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            PromptDetailButton(book:d.book,e:e,i:i,r:$r,readOnly:d.queueing(s))
            ShotPromptEditor(r:$r,index:i,readOnly:d.queueing(s))
            if r.job==nil {
                if r.framePrompt != r.captureOnly.framePrompt {
                    DisclosureGroup("画面提示词经预检调整 · 查看保留内容"){
                        Text(r.captureOnly.framePrompt).font(.callout).textSelection(.enabled)
                    }.foregroundStyle(.orange)
                }
                DisclosureGroup("预览生成提示词",isExpanded:$preview){
                    if preview {
                        let batch=d.shootingRows
                        let rows=batch.contains(where:{$0.0==e && $0.1==i}) ? batch:[(e,i)]
                        let draft=d.book.previewSchedule(rows)
                        if let p=try? draft.previewPrompts(e,i) {
                            Text(draft.routeLabel(r)+" · 预检与可用视角可能调整实际组合。").font(.caption).foregroundStyle(.secondary)
                            TaskPrompts(p:p)
                        }else{
                            Text("参考图或首尾帧设置有冲突，请检查拍前预检。").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
            }
            if let id=r.job {PromptHistory(title:"待核对任务提示词",id:id,jobs:s.jobs)}
            if let t=r.media {
                if let id=t.job,let n=r.takes.firstIndex(where:{$0.id==t.id}) {
                    PromptHistory(title:"版本 \(n+1) · 当时的任务提示词",id:id,jobs:s.jobs)
                }else{Text("此片段未记录原生成任务。").font(.caption).foregroundStyle(.secondary)}
            }
        }.padding(12).background(soft,in:RoundedRectangle(cornerRadius:12))
    }
}

struct AssetPrompts:View {
    @Binding var item:ArtItem
    let book:Drama,jobs:[Project]
    var readOnly=false
    @State private var showOriginal=false
    @State private var matched:UUID?
    @State private var searching=false
    var body:some View {
        let frozen=readOnly || item.locked || item.pendingImage != nil
        VStack(alignment:.leading,spacing:10) {
            PromptField(title:item.kind+"设定 · "+(item.kind=="声线" ? "配音描述":"镜头共用提示词"),
                        text:$item.detail,placeholder:"填写稳定外观、材质、特征和细节",frozen:frozen)
            if item.displayType != nil {
                Picker("标准图屏幕",selection:Binding(get:{item.displayDefault ?? DeviceUI.off},set:{item.displayDefault=$0 == .off ? nil:$0})){
                    ForEach(DeviceUI.allCases.filter{$0 != .auto},id:\.self){mode in Text(mode.rawValue).tag(mode)}
                }.disabled(frozen)
                Text("标准图默认息屏，可选择无字界面。指定联系人头像请到分镜的「本镜资产」。更改标准图需重新生成才会替换图片。").foregroundStyle(iris)
                PromptField(title:"设备固定外观 · 留空自动提取",text:Binding(get:{item.displayExterior ?? ""},set:{item.displayExterior=$0.clean.isEmpty ? nil:$0}),placeholder:item.deviceExterior,frozen:frozen,lines:2)
                if item.legacyDevicePrompt {Text("已隔离旧版屏幕描述，生成和质检使用固定外观。").foregroundStyle(aqua)}
                if item.usesCustomDrawing {Text("自定义绘图提示词优先。点「恢复自动」使用所选屏幕模板。").foregroundStyle(.orange)}
            }
            DesignFields(item:$item)
            if ["场景","道具"].contains(item.kind) {
                HStack {
                    Text("固定中文题字")
                    TextField("选填，最多 16 字",text:Binding(get:{item.inscription ?? ""},set:{item.inscription=$0})).frame(maxWidth:260)
                    Picker("位置",selection:Binding(get:{item.inscriptionY ?? 0.78},set:{item.inscriptionY=$0})){
                        Text("上方").tag(0.78);Text("居中").tag(0.5);Text("下方").tag(0.22)
                    }.frame(width:145)
                }.disabled(frozen)
                Text("所有画风统一简体中文。题字在标准图生成后由本机排版，留空不加字。已有图片需重新生成才生效。").foregroundStyle(.secondary)
            }
            if let spear=item.spearDesign {Text(spear).foregroundStyle(iris)}
            if let role=item.pageRole {
                Text("书册 · "+role.rawValue+" · "+item.pageDesign).foregroundStyle(iris).textSelection(.enabled)
                if role == .cover {Text("全自动成片按分镜拆分画像页与末页，每镜选用一个版本。").foregroundStyle(.secondary)}
                else {Text("只核验本页插画，画中人物不计入演员。").foregroundStyle(.secondary)}
            }
            if item.separatesText {
                Text("标准图外观 · "+item.silentDetail).foregroundStyle(.secondary)
                let lines=book.speechEvidence(item)
                if !lines.isEmpty {Text("仅配音 · "+lines.joined(separator:" / ")).foregroundStyle(.secondary)}
                if item.usesCustomDrawing {Text("使用自定义提示词，恢复自动生成可启用无字方案。")}
                else if let stage=book.propPlan(item)?.stage,stage>0 {
                    Text(stage>2 ? "重复乱码已暂停，请调整构造或绑定参考图":stage==2 ? "再次乱码 · 避开文字区域":"曾检测到乱码 · 简化面板与标签").foregroundStyle(.orange)
                }
            }
            if ["角色","造型"].contains(item.kind) && !item.groupRole{
                let split=item.appearance
                Text("基础造型 · "+split.base).foregroundStyle(iris).textSelection(.enabled)
                if !split.temporary.isEmpty{
                    Text("剧情临时状态 · "+split.temporary).textSelection(.enabled)
                    Text("临时状态由分镜表达，不要求标准图呈现。已有图片保留，必要时请单独重绘。").foregroundStyle(.secondary)
                }
                Text("在上方设定中另起一行，用【基础】或【临时】标明归属。自定义绘图提示词保持原文。").font(.callout).foregroundStyle(.secondary)
            }
            if item.kind != "声线" {
                Text("画面文字 · 全画风仅限简体中文，禁止伪字和外文").font(.caption).foregroundStyle(.secondary)
                if let record=book.lastCheck(item.id),let plan=record.remedy {
                    DisclosureGroup("自动修复 · 第 "+String(plan.attempt)+" 次 · "+plan.strategy) {
                        Text(plan.summary).textSelection(.enabled)
                        Text("复核结果 · "+record.result.reason).textSelection(.enabled)
                        if let text=record.sentDrawing {Text(text).textSelection(.enabled).font(.caption)}
                    }
                }
                if let brief=item.repairBrief {
                    Text("DeepSeek 修复补充 · "+brief).textSelection(.enabled)
                    Button("移除修复补充"){item.repairBrief=nil}.disabled(frozen)
                }
                let custom=item.usesCustomDrawing || book.restoredDrawing(item) != nil
                if item.spearDesign==nil,!item.quantityCheck.isEmpty {
                    Text(item.quantityCheck).font(.caption).foregroundStyle(.secondary)
                }
                if let form=item.propStructure {
                    Text("结构核验 · "+form.check).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                PromptField(title:"标准图绘图提示词 · "+(custom ? "自定义":"自动"),
                            text:Binding(get:{book.restoredDrawing(item) ?? book.standardBody(item)},set:{item.restoredDrawingKey=nil;item.drawingPrompt=$0}),
                            placeholder:"填写完整绘图提示词，或恢复自动",frozen:frozen,lines:3)
                HStack {
                    if custom {
                        Button("恢复自动"){item.restoredDrawingKey=nil;item.drawingPrompt=nil}.disabled(frozen)
                    }
                    Text(custom ? (item.portraitAsset ? "手写内容保留，画风在提交时自动加入。":"已独立设置，不再跟随设定与风格变化。"):"编辑后将保留自定义内容。")
                        .foregroundStyle(.secondary).font(.caption)
                }
                if !item.portraitAsset {
                    if item.kind=="场景",!custom {Text(item.plateReview).font(.caption).foregroundStyle(.secondary)}
                    DisclosureGroup("查看完整绘图提示词与限制"){
                        Text(book.finalArtText(item)).textSelection(.enabled).font(.callout)
                    }
                }
                if item.portraitAsset {
                    if book.portraitTarget(item) != nil {
                        DisclosureGroup(book.portraitLabel(item)+" · 查看完整绘图提示词"){
                            Text(book.finalArtText(item)).textSelection(.enabled).font(.callout)
                        }
                    }else {
                        Text(book.portraitLabel(item)).foregroundStyle(.orange).font(.caption)
                    }
                }
                if item.drawingPrompt?.clean.isEmpty==true {
                    Text("请补充提示词或恢复自动。").foregroundStyle(.orange).font(.caption)
                }
                if let id=item.pendingImage {PromptHistory(title:"待核对标准图任务",id:id,jobs:jobs)}
                if let image=item.image {
                    DisclosureGroup("查看已绑定图片的任务提示词",isExpanded:$showOriginal){
                        if showOriginal {
                            Group {
                                if let id=item.standardJob ?? matched,let p=jobs.first(where:{$0.id==id}) {
                                    TaskPrompts(p:p)
                                }else{
                                    Text(searching ? "正在本机核对原图…":"未匹配到原图任务，无法还原当时的提示词。").font(.caption)
                                }
                            }.task(id:image) {
                                matched=nil
                                guard item.standardJob==nil else{return}
                                searching=true
                                let list=jobs
                                let lookup=Task.detached(priority:.utility){Project.matchingStill(image,jobs:list)}
                                let result=await withTaskCancellationHandler(operation:{await lookup.value},onCancel:{lookup.cancel()})
                                if !Task.isCancelled {matched=result;searching=false}
                            }
                        }
                    }.id(image)
                    Text("修改提示词不会替换当前图片。重新生成并绑定后，引用这张图的镜头才会使用新图。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if frozen {
                Text(item.locked ? "已锁定，可解锁或另建版本后修改。":"正在核对原任务，可另建版本修改。")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

struct EpisodePrompts:View {
    @ObservedObject var d:Director
    let e:Int
    @Binding var open:Bool
    var readOnly=false
    var body:some View {
        let part=d.book.parts[e]
        ScrollView {
            LazyVStack(alignment:.leading,spacing:14) {
                ForEach(part.shots.indices,id:\.self){i in
                    let r=part.shots[i]
                    VStack(alignment:.leading,spacing:10){
                        HStack {
                            Text(r.scene.isEmpty ? "未填写场次":r.scene).font(.headline)
                            if !r.included {Text("已移出").foregroundStyle(.secondary)}
                            Spacer()
                            PromptDetailButton(book:d.book,e:e,i:i,r:$d.book.parts[e].shots[i],readOnly:readOnly)
                            Button("定位到镜头"){d.focus=i;open=false}
                        }
                        ShotPromptEditor(r:$d.book.parts[e].shots[i],index:i,readOnly:readOnly)
                    }.padding(16).background(surface,in:RoundedRectangle(cornerRadius:14)).id(r.id)
                }
            }.padding(8)
        }
    }
}

// Edit a value copy so cancel also rolls back shot-only overrides and link edits.
struct PromptDetailButton:View {
    let book:Drama,e:Int,i:Int
    @Binding var r:Reel
    var readOnly=false
    @State private var editing=false
    var body:some View {
        Button {editing=true} label:{
            Label("片段提示词 · 展开",systemImage:"arrow.up.left.and.arrow.down.right")
        }.tint(iris)
        .sheet(isPresented:$editing) {
            PromptDetail(book:book,e:e,i:i,source:$r,draft:r,readOnly:readOnly)
        }
    }
}

struct PromptDetail:View {
    let book:Drama,e:Int,i:Int
    @Binding var source:Reel
    @State var draft:Reel
    var readOnly=false
    @Environment(\.dismiss) private var dismiss
    @State private var preview=false
    var frozen:Bool {readOnly || source.job != nil || source.id != draft.id}
    var actors:[ArtItem] {
        let dressed=book.activeGuide(draft).flatMap(book.costume)
        return book.visualAssets(draft).map { a in
            if let dressed,dressed.id==a.id {return dressed}
            return a
        }
    }
    var previewBook:Drama {
        var work=book
        work.parts[e].shots[i]=draft
        return work.previewSchedule([(e,i)])
    }
    func beat(_ path:WritableKeyPath<Beat,String>)->Binding<String>{
        Binding(get:{draft.beat?[keyPath:path] ?? ""},set:{v in
            var b=draft.beat ?? Beat(purpose:"",scale:"",axis:"",cut:"")
            b[keyPath:path]=v
            draft.beat=b
        })
    }
    func link(_ path:WritableKeyPath<ShotLink,String>)->Binding<String>{
        Binding(get:{draft.link?[keyPath:path] ?? ""},set:{draft.link?[keyPath:path]=$0})
    }
    func optional(_ path:WritableKeyPath<Reel,String?>)->Binding<String>{
        Binding(get:{draft[keyPath:path] ?? ""},set:{draft[keyPath:path]=$0.isEmpty ? nil:$0})
    }
    func continuity(_ path:WritableKeyPath<Continuity,String>)->Binding<String>{
        Binding(get:{draft.continuity?[keyPath:path] ?? ""},set:{v in
            var pose=draft.continuity ?? Continuity()
            pose[keyPath:path]=v
            draft.continuity=pose
        })
    }
    func field(_ label:String,_ value:Binding<String>,_ hint:String,_ lines:Int=1)->some View {
        PromptField(title:label,text:value,placeholder:hint,frozen:frozen,lines:lines)
    }
    @ViewBuilder private func screenPanel(_ a:ArtItem)->some View {
        let saved=draft.deviceCues?[a.id] ?? DeviceCue()
        let resolved=book.displayCue(a,draft)
        let roles=book.art.filter{$0.kind=="角色" && !$0.groupRole}
        Picker("本镜屏幕",selection:Binding(get:{saved.mode},set:{mode in
            draft.screenChoice(a.id,DeviceCue(mode:mode,actor:mode.hasAvatar || mode == .auto ? saved.actor:nil))
        })){
            ForEach(DeviceUI.allCases,id:\.self){mode in Text(mode.rawValue).tag(mode)}
        }.disabled(frozen)
        if saved.mode == .auto {
            Text(resolved.mode == .auto ? "未指定亮屏，沿用设备外观":"本镜识别 · "+resolved.mode.rawValue).foregroundStyle(iris)
        }
        if resolved.mode.hasAvatar {
            Picker("联系人头像",selection:Binding(get:{saved.actor},set:{id in
                draft.screenChoice(a.id,DeviceCue(mode:saved.mode,actor:id))
            })){
                Text("自动识别").tag(nil as UUID?)
                ForEach(roles){role in Text(role.name+" · v"+String(role.version)).tag(Optional(role.id))}
            }.disabled(frozen)
            let actor=roles.first{$0.id==resolved.actor}
            Text("屏内小头像 · "+(actor?.name ?? "通用图标")+"。按角色设定生成，不额外占用参考图名额。").font(.caption).foregroundStyle(aqua)
        }
    }
    var castPanel:some View {
        VStack(alignment:.leading,spacing:14){
            Text("本镜资产").font(.title3.bold())
            Text("修改只应用于此镜。全剧设定与标准图可在「资产制作」中编辑。")
                .font(.callout).foregroundStyle(.secondary)
            if actors.isEmpty {Text("本镜还没有关联资产。").foregroundStyle(.secondary)}
            ForEach(actors){a in
                let local=draft.assetDetails?[a.id] != nil
                VStack(alignment:.leading,spacing:8){
                    HStack {
                        Text(a.kind+" · "+a.name).font(.headline)
                        Spacer()
                        if local && !frozen {Button("恢复共用"){draft.overrideDetail(a,nil)}}
                    }
                    if let image=a.variants?[book.look(draft)] ?? a.image {
                        AssetThumbnail(file:ExhibitAsset(url:image,label:a.name),pixels:500)
                            .frame(maxWidth:.infinity).frame(height:146).clipShape(RoundedRectangle(cornerRadius:8))
                    }
                    if !a.appearance.temporary.isEmpty{
                        Text("剧情提示 · "+a.appearance.temporary).foregroundStyle(.secondary)
                        Text("只在实际发生的镜头写入。中途变化请写进动作和收势，避免首帧提前出现。").font(.caption)
                    }
                    if a.displayType != nil {
                        Text("剧情备忘 · "+a.detail).foregroundStyle(.secondary).textSelection(.enabled)
                        screenPanel(a)
                    }
                    field(local ? "本镜专用":"沿用共用设定",
                          Binding(get:{draft.forThisShot(a.neutral).detail},set:{draft.overrideDetail(a,$0)}),
                          "填写本镜可见的特征",2)
                }.padding(12).background(soft,in:RoundedRectangle(cornerRadius:12))
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    var events:some View {
        VStack(alignment:.leading,spacing:14){
            if let prev=book.previous(e,i) {
                let hook=prev.link?.hook.clean ?? ""
                Text("承接前镜  "+(hook.isEmpty ? prev.exitText:hook))
                    .foregroundStyle(.secondary).font(.callout).textSelection(.enabled)
            }
            field("叙事目标",beat(\.purpose),"本镜让观众看到什么变化")
            field("场景与空间关系",$draft.scene,"地点、时段和主体位置")
            field("光影",optional(\.lightingNote),"主光来源、方向、色调，与同场前镜一致")
            HStack {
                Menu("@ 起始画面"){
                    ForEach(actors){a in
                        Button(a.kind+" · "+a.name){draft.openingText+=" "+ShotCues.tag(a,assets:actors)+" "}
                    }
                }.disabled(frozen || actors.isEmpty)
                Menu("@ 动作与运镜"){
                    ForEach(actors){a in
                        Button(a.kind+" · "+a.name){draft.movementText+=" "+ShotCues.tag(a,assets:actors)+" "}
                    }
                }.disabled(frozen || actors.isEmpty)
                Menu("追加时间点"){
                    ForEach(0..<20,id:\.self){n in
                        let pct=n*5
                        Button("\(pct)% · "+String(format:"%.2f 秒",Double(draft.end)*Double(pct)/2400)){
                            draft.movementText+=(draft.movementText.isEmpty ? "":"\n")+"[\(pct)%] "
                        }
                    }
                }.disabled(frozen)
            }
            Text("追加到对应栏末尾，可移动或修改。分时示例  [0%] @[沈绫] 独自等候 [40%] @[林晓] 从右入画。按生成时长换算，生成预览可核对图号与秒数。")
                .font(.callout).foregroundStyle(.secondary)
            field("起始画面",$draft.openingText,"第一帧的构图、角色与初始姿态",3)
            HStack(alignment:.top){
                field("景别与焦段",beat(\.scale),"近景、50 mm")
                field("轴线与视线",beat(\.axis),"机位、视线和运动方向")
            }
            field("事件脚本 · 动作与运镜",$draft.movementText,"按起势、发展、收势写清动作顺序和相机运动",5)
            if draft.framePrompt.contains("%]") {
                if let parts=try? ShotCues.intervals(draft.framePrompt,end:draft.end) {
                    VStack(alignment:.leading,spacing:8) {
                        Text("片段内分镜 · \(parts.count) 段").font(.headline).foregroundStyle(iris)
                        ForEach(parts.indices,id:\.self){index in
                            HStack(alignment:.top){
                                Text(parts[index].clock).font(.caption.monospacedDigit()).foregroundStyle(iris)
                                Text(parts[index].text).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                            }
                        }
                    }.padding(12).background(soft,in:RoundedRectangle(cornerRadius:10))
                }else{Text("检查每段内容及时间点，须从 [0%] 开始并依次递增。").foregroundStyle(.orange)}
            }
            field("一致性限制",optional(\.consistencyNote),"服装、发型、持物手、道具数量等",2)
            if !draft.caption.clean.isEmpty {
                Text("对白参考 · 修改字幕或配音请到「剪辑与导出」").font(.callout.bold())
                Text(draft.caption).textSelection(.enabled).foregroundStyle(.secondary)
            }
        }
    }
    var continuityPanel:some View {
        VStack(alignment:.leading,spacing:14){
            Text("接续与转场").font(.title3.bold())
            if draft.link != nil {
                Picker("入镜方式",selection:link(\.transition)){
                    Text("开场").tag("open")
                    Text("延续动作").tag("continue")
                    Text("同场换机位").tag("match")
                    Text("换场").tag("cut")
                    Text("时间变化").tag("time")
                }.pickerStyle(.segmented).disabled(frozen)
                field("入镜状态",link(\.entry),"承接上一镜的具体动作与状态")
                HStack(alignment:.top){
                    field("接续地点",link(\.place),"同一空间使用相同名称")
                    field("时段",link(\.light),"与场景时段保持一致")
                }
            }else if !frozen {
                Button("补充入镜信息和钩子"){
                    let first=String(draft.openingText.prefix(180))
                    draft.link=ShotLink(entry:first,transition:i==0 ? "open":"match",place:"",light:"",hook:"")
                }
            }
            field("收势与持物",$draft.handoff,"本镜结束时的动作落点")
            HStack(alignment:.top) {
                field("人物位置",continuity(\.position),"画面位置")
                field("动作姿态",continuity(\.pose),"手势与姿态")
            }
            HStack(alignment:.top) {
                field("朝向与视线",continuity(\.facing),"朝向谁或什么")
                field("情绪",continuity(\.emotion),"最后的情绪")
            }
            Divider()
            Text("以下供剪辑和下一镜参考，生成本镜时会分开处理。").font(.caption).foregroundStyle(.secondary)
            field("转场切点",beat(\.cut),"在何时切出本镜")
            field("下一镜接续",continuity(\.next),"接下去的动作或反应")
            if draft.link != nil {field("剧情钩子",link(\.hook),"原剧本留下的问题、证物或悬念，可留空")}
        }
    }
    var body:some View {
        let size=NSScreen.main?.visibleFrame.size ?? CGSize(width:1200,height:800)
        VStack(alignment:.leading,spacing:16){
            HStack {
                Text("第 \(i+1) 镜 · 片段提示词").font(.title2.bold())
                Text(String(format:"%.2f 秒",Double(draft.frames)/24)).foregroundStyle(.secondary)
                Spacer()
                Picker("",selection:$preview){
                    Text("分项编辑").tag(false)
                    Text("生成预览").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:220)
            }
            if preview {
                ScrollView {
                    let work=previewBook
                    VStack(alignment:.leading,spacing:12){
                        Text("按本镜当前设置预览。最终内容以任务记录为准。").foregroundStyle(.secondary)
                        CaptureNotes(check:work.captureCheck(e,i))
                        if let p=try? work.previewPrompts(e,i) {TaskPrompts(p:p)}
                        else{Text(work.captureCheck(e,i).blockers.first ?? "参考图设置有冲突，请核对本镜首帧与参考图。").foregroundStyle(.orange)}
                    }.padding(12)
                }
            }else{
                HStack(alignment:.top,spacing:18){
                    ScrollView {castPanel.padding(.trailing,8)}.frame(width:min(390,size.width*0.29))
                    Divider()
                    ScrollView {
                        VStack(alignment:.leading,spacing:18){
                            events
                            Divider()
                            continuityPanel
                        }.padding(.horizontal,8)
                    }
                }
            }
            Divider()
            HStack {
                if draft.link?.valid==false {
                    Text("请填写入镜状态。接续字段各限 180 字，使用单行文本。").foregroundStyle(.orange)
                }else if frozen {
                    Text("本镜任务待核对，当前仅供查看。").foregroundStyle(.orange)
                }else{
                    Text("仅保存设置，不提交生成。原候选片段保留。").foregroundStyle(.secondary)
                }
                Spacer()
                Button(frozen ? "关闭":"取消"){dismiss()}.keyboardShortcut(.cancelAction)
                if !frozen {
                    Button("保存到本镜"){
                        guard !frozen else{return}
                        source=draft
                        dismiss()
                    }.buttonStyle(.borderedProminent).tint(iris)
                        .disabled(draft.link?.valid==false || draft.framePrompt.clean.isEmpty || draft==source)
                }
            }
        }.padding(22).frame(width:min(1240,size.width*0.9),height:min(960,size.height*0.86))
            .background(surface).preferredColorScheme(.dark)
    }
}

private struct DesignFields:View {
    @Binding var item:ArtItem
    var body:some View {
        let fields=DesignBrief.fields(item.kind)
        if !fields.isEmpty {
            DisclosureGroup("固定细节 · "+item.kind+" · 已标注 \(fields.filter{!item.designValue($0.0).clean.isEmpty}.count)/\(fields.count)"){
                VStack(alignment:.leading,spacing:8){
                    Text("分项与上方设定同步。旧项目未标注的描述仍有效，冲突时请先修改原文。留空不补写，临时变化写在对应分镜。").font(.callout).foregroundStyle(.secondary)
                    let notes=item.distanceNotes
                    if !notes.isEmpty {
                        Text("按景别选细节 · 拍摄建议").bold().foregroundStyle(iris)
                        ForEach(notes,id:\.self){line in Text(line).font(.callout).textSelection(.enabled)}
                    }
                    ForEach(fields.indices,id:\.self){i in
                        let key=fields[i].0
                        HStack{
                            Text(key).frame(width:80,alignment:.leading)
                            TextField(fields[i].1,text:Binding(get:{item.designValue(key)},set:{item.setDesign(key,$0)}))
                                .textFieldStyle(.roundedBorder).disabled(item.locked || item.pendingImage != nil)
                        }
                    }
                }.padding(.vertical,8)
            }
        }
    }
}
