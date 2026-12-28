import SwiftUI
import AVFoundation
import ImageIO
@MainActor func testInlineQueue() async throws {
    let d=Director(),s=Studio(),line=d.productionLine
    let a=ArtItem(kind:"道具",name:"纸伞",detail:"一把红纸伞")
    let shots=(1...6).map{Reel(scene:"古街 · 第 \($0) 镜",prompt:"持伞走过",refs:[a.id])}
    d.book=Drama(parts:[Chapter(name:"第1集",shots:[]),Chapter(name:"第2集",shots:shots)],art:[a])
    d.episode=1;d.focus=3;d.step=2;d.currentRow=(1,3);s.busy=true
    let active=ProductionOrder(d.book,.video(SingleCapture(d.book,1,3)))
    let next=ProductionOrder(d.book,.video(SingleCapture(d.book,1,4)))
    let picture=ProductionOrder(d.book,.image(a))
    precondition((try? line.enqueue([active],d,s))==nil)
    d.focus=4
    if CommandLine.arguments.contains("--line-test") {
        try await snapshot("busy-shot440",1550,1100,DirectorView(d:d,s:s))
    }
    precondition((try? line.enqueue([picture],d,s,oneVersion:true))==nil)
    try line.enqueue([next],d,s,oneVersion:true)
    precondition(line.pending.first?.oneVersion==true && line.pending.first?.repairLimit==0)
    d.step=1
    if CommandLine.arguments.contains("--line-test") {
        try await snapshot("busy-art440",1550,1100,DirectorView(d:d,s:s))
    }
    precondition((try? line.enqueue([picture,next],d,s))==nil)
    try line.enqueue([picture],d,s)
    try await Task.sleep(for:.milliseconds(100))
    precondition(line.pending.map{$0.key}==[shots[4].id,a.id] && line.running==nil && d.currentRow?.1==3 && d.focus==4)
    line.paused=true
    for order in line.pending {line.cancel(order.id)}
    s.busy=false
    print("PASS busy 2-4 protects in-flight shot, accepts 2-5 and image, rejects duplicate group atomically")
    let other=Director(),host=Studio(),queue=other.productionLine
    other.book=Drama(parts:[Chapter(shots:[Reel(prompt:"甲")]),Chapter(shots:[Reel(prompt:"乙"),Reel(prompt:"丙")])],art:[a])
    other.currentRow=(0,0);host.busy=true;host.directing=true
    other.browse(1,1,whileWorking:other.queueing(host))
    precondition(other.episode==0 && other.viewedEpisode==1 && other.currentRow?.0==0 && other.focus==1)
    let later=ProductionOrder(other.book,.video(SingleCapture(other.book,1,1)))
    let first=ProductionOrder(other.book,.image(a))
    var ran=[UUID]()
    queue.simulate={item in
        precondition(queue.admits(item.id) && !queue.admits(nil))
        ran.append(item.key)
    }
    try queue.enqueue([first,later],other,host)
    other.book.art[0].detail="更新后的纸伞"
    try await Task.sleep(for:.milliseconds(70))
    precondition(ran.isEmpty && queue.pending.count==2)
    other.currentRow=nil;host.busy=false;host.directing=false
    for _ in 0..<80 where queue.hasOrders {try await Task.sleep(for:.milliseconds(50))}
    other.settleBrowsing()
    precondition(ran==[later.key] && other.episode==1 && !queue.paused && queue.admits(nil))
    precondition(queue.snapshot(other.book.id).count(.blocked)==1)
    print("PASS concurrent browsing preserves active episode, stale image skipped, unrelated shot dispatched once")
}
@MainActor func testProductionLine() async throws {
    try testIdleExtra()
    try testVaultStorage()
    try testTakeoverOptimizations()
    try await testGalleryShotsAndExport()
    try testPipelineUpgrade()
    try testEpisodeAudioAndCut()
    try await testDubSync()
    try await testLateDialogueStem()
    // 一键修复经 Studio.perform 调用时 busy 已为 true，不能再被 busy 守卫自拦。
    let guardDirector=Director(),guardStudio=Studio()
    guardStudio.busy=true
    let guardText=try await guardDirector.repairPendingConcerns(guardStudio)
    precondition(guardText=="当前没有待处理问题。")
    print("PASS bulk concern repair is not blocked by Studio.perform busy flag")
    let q=Director(),host=Studio()
    var dependent=Reel(prompt:"依赖上一镜",tail:true)
    dependent.autoTail=false
    let group=[Reel(prompt:"首镜"),dependent,Reel(prompt:"另一个场景")]
    q.book=Drama(parts:[Chapter(shots:group)])
    let meter=ProductionLine()
    meter.begin(q.book.id)
    meter.shots(q.book,[(0,0),(0,1),(0,2)])
    meter.mark(group[0].id,.active,"重拍")
    try meter.append(ProductionOrder(q.book,.video(SingleCapture(q.book,0,1))))
    let live=meter.snapshot(q.book.id)
    precondition(live.count(.active)==1 && live.count(.waiting)==2 && live.rows.count==3)
    meter.mark(group[0].id,.done)
    meter.mark(group[2].id,.blocked,"质检失败")
    meter.end()
    let finished=meter.snapshot(q.book.id)
    precondition(finished.count(.done)==1 && finished.count(.blocked)==1 && finished.count(.waiting)==1)
    precondition(meter.snapshot(UUID()).rows.isEmpty)
    print("PASS queue summary deduplication, repair, completion, blocking and project isolation")
    var ran=[Int]()
    q.productionLine.simulate={item in
        if case .video(let v)=item.target {
            ran.append(v.i)
            if v.i==0 {throw HeldCapture(reason:"首帧质检上限")}
        }
    }
    try q.productionLine.enqueue(group.indices.map{ProductionOrder(q.book,.video(SingleCapture(q.book,0,$0)))},q,host)
    for _ in 0..<50 {
        if q.productionLine.records.count>=3 {break}
        try await Task.sleep(for:.milliseconds(50))
    }
    precondition(ran==[0,2] && !q.productionLine.paused && q.productionLine.pending.isEmpty)
    let result=q.productionLine.snapshot(q.book.id)
    precondition(result.count(.blocked)==2 && result.count(.done)==1 && result.count(.active)==0)
    print("PASS held shot skips dependent tail and continues independent shot")
    do {
        let director=Director(),studio=Studio(),queue=director.productionLine
        director.book=Drama(parts:[Chapter(shots:[Reel(prompt:"试修甲"),Reel(prompt:"试修乙")])])
        let orders=(0...1).map{ProductionOrder(director.book,.video(SingleCapture(director.book,0,$0)))}
        var executions=[UUID]()
        queue.simulate={order in
            executions.append(order.key)
            if executions.count==1 {throw Issue.shot("单版试修未通过")}
        }
        try queue.enqueue([orders[0]],director,studio,oneVersion:true)
        for _ in 0..<60 where queue.records.isEmpty {try await Task.sleep(for:.milliseconds(50))}
        precondition(queue.pending.isEmpty && queue.running==nil && !queue.paused && executions==[orders[0].key])
        studio.error=""
        try queue.enqueue([orders[1]],director,studio,oneVersion:true)
        for _ in 0..<60 where queue.records.count<2 {try await Task.sleep(for:.milliseconds(50))}
        precondition(!queue.paused && executions==orders.map(\.key))
        print("PASS completed failed trial does not stall next explicit submission")
    }
    do {
        let report=Inspection(verdict:"fail",reason:"额外路人，道具重复，开口提前",correction:"",issues:["cast","prop","action"])
        let clip=Take(url:URL(fileURLWithPath:"/unused.mp4"),signature:"failed",inspection:report)
        let sample=Reel(prompt:"拉远至大全景",takes:[clip],choice:clip.id,status:"暂缓质检 · 单版试修未通过")
        let trial=Drama(parts:[Chapter(shots:[sample])])
        let order=ProductionOrder(trial,.video(SingleCapture(trial,0,0)))
        let row=TrialSelection.Row(order:order,position:"样片",reason:report.reason,count:0,unavailable:nil,unchangedFailure:true)
        precondition(row.guidance.contains("人数") && row.guidance.contains("件数") && row.guidance.contains("口型"))
        print("PASS trial shows wide cast, object count and speech alignment guidance together")
    }
    try await testInlineQueue()
    let driver=Director(),studio=Studio(),line=driver.productionLine
    let art=ArtItem(name:"纸伞"),shot=Reel(prompt:"撑伞")
    var demo=Drama(parts:[Chapter(shots:[shot])],art:[art])
    driver.book=demo
    let image=ProductionOrder(demo,.image(art)),video=ProductionOrder(demo,.video(SingleCapture(demo,0,0)))
    try line.append(image);try line.append(video)
    precondition((try? line.append(image))==nil)
    line.cancel(video.id);precondition(line.pending.count==1)
    try line.append(video)
    demo.art[0].detail="新版本"
    precondition((try? image.validate(demo))==nil)
    var seen=[UUID]()
    line.simulate={item in
        precondition(studio.busy)
        seen.append(item.key)
        try await Task.sleep(for:.milliseconds(20))
    }
    studio.busy=true;line.pump(driver,studio);line.pump(driver,studio)
    try await Task.sleep(for:.milliseconds(50))
    precondition(seen.isEmpty && line.pending.count==2)
    line.paused=true;studio.busy=false
    try await Task.sleep(for:.milliseconds(500))
    precondition(seen.isEmpty)
    line.paused=false;line.pump(driver,studio)
    for _ in 0..<60 {
        if line.records.count==2 {break}
        try await Task.sleep(for:.milliseconds(50))
    }
    precondition(seen==[art.id,shot.id] && line.pending.isEmpty && line.running==nil)
    print("PASS production queue busy wait, pause, dedup, cancel, stale asset and image/video FIFO")
    demo=driver.book;demo.portraitQuality = .one
    precondition((try? image.validate(demo))==nil)
    studio.pending=Project(address:"local",shots:["test"],width:1280,seconds:5,mode:"参考图视频")
    try line.append(video)
    line.pump(driver,studio)
    try await Task.sleep(for:.milliseconds(100))
    precondition(line.paused && line.pending.count==1 && seen.count==2)
    print("PASS pending confirmation prevents dispatch and changed image quality rejected")
    try await testPauseDuringReview()
}

