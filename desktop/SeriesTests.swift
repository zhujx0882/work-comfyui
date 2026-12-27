import AVFoundation
import SwiftUI

@MainActor func testDirector(_ c:Client,_ cat:Catalog,_ p:Project)async throws {
    let wave:[Double?]=[0,0,0,0,0,0,0.4,0.5,0.2,0,0,0]
    precondition(Cinema.delay(wave,length:5)==4)
    precondition(Cinema.delay([nil,nil,nil],length:2)==nil)
    precondition(Cinema.window([-20,5,8,6,-20],3)==1)
    let identity=ArtItem(name:"林舟")
    let testShot=Reel(refs:[identity.id])
    do {
        let location=ArtItem(kind:"场景",name:"山门"),obj=ArtItem(kind:"道具",name:"枪"),voice=ArtItem(kind:"声线",name:"画外人")
        let outfit=ArtItem(kind:"造型",name:"夜行衣"),old=ArtItem(kind:"造型",name:"夜行衣",version:0)
        let second=Reel(refs:[identity.id,location.id,obj.id,voice.id])
        var all=Drama(parts:[Chapter(shots:[testShot]),Chapter(shots:[second])],art:[identity,location,obj,voice,old,outfit])
        let plan=try all.libraryPlan(budget:4)
        precondition(plan.map(\.id)==[identity.id,location.id,obj.id,outfit.id])
        all.art[1].locked=true
        do { _=try all.libraryPlan(budget:4);fatalError("locked location ignored") } catch is Issue {}
        all.art[1].locked=false
        all.parts[1]=Chapter(script:"后半集")
        do { _=try all.libraryPlan(budget:4);fatalError("unplanned second episode ignored") } catch is Issue {}
        print("PASS library cross-episode deduplication, no voice images, obsolete designs, locked and missing episodes")
    }
    do {
        var one=Reel(scene:"1-1 工作台",refs:[identity.id])
        one.continuity=Continuity(next:"手保持原位")
        let two=Reel(scene:"1-1 工作台（续）",refs:[identity.id])
        var story=Drama(parts:[Chapter(shots:[one,two])],art:[identity],multi:true,sceneLock:true)
        precondition(story.bridgePending([(0,0),(0,1)])==1 && story.parts[0].shots[1].tail)
        story.parts[0].shots[0].continuity?.next="硬切至另一机位"
        precondition(story.bridgePending([(0,1)])==1 && !story.parts[0].shots[1].tail)
        story.parts[0].shots[0]=one
        story.parts[0].shots[1].autoTail=false
        precondition(story.bridgePending([(0,1)])==0)
        story.parts[0].shots[1]=two
        story.parts[0].shots[1].job=UUID()
        precondition(story.bridgePending([(0,1)])==0)
        story.parts[0].shots[1]=two
        story.parts[0].shots[1].refs=[]
        precondition(!story.canBridge(0,1))
        story.parts[0].shots[1]=two
        story.parts[0].shots[1].scene="1-2 地铁"
        precondition(!story.canBridge(0,1))
        print("PASS tail continuity, explicit cuts, manual overrides, jobs and cast boundaries")
    }
    let locked=Drama(art:[identity],lockCast:true)
    do{try locked.checkIdentity(testShot);fatalError("missing reference accepted")}catch is Issue{}
    precondition(locked.filmGuide(testShot).contains("林舟"))
    print("PASS voice timing, motion selection and identity guard")
    let s=Studio(),d=Director()
    s.client=c;s.catalog=cat;s.ready=true;s.key="mock";s.testWriter=c;s.selectWriter("deepseek-flash")
    s.instanceID="";s.boundID=""
    precondition(d.all && d.range==d.book.parts.indices)
    var chapters=Drama.split("归航\n第1集 逆风\n跑步\n第二集 灯塔\n回家",long:false)
    precondition(chapters.count==2 && chapters[0].script.contains("归航"))
    for i in chapters.indices{chapters[i].seconds=5}
    try d.open(Drama(title:"归航",parts:chapters),new:true)
    precondition(d.all && d.range==0..<2)
    d.episode=1;d.all=false
    precondition(d.range==1..<2)
    d.first=2;d.last=2
    try d.resumeProject(d.book)
    precondition(d.episode==1 && d.all && d.range==0..<2)
    d.book.parts.append(Chapter())
    precondition(d.range==0..<3)
    d.book.parts.removeLast()
    d.all=false;d.first=2;d.last=2
    try d.open(d.book)
    precondition(d.all && d.range==0..<2 && d.last==0)
    print("PASS all episodes by default, single selection, same project resume, append and reopen")
    do {
        let prop=ArtItem(kind:"道具",name:"风筝"),place=ArtItem(kind:"场景",name:"栈桥",detail:"大雾")
        var clip=Reel(scene:"1-1 特写",prompt:"red kite\n对白：别急",refs:[prop.id])
        clip.firstFrame=URL(fileURLWithPath:"Assets/Studio.png")
        let shots=[Reel(scene:"1-1 海边",refs:[place.id]),clip,Reel(scene:"1-10 海边")]
        let old=d.book
        d.book=Drama(parts:[Chapter(shots:shots)],art:[prop,place],multi:true,sceneLock:true)
        precondition(d.book.group(0,1)==[0,1])
        let guide=d.book.sceneGuide(0,1)
        precondition(guide.contains("禁止人物") && guide.contains("大雾"))
        let job=try await d.makeJob(s,0,1)
        precondition(job.mode=="首帧视频" && job.shots==["red kite"] && job.picture==clip.firstFrame?.path)
        let before=d.book.fingerprint(0,1)
        clip.camera=[CameraKey(frame:5,zoom:1,x:0,y:0),CameraKey(frame:15,zoom:3,x:1,y:1)]
        precondition(clip.point(10).zoom==2 && clip.point(2).zoom==1 && clip.point(22).zoom==3)
        clip.dialogueDelay=50
        let line=DubLine(text:"a",file:clip.firstFrame!,key:"",offset:24,frames:30)
        precondition(clip.speechWindow(line,1)==30..<54)
        d.book.parts[0].shots[1]=clip
        precondition(d.book.fingerprint(0,1)==before)
        d.book.parts[0].shots[1].exclude="杂色"
        precondition(d.book.fingerprint(0,1) != before)
        d.book=old
        print("PASS scene group / first frame / camera / voice window")
    }
    precondition(d.all && !d.trial && !d.sceneOnly && d.autoExport)
    precondition(d.book.boards && d.book.limit==100 && d.book.retry)
    var legacy=Drama(boards:false,parts:chapters,limit:12,retry:false)
    legacy.batchDefaultsApplied=nil
    var pending=legacy
    pending.parts[0].shots=[Reel(job:UUID())]
    pending.applyBatchDefaults()
    precondition(!pending.boards)
    legacy.applyBatchDefaults()
    precondition(legacy.boards && legacy.limit==100 && legacy.retry)
    legacy.boards=false;legacy.limit=7;legacy.retry=false
    legacy.applyBatchDefaults()
    precondition(!legacy.boards && legacy.limit==7 && !legacy.retry)
    d.trial=true;d.sceneOnly=true;d.autoExport=false
    try d.resumeProject(d.book)
    precondition(!d.trial && !d.sceneOnly && d.autoExport)
    print("PASS shooting defaults, legacy migration, pending shot protection and manual overrides")
    d.book.boards=false
    try await d.extract(s);try await d.plan(s)
    precondition(d.jobs.count==2)
    d.trial=true
    precondition(d.book.art.count==3 && d.jobs.count==1)
    d.book.parts[0].shots[0].refs=[d.book.art[0].id]
    d.book.parts[1].shots[0].tail=true
    try await d.run(s)
    precondition(d.book.art.allSatisfy{!$0.needsStandard && d.book.lastCheck($0.id)?.result.approved==true})
    precondition(d.book.parts[1].shots[0].takes.isEmpty)
    print("PASS single shot prepares the whole library before filming, later episode remains unshot")
    precondition(d.book.fresh(0,0),d.book.parts[0].shots[0].status)
    let reloaded=Director()
    precondition(reloaded.book==d.book)
    d.trial=false
    try await d.run(s)
    precondition(d.book.fresh(1,0),d.book.parts[1].shots[0].status)
    do {
        let source=d.book, look=Looks.presets[1].1
        let preview=try await d.previewLook(s,look,0,0)
        precondition(FileManager.default.fileExists(atPath:preview.path) && d.book==source)
        var updates=[String]()
        let freshConnection=try Client(c.root.absoluteString,"mock")
        let observation=s.$status.sink{updates.append($0)}
        _=try await s.uploadImage(freshConnection,preview,"传输测试")
        try await Task.sleep(for:.milliseconds(100))
        observation.cancel()
        precondition(updates.contains{$0.contains("等待网关确认")} && s.status.contains("网关已确认"))
        print("PASS reference upload sent and gateway acknowledgment stages")
        try await freshConnection.inputs.warm(freshConnection,preview)
        let first=try await freshConnection.inputs.stage(freshConnection,preview)
        precondition(first.1)
        _=try await c.get("clear-inputs")
        let replaced=try await freshConnection.inputs.stage(freshConnection,preview)
        precondition(!replaced.1 && first.0 != replaced.0)
        let different=try Client(c.root.absoluteString,"mock")
        async let left=different.inputs.stage(different,preview)
        async let right=different.inputs.stage(different,preview)
        let both=try await (left,right)
        precondition(both.0.0==both.1.0 && both.0.1 != both.1.1 && both.0.0 != replaced.0)
        var bytes=try Data(contentsOf:preview)
        let changeFile=preview.deletingLastPathComponent().appendingPathComponent("new-input.png")
        bytes.append(0);try bytes.write(to:changeFile)
        let changed=try await freshConnection.inputs.stage(freshConnection,changeFile)
        precondition(!changed.1 && changed.0 != replaced.0)
        print("PASS input reuse, reset, connection isolation, changed bytes and coalescing")
        let oldPreview=Project.read().first{$0.finalURL==preview}!
        d.book.lookJob=oldPreview.id
        try d.save()
        let beforeRecovery=try await c.get("counts")["posts"] as! Int
        do { _=try await d.previewLook(s,"水彩",0,0);fatalError("错误小样") }
        catch is Issue {}
        let afterRecovery=try await c.get("counts")["posts"] as! Int
        precondition(d.book==source && beforeRecovery==afterRecovery)
        print("PASS v4 changed draft recovers original sample without posting")
        let change=source.lookPlan(.shot,0,0,look)
        var draft=try source.edition(change,change.primary)
        draft.sceneSelection=change.primary
        try d.open(draft,new:true)
        try d.save()
        let resumed=try DramaDB.list(draft.id).first
        precondition(resumed?.sceneSelection==change.primary)
        let prior=try await c.get("counts")["posts"] as! Int
        try await d.run(s,rows:draft.work(0..<2))
        let total=try await c.get("counts")["posts"] as! Int
        precondition(total==prior+1 && d.book.work(0..<2).isEmpty)
        precondition(d.book.parts[1].shots[0].choice==source.parts[1].shots[0].choice)
        precondition(d.book.parts[0].shots[0].media?.styleUsed==look)
        try d.open(source);d.trial=false;d.all=true
        print("PASS v4 Qwen preview and precisely one H3 submission with linked original preserved")
    }
    d.first=2;d.last=2
    precondition(d.range==1..<2)
    d.first=1;d.last=0
    d.book.cap=2
    do {try d.reserve(0);fatalError("cap bypass")}catch is Issue{}
    d.book.cap=0;d.book.perChapter=1
    do {try d.reserve(0);fatalError("episode cap bypass")}catch is Issue{}
    d.book.perChapter=0
    d.book.art[0].detail+=" 暂改"
    precondition(d.jobs.count==2)
    d.book.art[0].detail.removeLast(3)
    print("PASS budget caps and tail dependencies")
    let count=try await c.get("counts")["posts"] as! Int
    try await d.saveForTest(c,s,count)
    d.book.art[0].detail+=" 新造型"
    precondition(d.jobs.count==2)
    d.book.parts[0].shots[0].caption="别急，我还在呢。"
    d.book.parts[0].shots[0].start=24
    d.book.parts[1].shots[0].end=72
    d.book.parts[1].fade=true
    d.book.parts[1].music=p.finalURL
    let file=try await SeriesMix.export(d.book,0..<2,burn:true)
    let asset=AVURLAsset(url:file)
    let duration=try await asset.load(.duration).seconds
    let audio=try await asset.loadTracks(withMediaType:.audio)
    precondition(abs(duration-7)<0.09 && !audio.isEmpty)
    let srt=try String(contentsOf:file.deletingLastPathComponent().appendingPathComponent("字幕.srt"),encoding:.utf8)
    precondition(srt.contains("00:00:04,000") && srt.contains("我还在呢"))
    print("PASS director two chapters, shared assets, tail, SQLite, mix, 7s, caption, fade, SRT")
    let window=NSWindow(contentRect:NSRect(x:0,y:0,width:760,height:820),styleMask:[.titled],backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    for i in 0...3 {
        d.step=i
        let view=NSHostingView(rootView:ScrollView{DirectorView(d:d,s:s)})
        window.contentView=view;view.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(160))
        window.contentView=nil
    }
    window.close()
    print("PASS director 4 panels")
    let src=ShotSource(p)!
    var old=Drama()
    old.importSource(src)
    precondition(old.work(0..<1).isEmpty)
    let part=Chapter(seconds:600,shots:(0..<120).map{Reel(prompt:"shot \($0)")})
    let long=Drama(long:true,parts:(0..<3).map{_ in Chapter(seconds:600,shots:part.shots.map{Reel(prompt:$0.prompt)})})
    precondition(long.work(0..<3).count==360 && long.parts.reduce(0){$0+$1.frames}==43200)
    print("PASS 30 minute plan and legacy import")
    let faulty=Director()
    try faulty.open(Drama(boards:false,parts:[Chapter(shots:[Reel(prompt:"test recovery")])],retry:true),new:true)
    var broken=Project(address:c.root.absoluteString,shots:["failed"],width:1280,mode:"文生视频")
    broken.directorKey=faulty.book.fingerprint(0,0)
    broken.receipt="eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee"
    try broken.save()
    faulty.book.parts[0].shots[0].job=broken.id
    try await faulty.run(s)
    precondition(faulty.book.parts[0].spent==1 && faulty.book.fresh(0,0))
    let blocked=Director(),unknown=UUID()
    try blocked.open(Drama(boards:false,parts:[Chapter(shots:[Reel(prompt:"blocked",job:unknown),Reel(prompt:"dependent tail",tail:true),Reel(scene:"new scene",prompt:"independent shot")])]),new:true)
    let beforeBlock=try await c.get("counts")["posts"] as! Int
    do {
        try await blocked.run(s,rows:[(0,0),(0,1),(0,2)])
        fatalError("lost job not reported in batch summary")
    }catch let issue as Issue {precondition(issue.text.contains("任务记录缺失"))}
    let afterBlock=try await c.get("counts")["posts"] as! Int
    let savedShots=Director().book.parts[0].shots
    precondition(afterBlock==beforeBlock+1 && savedShots[0].job==unknown && savedShots[0].takes.isEmpty)
    precondition(savedShots[1].job==nil && savedShots[1].takes.isEmpty && savedShots[1].status.contains("等待接镜"))
    precondition(savedShots[2].job==nil && savedShots[2].takes.count==1 && blocked.book.fresh(0,2))
    precondition(!s.directing && s.active==nil && s.shotBatch?.ended != nil)
    print("PASS missing job and dependent tail preserved, only the independent shot submitted")
    print("PASS confirmed error retry and reservation")
    try await testVoices(old,c)
    try await testAutomatic(s,c)
    try await testStoryLinks(c,p.finalURL)
    try await testCastRecovery(c,cat)
    for mode in ["快速成片","长视频","连续短剧"] {
        let demo=Director()
        try demo.newFilm(mode,script:"第1集 林舟出发\n第2集 林舟归航")
        precondition(demo.all && demo.range==demo.book.parts.indices)
        demo.trial=false;precondition(demo.options.individual)
        demo.book.style=Looks.presets[1].1+" MOCK_SINGLE_REFERENCE"
        for e in demo.book.parts.indices {demo.book.parts[e].seconds=5}
        try await demo.extract(s)
        try await demo.plan(s)
        let actor=demo.book.art.firstIndex{$0.name=="林舟"}!
        demo.book.art[actor].speaker=SoundStage.local.first{$0 != "Tingting"};demo.book.art[actor].automaticVoice=false
        let role=demo.book.art[actor].id
        for e in demo.book.parts.indices {
            demo.book.parts[e].shots[0].refs=[role]
            demo.book.parts[e].shots[0].speakerID=role
            demo.book.parts[e].shots[0].caption="我还在呢"
        }
        if mode=="连续短剧" {
            var stage=demo.options
            stage.stopAfter = .plan
            try await demo.autoFilm(s,confirmed:stage)
            precondition(demo.book.art[actor].image==nil && demo.book.exports.isEmpty)
            stage.stopAfter = .assets
            stage.pictures=1
            do { try await demo.autoFilm(s,confirmed:stage);fatalError("partial library budget") }
            catch let error as Issue {precondition(error.text.contains("全剧还需"))}
            precondition(demo.book.art.allSatisfy{$0.image==nil && $0.pendingImage==nil})
            stage.pictures=6
            try await demo.autoFilm(s,confirmed:stage)
            precondition(demo.book.libraryStandards.count==3 && demo.book.libraryStandards.allSatisfy{!$0.needsStandard})
            print("PASS library budget gate and complete actor, location and prop readiness")
            precondition(demo.book.art[actor].image != nil && demo.book.parts.allSatisfy{$0.shots[0].takes.isEmpty})
            stage.stopAfter = .video
            try await demo.autoFilm(s,confirmed:stage)
            precondition(demo.book.exports.isEmpty && demo.book.parts.allSatisfy{$0.shots[0].accepted && $0.shots[0].voice==nil && $0.music==nil})
            print("PASS stop at plan, assets, inspected footage without premature export")
        }
        try await demo.autoFilm(s)
        precondition(demo.book.art[actor].image != nil)
        precondition(demo.book.exports.count==demo.book.parts.count)
        for e in demo.book.parts.indices {
            let reel=demo.book.parts[e].shots[0]
            precondition(reel.accepted && reel.voice != nil && reel.refs==[role])
            let table=demo.book.exports[e].deletingLastPathComponent().appendingPathComponent("片段分镜表-24fps.csv")
            let csv=try String(contentsOf:table,encoding:.utf8)
            precondition(csv.contains(reel.choice!.uuidString))
            let a=AVURLAsset(url:demo.book.exports[e])
            let tracks=try await a.loadTracks(withMediaType:.audio)
            let seconds=try await a.load(.duration).seconds
            precondition(!tracks.isEmpty && abs(seconds-5)<0.1)
        }
        if mode=="连续短剧" {
            let prior=demo.book.exports
            precondition(prior.count==2 && demo.book.episodeCuts?.count==2)
            try await demo.autoFilm(s)
            precondition(demo.book.exports==prior)
            demo.book.parts[1].musicLevel=0.09
            try await demo.autoFilm(s)
            precondition(demo.book.exports.count==3)
            demo.options.individual=false
            try await demo.autoFilm(s)
            precondition(demo.book.exports.count==4)
            let duration=try await AVURLAsset(url:demo.book.exports.last!).load(.duration).seconds
            precondition(abs(duration-10)<0.1)
            print("PASS episode delivery resume, selective remix and full collection")
            demo.book.parts[0].musicLevel=0.12
            let missing=UUID()
            demo.book.parts[1].shots[0].job=missing
            do {
                try await demo.shootBatch(s,rows:[(1,0)],inspect:false,episodeBurn:true)
                fatalError("missing receipt should prevent second delivery")
            }catch let error as Issue {
                precondition(error.text.contains("第 2 集第 1 镜") && error.text.contains("任务记录缺失"),error.text)
            }
            precondition(demo.book.exports.count==5 && demo.book.parts[1].shots[0].job==missing)
            let stored=try DramaDB.list(demo.book.id).first
            precondition(stored?.exports==demo.book.exports && stored?.episodeCuts==demo.book.episodeCuts)
            demo.book.parts[0].musicLevel=0.11
            let paused=EpisodeQueue(burn:true,inspect:false)
            await paused.prepare(demo,s,0)
            demo.stop=true
            await paused.tail?.value
            demo.stop=false
            precondition(demo.book.exports.count==5 && paused.delivered==0)
            print("PASS manual resume saves ready episode despite later missing receipt, pause skips queued cut")
        }
        print("PASS v4 mode",mode,"shared cast, voice, shot review and exports",demo.book.exports.count)
    }
    try await testLongTakes(c,cat,p)
}

