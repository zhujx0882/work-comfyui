import Foundation
import AVFoundation
import AppKit

@main struct Smoke {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--ports-test") {
            try testH3Ports()
            try await testGuideHistory()
            try testQwenStill()
            try await testPictureDecisions()
            try await testManualGuideSequence()
            try testRehearsal()
            try testExchangeGuides()
            try testDisplayInsert()
            return
        }
        if CommandLine.arguments.contains("--plate-test") {
            try await testScreenReplay()
            return
        }
        if CommandLine.arguments.contains("--task-hub-test") {
            defer {try? FileManager.default.removeItem(at:Project.library)}
            try await testTaskHub(output:CommandLine.arguments.count==3 ? URL(fileURLWithPath:CommandLine.arguments[2]):nil)
            return
        }
        if CommandLine.arguments.contains("--line-test") {
            defer {try? FileManager.default.removeItem(at:Project.library)}
            try await testProductionLine()
            return
        }
        if CommandLine.arguments.contains("--timing-test") {
            let url=URL(fileURLWithPath:CommandLine.arguments.last!)
            let b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:url))
            let single=SingleCapture(b,1,3)
            let target=try single.rows(b)
            guard target.count==1,target.first?.0==1,target.first?.1==3,single.shot.caption.contains("敢拉远吗") else{throw Issue("单镜目标错误")}
            var changed=b
            changed.parts[1].shots[3].job=UUID()
            guard (try? single.rows(changed))==nil,(try? SingleCapture(changed,1,3).rows(changed))==nil else{throw Issue("误重拍已有回执的镜头")}
            changed=b;changed.parts.swapAt(0,1)
            guard (try? single.rows(changed))==nil else{throw Issue("误重拍其他集")}
            print("单镜确认通过",single.shot.takes.count)
            if let audit=single.shot.repairAudit?.last,audit.stage=="首帧",audit.reason.contains("66/100") {
                let codes=VisualIssue.allCases.filter{audit.defects.contains($0.label)}.map(\.rawValue)
                var report=Inspection(verdict:"fail",reason:audit.reason,correction:"",issues:codes)
                let data=b.repairBrief(1,3,report:report,stage:audit.stage,sent:single.shot.framePrompt)
                let text=String(decoding:try json(data),as:UTF8.self)
                precondition(text.contains("长枪") && text.contains("唐小满") && text.contains("安全垫"))
                report.remedy=ShotRemedy.read(["tactic":"ownership","still":"沈绫右手握唯一一杆长枪中段，唐小满左前臂一面圆盾，右手空垂，画面边缘砖地可见安全垫。","motion":"沈绫保持持枪"],report:report,board:true)
                guard let plan=QualityRepair(report,attempt:1,steps:nil,board:true),plan.remedy != nil else{throw Issue("首帧修复未建立")}
                try b.validateRemedy(plan,1,3)
                var copy=b;copy.parts[1].shots[3].queueRepair(plan)
                guard copy.captureCheck(1,3).blockers.isEmpty else{throw Issue("预检未通过")}
                try copy.checkIdentity(copy.parts[1].shots[3])
                precondition(copy.parts[1].shots[3].takes==single.shot.takes)
                print("PASS 2-4 saved 66/100 case, simulated ownership plan, joint preflight and identity")
            }
            let check=b.captureCheck(1,3)
            var probe=Project(address:"local",shots:[check.prompt],width:b.width,seconds:12,mode:"参考图视频")
            probe.nativeFrames=H3Timing.length(12)
            try probe.applyCapture(check,b.parts[1].shots[3],anchor:nil)
            let word=probe.promptForVideo(0)
            guard word.contains("<d>[Chinese] 敢拉远吗？脚底下也得拍。</d>"),!word.contains("禁止合成对白"),!word.contains("No speech"),word.contains("1.21–4.21s") else{throw Issue("送绘对白缺失")}
            let pictureNames=check.refs.indices.map{"test-\($0).png"}
            probe.remoteImage=pictureNames.first;probe.remotePictures=Array(pictureNames.dropFirst())
            let models=Models(base:"b",clip:"c",video:"v",audio:"a")
            let graph=models.graph("",1280,image:probe.remoteImage,seed:1,ref:true,more:probe.remotePictures ?? [],frames:probe.nativeFrames!,finalPrompt:word)
            try probe.validateH3(graph)
            precondition(PromptDelivery.read(graph,video:true)?.text==word)
            precondition(b.h3Lines(b.parts[0].shots[1]).map(\.text)==["你又让一只手！我明天就要上擂台了！","好。最后一招，娘用两只手接。"])
            precondition(b.h3Lines(b.parts[0].shots[1]).map(\.number)==[1,2])
            precondition(check.spoken.map(\.number)==[1])
            precondition(b.h3Lines(b.parts[0].shots[3]).count==1)
            print("PASS 2-4 exact spoken content, H3 graph delivery, multi-speaker and offscreen separation")
            for (e,part) in b.parts.enumerated() {
                for (i,r) in part.shots.enumerated() where !r.caption.isEmpty {
                    print(e+1,i+1,b.talkingGuide(r).components(separatedBy:"Only the active").first ?? "")
                }
            }
            let r=b.parts[0].shots[1]
            let plan=try b.partsForSpeech(r)
            let guide=b.talkingGuide(r)
            print("test",guide)
            guard guide.contains("4.21"),guide.contains("7.79") else{throw Issue("对白百分比转换失败")}
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            defer{try? FileManager.default.removeItem(at:folder)}
            let audio=folder.appendingPathComponent("sample.wav")
            let fmt=AVAudioFormat(standardFormatWithSampleRate:24000,channels:1)!
            do {
                let f=try AVAudioFile(forWriting:audio,settings:fmt.settings)
                let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:48000)!
                buf.frameLength=48000
                for j in 0..<48000 {buf.floatChannelData![0][j]=j<6000 ? 0:Float(sin(Double(j)/12)*0.1)}
                try f.write(from:buf)
            }
            let lines=plan.map{DubLine(who:$0.who,text:$0.text,file:audio,key:$0.key,offset:$0.offset,frames:$0.frames)}
            let aligned=try await b.alignedLines(r,lines)
            guard aligned?.0 == [95..<143,181..<229] else{throw Issue("音频错位 "+String(describing:aligned))}
            var locked=r;locked.dialogueDelay=2
            let manual=try await b.alignedLines(locked,lines)
            precondition(manual==nil)
            precondition(SpeechTiming.place([70,72],[48,48],100)==[4..<52,52..<100])
            precondition(SpeechTiming.place([70,72],[48,48],90)==nil)
            var isolated=b,clip=r
            let sample=b.parts[0].shots[6].takes.last!.url
            let take=Take(url:sample,availableFrames:clip.end,signature:"offline")
            clip.takes=[take];clip.choice=take.id;clip.lines=lines;clip.voice=audio;clip.sourceLevel=0
            var pinned=clip
            pinned.markVoice(0,54)
            let moved=try await b.alignedLines(pinned,lines)
            precondition(moved?.0.first?.lowerBound==48)
            pinned.choice=UUID()
            precondition(pinned.vocalFrame(0)==nil)
            isolated.parts=[Chapter(shots:[clip])]
            isolated.filterInk=false;isolated.exportStems=false;isolated.matchTone=false
            let out=try await SeriesMix.export(isolated,0..<1,burn:false,root:folder)
            let srt=try String(contentsOf:out.deletingLastPathComponent().appendingPathComponent("字幕.srt"),encoding:.utf8)
            print(srt)
            precondition(srt.contains("00:00:04,20") && srt.contains("00:00:07,79"))
            let rendered=AVURLAsset(url:out);let track=try await rendered.loadTracks(withMediaType:.audio).first!
            let reader=try AVAssetReader(asset:rendered)
            let output=AVAssetReaderTrackOutput(track:track,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false])
            reader.add(output);reader.startReading()
            var starts=[Double](),last = -1.0
            while let buffer=output.copyNextSampleBuffer(),let block=CMSampleBufferGetDataBuffer(buffer) {
                let n=CMBlockBufferGetDataLength(block)
                var values=[Int16](repeating:0,count:n/2)
                CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:n,destination:&values)
                let duration=CMSampleBufferGetDuration(buffer).seconds
                guard duration.isFinite,duration>0 else{throw Issue("音频采样时间非法")}
                let step=max(1,Int(Double(values.count)*0.01/duration))
                for j in stride(from:0,to:values.count,by:step) {
                    let chunk=values[j..<min(values.count,j+step)]
                    guard chunk.filter({abs(Int($0))>1300}).count>chunk.count/5 else{continue}
                    let now=CMSampleBufferGetPresentationTimeStamp(buffer).seconds+duration*Double(j)/Double(values.count)
                    if now-last>0.2 {starts.append(now)}
                    last=now
                }
            }
            print("Decoded speech onsets",starts)
            precondition(starts.count==2 && abs(starts[0]-4.21)<0.08 && abs(starts[1]-7.79)<0.08)
            print("PASS 1-2 two speakers, 6-frame silence, manual delay, overlap and overflow")
            return
        }
        if CommandLine.arguments.contains("--temporal-test") {
            let drama=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            precondition(drama.parts.count>=3 && drama.parts[2].shots.count>3 && drama.parts[0].shots.count>5)
            precondition(drama.visualAssets(drama.parts[2].shots[3].captureOnly).contains{$0.pageRole == .ending})
            let turn=drama.parts[2].shots[3].captureOnly
            let pages=drama.visualAssets(turn)
            if pages.contains(where:{$0.pageRole == .ending}) {
                let arc=PropSurface.PageTurn(turn,pages)
                precondition(arc != nil)
                let at=arc!.reveal
                precondition(PropSurface.state(turn,pages,0).hasPrefix("翻页前"))
                precondition(PropSurface.state(turn,pages,at-1).hasPrefix("翻页中"))
                precondition(PropSurface.state(turn,pages,at).hasPrefix("末页已展示"))
                precondition(PropSurface.PageTurn(turn,pages+pages)==nil)
                let times=ShotCues.samples(0..<turn.end,shot:turn,prior:true)
                precondition(times.contains(where:{abs($0-at/2)<=2}))
                precondition(times.contains(0) && times.contains(turn.end-1))
                let name=pages.first{$0.pageRole == .ending}!.name
                let cn=Reel(prompt:"@["+name+"] [0%] 她翻动最后一页。[40%] 露出两名小人，下面留白。",end:100)
                precondition(PropSurface.PageTurn(cn,pages)?.reveal==40)
                var still=cn
                still.prompt=cn.prompt.replacingOccurrences(of:"翻动最后一页",with:"没有翻动最后一页")
                precondition(PropSurface.PageTurn(still,pages)==nil)
                let g=try MotionGoal(turn,at:0,assets:pages)
                precondition(g.detail.contains("翻页前") && !g.detail.contains("末页已展示"))
                let final=try MotionGoal(turn,at:at,assets:pages)
                let terminal=pages.first{$0.pageRole == .ending}!
                precondition(!g.admits(terminal) && final.admits(terminal))
                print("PASS 3-4 prior leaf, moving leaf, final art and sampled turn",at,times)
            }
            let corridor=drama.parts[2].shots[7]
            let start=try MotionGoal(corridor,at:0,assets:[])
            let moving=try MotionGoal(corridor,at:77,assets:[])
            let revealed=try MotionGoal(corridor,at:125,assets:[])
            precondition(!start.narrowEntrance && !moving.narrowEntrance && moving.detail.contains("门扇明显打开"))
            precondition(!moving.detail.contains("palm-width gap") && revealed.detail.contains("门已打开"))
            let holding=try MotionGoal(corridor,at:160,assets:[])
            precondition(holding.doorOpened && holding.detail.contains("六位女武师") && holding.reusePose(after:77))
            let gate=drama.parts[2].shots[0]
            let gap=try MotionGoal(gate,at:0,assets:[])
            let cross=try MotionGoal(gate,at:gate.end/2,assets:[])
            precondition(gap.narrowEntrance && !cross.narrowEntrance && !cross.detail.contains("palm-width slit"))
            precondition(!MotionGoal.opensDoors("She does not push the doors open."))
            precondition(!MotionGoal.doorway("枪与盾相隔一掌宽，背后是两扇门。"))
            precondition(MotionGoal.doorway("两扇门间仅余一掌宽门缝。"))
            print("PASS 3-1 real door gap and 3-8 prop gap isolated across beats")
            let pair=drama.parts[1].shots
            precondition(!drama.cutBetween(pair[4],pair[5]))
            var cut=pair[5]
            cut.link?.transition="time"
            precondition(drama.cutBetween(pair[4],cut))
            cut=pair[5]
            cut.prompt="次日换景，"+cut.prompt
            precondition(drama.cutBetween(pair[4],cut))
            cut=pair[5]
            cut.link?.light="晚霞"
            precondition(drama.cutBetween(pair[4],cut))
            var staged=drama
            staged.schedulePending([(1,5)])
            precondition(staged.parts[1].shots[5].tail && staged.parts[1].shots[5].autoTail==true)
            let entry=try MotionGoal(pair[5],at:0,assets:[],phase:.opening)
            precondition(entry.heldAtEntry && ShieldContact.required(entry.detail))
            precondition(!MotionGoal.holdingShield("The spear butt is not pressed into the shield."))
            precondition(!MotionGoal.holdingShield("枪尾尚未抵住盾牌"))
            let toss=try MotionGoal(pair[5],at:79,assets:[])
            precondition(!toss.detail.contains("pressed into") && toss.detail.contains("from upper right") && toss.detail.contains("spins high"))
            let caught=try MotionGoal(pair[5],at:265,assets:[])
            precondition(caught.viewChange != nil && !caught.detail.contains("medium-wide") && caught.detail.contains("catches"))
            let finalCatch=try MotionGoal(pair[5],at:311,assets:[])
            precondition(finalCatch.reusePose(after:265) && !finalCatch.reusePose(after:79) && finalCatch.sustain==nil)
            print("PASS 2-6 release and camera push do not reset contact")
            print("PASS 2-6 same morning, approved prior frame and shield contact preserved")
            let hug=try MotionGoal(drama.parts[3].shots[4],at:230,assets:[],phase:.contact)
            precondition(hug.contact?.partRule.contains("拥抱")==true && hug.viewChange != nil)
            precondition(!ActionEvent.embrace("She refuses the embrace.") && !ActionEvent.embrace("The shaft hits the shield."))
            let hold=hug.contact!
            precondition(hold.heldEmbrace)
            let anchors=[216,230,251,269]
            let points=anchors.map{ActionObservation.Point(frame:$0,a:[420,510],b:[421,516],visible:"手掌贴肩背")}
            func verdict(_ pts:[ActionObservation.Point],_ gaps:[Int]=[])->String {
                hold.check(ActionObservation(verdict:"pass",reason:"持续环抱",contacts:pts,apart:gaps),frames:anchors+[233,287]).outcome
            }
            precondition(verdict(points)=="pass" && verdict(points,[233]) != "pass")
            precondition(verdict(Array(points.prefix(2))) != "pass")
            precondition(verdict(points+[.init(frame:287,a:[300,510],b:[420,510],visible:"手掌离肩")])=="fail")
            print("PASS 4-5 embrace contact separated from weapon impact")
            let courtyard=drama.reviewSource(3,1)
            let previous=MotionGoal.entryContext(courtyard,index:0)
            precondition(previous.contains("crescent stone") && !previous.contains("沈绫") && !previous.contains("枪"))
            precondition(MotionGoal.entryContext(courtyard,index:1).isEmpty && MotionGoal.entryContext(nil,index:0).isEmpty)
            precondition(MotionGoal.sideAudit("foreground left, on screen right").isEmpty)
            precondition(MotionGoal.sideAudit("her right-temple").contains("鼻中线"))
            precondition(MotionGoal.sideAudit("左手握住").contains("肩、肘、腕"))
            print("PASS direction and static set at confirmed entry",previous.prefix(82))
            let rescue=drama.parts[0].shots[5]
            let before=try MotionGoal(rescue,at:0,assets:[])
            let settle=try MotionGoal(rescue,at:rescue.end-1,assets:[])
            precondition(rescue.prompt.contains("Pull back"))
            do {
                precondition(before.detail.contains("Only") && !settle.detail.contains("Only"))
                precondition(!settle.detail.contains("hem caught") && settle.detail.contains("后脑"))
                precondition(settle.reusePose(after:204) && !settle.reusePose(after:0))
                let after=try MotionGoal(rescue,at:204,assets:[])
                precondition(!after.detail.contains("hem caught") && !after.detail.contains("本镜收势"))
                let binding=try MotionGoal(rescue,at:176,assets:drama.visualAssets(rescue))
                precondition(binding.reusePose(after:139) && !binding.reusePose(after:67))
                precondition(binding.detail.contains("Tang 对应已有角色「唐小满」") && binding.detail.contains("灰色练功服"))
                precondition(GuideInstant.actionAliases("Tang lies nearby.",actors:["唐小满","唐掌柜"]).isEmpty)
                precondition(GuideInstant.actionAliases("“Tang lies nearby.”",actors:["唐小满"]).isEmpty)
                precondition(GuideInstant.actionAliases("Tang Xiaoman turns her head.",actors:["唐掌柜","唐小满"])["Tang Xiaoman"]=="唐小满")
                precondition(GuideInstant.actionAliases("Tang Xiaoman turns.",actors:["唐小满","唐小曼"]).isEmpty)
                precondition(GuideInstant.actionAliases("Tang Xue turns.",actors:["唐小满"]).isEmpty)
                precondition(GuideInstant.actionAliases("Tang’s head",actors:["唐小满"])["Tang"]=="唐小满")
                print("PASS 1-6 action owner, wardrobe, post-rescue pose and ambiguous aliases")
                let pins=try MotionPoint.plan(rescue)
                precondition((4...5).contains(pins.count))
                precondition(pins.contains(where:{$0.required && (14..<86).contains($0.index)}))
                precondition(pins.contains(where:{$0.required && (86..<158).contains($0.index)}))
                precondition(settle.detail.contains("已脱困") && !before.detail.contains("已脱困"))
                let negative=try ShotCues.intervals("[0%] She fails to break free. [50%] She rolls clear.",end:80)
                precondition(EscapeBeat(negative)==nil)
                print("PASS release and roll anchors",pins.map(\.index))
                print("PASS 1-6 opening crop excluded, last visible pose carried from frame 204")
            }
            return
        }
        if CommandLine.arguments.contains("--screen-test") {
            try await testScreenReplay()
            let dir=URL(fileURLWithPath:CommandLine.arguments.last!)
            var drama=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:dir.appendingPathComponent("before.json")))
            precondition((try? drama.replayPlan(0,6))==nil)
            var source=drama.parts[0].shots[5]
            let stub=Take(url:dir.appendingPathComponent("before.json"),availableFrames:360,signature:drama.fingerprint(0,5))
            source.takes.append(stub);source.choice=stub.id;source.manualOK=stub.id
            drama.parts[0].shots[5]=source
            let replay=try drama.replayPlan(0,6)!
            let bookShot=drama.parts[2].shots[1]
            let objects=drama.visualAssets(bookShot)
            if let picture=objects.first(where:{$0.pageRole == .portrait}) {
                let direct=Reel(prompt:"The closed @["+picture.name+"] lies on a table.\n[0%] The volume slides. [15%] Shen opens it to a single large ink portrait. [70%] She closes the book.",end:288)
                precondition(PropSurface.state(direct,objects,0).hasPrefix("合拢"))
                precondition(PropSurface.state(direct,objects,90).hasPrefix("书已翻开"))
                precondition(PropSurface.state(direct,objects,242).hasPrefix("合拢"))
                precondition(PropSurface.directPage(direct,[picture,picture],90)==nil)
                precondition(!PropSurface.sequence(objects,direct.prompt))
            }
            let checkBook=drama.captureCheck(2,1)
            precondition(!checkBook.prompt.contains("girl repeated") && checkBook.prompt.contains("red-hairband"))
            precondition(!checkBook.refs.contains(where:{$0.boundVolume}))
            for (frame,label) in [(0,"合拢"),(bookShot.end/2,"翻开正文"),(bookShot.end*7/8,"书已翻开")] {
                precondition(PropSurface.state(bookShot.captureOnly,objects,frame).hasPrefix(label))
                var plan=ShotDispatch(mode:"参考图视频",reason:"test",draw:frame==0 ? .opening:.middle,anchorPrior:false,target:nil)
                plan.guideIndex=frame
                let req=try StillRequest(drama,2,1,plan,refs:objects,version:3)
                precondition((req.data["本帧书页"] as? String)?.hasPrefix(label)==true)
            }
            precondition(ArtItem(kind:"道具",name:"课本").surfaceRule.contains("波浪线"))
            precondition(ArtItem(kind:"道具",name:"木盒").surfaceRule.contains("副本"))
            precondition(ArtItem(kind:"道具",name:"木匾").surfaceRule.contains("留空"))
            var mock=drama
            let phone=ArtItem(kind:"道具",name:"黑色手机")
            mock.art.append(phone)
            mock.parts[2].shots[1].refs.append(phone.id)
            mock.parts[2].shots[1].prompt="@[沈绫] 与 @[叶婆婆] 看 @[黑色手机]。"
            let plan=ShotDispatch(mode:"参考图视频",reason:"test",draw:.opening,anchorPrior:false,target:nil)
            let request=try StillRequest(mock,2,1,plan,refs:[],version:3)
            func hold(_ shared:Bool)throws {
                let a=StillLayout.Person(name:"沈绫",zone:"左",pose:"站立",hands:"右手握黑色手机",outfit:"短衣")
                let b=StillLayout.Person(name:"叶婆婆",zone:"右",pose:"站立",hands:"左手拿黑色手机",outfit:"长衣")
                let item=StillLayout.ObjectState(name:phone.name,count:1,location:shared ? "两人共同握住同一部手机":"沈绫右手拿手机")
                let layout=StillLayout(frame:0,composition:"双人中景",people:[a,b],objects:[item],priority:[])
                _=try request.bind(layout,to:plan,anchor:nil,style:"动画",exclusions:"")
            }
            do {try hold(false);preconditionFailure()} catch let error as Issue {precondition(error.text.contains("多人分别持有"))}
            try hold(true)
            print("PASS actual 3-2 cover, body, reveal, box, plaque and conflicting phone ownership")
            let r=drama.parts[0].shots[6]
            let check=try replay.plateCheck(drama.captureCheck(0,6),shot:r,style:drama.captureLook(0,6))
            var p=Project(address:"local",shots:[check.prompt],width:1280,seconds:13,mode:"参考图视频")
            try drama.stageCapture(&p,check,0,6,anchor:nil,plan:ShotDispatch(mode:"参考图视频",reason:"test",draw:nil,anchorPrior:false,target:nil))
            p.h3Writing?.exitPose=nil;p.visualGuide=check.guide
            let sent=p.promptForVideo(0)
            print("bindings",p.h3Writing?.names ?? [],replay.objects,replay.freeze)
            precondition(!sent.contains("木匾") && sent.contains("magenta") && sent.contains("赵凯") && sent.contains("沈绫") && sent.contains("唐小满"))
            print("PASS actual 1-7 replay source dependency and final prompt")
            return
        }
        if CommandLine.arguments.contains("--still-replay") {
            let dir=URL(fileURLWithPath:CommandLine.arguments.last!)
            let book=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:dir.appendingPathComponent("project.json")))
            let files=try FileManager.default.contentsOfDirectory(at:dir.appendingPathComponent("boards"),includingPropertiesForKeys:nil)
            var total=0,middle=0
            for file in files.sorted(by:{$0.path<$1.path}) where file.pathExtension=="json" {
                let key=file.deletingPathExtension().lastPathComponent
                let nums=key.split(separator:"-").compactMap{Int($0)}
                let e=nums[0]-1,i=nums[1]-1
                var p=try JSONDecoder().decode(Project.self,from:Data(contentsOf:file))
                guard let plan=p.dispatchInfo else{throw Issue(key)}
                let refs=book.captureCheck(e,i).refs
                let request=try StillRequest(book,e,i,plan,refs:refs,version:3)
                try json(request.data).write(to:dir.appendingPathComponent(key+"-input.json"))
                let source=try Data(contentsOf:dir.appendingPathComponent(key+"-fixture.json"))
                let layout=try JSONDecoder().decode(StillLayout.self,from:source)
                do {
                    p.dispatchInfo=try request.bind(layout,to:plan,anchor:nil,style:book.captureLook(e,i),exclusions:book.exclusionLine)
                    p.cursor=0
                    try p.validateMiddleBinding()
                    guard let text=p.promptForBoard(0),let delivery=PromptDelivery.read(p.boardGraph(),video:false),
                          delivery.text==text,delivery.pictures.count==p.dispatchInfo?.inputs?.count,delivery.pictures.count<=3 else{throw Issue("图序或文本")}
                    if p.drawsMiddle {
                        precondition(request.frame==p.middleGuide?.index)
                        middle+=1
                    }
                    try text.write(to:dir.appendingPathComponent(key+".txt"),atomically:true,encoding:.utf8)
                    total+=1;print("PASS",key,request.frame,delivery.pictures.count)
                }catch{print("REJECT",key,error.localizedDescription,request.required.sorted())}
            }
            print("offline fixture replay",total,"of",files.count,"middle",middle)
            return
        }
        if CommandLine.arguments.contains("--guide-replay") {
            let dir=URL(fileURLWithPath:CommandLine.arguments.last!)
            let book=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:dir.appendingPathComponent("project.json")))
            let files=try FileManager.default.contentsOfDirectory(at:dir.appendingPathComponent("boards"),includingPropertiesForKeys:nil)
            var middle=0
            for file in files where file.pathExtension=="json" {
                let key=file.deletingPathExtension().lastPathComponent
                let nums=key.split(separator:"-").compactMap{Int($0)}
                let e=nums[0]-1,i=nums[1]-1
                var p=try JSONDecoder().decode(Project.self,from:Data(contentsOf:file))
                let r=book.parts[e].shots[i]
                guard let old=p.dispatchInfo else{throw Issue(key)}
                p.cursor=0;p.flowEdition=7
                let plan=book.bindDispatch(old,e,i,primary:r.firstFrame,refs:book.captureCheck(e,i).refs,edition:7)
                p.dispatchInfo=plan
                try p.validateMiddleBinding()
                guard let text=p.promptForBoard(0),PromptDelivery.read(p.boardGraph(),video:false)?.text==text else{throw Issue("绘图请求不匹配 "+key)}
                if p.drawsMiddle {
                    guard let cue=book.station(r,edition:7),let index=p.middleGuide?.index,cue.span.contains(index),
                          text.contains(ShotCues.plain(cue.text)),!text.contains("Cinematic opening frame") else{throw Issue("中间帧 "+key)}
                    middle+=1
                    p.dispatchInfo?.guideIndex=index+1
                    precondition((try? p.validateMiddleBinding())==nil)
                }
                try text.write(to:dir.appendingPathComponent(key+".txt"),atomically:true,encoding:.utf8)
                print(key,plan.guideIndex ?? 0,plan.inputs?.count ?? 0)
            }
            print("PASS guide replay",files.count,"middle",middle)
            return
        }
        if CommandLine.arguments.contains("--frame-comparison") {
            let book=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            var tested=0,changed=0
            for (e,part) in book.parts.enumerated() {
                for (i,shot) in part.shots.enumerated() {
                    let check=book.captureCheck(e,i),plan=book.dispatch(e,i)
                    guard plan.draw != nil else{continue}
                    func ranking(_ version:Int)->[String] {
                        let result=book.bindDispatch(plan,e,i,primary:shot.firstFrame,refs:check.refs,edition:version)
                        return (result.inputs ?? []).map{path in check.refs.first{$0.image?.path==path}?.name ?? "anchor"}
                    }
                    let a=ranking(0),b=ranking(3)
                    precondition(b.count==a.count && b.count<=3 && Set(b).count==b.count)
                    tested+=1
                    if a != b {changed+=1;print(e+1,i+1,a,b)}
                }
            }
            print("frames",tested,"changed",changed)
            return
        }
        if CommandLine.arguments.contains("--idle-receipt-audit") {
            try testIdleReceipt()
            let home=FileManager.default.homeDirectoryForCurrentUser
            let path=home.appendingPathComponent("Applications/智驾AI.app/Contents/MacOS/Zhijia")
            var total=0,pending=0
            for dir in try FileManager.default.contentsOfDirectory(at:home.appendingPathComponent("Movies/智驾作品"),includingPropertiesForKeys:nil) where UUID(uuidString:dir.lastPathComponent) != nil {
                let file=dir.appendingPathComponent("project.json")
                guard FileManager.default.fileExists(atPath:file.path) else{continue}
                let data=try Data(contentsOf:file)
                let index=try JSONDecoder().decode(IdleReceipt.self,from:data)
                total+=1
                if try IdleReceipt.pending(data,bound:index.cloudID ?? "") != nil {pending+=1}
            }
            print("jobs",total,"pending across instances",pending,"keepAlive",GuardStore.keepAlive(path),"binary",GuardBinary(path) != nil)
            return
        }
        if CommandLine.arguments.contains("--ref-replay") {
            try testFlowEditions()
            let all=Project.read(at:FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/智驾作品"))
            var checked=0,changed=0
            for p in all where p.creationGoal?.hasPrefix(CommandLine.arguments.last!+" · ")==true && p.mode=="参考图视频" && p.shotRoute?.steps==8 {
                let rows=try RefLabReplay.pair(p)
                checked+=1
                if rows[0].0 != rows[1].0 {changed+=1}
            }
            print("replayed",checked,"changed",changed)
            return
        }
        if CommandLine.arguments.contains("--shot-audit") {
            let b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            let jobs=Project.read(at:FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/智驾作品"))
            let n=RepairNumbers(b,jobs:jobs)
            print("resolved",n.closed,"success",n.success,"wait",n.waiting,"pending",n.pending,"rounds",n.rounds)
            return
        }
        if CommandLine.arguments.contains("--restore-prompts") {
            var b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            let root=FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask)[0].appendingPathComponent("智驾作品")
            let jobs=Project.read(at:root)
            for i in b.art.indices where b.art[i].imageIssue != nil {
                let a=b.art[i]
                let prompts=RepairPrompts(book:b,item:a,jobs:jobs,root:root)
                print(a.name,prompts.first.count,prompts.failed.count)
                precondition(!prompts.first.isEmpty && !prompts.failed.isEmpty && prompts.first != prompts.failed)
                try b.restoreDrawing(a,first:prompts.first)
                let restored=b.art[i]
                precondition(b.finalArtText(restored)==prompts.first && restored.imageIssue==a.imageIssue && restored.image==a.image)
                let saved=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(b))
                precondition(saved.finalArtText(saved.art[i])==prompts.first)
                try b.applyAdvice("只绘制一册",original:restored,project:b.id)
                let next=b.finalArtText(b.art[i])
                precondition(b.confirmedText(b.art[i])==next)
                var changed=b.art[i]
                changed.detail+="变更"
                precondition(b.confirmedText(changed)==nil && b.restoredDrawing(changed)==nil)
                precondition(next.contains("只绘制一册") && !next.contains(a.repairBrief ?? "NONE"))
                let input=b.repairInput(b.art[i],request:"保持",last:String(repeating:"原文",count:3200))
                precondition((input["上次送绘"] as? String)?.count==6400 && input["当前拟送绘"] as? String==next)
                b.art[i].locked=true
                do {try b.restoreDrawing(b.art[i],first:prompts.first);fatalError()}catch{}
            }
            print("PASS 旧版失败全文、原稿还原、保存、建议与送绘一致、长文本、锁定保护")
            return
        }
        if CommandLine.arguments.contains("--repair-evidence") {
            var b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            let portrait=CommandLine.arguments.last!.hasSuffix("1715.json")
            let a=b.art.first{$0.name==(portrait ? "手抄枪谱·画像页":"枪谱")}!
            let root=FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask)[0].appendingPathComponent("智驾作品")
            let jobs=Project.read(at:root)
            let evidence=try RepairEvidence(book:b,item:a,target:a.id,jobs:jobs,root:root)
            let next=b.finalArtText(a)
            print("图",evidence.pictures.count,"文本",evidence.inputs.compactMap{$0["送绘提示词"] as? String}.map{$0.count},next.prefix(480))
            precondition(!evidence.pictures.isEmpty && !(evidence.inputs.first?["送绘提示词"] as? String ?? "").isEmpty)
            if portrait {
                precondition(next.contains("viewer left") && next.contains("pages and background") && evidence.reviews[0].result.reason.contains("右眉"))
                print("PASS 画像页眉缺口与整幅动画风格")
                return
            }
            precondition(next.contains("Upper row") && next.contains("Lower row"))
            var bad=evidence.reviews[0]
            for attempt in 1...3 {
                let ev=try RepairEvidence(book:b,item:a,target:a.id,jobs:jobs,root:root)
                let plan=try AssetRemedy.parse(["diagnosis":"两行图案未分离","change":"本次按上下两行分别绘制，策略"+String(attempt)],key:ev.key,prior:ev.prior,failure:bad)
                precondition(plan.attempt==attempt)
                do {_=try AssetRemedy.parse(["diagnosis":"重复","change":plan.change],key:ev.key,prior:[plan],failure:bad);fatalError("未拦截重复方案")}catch{}
                bad.remedy=plan
                b.checks!.append(bad)
                precondition(Evo.repairFact(bad,title:"",name:"",style:"")==nil)
            }
            do {_=try RepairEvidence(book:b,item:a,target:a.id,jobs:jobs,root:root);fatalError("未止损")}catch{}
            print("PASS 原图与实际提示词、两排布局、去重、三轮上限、失败不入成功经验")
            return
        }
        if CommandLine.arguments.contains("--count-review") {
            var b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            let k=b.art.firstIndex{$0.name=="软头长枪"}!
            var a=b.art[k]
            let needed=try b.libraryPlan(budget:1000)
            precondition(needed.first?.id==a.id && b.activeImageBlocker?.id==a.id)
            precondition(a.objectCount==1 && b.propPlan(a)?.stage==0)
            print(b.finalArtText(a,level:1))
            for i in 0...2 {
                let text=b.finalArtText(a,level:i)
                precondition(text.hasPrefix("Exactly one") && text.contains("rounded padded") && text.contains("BELOW") && !text.contains("tips aligned"))
            }
            precondition(a.propStructure!.check.contains("1 件"))
            let input=b.repairInput(a,request:"只要一支",last:"prior")
            precondition((input["关联分镜"] as? [String])?.count==2 && (input["上次送绘"] as? String)=="prior")
            var draft=b
            let advice=try AssetRepairAdvice(["diagnosis":"出现两杆","change":"一支斜放，枪尾留空。"])
            try draft.applyAdvice(advice.change,original:a,project:b.id)
            precondition(draft.finalArtText(draft.art[k]).contains(advice.change) && draft.art[k].detail==a.detail && draft.activeImageBlocker?.id==a.id)
            do {try draft.applyAdvice("换图",original:a,project:b.id);fatalError("未拦截过期建议")}catch{}
            do {_=try AssetRepairAdvice(["diagnosis":"错误","change":"跳过质检"]);fatalError("未拦截")}catch{}
            print("PASS 自动附带证据、修复预览、保留原稿、过期拦截")
            let six=b.art.first{$0.name=="六杆枪"}!
            precondition(six.objectCount==6 && b.finalArtText(six,level:1).contains("tips aligned"))
            a.setDesign("数量","三支")
            precondition(a.objectCount==3 && b.finalArtText(a).hasPrefix("Exactly 3"))
            precondition(ArtItem(kind:"道具",name:"木棍",detail:"【数量】两根").objectCount==2)
            precondition(ArtItem(kind:"道具",name:"练功木枪",detail:"【构造】成排，数量未明").objectCount==nil)
            precondition(ArtItem(kind:"道具",name:"木盒",detail:"【构造】两根绳子").objectCount==nil)
            b.art[k].imageIssue="已暂停重复绘图"
            let restored=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(b))
            precondition(restored.activeImageBlocker?.id==a.id)
            b.art[k].imageIssue=nil
            precondition(b.activeImageBlocker?.id != a.id)
            print("PASS 单支与成排隔离、数量编辑、重试位置、阻塞恢复与解除")
            return
        }
        if CommandLine.arguments.contains("--courtyard-review") {
            var b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            let a=b.art.first{$0.name.hasSuffix("武馆·旧院")}!
            let list=try b.libraryPlan(budget:1000)
            precondition(list.first?.id==a.id && a.image==nil && b.platePlan(a)?.stage==0)
            let prompt=b.finalArtText(a)
            print(prompt)
            for t in [prompt,a.reviewLine] {
                precondition(!["房契","枪谱","第一堂课","Visible writing"].contains(where:t.contains) && t.contains("当晚"))
            }
            let shot=b.captureCheck(3,8)
            precondition(shot.prompt.contains("@[房契]") && shot.prompt.contains("@[枪谱]"))
            let fixed=ArtItem(kind:"场景",name:"书房",detail:"【布局】靠窗书桌上放着合同，门在右边；【核心陈设】木桌、房契、书架")
            precondition(fixed.emptyPlate.detail.contains("靠窗书桌") && fixed.emptyPlate.detail.contains("木桌、书架") && fixed.emptyPlate.detail.contains("门在右边"))
            var bad=b.checks!.last{$0.id==a.id}!
            var prompts=Set<String>()
            for _ in 0...2 {
                try b.letteringGuard(a)
                prompts.insert(b.finalArtText(a))
                bad.propAttempt=b.platePlan(a)
                b.checks!.append(bad)
            }
            precondition(prompts.count==3)
            do {try b.letteringGuard(a);fatalError("应暂停")} catch {}
            print("PASS 旧院脱离文书、保留夜景和分镜、保留家具、新旧修复隔离与止损")
            return
        }
        if CommandLine.arguments.contains("--plate-review") {
            var b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            let a=b.art.first{$0.name=="杭州·沈家武戏剧场"}!
            let list=try b.libraryPlan(budget:1000)
            print("待处理",list.map{$0.name})
            let text=b.finalArtText(a)
            precondition(!text.contains("座无虚席") && !text.contains("巨幅海报") && text.contains("舞台台口"))
            precondition(!a.reviewLine.contains("座无虚席") && a.reviewLine.contains("空座") && a.detail.contains("座无虚席"))
            print("修复阶段",b.platePlan(a)!.stage)
            precondition(b.platePlan(a)?.stage==1)
            let source=b.parts[3].shots[7].prompt
            let shot=b.captureCheck(3,7)
            precondition(shot.prompt.contains("packed") && !shot.prompt.contains("三亿") && !shot.prompt.contains("五年后") && source.contains("三亿"))
            precondition(shot.prompt.contains("@[巨幅海报]") && shot.prompt.contains("[35%]"))
            var bad=b.checks!.last{$0.id==a.id}!
            for n in 1...2 {
                bad.propAttempt=b.platePlan(a)
                b.checks!.append(bad)
                precondition(b.platePlan(a)?.stage==n+1 && b.finalArtText(a) != text)
            }
            do {try b.letteringGuard(a);fatalError("未停止循环")} catch {}
            b.excludedVisuals="过度曝光"
            try b.letteringGuard(a)
            let preview=b.finalArtText(a)
            let g=StillFormat.square.graph(preview,seed:42)
            precondition(((g["4"] as! Obj)["inputs"] as! Obj)["text"] as? String==preview && preview.contains("过度曝光"))
            let v=b.captureCheck(3,7)
            precondition(v.guide.contains("过度曝光") && b.parts[3].shots[7].prompt==source)
            precondition(Models.h3Prompt(v.prompt).contains("ghosting"))
            print("PASS 空场、观众、海报、字幕分离，限制同步、失败止损、保留原稿")
            return
        }
        if CommandLine.arguments.contains("--structure-review") {
            var b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            func prop(_ name:String)->ArtItem { b.art.first{$0.name==name}! }
            var a=prop("合同")
            let needed=try b.libraryPlan(budget:1000)
            print("待处理",needed.map{$0.name})
            precondition(needed.contains{$0.id==a.id})
            let body=b.standardPrompt(a)
            precondition(body.components(separatedBy:b.style).count==2)
            precondition(body==b.standardBody(a) && body.hasPrefix("Flat rectangular") && body.contains("paper contract") && body.contains("EMPTY outlined"))
            precondition(b.propPlan(a)?.stage==1 && body.contains("Strict top view") && !body.contains("reflection"))
            precondition(b.standardPrompt(a,level:1) != body)
            let text=ScreenLanguage.apply(body)
            let g=StillFormat.square.graph(text,seed:42)
            try SamplingPolicy.validate(g)
            precondition(((g["4"] as! Obj)["inputs"] as! Obj)["text"] as? String==text)
            precondition(b.standardPrompt(prop("六杆枪")).hasPrefix("Exactly six"))
            precondition(b.standardPrompt(prop("软头长枪")).contains("rounded padded"))
            precondition(b.standardPrompt(prop("巨幅海报")).contains("黑甲唐小满"))
            precondition(b.standardPrompt(prop("签字笔")).hasPrefix("Slender writing pen"))
            precondition(b.standardPrompt(prop("房契")).contains("property deed"))
            precondition(ArtItem(kind:"道具",name:"电子合同").propStructure==nil)
            let failed=b.checks!.filter{$0.id==a.id}
            precondition(failed.count==2 && failed.allSatisfy{$0.structureFailure && !$0.styleOnly})
            b.checks=[failed[0]]
            precondition(b.propPlan(a)?.stage==1)
            a.drawingPrompt="本人自定义"
            precondition(b.standardPrompt(a)=="本人自定义")
            print("PASS 合同结构、跨批修复、图文校验、成组长枪、海报、签字笔、房契、手动覆盖")
            return
        }
        if CommandLine.arguments.contains("--unused-cover") {
            var b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            let k=b.art.firstIndex{$0.name=="手抄枪谱"}!
            let cover=b.art[k]
            let pages=b.art.filter{$0.leafOwner==cover.id}
            let old=b.checks
            b.prepareBookLeaves()
            let todo=try b.libraryPlan(budget:1000)
            precondition(b.inactiveBookAssets==[cover.id] && b.activeImageBlocker==nil)
            precondition(pages.count==2 && pages.allSatisfy{todo.contains($0)})
            precondition(!todo.contains(cover) && !AssetAuditPlan(b).items.contains(cover))
            precondition(old==b.checks && b.art[k].image==nil)
            print(b.librarySummary,"待生成",todo.count,"首项",b.standardOrder(todo).first?.name ?? "")
            let current=b
            b.art[k].pendingImage=UUID()
            precondition(b.libraryStandards.contains(b.art[k]))
            b=current
            b.parts[2].shots[1].refs.append(cover.id)
            precondition(b.libraryStandards.contains(cover) && b.activeImageBlocker?.id==cover.id)
            precondition(b.standardPrompt(cover).contains("side faces hidden"))
            b=current
            b.parts[2].shots[1].photo=cover.id
            precondition(b.libraryStandards.contains(cover))
            print("PASS no unused cover, both leaves required, preserved receipts, review and explicit reactivation")
            return
        }
        if CommandLine.arguments.contains("--book-review") {
            let original=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            var sign=ArtItem(kind:"道具",name:"招牌")
            sign.inscription="沈家武馆"
            let src=original.art.first{$0.name=="白蜡长枪"}!
            let out=try sign.typeset(src.image!)
            defer{try? FileManager.default.removeItem(at:out)}
            precondition(out != src.image && NSImage(contentsOf:out) != nil)
            sign.inscription="ENGLISH"
            do{try sign.validateChinese();fatalError("外文题字")}catch{}
            precondition(src.spearDesign != nil && ArtItem(kind:"道具",name:"手枪").spearDesign==nil)
            precondition(ScreenLanguage.apply(ScreenLanguage.apply("测试"))==ScreenLanguage.apply("测试"))
            precondition(Models.h3Prompt("测试").contains(ScreenLanguage.rule))
            print("PASS Chinese inscription and spear")
            var b=original
            let source=b.art.first{$0.name=="手抄枪谱"}!
            b.prepareBookLeaves()
            precondition(b.art.count==original.art.count+2 && b.checks==original.checks)
            let root=b.art.first{$0.id==source.id}!
            try b.letteringGuard(root)
            precondition(root.imageIssue==nil && b.propPlan(root)?.stage==0 && !root.reviewLine.contains("誊抄"))
            let pages=b.art.filter{$0.leafOwner==source.id}
            let expected:[BookLeaf]=[.portrait,.portrait,.ending,.ending,.ending]
            for i in 1...5 {
                let shot=b.parts[2].shots[i],old=original.parts[2].shots[i]
                let a=pages.first{shot.refs.contains($0.id)}!
                precondition(a.pageRole==expected[i-1] && shot.refs.count==old.refs.count && shot.caption==old.caption)
                let text=b.standardPrompt(a,fix:"No people, 反复誊抄",level:1)
                precondition(!text.contains("No people") && !text.contains("誊抄") && !shot.prompt.contains("@[手抄枪谱]"))
                precondition(text.contains("红头绳")==((i<=2)) && text.contains("upper half")==((i>2)))
                precondition(a.reviewLine.contains("右眉")==((i<=2)))
                _=try ShotCues.render(shot.captureOnly.framePrompt,assets:b.visualAssets(shot),refs:[],offset:0,end:shot.end)
                print(i+1,a.name,a.pageDesign)
            }
            let snapshot=b
            b=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(b))
            b.prepareBookLeaves()
            precondition(b.art==snapshot.art && b.parts==snapshot.parts)
            _=try b.libraryPlan(budget:1000)
            b=original;b.parts[2].shots[1].job=UUID()
            let pinned=b.parts[2].shots[1]
            b.prepareBookLeaves()
            precondition(b.parts[2].shots[1]==pinned)
            print("PASS book reference routing, review, stage reset, persistence and in-flight guards")
            return
        }
        if CommandLine.arguments.contains("--appliance-review") {
            var b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments.last!)))
            let a=b.art.first{$0.kind=="道具" && $0.name=="电饭锅"}!
            let r=b.parts[1].shots[1]
            let voices=try b.partsForSpeech(r)
            precondition(voices.count==3 && b.speechEvidence(a).contains("米饭煮好了。"))
            let prompt=b.standardPrompt(a)
            precondition(a.detail.contains("米饭煮好了") && !a.reviewLine.contains("煮好") && !prompt.contains("煮好") && prompt.contains("rice cooker"))
            precondition(prompt==b.standardBody(a) && b.propPlan(a)?.stage==1)
            var c=b.lastCheck(a.id)!
            for stage in 1...2 {
                try b.letteringGuard(a)
                c.propAttempt=b.propPlan(a)
                b.checks?.append(c)
                b=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(b))
                precondition(b.propPlan(a)?.stage==stage+1 && b.standardPrompt(a).contains("Controls face away"))
            }
            do {try b.letteringGuard(a);fatalError("未停止重复绘图")} catch {print(error.localizedDescription)}
            var changed=a
            changed.detail="白色锅体"
            try b.letteringGuard(changed)
            changed.drawingPrompt="custom"
            precondition(b.standardBody(changed)=="custom")
            print("PASS 电饭锅台词分离，三段配音，旧版迁移，跨批次止损，修改后解除")
            return
        }
        if CommandLine.arguments.contains("--prop-review") {
            let url=URL(fileURLWithPath:CommandLine.arguments.last!)
            let b=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:url))
            let k=b.art.firstIndex{$0.name=="手机"}!
            let a=b.art[k]
            guard let candidate=b.propCandidate(a.id) else{throw Issue("手机候选未匹配")}
            let prompts=(0...2).map{b.standardPrompt(a,level:$0)}
            precondition(Set(prompts).count==3 && prompts[0].contains("Hand-inked") && prompts[2].contains("cut-paper"))
            for n in 0...2 {
                let graph=StillFormat.square.graph(prompts[n],seed:42,alternateProp:n==2)
                try SamplingPolicy.validate(graph)
                let inputs=(graph["8"] as! Obj)["inputs"] as! Obj
                precondition(inputs["sampler_name"] as? String == (n==2 ? "dpmpp_2m":"euler"))
            }
            var bad=b
            bad.art[k].locked=true
            precondition(bad.propCandidate(a.id)==nil)
            bad=b;bad.style="changed"
            precondition(bad.propCandidate(a.id)==nil)
            bad=b;bad.art[k].pendingImage=UUID()
            precondition(bad.propCandidate(a.id)==nil)
            bad=b;bad.checks?.append(PictureReview(id:a.id,file:candidate.file,digest:candidate.digest,context:candidate.context,anchors:[],model:"fixture",result:PictureResult(verdict:"fail",reason:"重影",issues:["style","ghost"],identityScore:nil)))
            precondition(bad.propCandidate(a.id)==nil)
            let d=Director()
            defer{try? FileManager.default.removeItem(at:Project.library)}
            try d.open(b,new:false)
            try d.adoptProp(candidate,project:b.id)
            let saved=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(d.book))
            precondition(saved.lastCheck(a.id)?.adopted==true && saved.art[k].imageIssue==nil && saved.propCandidate(a.id)==nil)
            precondition(d.boundNotice?.current(saved)==true && d.boundNotice!.references(saved).contains("1、2、8、9"))
            precondition(saved.checks?.contains(candidate)==true && saved.art[k].image==candidate.file)
            let result=try await d.inspectPicture(Studio(),saved.art[k],style:saved.style)
            precondition(result.approved && saved.art[k].manualPicture==true)
            print("PASS offline adoption, original verdict preserved, persistent admission, 4 shared references, technical defect guards, three drawing strategies")
            return
        }
        if CommandLine.arguments.contains("--screen-review") {
            let url=URL(fileURLWithPath:CommandLine.arguments.last!)
            var book=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:url))
            var phone=book.art.first{$0.name=="手机"}!
            for e in book.parts.indices {
                for i in book.parts[e].shots.indices {
                    let shot=book.parts[e].shots[i]
                    for device in book.visualAssets(shot) where device.displayType != nil {
                        let cue=book.displayCue(device,shot)
                        print(e+1,i+1,device.name,cue.mode.rawValue,book.art.first{$0.id==cue.actor}?.name ?? "-")
                    }
                }
            }
            precondition(book.displayCue(phone,book.parts[1].shots[0]).mode == .auto)
            precondition(book.displayCue(phone,book.parts[1].shots[1]).mode == .auto)
            precondition(book.displayCue(phone,book.parts[1].shots[7]).mode == .notice)
            precondition(book.displayCue(phone,book.parts[1].shots[8]).mode == .voice)
            let actor=ArtItem(name:"叶婆婆",detail:"银白短发、蓝色发带")
            let other=ArtItem(kind:"道具",name:"平板电脑")
            var shot=Reel(scene:"室内",prompt:"A smartphone with a chat window",refs:[phone.id])
            book=Drama(parts:[Chapter(shots:[shot])],art:[actor,phone,other])
            let old=book.fingerprint(0,0)
            precondition(book.displayInstructions(shot).joined().contains("generic silhouette"))
            for mode in DeviceUI.allCases where mode != .auto {
                phone.displayDefault=mode
                precondition(book.standardBody(phone).contains(mode.layout))
                shot.screenChoice(phone.id,DeviceCue(mode:mode,actor:actor.id))
                book.parts[0].shots[0]=shot
                let check=book.captureCheck(0,0)
                var job=Project(address:"",shots:[],width:1280,mode:"分镜视频")
                try job.applyCapture(check,shot,anchor:nil)
                let text=job.h3Text(0,job.h3Writing!)
                precondition(book.boardScene(shot).contains(mode.layout))
                precondition(text.contains(mode.layout) && job.guided("frame").contains(mode.layout))
                precondition(text.contains("银白短发")==mode.hasAvatar && book.identity(shot).isEmpty && job.checkedReferences?.contains(actor.id) != true)
                precondition(book.fingerprint(0,0) != old)
            }
            shot.screenChoice(phone.id,DeviceCue())
            shot.refs.append(other.id)
            precondition(book.displayInstructions(shot).isEmpty)
            shot.screenChoice(other.id,DeviceCue(mode:.call,actor:actor.id))
            let data=try JSONEncoder().encode(shot)
            let copy=try JSONDecoder().decode(Reel.self,from:data)
            precondition(copy==shot && book.displayInstructions(copy).count==1)
            shot.job=UUID()
            shot.screenChoice(other.id,DeviceCue(mode:.home))
            precondition(shot.deviceCues==copy.deviceCues)
            print("PASS device isolation, icons, voice, calls, actor scope, frozen job, FLUX and H3")
            return
        }
        if CommandLine.arguments.contains("--device-review") {
            let url=URL(fileURLWithPath:CommandLine.arguments.last!)
            var book=try JSONDecoder().decode(Drama.self,from:Data(contentsOf:url))
            let index=book.art.firstIndex{$0.name=="手机"}!
            var a=book.art[index]
            let original=a.detail
            let body=book.standardBody(a)
            precondition(a.legacyDevicePrompt && body.contains("Screen OFF") && !body.contains("到账") && !a.reviewLine.contains("南宋"))
            precondition(original.contains("到账") && a.displayType != nil)
            print("PASS legacy phone",body)
            a.drawingPrompt="本人自定义";precondition(book.standardBody(a)=="本人自定义")
            a.drawingPrompt=nil;a.displayExterior="银色窄边框"
            precondition(book.standardBody(a).contains("银色窄边框"))
            precondition(ArtItem(kind:"道具",name:"手机壳").displayType==nil && ArtItem(name:"手机").displayType==nil)
            for n in ["小满的手机","电视机","电脑","智能手表"] {
                let v=ArtItem(kind:"道具",name:n,detail:"黑色边框，显示年份")
                precondition(v.neutral.detail.contains("黑色边框") && !v.neutral.detail.contains("年份"))
            }
            var shot=book.parts[1].shots[0]
            shot.overrideDetail(a,"银色窄边框，显示年份")
            precondition(shot.forThisShot(a.neutral).detail.contains("年份") && !a.neutral.detail.contains("年份"))
            precondition(BoundAssetNotice(book,a.id)==nil)
            let f=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
            try FileManager.default.copyItem(at:URL(fileURLWithPath:"Assets/Studio.png"),to:f)
            defer{try? FileManager.default.removeItem(at:f)}
            a.image=f;a.imageIssue=nil;book.art[index]=a
            let digest=try PictureReview.hash(f)
            let check=PictureReview(id:a.id,file:f,digest:digest,context:a.reviewLine,anchors:[],model:"fixture",result:PictureResult(verdict:"pass",reason:"合格",issues:[],identityScore:nil))
            book.checks=[check]
            let notice=BoundAssetNotice(book,a.id)!
            print(notice.references(book))
            precondition(notice.current(book) && notice.references(book).contains("1、2、8、9"))
            book.art[index].pendingImage=UUID()
            precondition(!notice.current(book) && BoundAssetNotice(book,a.id)==nil)
            book.art[index]=a
            try Data([1]).write(to:f)
            precondition(BoundAssetNotice(book,a.id)==nil)
            print("PASS scoped shot overrides, non-device exclusions, saved binding and receipt guards")
            return
        }
        if CommandLine.arguments.contains("--science-review"){
            let client=try Client("http://127.0.0.1:"+CommandLine.arguments.last!,"")
            let docs=["这里记录了物体运动的惯性以及参考系问题，在实验中我们将以小车为例子。","地球在不断转动，赤道附近的地面运动速度比较快，需要区分自转与公转。"]
            let ideas=try await ScienceDesk.research(client,"mock",docs,["书甲","书乙"],"","")
            precondition(ideas.count==2 && ideas[0].approved && !ideas[1].approved && ScienceDesk.overlap(docs[0],docs))
            let plays=try await ScienceDesk.research(client,"mock",docs,["书甲","书乙"],"","",drama:true)
            precondition(plays.count==2 && plays[0].approved && !plays[1].approved && plays[0].play?.cast.count==2)
            print("PASS research mock, missing quote blocked and overlap")
            return
        }
        if CommandLine.arguments.contains("--science-import"){
            for path in CommandLine.arguments.dropFirst(2){
                let doc=try ScienceBook.load(URL(fileURLWithPath:path))
                print("PASS import",doc.title,doc.pages.count,String(doc.pages[0].prefix(12)))
            }
            return
        }
        if CommandLine.arguments.contains("--science-play"){
            let d=Director()
            defer{try? FileManager.default.removeItem(at:Project.library)}
            try d.newFilm("科普创作")
            try d.stageScience(d.book.science!.topics.filter{$0.play != nil})
            let copy=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(d.book))
            precondition(copy==d.book && copy.parts.count==6 && copy.art.filter{$0.fauna != nil}.count==6)
            for p in copy.parts {
                precondition(p.shots.count==7)
                for r in p.shots {
                    let assets=copy.visualAssets(r)
                    let prompt=try ShotCues.render(r.prompt,assets:assets,refs:assets,offset:0,end:r.end)
                    precondition(prompt.components(separatedBy:"<Picture ").count==assets.count+1)
                    let speech=try copy.partsForSpeech(r)
                    precondition(!speech.isEmpty && r.refs.count<=9)
                }
            }
            print("PASS 42 shots",copy.art.count)
            return
        }
        if CommandLine.arguments.contains("--science-only"){
            let d=Director(),s=Studio()
            defer{try? FileManager.default.removeItem(at:Project.library)}
            try d.newFilm("科普创作")
            try d.stageScience(d.book.science!.topics.filter{$0.play==nil})
            precondition(d.book.parts.count==6 && d.book.parts.allSatisfy{$0.shots.count==6})
            let copy=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(d.book))
            precondition(copy==d.book && ShelfMode(copy) == .science)
            try await d.makeScience(s,scope:0..<1)
            let url=d.book.exports.last!
            let duration=try await AVURLAsset(url:url).load(.duration)
            precondition(duration.seconds>=59.9 && d.book.work(0..<1).isEmpty)
            print("PASS local science export",duration.seconds)
            return
        }
        try testCastRepair()
        if CommandLine.arguments.dropFirst().elementsEqual(["--h3-check"]) {
            try testH3Acceleration(live:obj(FileHandle.standardInput.readDataToEndOfFile()))
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--cast-plan"]) {
            let story=try JSONDecoder().decode(Drama.self,from:FileHandle.standardInput.readDataToEndOfFile())
            for a in story.art {
                guard let n=story.splitCount(a) else{continue}
                print(a.name,n,a.subgroup(0,total:n).standardLine,a.subgroup(1,total:n).standardLine)
            }
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--bindings-only"]) {
            var story=try JSONDecoder().decode(Drama.self,from:FileHandle.standardInput.readDataToEndOfFile())
            let rows=story.work(story.parts.indices)
            for (e,i) in rows {
                let old=story.parts[e].shots[i]
                let (updated,notes)=try await story.repairedShot(e,i){_ in throw Issue("unexpected alias")}
                if !notes.isEmpty {print("LOCAL",e+1,i+1,notes)}
                let picture=old.framePrompt.replacingOccurrences(of:"camera holds to [100%].",with:"camera holds to the end.")
                    .replacingOccurrences(of:#"\/"#,with:"/")
                let expectedPicture=picture.replacingOccurrences(of:"[100%] Three sharp knocks sound; the image fades to black.",with:"[90%] Three sharp knocks sound; the image fades to black.").replacingOccurrences(of:"@[长枪（沈绫）]",with:"@[长枪]").replacingOccurrences(of:"@[木棍与练习棍（叶婆婆）]",with:"@[木棍与练习棍]").replacingOccurrences(of:"@[黑色护腕（唐小满→沈绫）]",with:"@[黑色护腕]")
                precondition(updated.prompt==expectedPicture+String(old.prompt.dropFirst(old.framePrompt.count)) && updated.refs.starts(with:old.refs))
                story.parts[e].shots[i]=updated
                let (_,again)=try await story.repairedShot(e,i){_ in throw Issue("unexpected repeat")}
                precondition(again.isEmpty)
            }
            print("STAGE",try story.castEnsemble())
            story.schedulePending(rows,assets:true)
            let new=rows.filter{story.parts[$0.0].shots[$0.1].job==nil}
            for policy in H3Policy.allCases {
                var copy=story
                copy.h3Policy=policy
                let paths=new.map{e,i in
                    copy.chooseH3(e,i,review:true,route:copy.shotRoute(e,i,review:true),blocked:[])
                }
                let totals=Dictionary(grouping:paths,by:{$0.rawValue}).mapValues(\.count)
                print("H3 preflight",policy.rawValue,new.count,totals)
            }
            let budget=FilmOptions().proposed(for:story,scope:story.parts.indices).pictures
            print("PLAN",try story.standardPlan(story.parts.indices,budget:budget).count)
            var modes=[String:Int]()
            let all=story.parts.indices.flatMap{e in story.parts[e].shots.indices.map{(e,$0)}}
            for (e,i) in all {
                let p=try story.previewPrompts(e,i)
                let text=p.promptForVideo(0)
                precondition(text.contains("[Shot 1]") && text.contains("overall_soundscape:") && !text.contains("@["))
                modes[p.h3Mode,default:0]+=1
            }
            print("H3",modes)
            print("PASS checked bindings, cast, standard plan and previews",rows.count)
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--prompt-only"]) {
            try testEditablePrompts()
            let story=try JSONDecoder().decode(Drama.self,from:FileHandle.standardInput.readDataToEndOfFile())
            let library=FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask)[0].appendingPathComponent("智驾作品")
            let tasks=Project.read(at:library)
            var videos=0,known=0,frames=0,edits=0,previews=0
            for (e,p) in story.parts.enumerated() {
                for (i,r) in p.shots.enumerated() {
                    let draft=try story.previewPrompts(e,i)
                    if !draft.promptForVideo(0).isEmpty {previews+=1}
                    if draft.promptForBoard(0) != nil {frames+=1}
                    var local=r
                    local.job=nil
                    let before=local
                    local.openingText="拍前预览"
                    local.movementText="抬头"
                    precondition(local.dialogueNote==before.dialogueNote && local.caption==before.caption)
                    local.openingText=before.openingText
                    local.movementText=before.movementText
                    precondition(local==before)
                    edits+=1
                    for take in r.takes {
                        videos+=1
                        if let p=tasks.first(where:{$0.id==take.job}),let graph=await PromptDelivery.embedded(take.url),
                           let sent=PromptDelivery.read(graph,video:true),sent.text.utf8.elementsEqual(p.promptForVideo(0).utf8) {known+=1}
                    }
                }
            }
            let art=story.art.filter{$0.kind != "声线"}
            let stills=art.compactMap(\.image)
            var matches=[UUID]()
            for url in stills {
                if let id=Project.matchingStill(url,jobs:tasks,root:library),let p=tasks.first(where:{$0.id==id}),
                   let graph=await PromptDelivery.embedded(url),let sent=PromptDelivery.read(graph,video:false),
                   sent.text.utf8.elementsEqual(p.shots[0].utf8) {matches.append(id)}
            }
            precondition(art.allSatisfy{!story.standardPrompt($0).clean.isEmpty})
            if ProcessInfo.processInfo.environment["ZJ_PROMPT_UI"]=="1" {
                try await checkPromptViews(story,tasks)
            }
            print("Prompts",story.parts.count,"episodes",edits,"edits",previews,"previews",frames,"board prompts",known,"of",videos,"historical takes",art.count,"assets",matches.count,"of",stills.count,"matched images")
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--join-only"]) {
            let story=try JSONDecoder().decode(Drama.self,from:FileHandle.standardInput.readDataToEndOfFile())
            var draft=story
            var rows=[(Int,Int)]()
            for e in story.parts.indices {
                for i in story.parts[e].shots.indices {
                    rows.append((e,i))
                    draft.parts[e].shots[i].job=nil
                    draft.parts[e].shots[i].choice=nil
                    draft.parts[e].shots[i].takes=[]
                }
            }
            draft.schedulePending(rows,assets:true)
            let plan=try draft.standardPlan(draft.parts.indices,budget:6)
            print("standards",plan.map(\.name))
            for (e,i) in rows {
                let r=story.parts[e].shots[i],q=draft.parts[e].shots[i]
                let pair=draft.reviewBoundary(e,i)
                let plate=draft.art.first{$0.id==q.sharedSet}?.name ?? "-"
                let light=draft.lighting(e,i)?.rawValue ?? "-"
                let cuts=try await JoinScan.scan(r).map{$0.title}
                print(e+1,i+1,pair?.kind ?? "开场",q.tail,plate,light,cuts)
            }
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--repair-preview"]) {
            let story=try JSONDecoder().decode(Drama.self,from:FileHandle.standardInput.readDataToEndOfFile())
            let pending=story.work(story.parts.indices,repairing:true)
            print("pending",pending.count)
            for (e,i) in pending {
                var draft=story
                let r=story.parts[e].shots[i]
                guard r.needsRepair,let old=r.media,let report=old.inspection else{continue}
                guard let plan=try story.repairPlan(e,i,report:report,previous:old.qcRepair,steps:old.actualSteps,used:0,limit:3) else{continue}
                draft.parts[e].shots[i].queueRepair(plan)
                for stage in 0..<(plan.splitAt==nil ? 1:2) {
                    if stage==1 {
                        // Stand-in for a future reviewed clip. No project or media is written.
                        var fixture=old
                        fixture.signature=draft.fingerprint(e,i)
                        fixture.checkedJoin=draft.reviewKey(e,i)
                        fixture.inspection=Inspection(verdict:"pass",reason:"fixture",correction:"")
                        draft.parts[e].shots[i].repairStart=fixture
                        draft.parts[e].shots[i].qcRepair?.secondPart=true
                    }
                    let (view,j)=try draft.renderStage(e,i)
                    let shot=view.parts[e].shots[j]
                    let check=view.captureCheck(e,j)
                    try check.validate()
                    try view.checkIdentity(shot)
                    let project=try draft.previewPrompts(e,i)
                    print(e+1,i+1,stage+1,shot.frames,view.dispatch(e,j).title,check.fixes)
                    print(project.promptForVideo(0),project.promptForBoard(0) ?? "")
                }
            }
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--quality-only"]) {
            let story=try JSONDecoder().decode(Drama.self,from:FileHandle.standardInput.readDataToEndOfFile())
            print(QualityTotals(story.parts[...]).summary)
            for (e,part) in story.parts.enumerated() {
                for (i,shot) in part.shots.enumerated() {
                    var check=story.captureCheck(e,i)
                    try await check.checkBackgrounds(shot,automatic:story.smartDispatch)
                    print(e+1,i+1,check.summary.replacingOccurrences(of:"\n",with:" · "))
                    for take in shot.takes {
                        guard let report=take.inspection,let plan=QualityRepair(report,attempt:1,steps:take.actualSteps ?? 8) else{continue}
                        var copy=story
                        copy.parts[e].shots[i].queueRepair(plan)
                        let redo=copy.captureCheck(e,i)
                        print("replay",e+1,i+1,copy.shotRoute(e,i,review:true).label,"refs",redo.refs.map(\.name))
                        if e==1 && i==0 {print("capture",redo.guide,redo.prompt)}
                    }
                }
            }
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--plan-only"]) {
            let story=try JSONDecoder().decode(Drama.self,from:FileHandle.standardInput.readDataToEndOfFile())
            for (e,p) in story.parts.enumerated() {
                if let script=p.writing?.script,let issue=p.polishProblem(script){print("fallback",e+1,issue)}
                for (i,r) in p.shots.enumerated(){
                    if let warning=r.speechRisk{print("timing",e+1,i+1,warning)}
                    if let hint=r.screenCue(in:p.script){print("screen",e+1,i+1,hint)}
                }
            }
            let rows=story.work(story.parts.indices)
            let open=rows.filter{story.parts[$0.0].shots[$0.1].job==nil}
            print(story.title,story.parts.count,"episodes",story.parts.flatMap(\.shots).count,"shots",rows.count,"pending",open.count,"new")
            for on in [false,true] {
                var copy=story
                copy.automaticDispatch=on
                copy.schedulePending(rows,assets:true)
                let changed=zip(story.parts.flatMap(\.shots),copy.parts.flatMap(\.shots)).filter{$0.0 != $0.1}
                precondition(changed.allSatisfy{$0.0.job==nil && $0.0.takes.isEmpty})
                let draws=open.filter{copy.dispatch($0.0,$0.1).draw != nil}.count
                let tails=open.filter{copy.parts[$0.0].shots[$0.1].tail}.count
                let total=open.reduce(0){$0+copy.parts[$1.0].shots[$1.1].shootSeconds}
                let missing=copy.missingCast(rows)
                let standard=try copy.standardPlan(copy.parts.indices,budget:60)
                print("missing cast",missing.count,"planned new standards",standard.filter{$0.pendingImage==nil}.count)
                print("auto",on,"draws",draws,"tails",tails,"seconds",total,"changed",changed.count,copy.routeSummary(rows))
                for review in [true,false] {print("review",review,copy.samplingSummary(open,review:review))}
                if on {
                    for (e,i) in open {print(e+1,i+1,copy.dispatch(e,i).detail)}
                }
            }
            for review in [true,false] {
                var groups=[String:Int]()
                for e in story.parts.indices {
                    for i in story.parts[e].shots.indices {
                        let plan=story.shotRoute(e,i,review:review)
                        groups[plan.label,default:0]+=1
                    }
                }
                print("review",review,groups)
            }
            return
        }
        let cloud=try JSONDecoder().decode(CloudReading.self,from:Data(#"{"disk":{"total":100,"used":92,"free":6},"gpu":{"name":"RTX 4090","load":0,"memory":{"total":100,"free":25},"temperature":61}}"#.utf8))
        precondition(cloud.disk?.fraction==0.92 && cloud.gpu?.memory?.fraction==0.75 && cloud.gpu?.load==0)
        let gateway=try CloudReading.gateway(["devices":[["vram_total":200,"vram_free":170]]])
        precondition(gateway.gpu?.memory?.occupied==30 && gateway.gpu?.load==nil && gateway.disk==nil)
        precondition((try? CloudReading.gateway(["devices":[["vram_total":1,"vram_free":2]]]))==nil)
        print("PASS resource display metrics and partial gateway")
        let sampleStart=Date()
        var meter=SamplingProgress(receipt:"current")
        func tick(_ id:String,_ value:Int)->Data {
            try! json(["type":"progress","data":["node":"13","prompt_id":id,"value":value,"max":20] as Obj])
        }
        precondition(!meter.consume(tick("other",1),now:sampleStart))
        precondition(meter.consume(tick("current",1),now:sampleStart))
        precondition(meter.consume(tick("current",2),now:sampleStart.addingTimeInterval(60)))
        precondition(meter.percent==10 && meter.remaining(sampleStart.addingTimeInterval(65))==1075)
        precondition(!meter.consume(tick("current",21),now:sampleStart))
        var single=Project(address:"localhost",shots:["test"],width:1280,mode:"参考图视频")
        single.receipt="old"
        precondition(ShotGauge(single,sample:meter)?.percent==5)
        single.receipt="current"
        precondition(ShotGauge(single,sample:meter)?.percent==13)
        precondition(meter.consume(tick("current",20),now:sampleStart.addingTimeInterval(1200)))
        precondition(ShotGauge(single,sample:meter)?.percent==94)
        single.status="正在下载视频"
        precondition(ShotGauge(single,sample:meter)?.percent==97)
        single.cursor=1
        precondition(ShotGauge(single,sample:nil)?.percent==99)
        single.completed=true
        precondition(ShotGauge(single,sample:nil)?.percent==100)
        print("PASS single shot progress, receipt isolation and completion")
        do {
            var a=Reel(scene:"练武场"),b=Reel(scene:"接镜"),c=Reel(scene:"首帧")
            var t=Take(url:URL(fileURLWithPath:"/tmp/test.mp4"),signature:"")
            t.inspection=Inspection(verdict:"fail",reason:"铜铃多了一枚",correction:"仅一枚铜铃")
            a.takes=[t];a.choice=t.id;a.status="暂缓质检 · 已达重做上限"
            b.status="等待接镜 · 第 1 集第 1 镜通过后续拍"
            c.status="暂缓质检 · 首帧未通过 · 缺人"
            var chapter=Chapter();chapter.shots=[a,b,c,Reel()]
            let drama=Drama(parts:[chapter])
            let items=ShotConcern.collect(drama)
            precondition(items.map(\.id)==[a.id,c.id,b.id] && items[0].reason.contains("铜铃多了一枚") && items[0].action.contains("仅一枚"))
            precondition(ShotConcern.collect(drama,ids:[b.id]).count==1 && ShotConcern.summary(items).contains("等待前置 1"))
            print("PASS shot failures retain inspection reason, action, batch scope and dependencies")
        }
        do {
            try testIdleReceipt()
            try testShotRemedies()
            try testFlowEditions()
        }
        var shotRun=ShotBatch(title:"测试",lengths:[10,15,10])
        shotRun.finish(true,elapsed:600)
        shotRun.index=1;shotRun.finish(false,elapsed:50)
        shotRun.index=2;shotRun.finish(true,elapsed:800)
        precondition(shotRun.fraction==66 && shotRun.failed==1 && ShotBatch.median(shotRun.samples)==70)
        print("PASS batch counts, failed shots, sampling events, ETA and receipt isolation")
        let networkSample=TrafficSample(device:"en1",time:10,rx:1000,tx:10)
        let next=TrafficSample(device:"en1",time:12,rx:5000,tx:210)
        precondition(next.rate(since:networkSample)?.down==2000 && next.rate(since:networkSample)?.up==100)
        precondition(networkSample.rate(since:next)==nil && next.rate(since:nil)==nil)
        precondition(TrafficSample(device:"en0",time:12,rx:5000,tx:210).rate(since:networkSample)==nil)
        precondition(TrafficSample(device:"en1",time:13,rx:5,tx:210).rate(since:networkSample)==nil)
        precondition(TrafficSample(device:"en1",time:50,rx:5000,tx:210).rate(since:networkSample)==nil)
        var project=Drama()
        precondition(project.imageQuality == .one && project.portraitQuality == .two)
        for kind in ["角色","造型","场景","道具"] {
            let f=project.quality(for:kind).format(kind)
            precondition(min(f.width,f.height)==(["角色","造型"].contains(kind) ? 2048:1024))
        }
        project.portraitQuality = .one
        for q in AssetQuality.allCases {
            project.imageQuality=q
            let restored=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(project))
            precondition(restored.imageQuality==q && restored.portraitQuality == .one && restored.width==1280)
            for kind in ["角色","造型","场景","道具"] {
                let f=q.format(kind)
                precondition(min(f.width,f.height)==q.shortSide)
                let graph=f.graph("example",seed:1)
                for key in ["5","9"] {
                    let inputs=(graph[key] as! Obj)["inputs"] as! Obj
                    precondition(inputs["width"] as? Int==f.width && inputs["height"] as? Int==f.height)
                }
            }
        }
        print("PASS traffic rates, reset, interfaces, asset sizes independent of video and persisted")
        let storageID=UUID()
        let owned:Obj=["type":"output","subfolder":"Zhijia/Verified","filename":"clip_"+storageID.compactID+"_00001_.mp4"]
        precondition(Tunnel.owned(owned,token:storageID) != nil && Tunnel.owned(owned,token:UUID())==nil)
        var wrong=owned;wrong["subfolder"]="other"
        precondition(Tunnel.owned(wrong,token:storageID)==nil)
        print("PASS storage ownership checks")
        if CommandLine.arguments.count==4 && CommandLine.arguments[1]=="--profile-test" {
            try await profileTest(CommandLine.arguments[2],CommandLine.arguments[3])
            return
        }
        defer {try? FileManager.default.removeItem(at:Project.library)}
        try await testWorkspace()
        for v in ["http://example.org","https://a:b@host","https://a/path?token=bad","http://localhost.example.org","file:///tmp/foo","https://x#token"] {
            precondition((try? Client.endpoint(v))==nil)
        }
        let publicData=Data([0,0,0,11]+Array("ssh-ed25519".utf8)+[0,0,0,32]+[UInt8](repeating:1,count:32))
        let publicLine="ssh-ed25519 "+publicData.base64EncodedString()
        let host=try PinnedHost("ssh -p 23 root@example.org",publicLine+" test")
        precondition(host.host=="example.org" && host.publicKey==publicLine)
        for invalid in ["ssh -p 0 root@example.org","ssh -p 22 root@a;b","ssh -p 22 root@example.org -v","ssh -p 22 root@-o"] {
            precondition((try? PinnedHost(invalid,publicLine))==nil)
        }
        precondition((try? PinnedHost("ssh -p 22 root@example.org","ssh-ed25519 invalid"))==nil)
        // The remaining suite needs the mock server started by smoke.mjs (node), which passes its URL as the first argument.
        guard CommandLine.arguments.count>1 else{
            print("SKIP mock-server suite: run through test.sh (node smoke.mjs) to supply the mock server URL")
            try? FileManager.default.removeItem(at:Project.library) // exit() skips the defer above
            exit(2)
        }
        let addr=CommandLine.arguments[1],c=try Client(addr,"mock")
        do {_=try await c.get("redirect");fatalError("redirect accepted")}catch{}
        let cat=try await c.catalog(Catalog.h3)
        if ProcessInfo.processInfo.environment["ZJ_DISPATCH_TEST"]=="1" {
            try await testDialogueRecovery(c)
            try await testDispatch(c,cat)
            return
        }
        try EvoLab.tests()
        precondition(Set(cat.nodes.keys)==Catalog.h3)
        let m=try cat.selected()
        precondition(m.steps==8 && cat.shared)
        for raw:Any in [4,"4",["1",0]] {
            let bad:Obj=["x":["class_type":"KSampler","inputs":["steps":raw]] as Obj]
            precondition((try? SamplingPolicy.validate(bad))==nil)
        }
        precondition(SamplingPolicy.fourStepModel(Catalog.ref4) && !SamplingPolicy.fourStepModel(Catalog.ref8))
        var legacy=Project(address:"local",shots:["test"],width:1280,mode:"文生图")
        legacy.png=true;legacy.stillFormat = .cast2
        legacy.api=try json(["9":["class_type":"Flux2Scheduler","inputs":["steps":4]] as Obj])
        legacy.receipt="old";let originalAPI=legacy.api
        try legacy.prepareSampling()
        precondition(legacy.api==originalAPI)
        legacy.receipt=nil;try legacy.prepareSampling()
        let upgraded=try obj(legacy.api!)
        precondition(PromptDelivery.fields(upgraded,"9")?["steps"] as? Int==8)
        print("PASS sampling minimum, preserved receipt, legacy still and four-step model rejection")
        let graph=m.graph("a boat",864,image:nil,seed:5)
        try cat.validate(graph)
        precondition(graph["7"]==nil)
        precondition((try? Catalog(nodes:[:]).validate(graph))==nil)
        precondition((try? cat.validate(["nodes":[]]))==nil)
        let s=Studio()
        precondition(s.width==1280 && s.seconds==60 && s.count==12)
        s.client=c;s.catalog=cat;s.ready=true
        if ProcessInfo.processInfo.environment["ZJ_VIEW_ONLY"]=="1" {try await testGuideStudio(c,cat);return}
        if ProcessInfo.processInfo.environment["ZJ_PICTURE_ONLY"]=="1" {
            s.key="mock";s.testWriter=c;s.selectWriter("deepseek-flash")
            try await testPictures(s,c)
            return
        }
        if ProcessInfo.processInfo.environment["ZJ_REPAIR_ONLY"]=="1" {
            s.key="mock";s.testWriter=c;s.selectWriter("deepseek-flash")
            try await testQualityLoop(s)
            return
        }
        try testShotRouting(s,cat)
        try testQualityPolicy()
        try testEditablePrompts()
        try await testCloudMirror(try Client(addr+"/mirror","mock"))
        let augmented=try await s.customCatalog(["1":["class_type":"FixtureOnly"]],cat,c)
        precondition(augmented.nodes["FixtureOnly"] != nil && cat.nodes["FixtureOnly"]==nil)
        let input=Project(address:addr,shots:["boat in mist","approach shore"],width:1280,mode:"文生视频")
        try await s.execute(input)
        guard let p=Project.read().first,p.completed,p.cursor==2 else {fatalError("completion")}
        if ProcessInfo.processInfo.environment["ZJ_POST_ONLY"]=="1"{try await testPublishing(c,p.finalURL);return}
        if ProcessInfo.processInfo.environment["ZJ_LONG_ONLY"]=="1"{try await testLongTakes(c,cat,p);return}
        if ProcessInfo.processInfo.environment["ZJ_SERIES_ONLY"]=="1"{try await testDirector(c,cat,p);return}
        let video=AVURLAsset(url:p.finalURL)
        let duration=try await video.load(.duration)
        let tracks=try await video.loadTracks(withMediaType:.video)
        let size=try await tracks[0].load(.naturalSize)
        let audio=try await video.loadTracks(withMediaType:.audio)
        precondition(abs(duration.seconds-10)<0.05 && size.width==1280 && size.height==720 && audio.count==1)
        var resumed=Project(address:addr,shots:["recovered"],width:864,mode:"文生视频")
        resumed.receipt=UUID().uuidString
        try resumed.save()
        let restored=Project.read().first{$0.id==resumed.id}!
        try await s.execute(restored)
        let stats=try await c.get("counts")
        precondition(stats["posts"] as? Int==2 && stats["downloads"] as? Int==3 && stats["leaks"] as? Int==0)
        for (image,ref) in [(nil as String?,false),("test.png",false),("test.png",true)] {
            let g=m.graph("portrait",720,image:image,seed:5,ref:ref)
            let params=(g["8"] as! Obj)["inputs"] as! Obj
            precondition(params["width"] as? Int==736 && params["height"] as? Int==1280)
        }
        let vertical=Project(address:addr,shots:["portrait"],width:720,mode:"文生视频")
        try await s.execute(vertical)
        let saved=Project.read().first{$0.id==vertical.id}!
        let asset=AVURLAsset(url:saved.finalURL)
        let track=try await asset.loadTracks(withMediaType:.video).first!
        let frame=try await track.load(.naturalSize)
        let sound=try await asset.loadTracks(withMediaType:.audio)
        precondition(saved.completed && saved.width==720 && frame==CGSize(width:720,height:1280) && sound.count==1)
        print("PASS portrait",frame,saved.formatLabel)
        for (value,n) in [("0",0),("1",1),("5",1),("37",8),("120",24),("240",48),("241",49),("599",120),("600",120),("601",0),("bad",0)] {
            s.secondsText=value;precondition(s.count==n)
        }
        var progress=[Int]()
        let longShots=try await c.plan("long-film",120,"mock",seconds:600){_,end in progress.append(end)}
        precondition(progress==[20,40,60,80,100,120] && longShots.count==120 && longShots.last=="shot 120")
        let partial=try await c.plan("short-tail",21,"mock",seconds:101)
        precondition(partial.count==21 && partial.last=="shot 21")
        s.secondsText="600";s.shots=longShots;s.mode="文生视频"
        try await s.prepare()
        precondition(s.pending?.totalSeconds==600 && s.pending?.shots.count==120)
        print("PASS 720p landscape default, 60 s / 12 shots, 600 s / 120 shots, 601 rejected, batched planning")
        let trimmed=p.folder.appendingPathComponent("trimmed.mp4")
        try await Film.assemble([p.clip(0),p.clip(1)],width:864,seconds:7,destination:trimmed)
        let span=try await AVURLAsset(url:trimmed).load(.duration).seconds
        precondition(abs(span-7)<0.05)
        let still=p.folder.appendingPathComponent("test.json")
        try json(["1":["class_type":"SaveImage","inputs":Obj()]] as Obj).write(to:still)
        s.mode="API 工作流";s.custom=still
        try await s.prepare()
        let photo=s.pending!
        precondition(photo.png==true)
        try await s.execute(photo)
        let apiSaved=Project.read().first{$0.id==photo.id}!
        precondition(apiSaved.workflowCalls?.first?.name=="API · test.json")
        precondition(p.workflowCalls?.count==2 && p.workflowCalls?.first?.models==[m.base])
        precondition(p.workflowCalls?.first?.adapters==[m.turbo].compactMap{$0})
        precondition(restored.workflowCalls==nil && restored.currentCall==nil)
        let bytes=try Data(contentsOf:photo.finalURL)
        precondition(bytes.starts(with:[137,80,78,71]))
        print("PASS duration input, trimmed",span,"seconds, PNG workflow",bytes.count)
        let writers=try await c.writerModels()
        precondition(writers.map(\.kind)==[.vision,.text,.unknown])
        let selector=Studio()
        selector.writerList=writers
        selector.model="old-model"
        precondition(selector.unavailableWriter)
        do {try selector.checkWriter();fatalError("accepted absent model")}catch{}
        selector.selectWriter("deepseek-v4-pro")
        try selector.checkWriter()
        precondition(selector.selectedWriter?.kind == .text)
        selector.key="mock-new-key"
        precondition(selector.writerList==nil && selector.writerUpdated==nil)
        let firstWriter=try selector.unifiedWriter()
        selector.selectWriter("deepseek-flash")
        let nextWriter=try selector.unifiedWriter()
        precondition(firstWriter.model=="deepseek-v4-pro" && nextWriter.model=="deepseek-flash")
        print("PASS unified writer selection and stable request snapshot")
        let changes=try WriterModel.parse(json(["data":[["id":"deepseek-flash","input_modalities":["text"]] as Obj]]))
        precondition(changes.first?.kind == .text)
        let empty=try? WriterModel.parse(json(["data":[]]))
        precondition(empty==nil)
        print("PASS model discovery, modality precedence, unavailable selection, key reset, empty list")
        let painting=try await c.rewrite("castle",model:"mock",picture:true,context:"1:1")
        let movie=try await c.rewrite("train",model:"mock",picture:false,context:"60s")
        precondition(painting=="soft light on a castle" && movie=="camera follows the train")
        let rejected=try? await c.rewrite("unchanged",model:"mock",picture:true,context:"1:1")
        precondition(rejected==nil)
        let stillStudio=Studio()
        stillStudio.client=c;stillStudio.catalog=cat;stillStudio.ready=true;stillStudio.mode="文生图"
        stillStudio.stillFormat = .square
        let draft=stillStudio.draft
        stillStudio.stillPrompt="castle"
        let approved=WritingPreview(target:.drawing,model:"mock",original:"castle",result:painting)
        stillStudio.accept(approved)
        precondition(stillStudio.draft==draft && stillStudio.stillPrompt==painting)
        try await stillStudio.prepare()
        guard let project=stillStudio.pending,project.png==true,project.picture==nil,
              project.shots==[painting+"\n"+ScreenLanguage.rule],project.stillFormat == .square else{fatalError("text to image")}
        try await stillStudio.execute(project)
        let finished=Project.read().first{$0.id==project.id}!
        precondition(finished.completed && finished.stillFormat == .square && finished.finalURL.pathExtension=="png")
        if let data=try? Data(contentsOf:URL(fileURLWithPath:"dist/rainrun/models.json")) {
            let liveCatalog=Catalog(nodes:try obj(data))
            for format in StillFormat.allCases {try liveCatalog.validate(format.graph("check",seed:8))}
            print("PASS cached cloud node schemas for all image sizes")
        }
        print("PASS drawing and film writer, unchanged rejection, separate drafts, Qwen PNG download and restore")
        let imitation=Studio()
        imitation.client=c;imitation.catalog=cat;imitation.ready=true;imitation.testWriter=c
        imitation.mode="视频模仿";imitation.key="mock";imitation.secondsText="7"
        imitation.referenceMovie=p.finalURL
        imitation.selectWriter("deepseek-v4-pro")
        do {try await imitation.analyzeMovie(auto:false);fatalError("accepted text-only writer")}catch{}
        imitation.selectWriter("deepseek-flash")
        let mute=try await ReferenceMedia.extract(p.clip(0),audio:false)
        precondition(!mute.frames.isEmpty && mute.audio.isEmpty)
        let chunks=ReferenceMedia.chunks(Data(repeating:1,count:90*32000+2))
        precondition(chunks.map(\.count)==[90*32000+44,46])
        try await imitation.analyzeMovie(auto:true)
        let mimicMovie=Project.read().first{$0.imitation}!
        let steps=mimicMovie.workflowCalls!
        precondition(steps.map(\.shot)==[1,1,2,2])
        precondition(steps[0].models==["qwen_image_2.1_bf16.safetensors"] && steps[0].samplingSteps==25 && steps[1].models==[m.base])
        precondition(steps[0].name.contains("分镜绘图") && steps[1].name.contains("首帧视频"))
        var sample=mimicMovie
        sample.completed=false;sample.cursor=0;sample.receipt="test";sample.workflowCalls=[steps[0]]
        precondition(sample.currentCall==steps[0])
        sample.boardReady=true;sample.receipt=nil
        precondition(sample.currentCall==nil && sample.workflowLine.contains("H3"))
        sample.workflowCalls?.append(steps[1]);sample.receipt="new"
        precondition(sample.currentCall==steps[1])
        print("PASS workflow name, API filename, H3 / LoRA, Qwen handoff and saved calls")
        let seconds=try await AVURLAsset(url:mimicMovie.finalURL).load(.duration).seconds
        precondition(mimicMovie.completed && abs(seconds-7)<0.05 && mimicMovie.adaptation=="小船靠岸")
        for i in 0...1 {precondition(FileManager.default.fileExists(atPath:mimicMovie.board(i).path))}
        var waiting=Project(address:addr,shots:["shot 1"],width:1280,mode:"视频模仿")
        waiting.receipt=UUID().uuidString
        try waiting.save()
        try await imitation.execute(Project.read().first{$0.id==waiting.id}!)
        let counts=try await c.get("imitation-counts")
        for (key,value) in ["boards":2,"uploads":1,"videoFrames":3,"vision":1,"asr":1] {
            precondition(counts[key] as? Int==value,"imitation "+key)
        }
        precondition(mimicMovie.shots.first=="harbor 1\npan right")
        try await checkGallery(p,finished,mimicMovie,m)
        try await checkPreviewWindows(video:p.finalURL,photo:finished.finalURL,project:p)
        try await checkEdits(c,p,finished)
        try await cloudTests(c,host)
        if ProcessInfo.processInfo.environment["ZJ_RECOVERY_TEST"] != "1" {try await testPublishing(c,p.finalURL)}
        try await testShotChanges(c,cat,p,mimicMovie)
        try await testDirector(c,cat,p)
        try await testGuideStudio(c,cat)
        try await testDispatch(c,cat)
        print("PASS local movie extraction, ASR, vision, Qwen → H3, 7s assembly, image receipt resume")
        print("PASS: endpoint checks, missing nodes, graph validation, missing receipt, no resubmit on restore, two shots, \(duration.seconds)s, \(size), audio=\(audio.count)")
    }
}

