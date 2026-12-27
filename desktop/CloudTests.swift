import Foundation
#if TESTING
private final class Fixture {
    var state="Stopped"
    let id="uhost-testing"
    var start=Int(Date().timeIntervalSince1970)-3600
    var stopped=0,release=0
    var fixtureTime:Int?
    var loseStartReply=false
    var stale:Int?
    var deadline=0,boots=0,stops=0
    var wrongID=false
    func api(_ host:PinnedHost)->CloudAPI {
        var api=CloudAPI(account:CloudAccount(id:id,project:"org-demo",publicKey:"fixture",privateKey:"fixture",binding:host.binding))
        api.mock={action,p in
            precondition(p["PrivateKey"]==nil)
            switch action {
            case .balance:
                precondition(p==["Action":"GetBalance"])
                return ["AccountInfo":["Amount":"92.00","AmountAvailable":"83.10"]]
            case .projects:return ["ProjectSet":[["ProjectId":"org-demo"]]]
            case .describe:
                precondition(p["UHostIds.0"]==self.id)
                let stamp=self.stale ?? self.start
                self.stale=nil
                let row:Obj=["UHostId":self.wrongID ? "uhost-other":self.id,"State":self.state,
                             "Region":"demo","Zone":"demo-01","CompShareImageName":"烟火ai",
                             "ChargeType":"Postpay","StartTime":stamp,"StopTime":self.stopped,"ReleaseTime":self.release,"SchedulerStopTime":self.deadline,
                             "Password":Data("test".utf8).base64EncodedString()]
                return ["UHostSet":[row]]
            case .start:
                precondition(self.state=="Stopped")
                self.stale=self.start
                self.start=(self.fixtureTime ?? Int(Date().timeIntervalSince1970))+self.boots
                self.state="Running";self.boots+=1
                if self.loseStartReply {throw URLError(.timedOut)}
            case .stop:
                precondition(self.state=="Running")
                self.state="Stopped";self.stopped=self.start+300;self.stops+=1
            }
            precondition(p["UHostId"]==self.id && p["Zone"]=="demo-01")
            return ["UHostId":self.id]
        }
        return api
    }
}
@MainActor private func maintenanceTests(_ host:PinnedHost)async throws {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:folder)}
    func gate()throws->MaintenanceLock {try MaintenanceLock("power.lock",folder:folder)}
    let now=Int(Date().timeIntervalSince1970)
    let f=Fixture(),api=f.api(host)
    f.fixtureTime=now
    f.start=now-500000
    let record=MaintenanceRecord(try await api.describe(),api.account)
    var tick=0,saved=record,events=0
    func make(_ sample:@escaping (Int)throws->Set<String>?) ->MaintenanceCycle {
        let c=MaintenanceCycle(api:api,record:saved,save:{saved=$0},acquire:gate,observe:{ _,_ in
            events+=1
            return try sample(tick)
        })
        c.wall={now+tick}
        c.clock={Double(tick)}
        c.wait={tick+=15}
        return c
    }
    func expectFailure(_ task:()async throws->String)async {
        do {_ = try await task();preconditionFailure("unexpected maintenance success")}catch{}
    }
    let c=make{_ in []}
    f.state="Running"
    _=try await c.run(allowStart:true)
    f.state="Starting"
    _=try await c.run(allowStart:true)
    f.state="Stopped"
    for bad in [0,now+1,f.start-1] {
        f.stopped=bad
        await expectFailure {try await c.run(allowStart:true)}
    }
    f.stopped=now-259199
    _=try await c.run(allowStart:true)
    f.stopped=now-259200
    _=try await c.run(allowStart:false)
    f.deadline=now+300
    await expectFailure {try await c.run(allowStart:true)}
    f.deadline=0
    f.release=now-1
    await expectFailure {try await c.run(allowStart:true)}
    f.release=now+3600*24*4
    do {
        let busy=try MaintenanceLock("power.lock",shared:true,folder:folder)
        await expectFailure {try await c.run(allowStart:true)}
        withExtendedLifetime(busy){}
    }
    precondition(f.boots==0 && f.stops==0 && events==0)
    print("PASS maintenance skips manual starts, transitions, ambiguous/short downtime, timers, local operation and resume-only mode")
    do {
        let initial=make{_ in []}
        _=try await initial.run(allowStart:true)
        precondition(tick==300 && f.stops==1 && f.boots==1 && saved.start==nil)
        _=try await initial.run(allowStart:true)
        precondition(f.boots==1)
    }
    tick=0
    f.start=now-500000;f.stopped=now-259201
    let reset=make{ t in
        if t==90 {return nil}
        if t==210 {throw Issue("network")}
        return t<315 ? []:["changed"]
    }
    _=try await reset.run(allowStart:true)
    precondition(tick==615 && f.stops==2 && f.boots==2)
    print("PASS maintenance 72h boundary, 300s uninterrupted idle, busy, failed observation and new history reset")
    f.start=now-500000;f.stopped=now-259210;tick=0
    var lastCheck=0
    let interrupted=make{t in
        if t==300 {lastCheck+=1;if lastCheck==2 {return nil}}
        if t>300 {f.start+=1}
        return []
    }
    await expectFailure {try await interrupted.run(allowStart:true)}
    precondition(f.stops==2 && lastCheck==2 && saved.start?.lease != nil)
    await expectFailure {try await make{_ in []}.run(allowStart:false)}
    precondition(f.stops==2 && f.boots==3)
    print("PASS maintenance refuses late arrivals and changed boot on recovery")
    saved=record;f.state="Stopped";f.start=now-500000;f.stopped=now-259210;tick=0
    let lost=make{_ in nil}
    await expectFailure {try await lost.run(allowStart:true)}
    precondition(tick==1200 && f.boots==4 && f.stops==2 && saved.start?.lease != nil)
    saved=try JSONDecoder().decode(MaintenanceRecord.self,from:JSONEncoder().encode(saved))
    let resumed=make{_ in []}
    _=try await resumed.run(allowStart:false)
    precondition(tick==1500 && f.boots==4 && f.stops==3 && saved.start==nil)
    print("PASS maintenance verifies saved lease and restarts idle observation without extra boot")
    f.start=now-500000;f.stopped=now-259210;tick=0;f.loseStartReply=true
    await expectFailure {try await make{_ in []}.run(allowStart:true)}
    precondition(f.state=="Running" && saved.start?.accepted==false)
    await expectFailure {try await make{_ in []}.run(allowStart:false)}
    f.state="Stopped";f.start=now-500000
    await expectFailure {try await make{_ in []}.run(allowStart:true)}
    precondition(f.boots==5 && f.stops==3)
    print("PASS maintenance unknown start receipt cannot trigger a duplicate start or take over an unverified boot")
}