// Run the real batch, save and Studio.perform paths. Pause while awaiting a
// review, before any cloud submission, with and without a prior QC rejection.
@MainActor private func testPauseDuringReview() async throws {
    let previous="暂缓质检 · 关键动作第 79 帧未通过 · 红缨未触及门钉。"
    for held in [true,false] {
        let d=Director(),s=Studio()
        var shot=Reel(prompt:"开场定格")
        if held {shot.status=previous}
        let next=Reel(prompt:"下一镜")
        var book=Drama(title:"暂停复检",boards:false,parts:[Chapter(shots:[shot,next])])
        book.automaticDispatch=false
        try d.open(book,new:true)
        var calls=0
        d.testBeforeMakeJob={ [unowned d] e,i in
            calls+=1
            precondition(e==0 && i==0)
            await Task.yield()
            if held {d.stop=true} else {s.pause=true}
            throw CancellationError()
        }
        s.perform(stage:"拍摄验证",production:true) {
            try await d.run(s,rows:[(0,0),(0,1)])
        }
        for _ in 0..<200 where s.busy {try await Task.sleep(for:.milliseconds(20))}
        let saved=try DramaDB.list(book.id).first!.parts[0].shots
        precondition(calls==1 && d.stop && !s.busy && !s.directing && s.error.isEmpty)
        precondition(s.status.contains("已暂停后续") && !s.status.contains("已撤下"))
        precondition(s.shotBatch?.problemIDs.isEmpty==true)
        precondition(saved[0].status==(held ? previous:ShotConcern.pausedReview))
        precondition(saved[1].status==next.status && saved.allSatisfy{$0.job==nil && $0.takes.isEmpty})
    }
    print("PASS pause during review preserves rejection, no error, withdrawal or next submission")
}
@MainActor func testWorkspace() async throws {
    try await testProductionLine()
    try await testAssetPreview()
    testTaskBoard()
    let aBook=Drama(title:"海岸",long:true,parts:[Chapter(name:"黎明")])
    let bBook=Drama(title:"海岸",parts:[Chapter(name:"重逢")],quick:true)
    let shelf=[aBook,bBook,Drama(title:"归航",parts:[Chapter()])]
    precondition(ShelfMode.results(shelf,nil," 海岸 ")==[aBook,bBook])
    precondition(ShelfMode.results(shelf,.long,"黎明")==[aBook])
    precondition(ShelfMode.results(shelf,.quick,"黎明").isEmpty)
    precondition(ShelfMode.results(shelf,nil,bBook.id.uuidString.lowercased())==[bBook])
    precondition(ShelfMode.results(shelf,.series,"")==[shelf[2]])
    var written=bBook,shotBook=shelf[2]
    shotBook.parts[0].shots=[Reel(prompt:"sea")]
    written.parts[0].script="开场"
    precondition(ShelfMode.prioritized([aBook,written,shotBook]).map(\.id)==[bBook.id,shelf[2].id,aBook.id])
    print("PASS shelf modes, chapter, duplicate names and ID search")
    let node="MiniMaxH3ImageToVideo"
    let field:Obj=["length":["INT",["min":4,"max":124,"step":4]] as [Any]]
    let schema=Catalog(nodes:[node:["input":["required":field]]])
    precondition(schema.frameCount(for:node,seconds:2)==52 && schema.frameCount(for:node,seconds:5)==124)
    precondition(schema.frameCount(for:"unknown",seconds:2)==124)
    var short=Drama(parts:[Chapter(shots:[Reel(prompt:"sea")])],quick:false)
    precondition(short.grade == .cinema && short.route(short.parts[0].shots[0]).contains(QwenStill.name))
    short.productionGrade = .normal
    precondition(short.boards && short.route(short.parts[0].shots[0]).contains(QwenStill.name))
    short.boards=false
    precondition(short.route(short.parts[0].shots[0])=="H3 文生视频")
    print("PASS production grades and explicit short frame capability")
    var job=Project(address:"http://localhost",shots:["sea"],width:1280,mode:"文生视频")
    let fixture=Models(base:"fixture",clip:"text",video:"video",audio:"audio",samplingOverride:8)
    job.recordWorkflow(fixture.graph("sea",1280,image:nil,seed:1))
    job.completed=true;job.cloudID="test";job.elapsedSeconds=120
    var next=job;next.id=UUID();next.elapsedSeconds=240
    precondition(short.estimate(0..<1,[job,next],"test",2).contains("¥0.10"))
    precondition(!short.estimate(0..<1,[job,next],"another",2).contains("¥"))
    let liveFrame=Catalog(nodes:[node:["input":["required":["length":["INT",["min":5,"max":3600,"step":17]] as [Any]]]]])
    precondition((1...5).allSatisfy{liveFrame.frameCount(for:node,seconds:$0)==124})
    print("PASS same-instance estimate and production H3 frame safety")
    next.workflowCalls?.removeAll()
    precondition(!short.estimate(0..<1,[job,next],"test",2).contains("¥"))
    let chained=Drama(parts:[Chapter(shots:[Reel(),Reel(tail:true),Reel(tail:true),Reel()])])
    precondition(chained.workload(0..<1,workers:2).sorted()==[1,3])
    var plan=Drama(parts:[Chapter(seconds:60)],dynamic:true)
    precondition(plan.workload(0..<1,workers:1)==[5])
    plan.productionGrade = .rough
    precondition(plan.workload(0..<1,workers:1)==[4])
    print("PASS duration planning, cap warning inputs and dependency chains")
    let standard=StudioLayout(CGSize(width:1360,height:860))
    precondition(standard.scale==1 && standard.deskHeight==465 && standard.coverHeight==132)
    for (w,h) in [(1100,690),(1360,860),(1440,900),(1920,1080),(2240,1260),(2560,1440),(3440,900),(3840,2160)] {
        let s=StudioLayout(CGSize(width:w,height:h))
        precondition(s.scale>=1 && s.scale<=1.55 && s.size.width>=1099 && s.size.height>=689)
        precondition(abs(s.size.width*s.scale-CGFloat(w))<0.001)
        if w==2240 {precondition(s.scale>1.30 && s.deskHeight*s.scale>700)}
    }
    print("PASS window layout range, Retina logical points and default sizes")
    precondition(StudioPage.allCases.map(\.id)==[6,0,1,4,3,2,7])
    precondition(Studio().tab==6)
    var b=Drama(style:"全剧",parts:[Chapter(shots:[Reel(scene:"1-1 A"),Reel(scene:"1-1 B"),Reel(scene:"1-2 C")]),Chapter(shots:[Reel(scene:"2-1 D",tail:true),Reel(scene:"2-1 E",tail:true),Reel(scene:"2-2 F")])])
    let file=URL(fileURLWithPath:#filePath)
    for e in b.parts.indices {
        for i in b.parts[e].shots.indices {
            let t=Take(url:file,signature:b.fingerprint(e,i))
            b.parts[e].shots[i].takes=[t];b.parts[e].shots[i].choice=t.id
        }
    }
    precondition(b.work(0..<2).isEmpty)
    let modern=Looks.presets.first{$0.0=="现代写实"}!.1
    let anime=Looks.presets.first{$0.0=="日系动画"}!.1
    let blank=Drama(parts:Drama.split("第1集 初遇\n第2集 重逢",long:false))
    precondition(blank.style==anime && blank.parts.count==2)
    var imported=blank
    imported.parts[1].shots=[Reel(prompt:"station")]
    precondition(imported.direction(1,0,forCapture:true).contains(anime))
    for kind in ["角色","场景","道具"] {
        precondition(imported.standardPrompt(ArtItem(kind:kind,name:"示例")).contains(anime))
    }
    for saved in ["",modern,"自定义风格"] {
        let previous=Drama(style:saved,parts:imported.parts)
        var restored=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(previous))
        restored.applyBatchDefaults()
        precondition(restored.style==saved && restored.fingerprint(1,0)==previous.fingerprint(1,0))
    }
    print("PASS anime default for imported scripts, asset and shot prompts, preserved old styles and signatures")
    var initial=try blank.choosingLook(.show,0,0,modern)
    precondition(initial.id==blank.id && initial.style==modern && initial.sceneSelection==nil)
    initial.parts[1].shots=[Reel(prompt:"station")]
    precondition(initial.direction(1,0).contains(modern))
    let changed=try initial.choosingLook(.show,0,0,"胶片")
    precondition(changed.id==initial.id && changed.look(changed.parts[1].shots[0])=="胶片")
    let edited=try b.choosingLook(.shot,0,2,modern)
    precondition(edited.id != b.id && edited.sceneSelection==nil && edited.work(0..<2).count==3 && b.work(0..<2).isEmpty)
    let again=try edited.choosingLook(.shot,0,2,modern)
    precondition(again==edited)
    var busyBook=blank
    busyBook.lookJob=UUID()
    precondition((try? busyBook.choosingLook(.show,0,0,modern))==nil)
    print("PASS one-click style inheritance, draft reuse, protected editions, linked shots and pending jobs")
    let p=b.lookPlan(.shot,0,2,"胶片")
    precondition(p.primary.count==1 && p.linked.count==2)
    let full=try b.edition(p,p.all)
    precondition(full.work(0..<2).map{$0.1}==[2,0,1])
    var solo=try b.edition(p,p.primary)
    precondition(solo.work(0..<2).map{$0.1}==[2])
    let t=Take(url:file,signature:solo.fingerprint(0,2))
    solo.parts[0].shots[2].takes.append(t)
    solo.parts[0].shots[2].choice=t.id
    precondition(solo.work(0..<2).isEmpty)
    solo.parts[1].shots[0].prompt="新提示词"
    precondition(!solo.fresh(1,0))
    var draft=b.lookPlan(.scene,0,0,"胶片").book
    draft=draft.lookPlan(.shot,0,1,"水彩").book
    draft=draft.lookPlan(.show,0,0,"电影").book
    precondition(draft.parts[0].shots.map{draft.look($0)}==["胶片","水彩","电影"])
    draft=draft.lookPlan(.shot,0,1,nil).book
    precondition(draft.look(draft.parts[0].shots[1])=="胶片")
    var duplicate=Drama(style:"电影",parts:[Chapter(shots:["栈桥","栈桥","市场","栈桥"].map{Reel(scene:$0)})])
    precondition(duplicate.lookPlan(.shot,0,1,"电影").all.isEmpty)
    duplicate=duplicate.lookPlan(.scene,0,0,"胶片").book
    duplicate.parts[0].shots[0].scene="改名"
    duplicate.parts[0].shots.swapAt(1,2)
    let reopened=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(duplicate))
    precondition(reopened.group(0,0)==[0,2] && reopened.group(0,3)==[3])
    let inherited=reopened.lookPlan(.scene,0,0,nil).book
    precondition(inherited.parts[0].shots.allSatisfy{inherited.look($0)=="电影"})
    print("PASS v4 same scene title, rename, move, reopen, clear and unchanged look")
    let suite="test.location."+UUID().uuidString
    let prefs=UserDefaults(suiteName:suite)!
    defer{prefs.removePersistentDomain(forName:suite)}
    let editor=Director()
    editor.book=b;editor.autosave?.cancel()
    editor.episode=1;editor.focus=2;editor.step=2
    editor.position?.store(prefs)
    let resumed=Director()
    resumed.book=b
    resumed.book.parts.swapAt(0,1)
    resumed.book.parts[0].shots.swapAt(0,2)
    resumed.restorePosition(prefs)
    precondition(resumed.episode==0 && resumed.focus==0 && resumed.step==2)
    resumed.book.parts[0].shots.removeAll()
    resumed.restorePosition(prefs)
    precondition(resumed.position?.shot==nil)
    resumed.autosave?.cancel()
    print("PASS reopen chapter and shot by ID after reorder and deletion")
    let actor=ArtItem(variants:["胶片":file],image:URL(fileURLWithPath:"/base"))
    draft.art=[actor];draft.multi=true;draft.parts[0].shots[0].refs=[actor.id]
    precondition(draft.pictures(draft.parts[0].shots[0]).first?.image==file)
    draft.parts[0].shots[1].job=UUID()
    precondition((try? draft.edition(p,p.primary))==nil)
    print("PASS v4 navigation / inheritance / variants / pending / cross-episode tail selection")
    guard let input=ProcessInfo.processInfo.environment["ZJ_V4_FIXTURE"] else{return}
    let old=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:input)))
    precondition(old.work(0..<old.parts.count).isEmpty)
    try DramaDB.save(old)
    let reloaded=try DramaDB.list(old.id).first
    precondition(reloaded==old)
    let out=URL(fileURLWithPath:"dist/v4",isDirectory:true)
    let movie=try await SeriesMix.export(old,0..<1,burn:true,root:out)
    print("PASS v3.6 round trip and export",movie.path)
    precondition(Tone.gains([20,125,125],[100,100,100])==[1,1,1])
    precondition(Tone.gains([160,125,80],[110,120,145]).allSatisfy{abs($0-1)<0.061})
    var graded=old
    graded.matchTone=true
    let alternate=try await SeriesMix.export(graded,0..<1,burn:false,root:out)
    let audio=try await AVURLAsset(url:alternate).loadTracks(withMediaType:.audio)
    precondition(!audio.isEmpty)
    print("PASS optional same scene tone export",alternate.path)
    let d=Director(),s=Studio()
    try d.open(old)
    d.step=2;d.focus=1
    for width in [1280,1360,1440,2240,2560]{
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:[1280:800,1360:860,1440:900,2240:1260,2560:1440][width]!),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        for name in ["desk","home","style","root","framing","activity"] {
            let ui:AnyView
            if name=="root" {s.tab=6;ui=AnyView(Root(s:s))}
            else if name=="activity" {
                let live=Studio()
                live.tab=1;live.busy=true
                var item=Project(address:"",shots:Array(repeating:"走进清晨的市场",count:24),width:1280,mode:"文生视频")
                item.creationGoal="风筝归航 · 第 1 集 · 逆风"
                item.cursor=6;item.receipt="TEST-ONLY"
                live.jobs=[job,item];live.active=item;live.status="云端执行中 · 第 7 镜 / 共 24 镜"
                ui=AnyView(Root(s:live,inspecting:true))
            }
            else if name=="framing" {
                let reel=old.parts[0].shots[1]
                ui=AnyView(FramingReview(r:reel,url:reel.media!.url,width:old.width))
            }
            else if name=="desk"{ui=AnyView(StudioViewport{EditDesk(d:d,s:s,e:0)})}
            else if name=="home"{ui=AnyView(ProjectShelf(d:d,s:s))}
            else{ui=AnyView(LookSheet(d:d,s:s,e:0,i:1,level:.shot,style:Looks.presets[1].1))}
            let view=NSHostingView(rootView:ui.frame(maxWidth:.infinity,maxHeight:.infinity).background(graphite).environment(\.colorScheme,.dark))
            window.contentView=view;view.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(340))
            if name=="activity" {
                precondition(view.bounds.width==CGFloat(width) && view.bounds.height==window.contentLayoutRect.height)
            }
            if let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) {
                view.cacheDisplay(in:view.bounds,to:rep)
                try rep.representation(using:.png,properties:[:])?.write(to:out.appendingPathComponent("\(name)-\(width).png"))
            }
            window.contentView=nil
        }
        window.close()
        print("PASS v4 hosting",width)
    }
}

private func testAssetPreview() async throws {
    let file=URL(fileURLWithPath:"Assets/Studio.png")
    let full=try await AssetOriginal.load(ExhibitAsset(url:file,label:"本地测试图"))
    let source=CGImageSourceCreateWithURL(file as CFURL,nil)!
    let dimensions=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as! [CFString:Any]
    precondition(full.width==dimensions[kCGImagePropertyPixelWidth] as? Int &&
                 full.height==dimensions[kCGImagePropertyPixelHeight] as? Int && full.width>440)
    let invalid=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
    let bad=ExhibitAsset(url:invalid,label:"缺图")
    let missing=try? await AssetOriginal.load(bad)
    precondition(missing==nil)
    try Data(repeating:0,count:32).write(to:invalid)
    defer{try? FileManager.default.removeItem(at:invalid)}
    let corrupt=try? await AssetOriginal.load(bad)
    precondition(corrupt==nil)
    for pixels in [CGSize(width:2048,height:3072),CGSize(width:1536,height:1024),CGSize(width:128,height:128)]{
        for scale:CGFloat in [1,2] {
            let v=AssetViewport(pixels:pixels,area:CGSize(width:960,height:640),displayScale:scale)
            let fit=v.size(v.fit)
            precondition(fit.width<=960.001 && fit.height<=640.001)
            precondition(v.size(1).width*scale==pixels.width && v.clamp(1)==1)
            let drag=CGSize(width:9999,height:-9999)
            precondition(v.bounded(drag,at:v.fit) == .zero)
            let atMax=v.bounded(drag,at:v.maximum)
            precondition(atMax.width==max(0,(v.size(v.maximum).width-960)/2))
            precondition(atMax.height == -max(0,(v.size(v.maximum).height-640)/2))
        }
    }
    print("PASS original asset resolution, missing and corrupt files, Retina fit, zoom and pan limits")
}

@MainActor private func testTaskBoard(){
    var saved=Project(address:"",shots:["开场","雨后追逐"],width:1280,mode:"参考图视频")
    saved.creationGoal="海边旅行";saved.cursor=1;saved.receipt="CLOUD-aBc"
    saved.status="第 2 镜已收到回执"
    var active=saved
    active.id=UUID()
    var done=Project(address:"",shots:["服装"],width:1280,mode:"文生图")
    done.png=true;done.cursor=1;done.completed=true
    var paused=Project(address:"",shots:["独木舟"],width:1280,mode:"文生视频")
    paused.created=saved.created.addingTimeInterval(-3600)
    let jobs=[paused,done,saved,active]
    let board=TaskBoard(jobs:jobs,active:active,preparing:active,film:nil,now:10)
    let request=TaskRemoval(board.all)
    precondition(request.keys.count==3 && !request.keys.contains(active.id.uuidString))
    let changedBoard=TaskBoard(jobs:jobs,active:active,preparing:saved,film:nil,now:10)
    let safe=request.eligible(in:changedBoard.all)
    precondition(safe==Set([paused.id.uuidString,done.id.uuidString]))
    let cleaned=TaskBoard(jobs:jobs,active:active,preparing:saved,film:nil,now:10,hidden:safe)
    precondition(cleaned.all.count==2 && cleaned.removed.count==2)
    let studio=Studio()
    studio.removedTasks=safe
    studio.preparingJob=paused
    precondition(studio.removedTasks==[done.id.uuidString] && saved.receipt=="CLOUD-aBc")
    print("PASS task trash, recheck after confirmation, restore on resume, checkpoints retained")
    precondition(board.all.map(\.id)==[active,saved,paused,done].map{$0.id.uuidString})
    precondition(board.all.map(\.phase)==[.running,.attention,.attention,.finished])
    precondition(board.all[1].badge=="待核对" && board.all[2].badge=="未完成")
    precondition(board.all[1].count.ready==1 && board.all[1].count.total==2)
    precondition(board.all.last?.preview==nil && board.all.last?.output?.available==false)
    let connecting=TaskBoard(jobs:[],active:nil,preparing:saved,film:nil,now:10)
    precondition(connecting.all.count==1 && connecting.all[0].phase == .running)
    precondition(TaskBoard(jobs:[],active:nil,preparing:nil,film:nil,now:10).all.isEmpty)
    let completedID=done.id.uuidString
    let after=Array(board.all.dropFirst())
    precondition(TaskBoard.focus(after,selected:nil,following:completedID)?.id==completedID)
    precondition(TaskBoard.focus(board.all,selected:nil,following:completedID)?.phase == .running)
    precondition(TaskBoard.focus(board.all,selected:completedID,following:nil)?.id==completedID)
    precondition(TaskBoard.focus(after,selected:active.id.uuidString,following:nil)?.id==saved.id.uuidString)
    precondition(TaskBoard.focus([],selected:completedID,following:completedID)==nil)
    print("PASS task selection follows completion, respects filters and manual choices")
    print("PASS task priority, live deduplication, preflight, receipt and missing output")
    precondition(board.results(medium:.video,query:" cloud-abc ").count==2)
    precondition(board.results(medium:.image,query:"服装").count==1)
    precondition(board.results(medium:.any,query:"雨后").count==2)
    precondition(board.results(medium:.video,query:"海边").count==2)
    precondition(board.results(medium:.image,query:"独木舟").isEmpty)
    precondition(board.results(medium:.any,query:paused.prefix.lowercased()).count==1)
    print("PASS task search by medium, title, shot, receipt and local id")
    func batch(_ now:Double,alive:Bool=true,done:Bool=false,warn:Bool=false)->TaskEntry {
        let film=FilmSnapshot(title:"后台样片",phase:"视频 1",power:"待核实",seconds:5,height:720,roles:1,total:1,
                              actors:1,boards:1,videos:done ? 1:0,preview:1,done:done,alive:alive,warn:warn,events:[],
                              stamp:50,started:10,checked:20,last:40)
        let rows=TaskBoard(jobs:jobs,active:nil,preparing:nil,film:film,now:now)
        return rows.results(medium:.batch,query:"样片")[0]
    }
    precondition(batch(55).phase == .running && batch(96).phase == .attention)
    precondition(batch(55,warn:true).phase == .attention)
    precondition(!batch(96).removable && !batch(55,warn:true).removable && batch(55,alive:false,done:true).removable)
    precondition(batch(55,alive:false).phase == .attention)
    precondition(batch(196,alive:false,done:true).phase == .finished)
    precondition(batch(55).id==batch(196,alive:false,done:true).id)
    print("PASS film monitor heartbeat expiry, warning, stopped, finished and identity")

    var clip=saved
    clip.directorKey="1";clip.completed=true;clip.receipt=nil;clip.creationGoal="新剧 · 第 1 集 · 镜头 1"
    var other=clip
    other.id=UUID();other.creationGoal="新剧 · 第 1 集 · 镜头 2"
    let first=Take(url:clip.finalURL,signature:"1",job:clip.id)
    let second=Take(url:other.finalURL,signature:"2",job:other.id)
    let book=Drama(title:"新剧",parts:[Chapter(shots:[Reel(takes:[first]),Reel(takes:[second])])])
    var edition=book
    edition.id=UUID();edition.title="副本"
    let completed=[clip,other].map{TaskEntry.job($0,live:false)}
    let groups=TaskSection.list(completed,library:[edition,book])
    precondition(groups.count==1 && groups.first?.items.count==2 && groups.first?.title=="新剧 · 第 1 集")
    precondition(TaskSection.list(completed,library:[]).count==2)
    edition.title=book.title
    precondition(TaskSection.list(completed,library:[edition,book]).count==2)
    clip.completed=false
    let unfinished=[TaskEntry.job(clip,live:true),.job(other,live:false)]
    precondition(TaskSection.list(unfinished,library:[book]).count==2)
    precondition(TaskSection.list([.job(clip,live:false),.job(other,live:false)],library:[book]).count==2)
    let sharedURL=URL(fileURLWithPath:"Assets/Studio.png")
    let a=ArtItem(name:"风筝",image:sharedURL)
    let shot=Reel(refs:[a.id],takes:[Take(url:sharedURL,signature:"",job:saved.id)])
    let series=Drama(title:"同名",parts:[Chapter(name:"第一集",shots:[shot]),Chapter(name:"第二集")],art:[a])
    let otherBook=Drama(title:"同名",long:true,parts:[Chapter(shots:[shot])])
    let original=Exhibit(id:saved.id.uuidString,title:"测试",date:Date(),source:"测试",goal:"",caption:"",assets:[])
    let entries=GalleryFolder.supplement([series,otherBook],entries:[original])
    let folders=GalleryFolder.build([series,otherBook],entries:entries)
    precondition(entries.count==2 && folders.count==2 && folders[0].id != folders[1].id)
    precondition(folders[0].children.first?.ids.count==2 && folders[0].children.last?.ids.isEmpty==true)
    precondition(folders[1].unit=="章" && folders[1].ids==folders[0].ids)
    print("PASS gallery work folders, shared files, distinct chapters and identical project names")
    print("PASS chapter grouping by take ID, reused versions, duplicate names and unresolved tasks")
}

