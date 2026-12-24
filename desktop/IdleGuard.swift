import Foundation
import Darwin

// No credentials or prompt content cross this boundary. Only the bound instance
// and the current provider boot can own a countdown or a saved stop request.
struct GuardIntent:Codable,Equatable {
    enum Mode:String,Codable {case normal,editing,withdrawn}
    let lease:Lease,mode:Mode
    var nonce=UUID()
}

struct GuardNotice:Codable,Equatable {
    enum Phase:String,Codable {case waiting,disabled,unmanaged,owned,countdown,stopping,uncertain,stopped}
    let id:String,phase:Phase,detail:String
    var lease:Lease?
    var due:Date?
    var windowID:UUID?
    var extended:Int?
    var stamp=Date()
    func fresh(_ now:Date)->Bool {(0...90).contains(now.timeIntervalSince(stamp))}
    func title(at now:Date)->String {
        if !fresh(now) {return phase == .stopping || phase == .uncertain ? "关机待确认":"监控待核实"}
        switch phase {
        case .waiting:return "核对中"
        case .disabled:return "自动关机已关"
        case .unmanaged:return "未接管"
        case .owned:return detail.contains("未确认空闲") ? "空闲核对异常":"已接管"
        case .stopping:return "正在关机"
        case .stopped:return "已关机"
        case .uncertain:return "关机待确认"
        case .countdown:
            let left=Int(ceil(due?.timeIntervalSince(now) ?? 0))
            guard left>0 else{return "关机前复查"}
            return String(format:"关机 %02d:%02d",left/60,left%60)
        }
    }
}

enum GuardStore {
    static let base=MaintenanceLock.folder
    static let label="studio.zhijia.yun.idle"
    static let disabled="disableIdleShutdown"
    static var installed:Bool {
        #if TESTING
        return false
        #else
        return FileManager.default.fileExists(atPath:FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/"+label+".plist").path)
        #endif
    }
    static var enabled:Bool {
        #if TESTING
        return true
        #else
        return !UserDefaults.standard.bool(forKey:disabled)
        #endif
    }
    static func read<T:Decodable>(_ name:String,_ type:T.Type)throws->T? {
        let url=base.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath:url.path) else{return nil}
        return try JSONDecoder().decode(type,from:Data(contentsOf:url))
    }
    static func write<T:Encodable>(_ name:String,_ value:T)throws {
        try JSONEncoder().encode(value).write(to:base.appendingPathComponent(name),options:.atomic)
    }
    static let status="idle-guard.json", policy="idle-policy.json", request="idle-stop.json"
    static func intent(_ lease:Lease)throws->GuardIntent? {
        let hint=try read(policy,GuardIntent.self)
        return hint?.lease==lease ? hint:nil
    }
    // Observe an already running machine twice. This path cannot start a server.
    static func confirm(_ machine:Machine,api:CloudAPI,target:MaintenanceRecord,host:PinnedHost)async throws->Lease {
        func validate(_ m:Machine)throws {
            try target.verify(m,api.account)
            try m.requireNoTimer()
            guard target.start==nil,m.state=="Running",m.epoch>0,m.epoch<=Int(Date().timeIntervalSince1970)+30,
                  m.stoppedAt<=0 || m.stoppedAt<m.epoch,host.binding==target.host,
                  try m.command.isEmpty || PinnedHost(m.command,host.publicKey).binding==target.host
            else{throw Issue("实例、开机时间或巡检状态待核实")}
        }
        try validate(machine)
        let lease=Lease(id:machine.id,epoch:machine.epoch,deadline:machine.deadline)
        let latest=try await api.describe()
        try validate(latest)
        guard lease.matches(latest) else{throw Issue("开机批次已变化")}
        return lease
    }
}

