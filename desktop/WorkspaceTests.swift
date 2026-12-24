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
    try line.enqueue([next],d,s)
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
}
@MainActor func testProductionLine() async throws {
    try testIdleExtra()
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
    precondition(short.grade == .cinema && short.route(short.parts[0].shots[0]).contains("FLUX"))
    short.productionGrade = .normal
    precondition(short.boards && short.route(short.parts[0].shots[0]).contains("FLUX"))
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
