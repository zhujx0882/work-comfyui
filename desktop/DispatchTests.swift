import AppKit

@MainActor func testDispatch(_ c:Client,_ catalog:Catalog)async throws {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let old=Project.library
    Project.library=dir
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer {Project.library=old;try? FileManager.default.removeItem(at:dir)}
    let actor=dir.appendingPathComponent("role.png")
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:128,pixelsHigh:192,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:32)!
    try bitmap.representation(using:.png,properties:[:])!.write(to:actor)
    let a=ArtItem(name:"林舟",image:actor)
    let x=Reel(scene:"1-1 码头",prompt:"DISPATCH_FIXTURE_A 林舟，俯拍",refs:[a.id])
    let y=Reel(scene:"1-1 码头",prompt:"DISPATCH_FIXTURE_B 林舟转身",handoff:"抬起右手")
    let rows=[(0,0),(0,1)]
    let book=Drama(parts:[Chapter(shots:[x,y])],art:[a],multi:true,sceneLock:true,lockCast:true)
    let other=dir.appendingPathComponent("second.png")
    try FileManager.default.copyItem(at:actor,to:other)
    let second=ArtItem(name:"对手",image:other)
    var fight=book
    fight.art.append(second)
    var duel=Reel(prompt:"林舟在左，对手在右\n[0%] @[林舟]起势 [25%] @[林舟]转身绕到@[对手]背后 [75%] @[对手]收剑",end:288,many:true,refs:[a.id,second.id])
    fight.parts[0].shots=[duel]
    precondition(duel.turningViews(a.name,solo:false).contains(.rear))
    precondition(Reel(prompt:"画左移动到中央").turningViews(a.name,solo:true).isEmpty)
    var action=try fight.previewPrompts(0,0)
    precondition(action.drawsMiddle && action.middleGuide?.index==144 && action.h3Count==2 && !action.anchorsStart)
    precondition(action.dispatchInfo?.text?.contains("绕到")==true && action.dispatchInfo?.inputs?.count==2)
    precondition(!action.staticInputs.contains(action.board(0)))
    precondition(action.omitOptionalGuide("missing") && action.middleGuide==nil && action.h3Count==2)
    duel.middleGuide=EndGuide(file:actor,index:123)
    fight.parts[0].shots=[duel]
    let pinnedMid=try fight.previewPrompts(0,0)
    precondition(!pinnedMid.drawsMiddle && pinnedMid.middleGuide?.index==123)
    print("PASS staged combat, one slot per actor, cue timing, optional fallback and pinned pose")
    var off=book
    off.automaticDispatch=false
    let savedOff=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(off))
    let legacy=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(book))
    precondition(legacy.smartDispatch && !savedOff.smartDispatch && off.previewSchedule(rows)==off)
    precondition(off.dispatch(0,0).draw==nil && off.dispatch(0,1).mode=="分镜视频")
    var opening=book
    opening.parts[0].shots[0].prompt += "\n窗外下雪，货车开走"
    let frame=opening.bindDispatch(opening.dispatch(0,0),0,0,primary:actor,refs:[a])
    precondition(frame.text?.contains("货车")==false && frame.text?.contains("俯拍")==true)
    let ready=book.previewSchedule(rows)
    precondition(ready.previewSchedule(rows)==ready && !book.parts[0].shots[1].tail)
    precondition(ready.parts[0].shots[1].refs==[a.id] && ready.parts[0].shots[1].autoTail==true)
    precondition(ready.dispatch(0,0).draw == .opening && ready.dispatch(0,1).draw == .ending)
    precondition(ready.shotRoute(0,1,review:true).steps==8 && ready.shotRoute(0,1,review:false).steps==20)
    var manual=ready
    manual.boards=false
    precondition(manual.dispatch(0,0).draw==nil && manual.dispatch(0,1).draw==nil)
    manual.parts[0].shots[1].lastFrame=actor
    precondition(manual.dispatch(0,1).target==actor)
    manual.parts[0].shots[1].job=UUID()
    manual.parts[0].shots[0].takes=[Take(url:actor,signature:"old")]
    precondition(manual.previewSchedule(rows,assets:true)==manual)
    print("PASS auto dispatch default for old projects, switch persistence, dry-run, manual pins and existing jobs")
    var cut=book
    cut.parts[0].shots[0].beat=Beat(purpose:"",scale:"",axis:"",cut:"硬切")
    precondition(cut.previewSchedule(rows).parts[0].shots[1]==y)
    cut=book
    cut.parts[0].shots[1].scene="1-2 夜景"
    precondition(cut.previewSchedule(rows)==cut)
    cut=book
    cut.parts[0].shots[1].prompt="空镜，无人街道"
    precondition(cut.previewSchedule(rows).dispatch(0,1).mode=="文生视频")
    cut.parts[0].shots[1].prompt="过肩"
    cut.parts[0].shots[1].speakerID=a.id
    let talk=cut.previewSchedule(rows)
    precondition(talk.dispatch(0,1).mode=="参考图视频" && talk.dispatch(0,1).draw==nil)
    cut=ready
    cut.parts[0].shots[0].prompt="连续动作，林舟转身"
    cut.parts[0].shots[1].firstFrame=actor
    cut.parts[0].shots[1].tail=false
    precondition(cut.dispatch(0,0).target==actor)
    cut.parts[0].shots[1].refs=[]
    precondition(cut.dispatch(0,0).target==nil)
    print("PASS same-scene selective inheritance, hard cut, dialogue, empty street and matched next opening only")
    var preview=Project(address:c.root.absoluteString,shots:[x.prompt],width:1280,seconds:5,mode:"参考图视频")
    preview.stillQwen=ready.qwen
    preview.dispatchInfo=ready.bindDispatch(ready.dispatch(0,0),0,0,primary:actor,refs:[a])
    preview.picture=actor.path
    var submitted=preview
    submitted.receipt=UUID().uuidString
    precondition(!submitted.omitOptionalGuide("missing") && submitted.drawsRefStart)
    var pinned=preview
    pinned.endGuide=EndGuide(file:actor,index:119)
    pinned.dispatchInfo?.optionalGuide=false
    precondition(!pinned.omitOptionalGuide("missing") && pinned.endGuide != nil)
    precondition(preview.omitOptionalGuide("missing") && !preview.usesBoards && !preview.needsGuideNode && preview.picture==actor.path)
    print("PASS missing optional guide fallback without dropping manual targets or changing submitted jobs")
    let place=ArtItem(kind:"场景",name:"海港")
    var empty=Drama(parts:[Chapter(shots:[Reel(scene:"港口",prompt:"空镜，平静海面",refs:[place.id])])],art:[place],multi:true)
    let skipped=try empty.standardPlan(0..<1,budget:1)
    precondition(skipped.isEmpty && empty.dispatch(0,0).mode=="文生视频")
    empty.automaticDispatch=false
    let previous=try empty.standardPlan(0..<1,budget:1)
    precondition(previous.map(\.id)==[place.id])
    var limit=book
    let locked=(0..<8).map{ArtItem(kind:"道具",name:"道具\($0)",locked:true,image:actor)}
    limit.art += locked
    limit.parts[0].shots[1].refs=[a.id]+locked.map(\.id)
    let capped=limit.previewSchedule(rows)
    precondition(!capped.parts[0].shots[1].tail && capped.pictures(capped.parts[0].shots[1]).count==9)
    print("PASS avoid unused still for text-only scenery and keep nine protected references")
    let s=Studio(),d=Director()
    s.key="mock";s.testWriter=c;s.selectWriter("deepseek-flash")
    s.client=c;s.catalog=catalog;s.ready=true;s.instanceID="";s.boundID=""
    let routeActor=ArtItem(name:"程白")
    let text1="程白从画左平移到画右，始终面向镜头"
    let text2="程白停在窗前，摄影机绕到她背后"
    let sequences=[text1,text2].map{Reel(prompt:$0,many:true,refs:[routeActor.id])}
    let director=Director()
    try director.open(Drama(parts:[Chapter(shots:sequences)],art:[routeActor]),new:true)
    s.testBlocking=true
    try await director.routeWithWriter(s,rows)
    let concurrent=Director()
    let shots=(1...9).map{Reel(prompt:"ROUTE_PARALLEL_\($0) 程白面向镜头",many:true,refs:[routeActor.id])}
    try concurrent.open(Drama(parts:[Chapter(shots:shots)],art:[routeActor]),new:true)
    try await concurrent.routeWithWriter(s,shots.indices.map{(0,$0)})
    for shot in concurrent.book.parts[0].shots {
        let plan=concurrent.book.decision(shot)
        precondition(plan?.answer.roles.first?.evidence==shot.prompt)
    }
    print("PASS parallel route group isolation and targeted retry across group numbers")
    s.testBlocking=false
    let tested=director.book
    let firstDecision=tested.decision(tested.parts[0].shots[0])
    let secondDecision=tested.decision(tested.parts[0].shots[1])
    precondition(firstDecision?.views(routeActor.id)==["front"])
    precondition(secondDecision?.views(routeActor.id)==["front","back"])
    let persisted=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(tested))
    precondition(persisted.decision(persisted.parts[0].shots[1])==secondDecision)
    var changed=persisted.parts[0].shots[1]
    changed.prompt="程白始终保持背影"
    precondition(tested.decision(changed)==nil)
    var disabled=tested;disabled.automaticDispatch=false
    precondition(disabled.decision(tested.parts[0].shots[1])==nil)
    let request=tested.blockingInput(sequences[0])!
    for bad in [[String](),["left45","left45"],["sideways"],["back","front","close","profile"]] {
        let proposal=BlockingPlan.Answer(shot:1,roles:[.init(actor:1,views:bad,evidence:"程白")],guide:"none",cue:0,confidence:98)
        precondition((try? request.checked(proposal,model:"test"))==nil)
    }
    print("PASS DeepSeek routing: retry only uncertain shot, reject unknown views and stale plans, persist good choices")
    var battle=fight
    battle.parts[0].shots[0].middleGuide=nil
    battle.parts[0].shots[0].end=120
    battle.parts[0].shots[0].prompt="STAGING_TEST "+duel.prompt.replacingOccurrences(of:"绕到",with:"STAGING_TEST 绕到")
    var staged=try battle.previewPrompts(0,0)
    staged.address=c.root.absoluteString
    try await s.execute(staged)
    let outcome=Project.read().first{$0.id==staged.id}!
    precondition(outcome.completed && outcome.drawsMiddle && outcome.workflowCalls?.count==2)
    precondition(outcome.workflowCalls?.last?.delivery?.middleIndex==60)
    print("PASS simulated Qwen pose to H3 middle guide with two distinct slots")
    var interrupted=submitted
    interrupted.recordWorkflow(interrupted.boardGraph())
    precondition(interrupted.currentCall?.samplingSteps==25 && interrupted.currentVideoSteps==nil)
    try await s.execute(interrupted,recoverOnly:true)
    let found=Project.read().first{$0.id==interrupted.id}!
    precondition(found.boardReady==true && found.receipt==nil && found.workflowCalls?.count==1 && !found.completed)
    try await s.execute(found)
    let restored=Project.read().first{$0.id==interrupted.id}!
    precondition(restored.completed && restored.workflowCalls?.count==2 && restored.workflowCalls?.last?.frames==124)
    print("PASS recover only an existing Qwen receipt, preserve its board, then resume H3 without redraw")
    try d.open(book,new:true)
    try await d.run(s,rows:rows)
    precondition(d.book.work(0..<1).isEmpty,d.book.parts[0].shots.map(\.status).joined(separator:" / "))
    let jobs=Project.read()
    let pair=d.book.parts[0].shots.compactMap{r in jobs.first{$0.id==r.media?.job}}
    // 正式调度的 F2.2 先比较两张候选引导图，选定后只提交一次视频。
    precondition(pair.count==2)
    for job in pair {
        let calls=job.workflowCalls ?? []
        precondition(job.completed && calls.count==3)
        precondition(calls.prefix(2).allSatisfy{$0.delivery?.kind==QwenStill.node && $0.samplingSteps==25 && $0.delivery?.negative==QwenStill.defects && $0.frames==nil})
        precondition(calls.last?.delivery?.kind==H3Inputs.node && calls.last?.frames==124)
    }
    precondition(pair[0].drawsRefStart && pair[1].drawsEnd && pair[1].anchorsStart)
    precondition(pair[1].endGuide?.index==119 && pair[1].endGuide?.file==pair[1].board(0))
    precondition(d.book.parts[0].shots[1].media?.guidedEnd==true && d.book.parts[0].spent==2)
    d.book.automaticDispatch=false
    precondition(d.book.work(0..<1).isEmpty)
    if let path=ProcessInfo.processInfo.environment["ZJ_REFERENCE_CATALOG"] {
        let cat=Catalog(nodes:try obj(Data(contentsOf:URL(fileURLWithPath:path))))
        for job in pair {try cat.validate(job.boardGraph())}
        try EndGuide(file:actor,index:0).validate(cat,frames:124,opening:true)
        try pair[1].endGuide!.validate(cat,frames:124)
    }
    print("PASS simulated Qwen guided opening + H3 references, actual cut frame extraction, guided ending + two H3 anchors")
    let source=ShotSource(pair[1])!
    let reuse=try await source.fork(text:source.prompts,selected:[0],redraw:[])
    precondition(reuse.drawsEnd && reuse.boardReady==true && reuse.endGuide?.file==reuse.board(0))
    let redraw=try await source.fork(text:["新动作"],selected:[0],redraw:[0])
    precondition(redraw.drawingFrame && redraw.dispatchInfo?.text?.contains("新动作")==true)
    precondition(redraw.dispatchInfo?.inputs?.first==redraw.picture && redraw.endGuide?.file != pair[1].board(0))
    print("PASS guided retake reuse or redraw, separate files and stable signatures across switch changes")
}
