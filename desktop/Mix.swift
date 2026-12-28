import AVFoundation
import Foundation
import SoundAnalysis

// Work in source time so a trim cannot shift the suppression onto the next shot.
// This classifier detects speech, not language. Only use it where no words are scripted.
enum LocationSpeech {
    struct Window {
        let start:Double,end:Double,score:Double
        var audience:Double=0
    }
    // A sustained audience reaction can have very low speech confidence.
    // A single exertion cry, impact or individual shout is not evidence of a crowd.
    static func exclusions(_ windows:[Window],allowAudience:Bool=false)->[Range<Double>] {
        var cuts=[Range<Double>](),group=[Window]()
        func flush(audience:Bool=false) {
            defer{group.removeAll(keepingCapacity:true)}
            guard let a=group.first,let b=group.last else{return}
            if audience {
                guard group.count>=3,group.contains(where:{$0.audience>=0.78}) else{return}
            }else if group.count<2 && a.score<0.96 {return}
            let lower=max(0,a.start-0.10),upper=b.end+0.15
            cuts.append(lower..<upper)
        }
        for w in windows where w.score>=0.60 {
            if let prev=group.last,w.start-prev.start>0.36 {flush()}
            group.append(w)
        }
        flush()
        if !allowAudience {
            for w in windows where w.audience>=0.45 {
                if let prev=group.last,w.start-prev.start>0.36 {flush(audience:true)}
                group.append(w)
            }
            flush(audience:true)
        }
        var merged=[Range<Double>]()
        for cut in cuts.sorted(by:{$0.lowerBound<$1.lowerBound}) {
            if let old=merged.last,cut.lowerBound<=old.upperBound+0.15 {
                merged[merged.count-1]=old.lowerBound..<max(cut.upperBound,old.upperBound)
            }else{merged.append(cut)}
        }
        return merged
    }
    private final class Observer:NSObject,SNResultsObserving {
        var windows=[Window](),failure:Error?
        func request(_ request:SNRequest,didProduce result:SNResult) {
            guard let c=result as? SNClassificationResult else{return}
            let score=c.classifications.filter{["speech","whispering","chatter"].contains($0.identifier)}.map(\.confidence).max() ?? 0
            let audience=c.classifications.filter{["booing","cheering","crowd"].contains($0.identifier)}.map(\.confidence).max() ?? 0
            windows.append(Window(start:c.timeRange.start.seconds,end:c.timeRange.end.seconds,score:score,audience:audience))
        }
        func request(_ request:SNRequest,didFailWithError error:Error){failure=error}
    }
    static func scan(_ url:URL,allowAudience:Bool=false)async throws->[Range<Double>] {
        try Task.checkCancellation()
        let reader=try SNAudioFileAnalyzer(url:url),observer=Observer()
        let request=try SNClassifySoundRequest(classifierIdentifier:.version1)
        request.windowDuration=CMTime(value:975,timescale:1000)
        request.overlapFactor=0.75
        try reader.add(request,withObserver:observer)
        let finished=await reader.analyze()
        try Task.checkCancellation()
        if let failure=observer.failure {throw failure}
        guard finished,!observer.windows.isEmpty else{throw Issue("未取得有效的声音检测结果")}
        return exclusions(observer.windows.sorted{$0.start<$1.start},allowAudience:allowAudience)
    }
    static func kept(_ overlap:CMTimeRange,excluding cuts:[Range<Double>])->[CMTimeRange] {
        var result=[CMTimeRange](),cursor=overlap.start
        for cut in cuts {
            let start=CMTime(seconds:cut.lowerBound,preferredTimescale:48000)
            let end=CMTime(seconds:cut.upperBound,preferredTimescale:48000)
            guard start<overlap.end,end>cursor else{continue}
            if cursor<start {result.append(CMTimeRange(start:cursor,end:start))}
            cursor=end
        }
        if cursor<overlap.end {result.append(CMTimeRange(start:cursor,end:overlap.end))}
        return result
    }
    struct Plan {
        let kept:[CMTimeRange]
        let note:String?
    }
    static func plan(_ url:URL,overlap:CMTimeRange,origin:CMTime,allowAudience:Bool=false)async throws->Plan {
        do {
            let cuts=try await scan(url,allowAudience:allowAudience)
            let notes=cuts.compactMap { interval -> String? in
                let lo=max(interval.lowerBound,overlap.start.seconds),hi=min(interval.upperBound,overlap.end.seconds)
                guard lo<hi else{return nil}
                return String(format:"%.2f–%.2f 秒",lo-origin.seconds,hi-origin.seconds)
            }
            let note=notes.isEmpty ? nil:"无台词，已静音疑似人声区间（镜内）"+notes.joined(separator:"、")
            return Plan(kept:kept(overlap,excluding:cuts),note:note)
        }catch{
            try Task.checkCancellation()
            return Plan(kept:[],note:"无台词，声音检测不可用，已关闭本段生成原声。保留独立音效。")
        }
    }

