import Foundation

/// Use monotonic time. Missing observations never count as uninterrupted idle time.
struct IdleWindow {
    static let seconds:TimeInterval=1800
    private(set) var since:TimeInterval?
    private var last:TimeInterval?
    private var history=Set<String>()
    mutating func sample(at now:TimeInterval,completed:Set<String>?) ->Int {
        guard let completed else {self=Self();return Int(Self.seconds)}
        if since==nil || completed != history || now < (last ?? now) || now-(last ?? now)>90 {since=now}
        history=completed;last=now
        return max(0,Int(ceil(Self.seconds-(now-(since ?? now)))))
    }
}

extension Client {
    func idleSnapshot()async throws ->Set<String>? {
        guard try await idle() else{return nil}
        let recent=try obj(await data("history",params:["max_items":"1"]))
        guard recent.count<=1,recent.values.allSatisfy({$0 is Obj}) else{throw Issue("无法核实最近任务。")}
        return Set(recent.keys)
    }
}

struct IdleWatch {
    let id=UUID()
    let began=ContinuousClock.now
    let project:UUID
    let lease:Lease
    let host:String
    var window=IdleWindow()
}

@MainActor extension Studio {
    func cancelIdle(_ message:String="") {
        idleWatch=nil
        idleTask?.cancel()
        idleTask=nil
        idleNote=message
    }

    func finishPower(_ p:Project)async ->String {
        guard autoStop,let lease,managed,p.cloudID==boundID,lease.id==boundID,
              !p.shots.isEmpty,p.cursor==p.shots.count,p.receipt==nil,
              ready,let host=connectedHost,client != nil,
              (0..<p.cursor).allSatisfy({FileManager.default.fileExists(atPath:p.clip($0).path)})
        else{return "请核对优云关机状态"}
        cancelIdle()
        let watch=IdleWatch(project:p.id,lease:lease,host:host)
        idleWatch=watch
        idleNote="下载完成 · 等待队列空闲"
        #if TESTING
        if testIdleClock==nil {return "已启用 30 分钟空闲检查"}
        #endif
        idleTask=Task { @MainActor [weak self] in
            let token=ProcessInfo.processInfo.beginActivity(options:[.background,.idleSystemSleepDisabled],reason:"观察云端队列并执行空闲关机")
            defer{ProcessInfo.processInfo.endActivity(token)}
            while !Task.isCancelled,self?.idleWatch?.id==watch.id {
                #if TESTING
                await self?.tickIdle(at:self?.testIdleClock?())
                #else
                await self?.tickIdle()
                #endif
                if Task.isCancelled || self?.idleWatch?.id != watch.id {return}
                #if TESTING
                try? await Task.sleep(for:.milliseconds(5))
                #else
                try? await Task.sleep(for:.seconds(15))
                #endif
            }
        }
        return "已启用 30 分钟空闲检查"
    }

    private func current(_ watch:IdleWatch)->Bool {
        idleWatch?.id==watch.id && autoStop && ready && managed && boundID==watch.lease.id &&
        lease==watch.lease && connectedHost==watch.host
    }

    func tickIdle(at testTime:TimeInterval?=nil)async {
        guard var watch=idleWatch else{return}
        if Date().timeIntervalSince1970>=Double(watch.lease.deadline) {
            cancelIdle("已到平台关机时间，请刷新实例状态")
            return
        }
        guard current(watch),let c=client else{
            idleWatch?.window=IdleWindow()
            idleNote="等待空闲 · 重新计时"
            return
        }
        func now()->TimeInterval {
            if let testTime {return testTime}
            let span=watch.began.duration(to:.now).components
            return Double(span.seconds)+Double(span.attoseconds)/1e18
        }
        do {
            let snapshot=try await c.idleSnapshot()
            guard current(watch) else{return}
            let left=watch.window.sample(at:now(),completed:snapshot)
            idleWatch=watch
            guard let snapshot else{idleNote="队列有任务 · 结束后重新计时";return}
            if left>0 {
                idleNote=String(format:"空闲关机倒计时 %02d:%02d",left/60,left%60)
                if Double(watch.lease.deadline)-Date().timeIntervalSince1970<Double(left) {idleNote="平台定时关机优先"}
                return
            }
            guard !busy,active==nil,pending==nil else {
                idleNote="等待当前操作完成后复查"
                return
            }
            let api=try cloudAPI()
            let machine=try await api.describe()
            guard current(watch) else{return}
            guard api.account.binding==watch.host,watch.lease.matches(machine) else{
                cancelIdle("开机批次或定时已变，已取消空闲关机")
                lease=nil;cloudInfo=machine.label
                return
            }
            let recheck=try await c.idleSnapshot()
            let idle=try await c.idle()
            guard current(watch) else{return}
            guard !busy,active==nil,pending==nil,idle,recheck==snapshot,watch.window.sample(at:now(),completed:recheck)==0,
                  Date().timeIntervalSince1970<Double(watch.lease.deadline) else {
                idleWatch?.window=IdleWindow()
                idleNote="复查有变化 · 重新计时"
                return
            }
            // Detach before disconnect() cancels the watcher. Block new submissions until confirmed.
            idleWatch=nil;idleTask=nil;busy=true
            defer{busy=false}
            idleNote="已连续空闲 30 分钟，正在关机"
            let idleDuration=now()-(watch.window.since ?? now())
            let mark=times.marks.count
            times.marks.append(String(format:"连续空闲 %.1f 秒",idleDuration))
            do {
                try await shutdown(api,machine)
                idleNote=""
                if var job=Project.read().first(where:{$0.id==watch.project}) {
                    job.stages=([job.stages ?? ""]+Array(times.marks.dropFirst(mark))).joined(separator:"  ·  ")
                    job.status=job.status.replacingOccurrences(of:"已启用 30 分钟空闲检查",with:"已确认优云关机")
                    do {try job.save();jobs=Project.read()}
                    catch {idleNote="已关机，未能写入记录"}
                }
            }catch{
                idleNote="关机未确认，请核对优云"
                status="请核对实例及定时关机"
            }
        } catch {
            guard idleWatch?.id==watch.id else{return}
            idleWatch?.window=IdleWindow()
            idleNote="未确认空闲 · 恢复后重新计时"
            return
        }
    }
}
