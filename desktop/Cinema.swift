import Foundation
import Vision
import AVFoundation

struct Beat:Codable,Equatable {
    var purpose,scale,axis,cut:String
    var line:String {"叙事目标 \(purpose) · 景别 \(scale) · 轴线 \(axis) · 切点 \(cut)"}
}
extension Drama {
    func identity(_ r:Reel)->[ArtItem] {
        art.filter{$0.kind=="角色" && r.refs.contains($0.id)}
    }
    func checkIdentity(_ r:Reel)throws {
        if r.guideID != nil {
            guard activeGuide(r) != nil else {throw Issue("辅助图已失效或与指定首帧冲突。请在参考图工作台重新选择或取消绑定。")}
            guard pictures(r).count+(r.tail ? 1:0)<=9 else {throw Issue("参考图超过九张，请保留角色和尾帧，调整辅助图。")}
        }
        guard lockCast==true else{return}
        let people=identity(r)
        for a in people {
            guard let url=a.image,FileManager.default.fileExists(atPath:url.path) else{
                throw Issue("请先为「"+a.name+"」绑定统一角色标准图，再生成该镜。")
            }
        }
        if r.firstFrame==nil && !people.allSatisfy({a in pictures(r).contains{$0.id==a.id}}) {
            throw Issue("请打开「智能多参考」，确保每位角色都有参考图")
        }
    }
    func filmGuide(_ r:Reel,capture:Bool=false)->String {
        var lines=[String]()
        if let b=r.beat {
            let line=capture ? "叙事目标 "+b.purpose+" · 景别 "+b.scale+" · 轴线 "+b.axis:b.line
            lines.append(line)
        }
        if let light=r.lightingNote?.clean,!light.isEmpty {lines.append("光影 "+light)}
        if let rule=r.consistencyNote?.clean,!rule.isEmpty {lines.append("本镜保持 "+rule)}
        if lockCast==true {
            for a in identity(r) {
                if capture && a.groupRole {continue}
                if let species=a.fauna {lines.append(a.name+" · "+species+"，保持物种结构、斑纹与运动方式。"+a.detail);continue}
                lines.append("固定身份 "+a.name+"。以同一标准图的脸型、五官比例、发际线和体型为准，人物转身或重新入画后保持一致，禁止互换角色。")
            }
        }
        return lines.joined(separator:"\n")
    }
}