// Host only the prompt views. Never activate the application, show a window,
// connect to a provider, or write a project during the local fixture check.
@MainActor private func snapshot<V:View>(_ name:String,_ w:CGFloat,_ h:CGFloat,_ content:V)async throws {
    _=NSApplication.shared
    let out=URL(fileURLWithPath:"dist/continuity-4.24",isDirectory:true)
    try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let rect=NSRect(x:0,y:0,width:w,height:h)
        let host=NSHostingView(rootView:content.padding(8).frame(width:w,height:h).background(graphite).environment(\.colorScheme,.dark))
        let window=NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        defer{window.contentView=nil;window.close()}
        window.contentView=host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(320))
        host.layoutSubtreeIfNeeded()
        precondition(!window.isVisible)
        guard let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw Issue("无法建立提示词视图")}
        host.cacheDisplay(in:host.bounds,to:rep)
        guard let data=rep.representation(using:.png,properties:[:]),data.count>2000 else{throw Issue("提示词视图为空")}
        try data.write(to:out.appendingPathComponent(name+".png"))
}

@MainActor func checkPromptViews(_ story:Drama,_ jobs:[Project])async throws {
    let r=story.parts[0].shots[0]
    let size=NSScreen.main?.visibleFrame.size ?? CGSize(width:1200,height:800)
    try await snapshot("prompt-detail",min(1240,size.width*0.9)+16,min(960,size.height*0.86)+16,
                       PromptDetail(book:story,e:0,i:0,source:.constant(r),draft:r))
    try await snapshot("prompt-compact",390,620,ShotPromptEditor(r:.constant(r),index:0))
    if let a=story.art.first(where:{$0.kind=="道具"}) {
        try await snapshot("prompt-asset",690,560,AssetPrompts(item:.constant(a),book:story,jobs:jobs))
    }
    print("PASS offscreen detail, compact, and asset prompt views")
}

