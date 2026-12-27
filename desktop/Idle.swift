import Foundation

enum DownloadIdle {
    static let key="downloadIdleMinutes"
    static let standard=30
    static let bounds=1...1440
    static func read(_ defaults:UserDefaults) -> Int {
        let minutes=defaults.integer(forKey:key)
        return bounds.contains(minutes) ? minutes:standard
    }
}

/// Use monotonic time. Missing observations never count as uninterrupted idle time.
struct IdleWindow {
    var seconds:TimeInterval
    private(set) var token=UUID()
    var extra=0
    var total:TimeInterval {seconds+Double(extra)*60}
    init(seconds:TimeInterval){self.seconds=seconds}
    private(set) var since:TimeInterval?
    private var last:TimeInterval?
    private var history=Set<String>()
    mutating func sample(at now:TimeInterval,completed:Set<String>?) ->Int {
        guard let completed else {self=Self(seconds:seconds);return Int(seconds)}
        if since==nil || completed != history || now < (last ?? now) || now-(last ?? now)>90 {since=now;extra=0;token=UUID()}
        history=completed;last=now
        return max(0,Int(ceil(total-(now-(since ?? now)))))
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
    var repairEpoch=UUID()
    let id=UUID()
    let began=ContinuousClock.now
    let project:UUID?
    let lease:Lease
    let host:String
    var window:IdleWindow
    var retired=Set<String>()
    let withdrawn:Bool
    let adopted:Bool
    init(project:UUID?,lease:Lease,host:String,withdrawn:Bool=false,adopted:Bool=false) {
        self.adopted=adopted
        self.project=project;self.lease=lease;self.host=host;self.withdrawn=withdrawn
        window=IdleWindow(seconds:withdrawn ? 60:project==nil && !adopted ? 3600:Double(DownloadIdle.standard*60))
    }
    var usesMinutes:Bool {!withdrawn && (project != nil || adopted)}
    mutating func configure(_ minutes:Int) {
        if usesMinutes {window.seconds=Double(minutes*60)}
    }
    mutating func reset() {window=IdleWindow(seconds:window.seconds);retired=[]}
}

@MainActor extension Studio {
    func syncIdleMinutes() {
        #if !TESTING
        let saved=DownloadIdle.read(.standard)
        if saved != idleMinutes {idleMinutes=saved}
        #endif
    }
    func applyIdleMinutes(_ minutes:Int) {
        guard DownloadIdle.bounds.contains(minutes) else{return}
        idleMinutes=minutes
        #if !TESTING
        UserDefaults.standard.set(minutes,forKey:DownloadIdle.key)
        #endif
        if idleWatch?.usesMinutes==true {
            idleWatch?.window.seconds=Double(minutes*60)
            idleNote="空闲时长已改为 \(minutes) 分钟 · 正在复查队列"
        }
    }
    func cancelIdle(_ message:String="") {
        idleWatch=nil
        idleTask?.cancel()
        idleTask=nil
        idleNote=message
    }

    var hasUnsettledOutput:Bool {
        Project.read().contains { job in
            guard job.cloudID==boundID,!job.completed,let id=job.receipt else{return false}
            return job.confirmedFailure != id
        }
    }

    // A missing history row is insufficient when a recoverable file can survive a reboot.
    func verifyNoRemoteOutput(_ job:Project,_ c:Client)async throws {
        let label=String(job.id.uuidString.prefix(8))+" 第 "+String(job.cursor+1)+" 镜"
        guard let id=job.receipt,try await c.get("history/"+id).isEmpty else{
            throw Issue(label+" 有云端记录，请在任务中心核对结果和下载")
        }
        if let token=job.videoToken {
            guard let tunnel,try await tunnel.locateVideo(token)==nil else{
                throw Issue(label+" 有待核对视频，优先找回正式文件")
            }
        }
    }