@MainActor private func testCastRepair()throws {
    var a=ArtItem(name:"六名女武师",detail:"女性武师六人，各有不同面孔")
    var story=Drama()
    let tmp=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:tmp)}
    func result(_ hash:String)->PictureReview {
        PictureReview(id:a.id,file:tmp,digest:hash,context:a.reviewLine,anchors:[],model:"mock",
                      result:PictureResult(verdict:"fail",reason:"人数不符",issues:["layout"],identityScore:nil))
    }
    story.checks=[result("1"),result("1")]
    precondition(story.splitCount(a)==nil)
    story.checks=[result("1"),result("2")]
    precondition(story.splitCount(a)==6 && a.subgroup(0,total:6).name=="三名女武师" && a.subgroup(1,total:6).detail.contains("三人"))
    a.locked=true;precondition(story.splitCount(a)==nil);a.locked=false
    a.pendingImage=UUID();precondition(story.splitCount(a)==nil);a.pendingImage=nil
    a.drawingPrompt="manual";precondition(story.splitCount(a)==nil);a.drawingPrompt=nil
    a.groupJobs=[UUID()]
    let again=try JSONDecoder().decode(ArtItem.self,from:JSONEncoder().encode(a))
    precondition(again==a && ArtItem(name:"一群旅客").castCount==nil)
    let files=[tmp.appendingPathComponent("l.png"),tmp.appendingPathComponent("r.png")]
    for (i,url) in files.enumerated(){
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:8,pixelsHigh:12,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        for x in 0..<8 {for y in 0..<12 {let b=bitmap.bitmapData!.advanced(by:y*bitmap.bytesPerRow+4*x); b[0]=i==0 ? 255:0;b[1]=0;b[2]=i==0 ? 0:255;b[3]=255}}
        try bitmap.representation(using:.png,properties:[:])!.write(to:url)
    }
    let out=tmp.appendingPathComponent("joined.png")
    try CastSheet.join(files,to:out)
    let img=NSBitmapImageRep(data:try Data(contentsOf:out))!
    precondition(img.pixelsWide==16 && img.pixelsHigh==12 && img.colorAt(x:1,y:1)!.redComponent>0.9 && img.colorAt(x:12,y:1)!.blueComponent>0.9)
    print("PASS counted group, safeguards, split receipts and lossless side-by-side layout")
}