@MainActor private func balanceTests(_ host:PinnedHost)async throws {
    let f=Fixture(),s=Studio()
    s.boundID=f.id;s.instanceID=f.id;s.projectID="org-demo"
    s.testAPI=f.api(host)
    s.status="制作中"
    let status=s.status
    await s.sampleCosts()
    let stamp=s.balance.stamp!.timeIntervalSince1970
    precondition(s.balance.title(stamp)=="可用余额 ¥83.10" && !s.balance.refreshing)
    precondition(s.balance.title(stamp+101)=="上次可用余额 ¥83.10")
    precondition(s.costs.id==f.id && f.boots==0 && f.stops==0 && s.status==status)
    let zero=try CloudBalance(obj(Data(#"{"AmountAvailable":0,"Amount":"86"}"#.utf8)))
    let negative=try CloudBalance(["Amount":"-12.345"])
    precondition(zero.available && zero.money=="¥0.00" && !negative.available && negative.money=="¥-12.35")
    for invalid:Obj in [[:],["Amount":true],["Amount":"1.2元"],["AmountAvailable":NSNull(),"Amount":"24.50"],["AccountInfo":["Amount":""]],["Amount":"NaN"]] {
        do {_=try CloudBalance(invalid);preconditionFailure("invalid balance")}catch{}
    }
    var failed=f.api(host)
    failed.mock={action,_ in
        if action == .balance {throw URLError(.timedOut)}
        return try await f.api(host).call(action,["UHostIds.0":f.id])
    }
    s.testAPI=failed
    await s.sampleCosts()
    precondition(s.balance.failure != nil && s.balance.title(stamp)=="上次可用余额 ¥83.10")
    precondition(s.status==status && !s.busy && s.cloudInfo.contains("已关机"))
    s.projectID="org-new"
    await s.refreshBalance()
    precondition(s.balance.title(stamp)=="余额 —" && s.balance.failure != nil && !s.balance.refreshing)
    s.projectID="org-demo"
    var slow=f.api(host)
    var count=0
    var resume:CheckedContinuation<Void,Never>?
    slow.mock={action,_ in
        precondition(action == .balance)
        count+=1
        await withCheckedContinuation {resume=$0}
        return ["Amount":"190.12"]
    }
    s.testAPI=slow
    let task=Task {await s.refreshBalance()}
    while resume==nil {await Task.yield()}
    precondition(s.balance.refreshing)
    await s.refreshBalance()
    precondition(count==1)
    s.instanceID="uhost-other"
    s.instanceID=f.id
    await s.refreshBalance(using:f.api(host))
    resume?.resume()
    await task.value
    precondition(s.balance.value?.money=="¥83.10" && s.balance.failure==nil && !s.balance.refreshing)
    precondition(f.boots==0 && f.stops==0)
    print("PASS account balance: amounts, no boot, stale and missing data, independent refresh, dedup and late reply")
}

@MainActor func cloudTests(_ c:Client,_ host:PinnedHost)async throws {
    try await balanceTests(host)
    try await maintenanceTests(host)
    // Published example from https://docs.ucloud.cn/api/summary/public
    let fields=["Action":"DescribeUHostInstance","Limit":"10","PublicKey":"ucloudsomeone@example.com1296235120854146120","Region":"cn-bj2"]
    precondition(CloudAPI.signature(fields,secret:"46f09bb9fab4f12dfc160dae12273d5332b5debe")=="cba5cf5ec4d4233d206b1b54951e3787350a642f")
    let same=try PinnedHost("ssh -p 23 root@example.org",host.publicKey+" comment")
    let changed=try PinnedHost("ssh -p 24 root@example.org",host.publicKey)
    precondition(host.binding==same.binding && host.binding != changed.binding)
    let domain="test.direct."+UUID().uuidString
    let settings=UserDefaults(suiteName:domain)!
    settings.set(22232,forKey:"directSSH."+host.binding)
    precondition(same.transportPort(settings)=="22232" && changed.transportPort(settings)=="24")
    settings.set(70000,forKey:"directSSH."+host.binding)
    precondition(host.transportPort(settings)=="23")
    settings.removePersistentDomain(forName:domain)
    precondition(!Client.idle([:]) && !Client.idle(["queue_running":[],"queue_pending":[1]]))
    let f=Fixture()
    var api=f.api(host)
    api.account.project=""
    try await api.resolveProject()
    precondition(api.account.project=="org-demo")
    f.wrongID=true
    do{_=try await api.describe();fatalError("binding mismatch")}catch{}
    f.wrongID=false
    var meter=CloudCosts()
    let stamp=1_797_700_000
    let m=try Machine(["UHostId":"cost","Region":"demo","Zone":"demo","State":"Running","ChargeType":"Postpay","StartTime":stamp,"InstancePrice":2.35,"CompShareImagePrice":0.02],expected:"cost")
    let costTime=Double(stamp)
    meter.bill=CloudCosts.Bill(id:"cost",through:costTime+1800,day:CloudCosts.midnight(costTime),amount:9,rate:2.37)
    meter.id="cost";meter.day=CloudCosts.midnight(costTime)
    meter.observe(m,at:costTime+3540,quiet:[])
    meter.observe(m,at:costTime+3600,quiet:[])
    let costs=meter.amounts(costTime+3600)
    precondition(abs((costs.session ?? 0)-2.37)<0.001 && abs(costs.today-10.185)<0.001 && abs(costs.idle-0.0395)<0.001)
    meter.observe(m,at:costTime+3800,quiet:[])
    meter.observe(m,at:costTime+3845,quiet:["new"])
    precondition(meter.amounts(costTime+3845).idle==costs.idle && meter.amounts(costTime+4000).session==nil)
    print("PASS boot and Beijing day estimates, paid boundary, idle gaps and task change")
    let s=Studio()
    precondition(s.idleMinutes==30)
    let firstOwner=UUID(),secondOwner=UUID(),hash=String(repeating:"b",count:64)
    let still=CloudCopy(name:"Still_123_00001_.png",digest:hash,size:145)
    let historical=CloudCopy(name:"Shot_42_00002_.mp4",digest:hash,size:145)
    var archive=CloudArchive(files:[still,historical])
    archive.owners[hash]=[firstOwner,secondOwner]
    precondition(!archive.eligible(historical,video:true,selected:[]))
    archive.local[hash]=URL(fileURLWithPath:"/tmp/fixture.png")
    precondition(!archive.eligible(still,video:false,selected:[firstOwner]))
    precondition(archive.eligible(still,video:false,selected:[firstOwner,secondOwner]))
    precondition(!archive.eligible(still,video:true,selected:[]))
    archive.pending.insert(firstOwner)
    precondition(!archive.eligible(still,video:false,selected:[firstOwner,secondOwner]))
    archive.owners.removeAll()
    precondition(!archive.eligible(still,video:false,selected:[firstOwner,secondOwner]))
    print("PASS archive shared images, pending projects, unassigned and missing local protection")
    let settingsID="test-idle-"+UUID().uuidString
    let defaults=UserDefaults(suiteName:settingsID)!
    defer{defaults.removePersistentDomain(forName:settingsID)}
    precondition(DownloadIdle.read(defaults)==30)
    precondition(VerifiedVideoCleanup.enabled(defaults))
    var clip=Project(address:"local",shots:["test"],width:1280,mode:"文生视频")
    let video=UUID()
    clip.videoToken=video
    precondition(clip.cleanupToken(defaults)==nil)
    clip.cleanupRequested=VerifiedVideoCleanup.enabled(defaults)
    let restoredClip=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(clip))
    precondition(restoredClip.cleanupToken(defaults)==video)
    defaults.set(false,forKey:VerifiedVideoCleanup.key)
    precondition(!VerifiedVideoCleanup.enabled(UserDefaults(suiteName:settingsID)!))
    precondition(restoredClip.cleanupToken(defaults)==nil)
    clip.cleanupRequested=VerifiedVideoCleanup.enabled(defaults)
    defaults.set(true,forKey:VerifiedVideoCleanup.key)
    precondition(clip.cleanupToken(defaults)==nil && restoredClip.cleanupToken(defaults)==video)
    defaults.removeObject(forKey:VerifiedVideoCleanup.key)
    precondition(VerifiedVideoCleanup.enabled(defaults))
    print("PASS cloud video cleanup default, saved opt-out, reset, legacy and resumed receipts")
    defaults.set(75,forKey:DownloadIdle.key)
    precondition(DownloadIdle.read(defaults)==75)
    defaults.set(0,forKey:DownloadIdle.key)
    precondition(DownloadIdle.read(defaults)==30)
    s.boundID=f.id;s.instanceID=f.id;s.testTransport=c;s.testAPI=api
    s.sshCommand="ssh -p 23 root@example.org";s.hostKey=host.publicKey
    s.secondsText="5";s.shots=["an empty lake"];s.mode="文生视频"
    try await s.prepare()
    precondition(s.pending?.cloudID==f.id && f.boots==0)
    precondition(s.pending?.address==Studio.loop)
    do {try await s.cloudConnect(start:false);fatalError("unexpected boot")}catch{}
    precondition(f.boots==0)
    var p=s.pending!
    p.address=c.root.absoluteString
    s.pending=nil
    try await s.launch(p)
    precondition(f.boots==1 && f.stops==0 && f.deadline==0 && f.state=="Running")
    let verifiedMachine=try await api.describe()
    let owned=OwnedBoot(lease:s.lease!,host:api.account.binding,project:api.account.project)
    precondition(owned.verified(verifiedMachine,api.account)==s.lease)
    let foreign=OwnedBoot(lease:s.lease!,host:"other",project:api.account.project)
    precondition(foreign.verified(verifiedMachine,api.account)==nil)
    let staleBoot=OwnedBoot(lease:Lease(id:f.id,epoch:f.start-1,deadline:0),host:api.account.binding,project:api.account.project)
    precondition(staleBoot.verified(verifiedMachine,api.account)==nil)
    print("PASS restore managed boot only for matching epoch, host and project")
    guard let done=s.jobs.first(where:{$0.id==p.id && $0.completed}) else{fatalError("no movie")}
    precondition(s.idleWatch != nil && !s.busy && s.active==nil)
    func advance(_ start:Int,_ end:Int)async {
        for t in stride(from:start,through:end,by:60){await s.tickIdle(at:Double(t))}
    }
    await advance(0,1740)
    await s.tickIdle(at:1799)
    precondition(f.stops==0)
    _=try await c.get("recent")
    await s.tickIdle(at:1800)
    precondition(s.idleWatch?.window.since==1800 && f.stops==0)
    _=try await c.get("hold")
    await s.tickIdle(at:1815)
    precondition(s.idleWatch?.window.since==nil)
    _=try await c.get("free")
    await s.tickIdle(at:1830)
    await s.tickIdle(at:1950)
    precondition(s.idleWatch?.window.since==1950)
    s.autoStop=false
    precondition(s.idleWatch==nil)
    s.autoStop=true
    _=await s.finishPower(p)
    precondition(s.idleWatch==nil)
    _=await s.finishPower(done)
    var unknown=Project(address:c.root.absoluteString,shots:["await"],width:864,mode:"文生视频")
    unknown.cloudID=f.id;unknown.receipt="dddddddd-dddd-dddd-dddd-dddddddddddd";try unknown.save()
    s.monitorAfterInterruption()
    precondition(s.idleWatch != nil && s.hasUnsettledOutput)
    await s.tickIdle(at:1960)
    precondition(s.idleWatch?.window.since==nil && f.stops==0)
    let trial=UUID()
    let fresh=await s.canAdvanceAfterHold(project:trial,related:[])
    precondition(!fresh)
    try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSince1970:Double(f.start-1000))],ofItemAtPath:unknown.file.path)
    await s.tickIdle(at:1975)
    precondition(s.idleWatch?.retired.count==1 && s.hasUnsettledOutput && s.idleWatch?.window.since==1975)
    let sameShot=await s.canAdvanceAfterHold(project:trial,related:[unknown.id])
    let separate=await s.canAdvanceAfterHold(project:trial,related:[])
    _=try await c.get("hold")
    let occupied=await s.canAdvanceAfterHold(project:trial,related:[])
    _=try await c.get("free")
    precondition(!sameShot && separate && !occupied && s.hasUnsettledOutput)
    print("PASS held capture checks previous boot, shot ownership, cloud queue and keeps old receipt")
    unknown.receipt="eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee";try unknown.save()
    await s.tickIdle(at:1990)
    precondition(!s.hasUnsettledOutput && s.idleWatch?.window.since==nil)
    unknown.receipt=UUID().uuidString;unknown.confirmedFailure=nil;try unknown.save()
    await s.tickIdle(at:2010)
    let found=Project.read().first{$0.id==unknown.id}
    precondition(found?.cursor==1 && found?.receipt==nil && FileManager.default.fileExists(atPath:unknown.clip(0).path))
    print("PASS retained previous boot, explicit failure, validated recovery without submission")
    s.monitorAfterInterruption()
    precondition(s.idleWatch != nil && !s.hasUnsettledOutput)
    print("PASS unresolved receipt blocks shutdown and explicit failure resumes idle monitoring")
    let prior=s.idleWatch?.id
    var second=Project(address:c.root.absoluteString,shots:["second"],width:864,mode:"文生视频")
    second.cloudID=f.id
    try await s.launch(second)
    precondition(s.idleWatch?.id != prior && f.boots==1 && f.stops==0)
    s.active=second
    await s.tickIdle(at:0)
    precondition(s.idleWatch?.window.since==nil && f.stops==0)
    s.active=nil
    s.simulatedLoad=90
    await s.tickIdle(at:0)
    precondition(s.idleWatch?.window.since==nil)
    s.simulatedLoad=nil
    await s.tickIdle(at:60)
    precondition(s.idleWatch?.window.since==nil && f.stops==0)
    s.simulatedLoad=0
    await advance(0,1740)
    await s.tickIdle(at:1799)
    precondition(f.stops==0)
    let origin=s.idleWatch?.window.since
    s.applyIdleMinutes(60)
    await s.tickIdle(at:1800)
    precondition(f.stops==0 && s.idleWatch?.window.since==origin && s.idleNote.contains("30:00"))
    s.applyIdleMinutes(0)
    s.applyIdleMinutes(1441)
    precondition(s.idleMinutes==60)
    s.applyIdleMinutes(15)
    await s.tickIdle(at:1800)
    await s.tickIdle(at:1801)
    s.applyIdleMinutes(30)
    precondition(f.stops==1 && f.state=="Stopped")
    precondition(s.jobs.contains{$0.id==second.id && $0.completed && $0.status.contains("已确认优云关机") && $0.stages?.contains("1800.0")==true})
    f.state="Running";f.deadline=0;f.start-=3600
    try await s.cloudConnect(start:true)
    _=await s.finishPower(done)
    precondition(s.lease==nil && s.idleWatch==nil && f.stops==1 && f.deadline==0)
    precondition(s.withdrawProduction("外部开机").contains("未接管关机"))
    precondition(s.idleWatch==nil && f.stops==1)
    f.state="Stopped"
    f.deadline=Int(Date().timeIntervalSince1970)+7200
    do {try await s.cloudConnect(start:true);fatalError("boot despite external timer")}catch{}
    precondition(f.boots==1 && f.stops==1 && f.state=="Stopped")
    f.deadline=0
    try await s.startForEditing()
    s.applyIdleMinutes(5)
    precondition(s.idleWatch?.window.seconds==3600)
    s.applyIdleMinutes(30)
    await advance(0,3540)
    _=try await c.get("hold")
    await advance(3600,7260)
    precondition(f.stops==1 && s.idleWatch?.window.since==nil)
    do {try await s.stopCloud();fatalError("manual shutdown while busy")}catch{}
    precondition(f.stops==1)
    _=try await c.get("free")
    await advance(7320,10860)
    precondition(f.stops==1)
    await s.tickIdle(at:10920)
    precondition(f.stops==2 && f.state=="Stopped")
    try await s.cloudConnect(start:true)
    let original=s.lease
    _=await s.finishPower(done)
    f.start+=1
    await advance(0,1800)
    precondition(f.stops==2 && s.lease==nil)
    s.lease=original
    f.start-=1;f.deadline=Int(Date().timeIntervalSince1970)+7200
    do{try await s.checkSubmission();fatalError("submission despite external timer")}catch{}
    _=await s.finishPower(done)
    await advance(0,1800)
    precondition(f.stops==2 && s.lease==nil)
    f.deadline=0;s.lease=original
    _=await s.finishPower(done)
    await advance(0,1740)
    _=try await c.get("pending")
    await advance(1800,5460)
    precondition(f.stops==2 && s.idleWatch?.window.since==nil)
    _=try await c.get("free")
    await advance(5520,7260)
    _=try await c.get("late")
    await s.tickIdle(at:7320)
    precondition(f.stops==2 && s.idleWatch?.window.since==nil)
    _=try await c.get("free")
    s.ready=false
    do {try await s.stopCloud();fatalError("offline shutdown")}catch{}
    precondition(f.stops==2)
    // Exercise the actual background loop including real local MP4 validation and composition.
    let unattended=Studio(), cloud=Fixture()
    unattended.boundID=cloud.id;unattended.instanceID=cloud.id
    unattended.testAPI=cloud.api(host);unattended.testTransport=c
    unattended.sshCommand=s.sshCommand;unattended.hostKey=s.hostKey
    var clock:TimeInterval=0
    unattended.testIdleClock={defer {clock+=15};return clock}
    var batch=Project(address:c.root.absoluteString,shots:["lake","shore"],width:864,mode:"视频模仿")
    batch.cloudID=cloud.id
    let oldBoards=try await c.get("imitation-counts")
    let before=try await c.get("counts")
    unattended.busy=true
    try await unattended.launch(batch)
    unattended.busy=false
    precondition(cloud.stops==0 && unattended.idleTask != nil)
    for _ in 0..<500 {
        if unattended.status=="已确认关机" {break}
        try await Task.sleep(for:.milliseconds(10))
    }
    precondition(cloud.boots==1 && cloud.deadline==0 && cloud.stops==1 && cloud.state=="Stopped")
    precondition(unattended.idleTask==nil && !unattended.busy && clock>=1815)
    let newBoards=try await c.get("imitation-counts")
    precondition((newBoards["uploads"] as! Int)==(oldBoards["uploads"] as! Int))
    for key in ["boards","videoFrames"] {precondition((newBoards[key] as! Int)-(oldBoards[key] as! Int)==2)}
    let after=try await c.get("counts")
    for key in ["posts","downloads"] {precondition((after[key] as! Int)-(before[key] as! Int)==2)}
    guard let completed=unattended.jobs.first(where:{$0.id==batch.id}) else{fatalError("missing batch")}
    precondition(completed.cursor==2 && completed.completed && completed.status.contains("已确认优云关机"))
    try await testWithdraw(unattended,cloud,c)
    try await testGuard(host,c)
    print("PASS: unattended imitation, 2 boards, 2 clips, 4 downloads, 1 boot, 1 stop, accelerated clock",completed.stages ?? "")
    print("PASS: official signature, pinned host, offline preview, managed boot → no platform timer → generation → download → warm reuse → 30 min idle → shutdown, short job, stale start, sleep gap, external boot, 60 min fallback, busy and pending queues beyond 60 min, late arrival during final check, offline guard, changed boot, changed deadline")
}

