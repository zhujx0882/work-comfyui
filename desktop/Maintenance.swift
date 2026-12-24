import Foundation
import Darwin

enum MaintenanceAction:String {
    case bind="--maintenance-bind", check="--maintenance-check"
    case run="--maintenance-run", resume="--maintenance-resume"
}

// The studio holds a shared lock while working. Only the final power changes
// require exclusivity. The observation window never blocks normal production.
final class MaintenanceLock {
    static let folder=FilmSnapshot.file.deletingLastPathComponent()
    private let fd:Int32
    init(_ name:String,shared:Bool=false,folder:URL=MaintenanceLock.folder)throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        fd=open(folder.appendingPathComponent(name).path,
                O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (shared ? O_SHLOCK:O_EXLOCK),0o600)
        guard fd>=0 else{throw Issue("智驾有操作进行中或巡检锁不可用，未更改电源。")}
    }
    static func production()throws->MaintenanceLock {
        let lock=try MaintenanceLock("production.lock",shared:true)
        // Mark even very short tasks which start and finish between idle probes.
        _=futimes(lock.fd,nil)
        return lock
    }
    static var productionStamp:Date? {
        (try? folder.appendingPathComponent("production.lock").resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate
    }
    deinit {close(fd)}
}

struct MaintenanceRecord:Codable {
    let id:String,project:String,host:String,region:String,zone:String,image:String
    struct Start:Codable {
        let requested:Int,previous:Int,stop:Int
        var accepted=false
        var lease:Lease?
    }
    var start:Start?
    init(_ m:Machine,_ a:CloudAccount) {
        id=m.id;project=a.project;host=a.binding;region=m.region;zone=m.zone;image=m.image
    }
    func verify(_ m:Machine,_ a:CloudAccount)throws {
        guard a.id==id,m.id==id,a.project==project,a.binding==host,m.region==region,
              m.zone==zone,m.image==image,image.contains("烟火"),m.charge.lowercased()=="postpay",!m.spot
        else{throw Issue("巡检目标、绑定或计费类型变化，已停止自动操作。")}
    }
    static let minimum=72*3600
    static func age(_ m:Machine,now:Int)throws->Int {
        guard m.state=="Stopped",m.stoppedAt>0,m.stoppedAt<=now,m.stoppedAt>=m.epoch,
              m.releaseAt<=0 || m.releaseAt>now else {
            throw Issue("优云关机时间缺失、已过释放期或与启动记录冲突，未开机。")
        }
        return now-m.stoppedAt
    }
    static func time(_ value:Int)->String {
        Date(timeIntervalSince1970:Double(value)).formatted(date:.numeric,time:.standard)
    }
    static func summary(_ m:Machine,now:Int)throws->String {
        if m.state != "Stopped" {return m.state=="Running" ? "运行中":"状态为 "+m.state}
        let seconds=try age(m,now:now)
        let deadline=m.releaseAt>0 ? "，优云预计释放时间 "+time(m.releaseAt):""
        return "已关机 \(seconds/3600) 小时 \((seconds%3600)/60) 分钟，关机时间 "+time(m.stoppedAt)+deadline
    }
}

