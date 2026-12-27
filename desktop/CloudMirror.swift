import SwiftUI

// This inspector receives an already connected client. It never calls startup,
// prepare, upload, submit, interrupt, or any queue management operation.
struct CloudWorkflow:Identifiable {
    struct Line:Identifiable {
        let id:String,value:String
    }
    let id:String,phase:String
    var title:String
    var nodes=[String](),models=[String](),texts=[Line](),images=[Line]()
    var input:PromptDelivery?
    var h3Path:H3Path?
    var number=0.0

    static func safePath(_ path:String)->Bool {
        !path.isEmpty && path.utf8.count<1024 && !path.contains("\\") && !path.contains(":") &&
        !path.contains("%") && !path.contains("?") && !path.contains("#") &&
        path.rangeOfCharacter(from:.controlCharacters)==nil &&
        path.split(separator:"/",omittingEmptySubsequences:false).allSatisfy{!$0.isEmpty && $0 != ".." && $0 != "."}
    }
    static func isImage(_ path:String)->Bool {
        safePath(path) && ["jpg","jpeg","png","webp"].contains((path as NSString).pathExtension.lowercased())
    }
    static func job(_ row:[Any],phase:String)->Self? {
        guard row.count>=2,let id=row[1] as? String,!id.isEmpty else{return nil}
        let graph=row.count>2 ? row[2] as? Obj:nil
        var job=Self(id:id,phase:phase,title:"工作流未返回")
        job.number=(row[0] as? NSNumber)?.doubleValue ?? 0
        if let graph {job.unpack(graph)}
        return job
    }
    static func jobs(_ queue:Obj)->[Self] {
        ["queue_running","queue_pending"].flatMap{key in
            (queue[key] as? [[Any]] ?? []).compactMap{job($0,phase:key=="queue_running" ? "运行中":"排队中")}
        }
    }
    static func recent(_ history:Obj)->[Self] {
        history.compactMap{(id,value)->Self? in
            guard let entry=value as? Obj,let row=entry["prompt"] as? [Any],row.count>2,row[1] as? String==id else{return nil}
            let failed=(entry["status"] as? Obj)?["status_str"] as? String=="error"
            return job(row,phase:failed ? "失败":"已结束")
        }.sorted{$0.number>$1.number}
    }
    mutating func unpack(_ graph:Obj) {
        input=PromptDelivery.read(graph,video:true) ?? PromptDelivery.read(graph,video:false)
        if input?.isVideo==true {
            input?.h3Chain=H3Path.chain(graph)
            if input?.h3Chain != nil {h3Path=H3Path.actual(graph)}
        }
        let uiNodes=graph["nodes"] as? [Obj]
        func register(_ type:String,_ key:String,_ args:Obj,_ values:[Any]) {
            let upstream=args.keys.sorted().compactMap{slot -> String? in
                guard let wire=args[slot] as? [Any],wire.count==2,let from=wire.first as? String,graph[from] != nil else{return nil}
                return slot+" ← "+from
            }
            let tuning=["width","height","length","frames","steps","cfg","fps","denoise","noise_seed","seed","frame_idx"].compactMap{slot in
                (args[slot] as? NSNumber).map{slot+" "+$0.stringValue}
            }
            let notes=(upstream+tuning).joined(separator:" · ")
            nodes.append(key+" · "+type+(notes.isEmpty ? "":"\n    "+notes))
            for field in ["unet_name","ckpt_name","lora_name","vae_name","clip_name"] {
                if let name=args[field] as? String,!name.contains("://"),!models.contains(name) {models.append(name)}
            }
            if type=="LoadImage",let name=(args["image"] ?? values.first) as? String,Self.isImage(name){
                images.append(Line(id:key,value:name))
            }
            // Keep only prompt fields, never authentication or arbitrary widget values.
            for field in ["prompt","text","positive_prompt","negative_prompt","positive","negative"] {
                if let value=args[field] as? String,!value.isEmpty {
                    texts.append(Line(id:key+" · "+type+" · "+field,value:value))
                }
            }
            if key=="18",type=="PrimitiveStringMultiline",input?.kind==QwenStill.node,let negative=input?.negative {
                texts.append(Line(id:"18 · 负面提示词 → 4 · negative_prompt",value:negative))
            }
            if type=="CLIPTextEncode" || type=="CLIPTextEncodeFlux" || type.hasPrefix("MiniMaxH3") || type.hasPrefix("TextEncodeQwen") {
                if let value=values.first as? String,!value.isEmpty {texts.append(Line(id:key+" · "+type,value:value))}
            }
        }
        if let uiNodes {
            let links=graph["links"] as? [[Any]] ?? []
            for node in uiNodes {
                guard let kind=node["type"] as? String else{continue}
                let id=String(describing:node["id"] ?? nodes.count)
                register(kind,id,node["inputs"] as? Obj ?? [:],node["widgets_values"] as? [Any] ?? [])
                let sources=links.filter{$0.count>=5 && String(describing:$0[3])==id}.map{String(describing:$0[1])}
                if !sources.isEmpty {nodes[nodes.count-1]+="  ← "+sources.joined(separator:", ")}
            }
        }else{
            for key in graph.keys.sorted(by:{$0.localizedStandardCompare($1) == .orderedAscending}) {
                guard let node=graph[key] as? Obj,let kind=node["class_type"] as? String else{continue}
                register(kind,key,node["inputs"] as? Obj ?? [:],[])
            }
        }
        if let input {
            let flux=(graph["9"] as? Obj)?["class_type"] as? String=="Flux2Scheduler"
            title=input.isVideo ? (input.kind.contains("Reference") ? "H3 多参考视频":"H3 视频"):(flux ? "FLUX 绘图":input.kind==QwenStill.node ? QwenStill.label:"图像工作流")
            var ordered=[Line]()
            for (n,slot) in input.pictures.enumerated(){
                let name=input.isVideo ? String(slot.split(separator:"=",maxSplits:1).last ?? ""):slot
                guard Self.isImage(name) else{continue}
                let tag:String
                if let indices=input.motionIndices,let j=["90=","92=","94="].firstIndex(where:slot.hasPrefix),indices.indices.contains(j+1) {
                    tag="中间关键帧 \(j+1) · 第 \(indices[j+1]) 帧 · "+String(format:"%.2f 秒",Double(indices[j+1])/24)
                }else{
                    tag=slot.hasPrefix("86=") || slot.hasPrefix("first_frame=") ? "首帧":slot.hasPrefix("88=") ? "尾帧":slot.hasPrefix("90=") ? "中间关键帧 · "+String(format:"%.2f 秒",Double(input.middleIndex ?? 0)/24):"参考图 \(n+1)"
                }
                ordered.append(Line(id:tag,value:name))
            }
            images=ordered+images.filter{line in !ordered.contains(where:{$0.value==line.value})}
        }else if !nodes.isEmpty {title=models.first ?? nodes.first ?? "云端工作流"}
    }
    func local(_ jobs:[Project])->(String,PromptDelivery)? {
        for p in jobs {
            guard let call=p.workflowCalls?.last(where:{$0.delivery?.taskID==id}),let record=call.delivery else{continue}
            return (p.creationGoal ?? call.name,record)
        }
        return nil
    }
}

