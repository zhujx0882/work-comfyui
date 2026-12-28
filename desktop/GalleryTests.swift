import CoreImage
import Foundation
import AVFoundation

func checkGalleryMovies()throws {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:root)}
    let a=Chapter(name:"第一集"),b=Chapter(name:"第二集")
    func cut(_ parts:[Chapter],_ n:Int)throws->URL {
        let dir=root.appendingPathComponent("剪辑作品").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let movie=dir.appendingPathComponent("发布版.mp4")
        for file in [movie,dir.appendingPathComponent("母版.mp4"),dir.appendingPathComponent("封面.jpg")] {
            try Data(repeating:1,count:20).write(to:file)
        }
        try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSince1970:1_800_000_000+Double(n))],ofItemAtPath:movie.path)
        let rows=parts.map{["chapterID":$0.id.uuidString]}
        try JSONEncoder().encode(rows).write(to:dir.appendingPathComponent("时间线.json"))
        try JSONEncoder().encode(CutRecord(title:"成片 \(n)",goal:"演示",captions:[])).write(to:dir.appendingPathComponent("剪辑.json"))
        try (n==11 ? "待复核 8 项\n未核对原声":"已通过上述检查").write(to:dir.appendingPathComponent("成片质检.txt"),atomically:true,encoding:.utf8)
        return movie
    }
    let history=try (0..<12).map{try cut([a],$0)}
    let together=try cut([a,b],13),other=try cut([b],14),missing=try cut([a],15)
    try FileManager.default.removeItem(at:missing)
    let orphan=try cut([a],16)
    let shot=Exhibit(id:"shot",title:"分镜",date:Date(),source:"生成",goal:"",caption:"",assets:[ExhibitAsset(url:orphan,label:"成片")])
    let book=Drama(title:"测试剧",parts:[a,b],exports:history.reversed()+[together,other,history[0],missing])
    let rows=GalleryFolder.supplement([book],entries:CutRecord.entries(root)+[shot])
    let folder=GalleryFolder.build([book],entries:rows)[0]
    let films=folder.movies
    precondition(films.count==14 && films.prefix(2).map(\.id)==[other,together].map{$0.standardizedFileURL.path})
    precondition(films.map(\.version)==[1,1]+(1...12).reversed())
    precondition(films[2].count==12 && films[2].review=="待复核 8 项" && films[2].id==history[11].standardizedFileURL.path)
    precondition(films[1].chapters==[a.id,b.id] && films[0].review=="合成检查通过")
    precondition(films.filter{$0.chapters.contains(b.id)}.count==2)
    precondition(films.allSatisfy{$0.entry.videos==1 && $0.entry.assets.last?.url.lastPathComponent=="封面.jpg"})
    let fallback=GalleryFolder.supplement([book],entries:[])
    precondition(GalleryFolder.build([book],entries:fallback)[0].movies.map(\.id)==films.map(\.id))
    print("PASS gallery registered movies, episode versions, compilations, report, cover, fallback and missing exports")
}