enum Cinema {
    static func generator(_ url:URL)->AVAssetImageGenerator {
        let gen=AVAssetImageGenerator(asset:AVURLAsset(url:url))
        gen.appliesPreferredTrackTransform=true
        gen.requestedTimeToleranceAfter = .zero
        gen.requestedTimeToleranceBefore=SeriesMix.time(1)
        gen.maximumSize=CGSize(width:960,height:960)
        return gen
    }
    static func aperture(_ image:CGImage,multiple:Bool=false)throws->Double? {
        let request=VNDetectFaceLandmarksRequest()
        try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        let faces=(request.results ?? []).filter{$0.confidence>0.5 && $0.boundingBox.width>0.065}
        guard multiple ? !faces.isEmpty : faces.count==1 else{return nil}
        var best:Double?
        for face in faces {
            guard let lips=face.landmarks?.innerLips,lips.pointCount>=5 else{continue}
            let pts=lips.normalizedPoints
            let rect=face.boundingBox
            let w=(pts.map(\.x).max()!-pts.map(\.x).min()!)*rect.width*CGFloat(image.width)
            let h=(pts.map(\.y).max()!-pts.map(\.y).min()!)*rect.height*CGFloat(image.height)
            guard w>9 else{continue}
            let value=Double(h/w)
            best=max(best ?? value,value)
        }
        return best
    }
    static func delay(_ values:[Double?],length:Int)->Int? {
        let seen=values.compactMap{$0}
        guard length>0,length<=values.count,seen.count>=6,let lo=seen.min(),let hi=seen.max(),hi-lo>0.045 else{return nil}
        let floor=lo+(hi-lo)*0.32
        var best=0.0,index:Int?
        for start in 0...(values.count-length) {
            let span=values[start..<(start+length)]
            let valid=span.compactMap{$0}
            guard valid.count*2>=length else{continue}
            let score=valid.reduce(0.0){$0+max(0,$1-floor)}
            if score>best {best=score;index=start}
        }
        guard let index,let first=values[index..<(index+length)].firstIndex(where:{($0 ?? 0)>floor}) else{return nil}
        return min(values.count-length,max(0,first-2))
    }
    static func mouthValues(_ r:Reel,_ size:CGSize)async throws->[Double?] {
        guard let url=r.media?.url else{return [Double?](repeating:nil,count:r.frames)}
        let gen=generator(url)
        var values=[Double?](repeating:nil,count:r.frames)
        for n in stride(from:0,to:r.frames,by:2) {
            try Task.checkCancellation()
            let cg=try await gen.image(at:SeriesMix.time(r.start+n)).image
            let full=CGRect(x:0,y:0,width:cg.width,height:cg.height)
            let transform=r.point(r.start+n).transform(full,size)
            let visible=CGRect(origin:.zero,size:size).applying(transform.inverted()).intersection(full)
            guard let crop=cg.cropping(to:visible) else{continue}
            let opening=try autoreleasepool{try aperture(crop,multiple:true)}
            values[n]=opening
            if n+1<values.count {values[n+1]=opening}
        }
        return values
    }
    static func sync(_ r:Reel,_ url:URL,_ file:URL,_ size:CGSize)async throws->Int? {
        let dur=try await AVURLAsset(url:file).load(.duration).seconds
        guard dur.isFinite,dur>0,dur<=Double(r.frames)/24+0.04 else{return nil}
        let values=try await mouthValues(r,size)
        return delay(values,length:min(r.frames,Int(ceil(dur*24))))
    }
    // 多句对白按实际嘴部开合依次定位每句起声，避免仅按文本比例分配造成的音画错位。
    static func syncStarts(_ r:Reel,_ lengths:[Int],_ leads:[Int],_ size:CGSize)async throws->[Int]? {
        guard !lengths.isEmpty,lengths.count==leads.count else{return nil}
        let values=try await mouthValues(r,size)
        var cursor=0,starts=[Int]()
        for (i,length) in lengths.enumerated() {
            guard length>0,cursor<values.count,length<=values.count-cursor else{return nil}
            let slice=Array(values[cursor...])
            guard let offset=delay(slice,length:length) else{return nil}
            let mouth=cursor+offset
            let start=max(0,mouth-leads[i])
            starts.append(start)
            cursor=min(values.count,start+length)
        }
        return starts
    }
    static func luma(_ cg:CGImage)->[UInt8] {
        var bytes=[UInt8](repeating:0,count:64*36)
        bytes.withUnsafeMutableBytes{buffer in
            let c=CGContext(data:buffer.baseAddress,width:64,height:36,bitsPerComponent:8,bytesPerRow:64,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)
            c?.draw(cg,in:CGRect(x:0,y:0,width:64,height:36))
        }
        return bytes
    }
    static func window(_ scores:[Double],_ count:Int)->Int {
        guard count>0,count<scores.count else{return 0}
        var best = -Double.infinity,start=0
        for i in 0...(scores.count-count) {
            let slice=scores[i..<(i+count)]
            let score=slice.reduce(0,+)+0.5*(scores[i]+scores[i+count-1])
            if score>best {best=score;start=i}
        }
        return start
    }
    static func trim(_ url:URL,_ length:Int,limit:Int=120)async throws->Int {
        let duration=try await AVURLAsset(url:url).load(.duration).seconds
        guard duration.isFinite,duration>0 else{return 0}
        let total=min(limit,Int(duration*24))
        let gen=generator(url)
        gen.maximumSize=CGSize(width:192,height:192)
        var prev=[UInt8](),scores=[Double]()
        for f in stride(from:0,to:total,by:4) {
            try Task.checkCancellation()
            let pixels=luma(try await gen.image(at:SeriesMix.time(f)).image)
            var motion=0,contrast=0
            for j in 1..<pixels.count {
                if !prev.isEmpty {motion+=abs(Int(pixels[j])-Int(prev[j]))}
                if j%64 != 0 {contrast+=abs(Int(pixels[j])-Int(pixels[j-1]))}
            }
            let m=Double(motion)/Double(pixels.count),c=Double(contrast)/Double(pixels.count)
            let score=c<1 ? -30:min(c,18)+min(m,10)*0.4-max(0,m-28)
            scores+=Array(repeating:score,count:min(4,total-f));prev=pixels
        }
        return window(scores,length)
    }
}

