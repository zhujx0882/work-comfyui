import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

extension Project {
    func validateClip(_ url:URL)async throws {
        let asset=AVURLAsset(url:url)
        guard let video=try await asset.loadTracks(withMediaType:.video).first else{throw Issue("成片视频轨不可读，请检查源片。")}
        let span=try await video.load(.timeRange).duration.seconds
        guard span.isFinite,span>0,api != nil || span>=Double(nativeFrames == nil ? 5:(seconds ?? 5)) else {throw Issue("下载片段时长不足，已保留云端回执。")}
        if videoToken != nil {
            let reader=try AVAssetReader(asset:asset)
            let stream=AVAssetReaderTrackOutput(track:video,outputSettings:nil)
            reader.add(stream)
            guard reader.startReading() else{throw Issue("视频无法读取，已保留回执。")}
            var count=0
            while stream.copyNextSampleBuffer() != nil {count+=1}
            guard reader.status == .completed,count>0 else{throw Issue("视频不完整，已保留回执。")}
        }
    }
}

@MainActor final class Studio:ObservableObject {
    @Published var tab=6 {
        didSet {if oldValue==1 && tab != 1 {taskIssueBook=nil}}
    }
    @Published var taskIssueBook:UUID?
    @Published var taskIssueSelection:UUID?
    func showTaskIssues(_ book:UUID) {
        taskIssueBook=book
        tab=1
    }
    @Published var address=UserDefaults.standard.string(forKey:"server") ?? ""
    @Published var gateway=""
    @Published var writerList:[WriterModel]?
    @Published var loadingWriters=false
    @Published var writerNotice=""
    @Published var checkingBlocking=false
    @Published var blockingReport=UserDefaults.standard.string(forKey:"lastBlockingReport") ?? ""
    @Published var writerUpdated:Date?
    var writerRequest=UUID()
    @Published var key="" {
        didSet {
            if oldValue != key {
                writerRequest=UUID();writerList=nil;writerUpdated=nil
                loadingWriters=false;writerNotice=""
            }
        }
    }
    @Published var model=UserDefaults.standard.string(forKey:"model") ?? "deepseek-flash"
    @Published var ready=false
    var frameCheck:((URL)async throws->Inspection)?
    private var productionLock:MaintenanceLock?
    private func markProduction() {
        #if !TESTING
        guard powerFence==nil else{return}
        guard busy || directing || active != nil || preparingJob != nil || pending != nil else {productionLock=nil;return}
        if productionLock==nil {productionLock=try? MaintenanceLock.production()}
        #endif
    }
    var directing=false {didSet{markProduction()}}
    @Published var busy=false {didSet{markProduction()}}
    @Published var phaseStart:Date?
    @Published var shotBatch:ShotBatch?
    @Published var sampling:SamplingProgress?
    @Published var status="等待连接烟火AI"
    @Published var report=""
    @Published var device=""
    @Published var draft=UserDefaults.standard.string(forKey:"draft") ?? "" {didSet{UserDefaults.standard.set(draft,forKey:"draft")}}
    @Published var secondsText="60" {didSet{if secondsText != oldValue {editing=false}}}
    var seconds:Int? {
        guard let n=Int(secondsText.clean),(1...Storyboard.maxSeconds).contains(n) else{return nil}
        return n
    }
    var count:Int {((seconds ?? 0)+4)/5}
    @Published var width=1280
    var videoFormat:VideoFormat {VideoFormat(rawValue:width) ?? .hd}
    @Published var inspectingCloud=false
    @Published var mode="文生视频" {didSet{inspectingCloud=false}}
    @Published var drawBoards=false
    @Published var visualGuide=""
    @Published var assets=StoryAssets()
    var makeBoards:Bool {mode=="文生视频" && drawBoards}
    @Published var image:URL?
    @Published var referenceMovie:URL?
    @Published var imitationRequest=""
    @Published var includeSpeech=true
    @Published var adaptation=""
    @Published var analysisSummary=""
    #if TESTING
    var testWriter:Client?
    var testBlocking=false
    #endif
    static var templates:URL {FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/智驾工作流",isDirectory:true)}
    @Published var custom:URL?
    @Published var writing:WritingPreview?
    #if TESTING
    @Published var stillPrompt=""
    #else
    @Published var stillPrompt=UserDefaults.standard.string(forKey:"stillPrompt") ?? "" {
        didSet{UserDefaults.standard.set(stillPrompt,forKey:"stillPrompt")}
    }
    #endif
    @Published var stillFormat=StillFormat.landscape
    @Published var fluxSeedText=""
    @Published var englishFlux=false
    @Published var stillExclusions=""
    var lastFluxSeed:Int? {
        for job in jobs where job.mode=="文生图" && job.stillFormat != nil && job.guideRecipe==nil {
            if let seed=job.workflowCalls?.last?.seed ?? job.videoSeed {return seed}
            if let raw=job.api,let graph=try? obj(raw),let noise=graph["6"] as? Obj,
               let seed=(noise["inputs"] as? Obj)?["noise_seed"] as? Int {return seed}
        }
        return nil
    }
    static func fluxSeed(_ input:String)throws->Int {
        if input.clean.isEmpty {return Int.random(in:1...2147483647)}
        guard let seed=Int(input.clean),(1...2147483647).contains(seed) else{throw Issue("种子请填写 1 到 2147483647 之间的整数，留空则随机。")}
        return seed
    }
    @Published var apiPrompt=""
    var originalGoals=[WritingTarget:(original:String,optimized:String)]()
    func goalFor(_ target:WritingTarget)->String {
        let text=source(target)
        if let previous=originalGoals[target],previous.optimized==text {return previous.original.clean}
        return text.clean
    }
    var templateName:String {custom?.deletingPathExtension().deletingPathExtension().lastPathComponent ?? ""}
    var pictureTemplate:Bool {["图像全能工作流","AI影视分镜出图"].contains(templateName)}
    func templatesList()->[URL] {
        ((try? FileManager.default.contentsOfDirectory(at:Self.templates,includingPropertiesForKeys:nil)) ?? [])
            .filter{$0.lastPathComponent.hasSuffix(".api.json")}.sorted{$0.lastPathComponent<$1.lastPathComponent}
    }
    @Published var shots=[String]()
    @Published var jobs=Project.read()
    #if TESTING
    @Published var removedTasks=Set<String>()
    #else
    @Published var removedTasks=Set(UserDefaults.standard.stringArray(forKey:"removedTaskRecords") ?? []) {
        didSet {UserDefaults.standard.set(Array(removedTasks),forKey:"removedTaskRecords")}
    }
    #endif
    private func restoreResumedTask(_ job:Project?) {
        if let key=job?.id.uuidString,removedTasks.contains(key) {removedTasks.remove(key)}
    }
    @Published var active:Project? {didSet{markProduction();restoreResumedTask(active)}}
    @Published var preparingJob:Project? {didSet{markProduction();restoreResumedTask(preparingJob)}}
    @Published var pause=false
    @Published var preparePosts=false
    @Published var pending:Project? {didSet{markProduction()}}
    @Published var editing=false
    var failedStage:String?
    @Published var error="" {didSet {if error.isEmpty {failedStage=nil}}}
    @Published var noticeAsset:UUID?
    @Published var repairTarget:Recovery.Target?
    @Published var stateText=""
    @Published var sshCommand=UserDefaults.standard.string(forKey:"sshCommand") ?? ""
    @Published var hostKey=UserDefaults.standard.string(forKey:"hostKey") ?? ""
    @Published var loginSecret=""
    @Published var cloudPublic=""
    @Published var cloudPrivate=""
    @Published var boundID=UserDefaults.standard.string(forKey:"managedID") ?? "" {didSet{if oldValue != boundID {balance=BalanceStatus()}}}
    @Published var instanceID=UserDefaults.standard.string(forKey:"managedID") ?? Studio.suggestedID {didSet{if oldValue != instanceID {balance=BalanceStatus()}}}
    @Published var projectID=UserDefaults.standard.string(forKey:"managedProject") ?? "" {didSet{if oldValue != projectID {balance=BalanceStatus()}}}
    @Published var cloudChanged:Date?
    @Published var cloudInfo="尚未查询" {didSet{cloudChanged=Date()}}
    #if TESTING
    @Published var idleMinutes=DownloadIdle.standard
    #else
    @Published var idleMinutes=DownloadIdle.read(.standard)
    #endif
    var powerFence:PowerFence?
    @Published var repairDepth=0
    var inputExpiry=[UUID:Task<Void,Never>]()
    @Published var repairInputs=[UUID:MaintenanceLock]()
    @Published var repairFinished:Date?
    @Published var guardNotice:GuardNotice?
    @Published var autoStop=GuardStore.enabled {didSet{
        guard oldValue != autoStop else{return}
        #if !TESTING
        UserDefaults.standard.set(!autoStop,forKey:GuardStore.disabled)
        UserDefaults.standard.synchronize()
        #endif
        if !autoStop {
            cancelIdle()
            #if !TESTING
            UserDefaults.standard.removeObject(forKey:OwnedBoot.key)
            #endif
        }else if let lease,let api=try? cloudAPI(),connectedHost==api.account.binding {
            recordBoot(lease,api.account)
        }
    }}
    @Published var idleNote=""
    var idleTask:Task<Void,Never>?
    var idleWatch:IdleWatch?
    @Published var costs=CloudCosts()
    @Published var balance=BalanceStatus()
    @Published var receiptNote=""
    #if TESTING
    var simulatedLoad:Int?=0
    #endif
    @Published var lease:Lease?=nil
    @Published var times=StageTimes()
    @Published var rememberSSH=true
    @Published var hasSSH=UserDefaults.standard.string(forKey:"savedHost") != nil
    #if TESTING
    var testIdleClock:(()->TimeInterval)?
    var testAPI:CloudAPI?
    var testTransport:Client?
    #endif
    var connectedHost:String?
    @Published var disk:DiskSnapshot?
    @Published var diskTime:Date?
    @Published var diskError=""
    @Published var cleanupInfo=""
    @Published var readingDisk=false
    var tunnel:Tunnel? {didSet{disk=nil;diskTime=nil;diskError="";cleanupInfo=""}}
    func disconnect(){
        tunnel?.stop();tunnel=nil;gateway="";loginSecret="";connectedHost=nil
        reset()
    }
    func openTunnel(fromCloud:Bool=false) async throws {
        if !fromCloud {times=StageTimes()}
        let began=Date()
        let h=try PinnedHost(sshCommand,hostKey)
        ready=false;client=nil;catalog=nil;report="";device=""
        tunnel?.stop();tunnel=nil;connectedHost=nil;gateway=""
        status="验证主机并建立 SSH 连接…"
        let t=Tunnel()
        let secret=loginSecret.isEmpty ? (savedPassword(h) ?? "") : loginSecret
        loginSecret=""
        guard !secret.isEmpty else{throw Issue("请首次填写 SSH 密码，或在上方绑定优云 API。")}
        let pass:String
        do {pass=try await t.start(h,password:secret)}
        catch {t.stop();throw error}
        times.end("SSH",from:began)
        connectedHost=h.binding
        tunnel=t
        if managed {Task { [weak self,weak t] in
            guard let self,let t,self.tunnel===t else{return}
            await self.refreshDisk()
        }}
        t.ssh.terminationHandler={ [weak self,weak t] _ in
            Task { @MainActor in
                guard let self,let t,self.tunnel===t else{return}
                let shuttingDown=self.status=="等待优云确认关机…"
                self.disconnect()
                self.status=shuttingDown ? "等待优云确认关机…":"SSH 已断开，请核对实例后重新连接"
            }
        }
        UserDefaults.standard.set(sshCommand,forKey:"sshCommand")
        UserDefaults.standard.set(h.publicKey,forKey:"hostKey")
        if !fromCloud && rememberSSH {
            do {
                let data=try JSONEncoder().encode(Login(binding:h.binding,password:secret))
                try Vault.put(Self.sshItem,String(decoding:data,as:UTF8.self))
                UserDefaults.standard.set(h.binding,forKey:"savedHost")
                hasSSH=true
            }catch{stateText="已连接，但本机保存失败，未保存新密码。"}
        }
        address=Self.loop
        try await Task.sleep(nanoseconds:200_000_000)
        gateway=pass
        try await Task.sleep(nanoseconds:200_000_000)
        try await connect()
        if !fromCloud {times.end("连接和工作流总计",from:began)}
    }
    var catalog:Catalog?
    var client:Client?
    var saved=UserDefaults.standard.string(forKey:"server") ?? ""
    var userKey:String { "gateway/"+saved }
    func load(){
        if !saved.isEmpty && !saved.hasPrefix("http://127.0.0.1:18189"){gateway=Vault.get(userKey)}
        key=Vault.get("writer")

    }
    func reset(){
        cancelIdle()
        ready=false;report="";device="";client=nil;catalog=nil;status="等待连接烟火AI"
        if address.clean != saved {gateway=""}
    }
    func forget()throws {
        if !saved.isEmpty {try Vault.put(userKey,"")}
        try forgetLogin()
        try clearCloud()
        try Vault.put("writer","")
        UserDefaults.standard.removeObject(forKey:"server")
        tunnel?.stop();tunnel=nil;sshCommand="";hostKey="";loginSecret=""
        for k in ["sshCommand","hostKey"]{UserDefaults.standard.removeObject(forKey:k)}
        saved="";address="";key="";gateway="";reset()
        stateText="已移除本机保存的凭据"
    }
    func save()throws {
        if !address.clean.isEmpty {
            let end=try Client.endpoint(address).absoluteString
            if !gateway.clean.isEmpty && tunnel == nil {try Vault.put("gateway/"+end,gateway.clean)}
            saved=end;UserDefaults.standard.set(end,forKey:"server")
        }
        if !key.clean.isEmpty {try Vault.put("writer",key.clean)}
        UserDefaults.standard.set(model.clean,forKey:"model")
        stateText="已保存到本机"
    }
    func perform(stage:String?=nil,production:Bool=false,_ operation:@escaping () async throws ->Void){
        if busy{return}
        busy=true;error="";repairTarget=nil;noticeAsset=nil
        #if !TESTING
        if managed && productionLock==nil {
            guard (try? MaintenanceLock("lab-worker.lock"))==nil,
                  let demand=try? MaintenanceLock("production-demand.lock",shared:true) else{
                busy=false;error="无法确认维护状态，优云可能正在切换电源，请稍后再试。";return
            }
            status="等待实验室保存当前样片，随后自动继续正式任务"
            Task { @MainActor in
                defer {withExtendedLifetime(demand){}}
                for _ in 0..<900 {
                    if pause || Task.isCancelled {busy=false;status="已取消等待实验室交接";return}
                    if let lease=try? MaintenanceLock.production() {
                        defer {withExtendedLifetime(lease){}}
                        busy=false
                        perform(stage:stage,production:production,operation)
                        return
                    }
                    try? await Task.sleep(for:.seconds(1))
                }
                busy=false;error="实验室交接超过 15 分钟，请核对样片回执，未重复提交。"
            }
            return
        }
        #endif
        Task {
            defer{busy=false}
            do{try await operation()}catch{
                let interrupted=error is CancellationError && (pause || Task.isCancelled)
                if let stage,!interrupted,repairTarget==nil {Recovery.shared.recordStop(error,stage:stage)}
                let withdraw=production && !interrupted && !Task.isCancelled
                let hadActiveJob=active != nil
                if var p=active {
                    status=p.cursor==p.shots.count ? "本机合成暂停":"已暂停 · 保留第 \(p.cursor+1) 镜进度"
                    if withdraw {status="已撤下后续任务 · 保留原任务记录"}
                    p.status=status+" · "+String(error.localizedDescription.prefix(240));p.stages=times.summary
                    try? p.save()
                    active=nil;jobs=Project.read()
                }
                else if interrupted {status="已暂停，保留制作进度"}
                else if let stage {status=stage+" · "+(repairTarget==nil ? "需确认":"引用待核对")+" · "+String(error.localizedDescription.prefix(180))}
                else{status=ready ? "云端已连接":"等待连接烟火AI"}
                if !interrupted {failedStage=stage}
                if withdraw {
                    // Start monitoring before presenting the alert. No acknowledgement is needed.
                    let notice=withdrawProduction(stage ?? "制作任务")
                    self.error=error.localizedDescription+"\n\n"+notice
                }else{
                    if hadActiveJob || directing {monitorAfterInterruption()}
                    self.error=interrupted ? "":error.localizedDescription
                }
            }
        }
    }
    func connect() async throws {
        status="正在核对 GPU 与模型…";ready=false;report=""
        guard !gateway.clean.isEmpty else{throw Issue("请填写烟火AI 网关密码。")}
        let c=try Client(address,gateway.clean)
        let gatewayStart=Date()
        let stats=try await Recovery.shared.retry(.preflight,"烟火 AI 环境",stop:{pause}) {
            try await c.get("system_stats")
        }
        times.end("网关",from:gatewayStart)
        let workflowStart=Date()
        guard let devices=stats["devices"] as? [Obj],let first=devices.first,let gpu=first["name"] as? String else{throw Issue("未识别到 ComfyUI。请使用烟火AI 网关地址。")}
        let vram=(first["vram_total"] as? NSNumber)?.doubleValue ?? 0
        let ram=((stats["system"] as? Obj)?["ram_total"] as? NSNumber)?.doubleValue ?? 0
        device="\(gpu) · \(Int((vram/1073741824).rounded())) GiB 显存 · \(Int((ram/1073741824).rounded())) GiB 可见内存"
        status="读取 H3 相关节点和模型…"
        var cat=try await Recovery.shared.retry(.catalog,"H3 工作流",stop:{pause}) {
            let value=try await c.catalog(Catalog.h3)
            guard !value.nodes.isEmpty else{throw Issue("返回的数据格式不正确。")}
            return value
        }
        let flags=(stats["system"] as? Obj)?["argv"] as? [String] ?? []
        if Catalog.allowH3Patches(gpu,flags:flags),let extra=try? await c.catalog(Catalog.attentionNodes,optional:true) {
            cat=Catalog(nodes:cat.nodes.merging(extra.nodes){old,_ in old})
        }
        guard !cat.nodes.isEmpty else {throw Issue("无法获取 ComfyUI 节点清单。")}
        status="核对运行及排队任务…"
        let queue=try await Recovery.shared.retry(.preflight,"连接时核对队列",stop:{pause}) {
            try Recovery.validateQueue(await c.get("queue"))
        }
        let running=(queue["queue_running"] as? [Any])?.count ?? 0
        let waiting=(queue["queue_pending"] as? [Any])?.count ?? 0
        report="已检查节点 \(cat.nodes.count) 个 · 运行 \(running) · 排队 \(waiting)\n"
        report += cat.acceleratorStatus+"\n"
        report += cat.shared ? "发现 ref2va 参考模型\n":"未发现 ref2va，请核对共享模型盘\n"
        do {
            let m=try cat.selected()
            try cat.validate(m.graph("check",864,image:nil,seed:1))
            report += "H3 视频节点检查通过 · \(m.steps) 步\n"+[m.base,m.clip,m.video,m.audio,m.turbo].compactMap{$0}.joined(separator:"\n")
        }catch{report += error.localizedDescription}
        if let tunnel,!tunnel.ssh.isRunning {throw Issue("隧道已断开，请重新连接。")}
        times.end("工作流检查",from:workflowStart)
        try save()
        client=c;catalog=cat;ready=true;status="云端已连接"
    }
    func choose(_ json:Bool){
        let p=NSOpenPanel()
        p.allowedContentTypes=json ? [.json]:[.jpeg,.png];p.allowsMultipleSelection=false
        if p.runModal() == .OK {if json{custom=p.url}else{image=p.url}}
    }
    func plan(_ ai:Bool) async throws {
        let input=draft.clean
        guard !input.isEmpty else{throw Issue("请先填写创作要求。")}
        if ai {
            guard let seconds else{throw Issue("请输入 1 到 \(Storyboard.maxSeconds) 的整数秒数。")}
            let writer=try unifiedWriter()
            status="DeepSeek 正在整理 \(count) 个镜头…"
            var request=visualGuide.clean.isEmpty ? input:input+"\n共同视觉设定："+visualGuide.clean
            if !assets.context.isEmpty {request+="\n按剧情仅在对应镜头复述出场资产的辨识特征，保持连续，不要让全部资产同时出场。\n"+assets.context}
            #if TESTING
            guard let planner=testWriter else{throw Issue("未指定本地测试分镜服务。")}
            #else
            let planner=writer.client
            #endif
            shots=try await planner.plan(request,count,writer.model,seconds:seconds,paired:makeBoards) { first,last in
                self.status="DeepSeek 正在编排第 \(first)–\(last) 镜，共 \(self.count) 镜"
            }
        }else{
            let rows=input.components(separatedBy:.newlines).map{$0.clean}.filter{!$0.isEmpty}
            guard rows.count<=Storyboard.maxShots else{throw Issue("一次最多 \(Storyboard.maxShots) 镜，每行一个镜头。")}
            shots=rows;if rows.count != count {secondsText=String(rows.count*5)}
        }
        status=ready ? "云端已连接":"分镜已就绪 · 等待连接"
        editing=true
    }
    func customCatalog(_ graph:Obj,_ cat:Catalog,_ c:Client) async throws ->Catalog {
        guard graph.count<=600 else{throw Issue("工作流超出 600 节点。")}
        let types=Set(graph.values.compactMap{($0 as? Obj)?["class_type"] as? String}).subtracting(cat.nodes.keys)
        guard !types.isEmpty else{return cat}
        let other=try await Recovery.shared.retry(.catalog,"工作流节点",stop:{pause}) {try await c.catalog(types)}
        return Catalog(nodes:cat.nodes.merging(other.nodes){old,_ in old})
    }
    func prepare() async throws {
        guard ready || managed else {throw Issue("先在「云端连接」检查烟火AI。")}
        let customMode=mode=="API 工作流"
        let text=drawing ? [ScreenLanguage.apply(stillPrompt.clean)] : customMode ? [custom?.lastPathComponent ?? ""] : shots.map{$0.clean}
        guard !text.isEmpty,text.allSatisfy({!$0.isEmpty}) else {throw Issue("请补齐镜头内容或选择 API JSON。")}
        var p=Project(address:ready ? (client?.root.absoluteString ?? ""):Self.loop,shots:text,width:width,mode:mode)
        if !ready || (managed && connectedHost != nil && connectedHost==(try? cloudAPI().account.binding)) {p.cloudID=boundID}
        if drawing {
            let seed=try Self.fluxSeed(fluxSeedText)
            p.stillQwen=QwenStill(stillExclusions)
            var graph=stillFormat.graph(text[0],seed:seed,qwen:p.qwen)
            // Stable randomness must not make two jobs share a recovery filename.
            if !fluxSeedText.clean.isEmpty,var node=graph["12"] as? Obj,var args=node["inputs"] as? Obj {
                args["filename_prefix"]="Zhijia/Still_"+String(Int.random(in:1...2147483647))
                node["inputs"]=args;graph["12"]=node
            }
            p.videoSeed=seed
            if let cat=catalog,let client,ready {
                let extra=try await customCatalog(graph,cat,client)
                try extra.validate(graph);catalog=extra
            }
            p.png=true;p.stillFormat=stillFormat;p.api=try json(graph)
        }else if customMode {
            guard let custom else {throw Issue("请选择 API 格式 JSON。")}
            let raw=try Data(contentsOf:custom)
            guard raw.count<5_000_000,let str=String(data:raw,encoding:.utf8),!["sk-","api_key","access_token","password","auth_token","bearer "].contains(where:str.lowercased().contains) else{throw Issue("自定义文件过大或含敏感字段，请移除再导入。")}
            var graph=try obj(raw)
            if pictureTemplate {
                guard !apiPrompt.clean.isEmpty,var node=graph["986"] as? Obj,node["class_type"] as? String=="CLIPTextEncode",var fields=node["inputs"] as? Obj else{throw Issue("请填写图像提示词，并检查模板中的正向提示词节点。")}
                fields["text"]=apiPrompt.clean;node["inputs"]=fields;graph["986"]=node
                if templateName=="AI影视分镜出图" {
                    guard let image,(graph["989"] as? Obj)?["class_type"] as? String=="LoadImage" else{throw Issue("请选择分镜参考图。")}
                    p.picture=image.path
                }
            }
            guard !graph.isEmpty,graph.count<=600,graph.values.allSatisfy({entry in
                guard let n=entry as? Obj else{return false}
                return n["class_type"] is String && n["inputs"] is Obj
            }) else{throw Issue("请选择不超过 600 个节点的 API 格式工作流。")}
            if let cat=catalog,let client,ready {
                let extra=try await customCatalog(graph,cat,client);try extra.validate(graph);catalog=extra
            }
            let classes=Set(graph.values.compactMap{($0 as? Obj)?["class_type"] as? String})
            let video = !classes.isDisjoint(with:["SaveVideo","VHS_VideoCombine"])
            guard video || classes.contains("SaveImage") else{throw Issue("需要 SaveImage 或 MP4 保存节点。")}
            p.png = !video
            p.api=try json(graph)
        }else{
            p.h3Writing=H3Writing(cleanPicture:true)
            guard let seconds,count==text.count else{throw Issue("秒数已改变，请重新分镜。")}
            p.seconds=seconds
            if !imitation {p.visualGuide=visualGuide.clean;p.storyAssets=assets}
            if makeBoards {p.mode="分镜视频"}
            if p.usesBoards {p.stillQwen=QwenStill(stillExclusions)}
            if imitation {
                p.adaptation=adaptation
            }else if mode != "文生视频" {
                guard let image else{throw Issue("请先选择本机图片。")}
                let bytes=try Data(contentsOf:image,options:.mappedIfSafe)
                guard bytes.count<=32*1024*1024,bytes.starts(with:[137,80,78,71]) || bytes.starts(with:[255,216,255]) else{throw Issue("请使用 32MB 以内的 PNG 或 JPEG。")}
                p.picture=image.path
            }
            if p.mode=="参考图视频",[720,1280].contains(p.width) {
                p.shotRoute=ShotRoute(steps:8,reason:"参考图视频",family:"常规")
            }
            if ready,let cat=catalog {
                let g=try graph(p,cat:cat,image:p.picture==nil && !p.usesBoards ? nil:"check.png")
                try cat.validate(g)
            }
        }
        if drawing {p.creationGoal=goalFor(.drawing)}
        else if imitation {p.creationGoal=imitationRequest.clean}
        else if pictureTemplate && customMode {p.creationGoal=goalFor(.template)}
        else if !customMode {p.creationGoal=goalFor(.film)}
        if preparePosts && !customMode {p.autoPost=true}
        pending=p
    }
    func graph(_ p:Project,cat:Catalog,image:String?,endImage:String?=nil,startImage:String?=nil,middleImage:String?=nil,motionImages:[String]=[]) throws ->Obj {
        if p.evoLab==true && p.png != true {
            return try LabVideo.graph(p,models:cat.selected())
        }
        if let recipe=p.guideRecipe {
            guard let image else{throw Issue("未收到参考图上传回执。")}
            return try recipe.graph([image]+(p.remotePictures ?? []))
        }
        if let d=p.api {
            var graph=try obj(d)
            if p.picture != nil,let image,var node=graph["989"] as? Obj,node["class_type"] as? String=="LoadImage",var fields=node["inputs"] as? Obj {
                fields["image"]=image;node["inputs"]=fields;graph["989"]=node
            }
            return graph
        }
        let m=try cat.videoModels(p)
        var result=m.graph(p.guided(p.shots[p.cursor]),p.width,image:image,seed:p.videoSeed ?? Int.random(in:1...2147483647),ref:p.mode=="参考图视频",more:p.remotePictures ?? [],frames:p.nativeFrames ?? 124,finalPrompt:p.promptForVideo(p.cursor))
        if let motion=p.motionGuides {
            try p.checkMotionPlan()
            try motion.apply(&result,files:motionImages,length:p.nativeFrames ?? 124)
        }
        if p.anchorsStart {
            try EndGuide(file:p.board(0),index:0).apply(&result,remote:p.drawsRefStart ? startImage:image,frames:p.nativeFrames ?? 124,opening:true)
        }
        if let mid=p.middleGuide {
            try mid.apply(&result,remote:middleImage,frames:p.nativeFrames ?? 124,middle:true)
        }
        if let goal=p.endGuide {
            try goal.apply(&result,remote:endImage,frames:p.nativeFrames ?? 124)
        }
        return cat.accelerated(result,p)
    }
    func checkpoint(_ p:Project) throws {
        try p.save();active=p;status=p.status;jobs=Project.read()
    }
    var hourlyRate:Double?
    var nextInputs=[URL]()
    private var currentTransfer:UUID?
    func uploadImage(_ c:Client,_ file:URL,_ label:String)async throws->String {
        let token=UUID()
        currentTransfer=token
        defer{currentTransfer=nil}
        status=label+" · 开始上传"
        let started=Date()
        let (name,reused)=try await c.inputs.stage(c,file){[weak self] percent in
            Task{@MainActor in
                guard let self,self.currentTransfer==token else{return}
                self.status=label+(percent==100 ? " · 已发送，等待网关确认":" · 正在发送 "+String(percent)+"%")
            }
        }
        times.end(label+(reused ? " · 校验复用":" · 上传"),from:started)
        status=label+(reused ? " · 已校验复用":" · 网关已确认，正在检查工作流")
        return name
    }
    private func stagePrimary(_ c:Client,_ path:String?)async throws->(String,Bool,Double) {
        guard let path else{throw Issue("多参考视频缺少主参考图")}
        let start=Date()
        let result=try await c.inputs.stage(c,URL(fileURLWithPath:path))
        return (result.0,result.1,Date().timeIntervalSince(start))
    }
    func execute(_ source:Project,recoverOnly:Bool=false) async throws {
        var initial=source
        try initial.checkReceipt()
        try initial.validateRevision()
        if !recoverOnly,initial.receipt==nil,!initial.completed,initial.api==nil,
           initial.cursor<initial.shots.count,FlowVersions.retired(initial.flowEdition) {
            initial.flowEdition=8
        }
        if initial.receipt==nil,initial.cursor<initial.shots.count,((initial.flowEdition ?? 0)>=7 || initial.dispatchInfo?.stillEdition != nil) {
            try initial.validateMiddleBinding()
        }
        guard var c=client,var cat=catalog,initial.address==c.root.absoluteString,ready else{throw Issue("请连接到创建该项目的网关。")}
        if initial.receipt==nil && initial.cursor<initial.shots.count {try cat.validateDuration(initial)}
        if initial.needsGuideNode,initial.receipt==nil,initial.cursor<initial.shots.count {
            guard initial.api==nil,initial.shots.count==1 else{throw Issue("尾帧仅支持单镜 H3 视频。")}
            if cat.nodes[EndGuide.node]==nil {
                cat=try await customCatalog(["end":["class_type":EndGuide.node] as Obj],cat,c)
            }
            do {
                if let motion=initial.motionGuides {
                    try initial.checkMotionPlan()
                    for frame in motion.frames {
                        _=try GuideRecipe.pixels(frame.file)
                        try frame.validate(cat,frames:initial.nativeFrames ?? 124,opening:frame.index==0)
                    }
                }
                if let mid=initial.middleGuide {
                    if !initial.drawsMiddle || !initial.drawingFrame {_=try GuideRecipe.pixels(mid.file)}
                    guard mid.index<(initial.endGuide?.index ?? initial.nativeFrames ?? 124) else{throw Issue("中间关键帧需在尾帧之前")}
                    try mid.validate(cat,frames:initial.nativeFrames ?? 124)
                }
                if let goal=initial.endGuide {
                    if !initial.drawsEnd || !initial.drawingFrame {_=try GuideRecipe.pixels(goal.file)}
                    try goal.validate(cat,frames:initial.nativeFrames ?? 124)
                }
                if initial.anchorsStart {try EndGuide(file:initial.board(0),index:0).validate(cat,frames:initial.nativeFrames ?? 124,opening:true)}
            }catch {
                guard initial.omitOptionalGuide("引导节点或接续图不可用") else{throw error}
            }
        }
        if let raw=initial.api,initial.receipt==nil,initial.cursor<initial.shots.count {
            let template=try obj(raw)
            cat=try await customCatalog(template,cat,c)
            if let recipe=initial.guideRecipe {
                guard initial.png==true,initial.shots.count==1,recipe.files.map({$0.path})==([initial.picture].compactMap{$0}+(initial.extraPictures ?? [])) else{throw Issue("增强任务的参考图与创建时不一致")}
                try cat.validate(template)
                for file in recipe.files {_=try GuideRecipe.pixels(file)}
            }
        }
        if initial.usesBoards && initial.drawingFrame && initial.cursor<initial.shots.count && initial.receipt==nil {
            let frame=initial.boardGraph()
            cat=try await customCatalog(frame,cat,c)
            do {try cat.validate(frame)}
            catch {guard initial.qwen==nil,initial.omitOptionalGuide("辅助绘图节点或模型不匹配") else{throw error}}
            try cat.validate(graph(initial,cat:cat,image:"check.png",endImage:"check-end.png",startImage:"check-start.png",middleImage:"check-middle.png"))
        }
        if !directing {editing=false;pause=false;tab=1}
        if initial.cloudID != nil && initial.receipt==nil && initial.cursor<initial.shots.count {
            try await Recovery.shared.retry(.queue,"云端队列",stop:{pause || !ready}) {
                guard try await c.idle() else{throw Recovery.BusyQueue()}
            }
        }
        if times.marks.contains(where:{$0.hasPrefix("第 ")}) {
            times=StageTimes(marks:["复用已建立的连接"])
        }
        if let previous=initial.stages,!previous.isEmpty,previous != times.summary {
            times.marks.insert(previous+"  ·  继续执行",at:0)
        }
        var p=initial
        let executionStart=Date()
        defer {phaseStart=nil}
        p.stages=times.summary
        try checkpoint(p)
        outer: while p.cursor<p.shots.count {
            let index=p.cursor+1
            let board=p.drawingFrame
            let stage=board ? (p.drawsMiddle ? "中间站位帧":p.drawsEnd ? "目标尾帧":"分镜图"):p.png==true ? "图片":"视频"
            let label=p.guideRecipe?.title ?? ("第 \(index) 镜"+(p.usesBoards ? " · "+stage:""))
            var began=Date()
            phaseStart=began
            if pause {break}
            if p.receipt==nil {
                if recoverOnly {p.status=p.boardReady==true ? (p.drawsMiddle ? "中间站位帧":p.drawsEnd ? "已找回尾帧 · 等待继续拍摄":"已找回首帧 · 等待继续拍摄"):"等待确认拍摄";try checkpoint(p);active=nil;return}
                if p.cloudID != nil {
                    if !ready {c=try await reconnect(p,previous:c)}
                }
                var startImage:String?
                var boardImages=[String]()
                if p.usesBoards && !board {
                    if p.reusedGuide != nil && (!directing || frameCheck==nil) {
                        throw Issue.shot("复用引导帧需要重新质检，请从分镜与拍摄续跑")
                    }
                    if p.dispatchInfo?.patch != nil && (!directing || frameCheck==nil) {
                        throw Issue.shot("局部重绘图未复检，请回到分镜与拍摄续跑")
                    }
                    let boardFile=p.board(p.cursor)
                    let originalHash=try PictureReview.hash(boardFile)
                    var before=originalHash
                    if let frameCheck,directing {
                        status=label+" · 已保存引导帧，正在质检，尚未提交本镜视频"
                        var review=try await frameCheck(boardFile)
                        if !pause,!Task.isCancelled,Recovery.shared.enabled,let spare=p.stillReserve,
                           try p.tryAlternateStill(review,reviewed:originalHash) {
                            before=spare.alternateHash
                            p.status=label+" · 首选未通过，复核同批备用帧"
                            try checkpoint(p)
                            review=try await frameCheck(boardFile)
                        }
                        if !review.approved {throw FrameRejected(report:review,ending:p.drawsEnd,middle:p.drawsMiddle)}
                    }else if p.requiresImageReview {
                        guard selectedWriter?.kind == .vision else{throw Issue("图片质检需要图文模型")}
                        let writer=try unifiedWriter()
                        #if TESTING
                        guard let service=testWriter else{throw Issue("缺少测试图文模型")}
                        #else
                        let service=writer.client
                        #endif
                        let report=try await Recovery.shared.retry(.review,"视频关键帧",stop:{pause}) {
                            guard !pause,try PictureReview.hash(boardFile)==originalHash else{throw CancellationError()}
                            return try await service.judgePicture(boardFile,context:"视频关键帧 "+p.shots[p.cursor],anchors:[],model:writer.model)
                        }
                        guard report.approved else{throw PictureBlocked(result:report,name:"关键帧")}
                    }
                    if pause {break}
                    if p.requiresImageReview {
                        guard try PictureReview.hash(boardFile)==before else{throw Issue("关键帧已变化，请核对后重新质检。")}
                        var seals=p.imageSeals ?? [:];seals[boardFile.path]=before;p.imageSeals=seals
                    }
                    if !p.drawsEnd && !p.drawsMiddle {
                        p.status=label+" · 上传首帧";try checkpoint(p)
                        let uploaded=try await uploadImage(c,p.board(p.cursor),label+"首帧")
                        if p.drawsRefStart {startImage=uploaded}else{p.remoteImage=uploaded}
                    }
                }
                try p.verifyImages(boardOnly:board)
                if board {
                    if p.dispatchInfo?.patch != nil {
                        guard directing,frameCheck != nil,p.dispatchInfo?.canPatch==true else{throw Issue.shot("局部重绘需要引导帧复检，请从分镜与拍摄续跑")}
                        let needed=["SolidMask","FeatherMask","MaskComposite","SetLatentNoiseMask","ImageCompositeMasked","VAEEncode"]
                        if !needed.allSatisfy({cat.nodes[$0] != nil}) {
                            p.dispatchInfo?.patch=nil
                            status="缺少遮罩节点，使用当前修复方案重绘完整引导帧"
                            try checkpoint(p)
                        }
                    }
                    for path in p.dispatchInfo?.inputs ?? [] {
                        if pause{break}
                        boardImages.append(try await uploadImage(c,URL(fileURLWithPath:path),label+" · 绘图参考"))
                    }
                    if !pause,let patch=p.dispatchInfo?.patch {
                        try patch.verify(p.frameFormat)
                        boardImages.append(try await uploadImage(c,patch.file,label+" · 局部修复底图"))
                        try patch.verify(p.frameFormat)
                    }
                    if pause{break}
                }else if let paths=p.extraPictures,!paths.isEmpty {
                    if p.guideRecipe?.kind == .wardrobe {
                        guard paths.count==2 else{throw Issue("FLUX 换装需要服装图和遮罩。")}
                    }else if p.guideRecipe != nil {
                        guard (1...(p.guideRecipe?.motionEdit==true ? 8:1)).contains(paths.count),
                              cat.nodes[QwenStill.node] != nil else{throw Issue("请检查千问节点和参考图数量")}
                    }else{
                        guard paths.count<=8,p.mode=="参考图视频",cat.nodes["MiniMaxH3ReferenceToVideo"] != nil else{throw Issue("请检查 H3 多参考节点和图片数量")}
                    }
                    // Keep picture order stable while overlapping the primary transfer
                    // with the serial secondary transfers. Never queue another GPU job.
                    let worker=c,primary=p.picture
                    async let main=stagePrimary(worker,primary)
                    var names=[String]()
                    for (index,path) in paths.enumerated() {
                        if pause{break}
                        names.append(try await uploadImage(worker,URL(fileURLWithPath:path),label+" · 附加参考图 "+String(index+1)+"/"+String(paths.count)))
                    }
                    if pause{break}
                    status=label+" · 等待主参考图校验"
                    let staged=try await main
                    if pause{break}
                    p.remoteImage=staged.0
                    times.marks.append(label+" · 主参考图并行"+(staged.1 ? "校验复用":"上传")+String(format:" %.1f 秒",staged.2))
                    p.remotePictures=names
                }else if let path=p.picture,!p.usesBoards || p.drawsRefStart || p.drawsEnd || p.drawsMiddle {
                    p.status="正在上传所选图片";try checkpoint(p)
                    p.remoteImage=try await uploadImage(c,URL(fileURLWithPath:path),label+" · 主参考图")
                }
                if board {cat=try await customCatalog(p.boardGraph(),cat,c)}
                if let target=p.plannedSeconds,!board,p.api==nil,p.nativeFrames==nil {
                    let count=cat.frameCount(for:"MiniMaxH3ImageToVideo",seconds:target)
                    if count<124 {p.nativeFrames=count;p.seconds=target}
                }
                if !board {try cat.validateDuration(p)}
                var motionImages=[String]()
                if !board,let motion=p.motionGuides {
                    for frame in motion.frames {
                        guard !pause,!Task.isCancelled else{throw CancellationError()}
                        let name=label+" · 动作引导第 \(frame.index) 帧"
                        p.status=name;try checkpoint(p)
                        motionImages.append(try await uploadImage(c,frame.file,name))
                    }
                }
                var endImage:String?,middleImage:String?
                if !board,let mid=p.middleGuide {
                    guard !pause else{break}
                    middleImage=try await uploadImage(c,mid.file,label+" · 中间关键帧")
                }
                if !board,let guide=p.endGuide {
                    guard !pause else{break}
                    p.status=label+" · 上传目标尾帧";try checkpoint(p)
                    endImage=try await uploadImage(c,guide.file,label+" · 末帧")
                }
                var g=try board ? p.boardGraph(boardImages):graph(p,cat:cat,image:p.remoteImage,endImage:endImage,startImage:startImage,middleImage:middleImage,motionImages:motionImages)
                if !board && p.needsGuideNode && cat.nodes[EndGuide.node]==nil {cat=try await customCatalog(g,cat,c)}
                p.videoToken=nil;p.cleanupRequested=nil;p.confirmedFailure=nil;p.failureDetail=nil
                if !board,p.api==nil,p.png != true,tunnel != nil,c.root.absoluteString==Self.loop,
                   var node=g["17"] as? Obj,node["class_type"] as? String=="SaveVideo",var inputs=node["inputs"] as? Obj {
                    let token=UUID()
                    inputs["filename_prefix"]="Zhijia/Verified/clip_"+token.compactID
                    node["inputs"]=inputs;g["17"]=node;p.videoToken=token
                    p.cleanupRequested=VerifiedVideoCleanup.enabled()
                }
                do {try cat.validate(g)}
                catch let error as Issue where Recovery.shared.enabled && error.text.hasPrefix("云端缺少节点") {
                    cat=try await customCatalog(g,cat,c)
                    try cat.validate(g)
                    Recovery.shared.note(label,"刷新节点并重验原工作流","已恢复",1)
                }
                if pause{break}
                if p.cloudID != nil || (managed && connectedHost != nil) {
                    try await Recovery.shared.retry(.preflight,label+" · 提交前核对实例",stop:{pause || !ready}) {
                        try await checkSubmission()
                    }
                }
                if pause {break}
                let uuid=UUID().uuidString.lowercased()
                began=Date()
                p.stages=times.summary
                if p.guideRecipe != nil {p.api=try json(g)}
                let (payload,delivery)=try p.preparedRequest(g,id:uuid,boardImages:boardImages,start:startImage,end:endImage,middle:middleImage,motionImages:motionImages)
                try p.verifyImages(boardOnly:board)
                if p.evoLab==true,let limit=p.labDeadline,Date()>=limit {
                    throw Issue("实验提交窗口已结束，未发送新任务")
                }
                p.recordWorkflow(g,delivery:delivery)
                p.receipt=uuid;p.status="提交"+label+" · 等待回执";try checkpoint(p)
                do {
                    let accepted=try await c.submit(payload)
                    p.receipt=accepted;p.status=label+"已收到回执"
                    if let k=p.workflowCalls?.indices.last {p.workflowCalls?[k].delivery?.taskID=accepted}
                    times.end(label+"提交至回执",from:began);began=Date()
                    p.stages=times.summary
                }
                catch let err as Issue {
                    if err.text.contains("拒绝请求") || err.text.contains("鉴权失败") {p.receipt=nil;p.status=err.text;try checkpoint(p);throw err}
                    p.status="回执待核对 · 暂不补发"
                } catch {p.status="连接中断 · 等待核对回执"}
                try checkpoint(p)
            }
            guard let id=p.receipt else{throw Issue("未能保存任务号。")}
            sampling=nil
            let meter = !board && p.api==nil && p.png != true ? observeSampling(c,id):nil
            defer{meter?.cancel();sampling=nil}
            let warm=board ? []:nextInputs
            let worker=c
            let preload=Task { @MainActor [weak self] in
                for url in warm {
                    guard !Task.isCancelled,self?.pause==false else{break}
                    try? await worker.inputs.warm(worker,url)
                }
            }
            defer{preload.cancel()}
            var missed=0,offline=0
            var downloadStart:Date?
            while !pause {
                do {
                    if !ready && p.cloudID != nil {
                        if recoverOnly {throw Issue("连接中断，已保留回执")}
                        c=try await reconnect(p,previous:c)
                    }
                    var output:Obj?,cloudGraph:Obj?,generatedAt:Date?
                    do {(output,cloudGraph,generatedAt)=try await c.result(id,png:board || p.png==true)}
                    catch let issue as Issue where issue.text.hasPrefix("云端明确返回了失败") {
                        p.confirmedFailure=id;p.failureDetail=issue.text;p.status=issue.text;try checkpoint(p);throw issue
                    }
                    var queueState:String?
                    if output==nil {
                        queueState=try await c.queuePosition(id)
                        if queueState==nil,[1,11,23].contains(missed),!board,p.png != true,
                           let token=p.videoToken,let session=tunnel,p.cloudID != nil,p.cloudID==boundID {
                            status="回执未找到 · 核对云端视频"
                            if let found=try? await session.locateVideo(token),session===tunnel,!pause {
                                output=found;times.marks.append("已按本次提交编号找到云端视频")
                            }
                        }
                    }
                    if let file=output {
                        meter?.cancel();sampling=nil
                        if let token=p.videoToken,Tunnel.owned(file,token:token)==nil {
                            throw Issue("视频与本次提交编号不符，保留任务号等待核对。")
                        }
                        if downloadStart==nil {
                            if !board,let k=p.workflowCalls?.indices.last,p.workflowCalls?[k].frames != nil,
                               p.workflowCalls?[k].delivery?.taskID==id {
                                if let generatedAt {p.workflowCalls?[k].generatedAt=generatedAt}
                                if source.receipt==nil,offline==0 {
                                    p.workflowCalls?[k].gpuSeconds=Date().timeIntervalSince(began)
                                }
                            }
                            times.end(label+"排队与生成",from:began)
                            downloadStart=Date();phaseStart=downloadStart
                            p.stages=times.summary
                        }
                        let download=downloadStart ?? Date()
                        p.status="正在下载"+label;try checkpoint(p)
                        let target=board ? p.board(p.cursor):p.clip(p.cursor)
                        let temp=p.folder.appendingPathComponent(".download-"+UUID().uuidString).appendingPathExtension(target.pathExtension)
                        defer {try? FileManager.default.removeItem(at:temp)}
                        try await Recovery.shared.retry(.download,label+" · "+String(id.prefix(8)),stop:{pause}) {
                            try await c.fetch(file,to:temp)
                        }
                        do {try await p.verifyDelivery(history:cloudGraph,file:temp)}
                        catch {
                            let withheld=p.folder.appendingPathComponent("未核验-"+id).appendingPathExtension(target.pathExtension)
                            if !FileManager.default.fileExists(atPath:withheld.path) {try FileManager.default.moveItem(at:temp,to:withheld)}
                            try checkpoint(p)
                            throw error
                        }
                        if offline>0 {Recovery.shared.note(label+" · "+String(id.prefix(8)),"原回执文件已核验","已恢复",offline)}
                        if board {
                            // 多候选：每张先存为“候选-N”，最后一张到齐后本地择优写入分镜图，先检首选。
                            if let seeds=p.stillSeeds,seeds.count>1 {
                                let done=p.stillDone ?? 0
                                let slot=p.stillCandidate(done)
                                if FileManager.default.fileExists(atPath:slot.path) {try FileManager.default.removeItem(at:slot)}
                                try FileManager.default.moveItem(at:temp,to:slot)
                                times.end(label+" 候选 \(done+1)/\(seeds.count) 下载校验",from:download)
                                p.stillDone=done+1;p.receipt=nil
                                if done+1<seeds.count {
                                    p.stages=times.summary;p.status=label+" 候选 \(done+1)/\(seeds.count) 已保存";try checkpoint(p)
                                    if pause {break outer}
                                    continue outer
                                }
                                try p.pickStillCandidate(into:target)
                                p.stages=times.summary;p.boardReady=true
                                p.status=label+"已保存 · "+(p.stillPick ?? "");try checkpoint(p)
                                break
                            }
                            if FileManager.default.fileExists(atPath:target.path) {
                                _=try FileManager.default.replaceItemAt(target,withItemAt:temp)
                            }else{try FileManager.default.moveItem(at:temp,to:target)}
                            times.end(label+"下载校验",from:download)
                            p.stages=times.summary;p.boardReady=true;p.receipt=nil
                            p.status=label+"已保存";try checkpoint(p)
                            break
                        }
                        if p.png != true {try await p.validateClip(temp)}
                        try p.guideRecipe?.checkResult(temp)
                        if FileManager.default.fileExists(atPath:target.path) {
                            _=try FileManager.default.replaceItemAt(target,withItemAt:temp)
                        } else {try FileManager.default.moveItem(at:temp,to:target)}
                        times.end("第 \(index) 镜下载校验",from:download)
                        p.stages=times.summary
                        if p.usesBoards {p.boardReady=nil;p.remoteImage=nil;p.stillSeeds=nil;p.stillDone=nil;p.stillReserve=nil}
                        let downloaded=p.clip(p.cursor)
                        let cleanupToken=p.cleanupToken()
                        p.cursor+=1;p.receipt=nil;p.videoToken=nil;p.cleanupRequested=nil;p.confirmedFailure=nil;p.failureDetail=nil;p.skipReusedShots();p.status="已保存 \(p.cursor) / \(p.shots.count) 镜";try checkpoint(p)
                        if let token=cleanupToken,let session=tunnel{
                            cleanupInfo="已保留云端副本 · 未满足清理条件"
                            if (try? await c.idle())==true,session===tunnel,
                               (try? await session.removeVerified(file,token:token,local:downloaded))==true {
                                cleanupInfo="已校验并清理第 \(index) 镜云端副本"
                            }
                            times.marks.append(cleanupInfo)
                            p.stages=times.summary
                        }
                        break
                    }
                    if let queueState {
                        missed=0;status=queueState+(directing ? " · "+stage:(" · "+label+" / 共 \(p.shots.count) 镜"))
                    }else{
                        missed+=1;status="正在核对回执 · 第 \(index) 镜"
                        if [2,12,24].contains(missed),!board,p.png==true,p.cloudID != nil,
                           p.cloudID==boundID,p.shots.count==1,let api=p.api,let session=tunnel {
                            status="未查到回执 · 正在核验优云原图"
                            if let bytes=try? await session.recoverStill(api),session===tunnel,!pause {
                                // recoverStill has already compared the complete embedded PNG graph with api.
                                if let k=p.workflowCalls?.indices.last {p.workflowCalls?[k].delivery?.state = .media}
                                try bytes.write(to:p.clip(p.cursor),options:.atomic)
                                try p.guideRecipe?.checkResult(p.clip(p.cursor))
                                p.cursor+=1;p.receipt=nil
                                times.marks.append("已核验原工作流并找回云端标准图")
                                p.stages=times.summary;p.status="已找回标准图";try checkpoint(p)
                                break
                            }
                        }
                        if missed>=24 {throw Issue("两分钟未查到任务，未能核验原文件。已保留任务号，请先核对云端输出和队列。")}
                    }
                    if offline>0 {Recovery.shared.note(label+" · "+String(id.prefix(8)),"原回执查询","已恢复",offline)}
                    offline=0
                }catch {
                    let network=error as? URLError
                    guard (downloadStart==nil || !Recovery.shared.enabled),network != nil || (Recovery.shared.enabled && Recovery.temporaryHTTP(error)) else{throw error}
                    if Task.isCancelled || network?.code == .cancelled {throw error}
                    offline+=1;status="等待网络恢复 · \(offline) / 24"
                    let title=label+" · "+String(id.prefix(8))
                    if offline==1 {Recovery.shared.note(title,"网关中断 · 保留回执","等待重试",1)}
                    if offline>=24 {Recovery.shared.note(title,"保留原回执，不补发","未恢复",offline);throw error}
                    if offline==3,Recovery.shared.enabled,!recoverOnly,!pause,p.cloudID != nil,managed,lease != nil,network != nil {
                        Recovery.shared.note(title,"核对实例后重建连接","重连中",offline)
                        c=try await reconnect(p,previous:c)
                    }
                }
                let finishing = sampling.map{$0.receipt==id && $0.total>0 && $0.value==$0.total} ?? false
                try await Task.sleep(nanoseconds:finishing && missed==0 && offline==0 ? 2_000_000_000:5_000_000_000)
            }
        }
        if pause {p.status="已暂停后续提交 · 云端已接收的任务仍会运行"}
        else {
            let stopMessage=directing ? "导演工程":await finishPower(p)
            let started=Date();phaseStart=started
            p.status="正在本机合成";try checkpoint(p)
            if !FileManager.default.fileExists(atPath:p.finalURL.path) {
                if p.api != nil {try FileManager.default.copyItem(at:p.clip(0),to:p.finalURL)}
                else{try await Film.assemble((0..<p.cursor).map(p.clip),width:p.width,seconds:p.seconds,cuts:p.cuts,destination:p.finalURL)}
            }
            times.end("本机合成",from:started);p.stages=times.summary
            if initial.receipt==nil && initial.cursor==0 && initial.stages==nil && !initial.completed {
                p.elapsedSeconds=max(0,Date().timeIntervalSince(executionStart))
            }
            p.completed=true;p.status=(p.png==true ? "图片已保存 · ":"成片已保存 · ")+stopMessage
        }
        try checkpoint(p);active=nil
    }
}