private func testIdleReceipt()throws {
    var p=Project(address:"localhost",shots:["test"],width:1280,mode:"参考图视频")
    p.cloudID="mine";p.receipt=UUID().uuidString
    let data=try JSONEncoder().encode(p)
    let current=try IdleReceipt.pending(data,bound:"mine")
    precondition(current?.receipt==p.receipt)
    var record=try JSONSerialization.jsonObject(with:data) as! [String:Any]
    record["shots"]=false
    func read(_ bound:String)throws->Project? {
        try IdleReceipt.pending(JSONSerialization.data(withJSONObject:record),bound:bound)
    }
    let other=try read("other")
    precondition(other==nil)
    do {_=try read("mine");preconditionFailure()}catch is DecodingError {}
    record["confirmedFailure"]=p.receipt
    let failed=try read("mine")
    precondition(failed==nil)
    record["confirmedFailure"]=nil;record["completed"]=true
    let done=try read("mine")
    precondition(done==nil)
    record["completed"]=false;record["receipt"]=nil
    let empty=try read("mine")
    precondition(empty==nil)
    record["completed"]=nil
    do {_=try read("mine");preconditionFailure()}catch is DecodingError {}
    let path=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer{try? FileManager.default.removeItem(at:path)}
    func replace()throws {
        try Data([1]).write(to:path,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:path.path)
    }
    try replace()
    let initial=GuardBinary(path)
    precondition(initial != nil && initial==GuardBinary(path))
    try replace()
    precondition(GuardBinary(path) != nil && initial != GuardBinary(path))
    print("PASS idle receipt isolation and monitor upgrade detection")
}