@MainActor func testLongTakes(_ client:Client,_ catalog:Catalog,_ sample:Project)async throws {
    for seconds in 1...600 {
        for dynamic in [true,false] {
            let n=Chapter(seconds:seconds).plannedCount(dynamic)
            var shots=(0..<n).map{Reel(weight:$0.isMultiple(of:2) ? 1:5)}
            Reel.retime(&shots,frames:seconds*24)
            precondition(shots.reduce(0){$0+$1.frames}==seconds*24)
            precondition(shots.allSatisfy{$0.frames<=360 && $0.frames>=24})
            if seconds>=20 || (10...15).contains(seconds) {precondition(shots.allSatisfy{$0.frames>=240})}
        }
    }
    do {
        let chapter=Chapter(script:"RECOVER_INITIAL",seconds:96)
        let spans=(0..<8).map{($0*12)..<($0*12+12)}
        var prefix=[Reel](),retries=[Int]()
        do {
            _=try await client.directShots(chapter,context:"",art:[],model:"mock",timeline:spans,checkpoint:{prefix=$0}){a,_ in if a==3 {throw CancellationError()}}
            preconditionFailure("pause ignored")
        } catch is CancellationError {}
        precondition(prefix.count==2)
        let draft=WritingDraft(key:"x",guide:"x",partial:prefix)
        let cached=try JSONDecoder().decode(WritingDraft.self,from:JSONEncoder().encode(draft))
        let restored=try await client.directShots(chapter,context:"",art:[],model:"mock",timeline:spans,resume:cached.partial!,recover:{_,_,n,_ in retries.append(n)}){a,_ in precondition(a>=3)}
        precondition(restored.map(\.scene)==(1...8).map{"scene"+String($0)} && restored.allSatisfy{$0.frames==288})
        precondition(retries==[1,2] && restored.first?.id==prefix.first?.id)
        print("PASS initial board truncation, pause, saved prefix, malformed late row, reversed IDs, fenced JSON, 8 ordered shots")
        var calls=0
        do {
            _=try await client.directShots(Chapter(script:"INVALID_INITIAL",seconds:10),context:"",art:[],model:"mock"){_,_ in calls+=1}
            preconditionFailure("accepted incomplete reply")
        } catch let e as Issue {precondition(calls==4 && e.text.contains("收到 0 镜"))}
        print("PASS bounded initial retries on missing shots")
    }
    let script=try await client.directShots(Chapter(script:"旅行",seconds:60),context:"",art:[],model:"mock",dynamic:true){_,_ in}
    precondition(script.count==5 && script.allSatisfy{$0.frames==288})
    precondition((10...15).map(H3Timing.length)==[243,277,294,328,345,362])
    print("PASS 1-600 second plans, weighted allocation, 60 second storyboard and H3 frame grid")
    let file=URL(fileURLWithPath:"dist/mock-h3-15-\(ProcessInfo.processInfo.processIdentifier).mp4")
    defer{try? FileManager.default.removeItem(at:file)}
    try await Film.assemble(Array(repeating:sample.clip(0),count:3),width:1280,seconds:15,destination:file)
    let session=Studio(),director=Director()
    session.key="mock";session.testWriter=client;session.selectWriter("deepseek-flash")
    session.client=client;session.catalog=catalog;session.ready=true;session.boundID="";session.instanceID=""
    let picture=URL(fileURLWithPath:"Assets/Studio.png")
    let role=ArtItem(name:"林舟",image:picture)
    let takes=[Reel(prompt:"MOCK_LONG_10",end:240),Reel(prompt:"MOCK_LONG_12",end:288,firstFrame:picture,lastFrame:picture),
               Reel(prompt:"MOCK_LONG_15",end:360,refs:[role.id],lastFrame:picture)]
    try director.open(Drama(title:"长镜测试",boards:false,parts:[Chapter(seconds:37,shots:takes)],art:[role],multi:true),new:true)
    director.trial=false
    try await director.run(session)
    for (i,target) in [10,12,15].enumerated() {
        let reel=director.book.parts[0].shots[i]
        precondition(director.book.fresh(0,i),reel.status)
        guard let item=session.jobs.first(where:{$0.id==reel.media?.job}),let source=ShotSource(item) else{fatalError("missing long take")}
        let span=try await AVURLAsset(url:item.finalURL).load(.duration).seconds
        precondition(abs(span-Double(target))<0.045 && source.seconds==target && source.originalCuts[0].end==target*24)
        precondition(item.nativeFrames==H3Timing.length(target))
        precondition(item.workflowCalls?.last?.samplingSteps==8)
        precondition(item.workflowCalls?.last?.adapters==[target==15 ? Catalog.ref8:Catalog.first8])
        precondition((try? Catalog(nodes:[:]).validateDuration(item))==nil)
        if target==15 {
            let next=try await source.fork(text:source.prompts,selected:[0],redraw:[])
            precondition(next.nativeFrames==362 && next.totalSeconds==15 && next.endGuide?.index==359)
            let shorter=try await source.fork(text:source.prompts,selected:[0],redraw:[],cuts:[ShotCut(index:0,end:300)])
            precondition(shorter.endGuide?.index==299 && source.base.endGuide?.index==359)
        }
    }
    let output=try await SeriesMix.export(director.book,0..<1,burn:false,root:Project.library)
    let duration=try await AVURLAsset(url:output).load(.duration).seconds
    precondition(abs(duration-37)<0.045)
    let first=director.book.parts[0],project=director.book.id
    precondition(director.book.usedArt(first)==[role.id])
    precondition(director.book.exportChapters(output)==[first.id])
    let target=ResourceTarget(director.book,0,1)
    director.book.parts.insert(Chapter(name:first.name),at:0)
    director.book.parts[1].shots.swapAt(0,1)
    try director.locate(project,first.id,target.id,step:2)
    precondition(director.episode==1 && director.focus==0 && director.step==2 && !director.all)
    try await director.shootOne(session,target)
    let revised=director.book.parts[1]
    precondition(revised.shots.map{$0.takes.count}==[2,1,1] && revised.shots[0].takes.first?.id==target.choice)
    do {try await director.shootOne(session,target);fatalError("stale retake")}catch is Issue{}
    precondition(director.book.exportChapters(output)==[first.id])
    print("PASS linked assets, chapter export identity, reordered shots, isolated single retake, old take retained")
    print("PASS simulated text, first-frame and reference H3, 10+12+15 seconds, long retake and 37 second export")
}

@MainActor extension Director {
    func saveForTest(_ c:Client,_ s:Studio,_ count:Int)async throws {
        var resumed=Project(address:c.root.absoluteString,shots:["resume"],width:1280,mode:"文生视频")
        resumed.directorKey=book.fingerprint(0,0);resumed.receipt=UUID().uuidString
        try resumed.save()
        book.parts[0].shots[0].job=resumed.id
        try save()
        trial=true
        try await run(s)
        trial=false
        let posts=try await c.get("counts")["posts"] as! Int
        precondition(posts==count && book.parts[0].shots[0].takes.count==2)
        precondition(jobs.count==1 && jobs.first?.0==1)
        let original=book.parts[0].shots[0].takes[0].id
        book.parts[0].shots[0].choice=original
        precondition(jobs.isEmpty)
        print("PASS existing receipt reconciled without resubmission")
    }
}