@MainActor final class MaintenanceCycle {
    let api:CloudAPI
    var record:MaintenanceRecord
    let save:(MaintenanceRecord)throws->Void
    let acquire:()throws->MaintenanceLock
    let observe:(Machine,Lease)async throws->Set<String>?
    var wall:()->Int={Int(Date().timeIntervalSince1970)}
    var clock:()->TimeInterval={ProcessInfo.processInfo.systemUptime}
    var wait:()async throws->Void={try await Task.sleep(for:.seconds(15))}
    init(api:CloudAPI,record:MaintenanceRecord,save:@escaping(MaintenanceRecord)throws->Void,
         acquire:@escaping()throws->MaintenanceLock,observe:@escaping(Machine,Lease)async throws->Set<String>?) {
        self.api=api;self.record=record;self.save=save;self.acquire=acquire;self.observe=observe
    }
    private func read()async throws->Machine {
        let m=try await api.describe()
        try record.verify(m,api.account)
        return m
    }
    private func begin(_ original:Machine)async throws {
        let lock=try acquire()
        defer{withExtendedLifetime(lock){}}
        let m=try await read(),now=wall()
        try m.checkStart()
        guard m.epoch==original.epoch,m.stoppedAt==original.stoppedAt,
              try MaintenanceRecord.age(m,now:now)>=MaintenanceRecord.minimum else {
            throw Issue("复查时关机记录已变化，未开机。")
        }
        // A lost response must never cause a second paid start or adoption of another boot.
        record.start = .init(requested:now,previous:m.epoch,stop:m.stoppedAt)
        try save(record)
        try await api.change(.start,m)
        record.start?.accepted=true
        try save(record)
    }
    private func finished(_ m:Machine)throws->String {
        guard m.state=="Stopped",let start=record.start,m.stoppedAt>start.stop,
              m.stoppedAt>=start.requested-30 else{throw Issue("等待优云更新关机时间，请复查，勿重复开机。")}
        let report=try MaintenanceRecord.summary(m,now:wall())
        record.start=nil
        try save(record)
        return "已确认关机。"+report
    }
    func run(allowStart:Bool)async throws->String {
        var m=try await read()
        if m.state=="Stopped" {
            let age=try MaintenanceRecord.age(m,now:wall())
            if let prior=record.start {
                if m.stoppedAt>prior.stop {
                    let report=try finished(m)
                    if !allowStart || age<MaintenanceRecord.minimum {return report}
                }else if !prior.accepted || prior.lease != nil || wall()-prior.requested>600 {
                    throw Issue("上次维护开机结果未确认，已阻止重复开机，请检查优云。")
                }
            }
            if record.start==nil {
                guard allowStart,age>=MaintenanceRecord.minimum else {
                    return try MaintenanceRecord.summary(m,now:wall())+"。未开机。"
                }
                try await begin(m)
            }
        }
        guard let start=record.start else {
            return try MaintenanceRecord.summary(m,now:wall())+"。非本次维护开机，未操作。"
        }
        guard start.accepted else{throw Issue("未收到维护开机确认，不能接管当前实例，请核实是否计费。")}
        if m.state=="Stopping" {return try finished(await api.poll("Stopped"))}
        if m.state=="Stopped" || m.state=="Starting" {m=try await api.poll("Running",attempts:60)}
        try record.verify(m,api.account)
        guard m.state=="Running" else{throw Issue("维护启动状态待核实。")}
        let lease:Lease
        if let saved=start.lease {lease=saved}
        else {
            lease=try await api.confirmBoot(m,requested:start.requested,previous:start.previous)
            guard lease.epoch<=start.requested+600 else{throw Issue("启动时间超出维护窗口，已拒绝接管。")}
            record.start?.lease=lease
            try save(record)
        }
        return try await monitor(lease)
    }
    private func monitor(_ lease:Lease)async throws->String {
        var idle=IdleWindow(seconds:300)
        let began=clock()
        while clock()-began<1200 {
            try Task.checkCancellation()
            do {
                let m=try await read()
                if m.state=="Stopped" {return try finished(m)}
                guard lease.matches(m) else{throw ChangedBoot()}
                _ = try acquire()
                let sample=try await observe(m,lease)
                _ = try acquire()
                if idle.sample(at:clock(),completed:sample)==0,let sample {
                    if let report=try await stopIfQuiet(lease,sample) {return report}
                    idle=IdleWindow(seconds:300)
                }
            }catch is ChangedBoot {throw Issue("启动批次或定时设置已改变，已停止维护，未接管其他开机。")}
            catch is CancellationError {throw CancellationError()}
            catch is StopUncertain {throw Issue("关机请求未确认，请核对优云状态，禁止重复开机。")}
            catch {idle=IdleWindow(seconds:300)}
            try await wait()
        }
        throw Issue("维护开机后未能确认连续空闲，可能仍计费。请检查任务、网络并续查本次维护。")
    }
    private struct ChangedBoot:Error {}
    private struct StopUncertain:Error {}
    private func stopIfQuiet(_ lease:Lease,_ history:Set<String>)async throws->String? {
        let lock=try acquire()
        defer{withExtendedLifetime(lock){}}
        let m=try await read()
        guard lease.matches(m) else{throw ChangedBoot()}
        guard try await observe(m,lease)==history else{return nil}
        let latest=try await read()
        guard lease.matches(latest) else{throw ChangedBoot()}
        try Task.checkCancellation()
        do {
            let off=try await api.stop(latest)
            try record.verify(off,api.account)
            if off.stoppedAt<=lease.epoch {return try finished(await read())}
            return try finished(off)
        }catch {throw StopUncertain()}
    }
}