@MainActor func testCloudMirror(_ client:Client)async throws {
    let queue=CloudWorkflow.jobs(try await client.get("queue"))
    let recent=CloudWorkflow.recent(try await client.get("history"))
    precondition(queue.map(\.id)==["current","waiting"] && recent.map(\.id)==["prior"])
    let names=try await client.workflowNames()
    precondition(names==["短剧/海风 1.json"])
    let file=try await client.readWorkflow(names[0])
    precondition(file.images.first?.value=="原图.png" && file.texts.first?.value=="海风 · 风筝\n微距")
    let remote=try await client.remoteInput("原图.png")
    let local=try Data(contentsOf:URL(fileURLWithPath:"Assets/Studio.png"))
    precondition(remote==local && !CloudWorkflow.isImage("../etc/test.png"))
    let models=Models(base:"base",clip:"clip",video:"video",audio:"audio")
    let text="街角·夜\n递出蓝伞，镜头慢推。📽️\n\"a\" e\u{301}"
    var p=Project(address:"",shots:[text],width:1280,mode:"参考图视频")
    p.remoteImage="a.png";p.remotePictures=["b.png"];p.picture="A";p.extraPictures=["B"]
    let g=models.graph(text,1280,image:"a.png",seed:21,ref:true,more:["b.png"])
    let swapped=models.graph(text,1280,image:"b.png",seed:21,ref:true,more:["a.png"])
    let changed=models.graph(String(text.dropLast()),1280,image:"a.png",seed:21,ref:true,more:["b.png"])
    func build(_ graph:Obj)throws->PromptDelivery? {try p.preparedRequest(graph,id:"match-id",boardImages:[],start:nil,end:nil).1}
    for bad in [swapped,changed] {
        do {_=try build(bad);fatalError("unexpected local input accepted")}catch is Issue{}
    }
    let proof=try build(g)!
    var anchored=g
    let target=URL(fileURLWithPath:"Assets/Studio.png")
    try EndGuide(file:target,index:0).apply(&anchored,remote:"start.png",frames:124,opening:true)
    try EndGuide(file:target,index:123).apply(&anchored,remote:"end.png",frames:124)
    let withGuides=PromptDelivery.read(anchored,video:true)!
    precondition(withGuides.pictures.suffix(2)==["86=start.png","88=end.png"])
    var rerouted=anchored["89"] as! Obj
    var guide=rerouted["inputs"] as! Obj
    guide["image"]=["86",0] as [Any];rerouted["inputs"]=guide;anchored["89"]=rerouted
    precondition(!withGuides.check(anchored))
    print("PASS H3 guide connections checked; wrong last-frame wire blocked")
    precondition(proof.originals==["A","B"] && !proof.check(swapped) && !proof.check(changed))
    p.recordWorkflow(g,delivery:proof)
    let row=CloudWorkflow.job([0,"match-id",g],phase:"运行中")!
    precondition(row.local([p])?.1==proof && queue.first?.local([p])==nil && row.images.map(\.value)==["a.png","b.png"])
    let absent=URL(fileURLWithPath:"/tmp/"+UUID().uuidString+".png")
    for bad in [swapped,changed,nil] {
        var copy=p
        do {try await copy.verifyDelivery(history:bad,file:absent);fatalError("unknown delivery accepted")}catch is Issue{}
        precondition(copy.workflowCalls?.last?.delivery?.state==(bad==nil ? .missing:.mismatch))
    }
    try await p.verifyDelivery(history:g,file:absent)
    precondition(p.workflowCalls?.last?.delivery?.state == .history)
    if ProcessInfo.processInfo.environment["ZJ_MIRROR_UI"]=="1" {
        var mock=Project(address:"",shots:["测试"],width:1280,mode:"文生图")
        var baseline=queue[0].input!
        baseline.originals=[target.path];baseline.taskID="current"
        mock.creationGoal="模拟核对 · 非优云实拍任务"
        mock.recordWorkflow([:],delivery:baseline)
        precondition(queue[0].local([mock]) != nil)
        try await snapshot("cloud-mirror",1210,870,MirrorBrowser(client:client,jobs:[mock]))
        print("PASS offscreen cloud mirror with live local fixture")
    }
    print("PASS read-only cloud workflow browser, live inputs, original image bytes, receipt isolation, altered prompts and swapped images rejected")
}
@MainActor private func testTakeoverOptimizations() throws {
    // 需检查归因分组：直接问题按原因归类，等待项单独成组。
    var a=Reel(scene:"预检"),b=Reel(scene:"引导帧"),c=Reel(scene:"等待")
    a.status="暂缓质检 · FLUX 定格预检 · 帧号、在场名单与构图不符。仅暂停本镜"
    b.status="暂缓质检 · 首帧已达质检重做上限（3 次） · 复核维持未通过 · 61/100"
    c.status="等待接镜 · 第 1 集第 2 镜通过后续拍"
    var chapter=Chapter();chapter.shots=[a,b,c]
    let concern=ShotConcern.collect(Drama(parts:[chapter]))
    precondition(concern.count==3)
    let groups=ShotConcern.grouped(concern)
    precondition(groups.count==3 && groups.last?.group == .waiting && groups.last?.rows.first?.id == c.id)
    precondition(ShotConcern.collect(Drama(parts:[chapter]),ids:[a.id])[0].group == .preflight)
    precondition(ShotConcern.groupHint(.preflight).contains("分镜文字") && ShotConcern.groupHint(.frame).contains("参考图"))
    // 问题待处理：4.50.1 硬闸门单独成组，并解析点名参考图用于定位资产。
    let spear=ArtItem(kind:"道具",name:"长枪"),armor=ArtItem(kind:"道具",name:"盔甲")
    var blocked=Reel(scene:"城门"),manual=Reel(scene:"窗台")
    blocked.status="暂缓质检 · 需先核查参考图资产（长枪、盔甲） · 同类缺陷连续 2 次，先核查对应参考图资产"
    manual.status="暂缓质检 · 首帧同类问题连续 2 次未通过（动作、构图），已暂停自动重绘，请先调整参考图、站位或拆分动作。"
    let inbox=ShotConcern.collect(Drama(parts:[Chapter(shots:[blocked,manual])],art:[spear,armor]))
    precondition(inbox.count==2)
    precondition(inbox.first{$0.id==blocked.id}?.group == .blockedAsset)
    precondition(inbox.first{$0.id==blocked.id}?.assets == [spear.id,armor.id])
    precondition(inbox.first{$0.id==blocked.id}?.action.contains("资产制作")==true)
    precondition(inbox.first{$0.id==manual.id}?.group == .blockedManual && inbox.first{$0.id==manual.id}?.assets.isEmpty==true)
    precondition(ShotConcern.groupHint(.blockedAsset).contains("定位") || ShotConcern.groupHint(.blockedAsset).contains("资产制作"))
    precondition(ShotConcern.grouped(inbox).first?.group == .blockedAsset)
    print("PASS concern attribution groups direct causes and keeps waiting items separate")
    var ready=ArtItem(kind:"道具",name:"可用枪");ready.image=URL(fileURLWithPath:"/tmp/ready.png")
    var lockedReady=ArtItem(kind:"道具",name:"已锁枪");lockedReady.image=URL(fileURLWithPath:"/tmp/locked.png");lockedReady.locked=true
    var pendingReady=ArtItem(kind:"道具",name:"待核对枪");pendingReady.image=URL(fileURLWithPath:"/tmp/pending.png");pendingReady.pendingImage=UUID()
    let voice=ArtItem(kind:"声线",name:"旁白")
    let lockBook=Drama(art:[ready,lockedReady,pendingReady,voice,spear])
    precondition(ShotConcern.lockableAssets([spear.id,lockedReady.id,pendingReady.id,voice.id,ready.id],lockBook).map(\.id)==[ready.id])
    let failedResult=PictureResult(verdict:"fail",reason:"画面多出第二支长枪；保持单支长枪居中",issues:["other"],identityScore:nil)
    precondition(failedResult.repairInstruction.contains("Reconstruct"))
    precondition(!failedResult.repairInstruction.contains("多出"))
    let monitorReason="【结构错误】实际为老式CRT监视器，屏幕仅显示风景画面，缺少设定要求的回放进度条、暂停/按停控件及裁切画面功能；机身旋钮与底部标签为乱码伪文字，非规范简体中文。"
    let monitorNote=RepairNote.instruction(monitorReason)
    do {
        let design="安全垫：【构造】片场安全垫；【基准状态】完整。"
        let note="实际更像捆扎纸箱，具有封箱折线；不是完整片场安全垫，缺少软质缓冲垫体。"
        let asset=ArtItem(kind:"道具",name:"安全垫",detail:design+note+"放置在桥侧。")
        precondition(asset.generationDesign.detail==design+"放置在桥侧。" && asset.detail.contains(note))
        let local=Reel(assetDetails:[asset.id:"纸箱是本镜剧情伪装"])
        precondition(local.forThisShot(asset.generationDesign).detail=="纸箱是本镜剧情伪装")
        let ordinary=ArtItem(kind:"道具",name:"纸盒",detail:"实际为木质。外形更像纸盒。")
        precondition(ordinary.generationDesign==ordinary)
        precondition(!Drama().propDrawing(asset,level:0,fix:nil).contains("纸箱"))
        print("PASS isolate rejected asset observations without altering shared design or explicit shot override")
    }
    precondition(monitorNote.contains("补齐") && monitorNote.contains("无字") && !monitorNote.contains("老式CRT") && !monitorNote.contains("实际为"))
    let frameReport=Inspection(verdict:"fail",reason:"沈绫右手举枪，应保持左手持枪，右手空着。构图完整",correction:"左手持枪，右手空",issues:["action"])
    let framePlan=QualityRepair(frameReport,attempt:1,steps:nil,board:true)
    precondition(framePlan?.qcReason==frameReport.reason)
    let guidance=framePlan?.guidance(Reel(prompt:"a"),cast:[],props:[],still:true) ?? ""
    precondition(guidance.contains("质检复核要求") && guidance.contains("左手持枪") && !guidance.contains("右手举枪"))
    var encoded=try JSONSerialization.jsonObject(with:try JSONEncoder().encode(framePlan!)) as! [String:Any]
    encoded.removeValue(forKey:"qcReason")
    let oldPlan=try JSONDecoder().decode(QualityRepair.self,from:try JSONSerialization.data(withJSONObject:encoded))
    precondition(oldPlan.qcReason==nil && oldPlan.defects==frameReport.defects)
    print("PASS pending concern inbox groups hard gates and maps named assets for locate buttons")
    // 未提交的标准图任务（如优云 226604）不应锁死资产：可解除并恢复改提示词/重新生成；已有回执的任务必须先去任务中心核对。
    var stuck=Project(address:"http://127.0.0.1:18189",shots:["道具 监视器"],width:1280,mode:"文生图")
    stuck.png=true;stuck.status="云端准备中断 · 请核对优云状态";stuck.cloudID="uhost-test";try stuck.save()
    var monitor=ArtItem(kind:"道具",name:"监视器",detail:"可回放、拖动进度条、按停、裁切画面")
    monitor.image=URL(fileURLWithPath:"/tmp/monitor.png");monitor.pendingImage=stuck.id
    precondition(monitor.unsubmittedStandardJob(Project.read())?.id==stuck.id)
    let stuckDirector=Director()
    stuckDirector.book=Drama(parts:[Chapter(shots:[Reel()])],art:[monitor])
    let labelBefore=stuckDirector.book.regenerationLabel(monitor)
    precondition(stuckDirector.book.regenerationLabel(monitor,jobs:[])=="核对并继续")
    precondition(stuckDirector.book.regenerationLabel(monitor,jobs:[stuck])==labelBefore)
    precondition(ShotConcern.lockableAssets([monitor.id],stuckDirector.book,jobs:[]).isEmpty)
    precondition(ShotConcern.lockableAssets([monitor.id],stuckDirector.book,jobs:[stuck]).map(\.id)==[monitor.id])
    let sections=ShotConcern.grouped(inbox)
    precondition(sections.map(\.group)==ShotConcern.Group.order.filter{group in inbox.contains{$0.group==group}})
    precondition(sections.allSatisfy{section in section.rows.map(\.id)==inbox.filter{$0.group==section.group}.map(\.id)})
    print("PASS issue panel preserves order and only offers release for known unsubmitted jobs")
    let clearMessage=try stuckDirector.discardUnsubmittedPending(monitor.id)
    precondition(clearMessage.contains("监视器") && stuckDirector.book.art[0].pendingImage==nil && labelBefore=="重新生成标准图")
    var receipted=stuck;receipted.id=UUID();receipted.receipt=UUID().uuidString;receipted.status="回执待核对 · 暂不补发";try receipted.save()
    stuckDirector.book.art[0].pendingImage=receipted.id
    precondition(stuckDirector.book.art[0].unsubmittedStandardJob(Project.read())==nil)
    do { _=try stuckDirector.discardUnsubmittedPending(stuckDirector.book.art[0].id);fatalError("receipted task cleared") } catch is Issue {}
    print("PASS unsubmitted standard task can be released to edit prompts and regenerate, receipted task stays guarded")
    // 修复方案格式无效：第一次回复无效时纠正一次再解析。
    let report=Inspection(verdict:"fail",reason:"铜铃多了一枚",correction:"仅一枚铜铃",issues:["prop"])
    let bad:Obj=["remedy":["tactic":"patch","still":"桌边空净"] as Obj]
    let good:Obj=["remedy":["tactic":"ownership","still":"桌边仅一枚铜铃，桌面空净","motion":""] as Obj]
    precondition(RemedyRetry.usable(bad,report:report,board:true)==nil)
    precondition(RemedyRetry.usable(good,report:report,board:true)?.tactic=="ownership")
    precondition(RemedyRetry.choices(report,board:true)==["ownership","blocking","manual"])
    precondition(RemedyRetry.diagnosis(bad,report:report,board:true).contains("tactic"))
    let tagged:Obj=["remedy":["tactic":"ownership","still":"@[铜铃] 一枚"] as Obj]
    precondition(RemedyRetry.usable(tagged,report:report,board:true)==nil)
    precondition(RemedyRetry.diagnosis(tagged,report:report,board:true).contains("still"))
    precondition(RemedyRetry.diagnosis(good,report:report,board:false).contains("motion"))
    precondition(ShotRemedy.tactics(report,board:true).contains("patch"))
    precondition(ShotRemedy.tactics(report,board:false).contains("patch")==false)
    let corrected=RemedyRetry.correctionInput(["阶段":"首帧","本镜":"x"])
    precondition(corrected["格式纠正"] != nil && corrected["本镜"] as? String=="x")
    var video=Inspection(verdict:"fail",reason:"动作跳变",correction:"稳定",issues:["action"])
    precondition(RemedyRetry.usable(["remedy":["tactic":"sequence","still":"起始","motion":""] as Obj],report:video,board:false)==nil)
    precondition(RemedyRetry.usable(["remedy":["tactic":"sequence","still":"起始","motion":"按顺序完成"] as Obj],report:video,board:false)?.tactic=="sequence")
    print("PASS invalid repair remedy is rejected for one strict retry with explicit correction")
    // 首帧/中间帧同类失败连续两次后熔断，不再消耗第三次。
    let first=ShotAudit(job:UUID(),stage:"首帧",round:0,method:"初次",passed:false,defects:["人物一致性"],reason:"61/100",change:"")
    let second=ShotAudit(job:UUID(),stage:"首帧",round:1,method:"镜头修复 1",passed:false,defects:["人物一致性","动作"],reason:"65/100",change:"换参考")
    let other=ShotAudit(job:UUID(),stage:"中间帧",round:2,method:"镜头修复 2",passed:false,defects:["人物一致性"],reason:"67/100",change:"换站位")
    precondition(!ShotAudit.boardStalled([first],stage:"首帧",report:report,attempts:2))
    precondition(!ShotAudit.boardStalled([first],stage:"首帧",report:Inspection(verdict:"fail",reason:"x",correction:"",issues:["prop"]),attempts:2))
    precondition(!ShotAudit.boardStalled([first,second],stage:"首帧",report:Inspection(verdict:"fail",reason:"x",correction:"",issues:["identity"]),attempts:1))
    precondition(ShotAudit.boardStalled([first,second],stage:"首帧",report:Inspection(verdict:"fail",reason:"x",correction:"",issues:["identity","action"]),attempts:2))
    precondition(!ShotAudit.boardStalled([first,second,other],stage:"中间帧",report:Inspection(verdict:"fail",reason:"x",correction:"",issues:["identity"]),attempts:2))
    print("PASS board repair circuit breaker stops after two consecutive same-cause failures")
    // 云端明确失败在任务中心标为明确失败，不再计入待核对回执。
    var failed=Project(address:"local",shots:["镜"],width:1280,mode:"参考图视频")
    failed.receipt="4012c0d8-6a4f-4e16-9d9c-708f3f6de1f2";failed.confirmedFailure=failed.receipt
    var pending=Project(address:"local",shots:["镜"],width:1280,mode:"参考图视频")
    pending.receipt="d4c9f32e-8c5f-4d7c-9f5f-2b3c4d5e6f70"
    let failureEntry=TaskEntry.job(failed,live:false),pendingEntry=TaskEntry.job(pending,live:false)
    precondition(failureEntry.badge=="明确失败" && !failureEntry.hasPendingReceipt && failureEntry.confirmedFailure)
    precondition(pendingEntry.badge=="待核对" && pendingEntry.hasPendingReceipt && !pendingEntry.confirmedFailure)
    precondition(!TaskRemoval([failureEntry]).description.contains("有云端回执") && TaskRemoval([pendingEntry]).description.contains("有云端回执"))
    print("PASS confirmed cloud failure leaves the pending-receipt bucket")
    // 双实例检测。
    let dups=SingleInstance.duplicates(current:200,others:[(100,"studio.zhijia.yun"),(200,"studio.zhijia.yun"),(300,"com.apple.finder"),(400,nil)])
    precondition(dups==[100] && SingleInstance.warning(duplicates:dups)?.contains("100")==true && SingleInstance.warning(duplicates:[]) == nil)
    print("PASS duplicate Zhijia instance detection keeps unrelated apps out")
}
@MainActor private func testSavedBoardReview()async throws {
    let center=Recovery.shared
    let enabled=center.enabled
    defer{center.enabled=enabled}
    center.enabled=true
    var calls=0
    let ok:Bool=try await center.retry(.review,"首帧质检") {
        calls+=1
        if calls<3 {throw InvalidWriting("写作服务返回空内容")}
        return true
    }
    precondition(ok && calls==3)
    let still=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {try? FileManager.default.removeItem(at:still)}
    try Data([1]).write(to:still)
    calls=0
    let defect=try await MotionFrameReview.inspect([still],index:99,validate:{}) { _ in
        calls+=1
        if calls<3 {throw InvalidWriting("写作服务返回空内容")}
        return Inspection(verdict:"fail",reason:"换手错误",correction:"")
    }
    precondition(calls==3 && !defect.approved && defect.reason=="换手错误")
    calls=0
    do {
        _=try await MotionFrameReview.inspect([still],index:99,validate:{}) { _ in
            calls+=1
            try Data([2]).write(to:still,options:.atomic)
            throw InvalidWriting("写作服务未返回有效选项")
        }
        preconditionFailure("修改过的图片不能继续复核")
    } catch let issue as Issue {
        precondition(calls==1 && issue.text.contains("参考图已更改"))
    }
    var schemaCalls=[Bool]()
    let preserved=try await MotionFrameReview.inspect([still],index:160,validate:{}) { repair in
        schemaCalls.append(repair)
        if !repair {return try FilmReport.primary(["reason":"门未开","verdict":"fail"])}
        return try FilmReport.primary(["reason":"门未开","verdict":"fail","correction":"打开门扇"])
    }
    precondition(schemaCalls==[false,true] && !preserved.approved && preserved.correction=="打开门扇")
    print("PASS motion frame recovery, schema repair, unchanged files and no retry of a verdict")
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:folder)}
    let pose=folder.appendingPathComponent("pose.png")
    try Data([3]).write(to:pose)
    let cast=[ArtItem(kind:"角色",name:"阿青"),ArtItem(kind:"造型",name:"阿青·短打")]
    let labels=MotionFrameReview.referenceNote(cast)
    precondition(labels.contains("图1 角色「阿青」") && labels.contains("图2 造型「阿青·短打」"))
    let scope=MotionFrameReview.Scope(folder:folder,fields:["shot","model",labels])
    var audits=0
    func audit(_ context:MotionFrameReview.Scope,_ expected:Inspection)async throws->Inspection {
        try await MotionFrameReview.inspect([still,pose],index:115,scope:context,validate:{}) { _ in
            audits+=1
            return expected
        }
    }
    let accepted=Inspection(verdict:"pass",reason:"身份与服饰一致",correction:"",issues:[],identityScore:95)
    var conflict=Inspection(verdict:"fail",reason:"脸部比例变化",correction:"",issues:["identity"],identityScore:78)
    let perfect=SecondReview(identity:20,action:20,props:20,continuity:20,image:20,minorOnly:true,usable:true,blockers:[],reason:"独立复核未见异常",addressed:["identity"])
    try conflict.reconcile(perfect)
    let cue=MotionFrameReview.rejection(conflict)
    precondition(!conflict.approved && cue.contains("100/100") && cue.contains("78/100") && cue.contains("脸部比例变化"))
    _=try await audit(scope,accepted)
    let same=try await audit(scope,conflict)
    precondition(same==accepted && audits==1)
    try Data([4]).write(to:pose,options:.atomic)
    let changed=try await audit(scope,conflict)
    precondition(!changed.approved && audits==2)
    _=try await audit(scope,accepted)
    precondition(audits==3)
    _=try await audit(.init(folder:folder,fields:["shot","other model",labels]),accepted)
    precondition(audits==4 && scope.key(115,["a","b"]) != scope.key(115,["b","a"]))
    var openingCalls=0
    func openingAudit(_ context:MotionFrameReview.Scope?)async throws->Inspection {
        try await MotionFrameReview.inspect([still,pose],index:0,scope:context,validate:{}) { _ in
            openingCalls+=1
            return accepted
        }
    }
    _=try await openingAudit(scope)
    _=try await openingAudit(scope)
    precondition(openingCalls==1)
    _=try await openingAudit(nil)
    _=try await openingAudit(nil)
    precondition(openingCalls==3)
    _=try await openingAudit(.init(folder:folder,fields:["shot","model",labels,"手腕位置改变"]))
    precondition(openingCalls==4)
    print("PASS unchanged opening reuses strict audit while comparison and corrected goal rerun")
    print("PASS motion audit strict reuse, ordered roles, changed pose and model, full score never overrides low identity")
    for (reason,count) in [("写作服务未返回有效选项",3),("模型返回的 JSON 对象无法解析",2)] {
        calls=0
        do {
            let _:Bool=try await center.retry(.review,"首帧质检") {
                calls+=1
                throw InvalidWriting(reason)
            }
            preconditionFailure("空回复不能判过")
        }catch is InvalidWriting {precondition(calls==count)}
    }
    calls=0
    do {
        let _:Bool=try await center.retry(.review,"首帧质检",stop:{calls>0}) {
            calls+=1
            throw InvalidWriting("写作服务返回空内容")
        }
        preconditionFailure("暂停不应继续请求")
    }catch is InvalidWriting {precondition(calls==1)}
    print("PASS empty visual replies have a bounded retry without relaxing review or ignoring stop")
    var assigned=Drama(parts:[Chapter(shots:[Reel(prompt:"指定首帧",end:144)])])
    let image=URL(fileURLWithPath:"Assets/Studio.png")
    for status in ["写作服务返回空内容","写作服务未返回有效选项","暂缓质检 · "+SavedBoardReview.assignedPending] {
        assigned.parts[0].shots[0].status=status
        assigned.parts[0].shots[0].firstFrame=image
        let concerns=ShotConcern.collect(assigned)
        precondition(concerns.count==1 && concerns[0].group == .paused && concerns[0].action.contains("无需重绘"))
        let retry=TrialSelection(assigned,concerns).rows.first!
        precondition(retry.unavailable==nil && retry.guidance.contains("指定首帧") && retry.route==nil)
        try retry.order.validate(assigned)
        assigned.parts[0].shots[0].firstFrame=image.appendingPathExtension("missing")
        precondition((try? retry.order.validate(assigned))==nil)
        precondition(TrialSelection(assigned,ShotConcern.collect(assigned)).rows.first?.unavailable?.contains("失效")==true)
    }
    assigned.parts[0].shots[0].status="写作服务返回空内容"
    assigned.parts[0].shots[0].firstFrame=nil
    precondition(ShotConcern.collect(assigned).isEmpty)
    assigned.parts[0].shots[0].firstFrame=image
    assigned.parts[0].shots[0].job=UUID()
    precondition(!SavedBoardReview.pendingAssignedFrame(assigned.parts[0].shots[0]))
    print("PASS assigned still review remains selectable without a job, rejects changed or missing files")
    var b=Drama(parts:[Chapter(shots:[Reel(prompt:"试验",end:144)])])
    var p=Project(address:"local",shots:["试验"],width:1280,mode:"参考图视频")
    defer{try? FileManager.default.removeItem(at:p.folder)}
    b.parts[0].shots[0].job=p.id
    b.parts[0].shots[0].status="暂缓处理 · 写作服务返回空内容"
    p.flowProject=b.id;p.directorKey=b.fingerprint(0,0)
    p.dispatchInfo=ShotDispatch(mode:p.mode,reason:"试验",draw:.opening,anchorPrior:false,target:nil)
    p.boardReady=true;p.stillSeeds=[1,2];p.videoSeed=1;p.stillDone=2
    let data=Data("original".utf8)
    p.stillReserve=StillReserve(cursor:0,winner:0,alternate:1,primaryHash:PictureReview.hashBytes(data),alternateHash:"reserve")
    p.workflowCalls=["a","b"].map{ key in
        var c=WorkflowCall(p,graph:[:])
        c.delivery=PromptDelivery(kind:"CLIPTextEncode",text:"试验",pictures:[],taskID:key,state:.history)
        return c
    }
    try p.save()
    try data.write(to:p.board(0))
    let row=TrialSelection(b,ShotConcern.collect(b)).rows.first!
    precondition(row.unavailable==nil && row.guidance.contains("续检"))
    try row.order.validate(b)
    precondition((try? SingleCapture(b,0,0).rows(b))==nil)
    try Data("changed".utf8).write(to:p.board(0))
    precondition((try? row.order.validate(b))==nil)
    try data.write(to:p.board(0))
    var pending=p;pending.videoToken=UUID()
    precondition(!pending.awaitingStillReview)
    pending=p;pending.workflowCalls?[1].delivery?.state = .sent
    precondition(!pending.awaitingStillReview)
    pending=p;pending.workflowCalls?[1].frames=144
    precondition(!pending.awaitingStillReview)
    pending=p;pending.receipt="live"
    try pending.save()
    precondition((try? row.order.validate(b))==nil && SavedBoardReview.read(b,0,0)==nil)
    print("PASS saved still resumes with verified image-only jobs and stops on changed images or receipts")
}