@MainActor private func testAutomaticRepair()async throws {
    var inspections=0
    try await Recovery.shared.retry(.review,"补充报告") {
        inspections+=1
        if inspections==1 {throw Issue("图片质检缺少服装、画风或视角结论，未准入")}
    }
    precondition(inspections==2)
    precondition(Recovery.Step.review.reason(Issue("镜头身份评分异常")) != nil)
    for msg in ["图片质检中断或素材已变化，未准入","身份评分低于 85 分","图片质检缺少原图","已确认多脸","鉴权失败"] {
        precondition(Recovery.Step.review.reason(Issue(msg))==nil)
    }
    print("PASS recheck incomplete visual reports without retrying rejected or changed assets")
    var gateway=Recovery.GatewayRecovery()
    precondition(!gateway.shouldRefresh(URLError(.timedOut),eligible:false))
    precondition(!gateway.shouldRefresh(URLError(.timedOut),eligible:true))
    precondition(!gateway.shouldRefresh(Issue("鉴权失败"),eligible:true))
    precondition(!gateway.shouldRefresh(URLError(.networkConnectionLost),eligible:true))
    precondition(gateway.shouldRefresh(URLError(.cannotConnectToHost),eligible:true))
    precondition(!gateway.shouldRefresh(URLError(.timedOut),eligible:true))
    precondition(!gateway.shouldRefresh(URLError(.timedOut),eligible:true))
    var readCount=0
    let _=try await Recovery.shared.retry(.preflight,"恢复队列") {
        readCount+=1
        return try Recovery.validateQueue(readCount==1 ? [:]:["queue_running":[],"queue_pending":[]])
    }
    precondition(readCount==2)
    var fetchCount=0
    try await Recovery.shared.retry(.download,"同一文件") {
        fetchCount+=1
        if fetchCount==1 {throw Issue("服务返回 HTTP 404，文件暂未就绪")}
    }
    precondition(fetchCount==2 && Recovery.Step.writing.reason(Issue("服务返回 HTTP 404，模型不可用"))==nil)
    print("PASS bounded gateway reset, incomplete queue and same receipt file recovery")
    let a=ArtItem(kind:"道具",name:"墨蓝布卷/墨蓝布"),b=ArtItem(kind:"道具",name:"墨蓝真丝布卷")
    let actor=ArtItem(name:"沈绫")
    let original=#"@[墨蓝布卷/墨蓝布] [0%] unroll @[墨蓝布卷\/墨蓝布] [25%] hold"#
    let caption=#"保留原对白 @[墨蓝布卷\/墨蓝布] [0％]"#
    let shot=Reel(prompt:original+"\n对白："+caption,caption:caption,refs:[a.id])
    let story=Drama(parts:[Chapter(shots:[shot])],art:[a,b,actor])
    let (fixed,notes)=try await story.repairedShot(0,0){_ in fatalError("unnecessary model call")}
    var expected=shot
    expected.prompt=original.replacingOccurrences(of:#"\/"#,with:"/")+"\n对白："+caption
    precondition(fixed==expected && notes.count==1)
    let render=try ShotCues.render(fixed.prompt,assets:[a],refs:[a],offset:0,end:shot.end)
    precondition(render.components(separatedBy:"<Picture 1>").count==3 && render.hasSuffix(caption))
    let typed=Reel(prompt:#"＠【角色：沈绫】 [ 0％ ] hold @[道具|墨蓝布卷\u002f墨蓝布] ［35％］ tilt"#,refs:[a.id])
    var other=story
    other.parts[0].shots=[typed]
    let (mapped,_)=try await other.repairedShot(0,0){_ in fatalError()}
    precondition(mapped.prompt=="@[角色｜沈绫] [0%] hold @[道具｜墨蓝布卷/墨蓝布] [35%] tilt" && mapped.refs==[a.id,actor.id])
    let exact=ArtItem(kind:"道具",name:#"墨蓝布卷\/墨蓝布"#)
    other.art.append(exact)
    let verbatim=Reel(prompt:#"@[墨蓝布卷\/墨蓝布]"#,refs:[a.id,exact.id])
    other.parts[0].shots=[verbatim]
    let (kept,changes)=try await other.repairedShot(0,0){_ in fatalError()}
    precondition(kept==verbatim && changes.isEmpty)
    print("PASS escaped slash, exact literal, typed asset, percent syntax, picture order and untouched dialogue")

    let spear=ArtItem(kind:"道具",name:"长枪",detail:"长枪（沈绫）：红缨")
    let cuff=ArtItem(kind:"道具",name:"黑色护腕",detail:"黑色护腕（唐小满→沈绫）：右腕")
    let propShot=Reel(prompt:"@[长枪（沈绫）] [0%] @[道具|黑色护腕(唐小满→沈绫)]",refs:[spear.id])
    var props=Drama(parts:[Chapter(shots:[propShot])],art:[spear,cuff])
    let (cleaned,_)=try await props.repairedShot(0,0){_ in fatalError()}
    precondition(cleaned.prompt=="@[长枪] [0%] @[黑色护腕]" && cleaned.refs==[spear.id,cuff.id])
    props.parts[0].shots=[cleaned]
    let (twice,changes2)=try await props.repairedShot(0,0){_ in fatalError()}
    precondition(twice==cleaned && changes2.isEmpty)
    for bad in ["长枪（他人）","黑色护腕（沈绫→唐小满）","角色｜长枪（沈绫）","长枪（沈绫）"] {
        props.parts[0].shots=[Reel(prompt:"@["+bad+"]")]
        if bad=="长枪（沈绫）"{props.art.append(ArtItem(kind:"道具",name:"长枪",detail:spear.detail))}
        do{_=try await props.repairedShot(0,0){_ in fatalError()};fatalError("unsafe prop match")}catch is Issue{}
    }
    let literal=ArtItem(kind:"道具",name:"长枪（沈绫）")
    props.art.append(literal)
    let (sameToken,_)=try await props.repairedShot(0,0){_ in fatalError()}
    precondition(sameToken.refs==[literal.id] && sameToken.prompt=="@[长枪（沈绫）]")
    let appliance=ArtItem(kind:"道具",name:"电饭锅")
    let audioShot=Reel(prompt:"@[电饭锅]",caption:"电饭锅：米饭煮好了。",refs:[appliance.id])
    var audioBook=Drama(parts:[Chapter(script:"电饭锅忽然说话：“米饭煮好了。”",shots:[audioShot])],art:[appliance])
    var unsupported=audioBook
    unsupported.parts[0].script="电饭锅忽然说话：“保温中。”"
    do{_=try unsupported.castEnsemble(local:["test"]);fatalError("mismatched device speech")}catch is Issue{}
    _=try audioBook.castEnsemble(local:["test"])
    _=try audioBook.castEnsemble(local:["test"])
    let devicePart=try audioBook.partsForSpeech(audioShot)
    precondition(audioBook.art.count==2 && audioBook.art[1].kind=="声线" && devicePart.first?.who==audioBook.art[1].id && audioBook.visualAssets(audioShot)==[appliance])
    print("PASS explicit device speech, disjoint visual and voice assets, no invented dialogue")
    print("PASS exact prop ownership, transfer, UUID, duplicate, literal precedence and idempotence")
    let director=Director(),studio=Studio()
    director.book=story
    var settings=FilmOptions()
    settings.stopAfter = .plan;settings.repairBindings=false
    try await director.autoFilm(studio,confirmed:settings)
    precondition(director.book.parts[0].shots[0]==expected && studio.repairTarget==nil && director.step==2)
    let saved=director.book
    try await director.autoFilm(studio,confirmed:settings)
    precondition(saved==director.book)
    let bad=Reel(prompt:"@[同名布]",refs:[])
    let duplicate=ArtItem(kind:"道具",name:"同名布")
    director.book.art += [duplicate,ArtItem(kind:"道具",name:"同名布")]
    director.book.parts[0].shots=[shot,bad]
    do {try await director.autoFilm(studio,confirmed:settings);fatalError("ambiguous binding accepted")}catch is Issue{}
    precondition(director.book.parts[0].shots==[expected,bad] && studio.repairTarget?.shot==bad.id)
    precondition(studio.repairTarget?.part==director.book.parts[0].id && studio.repairTarget?.book==director.book.id)
    director.book=story
    let previous=Recovery.shared.enabled
    Recovery.shared.enabled=false
    defer {Recovery.shared.enabled=previous}
    try await director.inspectBindings(studio,rows:[(0,0)],enabled:false)
    precondition(director.book==story)
    try await director.inspectBindings(studio,rows:[(0,0)],enabled:false,manual:true)
    precondition(director.book.parts[0].shots[0]==expected)
    print("PASS automatic local repair without writer, second pass unchanged, precise target and manual recovery")

    let center=Recovery()
    for step:Recovery.Step in [.preflight,.inputRead,.assets,.reference] {
        var calls=0
        try await center.retry(step,"模拟步骤"){
            calls+=1
            if calls==1 {
                if step == .assets || step == .reference {throw InvalidWriting("输出被截断")}
                throw URLError(.timedOut)
            }
        }
        precondition(calls==2 && center.events.first?.result=="已恢复")
        calls=0
        do {try await center.retry(step,"回执未知"){()throws->Void in calls+=1;throw Issue("未收到明确回执")};fatalError()}catch{precondition(calls==1)}
    }
    center.recordStop(Issue("检查密钥 PRIVATE"),stage:"自动制作")
    precondition(center.events.first?.result=="需确认" && center.events.first?.action.contains("PRIVATE")==false)
    print("PASS bounded recovery for extraction, references, preflight and image reads without resubmission")
}

@MainActor func testAutomatic(_ s:Studio,_ c:Client)async throws{
    try await testAutomaticRepair()
    do {
        let shot=Reel(prompt:"[0%] stand [35%] offer [35%] take [70%] stop\n对白：私人对白",end:288)
        let story=Drama(parts:[Chapter(shots:[shot])])
        let (corrected,notes)=try await story.repairedShot(0,0,timing:{try await c.correctTiming($0,model:"mock")}){_ in fatalError()}
        precondition(notes.count==1 && corrected.prompt=="[0%] stand [35%] offer [41%] take [70%] stop\n对白：私人对白" && corrected.frames==shot.frames)
        let conflict=CueConflict(shot.framePrompt)!
        for bad:Obj in [["index":2,"percent":42],["index":3,"percent":55],["index":3,"percent":41,"action":"replace"],[:]] {
            do {_=try conflict.apply(bad);fatalError("invalid timing accepted")}catch is Issue{}
        }
        precondition(CueConflict("[0%] one [60%] two [5%] three")==nil)
        print("PASS DeepSeek timed repair preserves content and duration, rejects large drift, refusal and extra fields")
        let center=Recovery()
        var calls=0
        let value=try await center.retry(.download,"测试下载") {
            calls+=1
            if calls<3 {throw Issue("服务返回 HTTP 502，请核对地址、服务状态与余额。")}
            return 7
        }
        precondition(calls==3 && value==7 && center.events.first?.result=="已恢复")
        for err in [Issue("网关鉴权失败"),Issue("与原任务编号不一致"),Issue("未收到明确回执"),Issue("磁盘空间不足")] {
            calls=0
            do {try await center.retry(.download,"拒绝重试"){()throws->Void in calls+=1;throw err};fatalError()}catch{precondition(calls==1)}
        }
        calls=0
        do {try await center.retry(.queue,"测试队列",stop:{calls>=1}){()throws->Void in calls+=1;throw Recovery.BusyQueue()};fatalError()}catch{precondition(calls==1)}
        calls=0
        do {try await center.retry(.speech,"配音"){()throws->Void in calls+=1;throw Issue("优云队列忙或剩余显存不足 7 GiB")};fatalError()}catch{precondition(calls==3)}
        calls=0
        try await center.retry(.export,"剪辑"){calls+=1;if calls==1 {throw NSError(domain:AVFoundationErrorDomain,code:-11840)}}
        precondition(calls==2)
        center.enabled=false;calls=0
        do {try await center.retry(.review,"停用"){()throws->Void in calls+=1;throw WriterUnavailable(code:503)};fatalError()}catch{precondition(calls==1)}
        print("PASS bounded download, authentication, ambiguous receipts, queue pause, voice pressure, encoder restart and recovery switch")
        for same in [true,false] {
            let id=UUID().uuidString
            let event:Obj=["prompt_id":same ? id:"other","exception_type":"torch.OutOfMemoryError"]
            let status:Obj=["status_str":"error","messages":[["execution_error",event] as [Any]]]
            let history:Obj=[id:["status":status]]
            do {_=try Client.output(history,id,png:false);fatalError()}catch let issue as Issue{
                precondition(issue.text.contains("显存不足")==same && issue.text.hasPrefix("云端明确返回了失败")==same)
            }
        }
        print("PASS OOM only from original receipt, mismatched failure refuses resubmit")
    }
    do {
        let clip=ArtItem(kind:"道具",name:"小银剪"),thread=ArtItem(kind:"道具",name:"松丝")
        let wrong=ArtItem(kind:"道具",name:"旧木匣")
        let r=Reel(prompt:"@[银剪] cuts @[松丝]\n对白：私人对白",caption:"私人对白",refs:[clip.id])
        var story=Drama(parts:[Chapter(shots:[r])],art:[clip,thread,wrong])
        let (fixed,notes)=try await story.repairedShot(0,0){try await c.diagnoseProp($0,model:"mock")}
        precondition(fixed.prompt=="@[小银剪] cuts @[松丝]\n对白：私人对白" && fixed.refs==[clip.id,thread.id] && notes.count==2)
        story.parts[0].shots[0]=fixed
        let (same,again)=try await story.repairedShot(0,0){_ in fatalError()}
        precondition(same==fixed && again.isEmpty)
        story.parts[0].shots[0]=Reel(prompt:"@[木匣]",refs:[wrong.id])
        do {_=try await story.repairedShot(0,0){try await c.diagnoseProp($0,model:"mock")};fatalError("bad model result")}catch is Issue{}
        story.parts[0].shots[0]=Reel(prompt:"@[松丝]",job:UUID())
        let (locked,changes)=try await story.repairedShot(0,0){_ in fatalError()}
        precondition(locked==story.parts[0].shots[0] && changes.isEmpty)
        story.parts[0].shots[0].job=nil
        story.art.append(ArtItem(kind:"道具",name:"松丝"))
        do {_=try await story.repairedShot(0,0){_ in fatalError()};fatalError("duplicate prop")}catch is Issue{}
        story.parts[0].shots[0]=Reel(prompt:"[0%] stand [77%] camera holds to [100%].\n对白：原句")
        let (end,_)=try await story.repairedShot(0,0){_ in fatalError()}
        precondition(end.prompt=="[0%] stand [77%] camera holds to the end.\n对白：原句")
        story.parts[0].shots[0].prompt="[0%] stand [100%] open the door"
        do {_=try await story.repairedShot(0,0){_ in fatalError()};fatalError("new event at end")}catch is Issue{}
        story.parts[0].shots[0]=Reel(prompt:"[0%] stand [80%] speaks [100%] Three sharp knocks sound; the image fades to black.\n对白：原句",end:336)
        let (fade,fixes)=try await story.repairedShot(0,0){_ in fatalError()}
        precondition(fade.prompt==story.parts[0].shots[0].prompt.replacingOccurrences(of:"[100%]",with:"[90%]") && !fixes.isEmpty)
        story.parts[0].shots[0]=fade
        let (_,repeatNotes)=try await story.repairedShot(0,0){_ in fatalError()}
        precondition(repeatNotes.isEmpty)
        print("PASS closing fade timing with dialogue and idempotent replay")
        print("PASS end marker normalization with preserved caption, rejects new event at 100%")
        print("PASS DeepSeek mock alias, exact binding, no dialogue sent, invalid choice, duplicate props, receipt lock and replay")
    }
    let d=Director()
    for mode in ["快速成片","长视频","连续短剧"] {
        try d.newFilm(mode,script:"第1集 海港\n第2集 码头")
        precondition(d.book.style==Looks.defaultPreset.1)
        precondition(d.book.parts.count==(mode=="快速成片" ? 1:2))
    }
    var cuts=[Reel(weight:1),Reel(weight:4),Reel(weight:5)]
    Reel.retime(&cuts,frames:240)
    precondition(cuts.map(\.end)==[24,96,120])
    let a=ArtItem(name:"林舟",speaker:SoundStage.local.first{$0 != "Tingting"},automaticVoice:false),b=ArtItem(kind:"道具",name:"风筝")
    let shot=Reel(prompt:"QC_REPAIR",caption:"我还在呢",continuity:Continuity(position:"码头",pose:"举手",facing:"东",emotion:"期待",next:"仰望"),speakerID:a.id,refs:[a.id,b.id])
    let story=Drama(title:"海港",parts:[Chapter(seconds:5,shots:[shot])],art:[a,b],multi:true)
    try d.open(story,new:true)
    try await d.autoFilm(s)
    let ch=d.book.parts[0],r=ch.shots[0]
    precondition(r.takes.count==2 && r.takes.first?.inspection?.verdict=="fail" && r.accepted)
    let records=Project.read()
    let routes=r.takes.compactMap{take in records.first{$0.id==take.job}?.workflowCalls?.last}
    precondition(routes.compactMap(\.samplingSteps)==[8,8])
    precondition(routes.allSatisfy{$0.adapters==[Catalog.ref8]})
    precondition(r.media?.qcRepair?.defects==[.prop] && r.media?.actualSteps==8 && r.qcRepair==nil)
    precondition(r.takes.first?.inspection?.rootCause=="参考图与道具归属不一致" && r.media?.qcRepair?.policy=="ownership")
    let totals=QualityTotals(d.book.parts[...])
    precondition(totals.reviewed==1 && totals.passed==0 && totals.repaired==1 && totals.counts[.prop]==1)
    let corrected=records.first{$0.id==r.media?.job}!
    precondition(corrected.visualGuide?.contains("keep kite red")==true && corrected.visualGuide?.contains("原位置留空")==true)
    print("PASS prop mismatch stays at 8 steps, corrected graph and original candidate retained")
    precondition(ch.spent==2 && ch.music != nil && r.voice != nil && d.book.exports.count==1)
    let asset=AVURLAsset(url:d.book.exports[0])
    let audio=try await asset.loadTracks(withMediaType:.audio)
    precondition(!audio.isEmpty)
    print("PASS automatic · two references, visual rejection and local repair, speech, music, export")
    var rejected=Reel(prompt:"QC_UNCERTAIN")
    rejected.firstFrame=d.book.art[0].image
    try d.open(Drama(parts:[Chapter(seconds:5,shots:[rejected])]),new:true)
    do {try await d.autoFilm(s);fatalError("unchecked first frame")}catch is Issue{}
    precondition(d.book.parts[0].spent==0 && d.book.parts[0].shots[0].job==nil && d.book.parts[0].shots[0].status.contains("首帧未通过"))
    print("PASS uploaded first frame uncertainty stops before reserve")
    d.options.assets=false
    let timed=Drama.split("第1集 甲\n【00—10秒｜地铁】\n上车\n第2集 乙\n【00—12秒｜改衣铺】\n小银剪\n【12—25秒｜清晨】\n出嫁",long:false)
    precondition(timed.map(\.seconds)==[10,25] && timed[1].plannedCount(true)==2)
    var timings=Drama(parts:timed)
    timings.minimumSeconds=20
    precondition(timings.plannedChapter(0).seconds==20 && timings.plannedChapter(1).seconds==25)
    timings.parts[1].script="林舟："+String(repeating:"我今天要回家。",count:30)
    precondition(timings.plannedChapter(1).seconds>40)
    let protected=Chapter(script:"【0—5秒｜店内】\n三针，二十万元。")
    precondition(protected.polishProblem("【0—5秒｜店内】\n只需三针，二十万元。")==nil)
    precondition(protected.polishProblem("【0—6秒｜店内】\n三针，二十万元。") != nil)
    precondition(protected.polishProblem("【0—5秒｜店内】\n三针，十万元。") != nil)
    precondition(protected.polishProblem("【0—5秒｜店内】\n两人一针一针缝。她抽起第二条。三针，二十万元。")==nil)
    precondition(protected.polishProblem("【0—5秒｜店内】\n三针，二十万元。订单两百条。") != nil)
    let messageShot=Reel(caption:"林晓:开业礼，订两百条。",end:240)
    precondition(messageShot.screenCue(in:"手机特写，开业礼，订两百条。") != nil)
    precondition(messageShot.screenCue(in:"她读出短信，开业礼，订两百条。")==nil)
    precondition(Reel(caption:"很长的角色名称：停。",end:48).speechRisk==nil)
    precondition(Reel(caption:"甲：明天你带上那块蓝色的丝绸。\n乙：没问题。",end:48).speechRisk != nil)
    print("PASS script timing, key quantities and per-shot dialogue estimates")
    print("PASS duration floor, original timecodes, dialogue expansion")
    var before=timed[0]
    before.shots=[Reel(prompt:"unchanged")];before.ending="上一集末尾"
    try d.open(Drama(parts:[before,timed[1]]),new:true);d.all=true
    try await d.plan(s,writing:FilmOptions())
    precondition(d.book.parts[0]==before && d.book.parts[1].writing?.replanned==true && d.book.parts[1].writing?.reviewed==true)
    precondition(d.book.parts[1].shots.map(\.end)==[288,312])
    print("PASS episode isolation, source timecodes, blocked replan, re-review, prior episode preserved")
    for text in ["BLOCK","BAD_ID"] {
        try d.open(Drama(parts:[Chapter(script:text,seconds:5)]),new:true)
        do {try await d.autoFilm(s);fatalError("invalid review accepted")} catch let error as Issue {
            precondition(error.localizedDescription.contains("审核"))
        }
        let p=d.book.parts[0]
        precondition(p.script==text && p.writing==nil && p.shots.isEmpty && p.spent==0)
    }
    try d.open(Drama(parts:[Chapter(script:"RESUME_TEST",seconds:120)]),new:true)
    do {try await d.plan(s,writing:FilmOptions());fatalError("truncated response accepted")}
    catch let error as Issue {precondition(error.text.contains("第 7 镜") && error.text.contains("截断"))}
    let recovered=try DramaDB.list(d.book.id).first!
    let pending=recovered.parts[0].pendingWriting!
    precondition(pending.polished.count==8 && pending.checked.count==7 && !pending.checked.contains(6))
    precondition(recovered.parts[0].shots.isEmpty && recovered.parts[0].spent==0 && pending.failure != nil)
    try d.open(recovered)
    try await d.plan(s,writing:FilmOptions())
    let finished=d.book.parts[0]
    precondition(finished.pendingWriting==nil && finished.writing?.reviewed==true)
    precondition(finished.shots.map(\.id)==pending.reels.map(\.id))
    print("PASS 8 shots, 7 accepted, bounded retries, reload and resume only shot 7")
    d.book.parts[0].shots=[]
    d.book.parts[0].pendingWriting=pending
    d.book.parts[0].script="新剧本"
    d.book.parts[0].seconds=5
    try await d.plan(s,writing:FilmOptions())
    precondition(d.book.parts[0].shots.count==1 && d.book.parts[0].writing?.script=="精修稿 新剧本")
    print("PASS edited script invalidates pending review")
    var skip=FilmOptions()
    skip.polish=false;skip.refine=false;skip.audit=false
    let keep=Chapter(script:"保留",shots:[Reel(prompt:"original")])
    try d.open(Drama(parts:[keep,Chapter(script:"手动",seconds:5)]),new:true)
    d.all=true
    try await d.plan(s,writing:skip)
    precondition(d.book.parts[0]==keep && d.book.parts[1].writing==nil && d.book.parts[1].shots[0].prompt=="harbor\npan right")
    try d.open(Drama(parts:[keep,Chapter(script:"长镜头",seconds:135)]),new:true)
    d.all=true
    try await d.plan(s,writing:FilmOptions())
    let planned=d.book.parts[1]
    precondition(d.book.parts[0]==keep && planned.shots.count==9 && planned.frames==135*24)
    precondition(planned.shots.last?.prompt=="dawn harbor\ntrack slowly" && planned.writing?.fixes.count==1)
    print("PASS preflight block, invalid IDs, opt out, preserved chapters, multi-batch timing")
    var plain=Drama(title:"分镜图",boards:true,parts:[Chapter(script:"雨天",seconds:5)])
    plain.dynamic=true
    try d.open(plain,new:true)
    d.options.assets=false
    try await d.autoFilm(s)
    precondition(d.book.exports.count==1 && d.book.parts[0].shots[0].accepted)
    let polished=d.book.parts[0]
    precondition(polished.script=="雨天" && polished.writing?.script=="精修稿 雨天")
    precondition(polished.shots[0].link?.entry=="面向海面")
    let changes=polished.writing?.changes ?? []
    precondition(changes.count==1 && changes.first?.before=="harbor\npan right" && changes.first?.after==polished.shots[0].prompt)
    print("PASS merged before and after storyboard comparison")
    precondition(polished.writing?.reviewed==true && polished.writing?.prompts==true && polished.shots[0].prompt=="dawn harbor\ntrack left slowly")
    let restored=try DramaDB.list(d.book.id)
    precondition(restored.first?.parts.first?.writing==polished.writing)
    print("PASS automatic · screenplay, storyboard, Qwen, first frame review, video review and delivery")
    let uncertain=Drama(boards:false,parts:[Chapter(seconds:5,shots:[Reel(prompt:"QC_UNCERTAIN")])])
    try d.open(uncertain,new:true)
    do{try await d.autoFilm(s);fatalError("unchecked export")}catch is Issue{}
    let un=d.book.parts[0].shots[0]
    precondition(d.book.exports.isEmpty && un.takes.count==1 && un.media?.inspection?.verdict=="uncertain")
    d.book.parts[0].shots[0].manualOK=un.choice
    try await d.autoFilm(s)
    precondition(d.book.exports.count==1 && d.book.parts[0].spent==1)
    print("PASS uncertain blocks delivery, manual approval does not resubmit")
    do {
    let wearer=ArtItem(name:"甲",detail:"【常服】靛青练功服；【配饰】腰间系铜铃一枚",image:URL(fileURLWithPath:"/a.png"))
    let prop=ArtItem(kind:"道具",name:"铜铃",detail:"【数量】1",image:URL(fileURLWithPath:"/b.png"))
    let outfit=ArtItem(kind:"造型",name:"甲·靛青练功服",image:URL(fileURLWithPath:"/c.png"))
    let objects=[wearer,prop,outfit]
    var refShot=Reel(prompt:"@[甲] 腰间 @[铜铃]",refs:objects.map(\.id))
    var refBook=Drama(parts:[Chapter(shots:[refShot])],art:objects,multi:true)
    let capture=refBook.captureCheck(0,0)
    precondition(capture.refs.map(\.id)==[wearer.id] && capture.guide.contains("同一件") && capture.guide.contains("仅约束服装"))
    precondition(capture.blockers.isEmpty && refBook.parts[0].shots[0].refs.count==3)
    precondition(capture.decisions.count==2 && capture.jointSummary.contains("可能重复生成"))
    precondition(!Reel(prompt:"赵凯's off-screen voice enters").mentionsOnScreen("赵凯"))
    precondition(!Reel(prompt:"小姑娘画像").mentionsOnScreen("小姑娘"))
    precondition(Reel(prompt:"赵凯画外音，随后赵凯出场").mentionsOnScreen("赵凯"))
    precondition(!Reel(prompt:"赵凯's off-screen voice enters",handoff:"赵凯画外未入画").mentionsOnScreen("赵凯"))
    var wardrobeOnly=refBook
    wardrobeOnly.parts[0].shots[0].refs=[outfit.id]
    wardrobeOnly.parts[0].shots[0].prompt="@[甲·靛青练功服] 转身"
    wardrobeOnly.parts[0].shots[0].continuity=Continuity(pose:"甲转身")
    let needed=wardrobeOnly.missingCostumeCast(wardrobeOnly.parts[0].shots[0])
    precondition(needed.map(\.id)==[wearer.id] && !wardrobeOnly.captureCheck(0,0).blockers.isEmpty)
    do {
        var probe=wardrobeOnly
        for j in probe.art.indices {probe.art[j].image=URL(fileURLWithPath:"Assets/Studio.png")}
        let original=probe
        guard let issue=JointRepairCase(probe,0,0) else{fatalError("missing repair case")}
        do {try probe.requireJointPass(0,0);fatalError("missing actor admitted")}catch is Issue{}
        let (draft,round)=try await issue.resolve(probe){n,data in
            if n==1 {return ["strategy":"identity","bind":[]]}
            precondition((data["复检反馈"] as? String)?.contains("补绑")==true)
            return ["strategy":"identity","bind":["甲"]]
        }
        precondition(round==2 && probe==original && draft.parts[0].shots[0].refs.contains(wearer.id))
        try draft.requireJointPass(0,0)
        var attempts=0
        do {
            _=try await issue.resolve(probe){_,_ in attempts+=1;return ["strategy":"framing"]}
            fatalError("unresolved repair admitted")
        }catch is Issue {precondition(attempts==2 && original==probe)}
        do {
            _=try await issue.resolve(probe){n,_ in precondition(n==1);return ["strategy":"manual"]}
            fatalError("manual review ignored")
        }catch is Issue {}
        print("PASS text repair, joint feedback, second pass, bounded rejection, manual stop and unchanged source")
    }
    wardrobeOnly.parts[0].shots[0].refs.append(wearer.id)
    precondition(wardrobeOnly.captureCheck(0,0).blockers.isEmpty)
    var jointPacket=try refBook.previewPrompts(0,0)
    try capture.verifyDelivery(jointPacket)
    var misplaced=jointPacket
    misplaced.mode="参考图视频"
    misplaced.picture="/incorrect.png"
    do {try capture.verifyDelivery(misplaced);preconditionFailure("未发现错图")} catch let error as Issue {precondition(error.isolatedShot)}
    jointPacket.visualGuide=""
    do {try capture.verifyDelivery(jointPacket);preconditionFailure("漏传约束")} catch let error as Issue {precondition(error.isolatedShot)}
    refBook.parts[0].shots[0].prompt="腰间有两枚@[铜铃]"
    precondition(refBook.captureCheck(0,0).blockers.contains{$0.contains("资产数量")})
    precondition(refBook.jointResult(0,0,held:[]).status=="需修改")
    precondition(JoinPose.exit("窗帘半掩，末帧两人朝向、坐姿与收势符合。",actor:"甲",pair:true) == .seated)
    precondition(JoinPose.exit("末帧两人坐姿。",actor:"甲",pair:false)==nil)
    precondition(JoinPose.exit("末帧乙站姿。",actor:"甲",pair:true)==nil)
    precondition(JoinPose.exit("末帧甲站姿。末帧甲坐姿。",actor:"甲",pair:false)==nil)
    precondition(JoinPose.exit("末帧甲站姿。",actor:"甲",pair:false) == .standing)
    precondition(JoinPose.entry("甲",link:"甲红眼立于窗旁",opening:"Left, tearful @[甲] stands by the curtain.") == .standing)
    precondition(JoinPose.entry("甲",link:"甲坐在窗边",opening:"@[甲]坐着举杯") == .seated)
    precondition(JoinPose.entry("甲",link:"甲站在窗边",opening:"@[甲] stands up from a chair")==nil)
    precondition(JoinPose.entry("甲",link:"甲坐在窗边",opening:"@[甲] stands by the curtain")==nil)
    precondition(prop.conflictingQuantity("禁止两枚铜铃",expected:1)==nil)
    precondition(prop.conflictingQuantity("第2枚铜铃",expected:1)==nil)
    precondition(prop.conflictingQuantity("两枚铜铃",expected:1) != nil)
    print("PASS joint preflight detects duplicate references, quantity conflict and lost delivery rules")
    refShot.prompt="甲将铜铃递给别人"
    refBook.parts[0].shots=[refShot]
    precondition(refBook.captureCheck(0,0).refs.contains{$0.id==prop.id})
    refBook.art[1].locked=true;refBook.parts[0].shots[0].prompt="铜铃"
    precondition(refBook.captureCheck(0,0).refs.contains{$0.id==prop.id})
    print("PASS worn accessory, same costume, pinned reference and transfer isolation")
    var diagnosis=Inspection(verdict:"fail",reason:"两枚铃",correction:"仅一枚",issues:["prop"],rootCause:"角色与道具重复",strategy:"ownership")
    diagnosis.normalizeDiagnosis()
    precondition(diagnosis.repairPolicy=="ownership")
    diagnosis.strategy="allow";diagnosis.normalizeDiagnosis();precondition(diagnosis.strategy==nil)
    let old=Take(url:URL(fileURLWithPath:"/old"),signature:"current",inspection:diagnosis)
    var unrelated=old;unrelated.id=UUID();unrelated.signature="wrong";unrelated.inspection?.reason="unrelated"
    let current=Take(url:URL(fileURLWithPath:"/new"),signature:"current")
    var history=refShot;history.takes=[unrelated,old,current];history.choice=current.id
    let packet=ShotEvidence.compile(history,current:nil,jobs:[],art:objects,check:capture)
    precondition(packet.notes.contains("两枚铃") && !packet.notes.contains("unrelated") && packet.samples.isEmpty)
    precondition(!ShotEvidence.record(nil,art:objects).contains("两枚铃"))
    var alleged=diagnosis
    alleged.issues=["prop 两枚铃","identity"]
    let labels=try alleged.reviewCategories()
    precondition(labels==["prop","identity"])
    var independent=SecondReview(identity:18,action:20,props:19,continuity:20,image:20,minorOnly:true,usable:true,blockers:[],reason:"对照本次画面",addressed:["prop"])
    precondition((try? alleged.restoreCategoryLabels(&independent))==nil)
    independent.addressed=["identity","prop"]
    try alleged.restoreCategoryLabels(&independent)
    precondition(independent.addressed==alleged.issues)
    do {
        _=try JSONDecoder().decode(SecondReview.self,from:Data("{}".utf8))
        fatalError("missing review fields")
    }catch {precondition(SecondReview.incompleteReason(error).contains("缺少复核字段"))}
    precondition(SecondReview.incompleteReason(InvalidWriting("模型输出达到长度上限，结果被截断")).contains("截断"))
    precondition(!SecondReview.incompleteReason(Issue("sensitive error body")).contains("sensitive"))
    print("PASS blind second review categories, coverage and audit boundary")
    var held=Reel(prompt:"同一分镜",end:120)
    var lastBoard=Project(address:"local",shots:["test"],width:1280,seconds:5,mode:"参考图视频")
    lastBoard.directorKey="same"
    lastBoard.qcRepair=QualityRepair(diagnosis,attempt:3,steps:8,board:true)
    held.status="暂缓质检 · 首帧已达质检重做上限（3 次）"
    held.repairAudit=[ShotAudit(job:lastBoard.id,stage:"首帧",round:3,method:"整帧",passed:false,defects:["道具"],reason:"重复",change:"修复")]
    let resumed=try JSONDecoder().decode(Reel.self,from:JSONEncoder().encode(held))
    precondition(resumed.exhaustedGuide([lastBoard],limit:3,key:"same"))
    precondition(!resumed.exhaustedGuide([lastBoard],limit:4,key:"same"))
    precondition(!resumed.exhaustedGuide([lastBoard],limit:3,key:"updated"))
    held.job=lastBoard.id
    precondition(!held.exhaustedGuide([lastBoard],limit:3,key:"same"))
    lastBoard.receipt=UUID().uuidString
    precondition(!resumed.exhaustedGuide([lastBoard],limit:3,key:"same"))
    print("PASS persisted guide limit, input changes and active receipt recovery")
    print("PASS repair diagnosis whitelist and same-shot evidence separation")
    let isolated=Director()
    isolated.options.assets=false;isolated.options.repairs=0
    let group=[Reel(scene:"庭院",prompt:"QC_UNCERTAIN"),Reel(scene:"庭院",prompt:"continue",tail:true),Reel(scene:"转场",prompt:"sunlit harbor and a fishing boat")]
    try isolated.open(Drama(boards:false,parts:[Chapter(seconds:15,shots:group)]),new:true)
    isolated.reviewing=true
    do {try await isolated.run(s,rows:[(0,0),(0,1),(0,2)]);fatalError("deferred queue should not be delivered")}
    catch let problem as Issue {precondition(problem.text.contains("待处理"))}
    let result=isolated.book.parts[0].shots
    precondition(result[0].isHeldShot && result[0].takes.count==1 && result[1].takes.isEmpty && result[1].status.contains("等待接镜"))
    precondition(result[2].accepted && isolated.book.parts[0].spent==2 && isolated.book.exports.isEmpty,"spent=\(isolated.book.parts[0].spent) status=\(result[2].status) takes=\(result[2].takes.count)")
    var refused=isolated.book
    refused.parts[0].shots=[result[0]]
    do{_=try await SeriesMix.export(refused,0..<1,burn:false);fatalError("unreviewed take exported")}
    catch let error as Issue {precondition(error.text.contains("仍需复核"))}
    s.repairTarget=nil
    print("PASS failed candidate holds dependent tail only, independent cut accepted without delivery")
    }
    try await testQualityLoop(s)

}

@MainActor func testVoices(_ old:Drama,_ c:Client)async throws{
    do {
        let full=ArtItem(name:"唐小满",speaker:"Sandy",automaticVoice:true)
        let slash=ArtItem(name:"小满/唐小满",speaker:"Flo",automaticVoice:true)
        var demo=Drama(parts:[Chapter(shots:[Reel(caption:"唐小满：好。")]),Chapter(shots:[Reel(caption:"小满/唐小满：好。\n小满：慢些。")])],art:[slash,full,ArtItem(kind:"声线",name:"唐小满")])
        try demo.castEnsemble(allowCloud:false,local:["Sandy","Flo"])
        precondition(demo.art.allSatisfy{$0.voiceOwner==full.id && $0.speaker=="Sandy"})
        let archive=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(demo))
        var conflict=archive
        conflict.art[0].speaker="Flo"
        for e in 0...1 {
            conflict.parts[e].shots[0].lines=[DubLine(who:conflict.art[e].id,text:"好",file:URL(fileURLWithPath:"/unused"),key:"old",offset:0,frames:24)]
        }
        do {try conflict.castEnsemble();fatalError("mixed recordings")} catch is Issue {}
        var wardrobe=archive
        wardrobe.parts=[]
        wardrobe.art[0].name="唐小满·新装"
        try wardrobe.castEnsemble(local:["Sandy","Flo"])
        precondition(Set(wardrobe.art.map{$0.voiceIdentity}).count==1)
        var second=archive.parts[1].shots[0]
        let plan=try archive.partsForSpeech(second)
        precondition(plan.count==2 && plan.allSatisfy{$0.voice=="Sandy"})
        second.lineMoods=[second.deliveryKey(0):"急切"]
        let urgent=try archive.partsForSpeech(second)
        precondition(urgent[0].key != plan[0].key && urgent[0].rate>180 && urgent[1].key==plan[1].key)
        second.lineSpeeds=[second.deliveryKey(1):90]
        let paced=try archive.partsForSpeech(second)
        precondition(paced[0].key==urgent[0].key && paced[1].rate==162 && paced[1].key != urgent[1].key)
        second.lineGains=[second.deliveryKey(0):55]
        let quieter=try archive.partsForSpeech(second)
        precondition(quieter.map(\.key)==paced.map(\.key) && second.lineGain(1)==1)
        demo.art[1].automaticVoice=false;demo.art[1].speaker="Flo"
        try demo.castEnsemble(local:["Flo","Sandy"])
        precondition(demo.voiceEditions?[full.id.uuidString]?.count==2 && demo.art.allSatisfy{$0.speaker=="Flo"})
        demo.art[0].speaker="Sandy";demo.art[0].locked=true
        do {try demo.castEnsemble();fatalError("conflicting pins merged")} catch is Issue {}
        let quiet=SpeechAudit(digest:"q",level:-66,seconds:1,clipping:0,pitch:nil)
        let clipped=SpeechAudit(digest:"c",level:-9,seconds:1,clipping:0.09,pitch:nil)
        precondition(quiet.problem(nil,frames:30) != nil && clipped.problem(nil,frames:30) != nil)
        print("PASS persistent voice owner, explicit aliases, editions, mood isolation and audio checks")
    }
    do {
        var roles=(1...13).map{ArtItem(name:"演员"+String($0))}
        roles[0].pendingImage=UUID()
        let sequence=(0..<32).map{i in Reel(caption:"观众留言：真的吗？\n画外音：是。\n阿宁：走。",refs:[roles[i%13].id])}
        var serial=Drama(parts:[Chapter(script:"阿宁：走。",shots:sequence)],art:roles)
        let limits=FilmOptions().proposed(for:serial,scope:0..<1)
        precondition(limits.maxJobs==64 && limits.pictures==12)
        var manual=FilmOptions()
        manual.automaticLimits=false;manual.maxJobs=10;manual.pictures=2
        let fixed=manual.proposed(for:serial,scope:0..<1)
        precondition(fixed.pictures==2 && fixed.maxJobs==10)
        let images=try serial.standardPlan(0..<1,budget:limits.pictures)
        precondition(images.count==13 && images[0].pendingImage==roles[0].pendingImage)
        try serial.castEnsemble()
        let assigned=serial.art
        try serial.castEnsemble()
        precondition(assigned==serial.art && serial.art.count==15 && serial.art.suffix(2).allSatisfy{$0.kind=="声线"})
        let dialogue=try serial.partsForSpeech(sequence[0])
        precondition(dialogue[0].who != nil && dialogue[1].who==nil && dialogue[2].who != nil && dialogue[0].who != dialogue[2].who)
        var broken=Drama(parts:[Chapter(shots:[Reel(caption:"弹幕：好。\n错名：走。")])])
        do {try broken.castEnsemble();fatalError("unverified role accepted")}catch is Issue{}
        precondition(broken.art.isEmpty)
        print("PASS 32 shots, dynamic and manual limits, existing receipt, voice-only labels, no duplicates or partial writes")
    }
    let kid=ArtItem(name:"小孩"),friend=ArtItem(name:"小朋友")
    var dialogueShot=Reel(caption:"孩子：这段是电的。",refs:[kid.id])
    var sample=Drama(parts:[Chapter(shots:[dialogueShot])],art:[kid,friend])
    let mapped=try sample.partsForSpeech(dialogueShot)
    precondition(mapped.first?.who==kid.id)
    dialogueShot.refs.append(friend.id)
    do{_=try sample.partsForSpeech(dialogueShot);fatalError("ambiguous voice")}catch is Issue{}
    dialogueShot.refs=[]
    do{_=try sample.partsForSpeech(dialogueShot);fatalError("absent role")}catch is Issue{}
    let props=(1...12).map{ArtItem(kind:"道具",name:"道具"+String($0))}
    sample.art=props+[kid,friend]
    dialogueShot.refs=sample.art.map(\.id)
    sample.parts[0].shots=[dialogueShot]
    let plan=try sample.standardPlan(0..<1,budget:2)
    precondition(plan.map(\.id)==[kid.id,friend.id])
    do{_=try sample.standardPlan(0..<1,budget:1);fatalError("budget exceeded")}catch is Issue{}
    for i in sample.art.indices {sample.art[i].image=URL(fileURLWithPath:"Assets/Studio.png")}
    dialogueShot.many=true
    precondition(sample.pictures(dialogueShot).count==9)
    dialogueShot.tail=true
    let selected=sample.pictures(dialogueShot)
    precondition(selected.count==8 && selected.prefix(2).map(\.id)==[kid.id,friend.id] && dialogueShot.refs.count==14)
    print("PASS speaker aliases scoped to shot, ambiguity, standard budget, actor references and tail limit")
    let people=["沈绫","周姨","林晓","许峥","迎灯","小孩","工作人员","六位师姐","陈经理","六位女工","酒店小女孩","老人","学徒女孩","电子音","手机播报"]
    let dialogue=people.map{$0+"：你好"}.joined(separator:"\n")
    let voices=people.map{ArtItem(name:$0,speaker:"Tingting")}+[ArtItem(kind:"声线",name:"沈绫")]
    var cast=Drama(parts:[Chapter(shots:[Reel(caption:dialogue,end:360)]),Chapter(shots:[Reel(caption:"沈绫：走啦")])],art:voices)
    // 只保留普通话云音色后，以本地音色补足 15 个独立角色，仍须混合两种来源。
    let pool=(1...(people.count - CloudVoice.speakers.count)).map{"voice\($0)"}
    try cast.castEnsemble(local:pool)
    let lines=try cast.partsForSpeech(cast.parts[0].shots[0])
    precondition(Set(lines.map{$0.bridge?.key ?? $0.voice}).count==people.count)
    precondition(lines.filter{$0.bridge?.qwen==true}.count>0 && lines.contains(where:{$0.bridge==nil}))
    precondition(cast.art.first?.voiceToken==cast.art.last?.voiceToken)
    let earlier=cast.art
    cast.art.reverse()
    try cast.castEnsemble(local:pool)
    precondition(Array(cast.art.reversed())==earlier)
    let later=try cast.partsForSpeech(cast.parts[1].shots[0])
    precondition(later.first?.bridge?.key==lines.first?.bridge?.key)
    var small=Drama(parts:[Chapter(shots:[Reel(caption:"甲：甲\n乙：乙")])],art:[ArtItem(name:"甲"),ArtItem(name:"乙")])
    let untouched=small
    do{try small.castEnsemble(allowCloud:false,local:["only"]);fatalError("shared fallback")}catch is Issue{}
    precondition(small==untouched)
    small.art[0].locked=true;small.art[0].speaker="voice1"
    try small.castEnsemble(local:pool)
    precondition(small.art[0].speaker=="voice1" && small.art[1].voiceToken != "voice1")
    var extras=Drama(parts:[Chapter(shots:[Reel(caption:"主角：你好")])],art:[ArtItem(name:"路人",speaker:"only",automaticVoice:true),ArtItem(name:"主角")])
    var pinnedExtra=extras
    pinnedExtra.art[0].locked=true
    let pinnedBefore=pinnedExtra
    do {try pinnedExtra.castEnsemble(allowCloud:false,local:["only"]);fatalError("stole locked voice")}catch is Issue{}
    precondition(pinnedExtra==pinnedBefore)
    var ample=extras
    try ample.castEnsemble(allowCloud:false,local:["only","other"])
    precondition(ample.art[0].speaker=="only" && ample.art[1].speaker=="other")
    try extras.castEnsemble(allowCloud:false,local:["only"])
    precondition(extras.art[1].speaker=="only" && extras.art[0].voiceToken==nil)
    var mix=Drama(art:[ArtItem(name:"奶奶"),ArtItem(name:"北京大叔"),ArtItem(name:"温柔女声")])
    try mix.castEnsemble(local:["Grandma","Sandy"])
    precondition(mix.art[0].speaker=="Grandma" && mix.art[1].qwenSpeaker=="Uncle_Fu" && mix.art[2].qwenSpeaker=="Serena")
    // 音色池只保留标准普通话，方言与非遗留音色在重新匹配时被替换，已有自动音色跨批保持。
    do {
        var foreign=ArtItem(name:"小满",detail:"小满（唐小满）：年轻女性。")
        foreign.external=true;foreign.ttsID="Vivian";foreign.ttsModel="unverified"
        let pool=VoiceOption.library([foreign],local:["unknown","Samantha","Meijia","Sinji","Tingting"])
        precondition(!foreign.standardMandarinVoice && Set(pool.map(\.name))==Set(["Tingting","Vivian","Uncle_Fu","Serena"]))
        var full=ArtItem(name:"唐小满")
        full.external=true;full.useQwen=true;full.qwenSpeaker="Vivian"
        var migration=Drama(parts:[Chapter(shots:[Reel(caption:"小满：好。")])],art:[full,foreign])
        migration.narrator="Sinji"
        try migration.castEnsemble()
        precondition(migration.art.allSatisfy{$0.qwenSpeaker=="Vivian" && $0.voiceOwner==full.id} && !migration.hasUnsupportedVoice)
        var oversize=Drama(parts:[Chapter(shots:[Reel(caption:(0..<18).map{"演员\($0)：好。"}.joined(separator:"\n"))])],
                           art:(0..<18).map{ArtItem(name:"演员\($0)",speaker:"Meijia")})
        precondition(oversize.migrateMandarinVoices() && !oversize.hasUnsupportedVoice)
        precondition(oversize.art.allSatisfy{$0.voiceToken==nil})
        do {try oversize.castEnsemble();fatalError("unsupported fallback")}catch is Issue{}
        precondition(!CloudVoice.approvedArchive("Meijia") && CloudVoice.approvedArchive(full.voiceToken!))
        var reel=Reel()
        reel.tightDub=false;reel.sourceLevel=0.9
        precondition(reel.originalGain(1,aligned:false)==0.9)
        reel.lines=[DubLine(text:"好。",file:URL(fileURLWithPath:"/tmp/test"),key:"a",offset:0,frames:12)]
        precondition(reel.originalGain(1,aligned:false)==0)
        print("PASS reject unknown voices and external IDs, migrate speaking aliases and prevent double dialogue")
    }
    let mandarinPool=VoiceOption.library([],local:["Tingting","Meijia","Sinji","Flo (中文（台湾）)"],allowCloud:true)
    precondition(!mandarinPool.contains{["Meijia","Sinji","Flo (中文（台湾）)","Dylan","Eric"].contains($0.name)})
    precondition(CloudVoice.isMandarin("Vivian") && !CloudVoice.isMandarin("Dylan") && !CloudVoice.isMandarin("Eric"))
    var legacy=Drama(art:[ArtItem(name:"沈绫",speaker:"Meijia",automaticVoice:true),ArtItem(name:"六名女武师",speaker:"Flo (中文（台湾）)",automaticVoice:true)])
    try legacy.castEnsemble(allowCloud:false,local:["Tingting","Sandy (中文（中国大陆）)","Flo (中文（中国大陆）)"])
    precondition(legacy.art.allSatisfy{$0.standardMandarinVoice} && !legacy.art.contains{$0.speaker=="Meijia" || $0.speaker=="Flo (中文（台湾）)"})
    var stable=Drama(parts:[Chapter(shots:[Reel(caption:"甲：你好")])],art:[ArtItem(name:"甲")])
    try stable.castEnsemble(allowCloud:false,local:["Tingting","Sandy (中文（中国大陆）)"])
    let stableToken=stable.art[0].voiceToken
    stable.parts[0].shots.append(Reel(caption:"甲：再见"))
    try stable.castEnsemble(allowCloud:false,local:["Tingting","Sandy (中文（中国大陆）)"])
    precondition(stable.art[0].voiceToken==stableToken)
    var narrator=ArtItem(name:"旁白")
    VoiceOption.library([]).first{$0.name=="Vivian"}!.apply(&narrator)
    mix.narration=narrator
    let read=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(mix))
    let spoken=try read.partsForSpeech(Reel(caption:"旁白：你好"))
    precondition(spoken.first?.bridge?.id=="Vivian")
    print("PASS offline combined voice cast, narration, continuity, lock, no silent reuse")
    var story=old
    story.art=[ArtItem(name:"林舟"),ArtItem(name:"小鱼")]
    try story.castEnsemble(allowCloud:false)
    precondition(story.art[0].speaker != nil && story.art[0].speaker != story.art[1].speaker)
    var cloudRole=story.art[0]
    cloudRole.external=true;cloudRole.useQwen=true
    precondition(cloudRole.bridge?.qwen==true && cloudRole.bridge?.id=="Vivian")
    let savedKey=cloudRole.bridge?.key
    cloudRole.qwenSpeaker="Uncle_Fu"
    let copied=try JSONDecoder().decode(ArtItem.self,from:JSONEncoder().encode(cloudRole))
    precondition(copied.bridge?.key != savedKey && copied.bridge?.id=="Uncle_Fu")
    do{
        _=try await copied.bridge!.render("测试",rate:180,frames:120,folder:story.directory)
        preconditionFailure("missing tunnel should fail")
    }catch let issue as Issue {precondition(issue.text.contains("连接优云"))}
    print("PASS Qwen voice binding, serialization and missing tunnel")
    let first=story.art[0].speaker
    story.art.reverse();try story.castEnsemble(allowCloud:false)
    precondition(story.art[1].speaker==first)
    let defaults=UserDefaults.standard,prior=defaults.object(forKey:"voicePort")
    defer{defaults.set(prior,forKey:"voicePort")}
    defaults.set(String(c.root.port!),forKey:"voicePort")
    // Keep the migration fixture offline even when cloud voices are available.
    story.art[0].external=true;story.art[0].ttsModel="mock";story.art[0].ttsID="river"
    precondition(!story.art[0].standardMandarinVoice)
    try story.castEnsemble(allowCloud:false)
    story.parts[0].shots[0].caption="林舟：你好\n小鱼：再见"
    story.exportStems=true
    let d=Director()
    try d.open(story,new:true)
    var opts=FilmOptions();opts.music=false
    try await d.soundtrack(opts)
    print("PASS voice renders")
    let before=d.book.parts[0].shots[0].lines!
    precondition(before.count==2 && before[1].file.pathExtension=="aiff")
    precondition(d.book.art.allSatisfy{$0.standardMandarinVoice && $0.bridge==nil})
    precondition(before.allSatisfy{$0.audit != nil && $0.owner != nil && $0.edition != nil})
    try Data("changed".utf8).write(to:before[0].file)
    try await d.voiceShot(0,0)
    let healed=d.book.parts[0].shots[0].lines!
    precondition(healed[0].repaired==true && healed[0].file != before[0].file && healed[1]==before[1])
    try await d.voiceShot(0,0,forceLine:0)
    let after=d.book.parts[0].shots[0].lines!
    precondition(before[0].file != after[0].file && before[1]==after[1] && d.book.fresh(0,0))
    d.book.parts[0].shots[0].effect=after[1].file
    var cutTest=d.book
    var clips=cutTest.parts[0].pieces
    clips[0].low+=1
    cutTest.parts[0].montage=clips
    do {_=try cutTest.conformed(0..<1);fatalError("dialogue trimmed")}catch is Issue{}
    clips[0].low-=1
    clips[0].style="日系动画";clips[0].effect="金属碰撞";clips[0].hit=2
    clips[0].extraSounds=[FoleyCue(effect:"雨声",hit:0),FoleyCue(effect:"脚步",hit:clips[0].length/2)]
    cutTest.parts[0].shots[0].lineGains=["0|林舟：你好":75]
    cutTest.parts[0].montage=clips
    let savedCut=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(cutTest))
    precondition(savedCut.parts[0].montage==clips)
    let rendered=try await SeriesMix.export(savedCut,0..<1,burn:true)
    let check=rendered.deletingLastPathComponent().appendingPathComponent("成片质检.txt")
    let cues=try String(contentsOf:rendered.deletingLastPathComponent().appendingPathComponent("台词与音效.txt"),encoding:.utf8)
    precondition(cues.contains("单句音量 75%") && cues.contains("脚步") && cues.contains("金属碰撞") && cues.contains("对白避让开启"))
    precondition(FileManager.default.fileExists(atPath:check.path))
    print("PASS editing room protected speech, retained layout, effect, styled captions and final mix")
    let dir=try await SeriesMix.export(d.book,0..<1,burn:false).deletingLastPathComponent()
    let files=try FileManager.default.contentsOfDirectory(atPath:dir.appendingPathComponent("独立音轨").path)
    for file in files where file.hasPrefix("小鱼-") || file.hasPrefix("林舟-"){
        let f=try AVAudioFile(forReading:dir.appendingPathComponent("独立音轨/"+file))
        let buffer=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length))!
        try f.read(into:buffer)
        let data=buffer.floatChannelData![0]
        let split=Int(f.processingFormat.sampleRate*Double(after[1].offset)/24)
        let early=(0..<(split-1000)).contains{abs(data[$0])>0.01}
        let late=((split+1000)..<Int(buffer.frameLength)).contains{abs(data[$0])>0.01}
        precondition(file.hasPrefix("小鱼-") ? (!early && late):(early && !late))
    }
    let sub=try String(contentsOf:dir.appendingPathComponent("字幕.srt"),encoding:.utf8)
    precondition(files.contains{$0.hasPrefix("小鱼-")} && files.contains{$0.hasPrefix("林舟-")} && files.contains("音效.m4a") && !sub.contains("小鱼") && sub.contains("再见"))
    print("PASS unverified external voice replaced, single retake, stems, subtitles")
}

