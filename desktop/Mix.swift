import AVFoundation
import Foundation

enum SeriesMix {
    static func time(_ frames:Int)->CMTime {CMTime(value:Int64(frames),timescale:24)}
    static func export(_ source:Drama,_ range:Range<Int>,burn:Bool,root:URL=CutRecord.root)async throws ->URL {
        guard !range.isEmpty,range.lowerBound>=0,range.upperBound<=source.parts.count,
              let size=VideoFormat(rawValue:source.width)?.size else{throw Issue("请核对导出范围与画幅")}
        for e in range {
            for (i,row) in source.parts[e].shots.enumerated() where row.included && row.media?.inspection != nil {
                guard source.acceptedShot(e,i) else{throw Issue("第 \(e+1) 集第 \(i+1) 镜仍需复核，未导出。请先检查候选片与接镜。")}
            }
        }
        let book=try source.conformed(range)
        let scratch=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:scratch)}
        let composition=AVMutableComposition()
        func track(_ type:AVMediaType)throws->AVMutableCompositionTrack {
            guard let t=composition.addMutableTrack(withMediaType:type,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw Issue("无法创建轨道")}
            return t
        }
        let video=try track(.video),sound=try track(.audio),effects=try track(.audio),music=try track(.audio)
        let accents=try track(.audio)
        let original=AVMutableAudioMixInputParameters(track:sound),fx=AVMutableAudioMixInputParameters(track:effects),bgm=AVMutableAudioMixInputParameters(track:music)
        var actors=[String:(AVMutableCompositionTrack,AVMutableAudioMixInputParameters)]()
        func actor(_ id:UUID?,manual:Bool=false)throws->(AVMutableCompositionTrack,AVMutableAudioMixInputParameters){
            let role=book.art.first{$0.id==id}
            let name=role?.name.replacingOccurrences(of:"/",with:"-").replacingOccurrences(of:":",with:"-") ?? "对白"
            let key=id.map{String(name.prefix(32))+"-"+String($0.uuidString.prefix(8))} ?? (manual ? "外部录音":"旁白")
            if let pair=actors[key]{return pair}
            let a=try track(.audio)
            let pair=(a,AVMutableAudioMixInputParameters(track:a))
            actors[key]=pair
            return pair
        }
        var frames=0,instructions=[AVMutableVideoCompositionInstruction](),cues=[Subtitle]()
        var alreadyBurned=Set<UUID>()
        var inkNotes=[String](),verifyInk=[([Int],String,String)]()
        var decisions=Evo.editorial(book,range)
        var manifest=[[String:String]]()
        var sequence=["集序,镜序,段序,成片入帧,成片出帧不含,原片入帧,原片出帧不含,动作,候选编号"]
        func insertAudio(_ url:URL,_ dest:AVMutableCompositionTrack,_ start:CMTime,_ length:CMTime,repeatMusic:Bool)async throws {
            let asset=AVURLAsset(url:url)
            guard let a=try await asset.loadTracks(withMediaType:.audio).first else{throw Issue("音轨不可读 · "+url.lastPathComponent)}
            let ar=try await a.load(.timeRange)
            guard ar.duration.seconds.isFinite,ar.duration.seconds>0.04 else{throw Issue("音频太短")}
            guard repeatMusic || ar.duration.seconds<=length.seconds+0.04 else{throw Issue("配音超过镜头长度，请先裁短配音或延长镜头。")}
            var left=length,at=start
            repeat {
                let take=CMTimeMinimum(ar.duration,left)
                try dest.insertTimeRange(CMTimeRange(start:ar.start,duration:take),of:a,at:at)
                left=CMTimeSubtract(left,take);at=CMTimeAdd(at,take)
            }while repeatMusic && left.seconds>0.00001
        }
        for e in range {
            let part=book.parts[e],begin=time(frames)
            guard part.frames>0 else{throw Issue(part.name+" 没有入选镜头")}
            var windows=[Range<Int>]()
            let assist=part.mixAssist ?? true
            bgm.setVolume(Float(part.musicLevel),at:begin)
            if var url=part.music {
                if source.parts[e].montage != nil && part.musicKey != nil {url=try await SoundStage.score(part,folder:scratch)}
                try await insertAudio(url,music,begin,time(part.frames),repeatMusic:true)
            }
            let indices=part.shots.indices.filter{part.shots[$0].included}
            for i in indices {
                try Task.checkCancellation()
                let (r,decision)=try await book.edit(e,i)
                decisions.append(part.name+" · 镜头 \(i+1) · "+decision)
                let at=time(frames)
                guard let t=r.media,r.start>=0,r.end>r.start,r.end<=r.usableFrames else{throw Issue(part.name+" 第 \(i+1) 镜缺少选片或裁剪范围错误")}
                var trim=0.0
                let label=part.name+" · 剪辑段 "+String(i+1)
                if book.filterInk != false && r.editPiece?.keepInk != true && r.editPiece?.useEmbedded != true {
                    do {
                        let plan=try await CaptionGuard.shared.scan(r,size)
                        inkNotes.append(label+" · "+plan.summary)
                        if plan.blocked {throw Issue(label+" · "+plan.summary+"。若为剧情文字，选择本段「保留剧情文字」。")}
                        trim=plan.cut
                        if trim>0 {verifyInk.append((plan.samples.map{frames+$0-r.start},label,r.caption))}
                    }catch let issue as Issue {throw issue}
                    catch {try Task.checkCancellation();inkNotes.append(label+" · 文字检测不可用，保留原画待复核")}
                }else{inkNotes.append(label+" · 保留原画")}
                let dubbed=r.voice != nil || r.lines?.isEmpty==false
                let gain=r.sourceLevel ?? (dubbed && (r.tightDub==true || (r.tightDub==nil && book.alignSpeech==true && r.editPiece?.locked != true)) ? 0:part.original)
                original.setVolume(Float(gain),at:at)
                let asset=AVURLAsset(url:t.url)
                guard let v=try await asset.loadTracks(withMediaType:.video).first else{throw Issue("视频不可读 · "+t.url.lastPathComponent)}
                let vr=try await v.load(.timeRange)
                let cut=CMTimeRange(start:CMTimeAdd(vr.start,time(r.start)),duration:time(r.frames))
                guard CMTimeRangeGetEnd(cut)<=CMTimeRangeGetEnd(vr) else{throw Issue("镜头长度不足")}
                try video.insertTimeRange(cut,of:v,at:at)
                if let a=try await asset.loadTracks(withMediaType:.audio).first {
                    let overlap=CMTimeRangeGetIntersection(try await a.load(.timeRange),otherRange:cut)
                    if overlap.duration.seconds>0 {try sound.insertTimeRange(overlap,of:a,at:CMTimeAdd(at,CMTimeSubtract(overlap.start,cut.start)))}
                }
                let firstCue=cues.count
                if let c=r.editPiece,c.effect != "无" {
                    let f=try PostAudio.sound(c,scratch)
                    try await insertAudio(f,accents,time(frames+c.hit),time(r.frames-c.hit),repeatMusic:false)
                }
                if let effect=r.effect {
                    fx.setVolume(Float(r.effectVolume ?? 1),at:at)
                    try await insertAudio(effect,effects,at,time(r.frames),repeatMusic:false)
                }
                if let lines=r.lines,!lines.isEmpty {
                    let plan=try book.partsForSpeech(r)
                    guard plan.map(\.key)==lines.map(\.key) else{throw Issue(part.name+" 第 \(i+1) 镜对白已更改，请先更新配音。")}
                    let alignment=try await book.alignedLines(r,lines)
                    if let alignment {decisions.append(contentsOf:alignment.1)}
                    else if book.alignSpeech==true && r.dialogueDelay==nil && r.editPiece?.locked != true {
                        decisions.append("未匹配到可用的开口时段 · 沿用原配音分段，建议试听")
                    }
                    for (number,line) in lines.enumerated() {
                        if let audit=line.audit,try SpeechAudit.digest(line.file) != audit.digest {
                            throw Issue(part.name+" 第 "+String(i+1)+" 镜配音文件已变化，请更新本镜配音。")
                        }
                        let (dest,param)=try actor(line.owner ?? line.who)
                        var window=line.offset..<(line.offset+line.frames)
                        if r.tightDub==true {
                            let duration=try await AVURLAsset(url:line.file).load(.duration).seconds
                            guard duration.isFinite,duration>0,duration<=Double(line.frames)/24+0.04 else{throw Issue("配音超出分配时段，请重新配音")}
                            window=r.speechWindow(line,duration)
                        }
                        if let alignment {window=alignment.0[number]}
                        let start=time(frames+window.lowerBound)
                        let level=book.art.first{$0.id==line.who}?.volume ?? 1
                        param.setVolume(Float(part.voiceLevel*level),at:start)
                        try await insertAudio(line.file,dest,start,time(window.count),repeatMusic:false)
                        let duration=try await AVURLAsset(url:line.file).load(.duration).seconds
                        let end=min(window.upperBound,window.lowerBound+max(1,Int(ceil(duration*24))))
                        windows.append((frames+window.lowerBound)..<(frames+end))
                        let head=alignment==nil ? 0:min(max(0,end-window.lowerBound-1),SpeechTiming.lead(line.file))
                        cues+=PostAudio.captions(line.text,time(frames+window.lowerBound+head).seconds,time(frames+end).seconds,line.file,lead:Double(head)/24)
                    }
                }else if let u=r.voice {
                    let (dest,param)=try actor(r.speakerID,manual:true)
                    var window=0..<r.frames
                    if r.tightDub==true {
                        let duration=try await AVURLAsset(url:u).load(.duration).seconds
                        guard duration.isFinite,duration>0,duration<=Double(r.frames)/24+0.04 else{throw Issue("录音超出本镜")}
                        window=r.speechWindow(DubLine(text:r.caption,file:u,key:"",offset:0,frames:r.frames),duration)
                        cues+=Subtitle.split(r.caption,from:time(frames+window.lowerBound).seconds,to:time(frames+window.upperBound).seconds)
                    }
                    let start=time(frames+window.lowerBound)
                    windows.append((frames+window.lowerBound)..<(frames+window.upperBound))
                    param.setVolume(Float(part.voiceLevel*(book.art.first{$0.id==r.speakerID}?.volume ?? 1)),at:start)
                    try await insertAudio(u,dest,start,time(window.count),repeatMusic:false)
                }
                let base=try await v.load(.preferredTransform)
                let rect=CGRect(origin:.zero,size:try await v.load(.naturalSize)).applying(base).standardized
                let layer=AVMutableVideoCompositionLayerInstruction(assetTrack:video)
                let points=[r.start]+r.moves.map(\.frame).filter{$0>r.start && $0<r.end}+[r.end]
                func transform(_ frame:Int)->CGAffineTransform {
                    let camera=trim>0 ? CameraKey(frame:frame,zoom:1/(1-trim),x:0.5,y:0):r.point(frame)
                    return base.concatenating(camera.transform(rect,size))
                }
                for (a,b) in zip(points,points.dropFirst()) where b>a {
                    let from=transform(a)
                    let to=transform(b)
                    let span=CMTimeRange(start:time(frames+a-r.start),duration:time(b-a))
                    layer.setTransformRamp(fromStart:from,toEnd:to,timeRange:span)
                }
                if r.cutEffect=="淡入",r.frames>=12 {
                    layer.setOpacityRamp(fromStartOpacity:0,toEndOpacity:1,timeRange:CMTimeRange(start:at,duration:time(8)))
                }
                if ((part.fade && i==indices.last) || r.cutEffect=="淡出"),r.frames>=12 {

                    layer.setOpacityRamp(fromStartOpacity:1,toEndOpacity:0,timeRange:CMTimeRange(start:time(frames+r.frames-12),duration:time(12)))
                }
                let ins=AVMutableVideoCompositionInstruction()
                ins.timeRange=CMTimeRange(start:at,duration:time(r.frames));ins.layerInstructions=[layer]
                instructions.append(ins)
                if r.lines?.isEmpty != false,!(r.tightDub==true && r.voice != nil),!r.caption.clean.isEmpty {cues+=Subtitle.split(r.caption,from:at.seconds,to:time(frames+r.frames).seconds)}
                for j in firstCue..<cues.count {
                    if r.editPiece?.useEmbedded==true {alreadyBurned.insert(cues[j].id)}
                    let custom=r.editPiece?.style ?? "继承"
                    cues[j].look=custom=="继承" ? (part.captionLook ?? book.globalCaption):custom
                }
                if let c=r.editPiece {decisions.append("剪辑 · "+c.music+" · "+c.effect+" · "+c.note)}
                manifest.append(["chapter":part.name,"chapterID":part.id.uuidString,"shot":r.id.uuidString,"take":t.id.uuidString,"in":String(r.start),"out":String(r.end),"frame":String(frames),"gain":String(gain),"camera":String(decoding:try JSONEncoder().encode(r.moves),as:UTF8.self)])
                let parts=(try? ShotCues.intervals(part.shots[i].captureOnly.framePrompt,end:part.shots[i].end)) ?? []
                let sections:[(Range<Int>,String)]=parts.isEmpty ? [(r.start..<r.end,r.framePrompt)]:parts.map{($0.span,$0.text)}
                for (j,section) in sections.enumerated(){
                    let a=max(r.start,section.0.lowerBound),b=min(r.end,section.0.upperBound)
                    guard a<b else{continue}
                    var text=ShotCues.plain(section.1).clean.replacingOccurrences(of:"\"",with:"\"\"")
                    if let first=text.first,"=+-@".contains(first) {text="'"+text}
                    let nums=[e+1,i+1,j+1,frames+a-r.start,frames+b-r.start,a,b].map(String.init)
                    sequence.append(nums.joined(separator:",")+",\""+text+"\","+t.id.uuidString)
                }
                frames+=r.frames
            }
            if assist {PostAudio.duck(windows,bgm,Float(part.musicLevel),Int(begin.value)..<frames)}
        }
        let cfg=AVMutableVideoComposition()
        cfg.renderSize=size;cfg.frameDuration=time(1);cfg.instructions=instructions
        let mix=AVMutableAudioMix()
        mix.inputParameters=[original,fx,bgm]+actors.values.map{$0.1}
        var stems=actors.mapValues{$0.0}
        stems["动作音效"]=accents
        stems["原声"]=sound;stems["配乐"]=music;stems["音效"]=effects
        let liveIDs=Set(stems.values.filter{!$0.segments.isEmpty}.map(\.trackID))
        mix.inputParameters=mix.inputParameters.filter{liveIDs.contains($0.trackID)}
        for t in stems.values where t.segments.isEmpty {composition.removeTrack(t)}
        let folder=root.appendingPathComponent(UUID().uuidString),fm=FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        var committed=false
        defer{if !committed{try? fm.removeItem(at:folder)}}
        let master=folder.appendingPathComponent("母版.mp4")
        guard let session=AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetHighestQuality) else{throw Issue("无法创建导出任务")}
        if !mix.inputParameters.isEmpty {session.audioMix=mix}
        session.videoComposition=cfg
        try await session.export(to:master,as:.mp4)
        for (times,label,words) in verifyInk {try await CaptionGuard.shared.verify(master,times,label,words)}
        let title=book.title+" · "+(range.count==1 ? book.parts[range.lowerBound].name:"合集 \(range.lowerBound+1)–\(range.upperBound)")
        let goal=range.map{book.parts[$0].script}.joined(separator:"\n")
        let output=folder.appendingPathComponent("发布版.mp4")
        let base=book.matchTone==true ? try await Tone.render(master,book,range):master
        let overlay=cues.filter{!alreadyBurned.contains($0.id)}
        if burn && !overlay.isEmpty {
            let rendered=try await CutRenderer.render(source:base,poster:nil,title:"",seconds:0,lines:overlay,goal:goal,root:folder)
            try fm.moveItem(at:rendered,to:output)
            try fm.removeItem(at:rendered.deletingLastPathComponent())
        }else{try fm.copyItem(at:base,to:output)}
        let asset=AVURLAsset(url:output)
        guard let track=try await asset.loadTracks(withMediaType:.video).first,
              try await track.load(.naturalSize)==size,
              abs(try await track.load(.timeRange).duration.seconds-time(frames).seconds)<0.043 else{throw Issue("合成画幅或帧数校验失败")}
        if stems.values.contains(where:{!$0.segments.isEmpty}) {
            guard try await !asset.loadTracks(withMediaType:.audio).isEmpty else{throw Issue("音乐或声音轨道丢失")}
        }
        let frame=try await AVAssetImageGenerator(asset:asset).image(at:.zero).image
        try PostSource.jpeg(frame,to:folder.appendingPathComponent("封面.jpg"))
        try Subtitle.srt(cues).write(to:folder.appendingPathComponent("字幕.srt"),atomically:true,encoding:.utf8)
        if book.smartCut==true || book.alignSpeech==true || range.contains(where:{source.parts[$0].montage != nil}) {
            try decisions.joined(separator:"\n").write(to:folder.appendingPathComponent("剪辑决策.txt"),atomically:true,encoding:.utf8)
        }
        try ("\u{feff}"+sequence.joined(separator:"\r\n")).write(to:folder.appendingPathComponent("片段分镜表-24fps.csv"),atomically:true,encoding:.utf8)
        try JSONEncoder().encode(manifest).write(to:folder.appendingPathComponent("时间线.json"),options:.atomic)
        try JSONEncoder().encode(CutRecord(title:title,goal:goal,captions:cues)).write(to:folder.appendingPathComponent("剪辑.json"),options:.atomic)
        if book.exportStems==true {
            let dir=folder.appendingPathComponent("独立音轨")
            try fm.createDirectory(at:dir,withIntermediateDirectories:true)
            let silence=dir.appendingPathComponent("pad.wav")
            try ReferenceMedia.wav(Data(count:32000)).write(to:silence)
            defer{try? fm.removeItem(at:silence)}
            let silenceAsset=AVURLAsset(url:silence)
            guard let pad=try await silenceAsset.loadTracks(withMediaType:.audio).first else{throw Issue("无法对齐音轨")}
            let total=time(frames)
            for (name,source) in stems where !source.segments.isEmpty {
                let sub=AVMutableComposition()
                guard let stem=sub.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid),
                      let padding=sub.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw Issue("创建分轨失败")}
                try stem.insertTimeRange(CMTimeRange(start:.zero,duration:source.timeRange.end),of:source,at:.zero)
                let length=CMTimeMinimum(total,time(12))
                try padding.insertTimeRange(CMTimeRange(start:.zero,duration:length),of:pad,at:CMTimeSubtract(total,length))
                guard let encoder=AVAssetExportSession(asset:sub,presetName:AVAssetExportPresetAppleM4A) else{throw Issue("分轨编码失败")}
                let file=dir.appendingPathComponent(name+".m4a")
                do{try await encoder.export(to:file,as:.m4a)}catch{throw Issue(name+" 分轨编码失败 "+String(describing:error))}
                let duration=try await AVURLAsset(url:file).load(.duration)
                guard abs(duration.seconds-total.seconds)<0.08 else{throw Issue(name+" 分轨时长异常")}
            }
        }
        try await PostCheck.write(output,frames,manifest,cues,folder)
        let report=folder.appendingPathComponent("成片质检.txt")
        let initial=try String(contentsOf:report,encoding:.utf8)
        let heading=inkNotes.contains(where:{$0.contains("待复核")}) ? "画内文字待复核":"画内文字检查"
        let text=initial+"\n\n"+heading+"\n"+inkNotes.joined(separator:"\n").replacingOccurrences(of:"待复检",with:"已复检")
        try text.write(to:report,atomically:true,encoding:.utf8)
        if source.experienceEnabled==true && root==CutRecord.root {
            Evo.note(.edit,folder.lastPathComponent,title,text,text.contains("待复核") ? "待复核":"合成检查通过")
        }
        let musicFlag=range.contains{book.parts[$0].music != nil} ? "配乐":"无配乐"
        let flags=musicFlag+" · "+(burn && !overlay.isEmpty ? "压制字幕":"未新增压制字幕")
        let summary=["智能剪辑工作室 4.46",title,flags,"版本 "+String(folder.lastPathComponent.prefix(8)),"发布版.mp4 可直接预览。母版.mp4 为字幕和色调处理前的混音版。","外部剪辑可导入母版、字幕.srt 和可选独立音轨。分轨为干声，需将母版静音后再混音。","片段分镜表以 24 帧为基准，出帧不含。请先核对成片质检。"]
        try summary.joined(separator:"\n").write(to:folder.appendingPathComponent("交付说明.txt"),atomically:true,encoding:.utf8)
        committed=true
        return output
    }
}