@MainActor private func testGalleryShotsAndExport() async throws {
    try await testSavedBoardReview()
    let fm=FileManager.default
    let folder=fm.temporaryDirectory.appendingPathComponent("gallery-shots-"+UUID().uuidString,isDirectory:true)
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer{try? fm.removeItem(at:folder)}
    let context=CIContext()
    func clip(_ name:String,_ color:CIColor)async throws->URL {
        let url=folder.appendingPathComponent(name+".mp4")
        let width=864,height=480
        let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:width,AVVideoHeightKey:height])
        let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height])
        writer.add(input);precondition(writer.startWriting());writer.startSession(atSourceTime:.zero)
        let image=CIImage(color:color)
        for n in 0..<48 {
            while !input.isReadyForMoreMediaData {try await Task.sleep(for:.milliseconds(2))}
            var raw:CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil,adaptor.pixelBufferPool!,&raw)
            context.render(image,to:raw!)
            precondition(adaptor.append(raw!,withPresentationTime:CMTime(value:Int64(n),timescale:24)))
        }
        input.markAsFinished();await writer.finishWriting()
        precondition(writer.status == .completed)
        return url
    }
    let red=try await clip("red",CIColor(red:1,green:0,blue:0))
    let blue=try await clip("blue",CIColor(red:0,green:0,blue:1))
    let takeA=Take(url:red,availableFrames:48,signature:"a")
    let takeB=Take(url:blue,availableFrames:48,signature:"b")
    let shot=Reel(prompt:"gallery",start:0,end:48,included:true,takes:[takeA,takeB],choice:takeA.id)
    var book=Drama(title:"作品/甲",width:864,parts:[Chapter(name:"第 1 集",shots:[shot]),Chapter(name:"第 2 集")])
    book.filterInk=false;book.matchTone=false;book.smartCut=false;book.alignSpeech=false;book.exportStems=false
    precondition(GalleryExport.episodeName(book,book.parts[0])=="作品-甲-第 1 集.mp4")
    precondition(GalleryExport.shotName(book,book.parts[0],0,1)=="作品-甲-第 1 集-第1镜-版本2.mp4")
    let d=Director()
    try d.open(book,new:true)
    try d.chooseGalleryTake(project:book.id,chapter:book.parts[0].id,shot:shot.id,take:takeB.id)
    precondition(d.book.parts[0].shots[0].choice==takeB.id)
    let persisted=try DramaDB.list(book.id)
    precondition(persisted.first?.parts[0].shots[0].choice==takeB.id)
    let exported=try await d.composeGalleryEpisode(project:book.id,chapter:book.parts[0].id,burn:false)
    precondition(d.book.exports.contains(exported) && d.book.exportChapters(exported).contains(book.parts[0].id))
    let span=try await AVURLAsset(url:exported).load(.duration).seconds
    precondition(abs(span-2)<0.1)
    let gen=AVAssetImageGenerator(asset:AVURLAsset(url:exported))
    gen.requestedTimeToleranceBefore = .zero;gen.requestedTimeToleranceAfter = .zero
    let frame=CIImage(cgImage:try await gen.image(at:CMTime(seconds:0.2,preferredTimescale:600)).image)
    var pixel=[UInt8](repeating:0,count:4)
    context.render(frame,toBitmap:&pixel,rowBytes:4,bounds:CGRect(x:frame.extent.midX,y:frame.extent.midY,width:1,height:1),format:.RGBA8,colorSpace:CGColorSpaceCreateDeviceRGB())
    precondition(pixel[0]<40 && pixel[2]>200,"composed episode did not use selected take: \(pixel)")
    var trimmed=d.book
    trimmed.parts[0].shots[0].start=12;trimmed.parts[0].shots[0].end=36
    let clipOut=folder.appendingPathComponent("clip.mp4")
    try await ShotClipExport.export(trimmed,0,0,to:clipOut)
    let clipSpan=try await AVURLAsset(url:clipOut).load(.duration).seconds
    precondition(abs(clipSpan-1)<0.1,"shot clip trim failed: \(clipSpan)")
    var other=Drama(title:"其他",width:864,parts:[Chapter(shots:[shot])])
    other.filterInk=false;other.matchTone=false;other.smartCut=false;other.alignSpeech=false;other.exportStems=false
    try DramaDB.save(other)
    d.library.append(other)
    try d.chooseGalleryTake(project:other.id,chapter:other.parts[0].id,shot:other.parts[0].shots[0].id,take:takeB.id)
    precondition(d.library.first{$0.id==other.id}?.parts[0].shots[0].choice==takeB.id)
    let reloaded=try DramaDB.list(other.id)
    precondition(reloaded.first?.parts[0].shots[0].choice==takeB.id)
    let otherExport=try await d.composeGalleryEpisode(project:other.id,chapter:other.parts[0].id,burn:false)
    precondition(d.library.first{$0.id==other.id}?.exports.contains(otherExport)==true)
    let savedOther=try DramaDB.list(other.id)
    precondition(savedOther.first?.exports.contains(otherExport)==true)
    print("PASS gallery episode selection persists, composition uses selected take, episode and shot clip export")
    // 作品库人工验收：选用并验收另一版本，写入工程（当前与库内项目都覆盖），撤销后恢复为待处理。
    let shotID=d.book.parts[0].shots[0].id,chapterID=d.book.parts[0].id
    try d.acceptGalleryTake(project:d.book.id,chapter:chapterID,shot:shotID,take:takeA.id,accept:true)
    precondition(d.book.parts[0].shots[0].choice==takeA.id && d.book.parts[0].shots[0].manuallyAccepted)
    let acceptedSaved=try DramaDB.list(d.book.id).first?.parts[0].shots[0].manualOK
    precondition(acceptedSaved==takeA.id)
    precondition(d.book.work(0..<1,repairing:true).isEmpty)
    try d.acceptGalleryTake(project:d.book.id,chapter:chapterID,shot:shotID,take:takeB.id,accept:false)
    precondition(d.book.parts[0].shots[0].manualOK==takeA.id)
    try d.acceptGalleryTake(project:d.book.id,chapter:chapterID,shot:shotID,take:takeA.id,accept:false)
    let revokedSaved=try DramaDB.list(d.book.id).first?.parts[0].shots[0].manualOK
    precondition(d.book.parts[0].shots[0].manualOK==nil && revokedSaved==nil)
    let target=d.galleryDecisions(red,project:d.book.id,chapter:chapterID)
    precondition(target.count==1 && target[0].take==takeA.id)
    var changed=d.book.parts[0].shots[0]
    changed.takes.append(Take(url:red,signature:"new"))
    precondition(!target[0].matches(changed))
    d.automated=true
    d.galleryWaiting=[target[0]]
    d.finishGalleryDecisions()
    precondition(d.galleryWaiting.count==1 && !d.book.parts[0].shots[0].manuallyAccepted)
    d.automated=false
    d.finishGalleryDecisions()
    precondition(d.galleryWaiting.isEmpty && d.book.parts[0].shots[0].manuallyAccepted)
    let undo=d.galleryDecisions(red,project:d.book.id,chapter:chapterID)[0]
    precondition(undo.revoke)
    try d.applyGalleryDecision(undo)
    precondition(!d.book.parts[0].shots[0].manuallyAccepted)
    print("PASS gallery preview exact version, delayed acceptance, stale guard and revoke")
    let otherShot=other.parts[0].shots[0].id
    try d.acceptGalleryTake(project:other.id,chapter:other.parts[0].id,shot:otherShot,take:takeB.id,accept:true)
    precondition(d.library.first{$0.id==other.id}?.parts[0].shots[0].manuallyAccepted==true)
    let otherSaved=try DramaDB.list(other.id).first?.parts[0].shots[0].manualOK
    precondition(otherSaved==takeB.id)
    var lost=d.library.first{$0.id==other.id}!
    lost.parts[0].shots[0].job=UUID();try DramaDB.save(lost)
    d.library[d.library.firstIndex{$0.id==other.id}!]=lost
    do {try d.acceptGalleryTake(project:other.id,chapter:other.parts[0].id,shot:otherShot,take:takeA.id,accept:true);preconditionFailure("有未核对任务时不应验收")}
    catch {precondition(error.localizedDescription.contains("未核对的任务"))}
    print("PASS gallery manual acceptance selects, persists and revokes per project, refuses shots with open jobs")
}

private func testVaultStorage() throws {
    let fm=FileManager.default
    let root=fm.temporaryDirectory.appendingPathComponent("vault-"+UUID().uuidString)
    defer{try? fm.removeItem(at:root);Vault.resetForTests(folder:fm.temporaryDirectory.appendingPathComponent("unused-vault"),legacy:{_ in nil})}
    var reads=[String]()
    let legacy=["writer":"sk-legacy","compshare/managed-instance":"{\"id\":\"m1\"}"]
    Vault.resetForTests(folder:root,legacy:{key in reads.append(key);return legacy[key]})
    precondition(Vault.get("writer")=="sk-legacy")
    precondition(Vault.get("writer")=="sk-legacy" && reads==["writer"])
    precondition(Vault.get("compshare/managed-instance")=="{\"id\":\"m1\"}" && reads==["writer","compshare/managed-instance"])
    let file=root.appendingPathComponent("secrets.json")
    precondition(fm.fileExists(atPath:file.path))
    let dirPerm=(try fm.attributesOfItem(atPath:root.path)[.posixPermissions] as? NSNumber)?.intValue
    let filePerm=(try fm.attributesOfItem(atPath:file.path)[.posixPermissions] as? NSNumber)?.intValue
    precondition(dirPerm==0o700 && filePerm==0o600)
    try Vault.put("writer","sk-new")
    precondition(Vault.get("writer")=="sk-new" && Vault.get("compshare/managed-instance")=="{\"id\":\"m1\"}" && reads.count==2)
    try Vault.put("writer","")
    precondition(Vault.get("writer")=="" && reads.count==2)
    var later=0
    Vault.resetForTests(folder:root,legacy:{_ in later+=1;return "sk-again"})
    precondition(Vault.get("writer")=="" && Vault.get("compshare/managed-instance")=="{\"id\":\"m1\"}" && later==0)
    let other=fm.temporaryDirectory.appendingPathComponent("vault-"+UUID().uuidString)
    defer{try? fm.removeItem(at:other)}
    Vault.resetForTests(folder:other,legacy:{_ in ""})
    precondition(Vault.get("writer")=="")
    try Vault.put("gateway/https://example.test","secret")
    precondition(Vault.get("gateway/https://example.test")=="secret")
    precondition(Vault.get("absent")=="")
    var calls=[String]()
    Vault.resetForTests(folder:other,legacy:{key in calls.append(key);return ["writer":"stale","gateway/https://example.test":"stale","absent":"stale"][key]})
    precondition(Vault.get("gateway/https://example.test")=="secret" && Vault.get("absent")=="" && Vault.get("writer")=="")
    precondition(calls.isEmpty)
    let third=fm.temporaryDirectory.appendingPathComponent("vault-"+UUID().uuidString)
    defer{try? fm.removeItem(at:third)}
    Vault.resetForTests(folder:third,legacy:{key in calls.append(key);return ["writer":"sk-old","gateway/https://example.test":"sk-gw"][key]})
    precondition(Vault.get("writer")=="sk-old")
    try Vault.put("writer","sk-newer")
    precondition(Vault.get("writer")=="sk-newer" && calls==["writer"])
    print("PASS local vault migrates keychain per item once, keeps 0600 permissions, and never prompts again")
}
private func testIdleExtra() throws {
    let now=Date()
    let lease=Lease(id:"test",epoch:123,deadline:0)
    var clock=IdleWindow(seconds:60)
    precondition(clock.sample(at:0,completed:[])==60)
    let info=GuardNotice(id:"test",phase:.countdown,detail:"",lease:lease,due:now.addingTimeInterval(60),windowID:clock.token,extended:0,stamp:now)
    let one=try IdleExtra.next(info,previous:nil,now:now)
    let two=try IdleExtra.next(info,previous:one,now:now)
    let refreshed=info.adjusted(two).adjusted(two)
    precondition(refreshed.extended==20 && refreshed.due==now.addingTimeInterval(1260))
    let three=try IdleExtra.next(refreshed,previous:two,now:now)
    precondition(three.minutes==30 && !three.applies(Lease(id:"test",epoch:456,deadline:0),clock.token))
    clock.extra=two.minutes
    precondition(clock.sample(at:60,completed:[])==1200 && clock.seconds==60)
    for t in stride(from:120,through:1260,by:60) {
        precondition(clock.sample(at:Double(t),completed:[])==1260-t)
    }
    precondition(clock.sample(at:1261,completed:["new"])==60 && clock.extra==0 && !two.applies(lease,clock.token))
    clock.extra=10
    precondition(clock.sample(at:1262,completed:nil)==60 && clock.extra==0)
    precondition((try? IdleExtra.next(info,previous:nil,now:now.addingTimeInterval(61)))==nil)
    precondition((try? IdleExtra.next(info,previous:two,now:now.addingTimeInterval(91)))==nil)
    print("PASS idle +10 twice, refresh, boot isolation, expiry, task reset and stale notice")
}