@MainActor func checkGallery(_ film:Project,_ picture:Project,_ imitation:Project,_ models:Models)async throws {
    try checkGalleryMovies()
    // Earlier edit tests also export into Project.library/剪辑作品. Isolate
    // this index so those real exports cannot change the deduplication count.
    let root=Project.library.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:root)}
    let receipt=UUID().uuidString
    let clock=Date(timeIntervalSince1970:1_800_000_000)
    func stamp(_ id:String,_ ms:Double,_ type:String="execution_success")->Date? {
        let detail:Obj=["prompt_id":id,"timestamp":ms]
        let status:Obj=["status_str":"success","messages":[[type,detail] as [Any]]]
        return Client.generationDate([receipt:["status":status]],receipt,now:clock)
    }
    precondition(stamp(receipt,1_800_000_000_000)==clock)
    precondition(stamp("another",1_800_000_000_000)==nil && stamp(receipt,1_800_000_000_000,"execution_start")==nil)
    precondition(stamp(receipt,1_900_000_000_000)==nil && stamp(receipt,0)==nil)
    let file=root.appendingPathComponent("version.mp4")
    var takes=(0..<12).map{Take(url:file,signature:String($0))}
    let unavailable=GalleryVersion(take:takes[0],index:0)
    precondition(unavailable.stamp=="生成时间未知")
    try Data(repeating:0,count:20).write(to:file)
    takes[11].generatedAt=clock
    let saved=try JSONDecoder().decode([Take].self,from:JSONEncoder().encode(takes))
    let latest=GalleryVersion.ordered(saved,newestFirst:true)
    precondition(latest.map(\.id)==Array(takes.map(\.id).reversed()))
    precondition(latest.map(\.index)==Array((0..<12).reversed()))
    precondition(latest.first?.stamp.hasPrefix("生成 ")==true && latest.last?.stamp.hasPrefix("生成约 ")==true)
    precondition(GalleryVersion.ordered(saved,newestFirst:false).map(\.id)==takes.map(\.id))
    try FileManager.default.removeItem(at:file)
    print("PASS gallery exposes all 12 take identities and original numbers in either order, receipt and legacy timestamps")
    var copy=film
    copy.creationGoal="城市跑酷"
    let row=Exhibit.project(copy)!
    precondition(row.matches("跑酷",filter:1) && !row.matches("跑酷",filter:2))
    precondition(Exhibit.project(film)?.caption=="生成提示词")
    let archive=Exhibit.Archive(title:"已索引",note:"重复项目",assets:row.assets)
    try JSONEncoder().encode([archive]).write(to:root.appendingPathComponent("展馆索引.json"))
    let entries=await Exhibit.collect([film,picture,imitation],root:root,film:nil)
    precondition(entries.count==3 && entries.allSatisfy{!$0.assets.isEmpty})
    let still=entries.first{$0.id==picture.id.uuidString}!
    precondition(still.goal=="castle" && still.assets.count==1 && still.videos==0)
    let item=entries.first{$0.id==imitation.id.uuidString}!
    precondition(item.videos==3 && item.assets.count==5)
    let publisher=PublisherStore()
    try publisher.useExhibit(item,files:[imitation.finalURL],target:.douyin)
    precondition(publisher.targets==[.douyin] && publisher.movie && publisher.urls==[imitation.finalURL])
    for dest in [Destination.bili,.red,.album]{
        try publisher.useExhibit(item,files:[imitation.finalURL],target:dest)
        precondition(publisher.targets==[dest] && publisher.movie && publisher.selected==dest)
    }
    let photos=[imitation.board(1),imitation.board(0)]
    try publisher.useExhibit(item,files:photos,target:.album)
    precondition(!publisher.movie && publisher.urls==photos && publisher.targets==[.album])
    do {try publisher.useExhibit(item,files:[picture.finalURL],target:.album);fatalError("foreign asset")}catch{}
    print("PASS gallery goal, old project, archive deduplication, video handoff and ordered photos")
    for format in VideoFormat.allCases {
        let graph=models.graph("sample",format.rawValue,image:nil,seed:1)
        let fields=(graph["8"] as! Obj)["inputs"] as! Obj
        precondition(fields["width"] as? Int==format.gpuWidth && fields["height"] as? Int==format.gpuHeight)
        precondition(format.gpuWidth%32==0 && format.gpuHeight%32==0)
        guard format.high else{continue}
        var record=film;record.id=UUID();record.width=format.rawValue
        try record.save()
        precondition(Project.read().contains{$0.id==record.id && $0.width==format.rawValue})
        let output=record.folder.appendingPathComponent("high.mp4")
        try await Film.assemble([film.clip(0)],width:format.rawValue,seconds:1,destination:output)
        let track=try await AVURLAsset(url:output).loadTracks(withMediaType:.video).first!
        let actual=try await track.load(.naturalSize)
        precondition(actual==format.size)
        if !format.portrait {
            let adapted=record.folder.appendingPathComponent("adapted.mp4")
            try await PostSource.render(AVURLAsset(url:output),portrait:true,to:adapted)
            let converted=try await AVURLAsset(url:adapted).loadTracks(withMediaType:.video).first!
            let convertedSize=try await converted.load(.naturalSize)
            precondition(convertedSize.width==actual.height && convertedSize.height==actual.width)
        }
        print("PASS resolution",format.label,actual)
    }
    for format in StillFormat.allCases {
        let graph=format.graph("sample",seed:2)
        for id in ["5","9"] {
            let fields=(graph[id] as! Obj)["inputs"] as! Obj
            precondition(fields["width"] as? Int==format.width && fields["height"] as? Int==format.height)
        }
    }
}