#if !TESTING
@MainActor private final class MaintenanceProbe {
    let studio:Studio,host:PinnedHost
    private var tunnel:Tunnel?
    private var client:Client?
    init(_ s:Studio,_ h:PinnedHost){studio=s;host=h}
    func close(){tunnel?.stop();tunnel=nil;client=nil}
    func localCheck()throws {
        let prefs=UserDefaults.standard
        guard prefs.string(forKey:"managedID")==studio.boundID,
              prefs.string(forKey:"managedProject")==studio.projectID,
              try PinnedHost(prefs.string(forKey:"sshCommand") ?? "",prefs.string(forKey:"hostKey") ?? "").binding==host.binding
        else{throw Issue("智驾绑定已发生变化。")}
        if FileManager.default.fileExists(atPath:FilmSnapshot.file.path),FilmSnapshot.load()?.alive != false {
            throw Issue("本机后台任务未停止或状态未知。")
        }
    }
    func checkHost(_ m:Machine)throws {
        if !m.command.isEmpty,try PinnedHost(m.command,host.publicKey).binding != host.binding {
            throw Issue("优云 SSH 地址已变化，请重新核实。")
        }
    }
    func sample(_ m:Machine,_ lease:Lease)async throws->Set<String>? {
        try localCheck()
        try checkHost(m)
        if tunnel?.ssh.isRunning != true || client==nil {
            close()
            guard let password=m.sshPassword ?? studio.savedPassword(host) else{throw Issue("无法验证维护连接。")}
            let t=Tunnel()
            let gateway=try await t.start(host,password:password,localPort:18190)
            tunnel=t
            client=try Client("http://127.0.0.1:18190",gateway)
        }
        guard let tunnel,let client else{return nil}
        do {
            guard try await tunnel.resourceReport().gpu?.load==0,
                  let history=try await client.idleSnapshot(),try await client.idle(),
                  tunnel.ssh.isRunning else{return nil}
            try localCheck()
            for job in try studio.outstanding() {
                guard try job.beforeBoot(lease) else{return nil}
            }
            return history
        }catch {close();throw error}
    }
}

@MainActor enum MaintenanceCommand {
    static func run(_ action:MaintenanceAction)async throws {
        // Keychain approval can wait indefinitely. Neither block another run nor
        // prevent sleep until the user has authorized access.
        let s=Studio(),api=try s.cloudAPI()
        let lock=try MaintenanceLock("maintenance.lock")
        defer{withExtendedLifetime(lock){}}
        let file=MaintenanceLock.folder.appendingPathComponent("maintenance.json")
        let h=try PinnedHost(s.sshCommand,s.hostKey)
        guard h.binding==api.account.binding else{throw Issue("智驾主机绑定已变化，未操作。")}
        let probe=MaintenanceProbe(s,h)
        defer{probe.close()}
        func save(_ r:MaintenanceRecord)throws {
            try JSONEncoder().encode(r).write(to:file,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        }
        let exists=FileManager.default.fileExists(atPath:file.path)
        let saved=exists ? try JSONDecoder().decode(MaintenanceRecord.self,from:Data(contentsOf:file)):nil
        let m=try await api.describe()
        let record=saved ?? MaintenanceRecord(m,api.account)
        try record.verify(m,api.account)
        try probe.checkHost(m)
        let report=try MaintenanceRecord.summary(m,now:Int(Date().timeIntervalSince1970))
        if action == .check || action == .bind {
            if action == .bind && !exists {try save(record)}
            print(report+"。"+(exists || action == .bind ? "已绑定巡检目标。":"尚未绑定巡检目标。")+(record.start==nil ? "无待收尾维护。":"有待核实的维护开机。"))
            return
        }
        guard exists else{throw Issue("尚未绑定防回收实例，未操作。")}
        let cycle=MaintenanceCycle(api:api,record:record,save:save,acquire:{
            let gate=try MaintenanceLock("production.lock")
            try probe.localCheck()
            return gate
        },observe:probe.sample)
        let activity=ProcessInfo.processInfo.beginActivity(options:[.background,.idleSystemSleepDisabled],reason:"优云实例防回收巡检")
        defer{ProcessInfo.processInfo.endActivity(activity)}
        do {print(try await cycle.run(allowStart:action == .run))}
        catch {
            if cycle.record.start != nil {print("维护开机记录尚未关闭，请复查是否计费。")}
            throw error
        }
    }
}
#endif