// Held exclusively only for the final power decision and receipt commit. Normal
// sampling never prevents the editor from accepting a new job.
@MainActor final class PowerFence {
    var held:MaintenanceLock?
    let valid:() -> Bool
    let acquire:()throws->MaintenanceLock
    var willStop:(Machine)throws->Void
    var publish:(GuardNotice.Phase,String,Date?)->Void
    init(valid:@escaping ()->Bool,acquire:@escaping ()throws->MaintenanceLock,
         willStop:@escaping (Machine)throws->Void,publish:@escaping (GuardNotice.Phase,String,Date?)->Void) {
        self.valid=valid;self.acquire=acquire;self.willStop=willStop;self.publish=publish
    }
    func quiet()->Bool {
        guard valid() else{return false}
        if held != nil {return true}
        return (try? acquire()) != nil
    }
    func take()throws {
        guard held==nil,valid() else{throw Issue("关机条件变化")}
        held=try acquire()
    }
    func commit(_ action:()throws->Void)throws {
        let lock=try held ?? acquire()
        defer{withExtendedLifetime(lock){}}
        guard valid() else{throw Issue("回执核对已中止")}
        try action()
    }
}

@MainActor extension Studio {
    func readGuardNotice() {
        #if !TESTING
        guard GuardStore.installed,managed else{if guardNotice != nil {guardNotice=nil};return}
        let latest=try? GuardStore.read(GuardStore.status,GuardNotice.self)
        let notice=latest?.id==boundID ? latest?.adjusted(try? GuardStore.read(IdleExtra.file,IdleExtra.self)):nil
        if notice != guardNotice {guardNotice=notice}
        guard let notice,notice.fresh(Date()) else{return}
        if notice.phase == .stopped && !busy && !directing {
            if lease != nil && (notice.lease == nil || notice.lease==lease) {recordBoot(nil)}
            if ready && notice.stamp>(cloudChanged ?? .distantPast) {disconnect()}
            if notice.stamp>(cloudChanged ?? .distantPast) {cloudInfo="已关机";status="已确认优云关机"}
        }
        #endif
    }
    func managedLease(_ m:Machine,_ account:CloudAccount)->Lease? {
        if let saved=UserDefaults.standard.data(forKey:OwnedBoot.key),
           let boot=try? JSONDecoder().decode(OwnedBoot.self,from:saved),
           let verified=boot.verified(m,account) {return verified}
        guard GuardStore.installed,autoStop,let info=try? GuardStore.read(GuardStore.status,GuardNotice.self),
              info.fresh(Date()),info.phase == .owned || info.phase == .countdown,
              let restored=info.lease,restored.matches(m),let target=try? GuardStore.read("maintenance.json",MaintenanceRecord.self),
              target.start==nil,(try? target.verify(m,account)) != nil else{return nil}
        return restored
    }
    func recordIntent(_ lease:Lease,_ mode:GuardIntent.Mode) {
        guard GuardStore.installed,autoStop,powerFence==nil else{return}
        do {try GuardStore.write(GuardStore.policy,GuardIntent(lease:lease,mode:mode))}
        catch {idleNote="后台计时设置未写入，请核对优云"}
    }
    func commitReceipt(_ action:()throws->Void)throws {
        if let fence=powerFence {try fence.commit(action)} else{try action()}
    }
}