@MainActor func testCastRecovery(_ c:Client,_ catalog:Catalog)async throws {
    let d=Director(),s=Studio()
    s.key="mock";s.testWriter=c;s.selectWriter("deepseek-flash")
    s.client=c;s.catalog=catalog;s.ready=true;s.boundID="";s.instanceID=""
    let a=ArtItem(name:"沈绫"),b=ArtItem(name:"周姨")
    let shot=Reel(prompt:"walk",refs:[a.id,b.id])
    var demo=Drama(parts:[Chapter(shots:[shot]),Chapter(shots:[Reel(prompt:"turn",refs:shot.refs)])],art:[a,b,ArtItem(name:"无关角色")],multi:true,lockCast:true)
    let rows=[(0,0),(1,0)]
    precondition(demo.missingCast(rows).count==2)
    demo.art[1].locked=true
    try d.open(demo,new:true)
    do {try await d.run(s,rows:rows);fatalError("locked actor changed")}catch is Issue{}
    let preserved=d.book.art
    precondition(preserved[1].locked && preserved[1].image==nil && preserved[1].batchBlocked==true)
    precondition(preserved[0].image != nil && preserved[2].image != nil && d.book.blockedStandards.map(\.id)==[b.id])
    precondition(d.book.parts.flatMap(\.shots).allSatisfy{$0.takes.isEmpty && $0.job==nil})
    d.book.art[1].locked=false
    d.book.art[1].pendingImage=UUID()
    do {try await d.run(s,rows:rows);fatalError("missing receipt ignored")}catch is Issue{}
    precondition(d.book.art[0]==preserved[0] && d.book.art[2]==preserved[2])
    d.book.art[1].pendingImage=nil
    d.book.art[1].drawingPrompt="周姨 · 灰色围裙 · 全身标准图"
    try await d.standard(s,id:b.id,inBatch:true)
    let existing=Project.read().first{$0.creationGoal==b.line && $0.completed}!
    precondition(existing.id==d.book.art[1].standardJob && existing.shots.first==ScreenLanguage.apply(d.book.standardPrompt(d.book.art[1])))
    precondition(existing.shots[0].hasSuffix("周姨 · 灰色围裙 · 全身标准图\n"+ScreenLanguage.rule) && existing.shots[0].contains(Looks.defaultPreset.1))
    let graph=try obj(existing.api!)
    let encoder=graph["4"] as! Obj
    precondition((encoder["inputs"] as! Obj)["prompt"] as? String==existing.shots[0] && existing.workflowCalls?.last?.delivery?.verified==true)
    d.book.art[1].image=nil;d.book.art[1].pendingImage=existing.id
    let before=try await c.get("counts")
    try await d.run(s,rows:rows)
    let after=try await c.get("counts")
    precondition((after["stillPosts"] as! Int)==(before["stillPosts"] as! Int))
    precondition(d.book.art[0].image==preserved[0].image && d.book.art[2].image==preserved[2].image)
    precondition((after["posts"] as! Int)==(before["posts"] as! Int)+2 && d.book.art[2].image != nil)
    precondition(d.book.lastCheck(d.book.art[2].id)?.result.approved==true)
    precondition(d.book.art.prefix(2).allSatisfy{!$0.needsStandard && $0.pendingImage==nil})
    precondition(d.book.work(0..<2).isEmpty && !s.directing)
    precondition(Director().book==d.book)
    let prop=ArtItem(kind:"道具",name:"木匣"),speech=ArtItem(kind:"声线",name:"旁白")
    d.book.art += [prop,speech]
    d.book.parts[0].shots[0].refs += [prop.id,speech.id]
    let cards=d.book.visualAssets(d.book.parts[0].shots[0])
    precondition(cards.map(\.id)==[a.id,b.id,prop.id])
    precondition(d.book.visualAssets(d.book.parts[1].shots[0]).count==2)
    let todo=cards.filter{$0.needsStandard}
    precondition(todo.map(\.id)==[prop.id])
    try await d.fillShotAssets(s,todo)
    let filled=try await c.get("counts")
    precondition((filled["stillPosts"] as! Int)==(after["stillPosts"] as! Int)+1)
    precondition((filled["posts"] as! Int)==(after["posts"] as! Int))
    precondition(d.book.visualAssets(d.book.parts[0].shots[0]).allSatisfy{!$0.needsStandard})
    precondition(d.book.fresh(1,0) && d.book.parts[0].shots[0].takes.count==1)
    print("PASS per-shot assets, voice excluded, missing prop only, no extra video, previous take retained")
    let bad=ArtItem(name:"缺图",pendingImage:UUID())
    let safe=Reel(prompt:"quiet shore")
    var isolate=Drama(boards:false,parts:[Chapter(shots:[Reel(prompt:"wait",refs:[bad.id]),safe])],art:[bad],multi:true,lockCast:true)
    try d.open(isolate,new:true)
    try await d.run(s,rows:[(0,0),(0,1)])
    precondition(!d.book.fresh(0,0) && d.book.fresh(0,1) && d.book.art[0].imageIssue != nil)
    let clip=d.book.parts[0].shots[1].media!.job!
    isolate.parts[0].shots[1].job=clip
    isolate.art[0]=b;isolate.art[0].pendingImage=existing.id
    try d.open(isolate,new:true)
    let old=try await c.get("counts")
    try await d.reconcile(s,remote:false)
    try await d.reconcile(s,remote:false)
    let new=try await c.get("counts")
    precondition(d.book.art[0].image==nil && d.book.art[0].pendingImage==existing.id && d.book.fresh(0,1) && d.book.parts[0].shots[1].takes.count==1)
    try await d.standard(s,id:b.id,inBatch:true)
    precondition(d.book.art[0].image != nil && d.book.lastCheck(b.id)?.result.approved==true)
    precondition((old["posts"] as! Int)==(new["posts"] as! Int))
    print("PASS isolated asset failure and idempotent local image/video restart recovery without posting")
    var errorJob=Project(address:c.root.absoluteString,shots:["No text. retry"],width:1280,mode:"文生图")
    errorJob.png=true;errorJob.api=try json(StillFormat.portrait.graph("No text. retry",seed:1245))
    errorJob.receipt="eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee"
    try errorJob.save()
    d.book.art[0].image=nil;d.book.art[0].pendingImage=errorJob.id
    try await d.standard(s,id:b.id,inBatch:true,retryFailed:true)
    let retried=try await c.get("counts")
    precondition(!d.book.art[0].needsStandard && (retried["stillPosts"] as! Int)==(new["stillPosts"] as! Int)+1)
    let never=Project(address:c.root.absoluteString,shots:["no submit"],width:1280,mode:"文生视频")
    try await s.execute(never,recoverOnly:true)
    let stopped=try await c.get("counts")
    precondition((stopped["posts"] as! Int)==(new["posts"] as! Int))
    print("PASS confirmed image error retry and recovery-only submission guard")
    try await testPictures(s,c)
    print("PASS cast recovery: locked, missing receipt, restored image, one new image, two episodes, auto resume")
}