private func testPipelineUpgrade() throws {
    // 阶段 0：只读流程体检按根因分组，统计缺陷和回执，不输出原始剧本或质检文本。
    let pass=Inspection(verdict:"pass",reason:"",correction:"",identityScore:96)
    let take=Take(url:URL(fileURLWithPath:#filePath),signature:"s",inspection:pass)
    var good=Reel(prompt:"A",end:120,takes:[take],choice:take.id)
    good.status="已下载"
    var bad=Reel(prompt:"B",end:120)
    bad.status="暂缓质检 · 首帧未通过 · 素材不足"
    bad.repairAudit=[ShotAudit(job:UUID(),stage:"首帧",round:0,method:"初次",passed:false,defects:["道具"],reason:"r",change:"")]
    var chapter=Chapter(name:"第1集");chapter.shots=[good,bad]
    var auditBook=Drama(title:"体检样本",parts:[chapter])
    auditBook.parts[0].shots[0].takes[0].signature=auditBook.fingerprint(0,0)
    var pending=Project(address:"local",shots:["x"],width:1280,mode:"参考图视频")
    pending.receipt="abc";pending.creationGoal="体检样本 · 第1集 · 镜头 2"
    var failed=Project(address:"local",shots:["x"],width:1280,mode:"参考图视频")
    failed.receipt="def";failed.confirmedFailure="def";failed.creationGoal="体检样本 · 第1集 · 镜头 1"
    var other=pending;other.flowProject=UUID()
    let audit=PipelineAudit.report(auditBook,jobs:[pending,failed,other])
    precondition(audit.included==2 && audit.accepted==1 && audit.rootCauses==1 && audit.waiting==0)
    precondition(audit.pendingReceipts==1 && audit.confirmedFailures==1 && audit.unfinishedJobs==2)
    precondition(audit.defectTotals.first?.0=="道具" && audit.defectTotals.first?.1==1)
    precondition(audit.text.contains("流程体检") && !audit.text.contains("素材不足"))
    print("PASS pipeline audit summarizes acceptance, causes, receipts and budget without raw prompt text")

    // 阶段 1：可拍性预检自动拆分复杂动作镜，并提供结构化定格草案。
    let actor=ArtItem(kind:"角色",name:"甲")
    let planShot=Reel(prompt:"Wide shot.\n[0%] 甲 raises sword. [30%] 甲 turns and blocks. [60%] 甲 thrusts and pushes. [85%] Both stand still.",end:288,refs:[actor.id])
    var planBook=Drama(parts:[Chapter(name:"第1集",shots:[planShot])],art:[actor])
    let feasibility=ShotPlanning.review(planBook,0,0)
    precondition(feasibility.risks.contains{$0.code=="multi_action"} && feasibility.splitFrame != nil)
    let notes=ShotPlanning.applyGate(&planBook,0)
    precondition(notes.count==1 && planBook.parts[0].shots.count==2)
    precondition(planBook.parts[0].shots[0].id != planBook.parts[0].shots[1].id)
    precondition(planBook.parts[0].shots[0].end + planBook.parts[0].shots[1].end == 288 && planBook.parts[0].shots[1].tail)
    precondition(planBook.parts[0].shots[0].caption.isEmpty && planBook.parts[0].shots[1].caption.isEmpty)
    let microBook=Drama(parts:[Chapter(shots:[Reel(prompt:"Close shot. 食指落在画像眉毛上，不要碰真人",end:120)])])
    precondition(ShotPlanning.review(microBook,0,0).risks.contains{$0.code=="micro_gesture"})
    let staging=ShotPlanning.stagingPlan(Drama(parts:[Chapter(shots:[Reel(prompt:"[0%] 甲 walks.",end:96,refs:[actor.id])])],art:[actor]),0,0)
    precondition(staging.contains("本地定格草案") && staging.contains("甲") && staging.contains("动作分段"))
    print("PASS planning gate splits complex action shots and supplies structured staging hints")

    // 阶段 2：同类失败两次后先查系统生成的参考图资产；首次失败按主缺陷选择未尝试策略。
    let asset=ArtItem(kind:"角色",name:"甲",standardJob:UUID())
    var reviewShot=Reel(prompt:"甲站在门口",end:120,refs:[asset.id])
    let identityReport=Inspection(verdict:"fail",reason:"换脸",correction:"保持脸型",issues:["identity"])
    reviewShot.repairAudit=[
        ShotAudit(job:UUID(),stage:"首帧",round:0,method:"初次",passed:false,defects:["人物一致性"],reason:"a",change:""),
        ShotAudit(job:UUID(),stage:"首帧",round:1,method:"人物身份 1",passed:false,defects:["人物一致性"],reason:"b",change:"")
    ]
    let ladderBook=Drama(parts:[Chapter(shots:[reviewShot])],art:[asset])
    let suspects=RepairLadder.suspectAssets(ladderBook,0,0,defects:identityReport.defects)
    precondition(RepairLadder.suspectAssets(ladderBook,0,0,defects:identityReport.defects,evidence:"发带重复").isEmpty)
    precondition(suspects.map(\.id)==[asset.id])
    let stalled=RepairLadder.decide(report:identityReport,stage:"首帧",board:true,audits:reviewShot.repairAudit,used:2,limit:3,suspectAssets:suspects.map(\.id))
    precondition(stalled.failure == .asset && stalled.action == .checkAsset([asset.id]))
    let propReport=Inspection(verdict:"fail",reason:"铜铃多了一枚",correction:"一枚",issues:["prop"])
    let firstDecision=RepairLadder.decide(report:propReport,stage:"首帧",board:true,audits:[],used:1,limit:3)
    precondition(firstDecision.action == .remedy("ownership"))
    let ranked=RepairLadder.rankedTactics(propReport.defects,board:true,bonus:["blocking":1])
    precondition(ranked.first=="blocking" && ranked.contains("patch"))
    precondition(RepairLadder.pauseBatch(consecutive:3) && !RepairLadder.pauseBatch(consecutive:2))
    precondition(ShotConcern.classify("暂缓质检 · 等待参考图修复 · 角色 甲",waiting:false) == .asset)
    // 批次阻塞策略：先跑完其余独立镜头，单镜失败集中延后；只有取消和用户主动停止/暂停立即结束。
    precondition(RepairLadder.batchOutcome(single:false,local:false,hasJob:true,stop:false,pause:false,cancelled:false) == .deferShot("暂缓处理 · "))
    precondition(RepairLadder.batchOutcome(single:false,local:true,hasJob:true,stop:false,pause:false,cancelled:false) == .deferShot("暂缓质检 · "))
    precondition(RepairLadder.batchOutcome(single:true,local:true,hasJob:false,stop:false,pause:false,cancelled:false) == .deferShot("暂缓质检 · "))
    precondition(RepairLadder.batchOutcome(single:true,local:true,hasJob:true,stop:false,pause:false,cancelled:false) == .fail)
    precondition(RepairLadder.batchOutcome(single:true,local:false,hasJob:false,stop:false,pause:false,cancelled:false) == .fail)
    precondition(RepairLadder.batchOutcome(single:false,local:false,hasJob:true,stop:true,pause:false,cancelled:false) == .pause)
    precondition(RepairLadder.batchOutcome(single:false,local:false,hasJob:true,stop:false,pause:true,cancelled:false) == .pause)
    precondition(RepairLadder.batchOutcome(single:false,local:false,hasJob:true,stop:false,pause:false,cancelled:true) == .cancel)
    precondition(RepairLadder.batchOutcome(single:false,local:false,hasJob:false,stop:true,pause:true,cancelled:true) == .pause)
    precondition(RepairLadder.batchOutcome(single:false,local:true,hasJob:false,stop:false,pause:false,cancelled:false,fatal:true) == .fail)
    precondition(RepairLadder.fatalBatchError(Issue("请先连接此项目对应的云端。")) && !RepairLadder.fatalBatchError(Issue.shot("需复核 · 构图偏差")))
    var heldShot=Reel(scene:"待处理镜头",prompt:"检查任务回执")
    heldShot.status="暂缓处理 · 任务记录缺失，需核对原任务。"
    var heldBook=Drama(parts:[Chapter(shots:[heldShot])])
    precondition(heldShot.isHeldShot && ShotConcern.collect(heldBook).count==1)
    heldShot.job=UUID();heldBook.parts[0].shots[0]=heldShot
    let heldRows=ShotConcern.collect(heldBook)
    precondition(heldRows.count==1 && heldRows[0].action.contains("核对原任务回执"))
    heldBook.parts[0].shots[0].job=nil;heldBook.parts[0].shots[0].status="暂缓处理 · 下载中断"
    let deferredRows=ShotConcern.collect(heldBook)
    precondition(deferredRows.count==1 && deferredRows[0].action.contains("其余可执行镜头已先跑完"))
    // 问题待处理集中计划：解析标准图点名资产，汇总资产与镜头，并识别是否需要视觉质检。
    var bell=ArtItem(kind:"道具",name:"铜铃")
    bell.image=URL(fileURLWithPath:"/tmp/bell.png")
    var standardShot=Reel(scene:"庭院",prompt:"摇铃")
    standardShot.status="标准图待处理 · 道具 · 铜铃 · 图片质检未通过"
    var concernBook=Drama(parts:[Chapter(shots:[standardShot])],art:[bell])
    let standardRows=ShotConcern.collect(concernBook)
    precondition(standardRows.count==1 && standardRows[0].assets==[bell.id])
    let standardPlan=ShotConcern.repairPlan(standardRows,concernBook)
    precondition(standardPlan.assetIDs==[bell.id] && standardPlan.shots.count==1 && standardPlan.shots[0].0==0 && standardPlan.shots[0].1==0)
    precondition(!standardPlan.needsInspect && !standardPlan.isEmpty)
    var waiting=Reel(scene:"庭院",prompt:"continue",tail:true)
    waiting.status="等待接镜 · 第 1 集第 1 镜通过后续拍"
    concernBook.parts[0].shots.append(waiting)
    concernBook.parts[0].shots[0].status="暂缓质检 · 首帧未通过 · 人物身份偏差"
    let qcRows=ShotConcern.collect(concernBook)
    let qcPlan=ShotConcern.repairPlan(qcRows,concernBook)
    precondition(qcRows.count==2 && qcPlan.needsInspect && qcPlan.shots.count==2 && qcPlan.shots.map(\.1)==[0,1])
    print("PASS pending concern repair plan groups assets, shots and vision requirement")
    // 配音音色：音色池只保留标准普通话，旧方言分配重新匹配时替换，已有自动音色跨批保持。
    let mandarinPool=VoiceOption.library([],local:["Tingting","Meijia","Sinji","Flo (中文（台湾）)"],allowCloud:true)
    precondition(!mandarinPool.contains{["Meijia","Sinji","Flo (中文（台湾）)","Dylan","Eric"].contains($0.name)})
    precondition(CloudVoice.isMandarin("Vivian") && !CloudVoice.isMandarin("Dylan") && !CloudVoice.isMandarin("Eric"))
    var legacyVoice=Drama(art:[ArtItem(name:"沈绫",speaker:"Meijia",automaticVoice:true),ArtItem(name:"六名女武师",speaker:"Flo (中文（台湾）)",automaticVoice:true)])
    try legacyVoice.castEnsemble(allowCloud:false,local:["Tingting","Sandy (中文（中国大陆）)","Flo (中文（中国大陆）)"])
    precondition(legacyVoice.art.allSatisfy{$0.standardMandarinVoice} && !legacyVoice.art.contains{$0.speaker=="Meijia" || $0.speaker=="Flo (中文（台湾）)"} )
    var stableVoice=Drama(parts:[Chapter(shots:[Reel(caption:"甲：你好")])],art:[ArtItem(name:"甲")])
    try stableVoice.castEnsemble(allowCloud:false,local:["Tingting","Sandy (中文（中国大陆）)"])
    let stableToken=stableVoice.art[0].voiceToken
    stableVoice.parts[0].shots.append(Reel(caption:"甲：再见"))
    try stableVoice.castEnsemble(allowCloud:false,local:["Tingting","Sandy (中文（中国大陆）)"])
    precondition(stableVoice.art[0].voiceToken==stableToken)
    print("PASS voice pool stays standard Mandarin and preserves assigned automatic voice")
    print("PASS repair ladder escalates repeated causes to asset checks and ranks strategies")
    print("PASS batch failures defer remaining independent shots while cancel and manual pause stop immediately")

    // 4.50.1：同类连续 2 次只看当前任务链，跨批次旧失败不累计；阶梯结论在提交前硬执行。
    let oldRun=[
        ShotAudit(job:UUID(),stage:"首帧",round:0,method:"初次",passed:false,defects:["人物一致性"],reason:"a",change:""),
        ShotAudit(job:UUID(),stage:"首帧",round:1,method:"人物身份 1",passed:false,defects:["人物一致性"],reason:"b",change:"")
    ]
    let nextRun=oldRun+[ShotAudit(job:UUID(),stage:"首帧",round:0,method:"初次",passed:false,defects:["人物一致性"],reason:"c",change:"")]
    precondition(!ShotAudit.boardStalled(nextRun,stage:"首帧",report:identityReport,attempts:2))
    let freshRun=RepairLadder.decide(report:identityReport,stage:"首帧",board:true,audits:nextRun,used:0,limit:3,suspectAssets:suspects.map(\.id))
    precondition(freshRun.action == .remedy("identity"))
    let blockedAsset=RepairLadder.enforce(stalled,suspectNames:["甲"],splitApplies:false)
    precondition(blockedAsset == .block("需先核查参考图资产（甲） · 同一问题连续 2 次，先核查对应参考图资产"))
    let blockedManual=RepairLadder.enforce(RepairLadder.Decision(failure:.manual,action:.manual("证据不足"),reason:"r"),suspectNames:[],splitApplies:false)
    precondition(blockedManual == .block("已暂停自动重绘 · 证据不足"))
    let allowedRemedy=RepairLadder.enforce(freshRun,suspectNames:["甲"],splitApplies:false)
    precondition(allowedRemedy == .remedy("identity"))
    print("PASS repair ladder enforcement blocks asset checks and manual retries before submission")

    // 4.50.1：有对白的镜头也可按既有分段拆镜；视频拆镜请求写入修复计划。
    let splitReel=Reel(prompt:"中景。\n[0%] 甲抬手。 [50%] 甲落手。",caption:"甲：走。",end:288)
    precondition(splitReel.repairCut() != nil && RepairLadder.splitAvailable(splitReel))
    let videoReport=Inspection(verdict:"fail",reason:"动作跳变",correction:"稳定",issues:["action"])
    let videoAudits=[
        ShotAudit(job:UUID(),stage:"视频",round:0,method:"初次",passed:false,defects:["动作"],reason:"a",change:""),
        ShotAudit(job:UUID(),stage:"视频",round:1,method:"动作接续 1",passed:false,defects:["动作"],reason:"b",change:"")
    ]
    let splitDecision=RepairLadder.decide(report:videoReport,stage:"视频",board:false,audits:videoAudits,used:1,limit:3,
        previousTactics:["sequence"],splitAvailable:RepairLadder.splitAvailable(splitReel))
    precondition(splitDecision.action == .split)
    precondition(RepairLadder.enforce(splitDecision,suspectNames:[],splitApplies:true) == .split)
    precondition(RepairLadder.enforce(splitDecision,suspectNames:[],splitApplies:false) == .block("建议按动作分段拆镜 · "+splitDecision.reason))
    var splitRequest=videoReport;splitRequest.splitRequested=true
    let splitPlanBook=Drama(parts:[Chapter(shots:[splitReel])])
    let splitPlan=try splitPlanBook.repairPlan(0,0,report:splitRequest,previous:nil,steps:8,used:1,limit:3)
    precondition(splitPlan?.splitAt == splitReel.repairCut() && splitPlan?.secondPart == false && splitPlan?.remedy == nil)
    print("PASS dialogue shots stay splittable at cue boundaries and repair plan honors split request")

    // 4.50.12：熔断按“同一具体问题”判定；大类相同但问题已变化、或评分明显提升时继续修复。
    let samePlace1="复核维持未通过 · 80/100 身份 18 · 动作 9 · 道具 18 · 接续 17 · 画面 18 枪尖停在沈青禾腰前空处，未越过其腰侧，刺枪与拧身避让的关键关系未完成"
    let samePlace2="复核维持未通过 · 79/100 身份 17 · 动作 11 · 道具 17 · 接续 15 · 画面 19 枪尖仍停在沈青禾腰前空处，未越过腰侧，刺枪与拧身避让的关键瞬间关系未完成"
    let otherPlace="复核维持未通过 · 80/100 身份 20 · 动作 17 · 道具 8 · 接续 18 · 画面 17 右侧石花坛长满绿叶和成丛粉花，并非空坛，六朵完整假桃花未集中坛内"
    let actionReport=Inspection(verdict:"fail",reason:samePlace2,correction:"",issues:["action"])
    func failAt(_ round:Int,_ defects:[String],_ reason:String)->ShotAudit {
        ShotAudit(job:UUID(),stage:"首帧",round:round,method:round==0 ? "初次":"动作接续 1",passed:false,defects:defects,reason:reason,change:"")
    }
    precondition(ShotAudit.similarReason(samePlace1,samePlace2) && !ShotAudit.similarReason(samePlace1,otherPlace))
    precondition(ShotAudit.stalled([failAt(0,["动作"],samePlace1),failAt(1,["动作"],samePlace2)],report:actionReport))
    // 大类都是“动作”，但具体问题从枪尖换成花坛：有进展，不熔断。
    precondition(!ShotAudit.stalled([failAt(0,["动作"],samePlace1),failAt(1,["动作"],otherPlace)],report:actionReport))
    // 同一处问题但评分提升 ≥5：有进展，不熔断。
    let improved=samePlace2.replacingOccurrences(of:"79/100",with:"86/100")
    precondition(!ShotAudit.stalled([failAt(0,["动作"],samePlace1),failAt(1,["动作"],improved)],report:actionReport))
    // 只剩清晰度重合不算同一问题。
    let detailReport=Inspection(verdict:"fail",reason:samePlace2,correction:"",issues:["detail"])
    precondition(!ShotAudit.stalled([failAt(0,["清晰度与纹理"],samePlace1),failAt(1,["清晰度与纹理"],samePlace2)],report:detailReport))
    // 旧的短原因（无法比较文字）保持原有的保守熔断。
    precondition(ShotAudit.boardStalled([failAt(0,["人物一致性"],"61/100"),failAt(1,["人物一致性","动作"],"65/100")],stage:"首帧",report:Inspection(verdict:"fail",reason:"x",correction:"",issues:["identity","action"]),attempts:2))
    print("PASS circuit breaker stalls only on the same concrete problem without score progress")

    // 熔断后的升级顺序：资产 → 拆镜 → 精简分镜 → 人工；镜头过满时第 2 次失败就改写；累计 6 轮止损。
    let stuck=[failAt(0,["动作"],samePlace1),failAt(1,["动作"],samePlace2)]
    let toSimplify=RepairLadder.decide(report:actionReport,stage:"首帧",board:true,audits:stuck,used:2,limit:3,simplifyAvailable:true)
    guard case .simplify=toSimplify.action else{preconditionFailure("同一问题连续 2 次应先精简分镜")}
    precondition(RepairLadder.enforce(toSimplify,suspectNames:[],splitApplies:false) == .simplify("同一动作问题连续 2 次"))
    let noRewrite=RepairLadder.decide(report:actionReport,stage:"首帧",board:true,audits:stuck,used:2,limit:3,simplifyAvailable:false)
    guard case .manual=noRewrite.action else{preconditionFailure("已精简过则转人工")}
    let toSplit=RepairLadder.decide(report:actionReport,stage:"视频",board:false,
        audits:stuck.map{ShotAudit(job:$0.job,stage:"视频",round:$0.round,method:$0.method,passed:false,defects:$0.defects,reason:$0.reason,change:"")},
        used:2,limit:3,splitAvailable:true,simplifyAvailable:true)
    precondition(toSplit.action == .split)
    let crowdedRisk=ShotFeasibility(risks:[.init(code:"multi_action",message:"动作分段或重动作过多，建议拆成两个镜头",weight:2)])
    let progressing=[failAt(0,["动作"],samePlace1),failAt(1,["动作"],otherPlace)]
    let crowdedDecision=RepairLadder.decide(report:actionReport,stage:"首帧",board:true,audits:progressing,used:1,limit:3,
        simplifyAvailable:true,feasibility:crowdedRisk)
    guard case .simplify=crowdedDecision.action else{preconditionFailure("镜头过满时第二次失败应精简")}
    let calmDecision=RepairLadder.decide(report:actionReport,stage:"首帧",board:true,audits:progressing,used:1,limit:3,
        simplifyAvailable:true,feasibility:ShotFeasibility())
    guard case .remedy=calmDecision.action else{preconditionFailure("无风险且有进展时继续结构化修复")}
    let stopLoss=RepairLadder.decide(report:actionReport,stage:"首帧",board:true,audits:progressing,used:1,limit:9,
        failures:ShotSimplify.stopLoss,simplifyAvailable:false)
    guard case .manual(let why)=stopLoss.action,why.contains("累计失败") else{preconditionFailure("累计 6 轮应止损")}
    print("PASS ladder escalates stalled shots to split, simplify, then manual with stop-loss")

    // 精简改写：只接受更短、不增资产、不删角色、保留说话时段、风险下降的稿子；原文和审计可恢复。
    let lead=ArtItem(kind:"角色",name:"沈绫"),mother=ArtItem(kind:"角色",name:"沈青禾"),spear=ArtItem(kind:"道具",name:"白蜡长枪")
    let busyPrompt="Side medium shot. @[沈绫] grips @[白蜡长枪] facing @[沈青禾].\n[0%] @[沈绫] 刺出长枪，@[沈青禾] 转身避开，随后跃起。 [35%] @[沈绫] 踢开木桩并举起长枪。 [65%] @[沈青禾] 抓住枪杆 and answers warmly. [90%] Camera settles."
    var busyShot=Reel(prompt:busyPrompt,caption:"沈青禾：好。",end:288,refs:[lead.id,mother.id,spear.id])
    busyShot.repairAudit=stuck
    var rewriteBook=Drama(parts:[Chapter(shots:[busyShot])],art:[lead,mother,spear])
    precondition(ShotPlanning.review(rewriteBook,0,0).score>=3)
    precondition(ShotSimplify.available(busyShot,enabled:true) && !ShotSimplify.available(busyShot,enabled:false))
    let simpleReply:Obj=["opening":"Side medium shot. @[沈绫] grips @[白蜡长枪] facing @[沈青禾].","motion":"[0%] @[沈绫] thrusts the spear past @[沈青禾]. [60%] @[沈青禾] answers warmly."]
    let newPrompt=try ShotSimplify.validate(rewriteBook,0,0,reply:simpleReply)
    precondition(newPrompt.count<busyPrompt.count && newPrompt.contains("@[沈青禾]"))
    func rejects(_ reply:Obj,_ hint:String) {
        do {_=try ShotSimplify.validate(rewriteBook,0,0,reply:reply);preconditionFailure("应拒绝："+hint)}
        catch {precondition(error.localizedDescription.contains(hint),error.localizedDescription)}
    }
    rejects(["opening":"Side shot. @[沈绫] holds @[铜铃].","motion":"[0%] @[沈绫] answers."],"新增了资产")
    rejects(["opening":"Side shot. @[沈绫] grips @[白蜡长枪].","motion":"[0%] @[沈绫] answers."],"删去了角色")
    rejects(["opening":"Side shot. @[沈绫] grips @[白蜡长枪] facing @[沈青禾].","motion":"[0%] @[沈绫] thrusts the spear."],"删去了说话时段")
    rejects(["opening":"","motion":"[0%] x"],"缺少首帧描述")
    rejects(["opening":busyPrompt+" extra words to make it longer","motion":""],"没有比原文更短")
    rewriteBook.parts[0].shots[0].applyRewrite(newPrompt,reason:"测试")
    let rewritten=rewriteBook.parts[0].shots[0]
    precondition(rewritten.prompt==newPrompt && rewritten.repairAudit==nil && rewritten.rewrite?.original==busyPrompt && rewritten.rewrite?.audits==stuck)
    precondition(!ShotSimplify.available(rewritten,enabled:true))
    let roundTrip=try JSONDecoder().decode(Reel.self,from:JSONEncoder().encode(rewritten))
    let legacyReel=try JSONDecoder().decode(Reel.self,from:JSONEncoder().encode(Reel(prompt:"旧镜头")))
    precondition(roundTrip==rewritten && legacyReel.rewrite==nil)
    var restored=rewritten;restored.restoreRewrite()
    precondition(restored.prompt==busyPrompt && restored.repairAudit==stuck && restored.rewrite==nil)
    // 拍前门槛：只对未拍过、风险分 ≥3 的新镜头自动精简。
    var freshBook=rewriteBook;freshBook.parts[0].shots[0]=Reel(prompt:busyPrompt,caption:"沈青禾：好。",end:288,refs:[lead.id,mother.id,spear.id])
    precondition(ShotSimplify.preflight(freshBook,0,0,enabled:true) != nil)
    precondition(ShotSimplify.preflight(freshBook,0,0,enabled:false)==nil)
    freshBook.parts[0].shots[0].repairAudit=stuck
    precondition(ShotSimplify.preflight(freshBook,0,0,enabled:true)==nil)
    print("PASS shot simplify validates rewrites, keeps originals and restores them")

    // 第二轮改写带上被拒原因和量化指标；空回复判为偶发、可重发，格式错误不重发。
    let retryInput=ShotSimplify.correction(rewriteBook,0,0,input:["opening":"x"],rejected:"精简稿没有比原文更短")
    let hardRules=retryInput["硬性要求"] as? [String] ?? []
    precondition(retryInput["上次精简稿被拒原因"] as? String=="精简稿没有比原文更短" && retryInput["opening"] as? String=="x")
    precondition(hardRules.first?.contains("\(rewriteBook.parts[0].shots[0].framePrompt.count * 4 / 5)")==true && hardRules.count==3)
    precondition(Client.transientWriting("写作服务返回空内容") && Client.transientWriting("写作服务未返回有效选项"))
    precondition(!Client.transientWriting("模型返回的 JSON 对象无法解析") && !Client.transientWriting("模型输出达到长度上限，结果被截断"))
    let emptyReply=try JSONSerialization.data(withJSONObject:["choices":[["finish_reason":"stop","message":["content":""]]]])
    do {_=try Client.writingObject(emptyReply);preconditionFailure("空回复应报错")}
    catch let bad as InvalidWriting {precondition(Client.transientWriting(bad.reason))}
    // 云端失败带出节点和异常，便于判断是节点故障还是参数问题；不改变“云端明确返回了失败”前缀和重试判定。
    let failedID=UUID().uuidString
    let failEvent:Obj=["prompt_id":failedID,"node_type":"WanVideoSampler","exception_type":"RuntimeError","exception_message":"shape mismatch\ntrace"]
    let failHistory:Obj=[failedID:["status":["status_str":"error","messages":[["execution_error",failEvent] as [Any]]] as Obj]]
    do {_=try Client.output(failHistory,failedID,png:false);preconditionFailure("应抛出云端失败")}
    catch let issue as Issue {
        precondition(issue.text.hasPrefix("云端明确返回了失败") && issue.text.contains("WanVideoSampler · RuntimeError · shape mismatch") && !issue.text.contains("trace"),issue.text)
    }
    print("PASS simplify retries with concrete limits, empty writer replies resend once, cloud failures name the node")
    // 设定要求出字的道具：修复要求只排除伪字符，不再与“显示某文字”互斥。
    let cookerReason="右后电饭锅面板仅蓝底伪字符，未显示简体“米饭煮好了”；年表上另有深色笔状物"
    precondition(RepairNote.requiredText(cookerReason)==["米饭煮好了"])
    let cookerRules=RepairNote.structure(cookerReason).joined()
    precondition(cookerRules.contains("除设定要求的“米饭煮好了”外") && !cookerRules.contains("所有表面保持无字"),cookerRules)
    precondition(RepairNote.structure("招牌出现乱码").joined().contains("所有表面保持无字"))
    print("PASS repair notes keep required on-screen text instead of demanding every surface be blank")

    // 人工验收：质检未通过、设定已变的镜头，验收后不再进入拍摄/修复批次和问题待处理；换选版本或撤销即解除。
    let acceptClip=Project.library.appendingPathComponent("accept-\(UUID().uuidString).mp4")
    try FileManager.default.createDirectory(at:Project.library,withIntermediateDirectories:true)
    try Data([0]).write(to:acceptClip)
    let failedReport=Inspection(verdict:"fail",reason:"道具数量错误",correction:"",issues:["prop"])
    var keepTake=Take(url:acceptClip,availableFrames:288,signature:"stale");keepTake.inspection=failedReport
    let otherTake=Take(url:acceptClip,availableFrames:288,signature:"stale")
    do {
        let failedDisplay=Inspection(verdict:"fail",reason:"屏内仍正脸，现场已转头，屏幕不同步。",correction:"保持中景",issues:["continuity"])
        var a=Take(url:acceptClip,availableFrames:288,signature:"this",job:UUID(),inspection:failedDisplay)
        var b=Take(url:acceptClip,availableFrames:288,signature:"this",job:UUID(),inspection:failedDisplay)
        var live=Reel(prompt:"One display holds a live close-up. She sits on cushions.",end:288)
        live.choice=b.id
        live.takes=[b,b]
        precondition(live.liveDisplayConflict==nil)
        live.takes=[a,b]
        precondition(live.liveDisplayConflict?.contains("2 版")==true && live.liveDisplayConflict?.contains("软垫")==true)
        let screenBook=Drama(parts:[Chapter(shots:[live])])
        let context=screenBook.repairBrief(0,0,report:failedDisplay,stage:"视频",sent:"待检查")
        precondition((context["实时屏幕专项"] as? String)?.contains("保留原有对白")==true)
        precondition(screenBook.repairBrief(0,0,report:failedDisplay,stage:"首帧",sent:"")["实时屏幕专项"]==nil)
        a.signature="previous";live.takes=[a,b]
        precondition(live.liveDisplayConflict==nil)
        a.signature="this";live.takes=[a,b];live.prompt="A phone screen plays a voice message."
        precondition(live.liveDisplayConflict==nil)
        live.prompt="A live feed on a monitor switches to reverse playback."
        precondition(live.liveDisplayConflict==nil)
        live.prompt="A live feed on a monitor."
        b.inspection=Inspection(verdict:"pass",reason:"现场与屏内同步",correction:"")
        live.takes=[a,b]
        precondition(live.liveDisplayConflict==nil)
        print("PASS repeated live monitor mismatch ties guidance to distinct failed takes of the same setup")
    }
    var acceptShot=Reel(prompt:"@[沈绫] stands.",end:240,refs:[lead.id])
    acceptShot.takes=[keepTake,otherTake];acceptShot.choice=otherTake.id
    acceptShot.status="暂缓质检 · 已暂停自动重绘 · 同类道具问题连续 2 次未通过"
    var acceptBook=Drama(parts:[Chapter(shots:[acceptShot])],art:[lead])
    precondition(!acceptBook.fresh(0,0) && acceptBook.work(0..<1,repairing:true).count==1)
    acceptBook.parts[0].shots[0].chooseTake(keepTake.id)
    acceptBook.parts[0].shots[0].acceptManually(1)
    let kept=acceptBook.parts[0].shots[0]
    precondition(kept.manuallyAccepted && kept.accepted && acceptBook.acceptedShot(0,0) && kept.stage(false)=="人工验收")
    precondition(acceptBook.work(0..<1,repairing:true).isEmpty && acceptBook.work(0..<1).isEmpty)
    precondition(ShotConcern.collect(acceptBook).isEmpty && kept.status.hasPrefix("人工验收"))
    precondition(!kept.needsRepair && kept.qcRepair==nil)
    var displayBook=acceptBook
    precondition(displayBook.pictureProgress(0..<1)==(1,true))
    displayBook.parts[0].shots[0].job=UUID()
    precondition(displayBook.pictureProgress(0..<1)==(0,true))
    displayBook.parts[0].shots[0].job=nil
    displayBook.parts[0].shots[0].manualOK=nil
    displayBook.parts[0].shots[0].takes[0].signature=displayBook.fingerprint(0,0)
    displayBook.parts[0].shots[0].takes[0].inspection=nil
    displayBook.parts[0].shots[0].takes.removeLast()
    precondition(displayBook.pictureProgress(0..<1)==(1,false))
    displayBook.parts[0].shots[0].takes[0].inspection=Inspection(verdict:"fail",reason:"动作未完成",correction:"")
    precondition(displayBook.work(0..<1).isEmpty && displayBook.pictureProgress(0..<1)==(0,true))
    displayBook.parts[0].shots[0].included=false
    precondition(displayBook.pictureProgress(0..<1)==(0,false))
    print("PASS approval count excludes failed candidates even when batch repairs are disabled")
    var released=acceptBook
    var child=Reel(prompt:"接上镜",end:120,tail:true)
    child.status="等待接镜 · 第 1 集第 1 镜通过后续拍"
    released.parts[0].shots.append(child)
    var beforeSubmitBook=released
    beforeSubmitBook.parts[0].shots[1].status=ShotConcern.pausedBeforeSubmit
    let pausedRows=ShotConcern.collect(beforeSubmitBook)
    precondition(pausedRows.count==1 && pausedRows.first?.group == .paused && pausedRows.first?.action.contains("核对最新分镜")==true)
    precondition(ShotConcern.grouped(pausedRows).first?.group == .paused && beforeSubmitBook.parts[0].shots[1].job==nil)
    beforeSubmitBook.parts[0].shots[1].job=UUID()
    precondition(ShotConcern.collect(beforeSubmitBook).isEmpty)
    beforeSubmitBook.parts[0].shots[1].job=nil
    for status in [ShotConcern.pausedReview,CancellationError().localizedDescription,"未能完成操作。（Swift.CancellationError错误1。）"] {
        beforeSubmitBook.parts[0].shots[1].status=status
        let paused=ShotConcern.collect(beforeSubmitBook)
        precondition(paused.count==1 && paused[0].group == .paused && !paused[0].reason.contains("CancellationError"))
        precondition(beforeSubmitBook.parts[0].shots[1].isHeldShot)
    }
    precondition(ShotConcern.resumeStatus("网络中断")=="网络中断")
    beforeSubmitBook.parts[0].shots[1].status=""
    precondition(ShotConcern.collect(beforeSubmitBook).isEmpty)
    print("PASS changed or paused before submit is visible without reviving the job or collecting untouched shots")
    let releasedRows=ShotConcern.collect(released)
    precondition(releasedRows.first?.group == .resumable && TrialSelection(released,releasedRows).rows.first?.id==child.id)
    released.parts[0].shots[0].job=UUID()
    precondition(ShotConcern.collect(released).first?.group == .waiting)
    released.parts[0].shots[0].job=nil
    released.parts[0].shots[0].revokeManualAcceptance()
    precondition(ShotConcern.collect(released).last?.group == .waiting)
    print("PASS accepted predecessor releases only its pending child and stale approvals block again")
    var switched=acceptBook;switched.parts[0].shots[0].chooseTake(otherTake.id)
    precondition(!switched.parts[0].shots[0].manuallyAccepted && switched.work(0..<1).count==1)
    var revoked=acceptBook;revoked.parts[0].shots[0].revokeManualAcceptance()
    precondition(!revoked.parts[0].shots[0].manuallyAccepted && revoked.work(0..<1,repairing:true).count==1)
    var missingFile=acceptBook;missingFile.parts[0].shots[0].takes[0].url=acceptClip.appendingPathExtension("gone")
    precondition(!missingFile.parts[0].shots[0].manuallyAccepted && missingFile.work(0..<1).count==1)
    try? FileManager.default.removeItem(at:acceptClip)
    print("PASS manual acceptance stops reshoots and repairs until another take is chosen or it is revoked")

    // 一键修复：被多镜点名的共用资产排在前面。
    let sharedActor=ArtItem(kind:"角色",name:"叶婆婆"),lonelyProp=ArtItem(kind:"道具",name:"木匾")
    var sharedBook=Drama(parts:[Chapter(shots:[Reel(scene:"a"),Reel(scene:"b"),Reel(scene:"c")])],art:[lonelyProp,sharedActor])
    sharedBook.parts[0].shots[0].status="暂缓质检 · 需先核查参考图资产（木匾）"
    sharedBook.parts[0].shots[1].status="暂缓质检 · 需先核查参考图资产（叶婆婆）"
    sharedBook.parts[0].shots[2].status="暂缓质检 · 需先核查参考图资产（叶婆婆）"
    let sharedPlan=ShotConcern.repairPlan(ShotConcern.collect(sharedBook),sharedBook)
    precondition(sharedPlan.assetIDs==[sharedActor.id,lonelyProp.id])
    print("PASS bulk repair fixes assets shared by more shots first")

    // 阶段 3：依赖图识别硬依赖，按层排序保证独立镜头先拍。
    var depShot=Reel(prompt:"续",end:120,tail:true)
    depShot.autoTail=true
    let s0=Reel(prompt:"起",end:120),s2=Reel(prompt:"独立",end:120)
    let graphBook=Drama(parts:[Chapter(shots:[s0,depShot,s2])])
    precondition(ShotGraph.hardDependency(graphBook,0,1)?.0 == 0 && ShotGraph.hardDependency(graphBook,0,1)?.1 == 0)
    precondition(ShotGraph.hardDependency(graphBook,0,2) == nil)
    let graphPlan=ShotGraph.order(graphBook,rows:[(0,0),(0,1),(0,2)])
    precondition(graphPlan.ordered.map{$0.1}==[0,2,1] && graphPlan.cycleCount==0)
    var chained=graphBook
    chained.parts[0].shots[1].status="等待接镜 · 第 1 集第 1 镜通过后续拍"
    chained.parts[0].shots[0].status="暂缓质检 · 首帧未通过"
    chained.parts[0].shots[2].status="暂缓质检 · 首帧未通过"
    let trial=TrialSelection(chained,ShotConcern.collect(chained))
    precondition(trial.rows.count==2 && trial.rows.first?.count==1 && trial.rows.first?.id==s0.id)
    precondition(ShotGraph.order(chained,rows:[(0,2),(0,1),(0,0)]).ordered.map{$0.1}==[0,2,1])
    print("PASS trial scope excludes dependent shots and prioritizes the waiting chain")
    var jobBook=graphBook;jobBook.parts[0].shots[0].job=UUID()
    precondition(ShotGraph.blockedReasons(jobBook,rows:[(0,1)]).values.contains{$0.contains("回执")})
    // 上游暂缓时的降级开拍：同场连续性与系统自动接尾帧可独立拍，人工尾帧与硬接仍等待。
    let softUp=Reel(scene:"庭院",prompt:"起"),softNext=Reel(scene:"庭院",prompt:"同场续")
    var autoNext=Reel(scene:"庭院",prompt:"自动接尾",tail:true);autoNext.autoTail=true
    let manualNext=Reel(scene:"庭院",prompt:"人工尾帧",tail:true)
    var matchNext=Reel(scene:"庭院",prompt:"硬接");matchNext.link=ShotLink(entry:"同动作",transition:"match",place:"庭院",light:"日",hook:"")
    let fallbackBook=Drama(parts:[Chapter(shots:[softUp,softNext,autoNext,manualNext,matchNext])])
    let softWait=fallbackBook.waitingForShot(0,1,held:[softUp.id])
    precondition(softWait?.0==0 && softWait?.1==0 && fallbackBook.waitingFallback(0,1))
    precondition(fallbackBook.waitingFallback(0,2))
    precondition(!fallbackBook.waitingFallback(0,3) && !fallbackBook.waitingFallback(0,4))
    print("PASS shot dependency graph orders independent shots first and reports blocked reasons")

    // 阶段 4：交付门统一核验镜头验收、质检、回执和例外队列。
    var gateBook=Drama(title:"交付样本",parts:[Chapter(shots:[good])])
    gateBook.parts[0].shots[0].takes[0].signature=gateBook.fingerprint(0,0)
    let gate=DeliveryGate.report(gateBook,scope:0..<1,jobs:[])
    precondition(gate.passed && gate.items.count==5)
    var gatePending=Project(address:"local",shots:["x"],width:1280,mode:"参考图视频")
    gatePending.receipt="r1";gatePending.creationGoal="交付样本 · 第1集 · 镜头 2"
    let pendingGate=DeliveryGate.report(gateBook,scope:0..<1,jobs:[gatePending])
    precondition(!pendingGate.passed && pendingGate.pendingReceipts==1 && pendingGate.exceptions.contains{$0.group == .cloud})
    precondition((try? DeliveryGate.check(gateBook,scope:0..<1,jobs:[gatePending])) == nil)
    gateBook.parts[0].shots[0].prompt=""
    precondition(!DeliveryGate.report(gateBook,scope:0..<1,jobs:[]).passed)
    print("PASS delivery gate verifies acceptance, QC, receipts and exception queue")

    // 阶段 5：学习闭环按历史策略成功率重排修复策略。
    let learnAudits=[
        ShotAudit(job:UUID(),stage:"首帧",round:1,method:"人物身份 1",passed:true,defects:["人物一致性"],reason:"",change:""),
        ShotAudit(job:UUID(),stage:"首帧",round:2,method:"人物身份 2",passed:true,defects:["人物一致性"],reason:"",change:""),
        ShotAudit(job:UUID(),stage:"首帧",round:1,method:"数量归属 1",passed:false,defects:["道具"],reason:"",change:""),
        ShotAudit(job:UUID(),stage:"首帧",round:2,method:"数量归属 2",passed:true,defects:["道具"],reason:"",change:""),
        ShotAudit(job:UUID(),stage:"首帧",round:1,method:"站位重构 1",passed:true,defects:["动作"],reason:"",change:""),
        ShotAudit(job:UUID(),stage:"首帧",round:2,method:"站位重构 2",passed:true,defects:["动作"],reason:"",change:"")
    ]
    let stats=LearningLoop.stats(audits:learnAudits)
    precondition(stats.contains{$0.tactic=="identity" && $0.passed==2 && $0.attempts==2})
    precondition(stats.contains{$0.tactic=="ownership" && $0.passed==1 && $0.attempts==2})
    let bonus=LearningLoop.bonus(audits:learnAudits)
    precondition((bonus["blocking"] ?? 0) > 0.9 && bonus["ownership"] == 0)
    precondition(LearningLoop.rankedTactics(defects:propReport.defects,board:false,audits:learnAudits).first=="blocking")
    precondition(LearningLoop.guidance(audits:learnAudits,defects:propReport.defects,board:false).contains("站位构图"))
    let event=EvoFact(id:"shotQC:x:首帧",stage:.repair,title:"t",group:"g",style:"s",genre:"数量归属 1",result:"通过")
    precondition(LearningLoop.stats(events:[event]).first?.tactic=="ownership")
    precondition(LearningLoop.tacticKey("局部修复 1")=="patch")
    print("PASS learning loop ranks tactics by historical pass rate and aggregates experience events")
}

@MainActor func testTaskHub(output:URL?)async throws {
    testTaskBoard()
    let fresh=Director()
    for mode in ShelfMode.allCases {
        try fresh.newFilm(mode.rawValue)
        precondition(fresh.book.experienceEnabled==true && fresh.book.experienceVersion != nil)
    }
    try fresh.newFilm("连续短剧",experience:false)
    let off=fresh.book.scriptDraft("第一集 出发",title:"导入")
    precondition(off.experienceEnabled==false)
    let old=Drama(parts:[Chapter(script:"旧版")])
    let segment=off.scriptDraft("第一集 分段",title:"新分段",segmented:true)
    precondition(old.experienceEnabled==nil && old.scriptDraft("新剧本",title:"新剧本").experienceEnabled==true)
    precondition(segment.experienceEnabled==true && segment.experienceVersion != nil && segment.style==off.style)
    try fresh.open(off,new:true)
    try fresh.newFilm("连续短剧")
    precondition(fresh.book.experienceEnabled==true && fresh.library.first{$0.id==off.id}?.experienceEnabled==false)
    print("PASS experience defaults on across modes, import, segment, opt-out and reopen")
    let director=Director(),studio=Studio()
    director.loading=true
    var video=Project(address:"",shots:["持伞入场"],width:1280,mode:"参考图视频")
    video.creationGoal="长街 · 第 2 集 · 回望 · 镜头 5"
    video.receipt="TEST-SAVED"
    var image=Project(address:"",shots:["伞面合拢"],width:1280,mode:"文生图")
    image.png=true
    var object=ArtItem(kind:"道具",name:"红纸伞")
    object.pendingImage=image.id
    var root=Reel(scene:"旧武馆 · 廊下",refs:[object.id])
    root.status="暂缓质检 · 需先核查参考图资产（红纸伞） · 伞面意外撑开，持握位置与上一镜不一致。"
    root.takes=[Take(url:video.finalURL,signature:"old",job:video.id)]
    var dependent=Reel(scene:"长街 · 雨夜")
    dependent.status="等待接镜 · 第 2 集第 5 镜通过后续拍"
    var paused=Reel(scene:"河畔 · 日落")
    paused.status=ShotConcern.pausedBeforeSubmit
    var manual=Reel(scene:"台阶 · 回头")
    manual.status="暂缓质检 · 视频质检 · 人物转身方向与上镜相反。"
    let chapter=Chapter(name:"第 2 集 · 回望",shots:(1...4).map{_ in Reel()}+[root,dependent,manual])
    director.book=Drama(title:"长街",parts:[Chapter(shots:[paused]),chapter],art:[object])
    let issues=TaskConcerns(director.book)
    precondition(issues.items.count==4 && issues.waiting==1 && issues.items.last?.id==dependent.id)
    let sample=TaskConcerns.Filter(query:"2-5").results(issues.items)
    precondition(sample.count==1 && sample.first?.id==root.id)
    precondition(TaskConcerns.Filter(query:"2-50").results(issues.items).isEmpty)
    precondition(TaskConcerns.Filter(query:"廊下").results(issues.items).first?.id==root.id)
    precondition(TaskConcerns.Filter(query:"纸伞").results(issues.items).first?.id==root.id)
    precondition(TaskConcerns.Filter(chapter:chapter.id,group:.video).results(issues.items).map(\.id)==[manual.id])
    precondition(sample[0].linked(.job(video,live:false)) && sample[0].linked(.job(image,live:true)))
    var unrelated=video;unrelated.id=UUID()
    precondition(!sample[0].linked(.job(unrelated,live:false)))
    precondition(TrialSelection(director.book,sample.map(\.concern)).rows.count==1)
    studio.showTaskIssues(director.book.id)
    precondition(studio.tab==1 && studio.taskIssueBook==director.book.id)
    studio.tab=5
    precondition(studio.taskIssueBook==nil)
    print("PASS integrated tasks and shot issues, search, waiting order, bounded trial and links by job ID")
    guard let output else{return}
    try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
    _=NSApplication.shared
    studio.jobs=[video,image]
    for width in [846,1280] {
        for problems in [true,false] {
            if problems {studio.taskIssueSelection=root.id;studio.showTaskIssues(director.book.id)}else{studio.taskIssueBook=nil}
            let height=width<1000 ? 510:730
            let rect=NSRect(x:0,y:0,width:width,height:height)
            let w=NSWindow(contentRect:rect,styleMask:[.borderless],backing:.buffered,defer:false)
            w.isReleasedWhenClosed=false
            let panel=TaskCenter(s:studio,feed:FilmFeed(),posts:PublisherStore(),director:director,
                                  editSource:.constant(nil),retry:.constant(nil),confirm:.constant(false))
            let host=NSHostingView(rootView:panel.frame(maxWidth:.infinity,maxHeight:.infinity).background(graphite).environment(\.colorScheme,.dark))
            host.frame=rect;w.contentView=host;host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(260))
            let name=(problems ? "issues":"records")+"-\(width)"
            guard let rep=host.bitmapImageRepForCachingDisplay(in:host.bounds) else{throw Issue("任务中心渲染失败")}
            host.cacheDisplay(in:host.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
            print("PASS",name,host.bounds.width,host.bounds.height)
            w.contentView=nil;w.close()
        }
    }
}

private func testEpisodeAudioAndCut()throws {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:dir)}
    let url=dir.appendingPathComponent("test.mp4")
    try Data([0,1,2]).write(to:url)
    let take=Take(url:url,signature:"demo",guidedEnd:true)
    let first=Reel(prompt:"坠落",takes:[take],choice:take.id)
    let b=Take(url:url,signature:"next")
    var second=Reel(prompt:"片场",caption:"甲：别动。",takes:[b],choice:b.id)
    second.link=ShotLink(entry:"另一场",transition:"cut",place:"片场",light:"日",hook:"")
    var chapter=Chapter(shots:[first,second])
    let initial=try chapter.mixInputs()
    try Data([1,2,3]).write(to:url,options:.atomic)
    let replaced=try chapter.mixInputs()
    precondition(initial != replaced && chapter.sourceDialogueShots==[2])
    precondition(DialogueCheck.warning(first,source:0,gain:0,voiceLevel:1)==nil)
    precondition(DialogueCheck.warning(second,source:0,gain:1,voiceLevel:1)?.contains("没有原声")==true)
    precondition(DialogueCheck.warning(second,source:1,gain:1,voiceLevel:1)?.contains("原声覆盖")==true)
    precondition(DialogueCheck.warning(second,source:5,gain:1,voiceLevel:1)?.contains("逐字")==true)
    var clips=chapter.pieces;clips[0].high=60
    chapter.montage=clips
    precondition((try? chapter.conformed())==nil)
    clips[0].cutBefore=b.id;chapter.montage=clips
    let conformed=try chapter.conformed()
    precondition(conformed.shots[0].end==60 && chapter.shots[0].end==120)
    chapter.shots[1].tail=true
    precondition((try? chapter.conformed())==nil)
    chapter.shots[1].tail=false;chapter.shots[0].caption="有对白"
    precondition((try? chapter.conformed())==nil)
    print("PASS episode sound coverage, in-place replacement, guarded exit at independent cut")
}