#if !TESTING
@MainActor final class IdleGuard {
    private let s=Studio()
    private var last:GuardNotice?
    private var mode:GuardIntent?
    private var managing:Lease?
    private var background:NSObjectProtocol?
    private let defaults=UserDefaults.standard
    private func report(_ phase:GuardNotice.Phase,_ detail:String,_ due:Date?=nil) {
        let clock=phase == .countdown ? s.idleWatch?.window:nil
        let notice=GuardNotice(id:s.boundID,phase:phase,detail:detail,lease:managing,due:due,windowID:clock?.token,extended:clock?.extra)
        if last?.phase != phase || last?.detail != detail && phase != .countdown {
            print(ISO8601DateFormatter().string(from:Date()),phase.rawValue,detail.prefix(120))
            fflush(stdout)
        }
        last=notice
        try? GuardStore.write(GuardStore.status,notice)
    }
    private func reset() {
        if let background {ProcessInfo.processInfo.endActivity(background);self.background=nil}
        s.powerFence=nil
        s.disconnect()
        s.lease=nil;s.receiptNote=""
        mode=nil;managing=nil
    }
    private func assigned(_ target:MaintenanceRecord)->Bool {
        guard defaults.string(forKey:"managedID")==target.id,defaults.string(forKey:"managedProject")==target.project,
              let host=try? PinnedHost(defaults.string(forKey:"sshCommand") ?? "",defaults.string(forKey:"hostKey") ?? ""),
              host.binding==target.host else{return false}
        return true
    }
    private func eligible(_ target:MaintenanceRecord,_ m:Machine,_ api:CloudAPI,_ lease:Lease,_ hint:GuardIntent?)->Bool {
        do {
            guard GuardStore.installed,GuardStore.enabled,assigned(target),!Task.isCancelled,
                  let current=try GuardStore.read("maintenance.json",MaintenanceRecord.self),current.start==nil,
                  try GuardStore.intent(lease)==hint,
                  try GuardStore.read(GuardStore.request,Lease.self) != lease else{return false}
            try current.verify(m,api.account)
            if FileManager.default.fileExists(atPath:FilmSnapshot.file.path),FilmSnapshot.load()?.alive != false {return false}
            return true
        }catch{return false}
    }
    private func observe()async throws {
        defaults.synchronize()
        let bound=defaults.string(forKey:"managedID") ?? ""
        if bound != s.boundID {reset();s.boundID=bound;s.instanceID=bound}
        guard GuardStore.enabled else{reset();report(.disabled,"已按设置关闭自动关机");return}
        guard !bound.isEmpty,let target=try GuardStore.read("maintenance.json",MaintenanceRecord.self),
              assigned(target) else{reset();report(.unmanaged,"优云绑定与巡检目标不一致，请核对");return}
        s.projectID=target.project
        if !s.autoStop {s.autoStop=true}
        guard target.start==nil else{reset();report(.unmanaged,"防回收维护中，由巡检负责关机");return}
        let host=try PinnedHost(defaults.string(forKey:"sshCommand") ?? "",defaults.string(forKey:"hostKey") ?? "")
        let api=try s.cloudAPI()
        let m=try await api.describe()
        try target.verify(m,api.account)
        let request=try GuardStore.read(GuardStore.request,Lease.self)
        if m.state=="Stopped" {
            managing=request ?? managing
            report(.stopped,"优云已确认关机")
            reset()
            if request != nil {try FileManager.default.removeItem(at:GuardStore.base.appendingPathComponent(GuardStore.request))}
            return
        }
        if m.state=="Stopping" {report(.stopping,"正在等待优云确认关机");return}
        if request?.matches(m)==true {
            reset();report(.uncertain,"已发起关机，优云仍显示运行中，请核对。不会重复发送");return
        }
        guard m.state=="Running" else{reset();report(.waiting,"优云状态正在变化");return}
        if managing?.matches(m) != true {
            reset()
            managing=try await GuardStore.confirm(m,api:api,target:target,host:host)
            s.lease=managing
        }
        guard let lease=managing else{return}
        if !m.command.isEmpty,try PinnedHost(m.command,host.publicKey).binding != host.binding {throw Issue("主机变化")}
        if background==nil {background=ProcessInfo.processInfo.beginActivity(options:[.background,.idleSystemSleepDisabled],reason:"监控优云任务和安全关机")}
        let hint=try GuardStore.intent(lease)
        if hint != mode {s.idleWatch=nil;mode=hint}
        let fence=PowerFence(valid:{[weak self] in
            self?.eligible(target,m,api,lease,hint) ?? false
        },acquire:{try MaintenanceLock("production.lock")},willStop:{[weak self] latest in
            guard let self else{throw CancellationError()}
            self.defaults.synchronize()
            guard self.eligible(target,m,api,lease,hint),lease.matches(latest) else{throw Issue("关机条件变化")}
            try target.verify(latest,api.account)
            try GuardStore.write(GuardStore.request,lease)
            self.report(.stopping,"正在等待优云确认关机")
        },publish:{ [weak self] phase,note,due in self?.report(phase,note,due) })
        s.powerFence=fence
        guard fence.quiet() else{
            s.idleWatch?.reset()
            report(.owned,"本机制作、下载或维护中，暂停计时")
            return
        }
        if s.tunnel?.ssh.isRunning != true || s.client==nil {
            s.idleWatch=nil
            s.tunnel?.stop();s.tunnel=nil;s.client=nil
            report(.owned,"正在直连核对队列、GPU 和下载")
            guard let password=m.sshPassword ?? s.savedPassword(host) else{throw Issue("无法验证连接")}
            let t=Tunnel()
            let gateway=try await t.start(host,password:password,localPort:18191)
            s.tunnel=t
            s.client=try Client("http://127.0.0.1:18191",gateway)
            s.connectedHost=host.binding;s.ready=true
        }
        if s.idleWatch==nil {
            s.idleWatch=IdleWatch(project:nil,lease:lease,host:host.binding,withdrawn:hint?.mode == .withdrawn,adopted:hint?.mode != .editing)
        }
        s.receiptNote=""
        await s.tickIdle()
        if s.lease==nil {
            if s.status=="已确认关机" {
                report(.stopped,"优云已确认关机")
                try? FileManager.default.removeItem(at:GuardStore.base.appendingPathComponent(GuardStore.request))
            }else{report(.waiting,"开机批次发生变化，重新核实")}
            reset()
        }else if let pending=try GuardStore.read(GuardStore.request,Lease.self),pending==lease {
            report(.uncertain,"关机尚未确认，请核对优云")
        }else if !s.idleNote.contains("倒计时") {
            report(.owned,s.receiptNote.isEmpty ? s.idleNote:s.receiptNote)
            if s.idleNote.contains("未确认空闲") {s.tunnel?.stop();s.tunnel=nil}
        }
    }
    func run()async throws {
        let single=try MaintenanceLock("idle-service.lock")
        defer{withExtendedLifetime(single){};reset()}
        let binary=Bundle.main.executableURL
        let original=binary.flatMap(GuardBinary.init)
        report(.waiting,"正在核对优云和本机授权")
        while !Task.isCancelled && GuardStore.installed {
            do {
                let lock=try MaintenanceLock("maintenance.lock",shared:true)
                defer{withExtendedLifetime(lock){}}
                try await observe()
            }catch{
                reset()
                if (try? GuardStore.read(GuardStore.request,Lease.self)) != nil {
                    report(.uncertain,"关机结果待确认，等待重新查询")
                }else{report(.unmanaged,"未能验证绑定、网络或维护状态，保留开机并重查")}
            }
            // Only hand off between completed checks. launchd KeepAlive starts the new executable.
            if let binary,let original,let current=GuardBinary(binary),current != original,
               GuardStore.keepAlive(binary) {
                report(.waiting,"关机监控正在切换新版")
                return
            }
            try await Task.sleep(for:.seconds(last?.phase == .stopped || last?.phase == .disabled ? 30:15))
        }
    }
}
#endif