extension Client {
    func workflowNames()async throws->[String] {
        let files=try await data("userdata",params:["dir":"workflows","recurse":"true"])
        guard let names=try JSONSerialization.jsonObject(with:files) as? [String] else{throw Issue("云端没有返回工作流目录。")}
        return names.filter{CloudWorkflow.safePath($0) && $0.lowercased().hasSuffix(".json")}.sorted()
    }
    func readWorkflow(_ name:String)async throws->CloudWorkflow {
        guard CloudWorkflow.safePath(name),name.lowercased().hasSuffix(".json") else{throw Issue("工作流名称无效。")}
        var result=CloudWorkflow(id:name,phase:"云端文件",title:name)
        let response=try await data("userdata/workflows/"+name)
        guard response.count<=16*1024*1024 else{throw Issue("工作流文件过大，无法预览。")}
        let file=try obj(response)
        result.unpack(file["prompt"] as? Obj ?? file)
        result.title=name
        return result
    }
    func remoteInput(_ name:String)async throws->Data {
        guard CloudWorkflow.isImage(name) else{throw Issue("不支持此输入图片。")}
        let pieces=name.split(separator:"/")
        let bytes=try await data("view",params:["filename":String(pieces.last!),"subfolder":pieces.dropLast().joined(separator:"/"),"type":"input"])
        guard bytes.count<=32*1024*1024 else{throw Issue("云端图片超过 32 MB。")}
        return bytes
    }
}

