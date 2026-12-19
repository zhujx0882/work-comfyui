import Foundation
#if TESTING
private final class Fixture {
    var state="Stopped"
    let id="uhost-testing"
    var start=Int(Date().timeIntervalSince1970)-3600
    var stale:Int?
    var deadline=0,boots=0,stops=0
    var wrongID=false
    func api(_ host:PinnedHost)->CloudAPI {
        var api=CloudAPI(account:CloudAccount(id:id,project:"org-demo",publicKey:"fixture",privateKey:"fixture",binding:host.binding))
        api.mock={action,p in
            precondition(p["PrivateKey"]==nil)
            switch action {
            case .projects:return ["ProjectSet":[["ProjectId":"org-demo"]]]
            case .describe:
                precondition(p["UHostIds.0"]==self.id)
                let stamp=self.stale ?? self.start
                self.stale=nil
                let row:Obj=["UHostId":self.wrongID ? "uhost-other":self.id,"State":self.state,
                             "Region":"demo","Zone":"demo-01","CompShareImageName":"烟火ai",
                             "ChargeType":"Postpay","StartTime":stamp,"SchedulerStopTime":self.deadline,
                             "Password":Data("test".utf8).base64EncodedString()]
                return ["UHostSet":[row]]
            case .start:
                precondition(self.state=="Stopped")
                self.stale=self.start
                self.start=Int(Date().timeIntervalSince1970)+self.boots
                self.state="Running";self.boots+=1
            case .stop:
                precondition(self.state=="Running")
                self.state="Stopped";self.stops+=1
            }
            precondition(p["UHostId"]==self.id && p["Zone"]=="demo-01")
            return ["UHostId":self.id]
        }
        return api
    }
}
@MainActor func cloudTests(_ c:Client,_ host:PinnedHost)async throws {
    // Published example from https://docs.ucloud.cn/api/summary/public
    let fields=["Action":"DescribeUHostInstance","Limit":"10","PublicKey":"ucloudsomeone@example.com1296235120854146120","Region":"cn-bj2"]
    precondition(CloudAPI.signature(fields,secret:"46f09bb9fab4f12dfc160dae12273d5332b5debe")=="cba5cf5ec4d4233d206b1b54951e3787350a642f")
    let same=try PinnedHost("ssh -p 23 root@example.org",host.publicKey+" comment")
    let changed=try PinnedHost("ssh -p 24 root@example.org",host.publicKey)
    precondition(host.binding==same.binding && host.binding != changed.binding)
    precondition(!Client.idle([:]) && !Client.idle(["queue_running":[],"queue_pending":[1]]))
    let f=Fixture()
    var api=f.api(host)
    api.account.project=""
    try await api.resolveProject()
    precondition(api.account.project=="org-demo")
    f.wrongID=true
    do{_=try await api.describe();fatalError("binding mismatch")}catch{}
    f.wrongID=false
    let s=Studio()
    s.boundID=f.id;s.instanceID=f.id;s.testTransport=c;s.testAPI=api
    s.sshCommand="ssh -p 23 root@example.org";s.hostKey=host.publicKey
    s.shots=["an empty lake"];s.mode="文生视频"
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
    let prior=s.idleWatch?.id
    var second=Project(address:c.root.absoluteString,shots:["second"],width:864,mode:"文生视频")
    second.cloudID=f.id
    try await s.launch(second)
    precondition(s.idleWatch?.id != prior && f.boots==1 && f.stops==0)
    await advance(0,1740)
    await s.tickIdle(at:1799)
    precondition(f.stops==0)
    await s.tickIdle(at:1800)
    await s.tickIdle(at:1801)
    precondition(f.stops==1 && f.state=="Stopped")
    precondition(s.jobs.contains{$0.id==second.id && $0.completed && $0.status.contains("已确认优云关机") && $0.stages?.contains("1800.0")==true})
    f.state="Running";f.deadline=0;f.start-=3600
    try await s.cloudConnect(start:true)
    _=await s.finishPower(done)
    precondition(s.lease==nil && s.idleWatch==nil && f.stops==1 && f.deadline==0)
    f.state="Stopped"
    f.deadline=Int(Date().timeIntervalSince1970)+7200
    do {try await s.cloudConnect(start:true);fatalError("boot despite external timer")}catch{}
    precondition(f.boots==1 && f.stops==1 && f.state=="Stopped")
    f.deadline=0
    try await s.startForEditing()
    precondition(s.idleWatch?.window.seconds==3600)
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
    var batch=Project(address:c.root.absoluteString,shots:["lake","shore"],width:864,mode:"文生视频")
    batch.cloudID=cloud.id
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
    let after=try await c.get("counts")
    for key in ["posts","downloads"] {precondition((after[key] as! Int)-(before[key] as! Int)==2)}
    guard let completed=unattended.jobs.first(where:{$0.id==batch.id}) else{fatalError("missing batch")}
    precondition(completed.cursor==2 && completed.completed && completed.status.contains("已确认优云关机"))
    print("PASS: unattended background loop, 2 shots, 2 downloads, 1 boot, 1 stop, accelerated clock",completed.stages ?? "")
    print("PASS: official signature, pinned host, offline preview, managed boot → no platform timer → generation → download → warm reuse → 30 min idle → shutdown, short job, stale start, sleep gap, external boot, 60 min fallback, busy and pending queues beyond 60 min, late arrival during final check, offline guard, changed boot, changed deadline")
}
#endif