    // Keep the original file intact. Both preview and single-shot export use the same time base.
    static func protectedAsset(_ url:URL,allowAudience:Bool=false)async throws->(AVAsset,String?) {
        let asset=AVURLAsset(url:url)
        guard let a=try await asset.loadTracks(withMediaType:.audio).first else{return (asset,nil)}
        let range=try await a.load(.timeRange)
        let plan=try await plan(url,overlap:range,origin:.zero,allowAudience:allowAudience)
        guard let note=plan.note else{return (asset,nil)}
        let composition=AVMutableComposition()
        guard let source=try await asset.loadTracks(withMediaType:.video).first,
              let video=composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw Issue("无法读取画面")}
        let vr=try await source.load(.timeRange)
        try video.insertTimeRange(vr,of:source,at:vr.start)
        video.preferredTransform=try await source.load(.preferredTransform)
        if !plan.kept.isEmpty {
            guard let out=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw Issue("无法创建原声轨")}
            for span in plan.kept {try out.insertTimeRange(span,of:a,at:span.start)}
        }
        return (composition,note)
    }
}

extension Reel {
    var scriptedAudience:Bool {
        let text=prompt+" "+(beat?.purpose ?? "")
        let audible=#"(?i)欢呼|起哄|喝彩|嘘声|群呼|齐声呐喊|人群呐喊|\b(?:cheers?|cheering|boos?|booing|crowd (?:noise|roar|chants?|roars?))\b"#
        let negative=#"(?i)(?:没有|禁止|无|不许|不要|避免|不得|不含)(?:人群|观众)?(?:欢呼|起哄|喝彩|嘘声|群呼|齐声呐喊|呐喊)|\b(?:no|without|avoid) (?:crowd )?(?:cheers?|cheering|booing|roars?|chants?)\b"#
        return text.replacingOccurrences(of:negative,with:"",options:.regularExpression).range(of:audible,options:.regularExpression) != nil
    }
    func guardLocationSound(_ take:Take)->Bool {take.job != nil && caption.clean.isEmpty && !usesGeneratedDub}
    var usesGeneratedDub:Bool {lines?.isEmpty==false || (voice != nil && voiceKey != nil)}
    func originalGain(_ level:Double,aligned:Bool)->Double {
        // Preserve the source for timing analysis, never mix its improvised speech into a generated dub.
        if usesGeneratedDub {return 0}
        let mute=voice != nil && (tightDub==true || (tightDub==nil && aligned && editPiece?.locked != true))
        return sourceLevel ?? (mute ? 0:level)
    }
}