@MainActor func checkEdits(_ client:Client,_ film:Project,_ picture:Project)async throws {
    let root=Project.library
    let asset=film.clip(0)
    let lines=try await Subtitle.recognize(asset,client:client){_,_ in}
    precondition(!lines.isEmpty && lines.first?.text=="harbor narration")
    precondition(Subtitle.ranges(Data(repeating:0,count:32000)).isEmpty)
    let cues=[Subtitle(start:0.5,end:3.5,text:"开往远方的小船")]
    precondition(Subtitle.srt(cues).contains("00:00:00,500 --> 00:00:03,500"))
    let line="八百年前的那封信，为什么今天才到？"
    let rows=ReleaseStyle.rows(line,limit:10)
    precondition(rows.count==2 && rows.joined()==line && rows[0].last=="，")
    precondition(ReleaseStyle.hook("这是一段超过十八个字不应被直接截断用作标题的说明。旧信到了。")=="旧信到了")
    precondition(PostText(title:"必火",body:"必火",topics:"#一 #二 #三 #四").checks.count==3)
    let style=ReleaseStyle(font:"典雅宋体",large:true,ending:"你会打开它吗？")
    for size in [CGSize(width:720,height:1280),CGSize(width:1280,height:720)] {
        let top=try style.layer(line,size:size,title:true).extent
        let bottom=try style.layer(line,size:size,title:false).extent
        precondition(top.minY>bottom.maxY && top.maxX<size.width*0.88 && bottom.minX>0)
    }
    var custom=[Destination:URL]()
    for wide in [true,false] {
        let poster=try style.cover(picture.finalURL,title:"八百年前的寻人帖",wide:wide,root:root)
        custom[wide ? .bili:.douyin]=poster
        let image=CIImage(contentsOf:poster)!
        precondition(image.extent.width==(wide ? 1792:1024) && image.extent.height==(wide ? 1024:1792))
    }
    let draft=PostText(title:"测试",body:"测试")
    let package=PostSource(urls:[asset],movie:true,adapt:false,cover:nil,ai:true,targets:[.bili,.douyin],drafts:[.bili:draft,.douyin:draft],date:Date(),customCovers:custom)
    let packages=try await package.package(in:root.appendingPathComponent(UUID().uuidString),key:"cover-test")
    for job in packages {
        let copied=try Data(contentsOf:job.cover!)
        let expected=try Data(contentsOf:custom[job.target]!)
        precondition(copied==expected)
    }
    print("PASS per-platform cover routing and Chinese title rendering")
    let styled=try await CutRenderer.render(source:asset,poster:picture.finalURL,title:"一封旧信",seconds:1,lines:cues,goal:"测试",style:style)
    precondition(FileManager.default.fileExists(atPath:styled.deletingLastPathComponent().appendingPathComponent("封面.jpg").path))
    print("PASS release typography, safe areas, CTA, independent poster and export")
    let result=try await CutRenderer.render(source:asset,poster:picture.finalURL,title:"海上奇遇",seconds:2,lines:cues,goal:"出发")
    let folder=result.deletingLastPathComponent()
    precondition(tryString(folder.appendingPathComponent("字幕.srt")).contains("开往远方"))
    guard let edited=CutRecord.entries(root).first(where:{URL(fileURLWithPath:$0.id).lastPathComponent==folder.lastPathComponent}) else{throw Issue("测试剪辑版未找到 "+folder.lastPathComponent)}
    let videos=edited.section(video:true)!,photos=edited.section(video:false)!
    precondition(videos.assets.count==1 && videos.assets.allSatisfy(\.video) && photos.assets.count==1 && photos.videos==0)
    let store=PublisherStore()
    try store.useExhibit(videos,files:[result],target:.douyin)
    precondition(store.cover?.resolvingSymlinksInPath().path==photos.assets[0].url.resolvingSymlinksInPath().path && store.targets==[.douyin])
    let check=AVAssetImageGenerator(asset:AVURLAsset(url:result))
    check.requestedTimeToleranceBefore = .zero;check.requestedTimeToleranceAfter = .zero
    for tick in [0,1,4] {
        let frame=try await check.image(at:CMTime(seconds:Double(tick),preferredTimescale:600)).image
        precondition(frame.width>0)
        try PostSource.jpeg(frame,to:URL(fileURLWithPath:"dist/edit-check-\(tick).jpg"))
    }
    let original=AVURLAsset(url:asset)
    let audio=try await original.loadTracks(withMediaType:.audio)
    precondition(!audio.isEmpty && result != asset)
    print("PASS split galleries, local ASR fixture, MP4 intro, subtitle, SRT and publish cover")
}
private func tryString(_ url:URL)->String {(try? String(contentsOf:url,encoding:.utf8)) ?? ""}