@MainActor extension Studio {
    private var repairActivity:String {
        repairInputs.isEmpty ? "DeepSeek 修复中 · 暂停关机":"DeepSeek 输入中 · 暂停关机"
    }
    var repairPowerNote:String? {
        guard managed,autoStop else{return nil}
        if let info=guardNotice,info.id==boundID {
            guard info.phase == .countdown || info.phase == .owned else{return nil}
            if repairDepth>0 {return repairActivity}
            if let ended=repairFinished,info.stamp<ended {return "修复结束 · 重新核对空闲"}
        }else if repairDepth>0 && (ready || lease != nil) {
            return repairActivity
        }
        return nil
    }

    // Reissue the existing policy with a new nonce. Even a request shorter
    // than a helper polling interval must invalidate its previous idle window.
    private func refreshRepairWindow() {
        idleWatch?.repairEpoch=UUID()
        idleWatch?.reset()
        if idleWatch != nil {idleNote=repairDepth>0 ? repairActivity:"修复结束 · 等待连续空闲"}
        guard GuardStore.installed,managed,autoStop,powerFence==nil else{return}
        do {
            let info=try GuardStore.read(GuardStore.status,GuardNotice.self)
            let running=info?.id==boundID && (info?.phase == .countdown || info?.phase == .owned)
            guard let boot=(running ? info?.lease:nil) ?? lease,boot.id==boundID else{return}
            if let old=try GuardStore.read(GuardStore.policy,GuardIntent.self) {
                guard old.lease==boot else{return}
                try GuardStore.write(GuardStore.policy,GuardIntent(lease:boot,mode:old.mode))
            }else if running {
                try GuardStore.write(GuardStore.policy,GuardIntent(lease:boot,mode:.normal))
            }
        }catch{idleNote="重新计时未确认，请核对优云状态"}
    }