extension Chapter {
    // Only the selected source affects reuse. Include the file number so an
    // atomic replacement of equal size and timestamp is visible too.
    func mixInputs() throws -> [String] {
        var files=[URL]()
        if let music {files.append(music)}
        for shot in shots where shot.included {
            files += [shot.media?.url,shot.effect].compactMap{$0}
            if shot.lines?.isEmpty != false,let voice=shot.voice {files.append(voice)}
            files += (shot.lines ?? []).map(\.file)
        }
        return try files.map{file in
            let a=try FileManager.default.attributesOfItem(atPath:file.path)
            return [file.path,String(describing:a[.systemFileNumber]),String(describing:a[.size]),
                    String((a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)].joined(separator:"|")
        }
    }
    var sourceDialogueShots:[Int] {
        shots.indices.compactMap{i in
            let r=shots[i]
            return r.included && r.media != nil && !r.caption.clean.isEmpty && r.voice==nil &&
                (r.lines ?? []).isEmpty ? i+1:nil
        }
    }
}

enum DialogueCheck {
    // Read-only audit, including when editorial locks suppress auto placement.
    static func review(_ shot:Reel,_ i:Int,role:ArtItem?,at onset:Int,span:Range<Int>?)->String? {
        let rows=shot.speechLines
        guard rows.indices.contains(i),!SpeechTiming.offscreen(rows[i]),role?.kind=="角色" else{return nil}
        let pin=shot.vocalFrame(i)
        let mark=pin ?? span?.lowerBound
        guard let mark else{return "没有可核对的开口帧，请在精剪核对说话人并标记"}
        let delta=onset-mark
        if abs(delta)>3 {
            let basis=pin==nil ? "分镜计划":"开口标记"
            let state=shot.editPiece?.locked==true && shot.editPiece?.syncMarks != true ? "片段锁定，核对后可勾选按开口帧校准配音和字幕":"请到精剪核对开口帧"
            return "镜内起声 "+String(onset)+" 帧，比"+basis+" "+String(mark)+" 帧"+(delta>0 ? "晚":"早")+String(abs(delta))+" 帧。"+state
        }
        return nil
    }
    static func warning(_ row:Reel,source:Double,gain:Double,voiceLevel:Double)->String? {
        guard !row.caption.clean.isEmpty else{return nil}
        if row.lines?.isEmpty==false || row.voice != nil {
            return voiceLevel>0 ? nil:"已配置配音，但本集配音音量为零"
        }
        guard gain>0 else{return "台词只有字幕，原声已静音且没有独立配音"}
        guard source>0 else{return "有台词但剪入范围内没有原声音轨，也没有独立配音"}
        let length=Double(row.frames)/24
        if source+0.1<length {
            return String(format:"原声覆盖 %.2f / %.2f 秒，核对缺句和有意留白",source,length)
        }
        return "使用片内原声，未逐字核验。请试听错词、额外人声和角色音色"
    }
}

enum SeriesMix {
    static func time(_ frames:Int)->CMTime {CMTime(value:Int64(frames),timescale:24)}
    static func writeStems(_ stems:[String:AVMutableCompositionTrack],frames:Int,folder:URL)async throws {
        let fm=FileManager.default
        let dir=folder.appendingPathComponent("独立音轨")
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        let silence=dir.appendingPathComponent("pad.wav")
        // A tail-only pad makes AVFoundation stretch the AAC track across long
        // gaps before late dialogue. Keep the whole timeline clocked, in chunks.
        let padSeconds=30
        try ReferenceMedia.wav(Data(count:32000*padSeconds)).write(to:silence)
        defer{try? fm.removeItem(at:silence)}
        let silenceAsset=AVURLAsset(url:silence)
        guard let pad=try await silenceAsset.loadTracks(withMediaType:.audio).first else{throw Issue("无法对齐音轨")}
        let total=time(frames)
        for (name,source) in stems where !source.segments.isEmpty {
            let sub=AVMutableComposition()
            guard let stem=sub.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid),
                  let padding=sub.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw Issue("创建分轨失败")}
            try stem.insertTimeRange(CMTimeRange(start:.zero,duration:source.timeRange.end),of:source,at:.zero)
            for start in stride(from:0,to:frames,by:24*padSeconds) {
                let length=time(min(frames-start,24*padSeconds))
                try padding.insertTimeRange(CMTimeRange(start:.zero,duration:length),of:pad,at:time(start))
            }
            guard let encoder=AVAssetExportSession(asset:sub,presetName:AVAssetExportPresetAppleM4A) else{throw Issue("分轨编码失败")}
            let file=dir.appendingPathComponent(name+".m4a")
            do{try await encoder.export(to:file,as:.m4a)}catch{throw Issue(name+" 分轨编码失败 "+String(describing:error))}
            let duration=try await AVURLAsset(url:file).load(.duration)
            guard abs(duration.seconds-total.seconds)<0.08 else{throw Issue(name+String(format:" 分轨时长 %.3f 秒，与时间线 %.3f 秒不符",duration.seconds,total.seconds))}
        }
    }

    static func export(_ source:Drama,_ range:Range<Int>,burn:Bool,root:URL=CutRecord.root)async throws ->URL {
        guard !range.isEmpty,range.lowerBound>=0,range.upperBound<=source.parts.count,
              let size=VideoFormat(rawValue:source.width)?.size else{throw Issue("请核对导出范围与画幅")}
        for e in range {
            for (i,row) in source.parts[e].shots.enumerated() where row.included && row.media?.inspection != nil {
                guard source.acceptedShot(e,i) else{throw Issue("第 \(e+1) 集第 \(i+1) 镜仍需复核，未导出。请先检查候选片与接镜。")}
            }
        }
        let before=try range.map{try source.parts[$0].mixInputs()}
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
        let actionGain=AVMutableAudioMixInputParameters(track:accents)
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
        var speechWarnings=[String](),probes=[DialogueProbe]()
        var soundChecks=["声音核对 · 音轨时长只表示素材覆盖范围，不能证明台词、音色或口型正确。"]
        var soundLog=["台词与音效 · 24 帧/秒 · 帧号从 0 开始，结束帧不含。区间为成片音轨位置，非逐字嘴型检测。"]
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
                let gain=r.originalGain(part.original,aligned:book.alignSpeech==true)
                original.setVolume(Float(gain),at:at)
                let asset=AVURLAsset(url:t.url)
                guard let v=try await asset.loadTracks(withMediaType:.video).first else{throw Issue("视频不可读 · "+t.url.lastPathComponent)}
                let vr=try await v.load(.timeRange)
                let cut=CMTimeRange(start:CMTimeAdd(vr.start,time(r.start)),duration:time(r.frames))
                guard CMTimeRangeGetEnd(cut)<=CMTimeRangeGetEnd(vr) else{throw Issue("镜头长度不足")}
                try video.insertTimeRange(cut,of:v,at:at)
                var sourceSeconds=0.0
                if !(r.usesGeneratedDub && t.job != nil),let a=try await asset.loadTracks(withMediaType:.audio).first {
                    let overlap=CMTimeRangeGetIntersection(try await a.load(.timeRange),otherRange:cut)
                    if overlap.duration.seconds>0 {
                        sourceSeconds=overlap.duration.seconds
                        var ranges=[overlap]
                        if r.guardLocationSound(t) {
                            let plan=try await LocationSpeech.plan(t.url,overlap:overlap,origin:cut.start,allowAudience:r.scriptedAudience)
                            ranges=plan.kept
                            if let note=plan.note {soundLog.append(label+" · "+note)}
                        }
                        // Exclude the samples from both the master and the exported source stem.
                        for span in ranges {
                            try sound.insertTimeRange(span,of:a,at:CMTimeAdd(at,CMTimeSubtract(span.start,cut.start)))
                        }
                    }
                }
                let sourceIndex=source.parts[e].shots.firstIndex{$0.id==r.id} ?? i
                let soundID="第 \(e+1) 集第 \(sourceIndex+1) 镜 · 段 \(i+1) · 成片 \(frames)–\(frames+r.frames) 帧"
                let kind=(r.lines?.isEmpty==false ? "逐句配音":r.voice != nil ? "整镜配音":r.caption.clean.isEmpty ? "无台词":"片内原声")
                soundChecks.append(soundID+" · "+kind+" · 原声 "+String(Int(gain*100))+"%")
                if let warning=DialogueCheck.warning(r,source:sourceSeconds,gain:gain,voiceLevel:part.voiceLevel) {
                    speechWarnings.append(soundID+" · "+warning)
                    soundChecks.append("    "+warning)
                }
                let firstCue=cues.count
                let firstWindow=windows.count
                soundLog.append("\n"+label+" · 成片第 \(frames) 帧起 · 原声 \(Int(gain*100))%")
                if let c=r.editPiece,let hit=c.soundCues.map(\.hit).min() {
                    let f=try PostAudio.sound(c,scratch)
                    actionGain.setVolume(1,at:at)
                    try await insertAudio(f,accents,time(frames+hit),time(r.frames-hit),repeatMusic:false)
                    for cue in c.soundCues.sorted(by:{$0.hit<$1.hit}) {
                        soundLog.append("音效 · \(cue.effect) · 镜内 \(cue.hit) 帧 · 成片 \(frames+cue.hit) 帧")
                    }
                }
                if let effect=r.effect {
                    soundLog.append("导入音效 · "+effect.lastPathComponent)
                    fx.setVolume(Float(r.effectVolume ?? 1),at:at)
                    try await insertAudio(effect,effects,at,time(r.frames),repeatMusic:false)
                }
                if let lines=r.lines,!lines.isEmpty {
                    let plan=try book.partsForSpeech(r)
                    guard plan.map(\.key)==lines.map(\.key) else{throw Issue(part.name+" 第 \(i+1) 镜对白已更改，请先更新配音。")}
                    guard lines.map(\.who)==plan.map(\.who),lines.map(\.text)==plan.map(\.text) else{
                        throw Issue(soundID+" · 录音的角色或台词与当前剧本不一致，请更新逐句配音")
                    }
                    let envelopes=try lines.map{line in
                        try Task.checkCancellation()
                        return PostAudio.SpeechEnvelope.read(line.file)
                    }
                    let alignment=try await book.alignedLines(r,lines,speech:envelopes)
                    let people=book.identity(r)
                    let spans=SpeechTiming.turns(r,people,lines.map(\.who))
                    if r.editPiece?.syncMarks==true && alignment==nil {
                        speechWarnings.append(soundID+" · 开口标记缺失、无法识别起声或与剪点及相邻台词冲突。已保留原排点，请在精剪中核对。")
                    }
                    if r.editPiece?.useEmbedded==true && alignment != nil {
                        speechWarnings.append(soundID+" · 原片自带的字幕无法随配音移动，请对照新 SRT 检查。")
                    }
                    if let alignment {
                        decisions.append(contentsOf:alignment.1)
                        for note in alignment.1 where note.contains("请复核") {
                            speechWarnings.append(part.name+" 第 \(i+1) 镜 · "+note)
                        }
                    }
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
                        let role=book.art.first{$0.id==line.who}
                        let level=(role?.volume ?? 1)*r.lineGain(number)
                        param.setVolume(Float(part.voiceLevel*level),at:start)
                        try await insertAudio(line.file,dest,start,time(window.count),repeatMusic:false)
                        let duration=try await AVURLAsset(url:line.file).load(.duration).seconds
                        let end=min(window.upperBound,window.lowerBound+max(1,Int(ceil(duration*24))))
                        if level>0 && part.voiceLevel>0 {windows.append((frames+window.lowerBound)..<(frames+end))}
                        let speech=envelopes[number]
                        let head=min(max(0,end-window.lowerBound-1),speech?.leadFrames ?? 0)
                        let tail=min(end,window.lowerBound+(speech.map{Int(ceil($0.end*24))} ?? window.count))
                        let utterance=soundID+" · 第 "+String(number+1)+" 句 · "+(role?.name ?? "旁白")
                        if let speech {
                            if level>0 && part.voiceLevel>0 {
                                probes.append(DialogueProbe(name:utterance,file:line.file,frame:frames+window.lowerBound,speech:speech))
                            }
                        }else{speechWarnings.append(utterance+" · 未能确定有效起声，请检查静音或音频格式")}
                        let slot=plan[number]
                        let voice=line.recordedSource ?? slot.bridge?.id ?? slot.voice
                        let version=line.edition.map{" v"+String($0)} ?? ""
                        let channel=(role?.name ?? "旁白")+" · "+voice+version+" · "+slot.mood
                        let timing="\(frames+window.lowerBound+head)–\(frames+tail) 帧 · 设定语速 \(slot.rate) · 单句音量 \(Int((r.lineGain(number)*100).rounded()))%"
                        let detail="第 \(number+1) 句 · "+channel+" · "+timing+" · "+line.text
                        soundLog.append(detail);soundChecks.append("    "+detail)
                        if level<=0 {speechWarnings.append(soundID+" · 第 \(number+1) 句配音音量为零")}
                        if let alignment {
                            soundLog.append(alignment.1[number])
                            soundChecks.append("    "+alignment.1[number])
                        }
                        let onset=window.lowerBound+head
                        if let mark=r.vocalFrame(number) {
                            soundChecks.append("    镜内标记 \(mark) 帧 · 实际起声 \(onset) 帧 · 偏差 \(onset-mark) 帧")
                        }else if r.speechLines.indices.contains(number),!SpeechTiming.offscreen(r.speechLines[number]),role?.kind=="角色" {
                            soundChecks.append("    未标记人物开口，分镜时段只能用于估算。")
                        }
                        let review=DialogueCheck.review(r,number,role:role,at:onset,span:spans[number])
                        if let review {
                            soundChecks.append("    "+review)
                            speechWarnings.append(utterance+" · "+review)
                        }
                        let parts=PostAudio.captions(line.text,start.seconds,time(frames+end).seconds,speech)
                        cues+=parts
                        for part in parts {
                            soundChecks.append("    "+Subtitle.stamp(part.start)+" – "+Subtitle.stamp(part.end)+" · "+part.text)
                        }
                    }
                }else if let u=r.voice {
                    let (dest,param)=try actor(r.speakerID,manual:true)
                    var window=0..<r.frames
                    if r.tightDub==true {
                        let duration=try await AVURLAsset(url:u).load(.duration).seconds
                        guard duration.isFinite,duration>0,duration<=Double(r.frames)/24+0.04 else{throw Issue("录音超出本镜")}
                        window=r.speechWindow(DubLine(text:r.caption,file:u,key:"",offset:0,frames:r.frames),duration)
                        // Subtitle placement is derived below from the actual inserted recording.
                    }
                    let start=time(frames+window.lowerBound)
                    if !r.caption.clean.isEmpty {
                        let speech=PostAudio.SpeechEnvelope.read(u)
                        cues+=PostAudio.captions(r.caption,start.seconds,time(frames+window.upperBound).seconds,speech)
                        if let speech,part.voiceLevel>0 {probes.append(DialogueProbe(name:soundID,file:u,frame:frames+window.lowerBound,speech:speech))}
                        if speech==nil || r.speechLines.count>1 {
                            speechWarnings.append(soundID+" · 整镜录音无法核对逐句开口，请试听或改用逐句配音")
                        }
                    }
                    soundLog.append("导入配音 · \(frames+window.lowerBound)–\(frames+window.upperBound) 帧")
                    windows.append((frames+window.lowerBound)..<(frames+window.upperBound))
                    param.setVolume(Float(part.voiceLevel*(book.art.first{$0.id==r.speakerID}?.volume ?? 1)),at:start)
                    try await insertAudio(u,dest,start,time(window.count),repeatMusic:false)
                }
                if assist,windows.count>firstWindow,r.effect != nil || r.editPiece?.soundCues.isEmpty==false {
                    let speech=Array(windows.dropFirst(firstWindow))
                    let bounds=frames..<(frames+r.frames)
                    if r.effect != nil {PostAudio.duck(speech,fx,Float(r.effectVolume ?? 1),bounds,ratio:0.55)}
                    if r.editPiece?.soundCues.isEmpty==false {PostAudio.duck(speech,actionGain,1,bounds,ratio:0.45)}
                    soundLog.append("对白避让开启 · 说话时内置音效降至 45%，导入音效降至 55%")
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
                if r.lines?.isEmpty != false,r.voice==nil,!r.caption.clean.isEmpty {cues+=Subtitle.split(r.caption,from:at.seconds,to:time(frames+r.frames).seconds)}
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
        mix.inputParameters=[original,fx,actionGain,bgm]+actors.values.map{$0.1}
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
        try soundLog.joined(separator:"\n").write(to:folder.appendingPathComponent("台词与音效.txt"),atomically:true,encoding:.utf8)
        if book.smartCut==true || book.alignSpeech==true || range.contains(where:{source.parts[$0].montage != nil}) {
            try decisions.joined(separator:"\n").write(to:folder.appendingPathComponent("剪辑决策.txt"),atomically:true,encoding:.utf8)
        }
        try ("\u{feff}"+sequence.joined(separator:"\r\n")).write(to:folder.appendingPathComponent("片段分镜表-24fps.csv"),atomically:true,encoding:.utf8)
        try JSONEncoder().encode(manifest).write(to:folder.appendingPathComponent("时间线.json"),options:.atomic)
        try JSONEncoder().encode(CutRecord(title:title,goal:goal,captions:cues)).write(to:folder.appendingPathComponent("剪辑.json"),options:.atomic)
        if book.exportStems==true {try await writeStems(stems,frames:frames,folder:folder)}
        try await PostCheck.write(output,frames,manifest,cues,folder,speechWarnings:speechWarnings,probes:probes)
        let report=folder.appendingPathComponent("成片质检.txt")
        let initial=try String(contentsOf:report,encoding:.utf8)
        guard try range.map({try source.parts[$0].mixInputs()})==before else{throw Issue("剪辑期间视频或声音素材发生变化，请核对后重新合成。")}
        try soundChecks.joined(separator:"\n").write(to:folder.appendingPathComponent("声音核对.txt"),atomically:true,encoding:.utf8)
        let heading=inkNotes.contains(where:{$0.contains("待复核")}) ? "画内文字待复核":"画内文字检查"
        let text=initial+"\n\n"+heading+"\n"+inkNotes.joined(separator:"\n").replacingOccurrences(of:"待复检",with:"已复检")
        try text.write(to:report,atomically:true,encoding:.utf8)
        if source.experienceEnabled==true && root==CutRecord.root {
            Evo.note(.edit,folder.lastPathComponent,title,text,text.contains("待复核") ? "待复核":"合成检查通过")
        }
        let musicFlag=range.contains{book.parts[$0].music != nil} ? "配乐":"无配乐"
        let flags=musicFlag+" · "+(burn && !overlay.isEmpty ? "压制字幕":"未新增压制字幕")
        let summary=["智能剪辑工作室",title,flags,"版本 "+String(folder.lastPathComponent.prefix(8)),"发布版.mp4 可直接预览。母版.mp4 为字幕和色调处理前的混音版。","外部剪辑可导入母版、字幕.srt 和可选独立音轨。分轨为干声，需将母版静音后再混音。","片段分镜表以 24 帧为基准，出帧不含。请先核对成片质检。"]
        try summary.joined(separator:"\n").write(to:folder.appendingPathComponent("交付说明.txt"),atomically:true,encoding:.utf8)
        committed=true
        return output
    }
}