struct CloudMirror:View {
    @ObservedObject var s:Studio
    @State private var refresh=0
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack {
                Label("优云工作流核对",systemImage:"checkmark.rectangle.stack").font(.title2.bold())
                Text("只读").font(.callout.bold()).foregroundStyle(.mint)
                Spacer()
                Button("刷新"){refresh+=1}.disabled(!s.ready)
            }
            if s.ready,let c=s.client {
                MirrorBrowser(client:c,jobs:s.jobs).id(String(describing:ObjectIdentifier(c.inputs))+"-\(refresh)")
            }else{
                ContentUnavailableView("尚未连接烟火 AI",systemImage:"icloud.slash",
                    description:Text("连接后显示优云任务和工作流。本页不会自动开机或提交生成。"))
                    .frame(minHeight:340)
            }
        }.panel()
    }
}

struct MirrorBrowser:View {
    let client:Client,jobs:[Project]
    @State private var queue=[CloudWorkflow]()
    @State private var recent=[CloudWorkflow]()
    @State private var files=[String]()
    @State private var tab=0
    @State private var selected:String?
    @State private var filename:String?
    @State private var file:CloudWorkflow?
    @State private var error=""
    @State private var pastError=""
    @State private var filesError=""
    @State private var fileError=""
    @State private var updated:Date?
    var rows:[CloudWorkflow] {queue+recent.filter{item in !queue.contains(where:{$0.id==item.id})}}
    var focus:CloudWorkflow? {
        if tab==1 {return file?.id==filename ? file:nil}
        if let selected {return rows.first{$0.id==selected}}
        return rows.first
    }
    func refreshJobs()async {
        while !Task.isCancelled {
            do {
                let active=try await client.get("queue")
                try Task.checkCancellation()
                queue=CloudWorkflow.jobs(active);updated=Date();error=""
            }catch is CancellationError{return}
            catch {self.error="实时队列读取失败，等待重连。";queue=[];updated=nil}
            do {try await Task.sleep(for:.seconds(3))}catch{return}
        }
    }
    func refreshHistory()async {
        while !Task.isCancelled {
            do {
                let saved=try obj(await client.data("history",params:["max_items":"12"]))
                try Task.checkCancellation()
                recent=CloudWorkflow.recent(saved);pastError=""
            }catch is CancellationError{return}
            catch {recent=[];pastError="暂时无法读取近期任务。"}
            do {try await Task.sleep(for:.seconds(12))}catch{return}
        }
    }
    func row(_ title:String,_ detail:String,_ active:Bool,_ action:@escaping ()->Void)->some View {
        Button(action:action){
            VStack(alignment:.leading,spacing:6){
                Text(title).font(.headline).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
                .background(active ? iris.opacity(0.2):soft,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(active ? iris:Color.clear))
        }.buttonStyle(.plain)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Picker("来源",selection:$tab){
                    Text("实时与近期任务").tag(0)
                    Text("云端工作流").tag(1)
                }.labelsHidden().pickerStyle(.segmented).frame(width:310)
                if tab==0 {
                    Button("跟随当前任务"){selected=nil}.disabled(selected==nil)
                    Spacer()
                    if let updated {
                        Text("每 3 秒查队列 · "+updated.formatted(date:.omitted,time:.standard)).font(.caption)
                    }
                }else{Text("保存的模板参数仅供参考，执行输入见实时任务。").font(.callout)}
            }
            if tab==0 && !error.isEmpty {Text(error).foregroundStyle(.orange)}
            HStack(alignment:.top,spacing:18){
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:8) {
                        if tab==0 {
                            if queue.isEmpty && updated != nil {Text("当前无运行或排队任务").font(.caption).foregroundStyle(.secondary)}
                            if !pastError.isEmpty {Text(pastError).font(.caption)}
                            if rows.isEmpty {Text(updated==nil ? "等待队列数据":"暂无运行、排队或近期任务").foregroundStyle(.secondary)}
                            ForEach(rows){item in
                                row(item.phase+" · "+item.title,item.local(jobs)?.0 ?? String(item.id.prefix(12)),focus?.id==item.id){selected=item.id}
                            }
                        }else{
                            if files.isEmpty {Text(filesError.isEmpty ? "云端没有已保存的工作流":filesError).foregroundStyle(.secondary)}
                            ForEach(files,id:\.self){name in
                                row((name as NSString).lastPathComponent,name,filename==name){filename=name}
                            }
                        }
                    }.padding(3)
                }.frame(width:278)
                Divider()
                if let focus {
                    ScrollView {
                        MirrorDetail(client:client,item:focus,local:tab==0 ? focus.local(jobs):nil).id(focus.id)
                    }.frame(maxWidth:.infinity)
                }else{
                    ContentUnavailableView(tab==1 ? (fileError.isEmpty ? "选择云端工作流":fileError):(selected==nil ? "等待任务":"该任务已离开列表，请点跟随当前任务"),systemImage:"rectangle.stack")
                }
            }.frame(height:min(870,max(460,(NSScreen.main?.visibleFrame.height ?? 800)*0.62)))
        }
        .task{await refreshJobs()}
        .task{await refreshHistory()}
        .task{
            do {files=try await client.workflowNames();filename=files.first}
            catch {filesError="网关未提供云端工作流目录，仍可查看实时任务。"}
        }
        .task(id:tab==1 ? filename:nil){
            file=nil;fileError=""
            guard tab==1,let name=filename else{return}
            do {
                let found=try await client.readWorkflow(name)
                if !Task.isCancelled && name==filename {file=found}
            }catch {if !Task.isCancelled {fileError="读取云端文件失败，请刷新。"}}
        }
    }
}