@MainActor func testShotRouting(_ studio:Studio,_ cat:Catalog)throws {
    let role=ArtItem(name:"甲",image:URL(fileURLWithPath:#filePath))
    let role2=ArtItem(name:"乙",image:URL(fileURLWithPath:#filePath))
    let shot=Reel(prompt:"双人对白",caption:"早安",end:288,refs:[role.id,role2.id])
    var story=Drama(parts:[Chapter(shots:[shot,shot])],art:[role,role2],multi:true)
    let route=story.shotRoute(0,0,review:true)
    precondition(route.steps==8 && route.guarded([route.family]).steps==20)
    story.parts[0].shots[1].tail=true
    precondition(story.shotRoute(0,0,review:false).steps==20 && story.shotRoute(0,1,review:true).steps==8)
    story.parts[0].shots[1].tail=false
    story.parts[0].shots[0].prompt="A wooden sewing box in a sewing shop"
    precondition(story.shotRoute(0,0,review:false).steps==8)
    story.parts[0].shots[0].prompt="微距针尖"
    precondition(story.shotRoute(0,0,review:false).steps==20 && story.shotRoute(0,0,review:true).steps==8)
    story.parts[0].shots[0].repair="重做"
    precondition(story.shotRoute(0,0,review:true).steps==20)
    story.productionGrade = .rough
    story.parts[0].shots[0]=Reel(prompt:"无人空镜")
    precondition(story.shotRoute(0,0,review:true).steps==8)
    story.parts[0].shots[0].caption="对白"
    precondition(story.shotRoute(0,0,review:true).steps != 4)
    story.intelligentSampling=false
    precondition(story.shotRoute(0,0,review:true).steps==20)
    var p=Project(address:"local",shots:["test"],width:1280,mode:"参考图视频")
    p.remotePictures=["two.png"];p.nativeFrames=294;p.videoSeed=187
    func call(_ catalog:Catalog)throws->WorkflowCall {
        let graph=try studio.graph(p,cat:catalog,image:"one.png")
        try catalog.validate(graph)
        return WorkflowCall(p,graph:graph)
    }
    for n in [4,8,20] {
        p.shotRoute=ShotRoute(steps:n,reason:"test",family:"test")
        let attempt=try call(cat)
        precondition(attempt.samplingSteps==max(8,n) && attempt.seed==187 && attempt.frames==294)
        precondition(attempt.adapters==(n==20 ? []:[Catalog.ref8]))
    }
    var nodes=cat.nodes
    nodes["LoraLoaderModelOnly"]=["input":["required":["lora_name":[[Catalog.first8,Catalog.ref8]]]]]
    let upgraded=Catalog(nodes:nodes)
    let saved=p
    p.shotRoute=ShotRoute(steps:8,reason:"test",family:"test")
    p.flowEdition=8
    let stable=try call(upgraded)
    precondition(stable.adapters==[Catalog.ref8] && stable.samplingSteps==8)
    p.flowEdition=6
    let multi=try call(upgraded)
    precondition(multi.adapters==[Catalog.ref8] && multi.samplingSteps==8)
    p.flowEdition=7
    p.mode="首帧视频";p.remotePictures=nil
    let single=try call(upgraded)
    precondition(single.adapters==[Catalog.first8] && single.samplingSteps==8)
    p.flowEdition=5
    let rollback=try call(upgraded)
    precondition(rollback.adapters==[Catalog.first8])
    p=saved;p.flowEdition=6
    let slow=try call(upgraded)
    precondition(slow.adapters.isEmpty && slow.samplingSteps==20)
    p=saved
    print("PASS retired versions resolve to W1.5.1 adapters, legacy rollback, missing model and explicit 20-step isolation")
    nodes["LoraLoaderModelOnly"]=["input":["required":["lora_name":[[Catalog.first8,Catalog.ref4]]]]]
    p.shotRoute=route
    let fallback=try call(Catalog(nodes:nodes))
    precondition(fallback.samplingSteps==20 && fallback.adapters.isEmpty && fallback.routingNote!.contains("未发现"))
    p.mode="首帧视频";p.remotePictures=nil
    let first=try call(cat)
    precondition(first.samplingSteps==8 && first.adapters==[Catalog.first8])
    print("PASS dynamic sampling, tail, action, risk, explicit override, legacy 4 upgraded to 8, 8/20 steps and missing adapter isolation")
}

func testQualityPolicy()throws {
    do {
        let actor=ArtItem(name:"甲",detail:"【常服】青白短打；【配饰】发带；【辨识点】右眉缺口；【临时】满头假桃花")
        precondition(actor.distanceNotes==["远景 · 青白短打","中景 · 发带","近景 · 右眉缺口"])
        let motif=Drama(parts:[Chapter(script:"左手往背后一藏。笃，笃。铜铃响。"),Chapter(script:"她把左手藏在身后。笃，笃，笃。铜铃又响。"),Chapter(script:"尾声秘密")],art:[actor,ArtItem(kind:"道具",name:"铜铃")])
        let hints=motif.echoContext(1)
        precondition(hints.contains("左手藏起") && hints.contains("笃声") && hints.contains("第三响") && hints.contains("铜铃") && !hints.contains("尾声秘密"))
        precondition(motif.echoContext(0).isEmpty && motif.echoContext(2).isEmpty && !motif.standardPrompt(actor).contains("藏起"))
        precondition(ShotCues.instruction.contains("远景用人物轮廓"))
        print("PASS camera emphasis and cross-episode echoes without future plot or costume pollution")
    }
    do {
        var prop=ArtItem(kind:"道具",name:"纸鸢",detail:"红色燕子风筝")
        prop.setDesign("标记","右翅白色三角补丁")
        prop.setDesign("材质","竹骨宣纸")
        let film=Drama(art:[prop])
        precondition(film.standardPrompt(prop).contains("右翅白色三角补丁") && prop.reviewLine.contains("竹骨宣纸"))
        prop.setDesign("标记","左翅白色三角补丁")
        precondition(!prop.detail.contains("右翅") && prop.designValue("材质")=="竹骨宣纸" && prop.detail.hasPrefix("红色燕子风筝"))
        prop.locked=true;prop.setDesign("标记","")
        precondition(prop.designValue("标记").contains("左翅"))
        var role=ArtItem(name:"制片",detail:"制片：【发型】寸头；【常服】黑马甲；【临时】满头假桃花")
        role.setDesign("常服","黑马甲配白色短袖")
        precondition(film.standardPrompt(role).contains("buzz cut") && !role.reviewLine.contains("假桃花") && role.reviewLine.contains("黑马甲配白色短袖"))
        precondition(DesignBrief.instruction.contains("【布局】") && DesignBrief.instruction.contains("【外衣】"))
        var pier=ArtItem(kind:"场景",name:"栈桥")
        pier.setDesign("时段","晨光");pier.setDesign("核心陈设","木栏杆")
        precondition(film.standardPrompt(pier).contains("Dawn") && film.standardPrompt(pier).contains("木栏杆") && !film.standardPrompt(pier).contains("interior"))
        precondition(film.standardPrompt(prop).contains("Soft diffuse") && film.standardPrompt(prop).contains("No text.") && film.standardPrompt(role).contains("garment layers"))
        print("PASS editable design fields, placement, stable wardrobe, retained legacy and temporary separation")
    }
    do{
        var actor=ArtItem(kind:"造型",name:"唐小满",detail:"唐小满：灰色练功服，栗色短发；倒在台阶上衣摆被压住；后满脸灰、满头假桃花。")
        let role=ArtItem(name:"沈绫",detail:"沈绫：青白短打，黑发高束，朱红发带，蹬地靴；片场发间粘一张假桃花，木匾砸落后满头假桃花。")
        var film=Drama(parts:[Chapter(shots:[Reel(prompt:"站在门前",refs:[actor.id]),Reel(prompt:"落下后满头假桃花",refs:[actor.id])])],art:[actor,role])
        precondition(actor.appearance.base=="唐小满：灰色练功服，栗色短发" && actor.appearance.temporary.contains("满头假桃花"))
        precondition(role.standardLine.contains("朱红发带") && !role.reviewLine.contains("桃花"))
        precondition(!film.standardPrompt(actor,fix:"retry").contains("桃花") && !actor.reviewLine.contains("被压"))
        precondition(!film.captureCheck(0,0).guide.contains("桃花") && film.captureCheck(0,1).prompt.contains("桃花"))
        film.parts[0].shots[1].overrideDetail(actor,"发间沾假桃花")
        precondition(film.captureCheck(0,1).cueAssets.first?.detail=="发间沾假桃花" && film.art[0]==actor)
        actor.drawingPrompt="custom";precondition(film.standardBody(actor)=="custom")
        actor.detail="【基础】满头白发，固定桃花簪；【临时】雨水打湿衣襟"
        precondition(actor.neutral.detail=="满头白发，固定桃花簪" && !actor.standardLine.contains("雨水"))
        actor.detail="满头灰发，穿黑甲、持圆盾守门，说“这回，换我带你回家”"
        precondition(actor.neutral.detail=="满头灰发，穿黑甲" && actor.appearance.temporary.contains("换我带你回家"))
        actor.kind="道具";precondition(actor.neutral==actor)
        print("PASS neutral costume, scene timing, explicit overrides, drawing and prop preservation")
    }
    let a=ArtItem(name:"沈绫",image:URL(fileURLWithPath:"/tmp/actor-a.png"))
    let b=ArtItem(name:"林晓",image:URL(fileURLWithPath:"/tmp/actor-b.png"))
    let c=ArtItem(name:"周姨")
    let scene=ArtItem(kind:"场景",name:"改衣铺",detail:"雨夜，周姨站在柜台前",image:URL(fileURLWithPath:"/tmp/shop.png"))
    let prop=ArtItem(kind:"道具",name:"银剪",detail:"沈绫将银剪递给林晓，银色哑光")
    let old=Reel(scene:"1-8",prompt:"铜钱",handoff:"上集结尾有周姨和铜钱",refs:[c.id])
    let current=Reel(scene:"2-1 雨夜",prompt:"two people\npass scissors",handoff:"林晓推回银剪；切至周姨打开灯。",
                     caption:"你先收着",continuity:Continuity(pose:"沈绫右手护剪",next:"周姨开灯"),
                     refs:[scene.id,a.id,b.id,prop.id],beat:Beat(purpose:"托付",scale:"近景",axis:"柜台",cut:"推回，切周姨"))
    let story=Drama(parts:[Chapter(ending:old.exitText,shots:[old]),Chapter(shots:[current])],
                    art:[scene,a,b,c,prop],multi:true,sceneLock:true,lockCast:true)
    let text=story.captureCheck(1,0)
    precondition(text.blockers.isEmpty && text.guide.contains("右手护剪") && text.guide.contains("2 位角色"))
    precondition(!text.guide.contains("周姨") && !text.guide.contains("铜钱") && !text.refs.map(\.line).joined().contains("周姨"))
    precondition(story.direction(1,0).contains("铜钱") && story.parts[1].shots[0]==current)
    precondition(!story.standardPrompt(scene).contains("周姨") && !story.standardPrompt(prop).contains("林晓"))
    let failure=Inspection(verdict:"fail",reason:"额外人物，银剪复制/同现。动作不符，角色基本一致。",correction:"移除周姨及三枚铜钱。林晓推回银剪。")
    precondition(failure.defects==[.cast,.prop,.action])
    let plan=QualityRepair(failure,attempt:1,steps:8)!
    var retry=story
    retry.parts[1].shots[0].queueRepair(plan)
    let check=retry.captureCheck(1,0)
    precondition(check.refs.map(\.id)==[a.id,b.id] && check.guide.contains("原位置留空") && !check.guide.contains("铜钱"))
    precondition(retry.shotRoute(1,0,review:true).steps==8)
    precondition(retry.fingerprint(1,0)==story.fingerprint(1,0))
    retry.art[0].locked=true
    precondition(retry.captureCheck(1,0).refs.contains{$0.id==scene.id})
    retry.art[2].image=a.image
    precondition(!retry.captureCheck(1,0).blockers.isEmpty)
    let copy=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(retry))
    precondition(retry==copy)
    retry.parts[1].shots[0].chooseTake(UUID())
    precondition(retry.parts[1].shots[0].qcRepair==nil)
    let group=ArtItem(name:"六位师姐")
    var crowd=story
    crowd.art.append(group)
    crowd.parts[1].shots[0].refs.append(group.id)
    crowd.parts[1].shots[0].handoff="指尖悬停；硬切至下一镜周姨织补。"
    let crowdCheck=crowd.captureCheck(1,0)
    precondition(group.groupRole && crowdCheck.guide.contains("群演名称") && !crowdCheck.guide.contains("3 位角色"))
    precondition(!crowdCheck.guide.contains("周姨") && !crowdCheck.guide.contains("织补"))
    precondition(crowd.standardPrompt(group).contains("distinct individuals"))
    print("PASS preflight isolates episode and next shot, cleans asset prompts and protects locked references and fingerprints")
    let detail=Inspection(verdict:"fail",reason:"持续模糊",correction:"对焦",issues:["detail"])
    let four=QualityRepair(detail,attempt:1,steps:4)!
    let eight=QualityRepair(detail,attempt:2,steps:8)!
    var withdrawn=eight
    withdrawn.withdrewAcceleration=true
    precondition(!withdrawn.increase)
    let board=QualityRepair(detail,attempt:1,steps:nil,board:true)!
    precondition(!four.increase && eight.increase && !board.increase)
    precondition(QualityRepair(detail,attempt:2,steps:20)!.stopReason(after:eight) != nil)
    precondition(Inspection(verdict:"fail",reason:"无额外人物，主体模糊",correction:"").defects==[.detail])
    precondition(QualityRepair(Inspection(verdict:"uncertain",reason:"模糊",correction:""),attempt:1,steps:8)==nil)
    precondition(QualityRepair(Inspection(verdict:"fail",reason:"不对",correction:"力度"),attempt:1,steps:8)==nil)
    var guardrail=SamplingFailures()
    let route=story.shotRoute(1,0,review:true)
    for _ in 0..<3 {precondition(guardrail.disabled(failure,steps:8,route:route,shot:UUID())==nil)}
    for _ in 0..<2 {precondition(guardrail.disabled(detail,steps:8,route:route,shot:current.id)==nil)}
    precondition(guardrail.disabled(detail,steps:8,route:route,shot:UUID())==route.family)
    precondition(plan.stopReason(after:plan) != nil)
    var fallback=story
    fallback.parts[1].shots[0].queueRepair(plan)
    fallback.intelligentSampling=false
    precondition(fallback.shotRoute(1,0,review:true).steps==20)
    fallback.intelligentSampling=true;fallback.width=1920
    precondition(fallback.shotRoute(1,0,review:true).steps==20)
    print("PASS detail-only escalation, uncertain, unknown, duplicate evidence, shot-scoped limits, manual lock and resolution guards")
}

@MainActor func testQualityLoop(_ s:Studio)async throws {
    let d=Director()
    let shot=Reel(prompt:"real shot")
    let book=Drama(boards:false,parts:[Chapter(shots:[shot])])
    var pending=Project(address:"local",shots:["old context"],width:1280,mode:"文生视频")
    pending.directorKey=book.fingerprint(0,0)
    let id=pending.id
    var received=pending
    received.receipt="existing"
    try await received.refreshCapture(book,0,0)
    precondition(received.shots==["old context"] && received.receipt=="existing")
    received.receipt=nil;received.workflowCalls=[]
    precondition(!received.canRefreshCapture)
    try await pending.refreshCapture(book,0,0)
    precondition(pending.id==id && pending.shots==["real shot"] && !pending.canRefreshCapture)
    print("PASS legacy pre-submission refresh retains job ID and never rewrites receipts or recorded workflows")
    d.options.dub=false;d.options.music=false;d.options.assets=false;d.options.repairs=3
    for (prompt,expected) in [("QC_DETAIL",[8,20]),("QC_STUBBORN",[8,8]),("QC_ZERO",[8])] {
        let story=Drama(boards:false,parts:[Chapter(seconds:5,shots:[Reel(prompt:prompt)])])
        try d.open(story,new:true)
        var settings=d.options
        if prompt=="QC_ZERO" {settings.repairs=0}
        do {try await d.autoFilm(s,confirmed:settings)}catch is Issue {precondition(prompt != "QC_DETAIL")}
        let reel=d.book.parts[0].shots[0]
        precondition(reel.takes.compactMap(\.actualSteps)==expected, "\(prompt) \(reel.status)")
        precondition(d.book.parts[0].spent==expected.count && reel.accepted==(prompt=="QC_DETAIL"))
        precondition(d.book.exports.isEmpty == !reel.accepted && reel.job==nil)
        let totals=QualityTotals(d.book.parts[...])
        precondition(totals.reviewed==1 && totals.passed==0 && totals.repaired==0)
        if prompt=="QC_STUBBORN" {
            precondition(reel.status.contains("拆分动作") && reel.takes.first?.inspection?.verdict=="fail")
            let project=Project.read().first{$0.id==reel.media?.job}!
            precondition(project.visualGuide?.contains("周姨")==false && project.visualGuide?.contains("推回")==true)
        }
    }
    print("PASS actual mock graphs 8 to 20 only for detail, persistent cast/action stopped after 8+8, zero confirmed retries respected")
    try await testSegmentRecovery(s,clip:d.book.parts[0].shots[0].takes[0].url)
    let target=Reel(prompt:"QC_SINGLE442 沈绫右手持一杆长枪")
    let untouched=Reel(prompt:"独立镜头")
    var single=Drama(boards:true,parts:[Chapter(shots:[target,untouched])])
    single.secondReview=false
    try d.open(single,new:true)
    d.options.repairs=2
    try await d.shootOne(s,SingleCapture(d.book,0,0),limit:2)
    let done=d.book.parts[0].shots[0]
    let history=done.repairAudit ?? []
    precondition(history.contains{$0.stage=="首帧" && !$0.passed} && history.contains{$0.stage=="视频" && !$0.passed})
    precondition(done.accepted && done.takes.count==2 && done.media?.qcRepair?.attempt==2)
    precondition(d.book.parts[0].spent==3 && d.book.parts[0].shots[1]==untouched && d.book.exports.isEmpty && d.confirmedRepairs==nil)
    print("PASS single shot first-frame reject, redraw, video reject, retake and accept with shared limit 2")
}

@MainActor func testSegmentRecovery(_ s:Studio,clip:URL)async throws {
    let d=Director()
    let file=URL(fileURLWithPath:"dist/mock-h3-15-\(ProcessInfo.processInfo.processIdentifier).mp4")
    defer{try? FileManager.default.removeItem(at:file)}
    try await Film.assemble([clip,clip,clip],width:1280,seconds:15,destination:file)
    let lead=ArtItem(name:"沈绫",detail:"月白长衫，手戴银顶针；右手在改衣铺从木匣取小银剪。")
    let scissors=ArtItem(kind:"道具",name:"小银剪")
    let text="Three coins rest flat.\n[0%] raise hand [25%] lower hand [50%] tip the coin [80%] coin rolls"
    let prop=ArtItem(kind:"道具",name:"方孔铜钱（三枚）",detail:"方形孔，铜色；在白色服务台面挨个落下；被拨倒打转，后倒平")
    let scene=ArtItem(kind:"场景",name:"服务台",detail:"白色台面；一枚铜钱被拨倒打转后倒平。")
    let alias=ArtItem(kind:"道具",name:"三枚铜钱")
    let reel=Reel(scene:"QC_SEGMENT",prompt:text,caption:"沈绫：走了几日？",end:240,refs:[lead.id,prop.id,scene.id])
    let source=Drama(boards:false,parts:[Chapter(seconds:10,shots:[reel])],art:[lead,scissors,prop,scene,alias],sceneLock:true)
    let check=source.captureCheck(0,0)
    precondition(!check.guide.contains("小银剪") && check.guide.contains("银顶针"))
    precondition(check.guide.contains("方形孔") && !check.guide.contains("打转") && !check.guide.contains("落下"))
    precondition(source.scopedDetail("三枚铜钱在桌上",for:reel)=="三枚铜钱在桌上")
    precondition(source.art.first?.detail==lead.detail && reel.repairCut()==120)
    let result=Inspection(verdict:"fail",reason:"冲突",correction:"禁止多余物件",issues:["action 肢体动作","continuity 接续跳位"])
    let prior=QualityRepair(result,attempt:1,steps:8)!
    precondition(prior.useTarget && prior.defects.count==2)
    precondition((try? source.repairPlan(0,0,report:result,previous:prior,steps:8,used:1,limit:2))==nil)
    var locked=reel;locked.guideID=UUID()
    precondition(locked.repairCut()==nil)
    var old=source
    let take=Take(url:file,availableFrames:240,signature:old.fingerprint(0,0),inspection:result,qcRepair:prior)
    old.parts[0].shots[0].takes=[take];old.parts[0].shots[0].choice=take.id
    precondition(old.work(0..<1).isEmpty && old.work(0..<1,repairing:true).count==1)
    precondition(old.workload(0..<1,workers:1,repairing:true)==[1])
    var split=old
    let plan=try old.repairPlan(0,0,report:result,previous:prior,steps:8,used:0,limit:3)!
    split.parts[0].shots[0].queueRepair(plan)
    let receipt=UUID()
    split.parts[0].shots[0].job=receipt
    split.parts[0].shots[0].stopSplit()
    let stopped=split.parts[0].shots[0]
    precondition(stopped.choice==take.id && stopped.blockedRepairChoice==take.id && stopped.job==nil && stopped.relatedJobs.contains(receipt))
    try d.open(old,new:true)
    d.remaining=1
    do { _=try d.queueQualityRepair(0,0,result,previous:prior,steps:8,used:0,limit:3);fatalError("split exceeds budget") } catch is Issue {}
    precondition(d.book.parts[0].shots[0].choice==take.id && d.book.parts[0].spent==0)
    d.remaining=nil
    try d.open(source,new:true)
    d.options.dub=false;d.options.music=false;d.options.assets=false;d.options.stopAfter = .video
    try await d.autoFilm(s)
    let current=d.book.parts[0].shots[0]
    precondition(current.accepted && current.takes.count==3 && current.media?.repairStartJob != nil)
    precondition(current.prompt==text && current.caption==reel.caption && d.book.parts[0].spent==4)
    precondition(d.book.parts[0].shots.count==1 && d.book.fresh(0,0) && current.repairStart==nil)
    let span=try await AVURLAsset(url:current.media!.url).load(.duration)
    precondition(abs(span.seconds-10)<0.05)
    let sampled=ShotCues.samples(0..<240,shot:current,prior:false)
    precondition(sampled.contains(119) && sampled.contains(120))
    try d.open(old,new:true)
    try await d.shootBatch(s,rows:d.shootingRows,inspect:true)
    let resumed=d.book.parts[0].shots[0]
    precondition(resumed.accepted && resumed.takes.count==2 && resumed.takes.first?.id==take.id)
    precondition(d.book.parts[0].spent==2 && resumed.media?.repairStartJob != nil)
    d.book.parts[0].shots[0].takes[1].inspection=nil
    let pendingReview=d.shootingRows
    precondition(pendingReview.count==1 && d.book.parts[0].shots[0].needsSplitReview)
    try await d.shootBatch(s,rows:pendingReview,inspect:true)
    precondition(d.book.parts[0].spent==2 && d.book.parts[0].shots[0].choice==resumed.choice && d.shootingRows.isEmpty)
    print("PASS legacy failure resumed with just two submissions, interrupted final QC resumed with zero additional submissions")
    print("PASS segment repair · filtered prop, budget gate, 2 rejects, staged retake, prior frame, 240 frames, seam review")
}

@MainActor func testStoryLinks(_ client:Client,_ clip:URL)async throws {
    let lead=ArtItem(name:"宁川",image:clip), visitor=ArtItem(name:"顾姐",image:clip)
    let hall=ArtItem(kind:"场景",name:"城南书铺")
    let table=ArtItem(kind:"场景",name:"柜台")
    let token=ArtItem(kind:"道具",name:"旧印")
    let first=Reel(scene:"1-1 城南书铺·雨夜",prompt:"Ning opens the box",handoff:"宁川举起旧印。切至明日车站。",
                   continuity:Continuity(pose:"举起旧印",next:"切到柜台"),refs:[lead.id,hall.id,token.id],
                   link:ShotLink(entry:"宁川进店",transition:"open",place:"城南书铺",light:"夜",hook:"印章是谁的？"))
    let second=Reel(scene:"1-2 柜台",prompt:"Ning studies the seal.\nHe turns his wrist. Cut to the truck.",refs:[lead.id,table.id,token.id])
    let day=Reel(scene:"1-3 柜台·天亮",prompt:"Ning turns",refs:[lead.id,table.id,token.id])
    let rows=[(0,0),(0,1),(0,2)]
    let story=Drama(style:"realism, natural daylight",parts:[Chapter(script:"谁的？",shots:[first,second,day])],art:[lead,visitor,hall,table,token],multi:true,sceneLock:true)
    let scheduled=story.previewSchedule(rows,assets:true)
    precondition(scheduled.parts[0].shots[1].tail && scheduled.parts[0].shots[1].sharedSet==hall.id)
    precondition(!scheduled.parts[0].shots[2].tail && scheduled.parts[0].shots[2].sharedSet==nil)
    precondition(scheduled.previewSchedule(rows,assets:true)==scheduled)
    let check=scheduled.captureCheck(0,1)
    precondition(!check.prompt.contains("truck") && !check.guide.contains("natural daylight") && !check.guide.contains("印章是谁的"))
    precondition(scheduled.lighting(0,1) == .night && scheduled.lighting(0,2) == .dawn)
    var match=story
    match.parts[0].shots[1].link=ShotLink(entry:"桌面已有旧印",transition:"match",place:"城南书铺",light:"雨夜",hook:"印章线索")
    let res=match.previewSchedule(rows)
    precondition(!res.parts[0].shots[1].tail && res.parts[0].shots[1].sharedSet==hall.id)
    precondition(scheduled.standardPrompt(hall).contains("Night scene") && !scheduled.standardPrompt(hall).contains("natural daylight"))
    let plan=try scheduled.standardPlan(0..<1,budget:1)
    precondition(plan.count==1 && plan.first?.id==hall.id)
    var manual=story
    manual.parts[0].shots[1].sceneID=UUID()
    precondition(!manual.previewSchedule(rows).parts[0].shots[1].tail)
    manual=story;manual.parts[0].shots[1].refs=[visitor.id,table.id]
    precondition(!manual.previewSchedule(rows).parts[0].shots[1].tail)
    print("PASS changed scene numbers, same-set reference budget, time guard, manual groups, camera changes and prompt isolation")

    let task=WritingDraft(key:"test",guide:"审查台词",reels:[Reel(prompt:"door\nwait",caption:"母亲：不要开门")])
    precondition(!ShotReplyIDs.canRetain("frame\n对白：不要开门") && ShotReplyIDs.canRetain("frame\nwait\n对白：不要开门"))
    let rawBoard:Obj=["id":"第 2 镜","refs":["01","2"],"speaker":"2","weight":"3"]
    let normalized=try ShotReplyIDs.initial(["data":["shots":[rawBoard,rawBoard]]],range:2...2)
    precondition(normalized.count==1 && normalized[0]["refs"] as? [Int]==[1,2] && normalized[0]["speaker"] as? Int==2)
    let planIDs=ShotReplyIDs.group([["shot":"02"],["shot":2]],field:"shot")
    precondition(planIDs[2]?.count==1)
    for invalid:Obj in [["shots":["id":2,"refs":[true]]],["shots":[rawBoard,["id":2,"refs":[4]]]],["shots":[]]] {
        do {_=try ShotReplyIDs.initial(invalid,range:2...2);fatalError("invalid response accepted")}catch is InvalidWriting {}
    }
    precondition(ShotReplyIDs.optionalFormat("缺少 shots 数组") && !ShotReplyIDs.optionalFormat("说话人不匹配") && !ShotReplyIDs.optionalFormat("剧情冲突"))
    print("PASS board and blocking normalization, conflict refusal and mandatory story checks")
    let ids=ShotReplyIDs.group([["id":"第 2 镜","frame":"a"],["id":2,"frame":"a"],["id":true],["id":3,"frame":"x"],["id":"03","frame":"y"]] as [Obj])
    precondition(ids[1]==nil && ids[2]?.count==1 && ids[3]?.count==2)
    let sample=WritingDraft(key:"id",guide:"check",reels:[Reel(prompt:"first\ntrack slowly"),Reel(prompt:"second\nwait")],polished:[0],failure:"优化 FLUX 与 H3 提示词 2–2 未完成")
    precondition(sample.blockedShot==1)
    let kept=try await client.refineShots(sample,review:false,model:"mock",original:"ID_FENCE",assets:[],auditAfter:true,progress:{_,_,_ in},checkpoint:{_ in})
    precondition(kept.reels==sample.reels && kept.checked.isEmpty && kept.report.retainedShots==[2] && kept.polished==[0,1])
    let suite="test.disk."+UUID().uuidString
    let defaults=UserDefaults(suiteName:suite)!
    let diskCacheKey=DiskHistory.key("a","b")
    DiskHistory(measured:Date(),value:DiskSnapshot(system:.init(total:123,free:23),output:nil)).store(diskCacheKey,defaults)
    precondition(DiskHistory.load(diskCacheKey,defaults)?.value.system.free==23 && DiskHistory.load(DiskHistory.key("a","c"),defaults)==nil)
    defaults.removePersistentDomain(forName:suite)
    print("PASS offline disk isolation and shot 2 mismatch retained for mandatory review")
    let guarded=try await client.refineShots(task,review:true,model:"mock",original:"NO_DROP_NEGATIVE",assets:[],progress:{_,_,_ in},checkpoint:{_ in})
    precondition(guarded.reels[0].caption=="母亲：不要开门" && guarded.checked.contains(0))
    try await testDialogueRecovery(client)
    print("PASS rejected a rewrite that removed a negative, retried the affected shot only")
    let p=Chapter(script:"【0—5秒｜车站·夜】\n等我。")
    precondition(p.polishProblem("【0—5秒｜车站·早】\n等我。") != nil)
    var chain=Drama(parts:[Chapter(script:"你拿什么担保？",shots:[first]),Chapter(script:"取出银剪。",shots:[Reel(prompt:"QC_JOIN_CASE")])],sceneLock:true)
    for e in 0...1 {
        let take=Take(url:clip,signature:chain.fingerprint(e,0),inspection:Inspection(verdict:"pass",reason:"通过",correction:""))
        chain.parts[e].shots[0].takes=[take]
        chain.parts[e].shots[0].choice=take.id
    }
    precondition(chain.episodeContext(1).contains("印章是谁的") && chain.episodeContext(0).contains("取出银剪"))
    precondition(chain.continuitySource(1,0)==nil && !chain.captureCheck(1,0).guide.contains("旧印"))
    let edge=chain.reviewSource(1,0)!
    precondition(edge.kind=="跨集承接" && chain.joinChanged(1,0))
    let review=try await client.inspectFilm(clip,images:[],goal:"QC_JOIN_CASE",model:"mock",cut:0..<120,prior:edge.prior,boundary:edge)
    precondition(review.approved)
    let drift=try await client.inspectFilm(clip,images:[],goal:"QC_SCORE_LOW",model:"mock",cut:0..<120,prior:edge.prior,boundary:edge)
    precondition(!drift.approved && drift.identityScore==73 && drift.issues?.contains("identity")==true)
    print("PASS below-threshold cross shot identity blocks inconsistent approval")
    let dual=try await client.inspectFilm(clip,images:[],goal:"QC_DUAL",model:"mock",cut:0..<120,prior:edge.prior,boundary:edge,secondReview:true)
    precondition(dual.approved && dual.strictReason=="背景亮度变化" && dual.secondOpinion?.total==85)
    var sleeve=SecondReview(identity:17,action:20,props:20,continuity:20,image:20,minorOnly:true,usable:true,blockers:[],reason:"马甲内搭为长袖",addressed:["identity"])
    sleeve.minorWardrobeOnly=true
    var outfit=Inspection(verdict:"fail",reason:"内搭袖长",correction:"",issues:["identity"],identityScore:90)
    var face=outfit,unknown=outfit
    face.reason="换脸且内搭长袖";unknown.identityScore=nil
    try outfit.reconcile(sleeve);try face.reconcile(sleeve);try unknown.reconcile(sleeve)
    precondition(outfit.approved && !face.approved && !unknown.approved)
    var hard=Inspection(verdict:"fail",reason:"伪字",correction:"去除",issues:["detail"])
    try hard.reconcile(dual.secondOpinion!)
    precondition(!hard.approved)
    var low=Inspection(verdict:"fail",reason:"背景亮度变化",correction:"固定亮度",issues:["detail"])
    let borderline=SecondReview(identity:18,action:17,props:17,continuity:17,image:15,minorOnly:true,usable:true,blockers:[],reason:"轻微光差",addressed:["detail"])
    try low.reconcile(borderline)
    precondition(low.approved && low.secondOpinion?.total==84)
    let exact=SecondReview(identity:17,action:16,props:16,continuity:16,image:15,minorOnly:true,usable:true,blockers:[],reason:"背景轻微偏暖",addressed:["detail"])
    let below=SecondReview(identity:17,action:16,props:16,continuity:15,image:15,minorOnly:true,usable:true,blockers:[],reason:"背景偏暖",addressed:["detail"])
    var atLimit=Inspection(verdict:"fail",reason:"背景亮度变化",correction:"固定亮度",issues:["detail"])
    var belowLimit=atLimit,criticalAtLimit=atLimit
    criticalAtLimit.reason="错人开口"
    try atLimit.reconcile(exact);try belowLimit.reconcile(below);try criticalAtLimit.reconcile(exact)
    precondition(atLimit.approved && exact.total==80 && atLimit.strictReason=="背景亮度变化")
    precondition(!belowLimit.approved && below.total==79 && belowLimit.reason.contains("未达 80 分"))
    precondition(!criticalAtLimit.approved && criticalAtLimit.reason.contains("关键缺陷"))
    print("PASS 80 inclusive, 79 held, wrong speaker blocked even at threshold")
    var missing=Inspection(verdict:"fail",reason:"关键动作缺失",correction:"补动作",issues:["action","detail"])
    do {try missing.reconcile(borderline);fatalError("missing issue")}catch is Issue {}
    precondition(!missing.approved && missing.secondOpinion==nil)
    var absent=Inspection(verdict:"fail",reason:"未见乱码，背景光差",correction:"固定亮度",issues:["detail"])
    try absent.reconcile(dual.secondOpinion!)
    precondition(absent.approved)
    var disputed=Inspection(verdict:"fail",reason:"观众手持同类物品，疑似道具重复",correction:"减少背景物件",issues:["prop"])
    let props=SecondReview(identity:19,action:19,props:18,continuity:18,image:17,minorOnly:true,usable:true,blockers:[],reason:"主角物件唯一，背景物件分属其他人。",addressed:["prop"])
    try disputed.reconcile(props)
    precondition(disputed.approved)
    var duplicate=Inspection(verdict:"fail",reason:"关键道具重复",correction:"只保留一件",issues:["prop"])
    try duplicate.reconcile(props)
    precondition(!duplicate.approved)
    var shield=Inspection(verdict:"fail",reason:"抬盾后变成双圆连体，有两个盾脐",correction:"",issues:["prop"])
    try shield.reconcile(props)
    precondition(!shield.approved)
    let patchReply:Obj=["isolatedProp":true,"remedy":["tactic":"patch","region":[300,300,430,420],"still":"桌上只放一只小碗"] as Obj]
    var bowl=Inspection(verdict:"fail",reason:"桌上小碗数量错误",correction:"",issues:["prop"])
    bowl.supplementPatch(patchReply)
    precondition(bowl.remedy==nil)
    try bowl.reconcile(props)
    bowl.supplementPatch(patchReply)
    precondition(bowl.remedy?.region==[300,300,430,420])
    print("PASS second opinion threshold and hard veto")
    let key=chain.reviewKey(1,0)
    chain.parts[1].shots[0].takes[0].checkedJoin=key
    precondition(chain.acceptedShot(1,0))
    chain.parts[0].shots[0].end-=6
    precondition(!chain.acceptedShot(1,0) && chain.work(0..<2).isEmpty)
    chain.parts[1].shots[0].manualOK=chain.parts[1].shots[0].choice
    precondition(chain.acceptedShot(1,0))
    let changes=[8:1.5,9:2.0,10:55.0,11:1.0,12:2.0,100:1.0,101:2.0,102:62.0,103:4.0,104:3.0]
    precondition(JoinScan.candidates(changes,0..<120).map(\.removed)==[10,18])
    precondition(JoinScan.candidates([8:1,9:27,10:51,11:28,12:4],0..<120).isEmpty)
    print("PASS cross-episode critic sees both edges, old approval invalidated on trim without rerender, edit safety")
}


func testH3Acceleration(live:Obj?=nil)throws {
    func required(_ d:Obj)->Obj {["input":["required":d]]}
    let control=H3Path.self
    var catalog=live ?? [
        "UNETLoader":required(["unet_name":[["h3_fl2va_int8.safetensors","minimax_h3_ref2va_pruned_bf16.safetensors"]]]),
        "VAELoader":required(["vae_name":[["h3_video_vae","h3_audio_vae"]]]),
        "CLIPLoader":required(["clip_name":[["qwen3_h3_int8"]]]),
        "LoraLoaderModelOnly":required(["lora_name":[[Catalog.ref8,Catalog.first8,Catalog.ref4]]]),
        control.sageNode:required(["model":["MODEL"],"sage_attention":[["auto"]]]),
        control.solNode:required(["model":["MODEL"],"tau":["FLOAT"]]),
        "KSamplerSelect":required(["sampler_name":["COMBO",["options":["euler","res_multistep"]]] as [Any]]),
        "BasicScheduler":required(["steps":["INT"]])
    ]
    let standard=Catalog(nodes:catalog)
    precondition(standard.solReady && !standard.vsaReady)
    catalog["UNETLoader"]=required(["unet_name":[standard.unets+[control.int8]]])
    catalog["LoraLoaderModelOnly"]=required(["lora_name":[standard.loras+[control.turbo,control.gate]]])
    catalog[control.vsaNode]=required(["model":["MODEL"],"gate_file":[[control.gate]],"sparsity":["FLOAT"]])
    let ready=Catalog(nodes:catalog)
    precondition(ready.vsaReady && Catalog.allowH3Patches("RTX 4090",flags:[]))
    precondition(!Catalog.allowH3Patches("RTX 4090",flags:["--use-sage-attention"]) && !Catalog.allowH3Patches("CPU",flags:[]))
    let role=ArtItem(name:"林舟",image:URL(fileURLWithPath:#filePath))
    let calm=Reel(prompt:"中景，林舟坐在窗旁",refs:[role.id])
    var drama=Drama(parts:[Chapter(shots:[calm])],art:[role],multi:true)
    func path(_ review:Bool=true,_ denied:Set<H3Path>=[])->H3Path {
        drama.chooseH3(0,0,review:review,route:drama.shotRoute(0,0,review:review),blocked:denied)
    }
    precondition(path() == .sage)
    drama.h3Policy = .trial
    precondition(path() == .sage && path(false) == .sage && path(true,[.vsa]) == .sage)
    drama.parts[0].shots[0].caption="你来了"
    precondition(path() == .sage)
    drama.parts[0].shots[0].caption=""
    drama.parts[0].shots[0].prompt="情绪特写"
    precondition(path() != .vsa)
    drama.parts[0].shots[0].tail=true
    precondition(path() != .vsa)
    drama.parts[0].shots[0]=Reel(prompt:"无人空镜")
    precondition(path() == .sol && path(true,[.sol]) == .sage && path(true,[.sage]) == .original)
    drama.productionGrade = .cinema
    precondition(path() == .sage)
    drama.automaticDispatch=false
    precondition(path() == .original)
    print("PASS H3 scope, no dialogue, close-up, tail or cinema sparse overrides")
    var graphs=Obj()
    for count in [0,1,3,9] {
        let names=(0..<count).map{"check\($0).png"}
        let refs=count>0
        var p=Project(address:"localhost",shots:["Hold a static medium shot in daylight."],width:1280,mode:refs ? "参考图视频":"文生视频")
        p.h3Path=refs ? .vsa:.sol
        p.shotRoute=ShotRoute(steps:8,reason:refs ? "单人镜头":"独立环境",family:refs ? "单人镜头":"常规")
        p.picture=names.first;p.remoteImage=p.picture
        p.extraPictures=Array(names.dropFirst());p.remotePictures=p.extraPictures
        p.h3Writing=H3Writing(roles:names.indices.map{$0==0 ? "角色":"道具"})
        let model=try ready.videoModels(p)
        precondition(model.steps==8 && model.base != control.int8)
        let base=model.graph(p.shots[0],p.width,image:names.first,seed:431,ref:refs,more:Array(names.dropFirst()),finalPrompt:p.promptForVideo(0))
        let graph=ready.accelerated(base,p)
        let expected:H3Path=count==0 ? .sol:.sage
        precondition(H3Path.actual(graph)==expected)
        if expected == .vsa {precondition(graph["82"]==nil)}
        let call=WorkflowCall(p,graph:graph)
        precondition(call.acceleration==expected && call.seed==431 && call.samplingSteps==8)
        let (_,sent)=try p.preparedRequest(graph,id:"probe",boardImages:[],start:nil,end:nil)
        precondition(sent?.check(graph)==true && sent?.pictures.count==count)
        var altered=graph;altered["9"]=["class_type":"RandomNoise","inputs":["noise_seed":432]] as Obj
        precondition(sent?.check(altered)==false)
        var metadata=graph,node=graph["81"] as! Obj
        node["_meta"]=["title":"harmless server label"];metadata["81"]=node
        precondition(sent?.check(metadata)==true)
        metadata["6"]=base["6"]
        precondition(sent?.check(metadata)==false && H3Path.actual(metadata) == .original)
        var inspector=CloudWorkflow(id:"probe",phase:"检查",title:"")
        inspector.unpack(graph)
        precondition(inspector.h3Path==expected && inspector.input?.h3Chain==sent?.h3Chain)
        if live != nil {graphs[String(count)]=graph}
        if refs {
            precondition(H3Path.actual(standard.accelerated(base,p)) == .sage)
            p.h3Writing?.roles=Array(repeating:"道具",count:count)
            precondition(H3Path.actual(ready.accelerated(base,p)) == .sage)
        }
        var missing=catalog;missing.removeValue(forKey:control.sageNode);missing.removeValue(forKey:control.vsaNode)
        precondition(H3Path.actual(Catalog(nodes:missing).accelerated(base,p)) == .original)
        p.workflowCalls=[call];p.receipt="waiting"
        precondition(!p.withdrawAcceleration() && H3Path.actual(ready.accelerated(base,p)) == .original)
        p.confirmedFailure="waiting"
        let withdrawn=p.withdrawAcceleration()
        precondition(withdrawn && p.h3Path == .original && p.shotRoute?.steps==8 && p.actualH3==expected)
        p.h3Path = .sage;p.receipt=nil;p.shotRoute = .protect("保护")
        precondition(H3Path.actual(ready.accelerated(base,p)) == .original)
        p.api=Data()
        precondition(H3Path.actual(ready.accelerated(base,p)) == .original)
    }
    if live != nil {try json(graphs).write(to:URL(fileURLWithPath:"dist/h3-431/check-graphs.json"))}
    print("PASS H3 0/1/3/9 refs, gates, sampling, same seed, delivery and mirror, failures and uncertain receipts")
}

func testEditablePrompts()throws {
    try testH3Acceleration()
    try testH3Writing()
    let cast=ArtItem(name:"林舟",detail:"黄色雨衣")
    let kite=ArtItem(kind:"道具",name:"燕子风筝",detail:"白色三角补丁")
    let pier=ArtItem(kind:"场景",name:"木栈桥",detail:"木板潮湿")
    var r=Reel(prompt:"雨中栈桥\n向前走\n镜头跟随\n对白：林舟：走吧。",caption:"另剪字幕",
               refs:[cast.id,kite.id,pier.id],link:ShotLink(entry:"举起风筝",transition:"open",place:"海港",light:"雨夜",hook:"未解之谜"),
               beat:Beat(purpose:"迎风起跑",scale:"近景",axis:"向右",cut:"银幕切点"))
    let saved=r
    var pool=[cast,kite,pier]+(1...6).map{ArtItem(kind:"道具",name:"标记\($0)")}
    for n in pool.indices {pool[n].image=URL(fileURLWithPath:"/tmp/ref\(n).png")}
    let timed="@[木栈桥]\n[0%] @[林舟] 独自站立 [40%] @[燕子风筝] 入画 [80%] @[标记6] 飘落"
    let lead=Reel(prompt:timed,end:360,refs:pool.map(\.id))
    let times=ShotCues.samples(0..<360,shot:lead,prior:false)
    precondition(times.count==9 && Set([0,141,147,285,291,359]).isSubset(of:Set(times)))
    var guided=lead
    guided.middleGuide=EndGuide(file:pool[0].image!,index:183)
    let narrow=ShotCues.samples(120..<240,shot:guided,prior:true)
    precondition(narrow.count==7 && narrow.contains(183) && narrow.first==120 && narrow.last==239)
    print("PASS QC frame budget, timed entrances, trimmed shot and mid-guide")
    let sample=Drama(boards:false,parts:[Chapter(shots:[lead])],art:pool,multi:true)
    var ready=try sample.previewPrompts(0,0)
    let full=ready.promptForVideo(0)
    precondition(full.contains("[6.00s–12.00s] <Subject 2> 燕子风筝") && full.contains("[12.00s–15.00s] <Subject 9> 标记6") && !full.contains("@["))
    let person=ArtItem(name:"沈绫"),look=ArtItem(kind:"造型",name:"沈绫")
    let typed=try ShotCues.render("@[沈绫] @[造型｜沈绫]",assets:[look,person],refs:[look,person],offset:1,end:240)
    precondition(typed=="<Picture 3> 沈绫 <Picture 2> 沈绫")
    do {_=try ShotCues.resolve("沈绫",assets:[person,ArtItem(name:"沈绫")]);fatalError("ambiguous actor")}catch is Issue{}
    print("PASS same-name cast and wardrobe, typed binding, duplicate actor rejected")
    let swapped=try ShotCues.render(timed,assets:pool,refs: Array(pool.reversed()),offset:0,end:240)
    precondition(swapped.contains("[4.00s–8.00s] <Picture 8> 燕子风筝"))
    let offset=try ShotCues.render(timed,assets:pool,refs:[cast],offset:1,end:120)
    precondition(offset.contains("<Picture 2> 林舟") && offset.contains("[2.00s–4.00s] 燕子风筝"))
    for bad in ["@[失效]","[30%] 走","[0%] 站 [70%] 走 [60%] 停","[0%] 走 [100%] 停","<Picture 3> 走"] {
        do {_=try ShotCues.render(bad,assets:pool,refs:pool,offset:0,end:240);fatalError("accepted invalid cue")}catch is Issue{}
    }
    let filenames=(1...9).map{"\($0).png"}
    ready.remoteImage=filenames[0];ready.remotePictures=Array(filenames.dropFirst())
    let mid=EndGuide(file:pool[0].image!,index:144)
    ready.middleGuide=mid
    var wired=Models(base:"b",clip:"c",video:"v",audio:"a").graph(ready.guided(ready.shots[0]),1280,image:filenames[0],seed:7,ref:true,more:Array(filenames.dropFirst()),frames:362,finalPrompt:ready.promptForVideo(0))
    try mid.apply(&wired,remote:"mid.png",frames:362,middle:true)
    let record=try ready.preparedRequest(wired,id:"test",boardImages:[],start:nil,end:nil,middle:"mid.png").1!
    precondition(record.check(wired) && record.pictures.count==10 && record.middleIndex==144)
    var midNode=wired["91"] as! Obj,midArgs=midNode["inputs"] as! Obj
    midArgs["frame_idx"]=145;midNode["inputs"]=midArgs;wired["91"]=midNode
    precondition(!record.check(wired))
    print("PASS 9 refs, timings, reorder, missing asset, opening offset, extra middle guide and wrong frame rejected")
    var legacy=Reel(prompt:"云层")
    legacy.movementText="向左摇"
    legacy.movementText=""
    precondition(legacy.prompt=="云层")
    r.openingText="风起\n雨停"
    precondition(r.openingText=="风起 雨停" && r.movementText=="向前走\n镜头跟随")
    r.movementText="向右奔跑"
    precondition(r.prompt=="风起 雨停\n向右奔跑\n对白：林舟：走吧。" && r.caption=="另剪字幕")
    let original=Drama(parts:[Chapter(shots:[r,r])],art:[cast,kite,pier],multi:true,automaticDispatch:true,sceneLock:true)
    var story=original
    let fingerprint=story.fingerprint(0,0),next=story.fingerprint(0,1)
    r.overrideDetail(kite,"红色右翼")
    story.parts[0].shots[0]=r
    precondition(original.parts[0].shots[0].assetDetails==nil && story.fingerprint(0,0) != fingerprint && story.fingerprint(0,1)==next)
    precondition(story.art[1].detail==kite.detail && story.parts[0].shots[1].forThisShot(kite)==kite)
    r.lightingNote="左侧灯火"
    r.consistencyNote="保持衣领不翻折"
    story.parts[0].shots[0]=r
    let preview=try story.previewPrompts(0,0)
    let video=preview.promptForVideo(0)
    precondition(["左侧灯火","衣领不翻折","红色右翼","向右奔跑","风起 雨停"].allSatisfy(video.contains))
    precondition(!["另剪字幕","未解之谜","银幕切点","走吧","白色三角补丁"].contains(where:video.contains))
    let graph=Models(base:"a",clip:"b",video:"c",audio:"d").graph(preview.guided(preview.shots[0]),1280,image:nil,seed:77,finalPrompt:video)
    let input=(graph["8"] as! Obj)["inputs"] as! Obj
    precondition(input["prompt"] as? String==video)
    var shot=Project(address:"",shots:["首行\n次行"],width:1280,mode:"分镜视频")
    shot.visualGuide="场景描述"
    let board=(shot.boardGraph()["4"] as! Obj)["inputs"] as! Obj
    shot.cursor=1
    precondition(board["text"] as? String==shot.promptForBoard(0))
    story.art[1].drawingPrompt="自定义图"
    let copy=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(story))
    precondition(copy==story && copy.standardPrompt(copy.art[1])=="自定义图" && copy.art[1].line==kite.line)
    r.overrideDetail(kite,nil)
    precondition(r.assetDetails==nil)
    r.job=UUID()
    let frozen=r
    r.openingText="替换"
    r.movementText="另一动作"
    r.overrideDetail(kite,"删除")
    precondition(r==frozen && saved.caption==r.caption)
    print("PASS per-shot prompt edits, scoped assets, conditional guide text, board and H3 input parity, history locks")
}

func testH3Writing()throws {
    let marks=[3,15,27].map{InkMark(frame:$0,text:"我们一起回家吧",box:CGRect(x:0.35,y:0.04,width:0.30,height:0.06),confidence:0.94)}
    let phrase="林舟：我们一起回家吧。"
    precondition(InkPlan.decide(marks,phrase,"",false,[]).cut>0)
    precondition(InkPlan.decide(marks,phrase,"手机屏幕",false,[]).cut==0)
    precondition(InkPlan.decide(marks,"","",false,[]).cut==0)
    precondition(InkPlan.decide([marks[0]],phrase,"",false,[]).cut==0)
    precondition(InkPlan.decide(marks,phrase,"",false,[CGRect(x:0.35,y:0.03,width:0.25,height:0.36)]).blocked)
    precondition(InkPlan.decide(marks,phrase,"",true,[]).blocked)
    print("PASS caption OCR guard, ambiguity, phones, protected subjects and safe framing")
    let model=Models(base:"b",clip:"c",video:"v",audio:"a")
    for mode in ["T2VA","I2VA","FL2VA","L2VA","Ref2VA"] {
        let first=["I2VA","FL2VA"].contains(mode),last=["L2VA","FL2VA"].contains(mode),ref=mode=="Ref2VA"
        var p=Project(address:"",shots:["A sign reads \"杭州\".\n对白：你好"],width:1280,mode:ref ? "参考图视频":first ? "首帧视频":"文生视频")
        precondition(p.promptForVideo(0).contains("sound_effects:"))
        p.h3Writing=H3Writing(end:120,cleanPicture:true)
        precondition(p.promptForVideo(0).contains("No subtitles"))
        if first || ref {p.picture="local";p.remoteImage="a.png"}
        if last {p.endGuide=EndGuide(file:URL(fileURLWithPath:"b"),index:119)}
        let text=p.promptForVideo(0)
        precondition(p.h3Mode==mode && text.contains("杭州") && !text.contains("你好") && text.contains("5.00"))
        precondition(text.hasPrefix("subject_definitions:")==ref && text.contains("integrated_multimodal_description: [Shot 1]") != ref)
        var g=model.graph("",1280,image:p.remoteImage,seed:1,ref:ref,finalPrompt:text)
        try p.endGuide?.apply(&g,remote:"b.png",frames:124)
        let sent=try p.preparedRequest(g,id:"probe",boardImages:[],start:nil,end:last ? "b.png":nil).1!
        precondition(sent.check(g))
        var invalid=p
        invalid.shots=["An unknown <Picture 11>."]
        do {try invalid.validateH3(g);fatalError("orphan reference")}catch is Issue{}
        if last {
            var n=g["89"] as! Obj,f=n["inputs"] as! Obj
            f["frame_idx"]=118;n["inputs"]=f;g["89"]=n
            precondition(!sent.check(g))
            do {try p.validateH3(g);fatalError("wrong tail")}catch is Issue{}
        }
    }
    print("PASS H3 five modes, post-dubbing, legacy replay, payload and tail drift")
}

@MainActor func testPictures(_ s:Studio,_ c:Client)async throws {
    let d=Director(),a=ArtItem(name:"REDRAW_ONCE",detail:"发髻，紧抱木匣"),bad=ArtItem(name:"BAD_PORTRAIT")
    try d.open(Drama(parts:[Chapter(shots:[Reel(prompt:"portrait",refs:[bad.id])])],art:[a,bad],multi:true),new:true)
    let text=d.book.standardPrompt(a)
    precondition(text.contains("Single portrait") && !text.contains("character sheet") && !text.contains("紧抱"))
    precondition(ArtItem(name:"老师傅们").groupRole)
    let low=try PictureResult.parse(["verdict":"pass","reason":"五官不符","issues":[],"identityScore":84],compare:true)
    precondition(!low.approved && low.issues.contains("identity"))
    let unknown=try PictureResult.parse(["verdict":"pass","reason":"无对照","issues":[]],compare:true)
    precondition(unknown.verdict=="uncertain")
    precondition((try? PictureResult.parse(["verdict":"pass","reason":"异常","issues":["smear"]],compare:false))==nil)
    let before=try await c.get("counts")
    try await d.standard(s,id:a.id,inBatch:true)
    let ok=d.book.art[0]
    let redo=Project.read().first{$0.id==ok.standardJob}
    precondition(redo?.imageRedo==true && redo?.shots.first?.contains("crisp single edges")==true && ok.image != nil)
    let success=d.book.lastCheck(a.id)!
    let prompts=RepairPrompts(book:d.book,item:ok,jobs:[])
    precondition(prompts.first.contains(text) && prompts.failed==prompts.first && prompts.check?.result.verdict=="fail")
    precondition(success.verifiedRepair==true && success.sentDrawing==redo?.shots.first && success.remedy?.attempt==1)
    precondition(Evo.repairFact(success,title:"测试",name:a.name,style:d.book.style) != nil)
    let replacement=d.book.directory.appendingPathComponent("variant.png")
    var bytes=try Data(contentsOf:ok.image!);bytes.append(0);try bytes.write(to:replacement)
    try await d.bindChecked(s,id:a.id,url:replacement,variant:"new")
    precondition(d.book.lastCheck(a.id)?.result.identityScore==92)
    do {try await d.standard(s,id:bad.id,inBatch:true);fatalError("bad picture accepted")}catch is PictureBlocked {}
    precondition(d.book.art[1].image==nil && d.book.art[1].pendingImage==nil)
    let after=try await c.get("counts")
    precondition((after["stillPosts"] as! Int)==(before["stillPosts"] as! Int)+4)
    d.book.art[1].image=ok.image
    do {_=try await d.makeJob(s,0,0);fatalError("old bad reference admitted")}catch is PictureBlocked {}
    precondition(d.book.parts[0].shots[0].job==nil)
    var job=Project(address:"local",shots:["x"],width:1280,mode:"参考图视频")
    job.directorKey="test";job.picture=ok.image!.path;job.imageSeals=[ok.image!.path:"invalid"]
    do {try job.verifyImages(boardOnly:false);fatalError("stale approval accepted")}catch is Issue {}
    let approvedHash=try PictureReview.hash(ok.image!)
    job.imageSeals=[ok.image!.path:approvedHash]
    var fork=Project(address:"local",shots:["new"],width:1280,mode:"参考图视频")
    let copy=try d.book.copyIn(ok.image!)
    fork.picture=copy.path;fork.endGuide=EndGuide(file:ok.image!,index:119);fork.inheritImageReview(job)
    precondition(fork.requiresImageReview)
    try fork.verifyImages(boardOnly:false)
    try bytes.write(to:copy)
    do {try fork.verifyImages(boardOnly:false);fatalError("edited copy admitted")}catch is Issue {}
    print("PASS image QC, bounded redraw, identity comparison, legacy image block and changed bytes")
    let batch=Director()
    let item=ArtItem(kind:"道具",name:"BATCH_REPAIR",image:ok.image,standardJob:UUID())
    let reject=ArtItem(kind:"场景",name:"BAD_PORTRAIT",image:ok.image,standardJob:UUID())
    var locked=reject;locked.id=UUID();locked.locked=true
    var manual=reject;manual.id=UUID();manual.manualPicture=true
    var frozen=reject;frozen.id=UUID()
    var pending=reject;pending.id=UUID();pending.pendingImage=UUID()
    var active=Reel(prompt:"busy",refs:[frozen.id]);active.job=UUID()
    try batch.open(Drama(parts:[Chapter(shots:[active])],art:[item,reject,locked,manual,frozen,pending,ArtItem(name:"missing"),ArtItem(kind:"声线"),ok]),new:true)
    let plan=AssetAuditPlan(batch.book)
    precondition(plan.count==7 && plan.eligible==Set([ok.id,item.id,reject.id]))
    let priorPosts=(try await c.get("counts"))["stillPosts"] as! Int
    try await batch.auditAssets(s,plan,repair:true)
    let newPosts=(try await c.get("counts"))["stillPosts"] as! Int
    precondition(newPosts==priorPosts+2 && batch.auditReport?.fixed==1 && batch.auditReport?.passed==1)
    precondition(batch.auditReport?.issues.count==5 && batch.auditReport?.skipped==1)
    precondition(batch.book.art[0].standardJob != item.standardJob && batch.book.art[1].image==reject.image)
    try await batch.auditAssets(s,AssetAuditPlan(batch.book),repair:false)
    let lastPosts=(try await c.get("counts"))["stillPosts"] as! Int
    precondition(newPosts==lastPosts && batch.auditReport?.fixed==0)
    print("PASS batch asset audit, single redraw, protected images, failed replacement and check-only")
    let crowd=Director(),group=ArtItem(name:"六名女武师",detail:"六人不同面孔")
    var script=Drama(parts:[Chapter(shots:[Reel(refs:[group.id])])],art:[group])
    script.checks=["one","two"].map{PictureReview(id:group.id,file:replacement,digest:$0,context:group.reviewLine,anchors:[],model:"mock",result:PictureResult(verdict:"fail",reason:"人数错误",issues:["layout"],identityScore:nil))}
    try crowd.open(script,new:true)
    try await crowd.standard(s,id:group.id,inBatch:true)
    let afterSplit=(try await c.get("counts"))["stillPosts"] as! Int
    precondition(afterSplit==lastPosts+2 && crowd.book.art[0].groupJobs==nil && crowd.book.art[0].image != nil)
    precondition(crowd.book.lastCheck(group.id)?.result.approved==true && crowd.book.checks?.count==5)
    print("PASS split cast two mock jobs, two source reviews and approved combined reference")
    let anchor=ArtItem(name:"赵凯",detail:"寸头，黑马甲",image:ok.image,standardJob:UUID())
    let look=ArtItem(kind:"造型",name:"赵凯",detail:"黑马甲，寸头")
    let ref=Reel(refs:[anchor.id,look.id])
    let example=Drama(parts:[Chapter(shots:[ref]),Chapter(shots:[Reel(refs:[anchor.id])])],art:[look,anchor])
    precondition(example.standardOrder([look,anchor]).first?.id==anchor.id)
    precondition(example.affectedShots(anchor.id).count==2 && example.affectedShots(look.id).first?.shot==ref.id)
    precondition(example.standardPrompt(anchor).contains("buzz cut") && !ArtItem(detail:"非寸头").requiresBuzzCut)
    let dependency=Director()
    var broken=anchor;broken.name="BAD_PORTRAIT";var outfit=look;outfit.name=broken.name
    try dependency.open(Drama(parts:[Chapter(shots:[ref])],art:[outfit,broken]),new:true)
    dependency.automated=true
    do {try await dependency.prepareStandards(s,[outfit],budget:2,library:true);fatalError("failed identity admitted")}catch is Issue {}
    let afterBlock=(try await c.get("counts"))["stillPosts"] as! Int
    precondition(afterBlock==afterSplit+1 && s.noticeAsset==broken.id && dependency.book.art[0].image==nil)
    s.noticeAsset=nil
    let resume=Director()
    broken.name="ANCHOR_REPAIR";outfit.name=broken.name
    try resume.open(Drama(parts:[Chapter(shots:[ref])],art:[outfit,broken]),new:true)
    resume.automated=true
    try await resume.prepareStandards(s,[outfit],budget:2,library:true)
    let afterResume=(try await c.get("counts"))["stillPosts"] as! Int
    precondition(afterResume==afterBlock+2 && resume.book.art[0].image != nil && resume.book.art[1].standardJob != broken.standardJob)
    precondition(resume.book.lastCheck(broken.id)?.result.approved==true && resume.book.lastCheck(outfit.id)?.result.approved==true)
    let direct=Director()
    var sample=ArtItem(kind:"道具",name:"测试书",detail:"一本",imageIssue:"结构错误")
    var exampleBook=Drama(parts:[Chapter()],art:[sample])
    exampleBook.checks=[PictureReview(id:sample.id,file:replacement,digest:"mock",context:"",anchors:[],model:"mock",result:PictureResult(verdict:"fail",reason:"数量错误",issues:["layout"],identityScore:nil))]
    try exampleBook.applyAdvice("只展示一册完整的书",original:sample,project:exampleBook.id)
    sample=exampleBook.art[0]
    let exact=exampleBook.finalArtText(sample)
    try direct.open(exampleBook,new:true)
    try await direct.standard(s,id:sample.id,inBatch:true,fix:"不应再次改写")
    precondition(direct.book.lastCheck(sample.id)?.sentDrawing==exact && direct.book.art[0].confirmedDrawing==nil)
    print("PASS manual full preview equals next submitted and reviewed prompt, consumed once")
    let bound=Director()
    var retained=ArtItem(kind:"道具",name:"旧片道具",image:ok.image,standardJob:UUID())
    retained.batchBlocked=true;retained.imageIssue="上次复核失败"
    var checkBook=Drama(parts:[Chapter(),Chapter()],art:[retained])
    var street=ArtItem(kind:"场景",name:"街区",detail:"【布局】台阶前有软垫，左边空花坛；【核心陈设】大屏幕一台、监视器一台。")
    let plannedSet=checkBook.finalArtText(street)
    precondition(plannedSet.contains("padded mat") && plannedSet.contains("empty planter") && plannedSet.contains("one each"))
    street.drawingPrompt="自定义街道"
    precondition(street.setRequirements.isEmpty)
    street.drawingPrompt=nil;street.detail="【布局】无软垫，不设监视器；【核心陈设】石阶。"
    precondition(street.setRequirements.isEmpty)
    var slate=ArtItem(kind:"道具",name:"场记板",detail:"【构造】可开合；【基准状态】合上。")
    precondition(checkBook.finalArtText(slate).contains("touching edge to edge") && slate.propStructure?.check.contains("合拢")==true)
    slate.detail="【基准状态】打开。"
    precondition(checkBook.finalArtText(slate).contains("raised diagonally") && slate.propStructure?.check.contains("抬起")==true)
    slate.detail="【构造】可开合"
    precondition(!checkBook.finalArtText(slate).contains("raised diagonally") && !checkBook.finalArtText(slate).contains("touching edge to edge"))
    print("PASS explicit set fixtures and separate open, closed and unspecified slate states")
    let badCheck=PictureReview(id:retained.id,file:ok.image!,digest:try PictureReview.hash(ok.image!),context:"",anchors:[],model:"mock",result:PictureResult(verdict:"fail",reason:"类别错误",issues:["other"],identityScore:nil))
    checkBook.checks=[badCheck]
    precondition(checkBook.boundRepairIDs==[retained.id])
    checkBook.art[0].manualPicture=true
    precondition(checkBook.boundRepairIDs.isEmpty)
    checkBook.art[0].manualPicture=nil
    checkBook.art[0].locked=true
    precondition(checkBook.boundRepairIDs.isEmpty)
    checkBook.art[0].locked=false
    try bound.open(checkBook,new:true)
    try await bound.prepareLibrary(s,budget:1)
    precondition(bound.book.blockedStandards.isEmpty && bound.book.art[0].image==ok.image)
    print("PASS prior failures eligible for resume, manual/locked excluded, valid recheck without redraw")
    let queue=Director()
    let parent=ArtItem(name:"BAD_PORTRAIT"),costume=ArtItem(kind:"造型",name:"BAD_PORTRAIT · 雨衣")
    let room=ArtItem(kind:"场景",name:"晴天小院",drawingPrompt:"晴天小院 No text.")
    let fixed=ArtItem(kind:"道具",name:"锁定缺图",locked:true)
    let sharedShot=Reel(refs:[parent.id,costume.id,room.id,fixed.id])
    let fixture=Drama(parts:[Chapter(shots:[sharedShot]),Chapter()],art:[costume,parent,room,fixed])
    try queue.open(fixture,new:true)
    let startCount=(try await c.get("counts"))["stillPosts"] as! Int
    do {try await queue.prepareLibrary(s,budget:5);fatalError("不合格底图不得开拍")}catch let issue as Issue {
        precondition(issue.text.contains("待修复 2 项") && issue.text.contains("等待对照 1 项") && issue.text.contains(room.name)==false)
    }
    let posted=(try await c.get("counts"))["stillPosts"] as! Int
    precondition(posted==startCount+3 && queue.book.art[2].image != nil && queue.book.art[0].image==nil)
    precondition(queue.book.blockedStandards.count==2 && queue.book.waitingStandards(for:parent.id).map(\.id)==[costume.id])
    precondition(queue.book.parts[0].shots[0].job==nil && queue.book.art[0].imageIssue==nil)
    let roundtrip=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(queue.book))
    precondition(roundtrip.blockedStandards.count==2 && !roundtrip.art[2].needsStandard)
    let uncertain=Director()
    let unresolved=ArtItem(name:"待核对",pendingImage:UUID())
    try uncertain.open(Drama(parts:[Chapter()],art:[room,unresolved]),new:true)
    do {try await uncertain.prepareLibrary(s,budget:2);fatalError("未核对回执必须停止")}catch is Issue{}
    let postGuard=(try await c.get("counts"))["stillPosts"] as! Int
    precondition(postGuard==posted && uncertain.book.art[1].pendingImage==unresolved.pendingImage)
    s.noticeAsset=nil
    print("PASS deferred failed base and locked prop, independent same-shot scene, persistent queue, receipt stop and no video")
    print("PASS identity before costume, single repair limit, shared shot links and haircut constraints")
    try await testPortraitLock(s,c,ok.image!,replacement)
}

@MainActor func testPortraitLock(_ s:Studio,_ c:Client,_ oldURL:URL,_ changedURL:URL)async throws {
    let d=Director()
    var actor=ArtItem(name:"STYLE_DRIFT",detail:"乌发低髻，月白交领衫，青绿长裙",standardJob:UUID(),manualPicture:false)
    try d.open(Drama(style:"",parts:[Chapter(shots:[Reel(prompt:"scene",refs:[actor.id])])],art:[actor]),new:true)
    let old=try d.book.copyIn(oldURL),changed=try d.book.copyIn(changedURL)
    actor.image=changed
    d.book.art[0]=actor
    let original=try PictureReview.hash(old),current=try PictureReview.hash(changed)
    let legacy="单人标准图\n"+actor.line+"\n\n1"
    let failed=PictureResult(verdict:"fail",reason:"拼贴重影",issues:["layout","ghost","smear"],identityScore:nil)
    let passed=PictureResult(verdict:"pass",reason:"无重影",issues:[],identityScore:nil)
    d.book.checks=[
        PictureReview(id:actor.id,file:old,digest:original,context:legacy,anchors:[],model:s.model,result:failed),
        PictureReview(id:actor.id,file:changed,digest:current,context:legacy,anchors:[],model:s.model,result:passed)]
    precondition(d.book.preRepairPortrait(actor)?.file==old)
    precondition(d.book.regenerationLabel(actor)=="按原画风重绘" && d.book.needsStyleReview(actor,d.book.lastCheck(actor.id)!))
    var manual=actor;manual.manualPicture=true
    precondition(d.book.preRepairPortrait(manual)==nil)
    var other=actor;other.id=UUID()
    precondition(d.book.preRepairPortrait(other)==nil)
    let before=try await c.get("counts")
    do {try await d.withViews(10){try await d.completeViews(s,actor.id)};fatalError("drift used as identity")}
    catch let b as PictureBlocked {precondition(b.result.issues==["style"])}
    let checked=try await c.get("counts")
    precondition((before["stillPosts"] as! Int)==(checked["stillPosts"] as! Int) && d.book.guides==nil)
    let locked=d.book.art[0]
    precondition(locked.portraitStyle?.digest==original && d.book.style.isEmpty)
    precondition(Director().book.art[0].portraitStyle==locked.portraitStyle)
    do {try await d.standard(s,id:actor.id,inBatch:true);fatalError("photograph accepted as anime")}
    catch let b as PictureBlocked {precondition(b.result.issues==["style"])}
    let after=try await c.get("counts")
    precondition((after["stillPosts"] as! Int)==(checked["stillPosts"] as! Int)+2)
    precondition(d.book.art[0].image==changed && d.book.art[0].pendingImage==nil)
    let jobs=Project.read().filter{$0.creationGoal==actor.line}
    precondition(jobs.count==2 && jobs.contains{$0.imageRedo==true})
    for job in jobs {
        let graph=try obj(job.api!)
        precondition(job.portraitTargetText==d.book.portraitTarget(locked)?.text && job.shots[0].hasPrefix(job.portraitTargetText!))
        precondition(job.shots[0].contains("低饱和色彩") && job.shots[0].contains("交领") && job.picture==nil)
        precondition(PromptDelivery.fields(graph,"4")?["prompt"] as? String==job.shots[0])
    }
    var asym=d.book
    asym.art[0].detail+="，右鬓一缕白发（自身右侧），右鬓垂一缕白发"
    let side=try asym.makeGuide(.angle,[actor.id],shot:nil,angle:.profile)
    precondition(!side.prompt.contains("一缕白发") && side.prompt.contains("右鬓完全藏于头部远侧"))
    precondition(side.sources[0].line.contains("一缕白发"))
    let angle=try d.book.makeGuide(.angle,[actor.id],shot:nil,angle:.rear)
    precondition(angle.prompt.contains("低饱和色彩") && angle.style.isEmpty)
    var variant=d.book
    variant.style=Looks.presets[0].1
    variant.art[0].drawingPrompt="青绿长裙"
    let prompt=variant.standardPrompt(variant.art[0])
    precondition(prompt.contains("Live-action photographic") && !prompt.contains("Japanese 2D anime") && prompt.hasSuffix("青绿长裙"))
    let good:Obj=["verdict":"pass","reason":"可辨","issues":[],"costumeOK":true,"angleOK":true,"styleOK":true]
    precondition((try? PictureResult.parse(good,compare:false,strict:true,medium:.anime))==nil)
    precondition((try? PortraitStyle.parse(["clear":false],digest:"x"))==nil)
    precondition((try? PortraitStyle.parse(["clear":true,"medium":"bad","edges":"fine","shading":"soft","palette":"muted"],digest:"x"))==nil)
    print("PASS portrait style recovery, cross-medium veto, no contaminated angles, persisted lock, identical graph and bounded retry")

    var recovered=locked
    recovered.name="STYLE_ACCEPT"
    recovered.imageIssue=nil
    d.book.art[0]=recovered
    try await d.standard(s,id:recovered.id,inBatch:true)
    let bound=d.book.art[0]
    precondition(bound.image != changed && bound.portraitStyle==recovered.portraitStyle)
    precondition(d.book.lastCheck(bound.id)?.result.approved==true && !d.book.needsStyleReview(bound,d.book.lastCheck(bound.id)!))
    let newAngle=try d.book.makeGuide(.angle,[bound.id],shot:nil,angle:.left)
    precondition(newAngle.prompt.contains("低饱和色彩") && newAngle.sources.first?.file==bound.image)
    let accepted=try await c.get("counts")
    precondition((accepted["stillPosts"] as! Int)==(after["stillPosts"] as! Int)+1)
    d.book.art[0].drawingPrompt=Looks.presets[0].1+" 青绿长裙"
    do {try await d.standard(s,id:bound.id,inBatch:true);fatalError("conflicting old preset submitted")}
    catch let issue as Issue {precondition(issue.text.contains("旧画风"))}
    d.book.art[0].drawingPrompt=nil
    d.book.art[0].pendingImage=bound.standardJob
    d.book.style=Looks.presets[0].1
    do {try await d.standard(s,id:bound.id,inBatch:true);fatalError("receipt rebound after style switch")}
    catch let issue as Issue {precondition(issue.text.contains("原任务与当前画风不同"))}
    let final=try await c.get("counts")
    precondition(d.book.art[0].pendingImage==nil && d.book.art[0].image==bound.image && (final["stillPosts"] as! Int)==(accepted["stillPosts"] as! Int))
    print("PASS approved portrait retained original look across angles, conflicting preset and stale receipt prevented before dispatch")
}

@MainActor func testDialogueRecovery(_ client:Client)async throws {
    let script="SHOUT_FIX\n【0—5秒｜门口】\n走近。\n【5—10秒｜室内】\n沈绫：“……照妖镜？”\n画外一声急喊：“小满，趴下！”\n【10—15秒｜门口】\n离开。"
    let actor=ArtItem(name:"沈绫"),voice=ArtItem(kind:"声线",name:"画外急喊者"),extra=ArtItem(name:"画外急喊者")
    let caption="沈绫：……照妖镜？\n画外急喊者：小满，趴下！"
    let shot=Reel(prompt:"room\nShen looks up.\n对白："+caption,caption:caption,refs:[actor.id])
    let task=WritingDraft(key:"fixture",guide:"剧本",reels:[Reel(prompt:"door\nwalk"),shot,Reel(prompt:"door\nexit")],checked:[0])
    let cast=[actor,voice,extra]
    var pending=task
    let result=try await client.refineShots(task,review:true,model:"mock",original:script,assets:cast,only:1,progress:{_,_,_ in},checkpoint:{if $0.auditSteps?[1]==4 {pending=$0}})
    precondition(result.checked==[0,1] && result.reels[0]==task.reels[0] && result.reels[2]==task.reels[2])
    let fixed=result.reels[1]
    precondition(fixed.caption==caption && fixed.refs==[actor.id,voice.id] && fixed.prompt.contains("Shen ducks."))
    let lines=try Drama(art:cast).partsForSpeech(fixed)
    precondition(lines.last?.who==voice.id && pending.checked==[0])
    let restored=try JSONDecoder().decode(WritingDraft.self,from:JSONEncoder().encode(pending))
    do {
        _=try await client.refineShots(restored,review:true,model:"mock",original:script+"\nREJECT",assets:cast,only:1,progress:{_,_,_ in},checkpoint:{precondition($0.checked==[0])})
        fatalError("unexpected pass")
    }catch let problem as Issue {precondition(problem.localizedDescription.contains("未通过复审"))}
    print("PASS dialogue repair preserves speaker, binds only voice, confirms local rewrite and stops on resumed rejection")
}