private func testShotRemedies()throws {
    let cast=ArtItem(name:"六位女武师"),otherGroup=ArtItem(name:"六名女武师"),wrong=ArtItem(name:"五名女武师")
    let cue=Reel(prompt:"@[六位女武师] stand on stage.",refs:[cast.id])
    let show=Drama(parts:[Chapter(shots:[cue])],art:[cast,otherGroup,wrong])
    func armed(_ still:String)->QualityRepair {
        var reply=Inspection(verdict:"fail",reason:"灰衣常服与黑甲人物重复",correction:"",issues:["cast"])
        reply.remedy=ShotRemedy(tactic:"identity",still:still,motion:"")
        return QualityRepair(show.namedRepair(reply,0,0),attempt:1,steps:nil,board:true)!
    }
    let staged=armed("六名女武师各有不同面孔，左右各三位")
    precondition(staged.remedy?.still=="六位女武师各有不同面孔，左右各三位")
    try show.validateRemedy(staged,0,0)
    for bad in ["@[六名女武师]","另有六名女武师","十六名女武师","五名女武师","六名女武师·靛青练功服"] {
        do{try show.validateRemedy(armed(bad),0,0);fatalError("unsafe group alias")}catch is Issue{}
    }
    print("PASS group classifier in repair prose only, counts, second group, outfit and explicit asset remain protected")
    var report=Inspection(verdict:"fail",reason:"鸡腿多出一只",correction:"青瓷碗旁一只鸡腿",issues:["prop"])
    let answer:Obj=["tactic":"patch","region":[540,460,640,570],"still":"碗右侧仅一只鸡腿","motion":"沈绫随后入画"]
    report.remedy=ShotRemedy.read(answer,report:report,board:true)
    precondition(report.remedy?.region != nil && ShotRemedy.read(answer,report:report,board:false)==nil)
    precondition(!ShotPatch.valid([0,0,999,999]) && !ShotPatch.valid([-2,2,80,80]))
    let first=QualityRepair(report,attempt:1,steps:nil,board:true)!
    let still=first.guidance(Reel(),cast:[],props:["鸡腿"],still:true)
    precondition(still.contains("碗右侧仅一只鸡腿") && !still.contains("随后入画"))
    precondition(first.stopReason(after:first) != nil)
    report.remedy=ShotRemedy(tactic:"ownership",still:"碗边一只鸡腿，桌面空净",motion:"")
    let next=QualityRepair(report,attempt:2,steps:nil,board:true)!
    precondition(next.stopReason(after:first)==nil)
    var p=Project(address:"local",shots:["桌边"],width:1280,mode:"参考图视频")
    var dispatch=ShotDispatch(mode:"参考图视频",reason:"测试",draw:.opening,anchorPrior:false,target:nil)
    dispatch.text="桌边";dispatch.inputs=["角色"]
    dispatch.patch=ShotPatch(source:UUID(),hash:"fixture",box:[540,460,640,570])
    p.dispatchInfo=dispatch
    var graph=p.boardGraph(["cast.png","old.png"])
    precondition(PromptDelivery.read(graph,video:false)?.pictures==["cast.png","old.png"])
    precondition(PromptDelivery.fields(graph,"9")?["steps"] as? Int==8)
    for stage in [ShotDispatch.Draw.middle,.ending] {
        var v=ShotDispatch(mode:"参考图视频",reason:"局部",draw:stage,anchorPrior:false,target:nil)
        v.guideIndex=60
        v.layout=StillLayout(frame:60,composition:"远景",people:[],objects:[],priority:[])
        v.stillEdition=2
        precondition(!v.canPatch)
        v.stillEdition=3
        precondition(v.canPatch)
        if stage == .middle {v.guideIndex=61;precondition(!v.canPatch)}
    }
    graph["136"]=nil
    precondition(PromptDelivery.read(graph,video:false)?.pictures != ["cast.png","old.png"])
    var r=Reel()
    var take=Take(url:URL(fileURLWithPath:"/tmp/mock"),signature:"test")
    take.inspection=Inspection(verdict:"pass",reason:"正确",correction:"")
    take.qcRepair=next;r.takes=[take];r.choice=take.id
    var other=Reel();other.status="等待接镜"
    var chapter=Chapter();chapter.shots=[r,other]
    let stats=RepairNumbers(Drama(parts:[chapter]),jobs:[])
    precondition(stats.closed==1 && stats.success==1 && stats.first==0 && stats.waiting==1)
    print("PASS scoped visual remedy, retry strategy, isolated mask, 8 steps, receipt ordering and repair attribution")
}


