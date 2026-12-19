import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

@MainActor final class Studio:ObservableObject {
    @Published var tab=0
    @Published var address=UserDefaults.standard.string(forKey:"server") ?? ""
    @Published var gateway=""
    @Published var key=""
    @Published var model=UserDefaults.standard.string(forKey:"model") ?? "deepseek-flash"
    @Published var ready=false
    @Published var busy=false
    @Published var status="等待连接烟火AI"
    @Published var report=""
    @Published var device=""
    @Published var draft=UserDefaults.standard.string(forKey:"draft") ?? "" {didSet{UserDefaults.standard.set(draft,forKey:"draft")}}
    @Published var count=1
    @Published var width=864
    @Published var mode="文生视频"
    @Published var image:URL?
    @Published var custom:URL?
    @Published var shots=[String]()
    @Published var jobs=Project.read()
    @Published var active:Project?
    @Published var pause=false
    @Published var pending:Project?
    @Published var editing=false
    @Published var error=""
    @Published var stateText=""
    @Published var sshCommand=UserDefaults.standard.string(forKey:"sshCommand") ?? ""
    @Published var hostKey=UserDefaults.standard.string(forKey:"hostKey") ?? ""
    @Published var loginSecret=""
    var tunnel:Tunnel?
    func disconnect(){
        tunnel?.stop();tunnel=nil;gateway="";loginSecret=""
        reset()
    }
    func openTunnel() async throws {
        let h=try PinnedHost(sshCommand,hostKey)
        ready=false;client=nil;catalog=nil;report="";device=""
        tunnel?.stop();tunnel=nil
        status="验证主机并建立 SSH 连接…"
        let t=Tunnel()
        let secret=loginSecret;loginSecret=""
        let pass=try await t.start(h,password:secret)
        tunnel=t
        t.ssh.terminationHandler={ [weak self,weak t] _ in
            Task { @MainActor in
                guard let self,let t,self.tunnel===t else{return}
                self.disconnect()
                self.status="SSH 已断开，请核对实例后重新连接"
            }
        }
        UserDefaults.standard.set(sshCommand,forKey:"sshCommand")
        UserDefaults.standard.set(h.publicKey,forKey:"hostKey")
        address="http://127.0.0.1:18189"
        try await Task.sleep(nanoseconds:200_000_000)
        gateway=pass
        try await Task.sleep(nanoseconds:200_000_000)
        try await connect()
    }
    var catalog:Catalog?
    var client:Client?
    var saved=UserDefaults.standard.string(forKey:"server") ?? ""
    var userKey:String { "gateway/"+saved }
    func load(){
        if !saved.isEmpty && !saved.hasPrefix("http://127.0.0.1:18189"){gateway=Vault.get(userKey)}
        key=Vault.get("writer")
        if saved.isEmpty || saved.hasPrefix("http://127.0.0.1:18189"){tab=2}
    }
    func reset(){
        ready=false;report="";device="";client=nil;catalog=nil;status="等待连接烟火AI"
        if address.clean != saved {gateway=""}
    }
    func forget()throws {
        if !saved.isEmpty {try Vault.put(userKey,"")}
        try Vault.put("writer","")
        UserDefaults.standard.removeObject(forKey:"server")
        tunnel?.stop();tunnel=nil;sshCommand="";hostKey="";loginSecret=""
        for k in ["sshCommand","hostKey"]{UserDefaults.standard.removeObject(forKey:k)}
        saved="";address="";key="";gateway="";reset()
        stateText="已清除当前网关和写作密钥"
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
    func perform(_ operation:@escaping () async throws ->Void){
        if busy{return}
        busy=true;error=""
        Task {
            defer{busy=false}
            do{try await operation()}catch{
                self.error=error.localizedDescription
                if var p=active {
                    status=p.cursor==p.shots.count ? "本机合成暂停":"已暂停 · 保留第 \(p.cursor+1) 镜进度"
                    p.status=status
                    try? p.save()
                    active=nil;jobs=Project.read()
                }
                else{status=ready ? "云端已连接":"等待连接烟火AI"}
            }
        }
    }
    func connect() async throws {
        status="正在核对 GPU 与模型…";ready=false;report=""
        guard !gateway.clean.isEmpty else{throw Issue("请填写烟火AI 网关密码。")}
        let c=try Client(address,gateway.clean)
        let stats=try obj(await c.inspect("system_stats"))
        guard let devices=stats["devices"] as? [Obj],let first=devices.first,let gpu=first["name"] as? String else{throw Issue("未识别到 ComfyUI。请使用烟火AI 网关地址。")}
        let vram=(first["vram_total"] as? NSNumber)?.doubleValue ?? 0
        let ram=((stats["system"] as? Obj)?["ram_total"] as? NSNumber)?.doubleValue ?? 0
        device="\(gpu) · \(Int((vram/1073741824).rounded())) GiB 显存 · \(Int((ram/1073741824).rounded())) GiB 可见内存"
        status="读取 H3 相关节点和模型…"
        let cat=try await c.catalog(Catalog.h3)
        guard !cat.nodes.isEmpty else {throw Issue("无法获取 ComfyUI 节点清单。")}
        status="核对运行及排队任务…"
        let queue=try obj(await c.inspect("queue"))
        let running=(queue["queue_running"] as? [Any])?.count ?? 0
        let waiting=(queue["queue_pending"] as? [Any])?.count ?? 0
        report="已检查节点 \(cat.nodes.count) 个 · 运行 \(running) · 排队 \(waiting)\n"
        report += cat.shared ? "发现 ref2va 参考模型\n":"未发现 ref2va，请核对共享模型盘\n"
        do {
            let m=try cat.selected()
            try cat.validate(m.graph("check",864,image:nil,seed:1))
            report += "H3 视频节点检查通过 · \(m.steps) 步\n"+[m.base,m.clip,m.video,m.audio,m.turbo].compactMap{$0}.joined(separator:"\n")
        }catch{report += error.localizedDescription}
        if let tunnel,!tunnel.ssh.isRunning {throw Issue("隧道已断开，请重新连接。")}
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
            status="DeepSeek 正在整理 \(count) 个镜头…"
            shots=try await Client(deepSeek:key).plan(input,count,model)
        }else{
            let rows=input.components(separatedBy:.newlines).map{$0.clean}.filter{!$0.isEmpty}
            guard rows.count<=48 else{throw Issue("一次最多 48 镜，每行一个镜头。")}
            shots=rows;count=rows.count
        }
        status=ready ? "云端已连接":"分镜已就绪 · 等待连接"
        editing=true
    }
    func customCatalog(_ graph:Obj,_ cat:Catalog,_ c:Client) async throws ->Catalog {
        guard graph.count<=600 else{throw Issue("工作流超出 600 节点。")}
        let types=Set(graph.values.compactMap{($0 as? Obj)?["class_type"] as? String}).subtracting(cat.nodes.keys)
        guard !types.isEmpty else{return cat}
        let other=try await c.catalog(types)
        return Catalog(nodes:cat.nodes.merging(other.nodes){old,_ in old})
    }
    func prepare() async throws {
        guard let client,ready,let cat=catalog else {throw Issue("先在「云端连接」检查烟火AI。")}
        let customMode=mode=="API 工作流"
        let text=customMode ? [custom?.lastPathComponent ?? ""] : shots.map{$0.clean}
        guard !text.isEmpty,text.allSatisfy({!$0.isEmpty}) else {throw Issue("请补齐镜头内容或选择 API JSON。")}
        var p=Project(address:client.root.absoluteString,shots:text,width:width,mode:mode)
        if customMode {
            guard let custom else {throw Issue("请选择 API 格式 JSON。")}
            let raw=try Data(contentsOf:custom)
            guard raw.count<5_000_000,let str=String(data:raw,encoding:.utf8),!["sk-","api_key","access_token","password","auth_token","bearer "].contains(where:str.lowercased().contains) else{throw Issue("自定义文件过大或含敏感字段，请移除再导入。")}
            let graph=try obj(raw);let extra=try await customCatalog(graph,cat,client);try extra.validate(graph);catalog=extra
            guard graph.values.contains(where:{["SaveVideo","VHS_VideoCombine"].contains(($0 as? Obj)?["class_type"] as? String ?? "")}) else{throw Issue("自定义图需要一个 MP4 视频保存节点。")}
            p.api=raw
        }else{
            if mode != "文生视频" {
                guard let image else{throw Issue("请先选择本机图片。")}
                p.picture=image.path
            }
            let g=try graph(p,cat:cat,image:p.picture==nil ? nil:"check.png")
            try cat.validate(g)
        }
        pending=p
    }
    func graph(_ p:Project,cat:Catalog,image:String?) throws ->Obj {
        if let d=p.api {return try obj(d)}
        var m=try cat.selected()
        if p.mode=="参考图视频" {
            guard let base=cat.unets.sorted().first(where:{$0.normalized.contains("ref2va")}) else{throw Issue("参考模式需要 ref2va 模型，请检查共享模型盘。")}
            m.base=base;m.turbo=nil
        }
        return m.graph(p.shots[p.cursor],p.width,image:image,seed:Int.random(in:1...2147483647),ref:p.mode=="参考图视频")
    }
    func checkpoint(_ p:Project) throws {
        try p.save();active=p;status=p.status;jobs=Project.read()
    }
    func execute(_ initial:Project) async throws {
        guard let c=client,var cat=catalog,initial.address==c.root.absoluteString,ready else{throw Issue("请连接到创建该项目的网关。")}
        if let raw=initial.api,initial.receipt==nil {cat=try await customCatalog(obj(raw),cat,c)}
        editing=false;pause=false;tab=1
        var p=initial
        try checkpoint(p)
        while p.cursor<p.shots.count {
            let index=p.cursor+1
            if pause {break}
            if p.receipt==nil {
                if let path=p.picture,p.remoteImage==nil {
                    p.status="正在上传所选图片";try checkpoint(p)
                    p.remoteImage=try await c.upload(URL(fileURLWithPath:path))
                }
                let g=try graph(p,cat:cat,image:p.remoteImage)
                try cat.validate(g)
                if pause{break}
                let uuid=UUID().uuidString.lowercased()
                p.receipt=uuid;p.status="提交第 \(index) 镜 · 等待回执";try checkpoint(p)
                do {p.receipt=try await c.submit(g,id:uuid)}
                catch let err as Issue {
                    if err.text.contains("拒绝请求") || err.text.contains("鉴权失败") {p.receipt=nil;p.status=err.text;try checkpoint(p);throw err}
                    p.status="回执待核对 · 暂不补发"
                } catch {p.status="连接中断 · 等待核对回执"}
                try checkpoint(p)
            }
            guard let id=p.receipt else{throw Issue("未能保存任务号。")}
            var missed=0,offline=0
            while !pause {
                do {
                    if let file=try await c.result(id) {
                        p.status="正在下载第 \(index) 镜";try checkpoint(p)
                        try await c.fetch(file,to:p.clip(p.cursor))
                        guard try await AVURLAsset(url:p.clip(p.cursor)).loadTracks(withMediaType:.video).first != nil else{throw Issue("成片视频轨不可读，请检查源片。")}
                        p.cursor+=1;p.receipt=nil;p.status="已保存 \(p.cursor) / \(p.shots.count) 镜";try checkpoint(p)
                        break
                    }
                    if try await c.queued(id) {
                        missed=0;status="云端执行中 · 第 \(index) / \(p.shots.count) 镜"
                    }else{
                        missed+=1;status="正在核对回执 · 第 \(index) 镜"
                        if missed>=24 {throw Issue("两分钟未查到该任务，已保留任务号。可稍后继续核对，不会自动重复收费。")}
                    }
                    offline=0
                }catch let e as URLError {
                    offline+=1;status="等待网络恢复 · \(offline) / 24"
                    if offline>=24{throw e}
                }
                try await Task.sleep(nanoseconds:5_000_000_000)
            }
        }
        if pause {p.status="已暂停后续提交 · 云端已接收的任务仍会运行"}
        else {
            p.status="正在本机合成";try checkpoint(p)
            if !FileManager.default.fileExists(atPath:p.finalURL.path) {
                if p.api != nil {try FileManager.default.copyItem(at:p.clip(0),to:p.finalURL)}
                else{try await Film.assemble((0..<p.cursor).map(p.clip),width:p.width,destination:p.finalURL)}
            }
            p.completed=true;p.status="成片已保存 · 请核对优云关机状态"
        }
        try checkpoint(p);active=nil
    }
}