    // Read-only, valid for this handoff only. Never retire a receipt for download or power management.
    func canAdvanceAfterHold(project:UUID,related:Set<UUID>)async ->Bool {
        do {
            let jobs=try outstanding()
            if jobs.isEmpty {return true}
            guard managed,ready,let owner=lease,owner.id==boundID,let c=client,let host=connectedHost,
                  owner.epoch>0,Double(owner.epoch)<=Date().timeIntervalSince1970 else{return false}
            var endpoint=Studio.loop
            #if TESTING
            if let testTransport {endpoint=testTransport.root.absoluteString}
            #endif
            guard c.root.absoluteString==endpoint else{return false}
            func snapshot(_ rows:[Project])throws->[String:Date] {
                var stamps=[String:Date]()
                for job in rows {
                    let stamp=try job.file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
                    guard job.address==endpoint,job.flowProject != project,!related.contains(job.id),
                          let stamp,stamp.timeIntervalSince1970+120<Double(owner.epoch) else{
                        throw Issue("当前任务或本次开机的回执待核对")
                    }
                    stamps[job.receiptKey]=stamp
                }
                return stamps
            }
            let expected=try snapshot(jobs)
            for job in jobs {
                guard !Task.isCancelled,!pause,lease==owner,connectedHost==host else{return false}
                try await verifyNoRemoteOutput(job,c)
            }
            guard try await c.idle(),!Task.isCancelled,!pause,ready,managed,lease==owner,
                  boundID==owner.id,connectedHost==host,client?.root==c.root,
                  try snapshot(outstanding())==expected else{return false}
            receiptNote="已核对 \(jobs.count) 条其他任务的历史回执，未发现待取回结果 · 保留原记录"
            return true
        }catch{
            receiptNote="回执未核实 · "+error.localizedDescription
            return false
        }
    }
    // A terminal failure ends only the local submission loop. No POST, interrupt or
    // deletion here. Use the ordinary queue, download, GPU and boot identity checks.
    @discardableResult
    func withdrawProduction(_ stage:String)->String {
        let result:String
        if !managed || lease == nil || lease?.id != boundID || !autoStop {
            result="未接管关机，如优云仍在运行请核对计费"
        }else if let lease,GuardStore.installed {
            recordIntent(lease,.withdrawn)
            result="后台复查队列和下载，确认连续空闲 60 秒后关机"
        }else if let lease,ready,let host=connectedHost,client != nil {
            startIdleWatch(IdleWatch(project:nil,lease:lease,host:host,withdrawn:true))
            result="核对队列和下载，确认连续空闲 60 秒后关机"
        }else{
            result="连接未确认，无法自动关机，请核对优云"
        }
        let summary="已撤下本批后续任务 · 保留进度和回执"
        status=summary+" · "+result
        Recovery.shared.note(stage,summary,result)
        return status
    }
    func monitorAfterInterruption() {
        guard autoStop,let lease,managed,lease.id==boundID,ready,let host=connectedHost,client != nil else{return}
        guard idleWatch==nil,let p=Project.read().first(where:{$0.cloudID==boundID}) else{return}
        startIdleWatch(IdleWatch(project:p.id,lease:lease,host:host))
        idleNote=hasUnsettledOutput ? "正在核对历史回执，暂不关机":"任务已暂停 · 等待连续空闲"
    }

    func finishPower(_ p:Project)async ->String {
        guard autoStop,let lease,managed,p.cloudID==boundID,lease.id==boundID,
              !p.shots.isEmpty,p.cursor==p.shots.count,p.receipt==nil,
              ready,let host=connectedHost,client != nil,
              (0..<p.cursor).allSatisfy({FileManager.default.fileExists(atPath:p.clip($0).path)})
        else{return "请核对优云关机状态"}
        startIdleWatch(IdleWatch(project:p.id,lease:lease,host:host))
        return "已启用空闲检查"
    }

    func startIdleWatch(_ watch:IdleWatch) {
        cancelIdle()
        idleWatch=watch
        idleWatch?.configure(idleMinutes)
        idleNote=watch.withdrawn ? "任务已撤下 · 核对队列和下载":watch.project==nil ? "仅调试 · 空闲 60 分钟后关机":"下载完成 · 等待队列空闲"
        #if TESTING
        if testIdleClock==nil {return}
        #else
        if GuardStore.installed {
            recordIntent(watch.lease,watch.withdrawn ? .withdrawn:watch.usesMinutes ? .normal:.editing)
            return
        }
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
    }