private func testGuideGates()throws {
    let board=ArtItem(kind:"道具",name:"场记板",detail:"【基准状态】合上，斜纹拍杆")
    let startCard=ShotLink(entry:"场记板两片合拢，演员向后退",transition:"cut",place:"片场",light:"白天",hook:"")
    var clap=Reel(prompt:"An open @[场记板] at camera left.\n[0%] The slate snaps shut and slides off left.",refs:[board.id],link:startCard)
    let guide=Drama(parts:[Chapter(shots:[clap])],art:[board]).captureCheck(0,0).guide
    precondition(guide.contains("场记板拍杆张开，演员向后退") && !guide.contains("【基准状态】合上") && guide.contains("斜纹拍杆"))
    clap.link?.transition="match"
    precondition(clap.openingClap([board])==nil && clap.captureEntry(nil)==startCard.entry)
    clap.link=startCard
    clap.assetDetails=[board.id:"合上"]
    precondition(clap.openingClap([board])==nil)
    clap.assetDetails=nil
    clap.prompt="A closed @[场记板].\n[0%] It stays closed. [50%] An open @[场记板] is shown."
    precondition(clap.openingClap([board])==nil)
    let phone=ArtItem(kind:"道具",name:"手机")
    let panel=ArtItem(kind:"道具",name:"平板电脑")
    let devices=Drama(art:[phone,panel])
    let story="At a table. [0%] Payment chime. [80%] Inside the small upright phone alone a replay thumbnail, floating heart icons and one pinned comment bubble appear. The large monitor keeps the landscape."
    var mobile=Reel(prompt:story,end:264,refs:[phone.id])
    let scoped=devices.displayInstructions(mobile).joined()
    precondition(scoped.contains("8.79s–11.00s") && scoped.contains("Screen bounds by interval.") && !scoped.contains(DeviceUI.notice.layout))
    let bound=H3Writing.insetReactions(story)
    precondition(bound.contains("within a masked column") && bound.contains("monitor keeps the landscape"))
    precondition(H3Writing.insetReactions("手机屏内上浮的爱心。").contains("内边缘"))
    let ambient="Inside the phone, replay. Outside there are floating heart icons."
    precondition(H3Writing.insetReactions(ambient)==ambient)
    var screenTest=Project(address:"test",shots:[story],width:1280,mode:"首帧视频")
    screenTest.visualGuide=scoped
    precondition(screenTest.h3Text(0,H3Writing()).contains("within a masked column"))
    screenTest.visualGuide=DeviceUI.notice.layout
    precondition(screenTest.h3Text(0,H3Writing()).contains("floating heart icons"))
    mobile.refs.append(panel.id)
    precondition(!devices.displayInstructions(mobile).joined().contains("Screen bounds by interval."))
    mobile.refs=[phone.id]
    mobile.screenChoice(phone.id,DeviceCue(mode:.off))
    precondition(devices.displayInstructions(mobile).joined().contains(DeviceUI.off.layout))
    let actor=ArtItem(kind:"角色",name:"阿白",detail:"高束发")
    let look=ArtItem(kind:"造型",name:"阿白·青白短打",detail:"青白短打",image:URL(fileURLWithPath:"/tmp/look.png"))
    var costumed=Reel(prompt:"@[阿白] in blue-white training clothes. [0%] 站立",refs:[actor.id,look.id])
    costumed.firstFrame=URL(fileURLWithPath:"/tmp/guide.png")
    let instant=try GuideInstant(costumed,.opening,index:nil)
    precondition(instant.review(.opening,shot:costumed,assets:[actor,look]).contains("青白短打"))
    costumed.assetDetails=[actor.id:"穿礼服"]
    precondition(!instant.review(.opening,shot:costumed,assets:[actor,look]).contains("青白短打"))
    let change="Printed surface of a poster. [0.00s–4.54s] Pull back to a full house. [4.54s–7.17s] Hold. [7.17s–7.79s] Focus shifts from the flat poster to the stage."
    let timing=H3Writing.printToStage(change)
    precondition(timing?.contains("Only at 7.17s")==true && timing?.contains("occupied")==true)
    precondition(H3Writing.printToStage(change.replacingOccurrences(of:"Hold.",with:"She steps to center."))==nil)
    precondition(H3Writing.printToStage("Printed surface of a poster. [0.00s–4.54s] Hold.")==nil)
    let group=ArtItem(kind:"角色",name:"六位女武师",detail:"三人一侧")
    var spec=H3Writing(roles:["prior","角色"],names:["",group.name])
    spec.bindCostumes(CaptureCheck(guide:"",prompt:"",refs:[group],fixes:[],risks:[],blockers:[]))
    precondition(spec.ensembleSlots==nil)
    var previous=spec
    previous.ensembleSlots=[2]
    let replay=try JSONDecoder().decode(H3Writing.self,from:JSONEncoder().encode(previous))
    precondition(replay.ensembleSlots==[2])
    let crossed=StillLayout(frame:0,composition:"正面三人",people:[
        .init(name:"甲",zone:"左",pose:"面向画面右",hands:"右手食指触碰手机，另一只手空手自然垂下",outfit:"马甲"),
        .init(name:"乙",zone:"中",pose:"面向镜头",hands:"空手",outfit:"短打")],
        objects:[.init(name:"手机",count:1,location:"乙身前木台")],priority:[])
    var spatial=QwenFocus(crossed,style:"动画")
    spatial.separatePlanes(crossed)
    precondition(spatial.cues.joined().contains("右手食指") && spatial.avoid.joined().contains("甲左手触碰手机"))
    let shot=Reel(prompt:"在原地。\n[0%] 甲举手。[50%] 甲落手。",end:120)
    let start=try GuideInstant(shot,.opening,index:nil)
    let middle=try GuideInstant(shot,.middle,index:64)
    precondition(start.index==0 && !start.moment.contains("落手") && middle.moment.contains("落手"))
    precondition((try? GuideInstant(shot,.middle,index:120))==nil)
    let opening=StillLayout(frame:0,composition:"固定全景",people:[
        .init(name:"甲",zone:"左",pose:"站立",hands:"空手",outfit:"高束马尾系发带")],
        objects:[.init(name:"场记板",count:1,location:"画边")],priority:[])
    var pick=QwenFocus(opening,style:"动画")
    pick.preserveDetails(opening,moment:"holder outside the crop",hair:["甲":"高马尾扎朱红发带"])
    precondition(pick.avoid.joined().contains("握板") && pick.avoid.joined().contains("发箍"))
    var other=QwenFocus(opening,style:"动画")
    other.preserveDetails(opening,moment:"holder outside the crop, hand visible, headband",hair:["甲":"高马尾扎朱红发带"])
    precondition(!other.avoid.joined().contains("握板") && !other.avoid.joined().contains("发箍"))

    var job=Project(address:"test",shots:["同一镜"],width:1280,mode:"参考图视频")
    job.stillQwen=QwenStill();job.flowProject=UUID();job.directorKey="same-shot"
    job.dispatchInfo=ShotDispatch(mode:job.mode,reason:"测试",draw:.opening,anchorPrior:false,target:nil,text:"特写",inputs:[],stillEdition:3,layout:opening)
    var source=job;source.id=UUID()
    var new=job;new.id=UUID()
    let fm=FileManager.default
    try fm.createDirectory(at:source.folder,withIntermediateDirectories:true)
    defer {for folder in [source.folder,new.folder] {try? fm.removeItem(at:folder)}}
    let data=Data("approved-frame".utf8)
    try data.write(to:source.board(0))
    source.imageSeals=[source.board(0).path:PictureReview.hashBytes(data)]
    var delivery=PromptDelivery(kind:QwenStill.node,text:"特写",pictures:[],negative:QwenStill.defects)
    delivery.state = .history
    source.recordWorkflow(source.boardGraph([]),delivery:delivery)
    let proof=ShotAudit(job:source.id,stage:"首帧",round:0,method:"初次",passed:true,defects:[],reason:"",change:"")
    let failure=ShotAudit(job:UUID(),stage:"首帧",round:0,method:"初次",passed:false,defects:["动作"],reason:"",change:"")
    let retried=ShotAudit(job:UUID(),stage:"首帧",round:1,method:"重绘",passed:true,defects:[],reason:"",change:"")
    var rates=LearningLoop.Acceptance(initial:80,cumulative:95)
    rates.add([retried],stage:"首帧")
    rates.add([proof,failure,retried,retried],stage:"首帧")
    precondition(rates.count==1 && rates.first==0 && rates.latest==1 && !rates.meetsTarget)
    var changed=job;changed.stillQwen=QwenStill("不同的负面词")
    let mismatch=try changed.reuseGuide(from:source,audit:proof)
    let noProof=try job.reuseGuide(from:source,audit:failure)
    let reused=try new.reuseGuide(from:source,audit:proof)
    precondition(!mismatch && !noProof && reused && new.boardReady==true && new.reusedGuide==source.id && new.receipt==nil)
    try Data("drift".utf8).write(to:source.board(0))
    let invalid=try job.reuseGuide(from:source,audit:proof)
    let copy=try Data(contentsOf:new.board(0))
    precondition(!invalid && copy==data)
}
private func testQwenStill()throws {
    try testGuideGates()
    let staged=StillLayout(frame:61,composition:"全景，木桌居中",people:[
        .init(name:"甲",zone:"左",pose:"站立",hands:"空手",outfit:"深色衣"),
        .init(name:"乙",zone:"右",pose:"站立",hands:"空手",outfit:"长衫")],objects:[
        .init(name:"花",count:7,location:"发间1朵；盆内平散6朵。"),
        .init(name:"木棍",count:1,location:"木桌边，杆尾触地。")],priority:[])
    var focus=QwenFocus(staged,style:"Hand-drawn cel animation")
    precondition(focus.outfitOwner(staged,issue:"甲下装颜色不符。")?.name=="甲")
    precondition(focus.outfitOwner(staged,issue:"甲和乙的衣服不符。")==nil)
    focus.pair(actor:"甲",zone:"左",face:1,outfit:4)
    focus.wardrobe("甲",from:"甲穿棕色九分裤；乙黑衣")
    let focused=focus.applying(to:"Single mid-action pose.\n原构图")
    precondition(focused.hasPrefix("Single mid-action pose.\n") && focused.hasSuffix("\n原构图"))
    for flag in ["图4","棕色九分裤","两排各3件","地面"] {precondition(focused.contains(flag))}
    let real=QwenFocus(staged,style:"现代写实")
    precondition(!real.avoid.joined().contains("实拍照片") && real.cues.count<focus.cues.count)
    func framing(_ shot:String,_ name:String,_ position:String)->String {
        let layout=StillLayout(frame:0,composition:shot,people:staged.people,
            objects:[.init(name:name,count:1,location:position)],priority:[])
        return QwenFocus(layout,style:"动画").cues.joined()
    }
    for shot in ["腰部以上三人中景","半身构图","Waist-up three-shot"] {
        let cue=framing(shot,"圆盾","绑在左前臂，完整在画内")
        precondition(cue.contains("上半身景别") && !cue.contains("从头到脚"))
    }
    precondition(!framing("下半身特写","护膝","完整在画内").contains("上半身"))
    precondition(framing("全景","木棍","右手持上端，底端距湿砖一掌").contains("一掌宽的空隙"))
    for state in ["底端已经触地","底端出画，底端距湿砖一掌","左手离地一掌，右手竖握上端"] {
        precondition(!framing("中远景","木棍",state).contains("一掌宽的空隙"))
    }
    precondition(!framing("手部特写","木棍","底端离地一掌").contains("一掌宽的空隙"))
    print("PASS Qwen waist-up framing, in-frame props and suspended staff clearance")
    print("PASS Qwen targeted repair, stage preservation, separated counts and wardrobe attribution")
    var b=Drama()
    b.excludedVisuals="多余的花束\n高曝光"
    var p=Project(address:"test",shots:["动态"],width:1280,mode:"参考图视频")
    p.stillQwen=b.qwen;p.videoSeed=321
    var plan=ShotDispatch(mode:"参考图视频",reason:"测试",draw:.opening,anchorPrior:false,target:nil)
    plan.inputs=["甲","乙","丙"];plan.text="石阶全景"
    p.dispatchInfo=plan
    let names=["a.png","b.png","c.png"]
    let graph=p.boardGraph(names)
    let request=try p.preparedRequest(graph,id:"sample",boardImages:names,start:nil,end:nil)
    guard let delivery=request.1 else{throw Issue("千问缺少核验记录")}
    precondition(delivery.kind==QwenStill.node && delivery.negative==QwenStill.defects+"\n多余的花束\n高曝光")
    precondition(delivery.pictures==names && delivery.check(graph))
    let frozen=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    b.legacyDrawing=true;b.excludedVisuals="新设置"
    precondition(b.qwen==nil && delivery.check(frozen.boardGraph(names)))
    precondition(WorkflowCall(p,graph:graph).samplingSteps==25 && WorkflowCall(p,graph:graph).seed==321)
    var mirror=CloudWorkflow(id:"sample",phase:"运行中",title:"")
    mirror.unpack(graph)
    precondition(mirror.input?.negative==delivery.negative && mirror.texts.contains{$0.value==delivery.negative})
    for (id,key,bad) in [("18","value","错字" as Any),("4","negative_prompt",""),("9","cfg",1),
                          ("9","steps",8),("9","negative",["4",0]),("9","positive",["4",1]),
                          ("1","unet_name","Qwen/qwen_image_2.1_turbo_int8_convrot.safetensors"),
                          ("4","images.image_2",["100",0]),("4","images.image_1",["104",0])] {
        var altered=graph,n=graph[id] as! Obj,fields=n["inputs"] as! Obj
        fields[key]=bad;n["inputs"]=fields;altered[id]=n
        precondition(!delivery.check(altered))
        precondition((try? p.preparedRequest(altered,id:"test",boardImages:names,start:nil,end:nil))==nil)
    }
    plan.patch=ShotPatch(source:UUID(),hash:"fixture",box:[540,460,640,570])
    p.dispatchInfo=plan
    let refs=names+["mask.png"],patch=p.boardGraph(refs)
    let checked=try p.preparedRequest(patch,id:"test",boardImages:refs,start:nil,end:nil)
    precondition(checked.1?.pictures==refs && PromptDelivery.fields(patch,"4")?["images.image_4"]==nil)
    precondition(PromptDelivery.fields(patch,"134")?["left"] as? Int==12)
    var edge=p
    edge.dispatchInfo?.patch=ShotPatch(source:UUID(),hash:"edge",box:[0,430,263,880])
    let feather=PromptDelivery.fields(edge.boardGraph(refs),"134")
    precondition(feather?["left"] as? Int==0 && feather?["right"] as? Int==12)
    edge.dispatchInfo?.patch=ShotPatch(source:UUID(),hash:"edge",box:[780,790,1000,1000])
    let corner=PromptDelivery.fields(edge.boardGraph(refs),"134")
    precondition(corner?["bottom"] as? Int==0 && corner?["right"] as? Int==0 && corner?["top"] as? Int==12)
    p.stillQwen=nil
    precondition(PromptDelivery.read(p.boardGraph(refs),video:false)?.kind=="CLIPTextEncode")
    if let path=ProcessInfo.processInfo.environment["ZJ_QWEN_CATALOG"] {
        let c=Catalog(nodes:try obj(Data(contentsOf:URL(fileURLWithPath:path))))
        for f in StillFormat.allCases {
            let g=f.graph("测试",seed:312,qwen:QwenStill())
            try c.validate(g)
            precondition(PromptDelivery.read(g,video:false)?.pictures==[])
        }
        try c.validate(graph);try c.validate(patch)
        print("PASS live Qwen schema, all aspect ratios, multiple refs and local patch")
    }
    print("PASS Qwen standard 25, nonzero negative branch, frozen graph, wire validation, mirror and legacy")
}

private func testH3Ports()throws {
    try testMotionGuides()
    let m=Models(base:"b",clip:"c",video:"v",audio:"a")
    let schema:Obj=["prefix":"ref_image_","max":9]
    let definition:Obj=["input":["optional":["ref_images":["COMFY_AUTOGROW_V3",["template":schema]] as [Any]]]]
    for count in 1...9 {
        let names=(1...count).map{"ref\($0).png"}
        let text="Picture test <Picture \(count)>"
        let graph=m.graph(text,1280,image:names[0],seed:3,ref:true,more:Array(names.dropFirst()),finalPrompt:text)
        var fields=PromptDelivery.fields(graph,"8")!
        try H3Inputs.validate(fields,definition:definition)
        let record=PromptDelivery.read(graph,video:true)!
        precondition(record.text==text && record.pictures==names.enumerated().map{"ref_images.ref_image_\($0.offset)="+$0.element})
        fields[H3Inputs.port(9)]=fields.removeValue(forKey:H3Inputs.port(0))
        precondition((try? H3Inputs.validate(fields,definition:definition))==nil)
    }
    var p=Project(address:"local",shots:["demo"],width:1280,mode:"参考图视频")
    p.picture="0";p.extraPictures=(1...8).map{String($0)};p.receipt="old";p.videoToken=UUID()
    var call=WorkflowCall(p,graph:[:])
    call.delivery=PromptDelivery(kind:H3Inputs.node,text:"demo",pictures:(1...9).map{H3Inputs.port($0)+"=file"},taskID:"old")
    p.workflowCalls=[call]
    precondition(!p.legacyPortFailure)
    p.confirmedFailure="other"
    precondition(!p.legacyPortFailure)
    p.confirmedFailure="old"
    precondition((try? p.checkReceipt())==nil && p.legacyPortFailure)
    var changed=p;changed.workflowCalls?[0].delivery?.taskID="different"
    precondition(!changed.legacyPortFailure)
    changed=p;changed.completed=true
    precondition(!changed.legacyPortFailure)
    changed=p;changed.workflowCalls?[0].delivery?.state = .history
    precondition(!changed.legacyPortFailure)
    try p.repairLegacyPorts()
    precondition(p.receipt==nil && p.confirmedFailure==nil && p.videoToken==nil && p.repairedPortReceipt=="old")
    precondition(p.workflowCalls==[call] && !p.legacyPortFailure)
    let event:Obj=["prompt_id":"test","node_type":H3Inputs.node,"exception_message":"got an unexpected keyword argument 'ref_images.ref_image_9'"]
    let history:Obj=["test":["status":["status_str":"error","messages":[["execution_error",event] as [Any]]] as Obj]]
    do {_ = try Client.output(history,"test",png:false);preconditionFailure()}
    catch let problem as Issue {precondition(problem.isolatedShot && problem.text.contains("节点参数"))}
    let prop=ArtItem(kind:"道具",name:"白蜡长枪")
    var shot=Reel(prompt:"A very wide shot of the entrance.\n[0%] @[白蜡长枪] enters and holds.",handoff:"白蜡长枪托住木匾",refs:[prop.id])
    let book=Drama(parts:[Chapter(shots:[shot])],art:[prop])
    precondition(ShotSimplify.continuityTags(shot)==["白蜡长枪"])
    do {
        _=try ShotSimplify.validate(book,0,0,reply:["opening":"Door.","motion":"[0%] Hold."])
        preconditionFailure()
    }catch let error as Issue {precondition(error.text.contains("必需资产"))}
    func line(_ name:String,_ marker:String)->H3Line {
        H3Line(actor:name,number:1,text:"好",start:0,end:1,marker:marker)
    }
    let firstTurn=line("甲","A"),replyTurn=line("乙","B")
    try ShotSimplify.preserveDialogue([firstTurn,replyTurn],[firstTurn,line("乙","C")])
    try ShotSimplify.preserveDialogue([],[])
    for changed in [[firstTurn,line("乙","A")],[replyTurn,firstTurn],[firstTurn]] {
        do {try ShotSimplify.preserveDialogue([firstTurn,replyTurn],changed);preconditionFailure()} catch is Issue {}
    }
    let roleLine="角色 甲 · 甲：【眉眼】细眉，【常服】黑色短打，【色材】黑，【发型】长发"
    let scoped=H3Writing.scopedRole(roleLine,actor:"甲",look:"甲·白色练功服")
    precondition(scoped.contains("甲·白色练功服") && scoped.contains("细眉") && scoped.contains("长发") && !scoped.contains("黑"))
    precondition(H3Writing.scopedRole(roleLine,actor:"乙",look:"乙·便服")==roleLine)
    let gate=ArtItem(kind:"场景",name:"旧馆门口",detail:"旧木门，门槛外临街")
    var crossing=Reel(prompt:"Wide at @[旧馆门口]. [35%] She crosses the sill on the right.",refs:[gate.id])
    precondition(crossing.needsEntranceSet(gate))
    crossing.prompt="@[场景｜旧馆门口]。她跨进门槛。"
    precondition(crossing.needsEntranceSet(gate))
    crossing.prompt="@[旧馆门口]。两人站立。\n对白：请跨进门槛。"
    precondition(!crossing.needsEntranceSet(gate))
    crossing.prompt="她跨进门槛。"
    precondition(!crossing.needsEntranceSet(gate))
    var wardrobe=H3Writing(roles:["prior","角色","造型"],names:["","乙","乙·靛青布褂"],costumeOwner:[3:2])
    precondition(wardrobe.verifiedGarment(3,owner:2)==nil)
    wardrobe.verifiedWardrobeSlots=[3]
    precondition(wardrobe.verifiedGarment(3,owner:2)=="靛青布褂" && wardrobe.verifiedGarment(2,owner:1)==nil)
    wardrobe.names[2]="甲·靛青布褂"
    precondition(wardrobe.verifiedGarment(3,owner:2)==nil)
    wardrobe.names[2]="乙·<Picture 1>白色布褂"
    precondition(wardrobe.verifiedGarment(3,owner:2)==nil)
    var owners=H3Writing(roles:["角色","角色","角色","造型","造型"],names:["沈绫","唐小满","赵凯","沈绫·青白短打","赵凯·黑马甲"],costumeOwner:[4:1,5:3])
    let cue="<Picture 1> 沈绫 <Picture 2> 唐小满 <Picture 3> 赵凯\n[0.00s–1.21s] Zhao silently raises one finger. Shen turns right.\n[1.21s–4.21s] <d>Zhao lifts a hand.</d>"
    precondition(owners.bindActionOwners(cue)==cue)
    owners.wardrobeOnlySlots=[4,5]
    let bound=owners.bindActionOwners(cue)
    precondition(owners.fittedLook(5,owner:3)=="黑马甲" && owners.fittedLook(5,owner:2)==nil)
    precondition(bound.contains("] <Picture 3> silently raises one finger. <Picture 1> turns") && bound.contains("<d>Zhao lifts a hand.</d>"))
    owners.names[1]="赵海"
    precondition(owners.bindActionOwners(cue).contains("Zhao silently raises"))
    precondition(owners.bindActionOwners("[0.00s–1.21s] Shen turns right.").contains("Shen turns"))
    let msg=H3Writing.silentMessage("A voice-message alert cuts in; an aged standard Mainland Mandarin voice begins from the speaker. The aged voice resumes.")
    precondition(!msg.contains("voice begins") && msg.contains("playback resumes") && msg.contains("voice-message alert"))
    let gesture=H3Writing.silentMessage("The actor watches, lips parting to speak.")
    precondition(gesture.contains("lips part briefly") && !gesture.contains("to speak"))
    print("PASS verified wardrobe-only slots, explicit actor action ownership, distinct offscreen message playback")
    let doorReport=Inspection(verdict:"fail",reason:"门缝构图不符，两扇门间距约与展开双臂等宽",correction:"检查开度",issues:["framing"])
    var mixup=Inspection(verdict:"fail",reason:"出现额外人物，动作主体归属错误。",correction:"",issues:["cast","action"])
    precondition(mixup.stagingAdvice?.contains("谁动手")==true)
    mixup.issues=["prop"]
    mixup.reason="转身后黑色护腕数量重复"
    precondition(mixup.stagingAdvice?.contains("同一件")==true)
    mixup.correction=mixup.reason
    mixup.reason="木棍形状不符"
    precondition(mixup.stagingAdvice==nil)
    mixup.reason="递向对手时道具重复"
    precondition(mixup.stagingAdvice?.contains("原位置留空")==true)
    mixup.verdict="pass"
    precondition(mixup.stagingAdvice==nil)
    print("PASS staging tips use observed cast action and prop defects without turning suggestions into evidence")
    func reviewGap(_ reason:String)throws->Inspection {
        var report=doorReport
        let check=SecondReview(identity:20,action:20,props:20,continuity:20,image:20,minorOnly:true,usable:true,blockers:[],reason:reason,addressed:["framing"])
        try report.reconcile(check)
        return report
    }
    let unrelated=try reviewGap("两侧裁切 1.1%，人物和枪头均完整。")
    let matched=try reviewGap("首帧两扇木门之间仅留一掌宽门缝，两人之间地砖连续。")
    precondition(doorReport.checkDoorGap && unrelated.verdict=="fail" && unrelated.strictReason==doorReport.reason && matched.approved)
    try testSpeechStartRepair()
    let release=Reel(prompt:"A medium view of the actor in the courtyard.\n[0%] She holds the stick. [80%] Ye sets the @[木棍] down beside her feet.",handoff:"木棍已放在脚边")
    precondition(ShotSimplify.mustSetDown(release))
    precondition(!ShotSimplify.setsDown("Ye keeps the stick upright."))
    let actor=ArtItem(name:"唐小满"),rod=ArtItem(kind:"道具",name:"练功木枪")
    var carry=Reel(prompt:"@[唐小满] at right.\n[0%] She gathers @[练功木枪]. [75%] She faces the gate.",handoff:"方位：右；持物：小满持木枪；情绪：警觉。",refs:[actor.id,rod.id])
    func grips(_ shot:Reel,_ at:Int,_ extra:[ArtItem]=[])throws->[StillGrip] {
        try StillGrip.capture(shot,assets:[actor,rod]+extra,at:at,cues:ShotCues.intervals(shot.framePrompt,end:shot.end))
    }
    let late=try grips(carry,100)
    precondition(late==[StillGrip(actor:"唐小满",prop:"练功木枪")])
    let still=StillLayout(frame:100,composition:"全景",people:[.init(name:"唐小满",zone:"右",pose:"站立",hands:"左手空手下垂，右手空手下垂",outfit:"灰衣")],objects:[],priority:[])
    do {try late[0].validate(still);preconditionFailure()} catch let issue as Issue {precondition(issue.text.contains("持物"))}
    let early=try grips(carry,2),ambiguous=try grips(carry,100,[ArtItem(kind:"道具",name:"备用木枪")])
    precondition(early.isEmpty && ambiguous.isEmpty)
    carry.prompt+=" [90%] Both gazes drop and settle on the contract."
    let gazes=try grips(carry,100)
    precondition(gazes==late)
    carry.prompt+=" [94%] She releases the wooden pole."
    let changing=try grips(carry,100)
    precondition(changing.isEmpty)
    var take=Take(url:URL(fileURLWithPath:"/sample.mp4"),signature:"sample",job:UUID())
    var zoom=Reel(prompt:"Medium shot.\n[0%] Cue to push in. [35%] The camera begins pulling steadily back. [75%] Both full figures appear in a wide 24mm frame.")
    zoom.beat=Beat(purpose:"对镜发问",scale:"中景起幅约35mm，后拉至24mm大全景",axis:"",cut:"全身")
    let move=ShotSimplify.LensMove.required(zoom)
    precondition(move == .pullBack)
    try move!.validate(zoom,"[0%] Camera dollies back to a wide view.")
    for motion in ["[0%] Camera stays in the same medium setup.","[0%] Camera pulls back.","[0%] They pull back into the wide frame.","[0%] Camera does not pull back to a wide view."] {
        do {try move!.validate(zoom,motion);preconditionFailure()} catch let issue as Issue {precondition(issue.text.contains("运镜"))}
    }
    zoom.beat?.scale="缓推至特写"
    precondition(ShotSimplify.LensMove.required(zoom)==nil)
    zoom.movementText="[0%] Camera pushes in on her hands in a close-up."
    precondition(ShotSimplify.LensMove.required(zoom) == .pushIn)
    shot.takes=[take];shot.choice=take.id;shot.status="已下载"
    precondition(shot.needsRecoveredReview)
    shot.status="已恢复下载"
    precondition(shot.needsRecoveredReview)
    shot.status="暂缓处理 · "+FilmReport.legacy
    precondition(shot.needsRecoveredReview)
    shot.status="暂缓处理 · "+FilmReport.prefix+"缺少 correction。已保留素材，请补做质检。"
    precondition(shot.needsRecoveredReview)
    precondition(Recovery.Step.review.reason(Issue(FilmReport.prefix+"缺少 reason")) != nil)
    precondition((try? FilmReport.primary(["verdict":"pass","reason":"构图正确"]))==nil)
    precondition((try? FilmReport.primary(["verdict":"pass","reason":"","correction":""]))==nil)
    precondition((try? FilmReport.primary(["verdict":"fail","reason":"多出道具","correction":"保留一件"]))?.verdict=="fail")
    shot.job=UUID()
    precondition(!shot.needsRecoveredReview)
    shot.job=nil;shot.status="暂缓处理 · 其他原因"
    precondition(!shot.needsRecoveredReview)
    shot.status="暂缓处理 · "+FilmReport.legacy
    take.inspection=Inspection(verdict:"pass",reason:"通过",correction:"")
    shot.takes=[take]
    precondition(!shot.needsRecoveredReview)
    print("PASS H3 ports 1–9, receipt guards, recovered review and continuity protection")
}

