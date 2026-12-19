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
        cancelIdle();lease=nil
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
        if m.state=="Stopped" {cancelIdle();lease=nil}
        status=ready ? "云端已连接":"已读取实例状态"
    }
    func checkSubmission()async throws {
        let api=try cloudAPI()
        let machine=try await api.describe()
        cloudInfo=machine.label
        guard machine.state=="Running",connectedHost==api.account.binding,
              lease?.matches(machine) != false else{
            try machine.requireNoTimer()
            throw Issue("实例或连接已变化，未提交新镜头，请重新核对云端。")
        }
        try machine.requireNoTimer()
    }
    func startForEditing()async throws {
        try await cloudConnect(start:true)
        if autoStop,let lease,let host=connectedHost,ready {
            startIdleWatch(IdleWatch(project:nil,lease:lease,host:host))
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
            let previous=m.epoch, requested=Int(began.timeIntervalSince1970)
            phaseStart=began
            defer {phaseStart=nil}
            status="正在请求优云开机…"
            try m.checkStart()
            do {try await api.change(.start,m)}
            catch {
                cloudInfo="开机结果待核实 · 请立即检查控制台"
                if let observed=try? await api.describe() {cloudInfo=observed.label+" · 未接管，请核对定时关机"}
                throw Issue("未收到开机确认，未重发。"+cloudInfo+"。"+error.localizedDescription)
            }
            cloudInfo="已请求开机 · 请保持智驾运行"
            status="等待 GPU 实例运行…"
            do {
                m=try await api.poll("Running",attempts:60)
                times.end("开机",from:began)
                status="核实启动时间与平台关机设置…"
                let protection=Date();phaseStart=protection
                let l=try await api.confirmBoot(m,requested:requested,previous:previous)
                times.end("核实开机",from:protection)
                lease=l
                cloudInfo="智驾已开机 · 任务运行期间不自动关机"
            }catch{
                cloudInfo="开机未核实，可能继续计费，请检查优云实例"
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
        let waiting=Date();phaseStart=waiting
        defer {phaseStart=nil}
        for pass in 1...20 {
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
    func stopCloud() async throws {
        let api=try cloudAPI()
        let m=try await api.describe()
        if m.state=="Stopped"{cancelIdle();lease=nil;cloudInfo=m.label;return}
        guard active==nil,pending==nil,ready,connectedHost==api.account.binding,let c=client else{
            throw Issue("无法确认队列空闲，请先连接实例并完成当前任务。")
        }
        guard let before=try await c.idleSnapshot() else {throw Issue("队列还有任务，已取消关机。")}
        let latest=try await api.describe()
        guard latest.epoch==m.epoch,latest.state=="Running",latest.deadline==m.deadline,
              try await c.idleSnapshot()==before,try await c.idle(),ready,active==nil,pending==nil,
              connectedHost==api.account.binding else{throw Issue("实例或队列发生变化，已取消关机。")}
        cancelIdle()
        try await shutdown(api,m)
    }
    func shutdown(_ api:CloudAPI,_ m:Machine)async throws {
        status="等待优云确认关机…"
        let began=Date()
        phaseStart=began
        defer {phaseStart=nil}
        let stopped=try await api.stop(m)
        times.end("关机",from:began)
        if connectedHost==api.account.binding {disconnect()}
        lease=nil;cloudInfo=stopped.label;status="已确认关机"
    }
    func launch(_ p:Project) async throws {
        let token=ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.idleSystemSleepDisabled],reason:"跟踪烟火AI任务并下载视频")
        defer{ProcessInfo.processInfo.endActivity(token)}
        cancelIdle()
        var job=p
        if !ready {
            guard let id=p.cloudID,id==boundID else{throw Issue("请先连接此项目对应的云端。")}
            job.status="已确认 · 正在准备云端";try job.save();jobs=Project.read()
            do{try await cloudConnect(start:true)}
            catch{
                job.stages=times.summary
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