// Sparse 24 kHz dialogue over a 24 fps timeline. A pad at the end alone
// used to change the M4A length by more than two frames on the first episode.
private func testLateDialogueStem()async throws {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:root)}
    let file=root.appendingPathComponent("test.wav")
    let format=AVAudioFormat(standardFormatWithSampleRate:24000,channels:1)!
    do {
        let output=try AVAudioFile(forWriting:file,settings:format.settings)
        let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:24000)!
        pcm.frameLength=pcm.frameCapacity
        for i in 0..<24000 {pcm.floatChannelData![0][i]=0.2*sin(Float(i)*0.1)}
        try output.write(from:pcm)
    }
    let asset=AVURLAsset(url:file)
    let audio=try await asset.loadTracks(withMediaType:.audio).first!
    let mix=AVMutableComposition()
    let stem=mix.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid)!
    for f in [1319,1646,1955,2479] {
        try stem.insertTimeRange(try await audio.load(.timeRange),of:audio,at:SeriesMix.time(f))
    }
    try await SeriesMix.writeStems(["late":stem],frames:2540,folder:root)
    let input=try AVAudioFile(forReading:root.appendingPathComponent("独立音轨/late.m4a"))
    let rate=input.processingFormat.sampleRate
    precondition(abs(Double(input.length)/rate-2540.0/24)<0.08)
    let buf=AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:AVAudioFrameCount(input.length))!
    try input.read(into:buf)
    for f in [1319,1646,1955,2479] {
        let i=Int(Double(f)*rate/24)
        let c=buf.floatChannelData![0]
        precondition(!(i-4800..<i-2400).contains{abs(c[$0])>0.015})
        precondition((i+2400..<i+4800).contains{abs(c[$0])>0.03})
    }
    print("PASS sparse dialogue stems keep full duration, silent gaps and four onsets")
}