private func testSpeechStartRepair()throws {
    let embrace="The same pair remains embraced. She lifts her head."
    precondition(H3Writing.holdsEmbrace(embrace))
    precondition(!H3Writing.holdsEmbrace(embrace+" Then they separate."))
    precondition(!H3Writing.holdsEmbrace("她望着门外。\n对白：甲：他们始终相拥。"))
    precondition(!H3Writing.holdsEmbrace("两人短暂拥抱。"))
    func route(_ end:Bool,_ defects:[VisualIssue],_ stale:Bool=false,_ lines:[H3Line]=[])->TrialRoute? {
        TrialRoute.suggest(prompt:embrace,evidence:"拥抱中断",issues:defects,opening:true,ending:end,lines:lines,unchanged:stale)
    }
    precondition(route(false,[.action,.continuity]) == .prepareEnd)
    precondition(route(true,[.action,.continuity]) == .paired)
    precondition(route(true,[.action,.continuity],true) == nil)
    precondition(route(true,[.action,.identity]) == .multiple)
    let fast=H3Line(actor:"甲",number:1,text:"这句需要多留一点时间。",start:0,end:24,marker:"")
    precondition(route(true,[.action],false,[fast]) == .checkTiming)
    print("PASS trial contact guidance, release, unchanged and dialogue guard")
    let shortBreath=LocationSpeech.Window(start:0,end:0.975,score:0.72)
    precondition(LocationSpeech.exclusions([shortBreath]).isEmpty)
    let audience:[LocationSpeech.Window]=[.init(start:5.85,end:6.82,score:0.08,audience:0.82),
        .init(start:6.09,end:7.06,score:0.1,audience:0.56),.init(start:6.34,end:7.31,score:0.08,audience:0.55)]
    precondition(LocationSpeech.exclusions(audience).first?.contains(6.8)==true)
    precondition(LocationSpeech.exclusions(Array(audience.prefix(2))).isEmpty)
    precondition(LocationSpeech.exclusions(audience,allowAudience:true).isEmpty)
    let chatter=LocationSpeech.Window(start:6.58,end:7.55,score:0.98)
    precondition(LocationSpeech.exclusions(audience+[chatter]).count==1)
    precondition(LocationSpeech.exclusions(audience+[chatter],allowAudience:true).count==1)
    precondition(Reel(prompt:"观众欢呼").scriptedAudience && Reel(prompt:"The crowd cheers.").scriptedAudience)
    precondition(!Reel(prompt:"禁止人群欢呼。No cheering.").scriptedAudience)
    let tail=LocationSpeech.exclusions([shortBreath,.init(start:8.29,end:9.26,score:0.94),
                                      .init(start:8.53,end:9.50,score:0.73),.init(start:9.60,end:10.57,score:0.99)])
    precondition(tail.count==1 && tail[0].contains(9.55))
    let trimmed=CMTimeRange(start:CMTime(value:7,timescale:1),end:CMTime(value:12,timescale:1))
    let kept=LocationSpeech.kept(trimmed,excluding:tail)
    precondition(kept.count==2 && kept[0].start==trimmed.start && kept[1].end==trimmed.end)
    precondition(abs(kept[0].end.seconds-8.19)<0.001 && abs(kept[1].start.seconds-10.72)<0.001)
    precondition(LocationSpeech.kept(trimmed,excluding:[0..<15]).isEmpty)
    precondition(LocationSpeech.kept(trimmed,excluding:[0..<2,15..<17])==[trimmed])
    print("PASS localized speech rejection keeps breathing and preserves trimmed source timing")
    var levels=[Double](repeating:-65,count:60)
    for i in 12..<27 {levels[i] = -10}
    precondition(SpeechTiming.rise(levels,near:29,after:0,until:60)==12)
    precondition(SpeechTiming.rise(levels,near:29,after:25,until:60)==nil)
    var take47=[Double](repeating:-62,count:288)
    for n in [180,271] {for i in n..<n+5 {take47[i] = -14}}
    let bookmarks=[0,1].map{SpeechTiming.check([144..<216,216..<288],$0,take47)}
    precondition(bookmarks.compactMap(\.lateBookmark)==[180,271] && bookmarks.allSatisfy{$0.warning && $0.rise==nil})
    precondition(SpeechTiming.check([144..<178,178..<288],0,take47).lateBookmark==nil)
    let early=SpeechTiming.check([nil,29..<60],1,levels)
    precondition(early.rise==12 && early.warning && early.span?.lowerBound==29)
    precondition(SpeechTiming.check([0..<25,29..<60],1,levels).rise==nil)
    precondition(SpeechTiming.check([nil],0,levels).span==nil)
    levels=[Double](repeating:-62,count:60)
    levels[21] = -6
    precondition(SpeechTiming.rise(levels,near:29,after:0,until:60)==nil)
    var values=[Double?](repeating:0.04,count:60)
    for i in 30..<39 {values[i]=0.2}
    precondition(SpeechTiming.confirmedMouth(values,cue:29,rise:30,after:0,until:58)==30)
    precondition(SpeechTiming.confirmedMouth(values,cue:29,rise:12,after:0,until:58)==nil)
    precondition(SpeechTiming.confirmedMouth([],cue:29,rise:30,after:0,until:58)==nil)
    precondition(SpeechTiming.confirmedMouth(values,cue:29,rise:nil,after:0,until:58)==nil)
    let line=H3Line(actor:"甲",number:1,text:"等一下。",start:29,end:101,marker:"[1.21s–4.21s]")
    let actor=ArtItem(name:"甲")
    let listener=ArtItem(name:"乙")
    var dialogue=Reel(prompt:"[0%] Two women wait. [35%] Ye speaks, looking at Shen. [70%] Show the book. [80%] Ye finishes speaking.",caption:"甲：等一下。")
    dialogue.refs=[listener.id,actor.id]
    let cast=[listener,actor]
    precondition(SpeechTiming.turns(dialogue,cast,[actor.id]).first! == 42..<84)
    var setCall=dialogue
    setCall.caption="甲：要重来吗？\n画外导演：就这条！"
    setCall.prompt="[0%] @[乙] bows. [35%] A distant shout calls the take to a stop; applause rises offscreen. [65%] @[甲] leans forward, lips moving in a soft question. [85%] The offscreen reply rings out."
    precondition(SpeechTiming.turns(setCall,cast,[actor.id,nil]) == [78..<102,nil])
    var pause=setCall
    pause.end=288
    pause.prompt=pause.prompt.replacingOccurrences(of:"applause rises",with:"the set falls quiet and applause rises")
    pause.caption="甲：我刚才那句，剧本上没有。要重来吗？\n画外导演：谁敢让你重来！就这条！"
    let adjusted=pause.captureOnly
    precondition(pause.prompt.contains("[65%]") && adjusted.prompt.contains("[55%]") && adjusted.prompt.contains("[85%]"))
    precondition(adjusted.captureOnly.framePrompt==adjusted.framePrompt)
    precondition(SpeechTiming.turns(pause,cast,[actor.id,nil]) == [158..<245,nil])
    precondition(SpeechTiming.turns(adjusted,cast,[actor.id,nil]) == [158..<245,nil])
    pause.dialogueDelay=3
    precondition(SpeechTiming.performance(pause)==pause.framePrompt)
    print("PASS question borrows from quiet beat only, preserves reply, script and timing overrides")
    setCall.prompt="[0%] @[乙] bows. [35%] A distant shout calls the take to a stop. [65%] @[甲] listens."
    precondition(SpeechTiming.turns(setCall,cast,[actor.id,nil]) == [nil,nil])
    setCall.prompt="[0%] @[甲] calls out. [35%] @[乙] nods."
    precondition(SpeechTiming.turns(setCall,cast,[actor.id,nil]) == [0..<42,nil])
    print("PASS separate distant set call from visible question and post-dub reply")
    precondition(SpeechTiming.cueIssues(dialogue,cast).missing.isEmpty)
    dialogue.prompt="[0%] @[甲] speaks. [35%] @[乙] stops speaking. [70%] @[甲] listens."
    dialogue.caption="甲：等一下。\n乙：好。\n画外导演：下一条。"
    precondition(SpeechTiming.cueIssues(dialogue,cast).missing==["第 2 句「乙」"])
    dialogue.prompt="[0%] @[甲] speaks. [35%] @[乙] replies. [70%] @[甲] speaks."
    dialogue.caption="甲：等一下。\n乙：好。\n甲：请进。"
    var scene=Drama()
    scene.art=cast;scene.alignSpeech=true
    precondition(scene.h3Lines(dialogue).map(\.number)==[1,2,1])
    precondition(SpeechTiming.cueIssues(dialogue,cast).missing.isEmpty)
    dialogue.lineMoods=[dialogue.deliveryKey(1):"轻声"]
    let acted=scene.h3Lines(dialogue)
    precondition(acted[0].mood==nil && acted[1].mood=="轻声" && acted[2].mood==nil)
    precondition(acted[1].direction(H3Writing(),reference:false).contains("says softly <d>[Chinese] 好。</d>"))
    var call=dialogue
    call.caption="甲（电话音）：等一下。\n乙：好。\n甲（画外音）：请进。"
    call.prompt="[0%] @[甲] waits. [35%] @[乙] replies. [70%] @[甲] listens."
    let phone=try scene.partsForSpeech(call)
    precondition(phone.map(\.who)==[actor.id,listener.id,actor.id] && phone[0].text=="等一下。")
    precondition(scene.h3Lines(call).map(\.actor)==["乙"])
    let planRows=SpeechTiming.cueIssues(call,cast).plan
    precondition(planRows.compactMap{$0["mode"] as? String}==["仅配音","本人开口","仅配音"])
    precondition(planRows[0]["actor"] as? String=="甲" && planRows[1]["startFrame"] as? Int==42)
    print("PASS matching role on and off camera, no lip command for phone or voice-over")
    var c=EditPiece(source:UUID(),low:40,high:136)
    let later:[[String:Any]]=[["effect":"脚步","hit":27],["effect":"脚步","hit":29],["effect":"雷击","hit":40],["effect":"破风","hit":96],["effect":"金属碰撞","hit":40]]
    c.suggestSounds(["effect":"雨声","hit":5,"additionalSounds":later])
    precondition(c.validSounds && c.soundCues.map(\.hit)==[5,27,40])
    c.suggestSounds(["effect":"破风","hit":2])
    let split=c.divided(at:40)
    precondition(split[0].soundCues.map(\.hit)==[5,27] && split[1].soundCues.map(\.hit)==[0,0])
    precondition(split[1].soundCues.map(\.effect)==["雨声","金属碰撞"])
    let sound=try PostAudio.sound(c,FileManager.default.temporaryDirectory)
    defer{try? FileManager.default.removeItem(at:sound)}
    let audio=try AVAudioFile(forReading:sound)
    precondition(audio.processingFormat.sampleRate==24000 && audio.length==91000)
    c.extraSounds=[FoleyCue(effect:"雨声",hit:5)]
    precondition(!c.validSounds)
    print("PASS H3 mood per turn and Foley onset validation, overlapping tracks and cuts")
    dialogue.end=240
    dialogue.caption="娘！这回你可看仔细了！"
    dialogue.prompt="[0%] @[甲] waits. [95%] @[甲] speaks."
    precondition(SpeechTiming.cueIssues(dialogue,cast).missing==["第 1 句「乙」"])
    dialogue.speakerID=actor.id
    precondition(SpeechTiming.cueIssues(dialogue,cast).short.count==1 && dialogue.speechRisk==nil)
    dialogue.prompt="[0%] @[甲] waits. [50%] @[甲] speaks. [55%] Show the book."
    precondition(SpeechTiming.cueIssues(dialogue,cast).short.isEmpty)
    let take=Take(url:URL(fileURLWithPath:"/tmp/unused.mp4"),signature:"test",job:UUID())
    let plan=SpeechWitness(take:take.id,job:take.job!,role:actor.id,turn:1,reference:4,line:line,camera:[],closed:-1,opened:-1)
    let observation:Obj=["turn":1,"reference":4,"closed":26,"opened":32,"othersSilent":true]
    func checked(_ patch:Obj=[:],_ frames:[Int]=[0,26,32,119])->SpeechWitness? {
        SpeechWitness.read([observation.merging(patch){_,b in b}],plans:[plan],frames:frames)?.first
    }
    guard let pair=checked() else{throw Issue("未识别角色开口证据")}
    precondition(checked(["reference":3])==nil && checked(["othersSilent":false])==nil)
    precondition(checked(["opened":29])==nil && checked([:],[0,26,28,32,119])==nil)
    precondition(checked(["closed":Int.min])==nil && checked(["turn":2])==nil)
    precondition(SpeechWitness.read([observation,observation],plans:[plan],frames:[26,32])==nil)
    let plain=try FilmReport.primary(["verdict":"pass","reason":"正常","correction":"","speechWitnesses":"格式错误"])
    precondition(plain.approved && plain.speechWitnesses==nil)
    var cue=Reel()
    cue.takes=[take];cue.choice=take.id;cue.start=6
    var dub=DubLine(who:actor.id,text:line.text,file:take.url,key:"",offset:0,frames:60)
    func hit(_ rise:Int?)->Int? {pair.onset(cue,dub,actor:actor,index:0,span:23..<95,rise:rise)}
    precondition(hit(24)==24 && hit(nil)==nil && hit(20)==nil && hit(27)==nil)
    dub.text="另一句"
    precondition(hit(24)==nil)
    dub.text=line.text;dub.who=UUID()
    precondition(hit(24)==nil)
    dub.who=actor.id;cue.takes[0].job=UUID()
    precondition(hit(24)==nil)
    var report=Inspection(verdict:"fail",reason:"甲提前张口",correction:"延迟",issues:["action"])
    report.remedy=ShotRemedy(tactic:"sequence",still:"闭口",motion:"示意完成后开口")
    let check=SecondReview(identity:20,action:14,props:20,continuity:20,image:19,minorOnly:false,usable:false,blockers:["甲提前张口"],reason:"首句抢拍",addressed:["action"])
    try report.reconcile(check)
    var shot=Reel()
    shot.qcRepair=QualityRepair(report,attempt:1,steps:8)
    shot.takes=[Take(url:URL(fileURLWithPath:"/tmp/unused.mp4"),signature:"test",inspection:report)]
    precondition(shot.earlySpeechOnly([line]) && !shot.earlySpeechOnly([line,line]))
    shot.qcRepair?.qcReason="其他问题"
    precondition(!shot.earlySpeechOnly([line]))
    var p=Project(address:"local",shots:[line.marker+" She speaks."],width:1280,mode:"参考图视频")
    p.picture="role"
    p.h3Writing=H3Writing(end:120,roles:["角色"],names:["甲"],dialogue:[line])
    let old=p.promptForVideo(0)
    p.h3Writing?.guardSpeechStart=true
    let new=p.promptForVideo(0)
    precondition(!old.contains("Opening until") && new.contains("Opening until 1.21s") && new.contains("After 4.21s"))
    precondition(new.components(separatedBy:line.block).count==2)
    p.visualGuide="叙事目标 五年后剧场座无虚席 · 景别 全景 · 轴线 向左\n固定身份 甲"
    p.h3Writing?.standardMandarin=true
    let protected=p.promptForVideo(0)
    var background=p
    background.shots=["A distant shout calls the take to a stop. "+line.marker+" She speaks. The offscreen reply rings out."]
    let historical=background.promptForVideo(0)
    background.h3Writing?.separateBackgroundCues=true
    let staged=background.promptForVideo(0)
    precondition(historical.contains("distant shout") && historical.contains("offscreen reply"))
    precondition(!staged.contains("distant shout") && !staged.contains("offscreen reply") && staged.contains(line.block))
    var ambient=p
    ambient.h3Writing?.ambienceOnly=true
    precondition(ambient.promptForVideo(0)==protected)
    ambient.shots=["A wooden board falls onto a step."]
    ambient.h3Writing?.dialogue=nil
    let unvoiced=ambient.promptForVideo(0)
    precondition(unvoiced.contains("including the final hold") && unvoiced.contains("No dialogue, narration") && !unvoiced.contains("<d>"))
    ambient.h3Writing?.postDubPhone=true
    precondition(ambient.promptForVideo(0).contains("recorded message") && !ambient.promptForVideo(0).contains("including the final hold"))
    ambient.h3Writing?.postDubPhone=nil
    ambient.h3Writing?.ambienceOnly=nil
    precondition(ambient.promptForVideo(0).contains("No speech or music."))
    var two=p
    let response=H3Line(actor:"乙",number:2,text:"好。",start:108,end:114,marker:"[4.50s–4.75s]")
    two.shots=[line.marker+" She speaks.\n"+response.marker+" He nods."]
    two.h3Writing?.dialogue=[line,response]
    let saved=two.promptForVideo(0)
    precondition(!saved.contains("Opening until") && !saved.contains("Dialogue timing:"))
    two.h3Writing?.guardDialogueWindows=true
    let sequenced=two.promptForVideo(0)
    precondition(sequenced.contains("Opening until 1.21s") && sequenced.contains("From 4.21s until 4.50s") && sequenced.contains("After 4.75s"))
    precondition(sequenced.contains("S2 only at 4.50–4.75s") && sequenced.components(separatedBy:response.block).count==2)
    two.h3Writing?.dialogue=[response,line]
    precondition(!two.promptForVideo(0).contains("Dialogue timing:"))
    two.h3Writing?.dialogue=[line,response]
    two.shots=[line.marker+" She speaks."]
    precondition(!two.promptForVideo(0).contains("Dialogue timing:"))
    two.shots=[line.marker+" Wait.\n"+response.marker+" Reply."]
    two.h3Writing?.dialogue=[line,H3Line(actor:"乙",number:2,text:"好。",start:95,end:114,marker:response.marker)]
    precondition(!two.promptForVideo(0).contains("Dialogue timing:"))
    print("PASS verified multi-speaker windows preserve opening silence, pauses and historical dialogue")
    var transfer=p
    transfer.shots=["She lifts the phone to her ear.\n"+line.marker+" She lowers it slightly and speaks.\n[4.21s–5.00s] Someone takes the same phone from her."]
    precondition(transfer.promptForVideo(0).contains("after her last syllable"))
    precondition(!protected.contains("after her last syllable"))
    precondition(protected.contains("Putonghua") && !protected.contains("五年后剧场座无虚席"))
    precondition(protected.contains("景别 全景 · 轴线 向左") && protected.components(separatedBy:line.block).count==2)
    var region=p
    region.shots=["At Hangzhou station, an aged Hangzhou voice begins from the speaker. "+line.marker]
    region.visualGuide="杭州车站，老人用四川话说。"
    precondition(region.promptForVideo(0).contains("aged Hangzhou voice"))
    region.h3Writing?.normalizeVoiceDirections=true
    let localized=region.promptForVideo(0)
    precondition(localized.contains("At Hangzhou station") && localized.contains("aged standard Mainland Mandarin voice"))
    precondition(localized.contains("杭州车站，老人用标准普通话说") && localized.contains(line.block))
    p.h3Writing?.standardMandarin=nil
    precondition(p.promptForVideo(0).contains("五年后剧场座无虚席"))
    print("PASS Mandarin-only H3 line, no beat narration, old payload stable")
}

private func testPropPlacement(_ p:Project,_ a:ArtItem,_ b:ArtItem,_ c:ArtItem) {
    let wearable=ArtItem(kind:"道具",name:"黑色护腕")
    let bandRefs=[a,b,c,wearable]
    var wearer=Reel(prompt:"[0%] @[沈绫] wears @[沈绫·黑甲] with @[黑色护腕] on her right wrist.",end:120)
    wearer.handoff="沈绫双掌伸前、右腕戴黑色护腕。"
    var bands=H3Writing(roles:["prior"]+bandRefs.map(\.kind),names:[""]+bandRefs.map(\.name))
    let band=bands.fixedWrist(wearer,bandRefs)
    precondition(band==H3Writing.Wrist(item:5,owner:2,right:true))
    var testJob=p
    testJob.extraPictures=["b","c","d","e"]
    testJob.shots=["<Picture 2> turns her palm with <Picture 5> on her right wrist."]
    bands.wrist=band
    testJob.h3Writing=bands
    let sentBand=testJob.promptForVideo(0)
    precondition(sentBand.contains("fitted to <Subject 2>'s own right wrist") && sentBand.contains("<Picture 5> supplies only") && sentBand.contains("with <Subject 5>"))
    var changed=wearer
    changed.prompt+=" [50%] She unfastens it and hands it to @[叶婆婆]."
    precondition(bands.fixedWrist(changed,bandRefs)==nil)
    changed=wearer;changed.handoff="黑色护腕在叶婆婆右腕"
    precondition(bands.fixedWrist(changed,bandRefs)==nil)
    changed.handoff="黑色护腕在沈绫左腕"
    precondition(bands.fixedWrist(changed,bandRefs)==nil)
    changed.prompt="@[沈绫]左腕戴着@[黑色护腕]。"
    precondition(bands.fixedWrist(changed,bandRefs)==H3Writing.Wrist(item:5,owner:2,right:false))
    changed.prompt+=" [50%] 解下护腕。"
    precondition(bands.fixedWrist(changed,bandRefs)==nil)
    var placement=Inspection(verdict:"fail",reason:"同一护腕在桌上和右腕各一件",correction:"桌面仅有卷轴和印章。",issues:["prop"])
    placement.remedy=ShotRemedy(tactic:"ownership",still:"桌上摆放卷轴、印章",motion:"沈绫右腕戴护腕")
    let table=Reel(prompt:"@[卷轴] beside @[印章]. [0%] @[沈绫] enters with @[黑色护腕].",end:120)
    let items=[ArtItem(kind:"道具",name:"卷轴"),ArtItem(kind:"道具",name:"印章"),wearable]
    let patch=QualityRepair(placement,attempt:1,steps:8)!
    precondition(patch.openingTable(table,items)?.contains("卷轴、印章")==true)
    var later=table
    later.prompt="@[卷轴]. [0%] @[印章] falls onto the table."
    precondition(patch.openingTable(later,items)==nil)
    placement.correction="桌面仅有卷轴、印章和玉佩。"
    precondition(QualityRepair(placement,attempt:1,steps:8)?.openingTable(table,items)==nil)
    precondition(SecondReview.rules.contains(SecondReview.propEvidence))
    print("PASS wearable side and ownership, transfer exclusions and confirmed opening props")
}