struct MirrorDetail:View {
    let client:Client,item:CloudWorkflow,local:(String,PromptDelivery)?
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            Text(item.phase+" · "+item.title).font(.title3.bold()).foregroundStyle(iris).textSelection(.enabled)
            if item.phase != "云端文件" {
                Text("任务号  "+item.id).font(.caption.monospaced()).textSelection(.enabled)
                if let local {
                    Text(local.0).font(.headline)
                    if let input=item.input {
                        let match=local.1.samePrompts(as:input)
                        let refs=local.1.samePictures(as:input)
                        HStack {
                            Text(match ? "提示词逐字一致":"提示词有差异").foregroundStyle(match ? Color.mint:.orange)
                            Text(refs ? "输入图引用顺序一致":"输入图引用有差异").foregroundStyle(refs ? Color.mint:.orange)
                            Text(local.1.kind==input.kind ? "节点一致":"节点不同")
                            if let chain=local.1.qwenChain {
                                let same=chain==input.qwenChain
                                Text(same ? "千问工作流一致":"千问工作流有差异").foregroundStyle(same ? Color.mint:.orange)
                            }
                            if let chain=local.1.h3Chain {
                                let same=chain==input.h3Chain
                                Text(same ? "模型与采样一致":"模型或采样不同，需核对").foregroundStyle(same ? Color.mint:.orange)
                            }
                        }.font(.callout.bold())
                        HStack(alignment:.top,spacing:14){
                            PromptField(title:"智驾定稿 · \(local.1.text.count) 字符",text:.constant(local.1.text),frozen:true)
                            PromptField(title:"优云节点 · \(input.text.count) 字符",text:.constant(input.text),frozen:true)
                        }
                        if let negative=local.1.negative {
                            PromptField(title:"智驾定稿 · 负面提示词",text:.constant(negative),frozen:true)
                        }
                    }else{Text("云端未返回可核对的节点，无法确认一致性。").foregroundStyle(.orange)}
                }else{Text("没有对应的本机提交记录，仅展示优云返回的内容。").foregroundStyle(.secondary)}
            }
            if let path=item.h3Path {Text("云端 H3 路径 · "+path.rawValue).font(.callout.bold()).foregroundStyle(iris)}
            if item.nodes.isEmpty {
                Text("云端未返回工作流节点。").foregroundStyle(.orange)
            }else{
                if !item.models.isEmpty {Text(item.models.joined(separator:" · ")).font(.callout).textSelection(.enabled)}
                if item.images.isEmpty {Text("工作流中未发现可读取的输入图。").foregroundStyle(.secondary)}
                ForEach(item.images.indices,id:\.self){index in
                    let photo=item.images[index]
                    let paths=local?.1.originals ?? []
                    let path=paths.indices.contains(index) ? paths[index]:nil
                    MirrorPhoto(client:client,name:photo.value,caption:photo.id,path:path)
                        .id(photo.value+"｜"+(path ?? ""))
                }
                ForEach(item.texts){line in
                    if local==nil || item.input?.text != line.value {
                        PromptField(title:"优云 · "+line.id,text:.constant(line.value),frozen:true)
                    }
                }
                if item.texts.isEmpty && item.input==nil {Text("未发现可展示的文字提示词。").foregroundStyle(.secondary)}
                DisclosureGroup("工作流节点 · \(item.nodes.count) 个"){
                    Text(item.nodes.joined(separator:"\n")).frame(maxWidth:.infinity,alignment:.leading)
                        .font(.callout.monospaced()).textSelection(.enabled)
                }
            }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct MirrorPhoto:View {
    let client:Client,name:String,caption:String,path:String?
    @State private var remote:CGImage?
    @State private var original:CGImage?
    @State private var verdict="正在读取优云原图…"
    @State private var matched=false
    @State private var zoom=false
    @State private var localZoom=false
    @Environment(\.displayScale) private var scale
    static func decode(_ data:Data)->CGImage? {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              let info=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w=info[kCGImagePropertyPixelWidth] as? Int,let h=info[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=16384,h<=16384,w*h<=48_000_000 else{return nil}
        return CGImageSourceCreateImageAtIndex(source,0,nil)
    }
    func preview(_ img:CGImage,_ label:String,_ local:Bool)->some View {
        Button{localZoom=local;zoom=true}label:{
            VStack(alignment:.leading){
                Image(decorative:img,scale:1).resizable().scaledToFit()
                    .frame(maxWidth:.infinity).frame(height:200).background(graphite).clipped()
                Text(label+" · \(img.width) × \(img.height) · 查看原图").font(.callout)
            }
        }.buttonStyle(.plain)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(caption+" · "+name).font(.caption).textSelection(.enabled)
            HStack {
                if let original {preview(original,"智驾",true)}
                if let remote {preview(remote,"优云",false)}
            }
            Text(verdict).font(.callout.bold()).foregroundStyle(matched ? Color.mint:.orange)
        }.padding(12).background(soft,in:RoundedRectangle(cornerRadius:12))
        .task {
            do {
                let data=try await client.remoteInput(name)
                try Task.checkCancellation()
                guard let image=Self.decode(data) else{throw Issue("云端未返回可显示的图片。")}
                remote=image
                if let path,let local=try? Data(contentsOf:URL(fileURLWithPath:path),options:.mappedIfSafe) {
                    matched=local==data
                    original=matched ? image:Self.decode(local)
                    verdict=matched ? "原图逐字节一致 · \(data.count) 字节":"原图字节不一致，请核对本机文件及云端输入。"
                }else{verdict="已读取云端原图，缺少本机原文件。"}
            }catch{verdict="未能读取云端输入图，图片可能已被清理。"}
        }
        .sheet(isPresented:$zoom){
            let size=NSScreen.main?.visibleFrame.size ?? CGSize(width:1200,height:760)
            VStack{
                HStack{
                    Text((localZoom ? "智驾":"优云")+" · 原始像素 1∶1")
                    Spacer()
                    Button("关闭"){zoom=false}.keyboardShortcut(.cancelAction)
                }
                ScrollView([.horizontal,.vertical]){
                    if let img=localZoom ? original:remote {
                        Image(decorative:img,scale:scale).interpolation(.none).fixedSize()
                    }
                }
            }.padding(20).frame(width:size.width*0.8,height:size.height*0.8)
        }
    }
}

enum FlowVersions {
    static let names=["原版","按当前画面分配参考图","人物与专属造型绑定","引导帧构图检查","分时正向提示词","动作关键帧与接续","","","稳定八步与定格校验"]
    static let notes=["保留 4.49.28 的图序与主体规则","优先保留明确在场人物与点名道具，仍限三张","同一人只定义一次，图号和上传顺序保持不变","关键接触点留边，复核 H3 中心裁切风险","按画面、动作时序和收势组织提示，分离对白与画面","交接与格挡按动作段选帧，保持手势、朝向与道具归属","","","八步 v1.0，按动作时刻绑定引导帧并复检。缺少对应八步模型时停止提交。"]
    // IDs 6 and 7 remain reserved for archived receipts.
    static let available=names.indices.filter{!names[$0].isEmpty}
    static func retired(_ n:Int?)->Bool {n==6 || n==7}
    static func label(_ n:Int)->String {n==8 ? "W1.5.1":n==7 ? "W1.6.1":"W1."+String(n)+".0"}
    static func key(_ id:UUID?)->String {"studio.flow.1."+(id?.uuidString ?? "default")}
    static func current(_ id:UUID?,_ prefs:UserDefaults = .standard)->Int {
        let n=(prefs.object(forKey:key(id)) as? Int) ?? (prefs.object(forKey:key(nil)) as? Int) ?? 8
        return retired(n) ? 8 : (available.contains(n) ? n:0)
    }
    static func select(_ n:Int?,_ id:UUID?,_ prefs:UserDefaults = .standard) {
        if let n,names.indices.contains(n){prefs.set(retired(n) ? 8:n,forKey:key(id))}
        else if n==nil {prefs.removeObject(forKey:key(id))}
    }
}
extension Drama {var flowEdition:Int {FlowVersions.current(id)}}

struct FlowPanel:View {
    @ObservedObject var s:Studio
    @ObservedObject var d:Director
    @State private var open=false
    @State private var revision=0
    private var locked:Bool {s.busy || s.directing || d.automated}
    private func change(_ n:Int?,global:Bool=false){
        guard !locked else{return}
        FlowVersions.select(n,global ? nil:d.book.id)
        revision+=1
    }
    var body:some View {
        HStack {
            Label("拍摄工作流",systemImage:"point.3.connected.trianglepath.dotted").bold()
            Text(FlowVersions.label(d.book.flowEdition)).foregroundStyle(iris)
            Text(d.book.title).lineLimit(1)
            Spacer()
            Button("版本管理"){open=true}
        }.sheet(isPresented:$open){
            VStack(alignment:.leading,spacing:16){
                HStack{Text("拍摄工作流 · 版本管理").font(.title2.bold());Spacer();Button("完成"){open=false}}
                Text("当前工程 "+d.book.title+" · "+FlowVersions.label(d.book.flowEdition)).bold()
                Picker("本项目绘图模型",selection:Binding(get:{d.book.legacyDrawing==true},set:{legacy in
                    guard !locked else{return}
                    d.book.legacyDrawing=legacy ? true:nil
                })) {
                    Text(QwenStill.label+" · 独立负面提示词").tag(false)
                    Text("旧版 · FLUX.2 Klein / 千问 Turbo").tag(true)
                }.disabled(locked)
                Picker("引导帧构图策略",selection:Binding(get:{StillEdition.current(d.book.id)},set:{value in
                    guard !locked else{return}
                    UserDefaults.standard.set(value,forKey:StillEdition.key(d.book.id));revision+=1
                })) {
                    ForEach(StillEdition.labels.indices,id:\.self){v in Text(StillEdition.labels[v]).tag(v)}
                }.disabled(locked)
                Text("绘图与视频版本独立。新绘资产和引导帧使用所选模型，局部换装保留原工作流。智能调度绘制引导帧时，F2 每帧向 DeepSeek 发送分镜、资产文字和质检摘要，最多两次，可能产生费用。只影响新建任务。").font(.callout).fixedSize(horizontal:false,vertical:true)
                ScrollView { VStack(spacing:6) { ForEach(FlowVersions.available,id:\.self){i in
                    HStack {
                        VStack(alignment:.leading,spacing:6){
                            Text(FlowVersions.label(i)+"   "+FlowVersions.names[i]).bold()
                            Text(FlowVersions.notes[i]).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("固定本项目"){change(i)}
                        Button(FlowVersions.current(nil)==i ? "全局默认":"设为默认"){
                            change(i,global:true)
                        }.disabled(FlowVersions.current(nil)==i)
                    }.disabled(locked).padding(12).background(Color.secondary.opacity(0.1),in:RoundedRectangle(cornerRadius:12))
                } } }.frame(minHeight:240,maxHeight:315)
                HStack{
                    let pinned=UserDefaults.standard.object(forKey:FlowVersions.key(d.book.id)) != nil
                    Text(pinned ? "本项目已固定":"本项目跟随全局默认").foregroundStyle(iris)
                    if pinned {Button("恢复跟随默认"){change(nil)}.disabled(locked)}
                }
                FlowArchive(jobs:s.jobs.filter{$0.flowProject==d.book.id})
                Text("全局默认适用于所有未固定项目。运行中禁止切换。版本切换不连接优云，提交前仍需校验云端依赖。").font(.callout)
            }.id(revision).padding(24).frame(width:760)
        }
    }
}

private struct FlowArchive:View {
    let jobs:[Project]
    @State private var inspect=false
    @State private var pick=0
    private var calls:[(String,Data)] {
        jobs.flatMap{job in
            (job.workflowCalls ?? []).compactMap{call -> (String,Data)? in
                guard let edition=call.flowEdition,let data=call.submittedGraph else{return nil}
                let label=FlowVersions.label(edition)+" · "+(job.creationGoal ?? "")+" · "+call.name
                return (label,data)
            }.reversed()
        }
    }
    var body:some View {
        let list=calls
        Button("查看本项目提交快照 · \(list.count)"){pick=0;inspect=true}.disabled(list.isEmpty)
            .sheet(isPresented:$inspect){
                VStack(alignment:.leading){
                    Text("本机提交图 · 只读，旧任务不补造快照").font(.headline)
                    Picker("调用",selection:$pick){
                        ForEach(list.indices,id:\.self){n in Text("\(n+1) · "+list[n].0).tag(n)}
                    }
                    if list.indices.contains(pick),let graph=try? obj(list[pick].1),
                       let bytes=try? JSONSerialization.data(withJSONObject:graph,options:[.prettyPrinted,.sortedKeys]) {
                        ScrollView{Text(verbatim:String(decoding:bytes,as:UTF8.self)).font(.system(.callout,design:.monospaced)).textSelection(.enabled)}
                    }
                    Button("完成"){inspect=false}
                }.padding().frame(width:820,height:540)
            }
    }
}