    private func current(_ watch:IdleWatch)->Bool {
        idleWatch?.id==watch.id && idleWatch?.repairEpoch==watch.repairEpoch && autoStop && ready && managed && boundID==watch.lease.id &&
        lease==watch.lease && connectedHost==watch.host
    }

    func tickIdle(at testTime:TimeInterval?=nil)async {
        guard var watch=idleWatch else{return}
        guard current(watch),let c=client else{
            idleWatch?.reset()
            idleNote="等待空闲 · 重新计时"
            return
        }
        func now()->TimeInterval {
            if let testTime {return testTime}
            let span=watch.began.duration(to:.now).components
            return Double(span.seconds)+Double(span.attoseconds)/1e18
        }
        func syncExtra()throws {
            if powerFence != nil {
                #if !TESTING
                if let x=try GuardStore.read(IdleExtra.file,IdleExtra.self),x.applies(watch.lease,watch.window.token){
                    watch.window.extra=max(watch.window.extra,x.minutes)
                }
                #endif
            }else if let current=idleWatch,current.window.token==watch.window.token {
                watch.window.extra=max(watch.window.extra,current.window.extra)
            }
        }
        var stage="队列与生成历史"
        do {
            guard localQuiet else{idleWatch?.reset();idleNote="本机任务或下载进行中 · 暂不关机";return}
            let snapshot=try await c.idleSnapshot()
            guard current(watch) else{return}
            if snapshot != nil {
                stage="GPU 采样"
                guard try await gpuQuiet(),current(watch),localQuiet else{
                    if current(watch){idleWatch?.reset();idleNote="GPU 或本机任务进行中 · 暂不关机"}
                    return
                }
                stage="历史回执与下载"
                let checked=try await verifyReceipts(watch,c)
                guard current(watch) else{return}
                guard let checked,localQuiet else{
                    idleWatch?.reset();idleNote="回执或下载核对中 · 暂不关机";return
                }
                if checked != watch.retired {watch.reset();watch.retired=checked}
            }else{watch.reset()}
            guard current(watch) else{return}
            syncIdleMinutes()
            watch.configure(idleMinutes)
            try syncExtra()
            let left=watch.window.sample(at:now(),completed:snapshot)
            idleWatch=watch
            guard let snapshot else{idleNote="队列有任务 · 结束后重新计时";return}
            if left>0 {
                idleNote=String(format:"空闲关机倒计时 %02d:%02d",left/60,left%60)
                powerFence?.publish(.countdown,idleNote,Date().addingTimeInterval(Double(left)))
                return
            }
            guard repairDepth==0,!busy,active==nil,pending==nil else {
                idleNote="等待当前操作完成后复查"
                return
            }
            stage="关机前复查"
            let fence=powerFence
            try fence?.take()
            defer{fence?.held=nil}
            let api=try cloudAPI()
            let machine=try await api.describe()
            guard current(watch) else{return}
            guard api.account.binding==watch.host,watch.lease.matches(machine) else{
                cancelIdle("开机批次或定时已变，已取消空闲关机")
                recordBoot(nil);cloudInfo=machine.label
                return
            }
            guard try await gpuQuiet(),current(watch),localQuiet,
                  try await verifyReceipts(watch,c)==watch.retired else{
                if current(watch){idleWatch?.reset();idleNote="GPU 或回执状态变化 · 重新计时"}
                return
            }
            let recheck=try await c.idleSnapshot()
            let idle=try await c.idle()
            guard current(watch) else{return}
            syncIdleMinutes()
            watch.configure(idleMinutes)
            guard localQuiet,try receiptKeys()==watch.retired,idle,recheck==snapshot else {
                idleWatch?.reset()
                idleNote="复查有变化 · 重新计时"
                return
            }
            try syncExtra()
            let remaining=watch.window.sample(at:now(),completed:recheck)
            if remaining>0 {
                idleWatch=watch
                idleNote=String(format:"空闲关机倒计时 %02d:%02d",remaining/60,remaining%60)
                powerFence?.publish(.countdown,idleNote,Date().addingTimeInterval(Double(remaining)))
                return
            }
            if let fence {
                let latest=try await api.describe()
                guard watch.lease.matches(latest),current(watch),localQuiet,
                      try await c.idleSnapshot()==snapshot,try receiptKeys()==watch.retired,
                      try await gpuQuiet(),try await c.idle(),localQuiet else{
                    idleWatch?.reset();idleNote="最终复查有变化，重新计时";return
                }
                syncIdleMinutes()
                watch.configure(idleMinutes)
                // Serialize the final decision with a concurrent +10 click, without
                // making that click look like new production to the idle monitor.
                #if !TESTING
                let mutex=try MaintenanceLock("idle-extra.lock")
                defer{withExtendedLifetime(mutex){}}
                #endif
                try syncExtra()
                let finalLeft=watch.window.sample(at:now(),completed:snapshot)
                if finalLeft>0 {
                    idleWatch=watch
                    idleNote=String(format:"空闲关机倒计时 %02d:%02d",finalLeft/60,finalLeft%60)
                    fence.publish(.countdown,idleNote,Date().addingTimeInterval(Double(finalLeft)))
                    return
                }
                try fence.willStop(latest)
            }
            // Detach before disconnect() cancels the watcher. Block new submissions until confirmed.
            idleWatch=nil;idleTask=nil;busy=true
            defer{busy=false}
            idleNote="已连续空闲 \(Int(watch.window.total/60)) 分钟，正在关机"
            let idleDuration=now()-(watch.window.since ?? now())
            let mark=times.marks.count
            times.marks.append(String(format:"连续空闲 %.1f 秒",idleDuration))
            do {
                try await shutdown(api,machine)
                idleNote=""
                if var job=Project.read().first(where:{$0.id==watch.project}) {
                    job.stages=([job.stages ?? ""]+Array(times.marks.dropFirst(mark))).joined(separator:"  ·  ")
                    job.status=job.status.replacingOccurrences(of:"已启用空闲检查",with:"已确认优云关机")
                    do {try job.save();jobs=Project.read()}
                    catch {idleNote="已关机，未能写入记录"}
                }
            }catch{
                idleNote="关机未确认，请核对优云"
                status="请核对优云实例是否已停机"
            }
        } catch {
            guard idleWatch?.id==watch.id else{return}
            idleWatch?.reset()
            let detail:String
            if let issue=error as? Issue {detail=String(issue.text.prefix(85))}
            else if error is DecodingError {detail="返回数据格式不兼容"}
            else {detail="错误码 "+String((error as NSError).code)}
            idleNote="未确认空闲 · "+stage+" · "+detail+" · 自动重查"
            receiptNote=""
            return
        }
    }
}

@MainActor extension Studio {
    var localQuiet:Bool {
        guard repairDepth==0,!busy,!directing,active==nil,pending==nil,preparingJob==nil,powerFence?.quiet() != false else{return false}
        #if !TESTING
        if FilmSnapshot.load()?.alive==true{return false}
        #endif
        return true
    }