import SwiftUI
import AVKit

@MainActor func checkPreviewWindows(video:URL,photo:URL,project:Project) async throws {
    _=NSApplication.shared
    let studio=Studio(),posts=PublisherStore()
    let clip=ExhibitAsset(url:video,label:"片段")
    let image=ExhibitAsset(url:photo,label:"成图")
    let all=Exhibit(id:"test",title:"展馆预览",date:Date(),source:"模拟",goal:"预览",caption:"测试",assets:[clip,image])
    let window=NSWindow(contentRect:NSRect(x:0,y:0,width:820,height:565),styleMask:[.titled,.closable],backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    defer{window.contentView=nil;window.close()}
    func findPlayer(_ view:NSView)->AVPlayerView? {
        if let player=view as? AVPlayerView{return player}
        for child in view.subviews {if let player=findPlayer(child){return player}}
        return nil
    }
    let defaults=UserDefaults.standard
    let keys=["studio.preview.mute","studio.preview.volume"]
    let prior=keys.map{defaults.object(forKey:$0)}
    defer{for (k,v) in zip(keys,prior){defaults.set(v,forKey:k)}}
    keys.forEach{defaults.removeObject(forKey:$0)}
    for (idx,step) in ["video","photo","editor","shots","video"].enumerated() {
        let root:AnyView
        if step=="shots" {
            root=AnyView(ShotEditor(source:ShotSource(project)!,studio:studio))
        }else if step=="editor" {
            root=AnyView(GalleryEditor(asset:clip,entry:all,studio:studio){_ in})
        }else{
            let movie=step=="video"
            root=AnyView(GalleryDetail(entry:all.section(video:movie)!,filter:movie ? 1:2,posts:posts,studio:studio,all:all) {})
        }
        let host=NSHostingView(rootView:root)
        window.contentView=host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(200))
        host.layoutSubtreeIfNeeded()
        if step=="photo" {
            precondition(findPlayer(host)==nil)
        }else{
            guard let player=findPlayer(host)?.player,player.rate==0 else{throw Issue("预览未加载播放器")}
            precondition(player.isMuted==(idx==2))
            precondition(abs(player.volume-(idx==0 ? 1:0.42))<0.001)
            if idx==0 {player.volume=0.42;player.isMuted=true}
            if idx==2 {player.isMuted=false}
            for _ in 0..<100 {
                if player.currentItem?.status != .unknown {break}
                try await Task.sleep(for:.milliseconds(50))
            }
            guard player.currentItem?.status == .readyToPlay else{throw Issue("预览视频未就绪")}
        }
        window.contentView=nil
        print("PASS gallery preview window",step)
    }
}