private func testFlowEditions()throws {
    try testH3Ports()
    let suite="test.zj."+UUID().uuidString,prefs=UserDefaults(suiteName:suite)!,id=UUID()
    defer {prefs.removePersistentDomain(forName:suite)}
    precondition(FlowVersions.current(id,prefs)==8 && StillEdition.current(id,prefs)==3)
    prefs.set(0,forKey:StillEdition.key(id))
    precondition(StillEdition.current(id,prefs)==0)
    prefs.removeObject(forKey:StillEdition.key(id))
    FlowVersions.select(3,nil,prefs)
    precondition(FlowVersions.current(id,prefs)==3)
    for legacy in [6,7] {
        prefs.set(legacy,forKey:FlowVersions.key(id))
        precondition(FlowVersions.current(id,prefs)==8 && !FlowVersions.available.contains(legacy))
    }
    for n in [2,1,0,3,4,5,8] {
        FlowVersions.select(n,id,prefs)
        precondition(FlowVersions.current(id,prefs)==n)
    }
    FlowVersions.select(nil,id,prefs)
    precondition(FlowVersions.current(id,prefs)==3)
    let a=ArtItem(name:"沈绫"),b=ArtItem(name:"叶婆婆"),c=ArtItem(kind:"造型",name:"沈绫·黑甲"),gun=ArtItem(kind:"道具",name:"软头长枪")
    let refs=[a,b,c,gun]
    precondition(FrameSelection.rank(refs,instant:"沈绫手持软头长枪")[1]==gun)
    precondition(FrameSelection.rank(refs,instant:"两人对视")==refs)
    precondition(FlowVersions.label(8)=="W1.5.1")
    prefs.set(3,forKey:StillEdition.key(id))
    precondition(StillEdition.current(id,prefs)==3 && FlowVersions.current(id,prefs)==3)
    prefs.set(42,forKey:StillEdition.key(id))
    precondition(StillEdition.current(id,prefs)==0)
    var book=Drama()
    var actor=ArtItem(name:"甲"),testGun=ArtItem(kind:"道具",name:"木枪"),future=ArtItem(name:"乙")
    actor.image=URL(fileURLWithPath:"/a.png");testGun.image=URL(fileURLWithPath:"/b.png");future.image=URL(fileURLWithPath:"/c.png")
    book.art=[actor,testGun,future]
    var shot=Reel();shot.prompt="@[甲]持@[木枪]\n[0%] @[甲]站定 [50%] @[乙]进入"
    shot.refs=book.art.map(\.id)
    book.parts=[Chapter()];book.parts[0].shots=[shot]
    let opening=ShotDispatch(mode:"参考图视频",reason:"test",draw:.opening,anchorPrior:false,target:nil)
    let request=try StillRequest(book,0,0,opening,refs:book.art,version:3)
    precondition(!request.assets.contains(where:{$0.id==future.id}))
    let person=StillLayout.Person(name:"甲",zone:"左",pose:"站立",hands:"右手握枪",outfit:"黑衣")
    let item=StillLayout.ObjectState(name:"木枪",count:1,location:"甲右手")
    func build(_ n:Int,_ people:[StillLayout.Person],_ order:[String])throws->ShotDispatch {
        let state=StillLayout(frame:n,composition:"中景",people:people,objects:[item],priority:order)
        return try request.bind(state,to:opening,anchor:nil,style:"手绘",exclusions:"")
    }
    do {
        let fighter=ArtItem(kind:"角色",name:"甲",detail:"甲：【基础设定】年轻女性，替身；【发型】栗色短发；【常服】灰色练功服。")
        precondition(StillRequest.identityTraits(fighter,approved:"栗色短发、灰色练功服")=="年轻女性、栗色短发")
        precondition(StillRequest.identityTraits(fighter,approved:"发色不可辨")=="年轻女性")
        let ambiguous=ArtItem(kind:"角色",name:"乙",detail:"乙：【基础设定】与年轻女性交谈；【常服】白衬衫。")
        precondition(StillRequest.identityTraits(ambiguous,approved:"白衬衫").isEmpty)
        let slate=ArtItem(kind:"道具",name:"场记板")
        let screen=ArtItem(kind:"道具",name:"大屏幕",detail:"实时回放现场画面，正常显示")
        let paper=ArtItem(kind:"道具",name:"房契")
        precondition(StillRequest.raisedSlate(slate,"An open @[场记板] fills the foreground."))
        precondition(StillRequest.raisedSlate(slate,"左侧张开的@[道具｜场记板]"))
        precondition(!StillRequest.raisedSlate(slate,"A closed @[场记板]."))
        precondition(!StillRequest.raisedSlate(paper,"An open @[房契]."))
        var scene=book
        scene.art=[actor,slate,screen,paper]
        scene.parts[0].shots[0].prompt="@[甲]在@[大屏幕]下，前景@[场记板]和@[房契]。"
        scene.parts[0].shots[0].refs=scene.art.map(\.id)
        let req=try StillRequest(scene,0,0,opening,refs:scene.art,version:3)
        let details=req.data["表面与内容"] as? [String]
        precondition(details?.count==3)
        let props=[slate,screen,paper].map{StillLayout.ObjectState(name:$0.name,count:1,location:"背景中间")}
        let layout=StillLayout(frame:0,composition:"全景",people:[person],objects:props,priority:[])
        let text=try req.bind(layout,to:opening,anchor:nil,style:"手绘",exclusions:"").text ?? ""
        precondition(["整块留白","屏内示例画面","露出的纸边"].allSatisfy(text.contains))
        let old=try req.bind(layout,to:opening,anchor:nil,style:"手绘",exclusions:"",legacy:true)
        precondition(old.text?.contains("整块留白")==false && slate.surfaceRule.isEmpty)
        precondition(StillRequest.surface(slate,at:"写有编号",enhanced:true).isEmpty)
        precondition(StillRequest.surface(screen,at:"黑屏",enhanced:true).isEmpty)
        precondition(StillRequest.surface(screen,at:"black screen",enhanced:true).isEmpty)
        precondition(StillRequest.surface(paper,at:"右侧盖章",enhanced:true).isEmpty)
        precondition(StillRequest.surface(screen,at:"",enhanced:false).isEmpty)
    }
    let empty=StillLayout.Person(name:"甲",zone:"左",pose:"站立",hands:"右手空手",outfit:"黑衣")
    let clash=StillLayout(frame:0,composition:"中景",people:[empty],objects:[.init(name:"木枪",count:1,location:"甲右手握持")],priority:[])
    precondition((try? request.bind(clash,to:opening,anchor:nil,style:"手绘",exclusions:""))==nil)
    let ready=try build(0,[person],["木枪","甲"])
    precondition(!request.audience && !Reel.stagedAudience("crew offscreen, applause"))
    var show=book
    show.parts[0].shots[0].openingText="@[甲]持@[木枪]，观众席坐满，座无虚席"
    show.sceneLock=true
    precondition(show.sceneGuide(0,0,capture:true).contains(Reel.audienceRule))
    precondition(!show.sceneGuide(0,0,capture:true).contains("仅允许出镜") && show.sceneGuide(0,0).contains("仅允许出镜"))
    precondition(Reel.stagedAudience("audience silhouettes ring the yard") && Reel.stagedAudience("applauding audience"))
    precondition(!Reel.stagedAudience("from the audience side"))
    precondition(Reel(prompt:"甲在右侧观众席举手机").seatingOnly)
    precondition(!Reel(prompt:"观众席坐满，甲在右侧举手机").seatingOnly)
    let audience=try StillRequest(show,0,0,opening,refs:show.art,version:3)
    let onStage=try audience.bind(ready.layout!,to:opening,anchor:nil,style:"手绘",exclusions:"")
    precondition(audience.audience && onStage.text?.contains(Reel.audienceRule)==true && onStage.text?.contains("画面中只有")==false)
    let locked=ShotPatch(source:UUID(),hash:"test",box:[300,300,400,400],originalLayout:ready.layout)
    precondition(locked.aligns(with:ready.layout) && !locked.aligns(with:nil) && !locked.aligns(with:StillLayout(frame:1,composition:"中景",people:[person],objects:[item],priority:[])))
    precondition(ready.inputs==["/b.png","/a.png"] && ready.text?.contains("画面左")==true)
    // F2.2 提示词：画风在前，人数/件数正面陈述，左右手换成画面方位，排除项不再写名称。
    let fresh=ready.text ?? ""
    precondition(fresh.components(separatedBy:"\n")[1]=="手绘" && fresh.contains("画面中只有甲这1个人") && fresh.contains("可见物件只有：木枪1件") && !fresh.contains("左右手按角色自身方向"))
    precondition(fresh.contains("一只握枪") || fresh.contains("一只手握枪"))
    let facingCam=StillLayout.Person(name:"甲",zone:"左",pose:"面向镜头站立",hands:"右手握枪，左手自然垂下",outfit:"黑衣")
    let camText=try request.bind(StillLayout(frame:0,composition:"中景",people:[facingCam],objects:[item],priority:[]),to:opening,anchor:nil,style:"手绘",exclusions:"本项目画面避免出现：文字").text ?? ""
    precondition(camText.contains("画面左侧的手握枪，画面右侧的手自然垂下") && !camText.contains("文字") && camText.contains("其余表面为干净的素色材质"))
    precondition(camText.contains("木枪 × 1 · 甲画面左侧的手") && camText.contains("一个木质枪头"))
    precondition(StillHands.screen("画面左手边的石头",pose:"面向镜头")=="画面左手边的石头")
    precondition(StillHands.screen("左手远离镜头，在前握杆，右手靠近镜头，在后握杆",pose:"面向画面右")=="远离镜头的手，在前握杆，靠近镜头的手，在后握杆")
    precondition(StillAxis.holder("由甲双手握持，枪尖指向乙",actors:["甲","乙"])=="甲")
    precondition(StillAxis.holder("甲和乙共同握住",actors:["甲","乙"])==nil)
    let pole=ArtItem(kind:"道具",name:"红缨道具长枪")
    let source="右上方为带脊线的叶形金属枪头，左下方圆钝枪尾"
    let reversed="红缨长枪方向与指定相反"
    precondition(StillAxis.reverseSlope(pole,source:source,frame:"tip low right",failure:reversed))
    precondition(!StillAxis.reverseSlope(pole,source:source,frame:"tip high right",failure:reversed))
    precondition(!StillAxis.reverseSlope(pole,source:source,frame:"tip low left",failure:reversed))
    precondition(!StillAxis.reverseSlope(pole,source:source,frame:"tip low right",failure:"仅服装错误"))
    precondition(ArtItem(kind:"道具",name:"红缨道具长枪").singleSpearFrame?.contains("唯一一束红缨")==true)
    let ashPole=ArtItem(kind:"道具",name:"白蜡长枪")
    let bent=StillRequest.structure(ashPole,placement:"横楔在木匾下缘与石阶之间，杆身弯成弓形。",objects:[ashPole.name]) ?? ""
    precondition(!bent.contains("直杆") && bent.contains("一个叶形枪头") && bent.contains("平钝的杆尾"))
    precondition(StillRequest.structure(ashPole,placement:"平放在石阶上",objects:[ashPole.name])==ashPole.singleSpearFrame)
    let blankPlaque=ArtItem(kind:"道具",name:"木匾")
    precondition(StillRequest.structure(blankPlaque,placement:"题字区留空",objects:["木匾","白蜡长枪"])?.contains("仅此一块")==true)
    precondition(StillRequest.structure(blankPlaque,placement:"题字区留空",objects:["木匾","店招"])==nil)
    precondition(StillRequest.structure(blankPlaque,placement:"名号清晰",objects:["木匾"])==nil)
    for name in ["双头长枪","手枪","枪谱","双尖红缨枪"] {
        precondition(ArtItem(kind:"道具",name:name).singleSpearFrame==nil)
    }
    let oldText=try request.bind(StillLayout(frame:0,composition:"中景",people:[facingCam],objects:[item],priority:[]),to:opening,anchor:nil,style:"手绘",exclusions:"本项目画面避免出现：文字",legacy:true).text ?? ""
    precondition(oldText.contains("左右手按角色自身方向") && oldText.contains("右手握枪") && oldText.contains("本项目画面避免出现：文字"))
    precondition(StillHands.screen("左手持杯",pose:"背对镜头")=="画面左侧的手持杯" && StillHands.screen("左手持杯",pose:"面向画面右")=="远离镜头的手持杯")
    precondition(StillHands.screen("左手持杯，右手空手",pose:"站立")=="一只手持杯，另一只手空手" && StillHands.screen("双手抱胸",pose:"站立")=="双手抱胸")
    precondition(StillHands.positiveExclusions("")==nil)
    let s20=StillFormat.wide2.graph("x",seed:1,steps:20),s99=StillFormat.wide2.graph("x",seed:1,steps:99),s1=StillFormat.wide2.graph("x",seed:1,steps:1)
    func steps(_ g:Obj)->Int? {((g["9"] as? Obj)?["inputs"] as? Obj)?["steps"] as? Int}
    precondition(steps(s20)==20 && steps(s99)==30 && steps(s1)==8 && steps(StillFormat.wide2.graph("x",seed:1))==8)
    let seeds=StillCandidates.seeds(12345,3)
    precondition(seeds.count==3 && seeds[0]==12345 && Set(seeds).count==3 && seeds.allSatisfy{(1...2147483647).contains($0)} && StillCandidates.seeds(12345,3)==seeds)
    let sharp=StillCandidates.Score(people:1,faces:1,sharpness:0.3,expected:1),wrong=StillCandidates.Score(people:2,faces:2,sharpness:0.9,expected:1)
    precondition(StillCandidates.best([wrong,sharp])==1 && StillCandidates.best([nil,nil])==0 && StillCandidates.best([nil,wrong])==1)
    let candidatePrefs=UserDefaults(suiteName:"still-candidates-"+UUID().uuidString)!
    precondition(StillCandidates.count(candidatePrefs)==2);candidatePrefs.set(9,forKey:StillCandidates.key);precondition(StillCandidates.count(candidatePrefs)==3)
    var multi=Project(address:"local",shots:["x"],width:1280,seconds:5,mode:"参考图视频")
    multi.dispatchInfo=ready;multi.videoSeed=777
    multi.planStillCandidates(2)
    precondition(multi.stillSeeds==StillCandidates.seeds(777,2) && multi.stillDone==0)
    func seedOf(_ g:Obj)->Int? {((g["6"] as? Obj)?["inputs"] as? Obj)?["noise_seed"] as? Int}
    precondition(seedOf(multi.boardGraph())==777)
    multi.stillDone=1;precondition(seedOf(multi.boardGraph())==multi.stillSeeds?[1])
    var single=multi;single.stillSeeds=nil;single.planStillCandidates(1);precondition(single.stillSeeds==nil)
    let pictureData=try Data(contentsOf:URL(fileURLWithPath:"Assets/Studio.png"))
    try FileManager.default.createDirectory(at:multi.folder,withIntermediateDirectories:true)
    for k in 0..<2 {try pictureData.write(to:multi.stillCandidate(k))}
    try multi.pickStillCandidate(into:multi.board(0))
    precondition(FileManager.default.fileExists(atPath:multi.board(0).path) && multi.stillPick?.hasPrefix("选用候选")==true && multi.stillSeeds!.contains(multi.videoSeed!))
    precondition(multi.stillReserve==nil)
    try Data(contentsOf:URL(fileURLWithPath:"Assets/Studio-0.4-preview.png")).write(to:multi.stillCandidate(1))
    multi.stillDone=2;multi.boardReady=true
    try multi.pickStillCandidate(into:multi.board(0))
    var wardrobeJob=multi
    var outfit=ArtItem(kind:"造型",name:"甲·白衣")
    let lookURL=multi.stillCandidate(0)
    outfit.image=lookURL
    wardrobeJob.checkedReferences=[actor.id,outfit.id]
    wardrobeJob.picture=actor.image?.path
    wardrobeJob.extraPictures=[lookURL.path]
    wardrobeJob.imageSeals=[lookURL.path:try PictureReview.hash(lookURL)]
    let dressed=Reel(prompt:"@[甲] 穿 @[甲·白衣]",refs:[actor.id,outfit.id])
    let beforeWardrobe=wardrobeJob.dispatchInfo?.inputs
    let testedAssets=[actor,outfit]
    var reviewImages=[actor.image!]
    let lookNotes=StillWardrobe.supplement(wardrobeJob,shot:dressed,assets:testedAssets,images:&reviewImages)
    precondition(lookNotes.first?.contains("第2张")==true && reviewImages==[actor.image!,lookURL] && wardrobeJob.dispatchInfo?.inputs==beforeWardrobe)
    var undecided=dressed
    var dress2=ArtItem(kind:"造型",name:"甲·红衣");dress2.image=multi.stillCandidate(1)
    undecided.refs.append(dress2.id);undecided.prompt+=" @[甲·红衣]"
    precondition(StillWardrobe.selected("甲",from:testedAssets+[dress2],in:undecided)==nil)
    var implied=dressed
    implied.prompt="@[甲] stands at left.\n[0%] The door opens."
    precondition(StillWardrobe.selected("甲",from:testedAssets,in:implied)?.id==outfit.id)
    implied.refs.append(dress2.id)
    precondition(StillWardrobe.selected("甲",from:testedAssets+[dress2],in:implied)==nil)
    implied.refs.removeLast()
    implied.prompt+=" [50%] She changes into @[甲·白衣]."
    precondition(StillWardrobe.selected("甲",from:testedAssets,in:implied)==nil)
    precondition(StillWardrobe.selected("甲",from:testedAssets,in:implied,at:110)?.id==outfit.id)
    implied.prompt="@[甲] stands at left.\n[0%] She puts on a jacket."
    precondition(StillWardrobe.selected("甲",from:testedAssets,in:implied)==nil)
    implied.prompt="@[甲] stands at left."
    implied.assetDetails=[actor.id:"改用本镜专属服装"]
    precondition(StillWardrobe.selected("甲",from:testedAssets,in:implied)==nil)
    var limited=[URL](repeating:actor.image!,count:6)
    precondition(StillWardrobe.supplement(wardrobeJob,shot:dressed,assets:testedAssets,images:&limited).isEmpty && limited.count==6)
    wardrobeJob.imageSeals=[lookURL.path:"changed"]
    precondition(StillWardrobe.supplement(wardrobeJob,shot:dressed,assets:testedAssets,images:&reviewImages).isEmpty)
    print("PASS still review scopes the actual H3 wardrobe by actor and verified digest")
    let reserve=multi.stillReserve!
    let fail=Inspection(verdict:"fail",reason:"构图",correction:"",issues:["framing"])
    var uncertain=fail;uncertain.verdict="uncertain"
    var manual=fail;manual.strategy="manual"
    multi.imageSeals=[multi.board(0).path:reserve.primaryHash]
    for skipped in [uncertain,manual] {
        let changed=try multi.tryAlternateStill(skipped,reviewed:reserve.primaryHash)
        precondition(!changed && multi.stillReserve==reserve)
    }
    var restored=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(multi))
    let changed=try restored.tryAlternateStill(fail,reviewed:reserve.primaryHash)
    precondition(changed && restored.imageSeals?.isEmpty==true && restored.stillReserve==nil)
    let replaced=try PictureReview.hash(restored.board(0))
    precondition(replaced==reserve.alternateHash && restored.videoSeed==restored.stillSeeds?[reserve.alternate])
    let repeated=try restored.tryAlternateStill(fail,reviewed:replaced)
    precondition(!repeated)
    do {_=try multi.tryAlternateStill(fail,reviewed:reserve.primaryHash);preconditionFailure()}catch let issue as Issue {precondition(issue.text.contains("已更改"))}
    print("PASS F2.2 still prompt rewrite, legacy prompt, step clamp and candidate seeds")
    precondition((try? build(1,[person],[]))==nil && (try? build(0,[person,person],[]))==nil)
    precondition((try? build(0,[],[]))==nil && (try? build(0,[person],["乙"]))==nil)
    var fix=QualityRepair(Inspection(verdict:"fail",reason:"道具",correction:"",issues:["prop"]),attempt:1,steps:nil,board:true)!
    fix.rejectedStage = .middle;fix.rejectedIndex=30;fix.rejectedTimeline=Evo.hash(shot.captureOnly.framePrompt+String(shot.end))
    shot.qcRepair=fix
    precondition(book.station(shot)?.span.contains(30)==true)
    shot.prompt+="变化"
    precondition(book.station(shot)==nil)
    print("PASS F2.2 input scope, frame lock, rollback, reference order, rejection and stale timeline")
    precondition(FlowVersions.label(7)=="W1.6.1" && FlowVersions.names.count==FlowVersions.notes.count)
    var invalid=Project(address:"local",shots:["test"],width:1280,seconds:5,mode:"参考图视频")
    invalid.dispatchInfo=ShotDispatch(mode:"参考图视频",reason:"test",draw:.middle,anchorPrior:false,target:nil)
    invalid.middleGuide=EndGuide(file:invalid.board(0),index:24)
    precondition((try? invalid.validateMiddleBinding())==nil)
    invalid.dispatchInfo?.guideIndex=24
    invalid.dispatchInfo?.text="Cinematic opening frame."
    precondition((try? invalid.validateMiddleBinding())==nil)
    var p=Project(address:"local",shots:["<Picture 1> wears <Picture 3> with <Picture 4>"],width:1280,seconds:5,mode:"参考图视频")
    p.picture="a";p.extraPictures=["b","c","d"];p.videoSeed=56;p.flowEdition=3
    p.h3Writing=H3Writing(roles:refs.map(\.kind),names:refs.map(\.name))
    p.shotRoute=ShotRoute(steps:8,reason:"test",family:"Ref2VA")
    let rows=try RefLabReplay.pair(p)
    precondition(rows[0].0.contains("<Subject 3>") && !rows[1].0.contains("<Subject 3>") && rows[1].0.contains("<Picture 3>") && rows[1].0.contains("<Subject 4>"))
    precondition(p.remoteImage==nil && p.h3Writing?.costumeOwner==nil)
    p.recordWorkflow(rows[1].1)
    let copy=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(p))
    precondition(copy.workflowCalls?.last?.flowEdition==3 && copy.workflowCalls?.last?.submittedGraph != nil)
    var spec=H3Writing(roles:["prior","角色","角色","造型","道具"],names:[""]+refs.map(\.name))
    spec.bindCostumes(CaptureCheck(guide:"",prompt:"",refs:refs,fixes:[],risks:[],blockers:[]))
    precondition(spec.costumeOwner==[4:2])
    testPropPlacement(p,a,b,c)
    var archived=p
    let scoped=H3Writing.scopedRole("角色 甲 · 【眉眼】细眉，【常服】黑色短打",actor:"甲",look:"甲·白色练功服")
    archived.checkedReferences=[refs[0].id]
    archived.h3Writing?.scopedRoles=[refs[0].id:scoped]
    var delivered=PromptDelivery(kind:"MiniMaxH3ReferenceToVideo",text:scoped,pictures:[])
    delivered.state = .history
    archived.recordWorkflow(rows[1].1,delivery:delivered)
    let restoredScope=try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(archived))
    precondition(restoredScope.deliveredRoles[refs[0].id]==scoped)
    delivered.state = .sent
    archived.recordWorkflow(rows[1].1,delivery:delivered)
    precondition(archived.deliveredRoles.isEmpty)
    let timed=Reel(prompt:"[0%] 甲走近 [40%] 甲递给乙一把伞 [60%] 乙收伞",end:120)
    precondition(timed.transferCue?.span==48..<72 && timed.crossingCue==nil)
    precondition(Reel(prompt:"[0%] enter [60%] about to clash",end:120).transferCue==nil)
    let before=p.promptForVideo(0)
    p.flowEdition=4
    p.shots=["[0.00s–2.00s] <Picture 1> enters [2.00s–5.00s] hands over <Picture 4>\n对白：秘密"]
    let scripted=p.promptForVideo(0)
    precondition(scripted.contains("Visible action in sequence:") && scripted.contains("hands over <Subject 4>") && !scripted.contains("秘密") && !before.contains("Visible action"))
    p.flowEdition=5;p.h3Writing?.exitPose="pose steady"
    p.middleGuide=EndGuide(file:URL(fileURLWithPath:"/tmp/test"),index:60)
    precondition(p.promptForVideo(0).contains("pose at 2.50s") && p.promptForVideo(0).contains("Final state only: pose steady"))
    print("PASS W1.4 timed positive prompts and W1.5 transfer contact with exit pose")
    print("PASS workflow pin rollback, instant priority, outfit binding, guide offset, graph archive and isolated Ref2VA")
}

import CoreImage
private func testScreenReplay()async throws {
    let set=ScreenReplay.clean("@[监视器] at screen left shows @[木匾] in reverse playback, beside @[赵凯].\n[0%] @[赵凯] stops playback.",names:["木匾"],display:"监视器")
    precondition(set.contains("@[监视器] at screen left displays solid magenta") && set.contains("@[赵凯]") && !set.contains("木匾"))
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    defer{try? FileManager.default.removeItem(at:folder)}
    func fixture(_ name:String,_ plate:Bool)async throws->URL {
        let url=folder.appendingPathComponent(name+".mp4")
        let writer=try AVAssetWriter(outputURL:url,fileType:.mp4)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:512,AVVideoHeightKey:288])
        let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:512,kCVPixelBufferHeightKey as String:288])
        writer.add(input);precondition(writer.startWriting());writer.startSession(atSourceTime:.zero)
        let ctx=CIContext()
        for n in 0..<24 {
            while !input.isReadyForMoreMediaData {try await Task.sleep(for:.milliseconds(3))}
            var raw:CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil,adaptor.pixelBufferPool!,&raw)
            let color=CIImage(color:n<12 ? .red:.blue)
            let img=CIImage(color:CIColor(red:1,green:0,blue:1)).cropped(to:CGRect(x:40,y:120,width:200,height:110)).composited(over:CIImage(color:.black))
            ctx.render(plate ? img:color,to:raw!)
            precondition(adaptor.append(raw!,withPresentationTime:CMTime(value:Int64(n),timescale:24)))
        }
        input.markAsFinished();await writer.finishWriting();precondition(writer.status == .completed)
        return url
    }
    let src=try await fixture("source",false),plate=try await fixture("plate",true)
    let plan=ScreenReplay(source:src,take:UUID(),start:0,end:24,freeze:12,objects:["木匾"])
    let result=try await plan.composite(plate)
    let gen=AVAssetImageGenerator(asset:AVURLAsset(url:result))
    gen.requestedTimeToleranceBefore = .zero;gen.requestedTimeToleranceAfter = .zero
    for n in [0,11,20] {
        let img=CIImage(cgImage:try await gen.image(at:CMTime(value:Int64(n),timescale:24)).image)
        var pixel=[UInt8](repeating:0,count:4)
        CIContext().render(img,toBitmap:&pixel,rowBytes:4,bounds:CGRect(x:100,y:190,width:1,height:1),format:.RGBA8,colorSpace:CGColorSpaceCreateDeviceRGB())
        precondition(pixel[n==0 ? 2:0]>200 && pixel[n==0 ? 0:2]<40)
    }
    let plain=CIImage(color:.black).cropped(to:CGRect(x:0,y:0,width:512,height:288))
    precondition((try? ScreenReplay.corners(plain,CIContext()))==nil)
    let panel=CGRect(x:40,y:120,width:200,height:110)
    let dark=CIImage(color:CIColor(red:0.58,green:0.04,blue:0.55)).cropped(to:panel).composited(over:plain)
    let hand=CIImage(color:.yellow).cropped(to:CGRect(x:218,y:155,width:42,height:19)).composited(over:dark)
    let ctx=CIContext()
    let path=try ScreenReplay.corners(hand,ctx)
    let shifted=path.map{CGPoint(x:$0.x+26,y:$0.y)}
    let prev=path.map{CGPoint(x:$0.x+14,y:$0.y)}
    try ScreenReplay.verifyTrack(shifted,first:path,previous:prev,width:512)
    precondition((try? ScreenReplay.verifyTrack(shifted,first:path,previous:path,width:512))==nil)
    let plateWithHand=ScreenReplay.keyed(CIImage(color:.blue).cropped(to:panel),over:hand)
    var handPixel=[UInt8](repeating:0,count:4)
    ctx.render(plateWithHand,toBitmap:&handPixel,rowBytes:4,bounds:CGRect(x:222,y:162,width:1,height:1),format:.RGBA8,colorSpace:CGColorSpaceCreateDeviceRGB())
    precondition(handPixel[0]>240 && handPixel[1]>240 && handPixel[2]<15)
    precondition(!ScreenReplay.requested("看电视，查看手机聊天记录"))
    print("PASS reverse playback, freeze, empty screen rejection")
}