    private func startRepairActivity(){
        repairDepth+=1
        if repairDepth==1 {refreshRepairWindow()}
    }
    private func endRepairActivity(){
        repairDepth-=1
        if repairDepth==0 {
            repairFinished=Date()
            refreshRepairWindow()
        }
    }
    func beginRepairInput(_ id:UUID,folder:URL=MaintenanceLock.folder)throws {
        guard repairInputs[id]==nil else{return}
        let hold=try MaintenanceLock("production.lock",shared:true,folder:folder)
        repairInputs[id]=hold
        startRepairActivity()
    }
    // Only editor mutations can renew this lease. Focus and app activation never do.
    func repairEdited(_ id:UUID,from old:String,to new:String,active:Bool,
                      folder:URL=MaintenanceLock.folder,timeout:Duration = .seconds(90))throws {
        guard active,old != new else{return}
        try beginRepairInput(id,folder:folder)
        inputExpiry[id]?.cancel()
        inputExpiry[id]=Task { @MainActor [weak self] in
            do {try await Task.sleep(for:timeout)}catch{return}
            guard !Task.isCancelled else{return}
            self?.endRepairInput(id)
        }
    }
    func endRepairInput(_ id:UUID){
        inputExpiry.removeValue(forKey:id)?.cancel()
        guard let hold=repairInputs.removeValue(forKey:id) else{return}
        endRepairActivity()
        withExtendedLifetime(hold){}
    }

    func duringAssetRepair<T>(folder:URL=MaintenanceLock.folder,_ operation:@MainActor ()async throws->T) async throws ->T {
        try Task.checkCancellation()
        // The helper must obtain this same file exclusively before stopping.
        let hold=try MaintenanceLock("production.lock",shared:true,folder:folder)
        startRepairActivity()
        defer {
            endRepairActivity()
            withExtendedLifetime(hold){}
        }
        return try await operation()
    }
}

struct GuardBinary:Equatable {
    let inode:UInt64
    let modified:Date
    init?(_ url:URL) {
        guard let attributes=try? FileManager.default.attributesOfItem(atPath:url.path),
              let number=attributes[.systemFileNumber] as? NSNumber,
              let date=attributes[.modificationDate] as? Date,
              FileManager.default.isExecutableFile(atPath:url.path) else{return nil}
        inode=number.uint64Value;modified=date
    }
}

extension GuardStore {
    static func keepAlive(_ binary:URL)->Bool {
        let plist=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/"+label+".plist")
        guard let data=try? Data(contentsOf:plist),
              let job=try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
              job["Label"] as? String==label,job["KeepAlive"] as? Bool==true,
              let arguments=job["ProgramArguments"] as? [String],
              arguments==[binary.path,"--idle-guard"] else{return false}
        return true
    }
}