@MainActor private func testWithdraw(_ s:Studio,_ f:Fixture,_ c:Client)async throws {
    s.testIdleClock=nil
    try await s.startForEditing()
    let boot=f.boots,shutdowns=f.stops
    let original=s.idleWatch!.id
    func settle()async throws {
        for _ in 0..<100 where s.busy {try await Task.sleep(for:.milliseconds(2))}
        precondition(!s.busy)
    }
    s.perform(stage:"本地检查"){throw Issue("手动操作失败")}
    try await settle()
    precondition(s.idleWatch?.id==original)
    s.perform(stage:"分镜与拍摄",production:true){s.pause=true;throw CancellationError()}
    try await settle()
    precondition(s.idleWatch?.id==original && s.error.isEmpty)
    s.pause=false
    s.perform(stage:"全自动成片",production:true){throw Issue("分镜无法修复")}
    try await settle()
    precondition(s.error.contains("已撤下") && s.idleWatch?.withdrawn==true)
    s.applyIdleMinutes(75)
    precondition(s.idleWatch?.window.seconds==60)
    await s.tickIdle(at:0)
    s.simulatedLoad=90
    await s.tickIdle(at:60)
    precondition(f.stops==shutdowns && s.idleWatch?.window.since==nil)
    s.simulatedLoad=0
    _=try await c.get("hold")
    await s.tickIdle(at:75)
    precondition(s.idleWatch?.window.since==nil)
    _=try await c.get("free")
    s.busy=true
    await s.tickIdle(at:90)
    precondition(s.idleWatch?.window.since==nil)
    s.busy=false
    await s.tickIdle(at:105)
    await s.tickIdle(at:164)
    precondition(f.stops==shutdowns && s.idleWatch?.window.since==105)
    await s.tickIdle(at:165)
    precondition(f.stops==shutdowns+1 && f.boots==boot && s.idleWatch==nil && s.idleMinutes==75)
    precondition(!s.error.isEmpty && f.state=="Stopped")
    print("PASS withdrawal ignores manual pauses and unrelated alerts, waits for GPU, queue and local work, stops without acknowledgement, normal idle preference intact")
}