    func gpuQuiet()async throws->Bool {
        #if TESTING
        let load=simulatedLoad
        #else
        let report=try await tunnel?.resourceReport()
        if report?.h3Busy==true {throw Issue("H3 模型下载或验证中，结束后重新计时")}
        let load=report?.gpu?.load
        #endif
        guard let load,(0...100).contains(load) else{throw Issue("GPU 状态未知，保留开机")}
        return load==0
    }

    func outstanding()throws->[Project] {
        let fm=FileManager.default
        if !fm.fileExists(atPath:Project.library.path) {return []}
        let roots=try fm.contentsOfDirectory(at:Project.library,includingPropertiesForKeys:nil)
        var result=[Project]()
        for root in roots where UUID(uuidString:root.lastPathComponent) != nil {
            let file=root.appendingPathComponent("project.json")
            guard fm.fileExists(atPath:file.path) else{continue}
            let job:Project
            do {
                guard let next=try IdleReceipt.pending(Data(contentsOf:file),bound:boundID) else{continue}
                job=next
            }catch{
                throw Issue("本机任务 "+String(root.lastPathComponent.prefix(8))+" 的回执记录无法核实，请到任务中心检查")
            }
            guard let id=job.receipt,job.folder.lastPathComponent==root.lastPathComponent,job.shots.indices.contains(job.cursor),
                  UUID(uuidString:id) != nil else{throw Issue("待核对任务记录异常")}
            result.append(job)
        }
        return result
    }
    private func receiptKeys()throws->Set<String> {Set(try outstanding().map(\.receiptKey))}