@MainActor private func testPictureDecisions()async throws {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:dir)}
    let image=dir.appendingPathComponent("candidate.png")
    let data=try Data(contentsOf:URL(fileURLWithPath:"Assets/Studio.png"))
    try data.write(to:image)
    let digest=try PictureReview.hash(image),s=Studio(),d=Director()
    let rejected=PictureResult(verdict:"fail",reason:"判为错手",issues:["limbs"],identityScore:76)
    for kind in ["角色","造型","道具","场景"] {
        let item=ArtItem(kind:kind,name:"测试",detail:"单张候选",imageIssue:"待处理")
        var book=Drama(parts:[Chapter(shots:[Reel(scene:"街道",prompt:"挥手",refs:[item.id])])],art:[item])
        let visual=book.portraitTarget(item).map{"目标画风（独立核对） "+$0.text} ?? book.style
        let context=["测试",item.reviewLine,visual,"1"].joined(separator:"\n")
        let check=PictureReview(id:item.id,file:image,digest:digest,context:context,anchors:[],model:"test",result:rejected)
        book.checks=[check]
        let id=book.parts[0].shots[0].id
        let old=PictureReview(id:id,file:image,digest:digest,context:"关键帧 · 第 187 帧",anchors:[],model:"test",result:rejected)
        let history=ShotImageHistory(id,checks:[check,old,old],excluding:[])
        precondition(history.rows==[old] && ShotImageHistory.label(old)=="第 187 帧 · 图片初检未过")
        precondition(ShotImageHistory(id,checks:[old],excluding:[digest]).rows.isEmpty)
        guard let choice=book.assetChoice(item.id) else{throw Issue("缺少验收入口 "+kind)}
        var changed=book;changed.art[0].version+=1
        precondition((try? changed.decideAsset(choice))==nil)
        changed=book;changed.art[0].pendingImage=UUID()
        precondition((try? changed.decideAsset(choice))==nil)
        try book.decideAsset(choice)
        d.book=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(book))
        let result=try await d.inspectPicture(s,d.book.art[0],style:book.style)
        guard result.approved,d.book.art[0].image==image,d.book.lastCheck(item.id)?.manuallyAdmitted==true,
              d.book.lastCheck(item.id)?.result==rejected,d.book.checks?.first==check,
              let accepted=d.book.assetChoice(item.id) else{throw Issue("未保留独立验收 "+kind)}
        try book.decideAsset(accepted)
        precondition(book.art[0].image==nil && book.lastCheck(item.id)?.admitted==false)
        changed=book;changed.art[0].locked=true
        precondition((try? changed.decideAsset(changed.assetChoice(item.id)!))==nil)
    }
    var story=Drama(parts:[Chapter(shots:[Reel(scene:"街道",prompt:"测试"),Reel(scene:"街道",prompt:"测试")])])
    for (slot,index) in [(FrameDecision.Slot.first,0),(.middle,60),(.last,119)] {
        let row=story.frameDecision(0,0,slot:slot,index:index,file:image,digest:digest,reason:"错手")
        story.storeFrame(row)
        try story.decideFrame(row,0,0,jobs:[])
        guard let ok=try story.approvedFrame(0,0,slot:slot,index:index,file:image),
              try story.approvedFrame(0,1,slot:slot,index:index)==nil,
              try story.approvedFrame(0,0,slot:slot,index:index+1)==nil,
              try story.approvedFrame(0,0,slot:slot,index:index,file:dir)==nil else{throw Issue("误放行其他帧")}
        precondition((try? story.decideFrame(row,0,0,jobs:[]))==nil)
        try Data([1,2,3]).write(to:image)
        do {_=try story.approvedFrame(0,0,slot:slot,index:index);preconditionFailure("改图未拦截")}catch{}
        try data.write(to:image)
        if slot == .first {
            d.book=story
            let report=try await d.check(s,0,0,board:image)
            precondition(report.approved && d.book.parts[0].shots[0].manualOK==nil)
        }
        try story.decideFrame(ok,0,0,jobs:[])
        precondition(story.parts[0].shots[0].boundImage(slot)==nil)
    }
    print("PASS independent manual image decisions, exact scope, retained verdict, bound slots and revocation")
}

// Run the actual AddGuide selector with no live writer, cloud or shared project.
// Only the three approved files may reach the sampler, in their original order.
@MainActor private func testManualGuideSequence()async throws {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let original=Project.library
    Project.library=root
    defer {Project.library=original;try? FileManager.default.removeItem(at:root)}
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    let d=Director(),s=Studio()
    s.key="mock";s.testWriter=try Client("http://127.0.0.1:1","");s.selectWriter("deepseek-flash")
    let item=ArtItem(kind:"角色",name:"阿晴",image:root.appendingPathComponent("0.png"))
    let r=Reel(scene:"小院",prompt:"[0%] 阿晴沿路走动 [50%] 走向门边",refs:[item.id])
    var b=Drama(parts:[Chapter(shots:[r])],art:[item])
    let indices=[0,60,119]
    var files=[URL]()
    for (j,index) in indices.enumerated() {
        let file=root.appendingPathComponent("\(j).png")
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:128,pixelsHigh:72,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:32)!
        for y in 0..<72 {for x in 0..<128 {
            let p=bitmap.bitmapData!.advanced(by:y*bitmap.bytesPerRow+x*4)
            let shade:UInt8=((x+j*3)%16)<8 ? 60:190
            p[0]=shade;p[1]=shade;p[2]=shade;p[3]=255
        }}
        try bitmap.representation(using:.png,properties:[:])!.write(to:file)
        let row=b.frameDecision(0,0,slot:.motion,index:index,file:file,digest:try PictureReview.hash(file),reason:"原结论")
        b.storeFrame(row)
        try b.decideFrame(row,0,0,jobs:[])
        files.append(file)
    }
    let points=indices.map{MotionPoint(index:$0,span:$0..<($0+1),rank:0,required:true)}
    let plan=MotionRepair(source:nil,signature:b.fingerprint(0,0),report:Inspection(verdict:"uncertain",reason:"首拍",correction:""),points:points,style:b.style)
    let folder=b.directory.appendingPathComponent("动作选帧/"+r.id.uuidString)
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let seed=points.map{"\($0.index)-\($0.span)-\($0.phase.rawValue)"}.joined(separator:",")
    let key=Evo.hash(plan.signature+"|"+seed+"|"+r.captureOnly.framePrompt+"|首拍")
    try JSONEncoder().encode(indices).write(to:folder.appendingPathComponent("timing-v3-"+key+".json"))
    d.book=b;d.reviewing=true
    let pins=try await d.prepareMotion(s,plan,view:b,refs:[item],e:0,i:0,original:b.parts[0].shots[0])
    precondition(pins.indices==indices && pins.frames.map(\.file)==files && pins.seals?.count==3)
    precondition(s.jobs.isEmpty && d.book.parts[0].shots[0].manualOK==nil)
    print("PASS manual AddGuide selections feed exact ordered and sealed files, no video accepted")

    // A request replaces a single unapproved candidate. It may not silently
    // reuse a job, change the other accepted images or grant a video pass.
    let approved=b.frameChoices(0,0,jobs:[])[1]
    precondition((try? b.checkRedraw(approved,0,0,jobs:[]))==nil)
    try b.decideFrame(approved,0,0,jobs:[])
    let pending=b.frameChoices(0,0,jobs:[])[0]
    try b.checkRedraw(pending,0,0,jobs:[])
    let base=GuideRecipe(kind:.board,title:"动作修复 · 小院 · 第 60 帧",sources:[],frame:pending.file,
        style:b.style,target:r.id,shotText:r.framePrompt,prompt:"走向门边",width:1280,height:720,
        seed:1,qwen:QwenStill(nil,avoid:[]),motionKey:"manual-test")
    let fresh=try base.redraw(pending,jobs:[])
    let note="人物靠右，左手扶门。\n只保留一把纸伞。"
    let request=RedrawInput(base:base,hashes:[pending.digest],note:note)
    let edit=try base.redraw(pending,jobs:[],supplement:note)
    let graph=try edit.graph(["原图.png"])
    precondition(PromptDelivery.fields(graph,"4")?["prompt"] as? String==request.prompt)
    precondition(PromptDelivery.fields(graph,"18")?["value"] as? String==base.qwen?.negative)
    precondition(edit.prompt.contains(note) && edit.prompt.hasSuffix(base.prompt) && edit.qwen==base.qwen)
    let localEdit=try base.redraw(pending,jobs:[],supplement:note,local:true)
    let localGraph=try localEdit.graph(["当前帧.png"])
    precondition(localEdit.files==[pending.file] && localEdit.sources.isEmpty && localEdit.prompt.contains(note))
    precondition(!localEdit.prompt.contains(base.prompt) && localEdit.qwen==base.qwen)
    precondition(PromptDelivery.fields(localGraph,"4")?["prompt"] as? String==base.redrawPrompt(note,local:true))
    precondition((try? base.redraw(pending,jobs:[],supplement:" \n",local:true))==nil)
    precondition(localEdit.motionSourceKey==edit.motionSourceKey && localEdit.motionKey != edit.motionKey)
    precondition(fresh.prompt==base.prompt && base.redrawPrompt(" \n ")==fresh.prompt)
    precondition((try? request.check(RedrawInput(base:base,hashes:["changed"])))==nil)
    d.book=b
    let line=d.productionLine
    line.paused=true
    try line.submit(.redraw(pending,0,0,request),d,s)
    let summary=Issue.deferred("本批结束",project:b.id)
    precondition(!line.canContinueRedraws(after:summary,book:b))
    line.paused=false
    precondition(line.canContinueRedraws(after:summary,book:b))
    precondition(!line.canContinueRedraws(after:Issue("本批结束"),book:b))
    precondition(!line.canContinueRedraws(after:Issue.deferred("本批结束",project:UUID()),book:b))
    line.paused=true
    var historical=Project(address:"",shots:["历史镜头"],width:1280,mode:"分镜视频")
    historical.receipt=UUID().uuidString
    let historicalSummary=Issue.deferred("本批结束",project:b.id,priorReceipts:[historical.receiptKey])
    precondition(historicalSummary.canYield(b,receipts:[historical]))
    precondition(!historicalSummary.canYield(b,receipts:nil))
    precondition(!summary.canYield(b,receipts:[historical]))
    historical.flowProject=b.id
    precondition(!historicalSummary.canYield(b,receipts:[historical]))
    historical.flowProject=nil
    historical.receipt=UUID().uuidString
    precondition(!historicalSummary.canYield(b,receipts:[historical]))
    print("PASS unrelated original receipt leaves queued redraws independent without clearing a job")
    let reviewOrder=ProductionOrder(b,.work(.guides(SingleCapture(b,0,0),b.frameScope(0,0))))
    try line.append(reviewOrder)
    precondition(!line.canContinueRedraws(after:summary,book:b))
    line.paused=false
    precondition(line.canContinueRedraws(after:summary,book:b))
    line.paused=true
    line.cancel(reviewOrder.id)
    print("PASS saved batch holds yield to same-project redraws plus guide reviews and respect pause")
    precondition(line.containsFrame(pending) && line.containsFrame(approved) && !line.containsFrame(b.frameChoices(0,0,jobs:[])[1]))
    precondition((try? line.submit(.redraw(pending,0,0,request),d,s))==nil)
    line.cancel(line.pending[0].id)
    precondition(!line.containsFrame(pending))
    let front=try PictureReview.hash(files[0])
    try line.submit(.views(item,.left,front,nil),d,s)
    try line.submit(.views(item,.profile,front,nil),d,s)
    line.paused=false
    precondition(!line.canContinueRedraws(after:summary,book:b))
    line.paused=true
    precondition((try? line.submit(.views(item,.left,front,nil),d,s))==nil)
    precondition((try? line.submit(.views(item,nil,front,nil),d,s))==nil)
    precondition((try? line.submit(.views(item,.right,"bad digest",nil),d,s))==nil)
    for order in line.pending {line.cancel(order.id)}
    line.paused=false
    print("PASS distinct portrait angles queue independently, duplicate angles and stale front rejected")
    print("PASS manual redraw preview matches both Qwen nodes, blank default, digest and queue guards")
    precondition(fresh.seed != base.seed && fresh.motionKey != base.motionKey && fresh.motionEdit)
    precondition((try? base.redraw(approved,jobs:[]))==nil)
    var job=Project(address:"",shots:[fresh.prompt],width:b.width,mode:fresh.kind.rawValue)
    job.guideRecipe=fresh;job.receipt="in-flight"
    precondition((try? base.redraw(pending,jobs:[job]))==nil)
    job.receipt=nil
    precondition((try? base.redraw(pending,jobs:[job]))==nil)
    let pinned=try MotionPoint.pin([points[0],MotionPoint(index:57,span:49..<70,rank:3,required:true),points[2]],to:[60])
    precondition(pinned.map(\.index)==indices && (try? MotionPoint.pin(points,to:[61]))==nil)
    let copy=root.appendingPathComponent("new.png")
    try FileManager.default.copyItem(at:pending.file,to:copy)
    precondition((try? b.recordRedraw(pending,0,0,file:copy,digest:pending.digest,reason:"重复"))==nil)
    // Preserve a distinct, decodable candidate and the original in separate files.
    var bytes=try Data(contentsOf:copy)
    bytes.append(0)
    try bytes.write(to:copy)
    try b.recordRedraw(pending,0,0,file:copy,digest:PictureReview.hash(copy),reason:"待初检",supplement:note)
    let saved=try JSONDecoder().decode(Drama.self,from:JSONEncoder().encode(b))
    let choices=saved.frameChoices(0,0,jobs:[])
    precondition(choices[0].redrawNote==note && choices.dropFirst().allSatisfy{$0.redrawNote==nil})
    var heldContact=FrameDecision(project:pending.project,shot:pending.shot,slot:.motion,index:pending.index,
                              file:pending.file,digest:pending.digest,reason:"姿势核验 · 接触待核对",scope:pending.scope)
    let contactPoint=MotionPoint(index:pending.index,span:pending.index..<(pending.index+1),rank:3,required:true,phase:.contact)
    func candidate(_ v:FrameDecision,_ point:MotionPoint)->Bool{
        v.recheckContact(project:pending.project,shot:pending.shot,scope:pending.scope,point:point)
    }
    precondition(candidate(heldContact,contactPoint))
    var otherPhase=contactPoint
    otherPhase.phase = .release
    precondition(!candidate(heldContact,otherPhase))
    heldContact.scope+="changed"
    precondition(!candidate(heldContact,contactPoint))
    heldContact.scope=pending.scope
    heldContact.accepted=true
    precondition(!candidate(heldContact,contactPoint))
    print("PASS contact candidate matched on exact frame, phase, file and scope without inheriting approval")
    let redraw=choices[0]
    let same=try redraw.reviewSupplement(for:copy,index:redraw.index)
    let brief=MotionGoal.pictureBrief("原定构图",supplement:same)
    precondition(brief==MotionGoal.pictureBrief("原定构图",supplement:note))
    precondition(brief.contains("原定构图") && brief.contains(note) && !MotionGoal.sideAudit(brief).isEmpty)
    precondition(MotionGoal.pictureBrief("原构图",supplement:" \n")=="原构图")
    precondition((try? redraw.reviewSupplement(for:copy,index:redraw.index+1))=="")
    precondition((try? redraw.reviewSupplement(for:pending.file,index:redraw.index))=="")
    var acceptedCopy=redraw
    acceptedCopy.accepted=true
    precondition((try? acceptedCopy.reviewSupplement(for:copy,index:redraw.index))=="")
    try (bytes+Data([1])).write(to:copy)
    precondition((try? redraw.reviewSupplement(for:copy,index:redraw.index))==nil)
    try bytes.write(to:copy)
    precondition((try? redraw.keepRedraw(after:pending.digest,previousFailures:[pending.digest],index:redraw.index))==true)
    precondition((try? redraw.keepRedraw(after:pending.digest,previousFailures:[],index:redraw.index))==false)
    precondition((try? redraw.keepRedraw(after:pending.digest,previousFailures:[pending.digest],index:redraw.index+1))==false)
    precondition((try? acceptedCopy.keepRedraw(after:pending.digest,previousFailures:[pending.digest],index:redraw.index))==false)
    precondition((try? redraw.keepRedraw(after:pending.digest,previousFailures:[],index:redraw.index,passedStill:true,failedCorrection:true))==true)
    precondition((try? redraw.keepRedraw(after:pending.digest,previousFailures:[],index:redraw.index,passedStill:true))==false)
    precondition((try? redraw.keepRedraw(after:pending.digest,previousFailures:[],index:redraw.index,failedCorrection:true))==false)
    print("PASS saved redraw keeps its own rejection over failed receipt replay or regressed correction")
    print("PASS frame redraw and group review share evidence only for the exact replacement")
    precondition(choices.count==3 && choices[0].redrawn==true && choices[0].file==copy && !choices[0].accepted)
    precondition(choices.dropFirst().allSatisfy(\.accepted) && (try? saved.checkRedraw(pending,0,0,jobs:[]))==nil)
    try pending.verify()
    try b.decideFrame(choices[0],0,0,jobs:[])
    d.book=b
    let next=try await d.prepareMotion(s,plan,view:b,refs:[item],e:0,i:0,original:b.parts[0].shots[0])
    precondition(next.frames.map(\.file)==[files[0],copy,files[2]] && s.jobs.isEmpty)
    print("PASS explicit AddGuide redraw, receipt guard, replacement scope, approval and original retained")
}

private func testRehearsal()throws {
    let previous=Reel(prompt:"In the yard.\n[0%] @[教练] steps aside, right hand empty at her side.")
    let crossing=Reel(prompt:"On the right, @[教练] stands. Her empty left palm extends forward. In her right fist one short wooden @[短棍] hovers above the pale shaft. A @[铃铛] hangs from her belt.\n[0%] @[教练] lowers her left palm and taps the spear shaft twice with the stick in her right hand. [60%] Both stop.",end:240)
    let repaired=ActionRehearsal(crossing,previous:previous).shot
    precondition(repaired.openingText.contains("right hand is open") && repaired.movementText.contains("draws the stick"))
    var pair=crossing
    pair.prompt="On the left, @[学员] crouches facing right. "+crossing.prompt
    let prepared=ActionRehearsal(pair,previous:previous).shot
    precondition(prepared.openingText.contains("crouches facing right") && prepared.openingText.contains("within reach"))
    precondition(!prepared.openingText.contains("opposite side from the bell"))
    precondition(ActionRehearsal(crossing).shot==crossing)
    precondition(ActionRehearsal(repaired,previous:previous).shot==repaired)
    let text="At a closed gate.\n[0%] A keeps @[藤盾] tight on her right arm, grips one door leaf in each hand and pulls both doors open. [50%] She looks back.\n对白：开门。"
    let r=Reel(prompt:text,end:240)
    let plan=ActionRehearsal(r)
    precondition(plan.shot.prompt.contains("free left hand") && plan.shot.prompt.contains("one leaf at a time"))
    precondition(plan.shot.dialogueNote==r.dialogueNote && r.prompt==text)
    precondition(ActionRehearsal(plan.shot).notes.isEmpty)
    var fixed=r
    fixed.middleGuide=EndGuide(file:URL(fileURLWithPath:"/test-guide.png"),index:60)
    precondition(ActionRehearsal(fixed).shot==fixed)
    let cut=Reel(prompt:text.replacingOccurrences(of:"pulls both doors open",with:"never pulls both doors open"))
    precondition(ActionRehearsal(cut).shot==cut)
    let hug=Reel(prompt:"Two people.\n[0%] A closes both open hands around the shaft. [40%] B lets go of the spear with both hands and lunges forward. [75%] A wraps both arms around B. The released spear drops onto the dry bricks and settles flat.",end:240)
    let act=ActionRehearsal(hug).shot
    let beats=try ShotCues.intervals(act.framePrompt,end:act.end)
    precondition(beats[1].text.contains("opens both hands") && beats[2].text.contains("rests flat") && !act.prompt.contains("drops onto"))
    precondition(ActionRehearsal(act).notes.isEmpty)
    print("PASS action rehearsal preserves timing, pins, dialogue and frees hands before contact")
}

private func testExchangeGuides()throws {
    let r=Reel(prompt:"@[演员甲] in front of @[演员乙].\n[0%] Both wait. [30%] She turns to @[演员乙] and asks softly. [60%] @[演员乙] answers clearly. [90%] Both leave.\n对白：你是谁？",end:240)
    let a=H3Line(actor:"演员甲",number:1,text:"你是谁？",start:72,end:144,marker:"")
    let b=H3Line(actor:"演员乙",number:2,text:"是我。",start:144,end:216,marker:"")
    let lines=[a,b]
    guard let exchange=DialogueExchange(r,lines:lines) else{throw Issue("对白接续缺失")}
    var stage=ActionRehearsal(r)
    stage.nameSpeaker(exchange)
    precondition(stage.shot.movementText.contains("@[演员甲] turns to @[演员乙]") && stage.shot.dialogueNote==r.dialogueNote)
    let base=try MotionPoint.plan(r),anchors=exchange.anchors(base)
    precondition(anchors.map(\.index)==[0,108,180,239])
    precondition(anchors[1].probes.allSatisfy{(72..<144).contains($0)})
    precondition(anchors[2].probes.allSatisfy{(144..<216).contains($0)})
    precondition(MotionPoint.adjusted(anchors,by:[0,108,141,239])==nil)
    let goal=try MotionGoal(stage.shot,at:180,assets:[],phase:.movement,exchange:exchange)
    precondition(goal.detail.contains("演员乙在说话") && goal.feedbackTarget.contains("演员甲是听者"))
    precondition(exchange.note(at:239).isEmpty)
    var protected=base;protected[1].phase = .contact
    precondition(exchange.anchors(protected).map(\.index)==base.map(\.index))
    var silent=r;silent.prompt=silent.prompt.replacingOccurrences(of:"answers clearly",with:"answers offscreen")
    precondition(DialogueExchange(silent,lines:lines)==nil)
    precondition(DialogueExchange(r,lines:[b,a])==nil && DialogueExchange(r,lines:[a])==nil)
    print("PASS question and reply stay in separate speech windows without replacing contact")
}

private func testDisplayInsert()throws {
    let screen=ArtItem(kind:"道具",name:"监视器")
    let staff=ArtItem(kind:"道具",name:"木棍")
    let refs=[screen,staff]
    var r=Reel(prompt:"@[监视器] stands at left with frozen playback.\n[0%] She drags a crop box across @[监视器]; the image shrinks to a hand gripping @[木棍], playback frozen. [50%] She turns away.")
    r.refs=refs.map(\.id)
    let start=try MotionGoal(r,at:0,assets:refs)
    let later=try MotionGoal(r,at:85,assets:refs)
    precondition(start.admits(screen) && !start.admits(staff))
    precondition(start.detail.contains("显示区") && !start.detail.contains("木棍"))
    precondition(later.detail.contains("木棍只属于监视器"))
    let performer=ArtItem(kind:"角色",name:"小满")
    let set=[screen,performer]
    var live=Reel(prompt:"@[监视器] sits lower-left, still showing the frozen cropped hand.\n[0%] The screen switches from the frozen cropped hand to @[小满]'s dust-streaked face and bright eyes. [30%] They talk. [76%] The screen goes black.",end:312,refs:set.map(\.id))
    let startFace=try MotionGoal(live,at:0,assets:set)
    let heldFace=try MotionGoal(live,at:198,assets:set)
    let afterFace=try MotionGoal(live,at:311,assets:set)
    precondition(startFace.screenContent.isEmpty && startFace.detail.contains("cropped hand"))
    precondition(heldFace.screenContent.contains("小满本人的脸部特写") && heldFace.feedbackTarget.contains(heldFace.screenContent))
    precondition(!heldFace.detail.contains("cropped hand") && afterFace.screenContent.isEmpty)
    live.prompt="@[监视器]仍显示裁切的手部特写。[0%] 屏幕从手部特写切换到@[小满]的脸。[30%] 交谈。[75%] 屏幕切回手部。"
    let heldCN=try MotionGoal(live,at:198,assets:set)
    let backCN=try MotionGoal(live,at:311,assets:set)
    precondition(heldCN.screenContent.contains("小满本人") && !heldCN.detail.contains("裁切的手部") && backCN.screenContent.isEmpty)
    let beforeCrop=try MotionGoal(r,at:12,assets:refs)
    precondition(start.frozenGrip.isEmpty && beforeCrop.frozenGrip.isEmpty && later.frozenGrip.contains("只见一只手握着木棍"))
    precondition(!later.detail.contains("边缘截断") && !later.detail.contains("裁切角标"))
    var marked=r
    marked.prompt=marked.prompt.replacingOccurrences(of:"with frozen playback",with:"with frozen playback and tiny crop handles")
    let crop=try MotionGoal(marked,at:85,assets:refs)
    precondition(crop.detail.contains("裁切角标"))
    var replaced=r
    replaced.prompt+=" Playback resumes."
    let next=try MotionGoal(replaced,at:85,assets:refs)
    precondition(next.frozenGrip.isEmpty)
    let recipe=GuideRecipe(kind:.board,title:"修复",sources:[],style:"手绘",target:r.id,shotText:r.prompt,
        prompt:r.prompt,width:1280,height:720,seed:1,motionKey:"frame")
    let fix=PoseEdit(frame:85,diagnosis:"错画",change:"仅重绘说话者的面部与肩膀姿态。",preserve:"演员闭唇；屏内回放与裁切线保留，屏外无实物。")
    func edit(_ issue:String)->GuideRecipe {
        fix.recipe(recipe,file:URL(fileURLWithPath:"/tmp/mock.png"),key:"key",rule:"",rejection:issue,goal:later.feedbackTarget,insert:later.frozenGrip)
    }
    let bad=edit("监视器屏幕只显示山水，未见握棍特写。")
    precondition(bad.prompt.contains(later.frozenGrip) && bad.prompt.contains("演员闭唇") && bad.prompt.contains("屏外无实物"))
    precondition(!bad.prompt.contains("屏内回放与裁切线保留") && !bad.prompt.contains("仅重绘"))
    let actorOnly=edit("监视器旁人物发型不符")
    precondition(actorOnly.motionKey != bad.motionKey && actorOnly.prompt.contains(fix.preserve))
    r.prompt+=" She holds a physical @[木棍]."
    precondition(DisplayInsert(r,refs)==nil)
    let physical=try MotionGoal(r,at:0,assets:refs)
    precondition(physical.admits(staff))
    print("PASS separate playback-only objects from physical props during guide review")
}