func testDubSync() async throws {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:dir)}
    let url=dir.appendingPathComponent("分句.wav")
    let format=AVAudioFormat(standardFormatWithSampleRate:24000,channels:1)!
    let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:72000)!
    buffer.frameLength=72000
    for i in 0..<72000 {
        let active=(6000..<19200).contains(i) || (25200..<38400).contains(i) || (45600..<64200).contains(i)
        buffer.floatChannelData![0][i]=active ? Float(sin(Double(i)*0.12)*0.15):0
    }
    do{let output=try AVAudioFile(forWriting:url,settings:format.settings);try output.write(from:buffer)}
    let envelope=PostAudio.SpeechEnvelope.read(url)
    let text="我先走。你留下，等我回来。"
    let cues=PostAudio.captions(text,1,4,envelope)
    precondition(cues.map(\.text).joined()==text && cues.count==3)
    precondition(abs(cues[0].start-1.25)<0.015 && abs(cues[1].start-2.05)<0.015 && abs(cues[2].start-2.9)<0.015)
    precondition(cues[2].end<3.70 && cues[0].end<cues[1].start)
    let ref=(0..<2000).map{Float(sin(Double($0*$0)*0.001))}
    let mix=[Float](repeating:0,count:6000)+ref
    precondition(DialogueProbe.match(ref,mix,expected:6000)==0)
    precondition(DialogueProbe.match(ref,mix,expected:1000)==5)
    precondition(DialogueProbe.match(ref,Array(repeating:0,count:9000),expected:0)==nil)
    let role=ArtItem(name:"甲"),take=Take(url:url,signature:"test")
    var r=Reel(caption:"甲：你好。",start:0,end:120,takes:[take],choice:take.id)
    let dub=DubLine(who:role.id,text:"你好。",file:url,key:"",offset:39,frames:72)
    r.markVoice(0,29);r.dialogueDelay=0
    r.editPiece=EditPiece(source:r.id,take:take.id,low:0,high:120,locked:true)
    let book=Drama(art:[role],alignSpeech:true)
    let locked=try await book.alignedLines(r,[dub])
    precondition(locked==nil && DialogueCheck.review(r,0,role:role,at:39,span:nil)?.contains("晚10 帧")==true)
    r.editPiece?.syncMarks=true
    let repaired=try await book.alignedLines(r,[dub])
    precondition(repaired?.0==[23..<95])
    precondition(DialogueCheck.review(r,0,role:role,at:29,span:nil)==nil)
    r.markVoice(0,110)
    let impossible=try await book.alignedLines(r,[dub])
    precondition(impossible==nil)
    r.markVoice(0,2)
    let beforeCut=try await book.alignedLines(r,[dub])
    precondition(beforeCut==nil)
    r.caption="甲：你好。\n甲：听得见吗？"
    r.end=200;r.editPiece?.high=200
    let next=DubLine(who:role.id,text:"听得见吗？",file:url,key:"",offset:104,frames:72)
    r.markVoice(0,42)
    let conflict=try await book.alignedLines(r,[dub,next])
    precondition(conflict==nil)
    r.markVoice(0,29)
    let partial=try await book.alignedLines(r,[dub,next])
    precondition(partial?.0==[23..<95,104..<176])
    let silent=try await book.alignedLines(r,[dub,next],speech:[nil,envelope])
    precondition(silent==nil)
    r.choice=UUID()
    let stale=try await book.alignedLines(r,[dub,next])
    precondition(stale==nil)
    r.caption="甲（画外音）：你好。"
    precondition(DialogueCheck.review(r,0,role:role,at:90,span:5..<55)==nil)
    print("PASS locked take opt-in, audible boundaries, three clauses, drift, missing audio and off-screen speech")
}