    // Previous-boot receipts are exempt only within this watch, never deleted or resubmitted.
    private func verifyReceipts(_ watch:IdleWatch,_ c:Client)async throws->Set<String>? {
        var prior=Set<String>()
        for var job in try outstanding() {
            let endpoint=powerFence==nil ? c.root.absoluteString:Studio.loop
            guard current(watch),localQuiet,job.address==endpoint,let id=job.receipt else{return nil}
            let original=try Data(contentsOf:job.file)
            let latest=try JSONDecoder().decode(Project.self,from:original)
            guard latest.receiptKey==job.receiptKey,latest.cloudID==boundID,latest.address==job.address,
                  !latest.completed,latest.confirmedFailure != id,latest.shots.indices.contains(latest.cursor) else{return nil}
            job=latest
            let history=try await c.get("history/"+id)
            guard current(watch),localQuiet else{return nil}
            let status=(history[id] as? Obj)?["status"] as? Obj
            if status?["status_str"] as? String=="error" {
                guard try Data(contentsOf:job.file)==original else{return nil}
                job.confirmedFailure=id;job.status="云端已确认失败 · 保留原任务供重试"
                try commitReceipt {
                    guard try Data(contentsOf:job.file)==original else{throw Issue("原任务已变化")}
                    try job.save()
                }
                jobs=Project.read();return nil
            }
            var output=try Client.output(history,id,png:job.png==true || job.drawingFrame)
            if output==nil,history.isEmpty,let token=job.videoToken {
                guard let session=tunnel else{return nil}
                output=try await session.locateVideo(token)
            }
            guard let file=output else {
                guard history.isEmpty,try job.beforeBoot(watch.lease) else{
                    receiptNote=job.prefix+" · 本次回执未核实，保持开机";return nil
                }
                prior.insert(job.receiptKey)
                continue
            }
            guard current(watch),localQuiet else{return nil}
            if let token=job.videoToken,Tunnel.owned(file,token:token)==nil{return nil}
            let board=job.drawingFrame
            let candidate=board && (job.stillSeeds?.count ?? 0)>1
            let target=candidate ? job.stillCandidate(job.stillDone ?? 0):board ? job.board(job.cursor):job.clip(job.cursor)
            let temp=job.folder.appendingPathComponent(".idle-"+UUID().uuidString).appendingPathExtension(target.pathExtension)
            defer{try? FileManager.default.removeItem(at:temp)}
            idleNote="正在找回 "+job.prefix+" · 下载校验中"
            try await Recovery.shared.retry(.download,"找回原回执文件",stop:{!current(watch) || !localQuiet}) {
                guard current(watch),localQuiet,try Data(contentsOf:job.file)==original else{throw CancellationError()}
                try await c.fetch(file,to:temp)
            }
            if job.workflowCalls?.last?.delivery != nil {
                let proof=(history[id] as? Obj)?["prompt"]
                let graph:Obj?
                if let row=proof as? [Any],row.count>2 {
                    guard row[1] as? String==id else{throw Issue("任务回执与工作流不一致")}
                    graph=row[2] as? Obj
                }else{graph=proof as? Obj}
                try await job.verifyDelivery(history:graph,file:temp)
            }
            if !board && job.png != true {try await job.validateClip(temp)}
            if !board {try job.guideRecipe?.checkResult(temp)}
            guard current(watch),localQuiet,try Data(contentsOf:job.file)==original else{return nil}
            try commitReceipt {
                guard try Data(contentsOf:job.file)==original else{throw Issue("原任务已变化")}
                if FileManager.default.fileExists(atPath:target.path) {
                    guard FileManager.default.contentsEqual(atPath:temp.path,andPath:target.path) else{
                        receiptNote=job.prefix+" · 本地已有不同片段，请人工核对";throw Issue("片段待人工核对")
                    }
                }else{try FileManager.default.moveItem(at:temp,to:target)}
                if candidate {
                    // 多候选只找回当前这一张；全部到齐才择优写入分镜图，否则留给下次继续提交下一张。
                    job.stillDone=(job.stillDone ?? 0)+1
                    if let seeds=job.stillSeeds,(job.stillDone ?? 0)>=seeds.count {
                        try job.pickStillCandidate(into:job.board(job.cursor));job.boardReady=true
                    }
                }
                else if board {job.boardReady=true}
                else {
                    job.cursor+=1;job.videoToken=nil;job.cleanupRequested=nil
                    if job.usesBoards {job.boardReady=nil;job.remoteImage=nil;job.stillSeeds=nil;job.stillDone=nil;job.stillReserve=nil}
                }
                job.receipt=nil;job.confirmedFailure=nil
                job.status="已找回并校验 · 等待继续或合成"
                try job.save()
            }
            jobs=Project.read()
            receiptNote=job.prefix+" · 已找回下载，未重新提交"
            return nil
        }
        if !prior.isEmpty {receiptNote="上次开机遗留 \(prior.count) 条，云端历史为空 · 保留记录，不重复提交"}
        else if receiptNote.contains("回执未核实") || receiptNote.contains("遗留"){receiptNote=""}
        return prior
    }
}
extension Project {
    var receiptKey:String {id.uuidString+"|"+String(cursor)+"|"+(receipt ?? "")}
    func beforeBoot(_ lease:Lease)throws->Bool {
        let stamp=try file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
        return lease.id==cloudID && lease.epoch>0 && (stamp?.timeIntervalSince1970 ?? .infinity)+120<Double(lease.epoch)
    }
}

// Beijing time. Billed intervals take precedence over locally observed runs.
struct CloudCosts {
    struct Bill:Codable {
        let id:String,through:Double,day:Double,amount:Double,rate:Double
    }
    struct Run:Codable {
        var epoch:Int,end:Double,rate:Double,idle:Double=0
    }
    var id="",day=0.0,stamp=0.0,running:Int?
    var runs=[Run]()
    var bill:Bill?
    var quietAt:Double?
    var lastHistory:Set<String>?
    var source=""
    static func midnight(_ t:Double)->Double {floor((t+28800)/86400)*86400-28800}
    static let folder=FilmSnapshot.file.deletingLastPathComponent()
    static func cache(_ id:String)->URL {folder.appendingPathComponent("usage-"+Data(id.utf8).map{String(format:"%02x",$0)}.joined()+".json")}
    mutating func observe(_ m:Machine,at t:Double,quiet:Set<String>?) {
        let start=Self.midnight(t)
        if id != m.id || day != start {
            self=Self();id=m.id;day=start
            #if !TESTING
            if let bytes=try? Data(contentsOf:Self.folder.appendingPathComponent("verified-billing.json")),
               let row=try? JSONDecoder().decode(Bill.self,from:bytes),row.id==id {bill=row}
            if let bytes=try? Data(contentsOf:Self.cache(id)),let saved=try? JSONDecoder().decode([Run].self,from:bytes) {
                runs=saved.filter{$0.end>day}
                if let index=runs.indices.last,Self.midnight(runs[index].end) != start {runs[index].idle=0}
            }
            #endif
        }
        stamp=t
        if running != m.epoch {quietAt=nil}
        if let previous=running,m.state=="Stopped",let i=runs.firstIndex(where:{$0.epoch==previous}),
           t>=runs[i].end,t-runs[i].end<=90 {
            runs[i].end=t
            #if !TESTING
            try? JSONEncoder().encode(runs).write(to:Self.cache(id),options:.atomic)
            #endif
        }
        running=nil
        guard m.state=="Running",m.epoch>0,Double(m.epoch)<=t,m.charge.lowercased()=="postpay",
              let rate=m.hourly ?? bill?.rate,rate>0,rate.isFinite else{quietAt=nil;source=m.state=="Stopped" ? "已关机":"未取得有效按量费率或开机时间";return}
        source=m.hourly==nil ? "按历史订单费率估算":"按优云实例费率估算"
        running=m.epoch
        var run=runs.first{$0.epoch==m.epoch} ?? Run(epoch:m.epoch,end:t,rate:rate)
        if let quiet,let last=quietAt,lastHistory==quiet,t>=last,t-last<=90 {run.idle+=t-last}
        quietAt=quiet==nil ? nil:t;lastHistory=quiet
        run.end=t;run.rate=rate
        runs.removeAll{$0.epoch==m.epoch};runs.append(run)
        #if !TESTING
        try? FileManager.default.createDirectory(at:Self.folder,withIntermediateDirectories:true)
        try? JSONEncoder().encode(runs).write(to:Self.cache(id),options:.atomic)
        #endif
    }
    func amounts(_ t:Double)->(session:Double?,today:Double,idle:Double) {
        let paid=bill.flatMap{$0.day==day ? $0:nil}
        var total=paid?.amount ?? 0,idle=0.0,current:Double?
        for run in runs {
            let live=running==run.epoch && t-stamp<=90 && t>=stamp
            let end=live ? min(day+86400,t):run.end
            if live {current=max(0,end-Double(run.epoch))*run.rate/3600}
            total+=max(0,end-max(Double(run.epoch),day,paid?.through ?? 0))*run.rate/3600
            idle+=run.idle*run.rate/3600
        }
        return (current,total,idle)
    }
}

// In-memory only. Replacing this value on a binding change also invalidates in-flight reads.
struct BalanceStatus {
    var value:CloudBalance?
    var stamp:Date?
    var failure:String?
    var request:UUID?
    var refreshing:Bool {request != nil}
    func stale(_ now:Double)->Bool {
        guard let stamp else{return false}
        let age=now-stamp.timeIntervalSince1970
        return failure != nil || age>100 || age < -5
    }
    func title(_ now:Double)->String {
        guard let value else {return refreshing ? "余额查询中":"余额 —"}
        return (stale(now) ? "上次":"")+value.label+" "+value.money
    }
}

@MainActor extension Studio {
    func refreshBalance(using api:CloudAPI?=nil)async {
        guard managed,!balance.refreshing,!Task.isCancelled else{return}
        let token=UUID()
        balance.request=token
        defer{if balance.request==token {balance.request=nil}}
        do {
            let current=try api ?? cloudAPI()
            let value=try await current.balance()
            guard !Task.isCancelled,balance.request==token else{return}
            balance=BalanceStatus(value:value,stamp:Date())
        }catch{
            guard !Task.isCancelled,balance.request==token else{return}
            balance.failure=(error as? Issue)?.text ?? "余额更新失败，请检查网络后重试。"
        }
    }
    func sampleCosts()async {
        guard managed,!boundID.isEmpty else{return}
        let instance=boundID
        // Reuse the existing account read. A billing error must never block power or GPU status.
        guard let api=try? cloudAPI() else {
            costs.quietAt=nil
            balance.failure="未能读取优云绑定，请检查云端连接。"
            return
        }
        async let billing:Void=refreshBalance(using:api)
        do {
            let m=try await api.describe()
            guard instance==boundID,managed else{return}
            var quiet:Set<String>?
            if m.state=="Running",ready,localQuiet,let c=client,let session=tunnel,
               let snapshot=try? await c.idleSnapshot(),
               let reading=try? await session.resourceReport(),reading.gpu?.load==0,
               localQuiet,ready,session===tunnel {quiet=snapshot}
            guard instance==boundID,managed,!Task.isCancelled else{return}
            costs.observe(m,at:Date().timeIntervalSince1970,quiet:quiet)
            if !busy,autoStop,lease?.matches(m) != true,let owned=managedLease(m,api.account) {
                recordBoot(owned,api.account)
            }
            if !busy {
                cloudInfo=m.label+(m.state=="Running" && lease?.matches(m) != true ? " · 未接管关机":"")
            }
        }catch{costs.quietAt=nil}
        await billing
    }
}

// Avoid decoding unrelated, evolving workflow fields while scanning historical jobs.
// Any potentially active receipt must still decode fully before we can proceed.
struct IdleReceipt:Decodable {
    let completed:Bool
    let cloudID:String?
    let receipt:String?
    let confirmedFailure:String?
    static func pending(_ data:Data,bound:String)throws->Project? {
        let decoder=JSONDecoder()
        let index=try decoder.decode(Self.self,from:data)
        guard !index.completed,index.cloudID==bound,let id=index.receipt,id != index.confirmedFailure else{return nil}
        return try decoder.decode(Project.self,from:data)
    }
}
