import AppKit

@MainActor func testGuideStudio(_ c:Client,_ catalog:Catalog)async throws {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let old=Project.library
    Project.library=dir
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer {Project.library=old;try? FileManager.default.removeItem(at:dir)}
    func image(_ name:String,_ w:Int=128,_ h:Int=192)throws->URL {
        let url=dir.appendingPathComponent(name+".png")
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:32)!
        try bitmap.representation(using:.png,properties:[:])!.write(to:url)
        return url
    }
    func fields(_ g:Obj,_ name:String)->Obj {(g[name] as! Obj)["inputs"] as! Obj}
    let a=ArtItem(name:"甲",image:try image("a"))
    let b=ArtItem(name:"乙",image:try image("b",144))
    let r=Reel(scene:"桥头",prompt:"相遇",refs:[a.id,b.id])
    let next=Reel(prompt:"向右转",refs:[b.id])
    var book=Drama(style:"现代写实",parts:[Chapter(shots:[r,Reel(included:false),next])],art:[a,b],multi:true,lockCast:true)
    let angle=try book.makeGuide(.angle,[a.id],shot:r,angle:.rear)
    precondition(angle.width==2048 && angle.height==3072 && angle.prompt.contains("背影"))
    let pair=try book.makeGuide(.pair,r.refs,shot:r)
    let boards=try book.boardBatch(0,0,count:2)
    precondition(boards.map(\.target)==[r.id,next.id] && boards[0].title != boards[1].title)
    precondition((try? book.boardBatch(0,0,count:3))==nil)
    precondition((try? book.makeGuide(.pair,[b.id,b.id],shot:r))==nil)
    let frame=try book.makeGuide(.board,[a.id],shot:r,frame:b.image)
    precondition(frame.files==[a.image!,b.image!] && frame.prompt.contains("构图示例"))
    let large=try book.makeGuide(.upscale,[a.id],shot:r)
    let up=try large.graph(["source.png"])
    precondition(up["1"]==nil && up["11"]==nil && up["14"] != nil && large.width==256 && large.height==384)
    precondition((try? large.checkResult(a.image!))==nil)
    let out=try image("out",256,384)
    try large.checkResult(out)
    book.portraitQuality = .one
    let native=try book.makeGuide(.angle,[b.id],shot:r,angle:.right)
    precondition(!native.enhance && native.width==1024)
    var vertical=book;vertical.width=720
    let tall=try vertical.makeGuide(.pair,r.refs,shot:r)
    precondition(tall.width==1152 && tall.height==2048)
    if let path=ProcessInfo.processInfo.environment["ZJ_REFERENCE_CATALOG"] {
        let cat=Catalog(nodes:try obj(Data(contentsOf:URL(fileURLWithPath:path))))
        for plan in [angle,pair,frame,large,native,tall]+boards {
            try cat.validate(plan.graph(plan.files.map(\.lastPathComponent)))
        }
        print("PASS reference studio, 8 graphs against cloud input schemas")
    }
    let d=Director(),s=Studio()
    s.key="mock";s.testWriter=c;s.selectWriter("deepseek-flash")
    s.ready=true;s.instanceID="";s.boundID=""
    try d.open(book,new:true)
    var p=try d.guideProject(s,pair)
    precondition(p.api != nil && p.png==true && p.picture==a.image?.path && p.extraPictures==[b.image!.path])
    precondition((try? s.graph(p,cat:Catalog(nodes:[:]),image:"one"))==nil)
    p.remotePictures=["two"]
    let g=try s.graph(p,cat:Catalog(nodes:[:]),image:"one")
    precondition(fields(g,"989")["image"] as? String=="one" && fields(g,"990")["image"] as? String=="two")
    precondition((fields(g,"4")["images.image_2"] as? [Any])?.first as? String=="990")
    precondition(fields(g,"5")["width"] as? Int==1024 && fields(g,"15")["width"] as? Int==2048)
    let submitted=try json(g)
    precondition(StillRecovery.seed(submitted)==String(pair.seed))
    var revisedShot=r;revisedShot.prompt="俯视桥下"
    let preview=GuideRecord(id:UUID(),recipe:boards[0],image:out)
    precondition(book.usableGuide(preview,for:r) && !book.usableGuide(preview,for:revisedShot))
    let saved=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    precondition(saved.guideRecipe==pair)
    let candidate=GuideRecord(id:UUID(),recipe:large,image:out)
    book.guides=[candidate]
    try book.selectGuide(candidate.id,0,0)
    let bound=book.parts[0].shots[0]
    try book.checkIdentity(bound)
    precondition(book.pictures(bound).map(\.id)==[a.id,b.id,candidate.id] && book.art[0]==a)
    var full=book
    full.parts[0].shots[0].tail=true
    for j in 0..<6 {
        let extra=ArtItem(kind:"道具",name:String(j),image:b.image)
        full.art.append(extra);full.parts[0].shots[0].refs.append(extra.id)
    }
    precondition((try? full.selectGuide(candidate.id,0,0))==nil)
    precondition((try? full.checkIdentity(full.parts[0].shots[0]))==nil)
    var edited=book;edited.art[0].version+=1
    precondition(edited.activeGuide(bound)==nil && (try? edited.checkIdentity(bound))==nil)
    edited=book;edited.art[0].variants=[book.style:b.image!]
    precondition(edited.activeGuide(bound)==nil)
    edited=book;edited.parts[0].shots[0].firstFrame=b.image
    precondition((try? edited.selectGuide(candidate.id,0,0))==nil)
    d.book=book
    let job=try await d.makeJob(s,0,0)
    precondition(job.mode=="参考图视频" && job.picture==a.image?.path && job.extraPictures==[b.image!.path,out.path])
    precondition((try? d.book.selectGuide(nil,0,0))==nil)
    print("PASS portrait, dual input, boards, upscaling, variants, H3 order and shot protection")
    let png=try image("mock-return",pair.width,pair.height)
    let mock=URL(fileURLWithPath:"dist/mock-guide-\(ProcessInfo.processInfo.processIdentifier).png")
    try FileManager.default.copyItem(at:png,to:mock)
    defer {try? FileManager.default.removeItem(at:mock)}
    s.client=c;s.catalog=catalog
    d.book=book
    try await d.createGuides(s,[pair])
    guard let result=d.book.guides?.last,let url=result.image,
          let recorded=Project.read().first(where:{$0.id==result.id}) else{fatalError("lost guide output")}
    try pair.checkResult(url)
    precondition(result.recipe==pair && result.id != candidate.id && d.book.parts[0].shots[0].guideID==candidate.id)
    precondition(recorded.completed && recorded.receipt==nil && recorded.workflowCalls?.last?.samplingSteps==8)
    precondition(recorded.remoteImage != nil && recorded.remotePictures?.count==1)
    d.book.guides?[1].image=nil
    try await d.reconcile(s,remote:false)
    precondition(d.book.guides?[1].pending==false && d.book.art==book.art)
    print("PASS simulated dual upload, 8-step graph, exact PNG dimensions, local recovery, originals preserved")
    precondition((try? Studio.fluxSeed("  567 "))==567 && (try? Studio.fluxSeed("0"))==nil)
    precondition((try? Studio.fluxSeed("2147483648"))==nil && (try? Studio.fluxSeed("")) != nil)
    let ink=MaskStroke(points:[CGPoint(x:0.25,y:0.20),CGPoint(x:0.75,y:0.20)],radius:0.09,erase:false)
    let erase=MaskStroke(points:[CGPoint(x:0.25,y:0.20)],radius:0.12,erase:true)
    let bitmap=NSBitmapImageRep(cgImage:try MaskStroke.raster([ink,erase],aspect:1,limit:100))
    func pixel(_ x:Int,_ y:Int)->CGFloat {bitmap.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!.redComponent}
    precondition(pixel(25,20)<0.01 && pixel(70,20)>0.99 && pixel(70,80)<0.01)
    precondition((try? MaskStroke.raster([erase],aspect:1,limit:100))==nil)
    let all=MaskStroke(points:[CGPoint(x:0.5,y:0.5)],radius:1,erase:false)
    precondition((try? MaskStroke.raster([all],aspect:1,limit:100))==nil)
    let mask=try MaskStroke.save([ink,erase],source:a.image!,folder:dir)
    let small=try book.makeWardrobe(a.id,garment:b.image!,mask:mask,shot:r,seed:43)
    precondition(!small.enhance && small.width==1024 && small.height==1536)
    book.portraitQuality = .two
    let outfit=try book.makeWardrobe(a.id,garment:b.image!,mask:mask,shot:r,seed:567)
    precondition(outfit.enhance && outfit.width==2048 && outfit.height==3072 && outfit.files==[a.image!,b.image!,mask])
    precondition((try? outfit.graph(["a","b"]))==nil)
    let goal=EndGuide(file:out,index:239)
    if let path=ProcessInfo.processInfo.environment["ZJ_REFERENCE_CATALOG"] {
        let cat=Catalog(nodes:try obj(Data(contentsOf:URL(fileURLWithPath:path))))
        for plan in [small,outfit] {try cat.validate(plan.graph(["a","b","mask"]))}
        try goal.validate(cat,frames:243)
        precondition((try? goal.validate(cat,frames:239))==nil)
        print("PASS wardrobe 1K and 2K, H3 end guide against cloud schemas")
    }
    let graph=try outfit.graph(["a","b","mask"])
    let call=WorkflowCall(try d.guideProject(s,outfit),graph:graph)
    precondition(call.samplingSteps==8 && call.seed==567 && call.name.contains("换装"))
    let raw=try json(graph)
    precondition(StillRecovery.seed(raw)=="567")
    let dressed=GuideRecord(id:UUID(),recipe:outfit,image:out)
    full.guides=[dressed]
    try full.selectGuide(dressed.id,0,0)
    let changed=full.parts[0].shots[0]
    try full.checkIdentity(changed)
    precondition(full.pictures(changed).count==8 && full.pictures(changed)[0].image==out && full.art[0]==a)
    precondition(full.pictures(changed)[1].image==b.image && full.direction(0,0).contains("换装"))
    full.art[0].version+=1
    precondition((try? full.checkIdentity(changed))==nil)
    full.art[0]=a
    try full.selectGuide(nil,0,0)
    precondition(full.pictures(full.parts[0].shots[0])[0]==a)
    print("PASS brush orientation, erase, empty/full masks, seed bounds, reversible costume and capacity")
    var scene=book
    scene.guides=[dressed]
    scene.sceneLock=true
    scene.parts[0].shots=(0..<9).map{n in Reel(scene:n==8 ? "江边":"桥头",prompt:"走路",refs:[a.id])}
    scene.parts[0].shots[2].job=UUID()
    scene.parts[0].shots[3].guideID=UUID()
    scene.parts[0].shots[4].firstFrame=a.image
    scene.parts[0].shots[5].takes=[Take(url:out,signature:"original")]
    scene.parts[0].shots[6].refs=[b.id]
    scene.parts[0].shots[7].included=false
    let permitted=scene.wardrobeRows(dressed,0,0)
    precondition(permitted==[0,1])
    let exact=permitted.map{scene.parts[0].shots[$0].id}
    let unaffected=Array(scene.parts[0].shots.dropFirst(2))
    precondition(scene.bridgePending([(0,1)])==1)
    precondition((try? scene.applyWardrobe(dressed,0,0,expected:[UUID()]))==nil)
    try scene.applyWardrobe(dressed,0,0,expected:exact)
    precondition(Array(scene.parts[0].shots.dropFirst(2))==unaffected && scene.parts[0].shots[1].tail)
    try scene.selectGuide(nil,0,0)
    precondition(!scene.parts[0].shots[1].tail && !scene.canBridge(0,1))
    print("PASS same-scene costume scope, skip protected shots, preserve matching tails, cut at wardrobe changes")
    let expected=try image("outfit",outfit.width,outfit.height)
    try Data(contentsOf:expected).write(to:mock,options:.atomic)
    try await d.createGuides(s,[outfit])
    guard let latest=d.book.guides?.last,let resultURL=latest.image,
          let recovery=Project.read().first(where:{$0.id==latest.id}) else{fatalError("missing outfit")}
    try outfit.checkResult(resultURL)
    precondition(recovery.completed && recovery.guideRecipe==outfit && recovery.remotePictures?.count==2)
    precondition(recovery.workflowCalls?.last?.seed==567 && d.book.parts[0].shots[0].guideID==candidate.id)
    print("PASS wardrobe three-file upload, graph, receipt, result, no automatic binding")
    var library=d.book
    try library.selectGuide(latest.id,0,0)
    let entries=GalleryFolder.supplement([library],entries:[Exhibit.project(recovery)!])
    let folders=GalleryFolder.build([library],entries:entries)
    precondition(!entries.contains{$0.assets.contains{$0.url==resultURL}})
    precondition(folders.first?.children.first?.ids.contains(latest.id.uuidString)==true)
    let copies=GalleryFolder.supplement([library],entries:[])
    precondition(copies.contains{$0.assets.contains{$0.url==resultURL}})
    print("PASS candidate gallery deduplication, selected shot indexing and project fallback")
    let six=Director()
    let actor=ArtItem(name:"沈绫",detail:"青白短打，朱红发带",image:a.image)
    let solo=Reel(prompt:"沈绫背对镜头",refs:[actor.id])
    try six.open(Drama(parts:[Chapter(shots:[solo])],art:[actor],multi:true),new:true)
    let dummy=try image("turnaround",2048,3072)
    try Data(contentsOf:dummy).write(to:mock,options:.atomic)
    try await six.withViews(10){try await six.completeViews(s,actor.id)}
    let rows=six.book.guides ?? []
    precondition(rows.count==5 && six.viewBudget==0)
    for row in rows {
        let v=row.recipe.view!
        precondition(six.book.viewReady(row,actor,v))
        let score=six.book.lastCheck(row.id)?.result.identityScore
        precondition(v == .rear ? score==nil:score==92)
    }
    try await six.withViews(10){try await six.completeViews(s,actor.id)}
    precondition(six.book.guides?.count==5)
    for (cue,v) in [("背影",PortraitView.rear),("面部特写",.close),("左前45度",.left),("右前45度",.right),("侧脸",.profile)] {
        six.book.parts[0].shots[0].prompt=cue
        six.book.assignViews(0,0)
        let chosen=six.book.pictures(six.book.parts[0].shots[0])
        precondition(chosen.count==1 && chosen[0].id==actor.id && chosen[0].image==six.book.viewRecord(actor,v)?.image)
    }
    var directed=six.book
    let actionText="沈绫静止，镜头从她的正面绕到身后"
    directed.parts[0].shots[0].prompt=actionText
    let routeInput=directed.blockingInput(directed.parts[0].shots[0])!
    let routeChoice=BlockingPlan.Answer(shot:1,roles:[.init(actor:1,views:["front","back"],evidence:actionText)],guide:"none",cue:0,confidence:91)
    directed.parts[0].shots[0].blocking=try routeInput.checked(routeChoice,model:"fixture")
    let composed=try directed.previewPrompts(0,0)
    precondition(composed.h3Count==1 && composed.h3Writing?.sheetSlots==[1])
    precondition(composed.sheetSeals?.count==1 && composed.promptForVideo(0).contains("ONE person"))
    let compositeFile=URL(fileURLWithPath:composed.picture!)
    let compositeSize=try GuideRecipe.pixels(compositeFile)
    precondition(compositeSize.0==2048 && compositeSize.1==1792)
    directed.multiView=false
    let originalOnly=try directed.previewPrompts(0,0)
    precondition(originalOnly.sheetSeals==nil && originalOnly.picture==actor.image?.path)
    print("PASS AI camera orbit selects two approved views, local PNG occupies one H3 slot, respects opt-out")
    let previousRear=six.book.viewRecord(actor,.rear)?.id
    try await six.withViews(2){try await six.completeViews(s,actor.id,only:.close)}
    precondition(six.book.guides?.count==6 && six.book.viewRecord(actor,.rear)?.id==previousRear)
    var copied=rows[1]
    let duplicate=try six.book.copyIn(rows[0].image!)
    copied.image=duplicate
    six.book.guides?[1]=copied
    do {try await six.reviewGuide(s,copied);fatalError("duplicate accepted")}catch let issue as PictureBlocked {
        precondition(issue.result.issues==["angle"] && six.book.lastCheck(copied.id)?.result.approved==false)
    }
    print("PASS reject exact duplicate across two different camera angles")
    six.book.art[0].version+=1
    precondition(six.book.pictures(six.book.parts[0].shots[0]).first?.image==actor.image)
    let mismatch:Obj=["verdict":"pass","reason":"领口与风格错误","issues":[],"costumeOK":false,"angleOK":true,"styleOK":false]
    let resultQC=try PictureResult.parse(mismatch,compare:false,strict:true)
    precondition(!resultQC.approved && resultQC.issues==["costume","style"])
    print("PASS five independent views, back without face score, reuse, selective redraw, shot routing, costume and style gates")
}