import SwiftUI
struct CinemaSwitches:View {
    @Binding var book:Drama
    var body:some View {
        VStack(alignment:.leading){
            HStack{
                Toggle("按嘴部动作对齐配音",isOn:Binding(get:{book.alignSpeech==true},set:{book.alignSpeech=$0}))
                Toggle("智能选取有效片段",isOn:Binding(get:{book.smartCut==true},set:{book.smartCut=$0}))
            }
            Text("单人检测嘴部开合，多人按分镜说话顺序逐句对齐。保留手动延时与锁定，偏差写入剪辑决策。").font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct BeatEditor:View {
    @Binding var r:Reel
    func field(_ path:WritableKeyPath<Beat,String>)->Binding<String>{
        Binding(get:{r.beat?[keyPath:path] ?? ""},set:{text in
            var b=r.beat ?? Beat(purpose:"",scale:"",axis:"",cut:"")
            b[keyPath:path]=text;r.beat=b
        })
    }
    var body:some View {
        DisclosureGroup("镜头设计 · "+(r.beat?.purpose ?? "添加叙事目标")) {
            TextField("信息变化与人物选择",text:field(\.purpose))
            TextField("景别和焦段",text:field(\.scale))
            TextField("轴线、视线和运动方向",text:field(\.axis))
            TextField("在什么动作上切到下镜",text:field(\.cut))
            if r.beat != nil {Button("清除镜头设计"){r.beat=nil}}
        }
    }
}
extension Drama {
    func edit(_ e:Int,_ i:Int)async throws->(Reel,String) {
        var r=parts[e].shots[i]
        guard let file=r.media?.url else{return (r,"无素材")}
        var notes=[String]()
        let next=parts[e].shots.dropFirst(i+1).first(where:\.included) ?? parts.dropFirst(e+1).lazy.compactMap{$0.shots.first(where:\.included)}.first
        if smartCut==true && r.editPiece==nil {
            if r.start==0 && r.end<r.usableFrames && r.caption.clean.isEmpty && r.voice==nil && r.effect==nil && r.moves.isEmpty && !r.tail && r.firstFrame==nil && r.lastFrame==nil && r.middleGuide==nil && r.media?.guidedEnd != true && next?.tail != true && !r.accepted && r.media?.inspection==nil {
                do {
                    let length=r.frames
                    r.start=try await Cinema.trim(file,length,limit:r.usableFrames)
                    r.end=r.start+length
                    notes.append("基于画面对比和运动选取 \(r.start)–\(r.end) 帧")
                }catch{try Task.checkCancellation();notes.append("画面分析失败，保留原剪点")}
            }else{notes.append("保留原剪点")}
        }
        if r.tightDub==true,r.editPiece?.locked != true,r.speechLines.indices.contains(where:{r.vocalFrame($0) != nil}) {
            if r.lines?.isEmpty != false,let file=r.voice,let first=r.vocalFrame(0) {
                r.dialogueDelay=max(0,first-SpeechTiming.lead(file))
            }
            notes.append("按当前候选片的开口帧对齐")
        }else if alignSpeech==true,r.tightDub != false,r.editPiece?.locked != true,let voice=r.lines?.first?.file ?? r.voice {
            let people=identity(r)
            let person=r.lines?.first?.who ?? r.speakerID
            if r.dialogueDelay != nil {notes.append("沿用手动对白延时")}
            else if people.count==1,person==people.first?.id,(r.lines?.count ?? 1)==1, !["画外","旁白","心声","独白","内心","播报"].contains(where:{r.caption.hasPrefix($0)}) {
                do {
                    if let size=VideoFormat(rawValue:width)?.size,let offset=try await Cinema.sync(r,file,voice,size) {
                        let start=max(0,offset-SpeechTiming.lead(voice))
                        r.dialogueDelay=start;r.tightDub=true
                        notes.append("按嘴部开合定位，扣除片头静音后音轨从第 \(start) 帧开始")
                    }else{notes.append("缺少可靠口部动作或时长不足，保留原配音位置")}
                }catch{try Task.checkCancellation();notes.append("口部检测失败，保留原配音位置")}
            }else{notes.append("多人对白按分镜逐句匹配，缺少依据时保留原节奏")}
        }
        return (r,notes.joined(separator:"。"))
    }
}


// All frame numbers here are local to the edited clip, at 24 fps.
enum SpeechTiming {
    static func turns(_ r:Reel,_ people:[ArtItem],_ speakers:[UUID?])->[Range<Int>?] {
        var result=[Range<Int>?](repeating:nil,count:speakers.count)
        let rows=r.speechLines
        guard rows.count==speakers.count,
              let cues=try? ShotCues.intervals(r.framePrompt,end:r.end) else{return result}
        let verbs = #"(?i)\b(?:speaks?|speaking|says?|answers?|repl(?:y|ies)|ask(?:s|ing)?|shouts?|whispers?|yells?|protests?|calls?(?: out)?|mouthing|talks|talking|utters|exclaims|murmurs|responds|retorts|lips (?:move|part)\b)\b|开口|说话|回答|喊道|问道|低语|说出|说道|反问|回应"#
        let ids=rows.indices.filter{i in
            guard let id=speakers[i],people.contains(where:{$0.id==id && !$0.groupRole}) else{return false}
            let label=rows[i].components(separatedBy:CharacterSet(charactersIn:"：:"))
            return label.count==1 || !["画外","旁白","心声","独白","内心","播报"].contains(where:label[0].contains)
        }
        guard !ids.isEmpty else{return result}
        var spoken=[(Range<Int>,[String?])]()
        for cue in cues {
            let pieces=cue.text.components(separatedBy:CharacterSet(charactersIn:";；。.!！?？"))
            var tags=[String?]()
            for part in pieces {
                let clean=part.replacingOccurrences(of:#"(?i)without (?:speaking|answering)|does not (?:speak|answer)|stops (?:speaking|talking)|不说话|没有开口|闭口不语"#,with:"",options:.regularExpression)
                guard !["offscreen","off-screen","voice-over","画外"].contains(where:clean.lowercased().contains),
                      let action=clean.range(of:verbs,options:.regularExpression) else{continue}
                let before=String(clean[..<action.lowerBound])
                let names=ShotCues.matches(#"@\[([^\]]+)\]"#,before).compactMap{match -> String? in
                    let ns=before as NSString
                    let prefix=ns.substring(to:match.range.location)
                    if prefix.range(of:#"(?i)\b(to|toward|towards|at|on|from|with|beside|behind|of|and facing)\s*$|[向对朝]$"#,options:.regularExpression) != nil {return nil}
                    let label=ns.substring(with:match.range(at:1)).components(separatedBy:"｜").last
                    return people.first{$0.name==label}?.name
                }
                tags.append(names.last)
            }
            if !tags.isEmpty {spoken.append((cue.span,tags))}
        }
        // Pronouns can use caption order only when the full turn count agrees.
        let ordered=spoken.reduce(0){$0+$1.1.count}==ids.count
        var cursor=0
        for (span,tags) in spoken {
            let n=tags.count
            guard span.count>=n,n==1 || ordered else{continue}
            for (j,name) in tags.enumerated() {
                guard cursor<ids.count else{return result}
                let k=ids[cursor]
                guard let actor=people.first(where:{$0.id==speakers[k]}) else{continue}
                if ordered {cursor+=1}
                if let name {
                    guard actor.name==name else{continue}
                }else if !ordered && people.count != 1 {continue}
                if !ordered {cursor+=1}
                let lo=span.lowerBound+span.count*j/n
                let hi=span.lowerBound+span.count*(j+1)/n
                let cut=(lo..<hi).clamped(to:r.start..<r.end)
                if !cut.isEmpty {result[k]=(cut.lowerBound-r.start)..<(cut.upperBound-r.start)}
            }
        }
        return result
    }

    static func lead(_ url:URL)->Int {
        guard let f=try? AVAudioFile(forReading:url),f.processingFormat.sampleRate>=8000 else{return 0}
        let rate=f.processingFormat.sampleRate
        guard let b=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(rate)),
              (try? f.read(into:b,frameCount:b.frameCapacity)) != nil,
              let samples=b.floatChannelData?[0] else{return 0}
        let step=max(1,Int(rate/100))
        var count=0
        for i in stride(from:0,to:Int(b.frameLength)-step,by:step) {
            var sum:Float=0
            for j in i..<(i+step) {sum+=samples[j]*samples[j]}
            count=sum>Float(step)*0.00001 ? count+1:0
            if count==2 {return max(0,Int(Double(i-step)*24/rate))}
        }
        return 0
    }

    static func place(_ targets:[Int],_ lengths:[Int],_ limit:Int)->[Range<Int>]? {
        guard targets.count==lengths.count,lengths.allSatisfy({$0>0}),lengths.reduce(0,+)<=limit else{return nil}
        var latest=limit
        var starts=targets
        for i in starts.indices.reversed() {
            latest-=lengths[i]
            starts[i]=min(latest,starts[i])
        }
        var head=0
        return starts.indices.map{i in
            let start=max(head,starts[i])
            head=start+lengths[i]
            return start..<head
        }
    }
}
extension Drama {
    func talkingGuide(_ r:Reel)->String {
        guard alignSpeech==true,!r.caption.clean.isEmpty,let plan=try? partsForSpeech(r) else{return ""}
        let people=identity(r)
        let beats=SpeechTiming.turns(r,people,plan.map(\.who))
        let rows=beats.indices.compactMap{n -> String? in
            guard let t=beats[n],let person=people.first(where:{$0.id==plan[n].who}) else{return nil}
            let fmt={ (x:Int) in String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),Double(x+r.start)/24) }
            return fmt(t.lowerBound)+"–"+fmt(t.upperBound)+"s "+person.name
        }
        if rows.isEmpty {return ""}
        return "Visible Mandarin articulation for later dubbing. Speaking turns: "+rows.joined(separator:", ")+". Only the active speaker moves their lips naturally, with short closures and pauses. Listeners react silently. Keep mouths at rest between turns."
    }

    func alignedLines(_ r:Reel,_ lines:[DubLine])async throws->([Range<Int>],[String])? {
        let marked=lines.indices.map{r.vocalFrame($0)}
        guard (alignSpeech==true || marked.contains(where:{$0 != nil})),r.editPiece?.locked != true,r.dialogueDelay==nil,r.tightDub != false else{return nil}
        let people=identity(r)
        let spans=alignSpeech==true ? SpeechTiming.turns(r,people,lines.map(\.who)):[Range<Int>?](repeating:nil,count:lines.count)
        guard spans.contains(where:{$0 != nil}) || marked.contains(where:{$0 != nil}) else{return nil}
        var lengths=[Int](),leads=[Int](),durations=[Double]()
        for line in lines {
            try Task.checkCancellation()
            let duration=try await AVURLAsset(url:line.file).load(.duration).seconds
            guard duration.isFinite,duration>0,duration<=Double(line.frames)/24+0.04 else{return nil}
            durations.append(duration)
            leads.append(SpeechTiming.lead(line.file))
            lengths.append(Int(ceil(duration*24)))
        }
        var detected:[Int]?
        // 手动逐句标记优先；否则用实际嘴部开合定位，失败时退回分镜时间段或按句分配。
        if !marked.contains(where:{$0 != nil}),let size=VideoFormat(rawValue:width)?.size,r.media != nil {
            do {detected=try await Cinema.syncStarts(r,lengths,leads,size)}
            catch is CancellationError {throw CancellationError()}
            catch {}
        }
        var targets=[Int]()
        for (i,line) in lines.enumerated() {
            if let detected {targets.append(detected[i]);continue}
            let target=marked[i] ?? spans[i]?.lowerBound
            targets.append(target.map{$0-leads[i]} ?? r.speechWindow(line,durations[i]).lowerBound)
        }
        guard let windows=SpeechTiming.place(targets,lengths,r.frames) else{return nil}
        let notes=windows.indices.map{i -> String in
            let who=people.first{$0.id==lines[i].who}?.name ?? "画外音"
            let start=windows[i].lowerBound+leads[i]
            var label=who+" · 第 \(i+1) 句 · 起声 \(start) 帧"
            if detected != nil {
                label+=" · 按嘴部开合检测定位"
            }else if let pin=marked[i] {
                label+=" · 指定开口 "+String(pin)+" 帧"
                if abs(start-pin)>1 {label+=" · 片长或相邻台词限制，请复核"}
            }else if let span=spans[i] {
                label+=" · 分镜开口 \(span.lowerBound) 帧"
                if abs(start-span.lowerBound)>3 || windows[i].upperBound>span.upperBound+5 {label+=" · 时长或起声偏差，请复核"}
            }else{label+=" · 无可靠开口标记，按原配音节奏"}
            return label
        }
        return (windows,notes)
    }
}
