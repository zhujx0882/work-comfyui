import Foundation
import AVFoundation

struct StageTimes:Codable {
    var marks=[String]()
    mutating func end(_ label:String,from start:Date) {
        marks.append(label+String(format:" %.1f 秒",max(0,Date().timeIntervalSince(start))))
    }
    var summary:String {marks.joined(separator:"  ·  ")}
}

@MainActor extension Studio {
    static let loop="http://127.0.0.1:18189"
    static let sshItem="verified-ssh-v1"
    static let suggestedID: String = {
        #if TESTING
        return ""
        #else
        let url=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("智驾AI/instance.txt")
        return (try? String(contentsOf:url,encoding:.utf8).clean) ?? ""
        #endif
    }()
    struct Login:Codable {let binding:String,password:String}
    func savedPassword(_ h:PinnedHost)->String? {
        guard let login=try? JSONDecoder().decode(Login.self,from:Data(Vault.get(Self.sshItem).utf8)),login.binding==h.binding else{return nil}
        return login.password
    }
    func forgetLogin()throws {
        try Vault.put(Self.sshItem,"")
        loginSecret="";hasSSH=false;rememberSSH=false
        UserDefaults.standard.removeObject(forKey:"savedHost")
        stateText="已移除钥匙串中的 SSH 密码"
    }
    var verifiedHost:Bool {
        guard let h=try? PinnedHost(sshCommand,hostKey) else{return false}
        return UserDefaults.standard.string(forKey:"savedHost")==h.binding
    }
    var canConnect:Bool {!loginSecret.isEmpty || (hasSSH && verifiedHost)}
    func clearCloud()throws {
        try Vault.put(CloudAccount.vaultName,"")
        cloudPublic="";cloudPrivate="";boundID="";projectID="";cloudInfo="已解除本机绑定，云端定时关机不变"
        for key in ["managedID","managedProject"] {UserDefaults.standard.removeObject(forKey:key)}
    }
    func bindCloud()async throws {
        let h=try PinnedHost(sshCommand,hostKey)
        guard !cloudPublic.clean.isEmpty,!cloudPrivate.clean.isEmpty else{throw Issue("请填写优云账户中心的 API 公钥和私钥。")}
        var api=CloudAPI(account:CloudAccount(id:instanceID.clean,project:projectID.clean,publicKey:cloudPublic.clean,privateKey:cloudPrivate.clean,binding:h.binding))
        status="只读核对优云项目和目标实例…"
        try await api.resolveProject()
        let m=try await api.describe()
        guard m.image.lowercased().contains("烟火") else{throw Issue("未识别到烟火AI 镜像，请检查选择的实例。")}
        if !m.command.isEmpty {
            let remote=try PinnedHost(m.command,h.publicKey)
            guard remote.binding==h.binding else{throw Issue("优云地址与下方 SSH 地址不符，请核对实例和公钥。")}
        }
        try api.account.store()
        cloudPublic="";cloudPrivate=""
        projectID=api.account.project;boundID=m.id;instanceID=m.id
        UserDefaults.standard.set(m.id,forKey:"managedID")
        UserDefaults.standard.set(projectID,forKey:"managedProject")
        UserDefaults.standard.set(sshCommand,forKey:"sshCommand")
        UserDefaults.standard.set(h.publicKey,forKey:"hostKey")
        cloudInfo=m.label;status="优云已绑定，未开机"
    }
    var managed:Bool {!boundID.isEmpty && instanceID.clean==boundID}
    var previewable:Bool {ready || (managed && !busy)}
    func cloudAPI() throws ->CloudAPI {
        #if TESTING
        if let testAPI{return testAPI}
        throw Issue("模拟优云未配置")
        #else
        guard managed,let a=CloudAccount.read(),a.id==boundID,a.project==projectID.clean else{throw Issue("未能读取已验证的优云密钥，请在云端连接重新绑定。")}
        return CloudAPI(account:a)
        #endif
    }
    func checkCloud()async throws {
        let m=try await cloudAPI().describe()
        cloudInfo=m.label
        if m.state=="Stopped" {lease=nil}
        status=ready ? "云端已连接":"已读取实例状态"
    }
    func requireTime()throws {
        if let l=lease,l.deadline-Int(Date().timeIntervalSince1970)<180 {
            throw Issue("距平台定时关机不足 3 分钟，已保留进度，未提交下一镜。")
        }
    }
    func cloudConnect(start:Bool)async throws {
        let api=try cloudAPI()
        let h=try PinnedHost(sshCommand,hostKey)
        guard h.binding==api.account.binding else{throw Issue("主机信息已变化，请核实后重新绑定。")}
        var m=try await api.describe()
        cloudInfo=m.label
        guard m.image.lowercased().contains("烟火") else{throw Issue("镜像已变更，请重新核实。")}
        times=StageTimes()
        if !m.command.isEmpty {
            guard try PinnedHost(m.command,h.publicKey).binding==h.binding else{throw Issue("启动前发现 SSH 地址变化，请核对实例。")}
        }
        if m.state=="Stopped" {
            lease=nil
            guard start else{throw Issue("实例处于关机状态。仅连接不会触发开机。")}
            let began=Date()
            let until=Int(began.timeIntervalSince1970)+minutes*60
            status="正在请求优云开机…"
            try m.checkStart()
            guard m.deadline<=Int(began.timeIntervalSince1970) || m.deadline>Int(began.timeIntervalSince1970)+360 else{
                throw Issue("已有临近的定时关机，请先到优云核对。")
            }
            do {try await api.change(.start,m)}
            catch {
                cloudInfo="开机结果待核实 · 请立即检查控制台"
                if let observed=try? await api.describe() {cloudInfo=observed.label+" · 未接管，请核对定时关机"}
                throw Issue("未收到开机确认，未重发。"+cloudInfo+"。"+error.localizedDescription)
            }
            cloudInfo="已请求开机 · 正在设置保护，请勿退出"
            status="等待 GPU 实例运行…"
            do {
                m=try await api.poll("Running",attempts:60)
                times.end("开机",from:began)
                status="设置并核实优云定时关机…"
                let l=try await api.protect(m,until:until)
                lease=l
                cloudInfo="本次开机 · 最晚 "+Date(timeIntervalSince1970:Double(l.deadline)).formatted(date:.abbreviated,time:.shortened)+" 关机"
            }catch{
                // This confirmed boot has not been given any work. Roll it back if the guard fails.
                cloudInfo="未确认定时保护，请立即检查优云实例"
                if let current=try? await api.describe(),current.state=="Running",
                   current.epoch>=Int(began.timeIntervalSince1970)-30,
                   (m.state=="Stopped" || m.epoch==0 || m.epoch==current.epoch),
                   let stopped=try? await api.stop(current) {
                    cloudInfo=stopped.label+" · 保护设置失败，已回退"
                }
                throw Issue(cloudInfo+"。"+error.localizedDescription)
            }
        }else {
            guard m.state=="Running" else{throw Issue("实例正在切换状态，请稍后刷新。")}
            if lease?.matches(m) != true {lease=nil;cloudInfo=m.label+" · 外部开机，不自动关闭"}
        }
        if !m.command.isEmpty {
            guard try PinnedHost(m.command,h.publicKey).binding==h.binding else{throw Issue("SSH 地址已变更，请重新核对。")}
        }
        let candidate=m.sshPassword ?? (loginSecret.isEmpty ? savedPassword(h):loginSecret)
        guard let password=candidate,!password.isEmpty else{throw Issue("优云没有返回 SSH 密码。请先在下方连接一次并记住密码。")}
        #if TESTING
        if let testTransport {
            client=testTransport; connectedHost=h.binding
            catalog=try await testTransport.catalog(Catalog.h3)
            ready=true;return
        }
        throw Issue("测试模式禁止 SSH")
        #else
        let waiting=Date()
        for pass in 1...20 {
            try requireTime()
            do {
                if tunnel?.ssh.isRunning==true && connectedHost==h.binding && !gateway.isEmpty {try await connect()}
                else {loginSecret=password;try await openTunnel(fromCloud:true)}
                times.end("连接和工作流总计",from:waiting)
                return
            }catch{
                let message=error.localizedDescription
                if message.contains("主机公钥") || message.contains("认证未通过") || message.contains("端口已占用") || message.contains("鉴权失败") || Date().timeIntervalSince(waiting)>240 || pass==20 {throw error}
                status="等待烟火AI 启动 · 第 \(pass) 次检查"
                try await Task.sleep(nanoseconds:6_000_000_000)
            }
        }
        #endif
    }
    func reconnect(_ job:Project,previous:Client)async throws ->Client {
        guard job.cloudID==boundID,managed else{throw Issue("请重新连接原实例。")}
        let appSession=lease
        let history=times
        status="连接中断 · 正在核对原实例"
        if let session=appSession {
            let machine=try await cloudAPI().describe()
            guard session.matches(machine) else{throw Issue("实例批次或定时计划已变化，已保留任务号。")}
        }
        try await cloudConnect(start:false)
        guard let next=client,next.root==previous.root,lease==appSession else{throw Issue("云端连接信息变化，已保留任务号。")}
        times.marks=history.marks+["重新连接"]+times.marks
        return next
    }
    func stopCloud(manual:Bool) async throws {
        let api=try cloudAPI()
        if !manual {
            guard let c=client,ready,let lease,lease.id==api.account.id,
                  connectedHost==api.account.binding,try await c.idle() else {throw Issue("未确认空闲，跳过提前关机。")}
            status="文件已下载 · 等待队列空闲复查"
            #if !TESTING
            try await Task.sleep(nanoseconds:5_000_000_000)
            #endif
            let m=try await api.describe()
            guard lease.matches(m),try await c.idle(),ready,connectedHost==api.account.binding else{throw Issue("开机批次、定时计划或队列已变化，跳过提前关机。")}
            try await shutdown(api,m)
        }else{
            let m=try await api.describe()
            if m.state=="Stopped"{lease=nil;cloudInfo=m.label;return}
            if ready,connectedHost==api.account.binding,let c=client,try await !c.idle(){throw Issue("队列还有任务，已取消关机。")}
            try await shutdown(api,m)
        }
    }
    func shutdown(_ api:CloudAPI,_ m:Machine)async throws {
        status="等待优云确认关机…"
        let began=Date()
        let stopped=try await api.stop(m)
        times.end("关机",from:began)
        if connectedHost==api.account.binding {disconnect()}
        lease=nil;cloudInfo=stopped.label;status="已确认关机"
    }
    func finishPower(_ p:Project)async ->String {
        guard autoStop,lease != nil,managed,p.cloudID==boundID else{return "请核对优云关机状态"}
        do{
            try await stopCloud(manual:false)
            return "已确认优云关机"
        }catch{
            cloudInfo="未确认提前关机 · "+error.localizedDescription
            return "请及时核对定时关机和云端队列"
        }
    }
    func launch(_ p:Project) async throws {
        let token=ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],reason:"跟踪烟火AI任务并下载视频")
        defer{ProcessInfo.processInfo.endActivity(token)}
        var job=p
        if !ready {
            guard let id=p.cloudID,id==boundID else{throw Issue("请先连接此项目对应的云端。")}
            job.status="已确认 · 正在准备云端";try job.save();jobs=Project.read()
            do{try await cloudConnect(start:true)}
            catch{
                job.status="云端准备中断 · 请核对优云状态"
                try? job.save();jobs=Project.read()
                throw error
            }
        }
        if let id=p.cloudID {
            guard id==boundID,connectedHost==((try? cloudAPI())?.account.binding),connectedHost != nil else{throw Issue("项目与当前实例不匹配。")}
        }
        do {try await execute(job)}
        catch {
            if active==nil && !ready {throw error}
            if active==nil && !job.completed && job.cloudID != nil {
                job.status="预检未完成 · 请核对优云实例和队列"
                try? job.save();jobs=Project.read()
            }
            throw error
        }
    }
}
