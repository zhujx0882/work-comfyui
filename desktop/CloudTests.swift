import Foundation
#if TESTING
private final class Fixture {
    var state="Stopped"
    let id="uhost-testing"
    var start=Int(Date().timeIntervalSince1970)
    var deadline=0,boots=0,stops=0,timers=0
    var denyTimer=false
    var wrongID=false
    func api(_ host:PinnedHost)->CloudAPI {
        var api=CloudAPI(account:CloudAccount(id:id,project:"org-demo",publicKey:"fixture",privateKey:"fixture",binding:host.binding))
        api.mock={action,p in
            precondition(p["PrivateKey"]==nil)
            switch action {
            case .projects:return ["ProjectSet":[["ProjectId":"org-demo"]]]
            case .describe:
                precondition(p["UHostIds.0"]==self.id)
                let row:Obj=["UHostId":self.wrongID ? "uhost-other":self.id,"State":self.state,
                             "Region":"demo","Zone":"demo-01","CompShareImageName":"烟火ai",
                             "ChargeType":"Postpay","StartTime":self.start,"SchedulerStopTime":self.deadline,
                             "Password":Data("test".utf8).base64EncodedString()]
                return ["UHostSet":[row]]
            case .start:
                precondition(self.state=="Stopped")
                self.state="Running";self.boots+=1
            case .timer:
                if self.denyTimer{throw Issue("denied by fixture")}
                self.deadline=Int(p["SchedulerStopTime"]!)!;self.timers+=1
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
    try await s.launch(p)
    precondition(f.boots==1 && f.stops==1 && f.timers==1 && f.state=="Stopped")
    precondition(s.jobs.contains{$0.id==p.id && $0.completed && $0.status.contains("已确认优云关机")})
    f.state="Running";f.deadline=0;f.start+=1
    try await s.cloudConnect(start:true)
    _=await s.finishPower(p)
    precondition(s.lease==nil && f.stops==1 && f.timers==1)
    f.state="Stopped";f.start=Int(Date().timeIntervalSince1970)
    f.denyTimer=true
    do {try await s.cloudConnect(start:true);fatalError("timer failure")}catch{}
    precondition(f.stops==2 && f.state=="Stopped")
    f.denyTimer=false;f.deadline=f.start+720
    try await s.cloudConnect(start:true)
    precondition(s.lease?.deadline==f.start+720 && f.timers==1)
    _=try await c.get("hold")
    _=await s.finishPower(p)
    precondition(f.stops==2)
    _=try await c.get("free")
    f.start+=1
    _=await s.finishPower(p)
    precondition(f.stops==2)
    f.start-=1;f.deadline+=1
    _=await s.finishPower(p)
    precondition(f.stops==2)
    s.lease=Lease(id:f.id,epoch:f.start,deadline:f.start+60)
    do{try s.requireTime();fatalError("job too near scheduled stop")}catch{}
    print("PASS: official signature, pinned host, offline preview, managed boot → timer → generation → download → shutdown, external boot, rollback, busy queue, changed boot, changed deadline")
}
#endif