// Scoped to one boot and one uninterrupted idle window. The helper keeps
// ownership of the clock and only the UI writes the cumulative request.
struct IdleExtra:Codable,Equatable {
    let lease:Lease,window:UUID,minutes:Int
    static let file="idle-extra.json"
    func applies(_ boot:Lease,_ token:UUID)->Bool {
        boot==lease && window==token && minutes>0 && minutes<=Int.max/60 && minutes%10==0
    }
    static func next(_ notice:GuardNotice,previous:IdleExtra?,now:Date)throws->IdleExtra {
        guard notice.phase == .countdown,notice.fresh(now),let lease=notice.lease,lease.id==notice.id,
              let window=notice.windowID,let due=notice.due else{throw Issue("倒计时已变化，请等待下次刷新。")}
        let saved=previous.flatMap{$0.applies(lease,window) ? $0.minutes:nil} ?? 0
        let total=max(saved,notice.extended ?? 0)
        guard total<Int.max/60-10,due.addingTimeInterval(Double(total-(notice.extended ?? 0))*60)>now else{
            throw Issue("已进入关机复查，无法延长。")
        }
        return IdleExtra(lease:lease,window:window,minutes:total+10)
    }
    static func add(_ shown:GuardNotice)throws->GuardNotice {
        let mutex=try MaintenanceLock("idle-extra.lock")
        defer{withExtendedLifetime(mutex){}}
        guard GuardStore.enabled,let actual=try GuardStore.read(GuardStore.status,GuardNotice.self),
              actual.windowID==shown.windowID,actual.lease==shown.lease,
              try GuardStore.read(GuardStore.request,Lease.self) != actual.lease else{
            throw Issue("开机或关机状态已变，未延长。")
        }
        let next=try Self.next(actual,previous:GuardStore.read(file,Self.self),now:Date())
        try GuardStore.write(file,next)
        return actual.adjusted(next)
    }
}
extension GuardNotice {
    func adjusted(_ extra:IdleExtra?)->Self {
        guard phase == .countdown,let extra,let lease,let windowID,extra.applies(lease,windowID),
              extra.minutes>(extended ?? 0) else{return self}
        var copy=self
        copy.due=due?.addingTimeInterval(Double(extra.minutes-(extended ?? 0))*60)
        copy.extended=extra.minutes
        return copy
    }
}
@MainActor extension Studio {
    func countdown(at now:Date)->GuardNotice? {
        guard managed,autoStop,!busy,!directing,repairDepth==0,active==nil,pending==nil,preparingJob==nil else{return nil}
        if GuardStore.installed {
            guard let n=guardNotice,n.id==boundID,n.fresh(now),n.phase == .countdown,n.windowID != nil,
                  let due=n.due,due>now else{return nil}
            return n
        }
        guard let watch=idleWatch,watch.lease==lease,watch.lease.id==boundID,let since=watch.window.since,
              idleNote.contains("倒计时") else{return nil}
        let span=watch.began.duration(to:.now).components
        let left=since+watch.window.total-Double(span.seconds)-Double(span.attoseconds)/1e18
        guard left>0 else{return nil}
        return GuardNotice(id:boundID,phase:.countdown,detail:idleNote,lease:lease,due:now.addingTimeInterval(left),
                           windowID:watch.window.token,extended:watch.window.extra)
    }
    func extendIdle(_ shown:GuardNotice)throws {
        guard let live=countdown(at:Date()),live.windowID==shown.windowID,live.lease==shown.lease else{
            throw Issue("当前倒计时已结束或发生变化。")
        }
        if GuardStore.installed {guardNotice=try IdleExtra.add(live)}
        else{
            let next=try IdleExtra.next(live,previous:nil,now:Date())
            idleWatch?.window.extra=next.minutes
            idleNote="空闲关机倒计时 · 本轮已延长 \(next.minutes) 分钟"
        }
    }
}