@MainActor private func testGuard(_ host:PinnedHost,_ c:Client)async throws {
    let f=Fixture(),s=Studio()
    f.state="Running"
    let api=f.api(host),m=try await api.describe()
    let target=MaintenanceRecord(m,api.account)
    let lease=try await GuardStore.confirm(m,api:api,target:target,host:host)
    precondition(lease.matches(m) && f.boots==0 && f.stops==0)
    var maintenance=target
    maintenance.start = .init(requested:1,previous:0,stop:0)
    do {_ = try await GuardStore.confirm(m,api:api,target:maintenance,host:host);fatalError("maintenance adopted")}catch is Issue{}
    f.start+=1
    do {_ = try await GuardStore.confirm(m,api:api,target:target,host:host);fatalError("changed boot adopted")}catch is Issue{}
    f.start-=1;f.deadline=Int(Date().timeIntervalSince1970)+600
    do {_ = try await GuardStore.confirm(m,api:api,target:target,host:host);fatalError("timer adopted")}catch is Issue{}
    f.deadline=0
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:directory)}
    func gate()throws->MaintenanceLock {try MaintenanceLock("production.lock",folder:directory)}
    var enabled=true,requests=0
    var events=[GuardNotice.Phase]()
    let fence=PowerFence(valid:{enabled},acquire:gate,willStop:{latest in
        precondition(lease.matches(latest) && f.stops==0 && (try? gate())==nil)
        requests+=1
    },publish:{phase,_,_ in events.append(phase)})
    s.powerFence=fence;s.testAPI=api;s.client=c;s.connectedHost=host.binding
    s.boundID=f.id;s.instanceID=f.id;s.lease=lease;s.ready=true;s.idleMinutes=1
    s.idleWatch=IdleWatch(project:nil,lease:lease,host:host.binding,adopted:true)
    var lock:MaintenanceLock?=try MaintenanceLock("production.lock",shared:true,folder:directory)
    precondition(lock != nil)
    await s.tickIdle(at:0)
    precondition(s.idleWatch?.window.since==nil && f.stops==0)
    lock=nil
    await s.tickIdle(at:15)
    precondition(events.last == .countdown && s.idleWatch?.window.since==15)
    let previousEpoch=s.idleWatch?.repairEpoch
    s.guardNotice=GuardNotice(id:f.id,phase:.countdown,detail:"",lease:lease,due:Date())
    let editor=UUID()
    try s.beginRepairInput(editor,folder:directory)
    try s.beginRepairInput(editor,folder:directory)
    precondition(s.repairDepth==1 && s.repairPowerNote?.contains("输入中")==true && (try? gate())==nil)
    await s.tickIdle(at:79)
    precondition(f.stops==0 && requests==0 && s.idleWatch?.window.since==nil)
    let inputEpoch=s.idleWatch?.repairEpoch
    try await s.duringAssetRepair(folder:directory) {
        precondition(s.repairDepth==2)
        s.endRepairInput(editor)
        s.endRepairInput(editor)
        precondition(s.repairDepth==1 && s.idleWatch?.repairEpoch==inputEpoch)
        precondition(s.repairPowerNote?.contains("暂停关机")==true && !s.localQuiet && (try? gate())==nil)
        await s.tickIdle(at:80)
        try await s.duringAssetRepair(folder:directory) {precondition(s.repairDepth==2)}
        precondition(s.repairDepth==1 && f.stops==0 && requests==0)
    }
    precondition(s.repairDepth==0 && s.idleWatch?.repairEpoch != previousEpoch && s.idleWatch?.window.since==nil)
    do {
        try await s.duringAssetRepair(folder:directory) {throw Issue("模拟修复失败")}
    } catch is Issue {}
    do {
        try await s.duringAssetRepair(folder:directory) {throw CancellationError()}
    } catch is CancellationError {}
    precondition(s.repairDepth==0 && (try? gate()) != nil && s.idleWatch?.window.since==nil)
    s.guardNotice=nil
    try s.beginRepairInput(editor,folder:directory)
    s.endRepairInput(editor)
    precondition(s.repairDepth==0 && s.repairInputs.isEmpty && (try? gate()) != nil)
    let untouched=s.idleWatch?.repairEpoch
    try s.repairEdited(editor,from:"",to:"",active:true,folder:directory)
    try s.repairEdited(editor,from:"",to:"默认值",active:false,folder:directory)
    precondition(s.repairDepth==0 && s.idleWatch?.repairEpoch==untouched && (try? gate()) != nil)
    try s.repairEdited(editor,from:"",to:"右",active:true,folder:directory,timeout:.milliseconds(5))
    try s.repairEdited(editor,from:"右",to:"右眉",active:true,folder:directory)
    try await Task.sleep(for:.milliseconds(30))
    precondition(s.repairDepth==1 && (try? gate())==nil)
    try s.repairEdited(editor,from:"右眉",to:"右眉缺角",active:true,folder:directory,timeout:.milliseconds(10))
    try await s.duringAssetRepair(folder:directory) {
        try await Task.sleep(for:.milliseconds(60))
        precondition(s.repairInputs.isEmpty && s.inputExpiry.isEmpty && s.repairDepth==1 && (try? gate())==nil)
    }
    precondition(s.repairDepth==0 && (try? gate()) != nil)
    print("PASS passive focus, real edits only, renewal, input expiry during active analysis and release")
    print("PASS DeepSeek repair shared hold, overlapping work, idle reset, error and cancellation release")
    enabled=false;await s.tickIdle(at:75)
    precondition(s.idleWatch?.window.since==nil && f.stops==0 && requests==0)
    enabled=true
    await s.tickIdle(at:90)
    await s.tickIdle(at:149)
    precondition(f.stops==0 && requests==0)
    await s.tickIdle(at:150)
    precondition(f.stops==1 && requests==1 && s.status=="已确认关机" && fence.held==nil)
    let now=Date()
    var note=GuardNotice(id:f.id,phase:.countdown,detail:"",due:now,stamp:now)
    precondition(note.title(at:now)=="关机前复查")
    note=GuardNotice(id:f.id,phase:.stopping,detail:"")
    precondition(note.title(at:Date())=="正在关机" && note.title(at:now.addingTimeInterval(130))=="关机待确认")
    note=GuardNotice(id:f.id,phase:.stopped,detail:"")
    precondition(note.title(at:Date())=="已关机" && note.title(at:now.addingTimeInterval(130)) != "已关机")
    let feed=FilmFeed()
    s.cloudInfo="运行中"
    let console=ConsoleBar(s:s,feed:feed)
    for (phase,expected) in [(GuardNotice.Phase.countdown,"关机前复查"),(.stopping,"正在关机"),(.uncertain,"关机待确认"),(.stopped,"已关机")] {
        let status=GuardNotice(id:f.id,phase:phase,detail:"",due:now)
        s.guardNotice=status
        feed.now=status.stamp.addingTimeInterval(1).timeIntervalSince1970
        precondition(console.powerTitle=="优云 · "+expected,console.powerTitle)
    }
    feed.now+=120
    precondition(console.powerTitle != "优云 · 已关机")
    print("PASS toolbar countdown, stopping, unconfirmed, confirmed shutdown and expired status")
    print("PASS independent idle service adoption, maintenance exclusion, production lock, opt out, stop confirmation and stale display")
}
#endif
