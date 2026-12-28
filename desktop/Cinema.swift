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
    static func aperture(_ image:CGImage)throws->Double? {
        let request=VNDetectFaceLandmarksRequest()
        try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
        let faces=(request.results ?? []).filter{$0.confidence>0.5 && $0.boundingBox.width>0.065}
        guard faces.count==1 else{return nil}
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
    static func mouthValues(_ r:Reel,_ size:CGSize,near:[Int]?=nil)async throws->[Double?] {
        guard let url=r.media?.url else{return [Double?](repeating:nil,count:r.frames)}
        let gen=generator(url)
        var values=[Double?](repeating:nil,count:r.frames)
        let step=near==nil ? 2:1
        for n in stride(from:0,to:r.frames,by:step) {
            try Task.checkCancellation()
            if let near,!near.contains(where:{abs(n-$0)<=14}) {continue}
            let cg=try await gen.image(at:SeriesMix.time(r.start+n)).image
            let full=CGRect(x:0,y:0,width:cg.width,height:cg.height)
            let transform=r.point(r.start+n).transform(full,size)
            let visible=CGRect(origin:.zero,size:size).applying(transform.inverted()).intersection(full)
            guard let crop=cg.cropping(to:visible) else{continue}
            let opening=try autoreleasepool{try aperture(crop)}
            values[n]=opening
            if step==2,n+1<values.count {values[n+1]=opening}
        }
        return values
    }
    static func sync(_ r:Reel,_ url:URL,_ file:URL,_ size:CGSize)async throws->Int? {
        let dur=try await AVURLAsset(url:file).load(.duration).seconds
        guard dur.isFinite,dur>0,dur<=Double(r.frames)/24+0.04 else{return nil}
        let values=try await mouthValues(r,size)
        return delay(values,length:min(r.frames,Int(ceil(dur*24))))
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
            Text("优先采用当前版本的开口帧。锁定片段可单独校准声音，字幕跟随录音停顿。合成后核对配音落点，口型存疑的句子写入质检报告。").font(.caption).foregroundStyle(.secondary)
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
            else if r.lines?.isEmpty==false {
                notes.append("混音时逐句对齐，保留原剪点")
            }else if people.count==1,person==people.first?.id,!r.speechLines.contains(where:SpeechTiming.offscreen) {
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
// Source-frame indices are zero based. Only the sampled pair and the actor
// reference number come from the reviewer. All ownership stays local.
struct SpeechWitness:Codable,Equatable {
    let take,job,role:UUID
    let turn:Int,reference:Int
    let line:H3Line
    let camera:[CameraKey]
    var closed:Int,opened:Int

    static func question(_ list:[Self])->String {
        guard !list.isEmpty else{return ""}
        let cues=list.map{"第\($0.turn)句 \($0.line.actor)（参考图第\($0.reference)张）计划 #\($0.line.start) 至 #\($0.line.end-1)"}
        return """
        另做无声口型核对。\(cues.joined(separator:"，"))。逐句跟踪角色本人，换位后仍按身份判断，听众的惊讶、笑或呼吸不算说话。明确串人或抢话在 action 中说明帧号。缺少开口证据不单独判失败。
        可选返回 speechWitnesses 数组，每项 turn 为台词序号（从1开始），reference 为实际开口者对应的参考图序号，closed、opened 为本镜相邻两张待检帧的原始 #整数，分别见到本人闭唇和开始说话，othersSilent 为其他人均无说话动作的布尔值。只用实际抽帧，禁止照填计划帧。遮挡、切镜、身份存疑、已在说话、无相邻证据时省略该句。不要猜测声音。
        """
    }
    private struct Observation:Decodable {
        let turn,reference,closed,opened:Int
        let othersSilent:Bool
    }
    static func read(_ raw:Any?,plans:[Self],frames:[Int])->[Self]? {
        guard !plans.isEmpty,let items=raw as? [Obj],!items.isEmpty,items.count<=plans.count,
              JSONSerialization.isValidJSONObject(items),let bytes=try? JSONSerialization.data(withJSONObject:items),
              let rows=try? JSONDecoder().decode([Observation].self,from:bytes),
              Set(rows.map(\.turn)).count==rows.count else{return nil}
        let confirmed=plans.compactMap{plan -> Self? in
            guard let row=rows.first(where:{$0.turn==plan.turn}),row.othersSilent,row.reference==plan.reference,
                  let k=frames.firstIndex(of:row.closed),k+1<frames.count,frames[k+1]==row.opened,
                  row.closed<plan.line.start,row.opened>=plan.line.start,row.opened<plan.line.end,
                  (1...6).contains(row.opened-row.closed) else{return nil}
            var match=plan
            match.closed=row.closed;match.opened=row.opened
            return match
        }
        return confirmed.isEmpty ? nil:confirmed
    }
    func onset(_ shot:Reel,_ dub:DubLine,actor:ArtItem,index:Int,span:Range<Int>,rise:Int?)->Int? {
        guard let rise,rise>=0,rise<span.upperBound,
              shot.media?.id==take,shot.media?.job==job,shot.moves==camera,
              index+1==turn,dub.who==role,actor.id==role,actor.name==line.actor,
              !actor.groupRole,dub.text==line.text,span.lowerBound+shot.start==line.start,
              span.upperBound+shot.start==line.end,closed>=shot.start,opened<shot.end,
              closed<line.start,line.start<=opened,opened<line.end,opened-closed<=6,
              abs(rise-span.lowerBound)<=3,closed<rise+shot.start,rise+shot.start<=opened else{return nil}
        return rise
    }
}

extension Drama {
    func speechChecks(_ shot:Reel,job:Project?,images:[URL])->[SpeechWitness] {
        guard alignSpeech==true,let media=shot.media,let job,job.id==media.job,job.screenReplay==nil,
              let sent=job.h3Writing?.dialogue,!sent.isEmpty,let plan=try? partsForSpeech(shot) else{return []}
        let cast=identity(shot),spans=SpeechTiming.turns(shot,cast,plan.map(\.who))
        return plan.indices.compactMap{i in
            guard let span=spans[i],let actor=cast.first(where:{$0.id==plan[i].who}),!actor.groupRole,
                  cast.filter({$0.name==actor.name}).count==1,let portrait=actor.image,
                  cast.filter({$0.image==portrait}).count==1,let ref=images.firstIndex(of:portrait) else{return nil}
            let matches=sent.filter{$0.actor==actor.name && $0.text==plan[i].text &&
                $0.start==span.lowerBound+shot.start && $0.end==span.upperBound+shot.start}
            guard matches.count==1,let line=matches.first else{return nil}
            return SpeechWitness(take:media.id,job:job.id,role:actor.id,turn:i+1,reference:ref+1,
                                 line:line,camera:shot.moves,closed:-1,opened:-1)
        }
    }
}

enum SpeechTiming {
    struct Check {
        let floor:Int,span:Range<Int>?,rise:Int?
        // A later transient is a playback bookmark, never an alignment target.
        var lateBookmark:Int?
        var warning:Bool {
            if lateBookmark != nil {return true}
            guard let rise,let span else{return false}
            return abs(rise-span.lowerBound)>3
        }
    }
    static func check(_ spans:[Range<Int>?],_ index:Int,_ levels:[Double])->Check {
        let span=spans[index]
        let floor=spans.prefix(index).compactMap{$0?.upperBound}.last ?? 0
        let start=span.flatMap{rise(levels,near:$0.lowerBound,after:floor,until:$0.upperBound)}
        var result=Check(floor:floor,span:span,rise:start)
        if start==nil,let span {
            result.lateBookmark=transient(levels,from:span.lowerBound+13,
                                          through:min(span.lowerBound+72,span.upperBound-3))
        }
        return result
    }
    // Local evidence for the edited clip only. An audio transient might be a
    // prop or an effect. Never move a dub on the strength of audio alone.
    static func sourceLevels(_ r:Reel)async throws->[Double] {
        guard let url=r.media?.url,url.isFileURL,(1...14400).contains(r.frames) else{return []}
        let asset=AVURLAsset(url:url)
        guard let video=try await asset.loadTracks(withMediaType:.video).first,
              let audio=try await asset.loadTracks(withMediaType:.audio).first else{return []}
        let origin=CMTimeAdd(try await video.load(.timeRange).start,SeriesMix.time(r.start))
        guard origin.seconds.isFinite else{return []}
        let reader=try AVAssetReader(asset:asset)
        reader.timeRange=CMTimeRange(start:origin,duration:SeriesMix.time(r.frames))
        let output=AVAssetReaderTrackOutput(track:audio,outputSettings:[
            AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMIsFloatKey:true,AVLinearPCMBitDepthKey:32,
            AVNumberOfChannelsKey:1,AVSampleRateKey:24000])
        guard reader.canAdd(output) else{return []}
        reader.add(output)
        guard reader.startReading() else{return []}
        defer {if reader.status == .reading {reader.cancelReading()}}
        var sums=[Double](repeating:0,count:r.frames),counts=[Int](repeating:0,count:r.frames)
        while let buf=output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let data=CMSampleBufferGetDataBuffer(buf) else{return []}
            let at=CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(buf),origin).seconds
            let n=CMBlockBufferGetDataLength(data)
            guard at.isFinite,abs(at)<1200,n>0,n<=4_194_304,n%4==0 else{return []}
            var pcm=[Float](repeating:0,count:n/4)
            guard CMBlockBufferCopyDataBytes(data,atOffset:0,dataLength:n,destination:&pcm)==noErr else{return []}
            let start=Int((at*24000).rounded())
            for (i,x) in pcm.enumerated() where start+i>=0 && x.isFinite {
                let frame=(start+i)/1000
                if frame>=r.frames {break}
                sums[frame]+=Double(x)*Double(x)
                counts[frame]+=1
            }
        }
        guard reader.status == .completed else{return []}
        return sums.indices.map{n in
            counts[n]<500 ? -120:10*log10(max(1e-10,sums[n]/Double(counts[n])))
        }
    }
    static func rise(_ levels:[Double],near cue:Int,after floor:Int,until end:Int)->Int? {
        transient(levels,from:max(floor+3,cue-18),through:min(end-3,cue+12))
    }
    private static func transient(_ levels:[Double],from first:Int,through last:Int)->Int? {
        let lo=max(3,first),hi=min(levels.count-3,last)
        guard lo<=hi else{return nil}
        for n in lo...hi {
            let quiet=levels[(n-3)..<n],loud=levels[n...n+2]
            guard let base=quiet.max(),let first=loud.min(),!quiet.contains(-120),
                  base < -32,first > -38,first-base>=12 else{continue}
            return n
        }
        return nil
    }
    static func confirmedMouth(_ values:[Double?],cue:Int,rise:Int?,after floor:Int,until end:Int)->Int? {
        guard let rise,abs(rise-cue)<=3 else{return nil}
        let lo=max(0,floor,cue-12),hi=min(values.count,end,cue+13)
        guard hi-lo>=10 else{return nil}
        let seen=values[lo..<hi].compactMap{$0}
        guard seen.count>=10,let bottom=seen.min(),let top=seen.max(),top-bottom>0.045 else{return nil}
        let threshold=bottom+(top-bottom)*0.32
        for n in (lo+2)..<(hi-3) {
            guard values[(n-2)..<n].allSatisfy({($0 ?? .infinity)<=threshold}),
                  values[n...n+3].allSatisfy({($0 ?? 0)>threshold}) else{continue}
            return abs(n-rise)<=2 && abs(n-cue)<=3 ? n:nil
        }
        return nil
    }
    struct CueIssues {
        var missing=[String]()
        var short=[String]()
        var plan=[Obj]()
    }
    static func voiceName(_ label:String)->String {
        for suffix in ["画外音","画外","内心独白","心声","电话音","电话声","录音","语音留言","旁白"] {
            for mark in ["（"+suffix+"）","("+suffix+")"] where label.hasSuffix(mark) {
                let role=String(label.dropLast(mark.count)).clean
                if !role.isEmpty {return role}
            }
        }
        return label
    }
    static func offscreen(_ row:String)->Bool {
        guard let mark=row.firstIndex(where:{$0=="：" || $0==":"}) else{return false}
        let label=String(row[..<mark]).clean
        return voiceName(label) != label || ["画外","旁白","心声","独白","内心","播报","解说"].contains(where:label.contains)
    }
    static func cueIssues(_ r:Reel,_ cast:[ArtItem])->CueIssues {
        var result=CueIssues()
        let rows=r.speechLines
        guard !rows.isEmpty else{return result}
        let people=cast.filter{$0.kind=="角色" && !$0.groupRole && r.refs.contains($0.id)}
        // Use the same alias, costume and default-speaker resolution as synthesis.
        // Check rows in isolation so a pending voice asset cannot hide the others.
        let book=Drama(art:cast)
        let roles=rows.map{row -> ArtItem? in
            var line=r
            line.caption=row
            return try? book.speechRows(line).first?.0
        }
        let speakers=rows.indices.map{offscreen(rows[$0]) ? nil:roles[$0]?.id}
        let spans=turns(r,people,speakers)
        for index in rows.indices {
            let estimate=Reel.speakingSeconds(rows[index][...])/(r.delivery(index).scale*r.lineSpeed(index))
            let audibleOnly=offscreen(rows[index]) || roles[index]?.kind=="声线"
            let writtenName=rows[index].firstIndex(where:{$0=="：" || $0==":"}).map{String(rows[index][..<$0]).clean}
            var item:Obj=["line":index+1,"actor":roles[index]?.name ?? writtenName ?? "按原文核对",
                          "delivery":r.delivery(index).rawValue,"seconds":(estimate*100).rounded()/100,
                          "mode":audibleOnly ? "仅配音":(spans[index]==nil ? "核对出镜与开口":"本人开口")]
            if let span=spans[index] {item["startFrame"]=span.lowerBound}
            result.plan.append(item)
            guard let id=speakers[index],let actor=people.first(where:{$0.id==id}) else{continue}
            let label="第 \(index+1) 句「\(actor.name)」"
            guard let span=spans[index] else{result.missing.append(label);continue}
            // A voice can continue over an insert. Allow all remaining time
            // up to the next known speaker, not just the first action beat.
            let next=spans.dropFirst(index+1).compactMap{$0?.lowerBound}.first ?? r.frames
            let available=Double(next-span.lowerBound)/24
            if estimate>available+0.5 && estimate>available*1.3 {
                result.short.append(label+String(format:" · 可用 %.2f 秒，预计需 %.2f 秒",available,estimate))
            }
        }
        return result
    }
    // Borrow only the tail of an explicit pause after the stop signal. Retain
    // the original storyboard, reply, total duration and all pinned timings.
    static func performance(_ r:Reel)->String {
        let source=r.framePrompt
        guard source.contains("lips moving in "),r.start==0,r.tightDub != false,
              r.dialogueDelay==nil,r.editPiece?.locked != true,r.middleGuide==nil,
              r.vocalFrame(0)==nil,r.vocalFrame(1)==nil else{return source}
        let lines=r.speechLines
        guard lines.count==2,!offscreen(lines[0]),offscreen(lines[1]),
              let mark=lines[0].firstIndex(where:{$0=="：" || $0==":"}),
              let cues=try? ShotCues.intervals(source,end:r.end),cues.count>=3 else{return source}
        let question=cues[cues.count-2],pause=cues[cues.count-3]
        let speaker=String(lines[0][..<mark]).clean
        guard !speaker.isEmpty,question.text.hasPrefix("@["+speaker+"]"),
              question.text.range(of:#"lips moving in a (?:soft |quiet |brief )?question\b"#,options:.regularExpression) != nil,
              H3Writing.setCues(pause.text) != pause.text,pause.text.contains("falls quiet"),
              !pause.text.contains("lip"),!pause.text.contains("speaks"),
              cues.last?.text.contains("offscreen reply")==true else{return source}
        let count=lines[0][lines[0].index(after:mark)...].unicodeScalars.filter{(0x4e00...0x9fff).contains($0.value)}.count
        guard count>=8,Double(count)*24>5.5*Double(question.span.count) else{return source}
        let seconds=Reel.speakingSeconds(lines[0][...])/(r.delivery(0).scale*r.lineSpeed(0))
        let desired=question.span.upperBound-Int(ceil((seconds+0.25)*24))
        let percent=Int(floor(100*Double(desired)/Double(r.end)))
        let start=Int((Double(percent*r.end)/100).rounded())
        guard start>=pause.span.lowerBound+36,(1...36).contains(question.span.lowerBound-start) else{return source}
        return (source as NSString).replacingCharacters(in:question.marker,with:"[\(percent)%]")
    }

    static func turns(_ r:Reel,_ people:[ArtItem],_ speakers:[UUID?])->[Range<Int>?] {
        var result=[Range<Int>?](repeating:nil,count:speakers.count)
        let rows=r.speechLines
        guard rows.count==speakers.count,
              let cues=try? ShotCues.intervals(performance(r),end:r.end) else{return result}
        let verbs = #"(?i)\b(?:speaks?|speaking|says?|answers?|repl(?:y|ies)|ask(?:s|ing)?|shouts?|whispers?|yells?|protests?|calls?(?: out)?|mouthing|talks|talking|utters|exclaims|murmurs|responds|retorts|lips (?:move|part|moving in (?:a |an )?(?:soft |quiet |brief )?(?:question|answer|reply))\b)\b|开口|说话|回答|喊道|问道|低语|说出|说道|反问|回应"#
        let ids=rows.indices.filter{i in
            guard let id=speakers[i],people.contains(where:{$0.id==id && !$0.groupRole}) else{return false}
            return !offscreen(rows[i])
        }
        guard !ids.isEmpty else{return result}
        var spoken=[(Range<Int>,[String?])]()
        for cue in cues {
            let pieces=cue.text.components(separatedBy:CharacterSet(charactersIn:";；。.!！?？"))
            var tags=[String?]()
            for part in pieces {
                // A continuing or ending performance is not another line.
                let clean=H3Writing.setCues(part).replacingOccurrences(of:#"(?i)without (?:speaking|answering)|(?:does not|doesn't|never|not) (?:speak(?:ing)?|answer(?:ing)?|talk(?:ing)?)\b|(?:stops?|finish(?:es|ed)?|continues?|keeps?) (?:speaking|talking|answering|saying)\b|不说话|没有开口|闭口不语|(?:停止|继续|正在)说话"#,with:"",options:.regularExpression)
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

    func alignedLines(_ r:Reel,_ lines:[DubLine],speech:[PostAudio.SpeechEnvelope?]?=nil)async throws->([Range<Int>],[String])? {
        let marked=lines.indices.map{r.vocalFrame($0)}
        let pinned=marked.contains(where:{$0 != nil})
        let explicit=pinned && r.editPiece?.syncMarks==true
        if r.editPiece?.syncMarks==true && !pinned {return nil}
        guard explicit || ((alignSpeech==true || pinned) && r.editPiece?.locked != true && r.dialogueDelay==nil && r.tightDub != false) else{return nil}
        let people=identity(r)
        let spans=alignSpeech==true ? SpeechTiming.turns(r,people,lines.map(\.who)):[Range<Int>?](repeating:nil,count:lines.count)
        guard spans.contains(where:{$0 != nil}) || marked.contains(where:{$0 != nil}) else{return nil}
        var lengths=[Int](),leads=[Int](),durations=[Double]()
        for (i,line) in lines.enumerated() {
            try Task.checkCancellation()
            let duration=try await AVURLAsset(url:line.file).load(.duration).seconds
            guard duration.isFinite,duration>0,duration<=Double(line.frames)/24+0.04 else{return nil}
            durations.append(duration)
            let envelope=speech?.count==lines.count ? speech?[i]:PostAudio.SpeechEnvelope.read(line.file)
            if explicit,marked[i] != nil,envelope==nil {return nil}
            leads.append(envelope?.leadFrames ?? SpeechTiming.lead(line.file))
            lengths.append(Int(ceil(duration*24)))
        }
        if explicit {
            var windows=[Range<Int>](),notes=[String]()
            for i in lines.indices {
                let line=lines[i]
                let base=r.tightDub==true ? r.speechWindow(line,durations[i]).lowerBound:line.offset
                let start=marked[i].map{$0-leads[i]} ?? base
                let stop=start+lengths[i]
                guard start >= (windows.last?.upperBound ?? 0),stop<=r.frames else{
                    // Never truncate a word or push an unmarked neighbour.
                    return nil
                }
                windows.append(start..<stop)
                let mode=marked[i]==nil ? "未标记，沿用原位置":"按指定开口帧校准"
                notes.append("第 "+String(i+1)+" 句 · "+mode+" · 镜内起声 "+String(start+leads[i])+" 帧")
            }
            return (windows,notes)
        }
        var levels=[Double](),mouth=[Double?]()
        if !pinned,r.media != nil {
            do {
                levels=try await SpeechTiming.sourceLevels(r)
                if people.count==1,!people[0].groupRole,lines.allSatisfy({$0.who==people[0].id}),
                   !levels.isEmpty,let size=VideoFormat(rawValue:width)?.size {
                    mouth=try await Cinema.mouthValues(r,size,near:spans.compactMap{$0?.lowerBound})
                }
            }catch {try Task.checkCancellation()}
        }
        let inspection=r.media?.inspection
        let witnesses=inspection?.approved==true && (inspection?.identityScore ?? 0)>=PictureResult.threshold
            ? (inspection?.speechWitnesses ?? []):[]
        var rises=[Int?](repeating:nil,count:lines.count),detected=rises,bookmarks=rises
        var verified=Set<Int>()
        var targets=[Int]()
        for (i,line) in lines.enumerated() {
            if let span=spans[i],!levels.isEmpty {
                let probe=SpeechTiming.check(spans,i,levels)
                rises[i]=probe.rise
                bookmarks[i]=probe.lateBookmark
                if people.count>1,let actor=people.first(where:{$0.id==line.who}),
                   let witness=witnesses.first(where:{$0.turn==i+1}),
                   let hit=witness.onset(r,line,actor:actor,index:i,span:span,rise:rises[i]) {
                    detected[i]=hit
                    verified.insert(i)
                }else if people.count==1 {
                    detected[i]=SpeechTiming.confirmedMouth(mouth,cue:span.lowerBound,rise:rises[i],after:probe.floor,until:span.upperBound)
                }
            }
            let spoken=r.speechLines
            let audioOnly=spoken.indices.contains(i) && SpeechTiming.offscreen(spoken[i])
            let target=marked[i] ?? (audioOnly ? nil:(detected[i] ?? spans[i]?.lowerBound))
            targets.append(target.map{$0-leads[i]} ?? r.speechWindow(line,durations[i]).lowerBound)
        }
        guard var windows=SpeechTiming.place(targets,lengths,r.frames) else{return nil}
        // If a micro-adjustment would displace another line or truncate the
        // candidate's space, revert this whole edit to its planned windows.
        if detected.contains(where:{$0 != nil}),windows.map(\.lowerBound) != targets {
            let fallback=lines.indices.map{i in spans[i].map{$0.lowerBound-leads[i]} ?? r.speechWindow(lines[i],durations[i]).lowerBound}
            guard let original=SpeechTiming.place(fallback,lengths,r.frames) else{return nil}
            windows=original
            detected=[Int?](repeating:nil,count:lines.count)
        }
        let notes=windows.indices.map{i -> String in
            let who=people.first{$0.id==lines[i].who}?.name ?? "画外音"
            let start=windows[i].lowerBound+leads[i]
            var label=who+" · 第 \(i+1) 句 · 起声 \(start) 帧"
            if let pin=marked[i] {
                label+=" · 指定开口 "+String(pin)+" 帧"
                if abs(start-pin)>1 {label+=" · 片长或相邻台词限制，请复核"}
            }else if let span=spans[i] {
                label+=" · 分镜开口 \(span.lowerBound) 帧"
                if let onset=rises[i] {label+=" · 原声能量上升 \(onset) 帧"}
                if let later=bookmarks[i] {label+=" · 较晚声响 \(later) 帧，仅供定位，请复核说话人和开口"}
                if detected[i] != nil {label+=verified.contains(i) ? " · 本人开口抽帧与原声吻合":" · 按嘴部开合与原声微调"}
                else if people.count>1 {label+=" · 多人同框，按本句时段，未按人脸移动配音"}
                if abs(start-span.lowerBound)>3 || windows[i].upperBound>span.upperBound+5 ||
                    rises[i].map({abs($0-start)>3})==true {label+=" · 时长或起声偏差，请复核"}
            }else{label+=" · 无可靠开口标记，按原配音节奏"}
            return label
        }
        return (windows,notes)
    }
}