@MainActor func testShotChanges(_ c:Client,_ cat:Catalog,_ original:Project,_ paired:Project)async throws {
    let session=Studio()
    session.client=c;session.catalog=cat;session.ready=true;session.testWriter=c;session.key="mock"
    session.selectWriter("deepseek-flash")
    session.instanceID="";session.boundID=""
    let source=ShotSource(original)!
    var plan=ShotPlan.load(source)
    plan.selected=[1];plan.text[1]="changed second shot"
    plan.cuts[0].start=24;plan.cuts[1].end=72;plan.cuts.reverse()
    try plan.save(source)
    precondition(ShotPlan.load(source).cuts==plan.cuts)
    let before=try await c.get("counts")
    let local=try await source.localExport(plan.cuts)
    let duration=try await AVURLAsset(url:local.finalURL).load(.duration).seconds
    let audio=try await AVURLAsset(url:local.finalURL).loadTracks(withMediaType:.audio)
    precondition(abs(duration-7)<0.06 && !audio.isEmpty)
    var invalid=plan.cuts;invalid[0].included=false;invalid[1].included=false
    do {try ShotCut.check(invalid,count:2,seconds:10);fatalError("empty timeline")}catch{}
    let revision=try await source.fork(text:plan.text,selected:[1],redraw:[],cuts:plan.cuts)
    precondition(revision.cursor==1 && revision.receipt==nil && revision.autoPost != true)
    let fm=FileManager.default
    precondition(fm.contentsEqual(atPath:original.clip(0).path,andPath:revision.clip(0).path))
    precondition(!fm.fileExists(atPath:revision.clip(1).path))
    try await session.execute(revision)
    let after=try await c.get("counts")
    let p=Project.read().first{$0.id==revision.id}!
    precondition((after["posts"] as! Int)==(before["posts"] as! Int)+1)
    precondition(p.workflowCalls?.map(\.shot)==[2] && p.completed && p.shots[1]==plan.text[1])
    let span=try await AVURLAsset(url:p.finalURL).load(.duration).seconds
    precondition(abs(span-7)<0.06 && original.shots[1] != p.shots[1] && fm.fileExists(atPath:original.finalURL.path))
    var partial=original;partial.cursor=1;partial.receipt="existing";partial.completed=false
    let short=ShotSource(partial)!
    let one=try await short.fork(text:short.prompts,selected:[0],redraw:[])
    precondition(short.partial && one.shots.count==1 && one.receipt==nil && partial.receipt=="existing")
    print("PASS shot revision · save, local reorder, trim audio, only second job, preserve source and pending receipt")
    let boards=ShotSource(paired)!
    let keep=try await boards.fork(text:paired.shots,selected:[0],redraw:[])
    precondition(keep.boardReady==true && keep.cursor==0)
    try await session.execute(keep)
    let done=Project.read().first{$0.id==keep.id}!
    precondition(done.cursor==2 && done.completed && done.workflowCalls?.count==1 && done.workflowCalls![0].name.contains("H3"))
    let draw=try await boards.fork(text:paired.shots,selected:[1],redraw:[1])
    precondition(draw.drawingFrame && draw.cursor==1)
    try await session.execute(draw)
    let repainted=Project.read().first{$0.id==draw.id}!
    precondition(repainted.completed && repainted.workflowCalls?.map(\.shot)==[2,2])
    session.visualGuide="blue jacket";session.drawBoards=true;session.mode="文生视频";session.draft="雨天";session.secondsText="5"
    session.assets.places="灯塔"
    try await session.extractAssets()
    precondition(session.assets == StoryAssets(roles:"林舟",places:"灯塔",props:"红风筝"))
    try session.prepareCharacter()
    precondition(session.pending?.stillFormat == .cast2)
    try await session.plan(true);try await session.prepare()
    guard let project=session.pending,project.mode=="分镜视频",project.usesBoards,project.shots.first=="harbor 1\npan right" else{fatalError("assets")}
    try await session.execute(project)
    let rendered=Project.read().first{$0.id==project.id}!
    precondition(rendered.completed && rendered.workflowCalls?.count==2 && rendered.visualGuide=="blue jacket" && rendered.storyAssets==session.assets)
    print("PASS keep first frame vs redraw, optional role asset, paired plan → Qwen → H3 → local movie")
    if let path=ProcessInfo.processInfo.environment["ZJ_TEST_ARCHIVE"] {
        guard let old=ShotSource(folder:URL(fileURLWithPath:path),address:original.address,cloudID:nil) else{throw Issue("旧分镜文件读取失败")}
        var cuts=old.originalCuts
        cuts.swapAt(0,1);cuts[0].start=24;cuts[1].included=false
        let revised=try await old.localExport(cuts)
        let movie=AVURLAsset(url:revised.finalURL)
        let length=try await movie.load(.duration).seconds
        let sounds=try await movie.loadTracks(withMediaType:.audio)
        precondition(abs(length-Double(old.seconds-6))<0.08 && !sounds.isEmpty)
        print("PASS archive local test",old.clips.count,length,"audio",sounds.count)
    }
}
