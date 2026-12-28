import SwiftUI
import AVKit

struct FoleyCue:Codable,Equatable {
    var effect:String
    var hit:Int
    func valid(_ length:Int)->Bool {
        effect != "无" && EditPiece.sounds.contains(effect) && (0..<length).contains(hit)
    }
}

struct EditPiece:Codable,Equatable,Identifiable {
    var id=UUID()
    var source:UUID
    var take:UUID?
    var low:Int
    var high:Int
    var locked=false,mute=false,style="继承",music="跟随剧情",effect="无",hit=0,transition="继承",note=""
    var keepInk:Bool?,useEmbedded:Bool?
    // Explicit opt-in: leave picture cuts locked while using exact per-take voice marks.
    var syncMarks:Bool?
    // Explicit offline cut. A different neighbour or source version invalidates it.
    var cutBefore:UUID?
    // The first cue stays in effect/hit so old timelines need no migration.
    var extraSounds:[FoleyCue]?
    static let cueLimit=6
    var soundCues:[FoleyCue] {
        get { (effect=="无" ? []:[FoleyCue(effect:effect,hit:hit)])+(extraSounds ?? []) }
        set {
            effect=newValue.first?.effect ?? "无";hit=newValue.first?.hit ?? 0
            extraSounds=newValue.count>1 ? Array(newValue.dropFirst()):nil
        }
    }
    var validSounds:Bool {
        let cues=soundCues
        return hit>=0 && hit<length && cues.count<=Self.cueLimit && cues.enumerated().allSatisfy{n,cue in
            cue.valid(length) && !cues.prefix(n).contains(cue)
        }
    }
    mutating func suggestSounds(_ row:Obj) {
        guard soundCues.isEmpty else{return}
        let proposed=[row]+(row["additionalSounds"] as? [Obj] ?? [])
        var cues=[FoleyCue]()
        for item in proposed.prefix(Self.cueLimit) {
            guard let name=item["effect"] as? String,let frame=item["hit"] as? Int else{continue}
            let cue=FoleyCue(effect:name,hit:frame)
            guard cue.valid(length),!cues.contains(where:{$0.effect==name && (name=="雨声" || abs($0.hit-frame)<6)}) else{continue}
            cues.append(cue)
        }
        soundCues=cues.sorted{$0.hit<$1.hit}
    }
    func divided(at frame:Int)->[Self] {
        var a=self,b=self
        a.high=low+frame;b.low=a.high;b.id=UUID()
        a.soundCues=soundCues.filter{$0.hit<frame}
        b.soundCues=soundCues.compactMap{cue in
            guard cue.hit>=frame || cue.effect=="雨声" else{return nil}
            return FoleyCue(effect:cue.effect,hit:max(0,cue.hit-frame))
        }
        return [a,b]
    }
    var length:Int {high-low}
    static let moods=["跟随剧情","舒缓","紧张","悲伤","燃点","留白"]
    static let sounds=["无","破风","金属碰撞","木棍敲击","脚步","雨声"]
    static let looks=["经典","日系动画","高对比","上方避让"]
    static func mood(_ r:Reel)->String {
        let t=(r.beat?.purpose ?? "")+r.exitText+r.prompt
        for (pattern,m) in [("寂静|静默|无声","留白"),("反击|爆发|决胜","燃点"),("泪|离别|失落|回忆","悲伤"),("急|紧张|恐|奔跑|追逐|chase|run ","紧张")] {
            if t.range(of:pattern,options:.regularExpression) != nil{return m}
        }
        return "舒缓"
    }
}
extension Chapter {
    var pieces:[EditPiece] {montage ?? shots.filter(\.included).map{EditPiece(id:$0.id,source:$0.id,take:$0.choice,low:$0.start,high:$0.end)}}
    func canEndBeforeCut(_ clips:[EditPiece],at index:Int)->Bool {
        guard clips.indices.contains(index),clips.indices.contains(index+1) else{return false}
        let c=clips[index],after=clips[index+1]
        guard let i=shots.firstIndex(where:{$0.id==c.source}),let following=shots.dropFirst(i+1).first(where:\.included),
              following.id==after.source,following.choice==after.take,!following.tail,after.low==following.start,
              ["cut","time"].contains(following.link?.transition ?? "") else{return false}
        let r=shots[i]
        return r.choice==c.take && c.low==r.start && r.media?.guidedEnd==true && !r.tail &&
            r.caption.clean.isEmpty && r.voice==nil && (r.lines ?? []).isEmpty && r.effect==nil &&
            r.moves.isEmpty && r.middleGuide==nil && r.firstFrame==nil && r.lastFrame==nil && c.soundCues.isEmpty
    }
    func conformed()throws->Chapter {
        guard let cuts=montage else{return self}
        if let editSources,editSources != shots.filter(\.included).map(\.id) {throw Issue(name+" 原始镜头发生变化，请重置时间线。")}
        var out=self
        guard !cuts.isEmpty,Set(cuts.map(\.source)).isSubset(of:Set(shots.filter(\.included).map(\.id))) else{throw Issue(name+" 剪辑素材已失效，请重置时间线。")}
        out.shots=try cuts.enumerated().map{ index,c in
            guard var r=shots.first(where:{$0.id==c.source}),c.take==r.choice,c.length>0,c.low>=r.start,c.high<=r.end else{throw Issue(name+" 选片或入出点已变化，请复核时间线。")}
            guard c.validSounds else{throw Issue("请检查第 \(index+1) 段音效名称、重复落点或越界帧")}
            let explicitCut=c.cutBefore != nil && c.length>=6 && canEndBeforeCut(cuts,at:index) && c.cutBefore==cuts[index+1].take
            if (r.start != c.low || r.end != c.high) && !r.canSlice && !explicitCut {throw Issue(name+" 含对白、关键帧或音效的镜头需要完整保留。")}
            r.start=c.low;r.end=c.high;r.editPiece=c
            if c.transition != "继承"{r.cutEffect=c.transition}
            if c.mute {r.sourceLevel=0}
            return r
        }
        out.montage=nil
        return out
    }
}
extension Reel {
    var canSlice:Bool {caption.clean.isEmpty && voice==nil && (lines ?? []).isEmpty && effect==nil && moves.isEmpty && !tail && lastFrame==nil && firstFrame==nil && media?.guidedEnd != true}
}
extension Drama {
    func conformed(_ scope:Range<Int>)throws->Drama {
        var out=self
        for e in scope {out.parts[e]=try parts[e].conformed()}
        return out
    }
}

enum PostAudio {
    static func duck(_ windows:[Range<Int>],_ bg:AVMutableAudioMixInputParameters,_ level:Float,_ bounds:Range<Int>,ratio:Float=0.32) {
        var merged=[Range<Int>]()
        for span in windows.sorted(by:{$0.lowerBound<$1.lowerBound}) {
            let w=span.clamped(to:bounds)
            if w.isEmpty {continue}
            if let last=merged.last,last.upperBound+15>=w.lowerBound {
                merged[merged.count-1]=last.lowerBound..<max(last.upperBound,w.upperBound)
            }else{merged.append(w)}
        }
        for w in merged {
            let a=max(bounds.lowerBound,w.lowerBound-4),b=min(bounds.upperBound,w.upperBound+10)
            let quiet=level*ratio
            if a<w.lowerBound {bg.setVolumeRamp(fromStartVolume:level,toEndVolume:quiet,timeRange:CMTimeRange(start:SeriesMix.time(a),end:SeriesMix.time(w.lowerBound)))}
            else{bg.setVolume(quiet,at:SeriesMix.time(a))}
            if b>w.upperBound {bg.setVolumeRamp(fromStartVolume:quiet,toEndVolume:level,timeRange:CMTimeRange(start:SeriesMix.time(w.upperBound),end:SeriesMix.time(b)))}
        }
    }
    static func sound(_ c:EditPiece,_ folder:URL)throws->URL {
        guard c.validSounds,let start=c.soundCues.map(\.hit).min() else{throw Issue("音效位置超出镜头")}
        // 24 kHz at 24 fps. Sum overlaps before inserting a single clip so
        // an impact during rain cannot ripple the rest of the composition.
        var bus=[Double]()
        for cue in c.soundCues {
            let offset=(cue.hit-start)*1000
            let n=min(c.length-cue.hit,cue.effect=="雨声" ? c.length:15)*1000
            if bus.count<offset+n {bus.append(contentsOf:repeatElement(0,count:offset+n-bus.count))}
            render(cue,n,offset,&bus)
        }
        let peak=bus.reduce(1.0){max($0,abs($1))}
        let gain=min(7800,25000/peak)
        let samples=bus.map{Int16(clamping:Int($0*gain))}
        let url=folder.appendingPathComponent(UUID().uuidString+".wav")
        var wav=ReferenceMedia.wav(samples.withUnsafeBytes{Data($0)})
        for (offset,hz) in [(24,UInt32(24000)),(28,UInt32(48000))] {wav.replaceSubrange(offset..<offset+4,with:withUnsafeBytes(of:hz.littleEndian){Data($0)})}
        try wav.write(to:url)
        return url
    }
    private static func render(_ cue:FoleyCue,_ n:Int,_ offset:Int,_ bus:inout [Double]) {
        var seed:UInt32=42,low=0.0
        for j in 0..<n {
            seed=seed &* 1664525 &+ 1013904223
            let t=Double(j)/24000,x=Double(seed)/2147483648-1
            low=0.85*low+0.15*x
            let wave:Double
            switch cue.effect {
            case "金属碰撞":wave=(sin(8321*t)+sin(13830*t)*0.5+x*exp(-70*t))*exp(-7*t)
            case "木棍敲击":wave=(sin(2980*t)+0.6*sin(5920*t)+x*exp(-190*t))*exp(-31*t)
            case "脚步":wave=(sin(540*t)+2*low)*exp(-22*t)
            case "雨声":wave=x*0.16+low*0.2
            default:wave=low*2*sin(Double.pi*Double(j)/Double(n))
            }
            bus[offset+j]+=wave*min(1,Double(n-j)/200)
        }
    }
    // The caller passes the insertion point, not the storyboard cue. Silence
    // is part of the recording even for a manually placed or locked clip.
    struct SpeechEnvelope {
        var start:Double
        var end:Double
        var gaps:[Range<Double>]
        var leadFrames:Int {Int((start*24).rounded())}
        static func read(_ file:URL)->Self? {
            guard let input=try? AVAudioFile(forReading:file),input.length>0,
                  input.length<=6_000_000,input.processingFormat.channelCount<=8,
                  let buf=AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:AVAudioFrameCount(input.length)),
                  (try? input.read(into:buf)) != nil,let d=buf.floatChannelData else{return nil}
            let hz=buf.format.sampleRate,n=Int(buf.frameLength),step=max(1,Int((hz/100).rounded()))
            guard hz>=8000,n>=3*step else{return nil}
            var power=[Double]()
            for i in stride(from:0,to:n,by:step) {
                let stop=min(i+step,n)
                var maximum=0.0
                for channel in 0..<Int(buf.format.channelCount) {
                    var sum=0.0
                    for k in i..<stop {let sample=Double(d[channel][k*buf.stride]);sum+=sample*sample}
                    maximum=max(maximum,sum/Double(stop-i))
                }
                power.append(maximum)
            }
            // Ignore isolated clicks. Keep soft consonants either side of a vowel.
            let threshold=max(0.000003,min(0.0001,(power.max() ?? 0)*0.0008))
            var groups=[Range<Int>]()
            for i in power.indices where power[i]>=threshold {
                if let last=groups.last,i-last.upperBound<3 {groups[groups.count-1]=last.lowerBound..<(i+1)}
                else{groups.append(i..<(i+1))}
            }
            groups.removeAll{$0.count<2}
            guard let first=groups.first,let last=groups.last else{return nil}
            func time(_ i:Int)->Double {Double(min(n,i*step))/hz}
            let gaps=zip(groups,groups.dropFirst()).compactMap{a,b -> Range<Double>? in
                guard b.lowerBound-a.upperBound>=8 else{return nil}
                return time(a.upperBound)..<time(b.lowerBound)
            }
            return Self(start:time(first.lowerBound),end:time(last.upperBound),gaps:gaps)
        }
    }
    static func captions(_ text:String,_ start:Double,_ end:Double,_ speech:SpeechEnvelope?)->[Subtitle] {
        guard !text.clean.isEmpty,end>start else{return []}
        guard let speech else{return Subtitle.split(text,from:start,to:end)}
        let lo=start+speech.start,hi=min(end,start+speech.end)
        guard hi>lo else{return Subtitle.split(text,from:start,to:end)}
        var clauses=[String](),phrase=""
        for c in text {
            if let last=phrase.last,"，。！？；,!?;…".contains(last),!"，。！？；,!?;…」”’".contains(c),
               phrase.contains(where:{$0.isLetter || $0.isNumber}) {
                clauses.append(phrase);phrase=""
            }
            phrase.append(c)
        }
        if !phrase.isEmpty {clauses.append(phrase)}
        let weights=clauses.map{max(1,$0.filter{$0.isLetter || $0.isNumber}.count)}
        let total=Double(weights.reduce(0,+))
        var result=[Subtitle](),pending="",weight=0,cursor=lo
        for (i,part) in clauses.enumerated() {
            pending+=part;weight+=weights[i]
            guard i+1<clauses.count else{break}
            let target=lo+(hi-lo)*Double(weight)/total
            var best:Range<Double>?,cost=min(0.68,(hi-lo)*0.20)
            for gap in speech.gaps {
                let left=start+gap.lowerBound,right=start+gap.upperBound
                guard left-cursor>=0.38,hi-right>=0.38 else{continue}
                let mismatch=abs((left+right)*0.5-target)-min(0.12,(right-left)*0.4)
                if mismatch<cost {cost=mismatch;best=left..<right}
            }
            guard let gap=best else{continue}
            // Never reveal the next phrase during an intentional dramatic pause.
            result+=Subtitle.split(pending,from:cursor,to:min(gap.lowerBound+0.08,gap.upperBound))
            cursor=gap.upperBound;pending=""
        }
        result+=Subtitle.split(pending,from:cursor,to:hi)
        return result
    }
}

// Confirm the actual recording is audible at its scheduled frame in the AAC
// deliverable. Never use similarity with the noisy on-set mix to identify a face.
struct DialogueProbe {
    let name:String,file:URL,frame:Int
    let speech:PostAudio.SpeechEnvelope
    private static func samples(_ asset:AVAsset,_ track:AVAssetTrack,_ start:CMTime,_ n:Int)async throws->[Float] {
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:track,outputSettings:[
            AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMIsFloatKey:true,AVLinearPCMBitDepthKey:32,
            AVNumberOfChannelsKey:1,AVSampleRateKey:24000])
        guard reader.canAdd(output) else{throw Issue("无法读取声音")}
        reader.add(output)
        reader.timeRange=CMTimeRange(start:start,duration:CMTime(value:Int64(n),timescale:24000))
        guard reader.startReading() else{throw Issue("无法解码声音")}
        defer{if reader.status == .reading {reader.cancelReading()}}
        var samples=[Float](repeating:0,count:n)
        while let block=output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let data=CMSampleBufferGetDataBuffer(block) else{continue}
            let seconds=CMTimeSubtract(block.presentationTimeStamp,start).seconds
            guard seconds.isFinite,abs(seconds)<60 else{continue}
            let index=Int((seconds*24000).rounded()),skip=max(0,-index),dst=max(0,index)
            let length=min(CMBlockBufferGetDataLength(data)/4-skip,n-dst)
            if length>0 {
                let status=samples.withUnsafeMutableBytes{bytes in
                    CMBlockBufferCopyDataBytes(data,atOffset:skip*4,dataLength:length*4,destination:bytes.baseAddress!.advanced(by:dst*4))
                }
                if status != noErr {throw Issue("声音采样失败")}
            }
        }
        guard reader.status == .completed else{throw Issue("声音采样不完整")}
        return samples
    }
    static func match(_ ref:[Float],_ mix:[Float],expected:Int)->Int? {
        // 24 kHz / 24 fps = 1,000 samples per frame. Allow rounding in
        // resampling. Only diagnose whole-frame shifts, never retime from them.
        let indices=stride(from:0,to:ref.count,by:6)
        var energy:Float=0
        for i in indices {energy+=ref[i]*ref[i]}
        guard energy>0.0001 else{return nil}
        var best:Float=0.50,shift:Int?
        for delta in [0]+(1...18).flatMap({[-$0,$0]}) {
            for fine in [0,-1,1,-2,2] {
                let offset=expected+1000*delta+fine
                guard offset>=0,offset+ref.count<=mix.count else{continue}
                var sum:Float=0,power:Float=0
                for i in indices {
                    let x=mix[i+offset]
                    sum+=x*ref[i];power+=x*x
                }
                guard power>0.0001 else{continue}
                let score=sum/sqrt(power*energy)
                if score>best {best=score;shift=delta}
            }
            if delta==0 && best>=0.8 {break}
        }
        return shift
    }
    func verify(_ mix:AVAsset,_ track:AVAssetTrack)async throws->Int? {
        let asset=AVURLAsset(url:file)
        guard let input=try await asset.loadTracks(withMediaType:.audio).first else{return nil}
        let lead=Int((speech.start*24000).rounded())
        let a=CMTimeAdd(try await input.load(.timeRange).start,CMTime(value:Int64(lead),timescale:24000))
        let n=min(12000,Int((speech.end-speech.start)*24000))
        guard n>=480 else{return nil}
        let ref=try await Self.samples(asset,input,a,n)
        let whereAt=frame*1000+lead,begin=max(0,whereAt-18004)
        let mixSamples=try await Self.samples(mix,track,CMTime(value:Int64(begin),timescale:24000),n+whereAt-begin+18004)
        return Self.match(ref,mixSamples,expected:whereAt-begin)
    }
}

enum PostCheck {
    static func write(_ url:URL,_ frames:Int,_ rows:[[String:String]],_ cues:[Subtitle],_ folder:URL,speechWarnings:[String]=[],probes:[DialogueProbe]=[])async throws {
        let asset=AVURLAsset(url:url)
        var lines=["成片质检 · 24 fps · "+String(frames)+" 帧"],issues=speechWarnings
        var end=0.0
        for c in cues {
            if c.start<end-0.001 || c.end<=c.start || c.end>Double(frames)/24+0.05 {throw Issue("字幕时间异常 · "+c.text)}
            end=c.end
        }
        var seen=Set<String>()
        for (i,row) in rows.enumerated(){
            let key=["take","in","out"].map{row[$0] ?? ""}.joined(separator:"/")
            if !seen.insert(key).inserted {issues.append("第 "+String(i+1)+" 段重复使用同一范围，请确认回放意图")}
        }
        if let a=try await asset.loadTracks(withMediaType:.audio).first {
            let reader=try AVAssetReader(asset:asset)
            let output=AVAssetReaderTrackOutput(track:a,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsNonInterleaved:false])
            reader.add(output)
            guard reader.startReading() else{throw Issue("音频解码失败")}
            var sum=0.0,peak=0.0,n=0
            while let sample=output.copyNextSampleBuffer(){
                try Task.checkCancellation()
                guard let block=CMSampleBufferGetDataBuffer(sample) else{continue}
                let bytes=CMBlockBufferGetDataLength(block)
                var buffer=[Int16](repeating:0,count:bytes/2)
                guard bytes>0,bytes%2==0,CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:bytes,destination:&buffer)==0 else{throw Issue("混音数据异常")}
                for x in buffer {let v=Double(x)/32768;sum+=v*v;peak=max(peak,abs(v));n+=1}
            }
            guard reader.status == .completed,n>0 else{throw Issue("成片音轨不完整")}
            lines.append(String(format:"混音 RMS %.1f dBFS · 采样峰值 %.1f dBFS",10*log10(max(1e-12,sum/Double(n))),20*log10(max(1e-6,peak))))
            if peak>=0.999 {issues.append("峰值接近满幅，请检查削波")}
            if peak<0.001 {issues.append("音轨近乎静音")}
            var matched=0
            for probe in probes {
                try Task.checkCancellation()
                do {
                    if let shift=try await probe.verify(asset,a) {
                        if abs(shift)<=1 {matched+=1}
                        else {issues.append(probe.name+" · 混音与录音落点相差 "+String(shift)+" 帧，请复听")}
                    }else{issues.append(probe.name+" · 混音中未可靠匹配到录音，请复听音量与起声")}
                }catch{
                    try Task.checkCancellation()
                    issues.append(probe.name+" · 未能回读配音，请复听")
                }
            }
            if !probes.isEmpty {lines.append("成片配音起点抽检 \(matched)/\(probes.count) 句在 1 帧内 · 不代表逐字口型通过")}
        }else{issues.append("无音轨，请确认是否为静默片")}
        let gen=AVAssetImageGenerator(asset:asset)
        gen.maximumSize=CGSize(width:160,height:160)
        gen.requestedTimeToleranceBefore = .zero;gen.requestedTimeToleranceAfter = .zero
        for row in rows.prefix(120) {
            try Task.checkCancellation()
            guard let offset=Int(row["frame"] ?? "") else{continue}
            let point=min(frames-1,offset+2)
            if let image=try? await gen.image(at:SeriesMix.time(point)).image {
                let pixels=Cinema.luma(image)
                if (pixels.max() ?? 0)<12 {issues.append("第 "+String(point)+" 帧近黑，检查淡入或黑场")}
            }else{issues.append("第 "+String(point)+" 帧未能抽检")}
        }
        lines.append("字幕 "+String(cues.count)+" 条 · 接点抽检 "+String(min(120,rows.count))+" 处")
        lines += issues.isEmpty ? ["已通过上述检查"]:["待复核 "+String(issues.count)+" 项"]+issues
        try lines.joined(separator:"\n").write(to:folder.appendingPathComponent("成片质检.txt"),atomically:true,encoding:.utf8)
    }
}

struct EditingRoom:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let e:Int
    @State private var selected:UUID?
    @State private var history=[ [EditPiece]? ]()
    @State private var future=[ [EditPiece]? ]()
    @State private var player=AVPlayer()
    @State private var frame=0
    @State private var info="选择片段，拖动视频块可调整顺序"
    @State private var zoom=18.0
    @State private var preview:URL?
    private var part:Chapter {d.book.parts[e]}
    private var clips:[EditPiece] {part.pieces}
    private var index:Int {clips.firstIndex{$0.id==selected} ?? 0}
    private var violet:Color {Color(red:0.72,green:0.62,blue:1)}
    private func reel(_ c:EditPiece)->Reel? {part.shots.first{$0.id==c.source}}
    private func apply(_ next:[EditPiece]?,record:Bool=true){
        guard !d.queueing(s) else{return}
        if record {history=Array((history+[part.montage]).suffix(40));future=[]}
        let ids=part.shots.filter(\.included).map(\.id)
        d.book.parts[e].editSources=next==nil ? nil:ids
        d.book.parts[e].montage=next
        player.pause();frame=0
        info="时间线已修改 · 合成时生效"
    }
    private func field<T>(_ path:WritableKeyPath<EditPiece,T>,_ c:EditPiece)->Binding<T>{
        Binding(get:{c[keyPath:path]},set:{value in
            var next=clips
            guard let i=next.firstIndex(where:{$0.id==c.id}) else{return}
            next[i][keyPath:path]=value;apply(next)
        })
    }
    private func pendingSync(_ c:EditPiece)->Bool {
        guard c.syncMarks != true,let shot=reel(c),shot.choice==c.take,
              c.locked || shot.dialogueDelay != nil,let lines=shot.lines else{return false}
        return lines.indices.contains{shot.vocalFrame($0) != nil}
    }
    private func syncEpisode() {
        var next=clips
        let indices=next.indices.filter{pendingSync(next[$0])}
        guard !indices.isEmpty else{return}
        for i in indices {next[i].syncMarks=true}
        apply(next)
        info="已启用 \(indices.count) 段开口标记 · 合成时校准，保留画面剪点，可撤销"
    }
    private func move(_ id:String,_ target:Int)->Bool {
        var next=clips
        guard let i=next.firstIndex(where:{$0.id.uuidString==id}),next.indices.contains(target),i != target,
              !next[min(i,target)...max(i,target)].contains(where:{$0.locked}) else{return false}
        next.insert(next.remove(at:i),at:target);apply(next);return true
    }
    private func split(_ c:EditPiece){
        guard frame>=6,c.length-frame>=6,!c.locked,reel(c)?.canSlice==true else{return}
        var list=clips
        let split=c.divided(at:frame)
        list.replaceSubrange(index...index,with:split);apply(list);selected=split[1].id
    }
    private func seek(_ c:EditPiece,_ n:Int) {
        guard let url=reel(c)?.media?.url else{return}
        player.pause();frame=n
        let item=AVPlayerItem(url:url)
        item.forwardPlaybackEndTime=SeriesMix.time(c.high)
        player.replaceCurrentItem(with:item)
        player.seek(to:SeriesMix.time(c.low+n),toleranceBefore:.zero,toleranceAfter:.zero)
        info="源素材 · 第 "+String(c.low+n)+" 帧"
    }
    private func previewCut(_ join:Bool){
        let book=d.book,offset=clips.prefix(index).reduce(0){$0+$1.length}
        s.perform(stage:"剪辑预览"){
            let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                let file=try await SeriesMix.export(book,e..<e+1,burn:true,root:dir)
                guard d.book==book else{try? FileManager.default.removeItem(at:dir);return}
                let item=AVPlayerItem(url:file)
                if join {item.forwardPlaybackEndTime=SeriesMix.time(offset+48)}
                player.replaceCurrentItem(with:item)
                if let preview {try? FileManager.default.removeItem(at:preview)}
                preview=dir
                _ = await player.seek(to:SeriesMix.time(join ? max(0,offset-48):0),toleranceBefore:.zero,toleranceAfter:.zero)
                player.play()
                info=join ? "合成预览 · 入点前后两秒":"合成预览 · 当前集"
            }catch{try? FileManager.default.removeItem(at:dir);throw error}
        }
    }
    private func advise(){
        let snapshot=part
        s.perform(stage:"DeepSeek 剪辑导演"){
            let next=try await EditAdvice.plan(snapshot,s,d.book.editContext(e))
            guard d.book.parts.indices.contains(e),d.book.parts[e]==snapshot else{throw Issue("素材已变化，请重新分析")}
            apply(next);info="已应用音乐和音效建议 · 剪点供复核，可撤销"
        }
    }
    private func changeSounds(_ c:EditPiece,_ update:(inout [FoleyCue])->Void) {
        var next=clips
        guard let i=next.firstIndex(where:{$0.id==c.id}),next[i]==c,!c.locked else{return}
        update(&next[i].soundCues)
        guard next[i].validSounds else{info="同一帧已有这项音效，请移动游标";return}
        let cursor=frame
        apply(next);frame=cursor
    }
    private func soundEditor(_ c:EditPiece)->some View {
        let at=min(max(0,frame),c.length-1)
        return VStack(alignment:.leading,spacing:6) {
            Menu("＋ 音效 · 游标 \(at) 帧") {
                ForEach(EditPiece.sounds.dropFirst(),id:\.self){name in
                    Button(name){changeSounds(c){$0.append(FoleyCue(effect:name,hit:at))}}
                }
            }.disabled(c.soundCues.count>=EditPiece.cueLimit)
            ForEach(Array(c.soundCues.enumerated()),id:\.offset){n,cue in
                HStack(spacing:6){
                    Button(cue.effect){seek(c,cue.hit)}.help("定位到本段音效")
                    Stepper("\(cue.hit) 帧",value:Binding(get:{cue.hit},set:{value in
                        changeSounds(c){$0[n].hit=value}
                    }),in:0...max(0,c.length-1))
                    Button{changeSounds(c){$0.remove(at:n)}}label:{Image(systemName:"minus.circle")}.help("移除这项音效")
                }.controlSize(.small)
            }
            if reel(c)?.effect != nil {Text("另有导入音效").font(.caption)}
            if !c.soundCues.isEmpty {Text("点击名称定位 · 每段最多 \(EditPiece.cueLimit) 处").font(.caption).foregroundStyle(.secondary)}
        }
    }
    private func inspector(_ c:EditPiece)->some View {
        VStack(alignment:.leading,spacing:9){
            Toggle("锁定片段",isOn:field(\.locked,c))
            if let r=reel(c),let lines=r.lines,!lines.isEmpty {
                let count=lines.indices.filter{r.vocalFrame($0) != nil}.count
                if c.locked || r.dialogueDelay != nil || c.syncMarks==true {
                    Toggle("按开口帧校准配音和字幕",isOn:Binding(get:{c.syncMarks==true},set:{field(\.syncMarks,c).wrappedValue=$0}))
                        .disabled(count==0 && c.syncMarks != true)
                    Text(count==0 ? "在精剪中逐句设定开口帧。":"本段已标记 \(count)/\(lines.count) 句。只移动标记过的对白，保留画面剪点。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Group{
                Picker("画内文字",selection:Binding(get:{c.useEmbedded==true ? 2:(c.keepInk==true ? 1:0)},set:{v in
                    var next=clips
                    guard let i=next.firstIndex(where:{$0.id==c.id}) else{return}
                    next[i].keepInk=v != 0;next[i].useEmbedded=v==2;apply(next)
                })){
                    Text("自动检测").tag(0)
                    Text("保留剧情文字").tag(1)
                    Text("沿用原字幕").tag(2)
                }.help("沿用原字幕时本段不叠加正式字幕，仍保留 SRT 和配音。")
                Toggle("静音原声",isOn:field(\.mute,c))
                Picker("字幕",selection:field(\.style,c)){ForEach(["继承"]+EditPiece.looks,id:\.self){Text($0)}}
                Picker("转场",selection:field(\.transition,c)){ForEach(["继承","硬切","淡入","淡出"],id:\.self){Text($0)}}
                Picker("配乐",selection:field(\.music,c)){ForEach(EditPiece.moods,id:\.self){Text($0)}}
                soundEditor(c)
                Button("在游标处分割"){split(c)}.disabled(frame<6 || c.length-frame<6 || reel(c)?.canSlice != true)
                if part.canEndBeforeCut(clips,at:index) {
                    Button("在此帧后切到下一镜"){
                        var next=clips
                        guard part.canEndBeforeCut(next,at:index),frame>=5,frame<c.length-1 else{return}
                        next[index].high=c.low+frame+1
                        next[index].cutBefore=clips[index+1].take
                        apply(next)
                    }.disabled(frame<5 || frame>=c.length-1)
                    .help("仅对无对白、无指定尾帧的独立转场提前剪出。只改剪辑表，原始选片保留。")
                }else if reel(c)?.canSlice != true {Text("对白、音效或关键帧受保护").font(.caption)}
                Button("从剪辑中移除"){var next=clips;next.remove(at:index);apply(next)}.disabled(clips.count<2 || clips.dropFirst(index).contains{$0.locked})
            }.disabled(c.locked)
            if !c.note.isEmpty {Text(c.note).foregroundStyle(violet)}
        }.frame(width:245)
    }
    private func laneTitle(_ lane:Int,_ i:Int,_ c:EditPiece)->String {
        let r=reel(c)
        switch lane {
        case 0:return (c.locked ? "锁 ":"")+String(i+1)+" · "+String(format:"%.2fs",Double(c.length)/24)
        case 1:return r?.voice==nil ? "":(r?.caption ?? "录音")
        case 2:return r?.caption ?? ""
        case 3:
            var sounds=c.soundCues.sorted{$0.hit<$1.hit}.map(\.effect)
            if r?.effect != nil {sounds.append("导入音效")}
            return sounds.joined(separator:" · ")
        default:return part.music==nil ? "待配乐":(part.musicKey==nil ? "外部配乐":c.music)
        }
    }
    private func track(_ lane:Int,_ color:Color)->some View {
        HStack(spacing:2){
            Text(["视频","对白","字幕","音效","配乐"][lane]).frame(width:54)
            ForEach(Array(clips.enumerated()),id:\.element.id){ i,c in
                let title=laneTitle(lane,i,c)
                Button{selected=c.id;seek(c,0)}label:{
                    Text(title).font(.callout).lineLimit(1).padding(.horizontal,5)
                        .frame(width:max(48,Double(c.length)*zoom/24),height:lane==0 ? 39:29,alignment:.leading)
                        .background(color.opacity(title.isEmpty ? 0.05:(index==i ? 0.5:0.21)),in:RoundedRectangle(cornerRadius:6))
                        .overlay(RoundedRectangle(cornerRadius:6).stroke(index==i ? color:.clear))
                }.buttonStyle(.plain).draggable(c.id.uuidString).dropDestination(for:String.self){ ids,_ in !d.queueing(s) && move(ids.first ?? "",i)}
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                Label("智能剪辑工作室",systemImage:"film.stack").font(.title2.bold()).foregroundStyle(violet)
                Spacer()
                if d.queueing(s) {
                    Text("制作中 · 可浏览时间线和播放源片").foregroundStyle(.secondary)
                }else{
                Button("撤销"){if let prev=history.popLast(){future.append(part.montage);apply(prev,record:false)}}.disabled(history.isEmpty)
                Button("重做"){if let next=future.popLast(){history.append(part.montage);apply(next,record:false)}}.disabled(future.isEmpty)
                Button("重置时间线"){apply(nil)}
                Button("DeepSeek 剪辑导演"){advise()}.disabled(clips.isEmpty)
                }
            }
            if !clips.isEmpty {
                HStack {
                    Text("当前剪辑   "+String(clips.count)+" 段  ·  "+String(format:"%.2f 秒",Double(clips.reduce(0){$0+$1.length})/24)).font(.headline)
                    let pending=clips.filter(pendingSync).count
                    if pending>0 {
                        Button("本集按开口标记校准 · \(pending) 段"){syncEpisode()}
                            .help("仅移动锁定或手动延时片段中已标记的对白与字幕。遇到对白重叠或超出片长时保留原排点，写入成片质检。")
                            .disabled(d.queueing(s))
                    }
                }
                let c=clips[index]
                if part.montage != nil && (try? part.conformed())==nil {
                    Text("拍摄素材已变动，请重置时间线后重新选段。").foregroundStyle(.orange)
                }
                HStack(alignment:.top,spacing:16){
                    ScrollView{
                        ForEach(Array(clips.enumerated()),id:\.element.id){i,p in
                            Button{selected=p.id;seek(p,0)}label:{
                                VStack(alignment:.leading){
                                    Text("片段 "+String(i+1)).bold()
                                    Text(reel(p)?.scene ?? "").lineLimit(1).font(.caption)
                                }.padding(9).frame(maxWidth:.infinity,alignment:.leading).background(violet.opacity(i==index ? 0.23:0.04),in:RoundedRectangle(cornerRadius:8))
                            }.buttonStyle(.plain)
                        }
                    }.frame(width:138,height:284)
                    VStack{
                        VideoPlayer(player:player).frame(minWidth:200,minHeight:205,idealHeight:300,maxHeight:410).clipShape(RoundedRectangle(cornerRadius:10))
                        Slider(value:Binding(get:{Double(min(frame,c.length-1))},set:{seek(c,Int($0))}),in:0...Double(max(1,c.length-1)),step:1)
                        HStack{
                            Button("源片"){seek(c,0);player.play()}
                            Button("接点预览"){previewCut(true)}.disabled(d.queueing(s))
                            Button("配音与字幕预览"){previewCut(false)}.disabled(d.queueing(s))
                        }
                    }
                    ScrollView {inspector(c).disabled(d.queueing(s))}.frame(width:268,height:355)
                }
                HStack {
                    Toggle("画内字幕检测与安全裁边",isOn:Binding(get:{d.book.filterInk != false},set:{d.book.filterInk=$0}))
                    Button("检查本段文字"){
                        guard var shot=reel(c),let size=VideoFormat(rawValue:d.book.width)?.size else{return}
                        shot.start=c.low;shot.end=c.high;shot.editPiece=c
                        s.perform(stage:"画内字幕检测"){
                            let plan=try await CaptionGuard.shared.scan(shot,size)
                            guard clips.indices.contains(index),clips[index]==c else{return}
                            if let mark=plan.mark {seek(c,mark.frame-c.low)}
                            info=plan.summary
                        }
                    }
                    Text("原画与带字幕预览可对照。招牌或手机文字可选「保留剧情文字」。").font(.caption)
                }.disabled(d.queueing(s))
                HStack{Text(info).foregroundStyle(violet);Spacer();Text("缩放");Slider(value:$zoom,in:8...65).frame(width:125)}
                ScrollView(.horizontal){
                    VStack(alignment:.leading,spacing:4){
                        track(0,violet);track(1,.teal);track(2,.blue);track(3,.orange);track(4,.pink)
                    }.padding(.vertical,5)
                }
                HStack{
                    Picker("全剧字幕",selection:Binding(get:{d.book.globalCaption ?? "经典"},set:{d.book.globalCaption=$0})){ForEach(EditPiece.looks,id:\.self){Text($0)}}
                    Picker("本集字幕",selection:Binding(get:{part.captionLook ?? "继承"},set:{d.book.parts[e].captionLook=$0=="继承" ? nil:$0})){ForEach(["继承"]+EditPiece.looks,id:\.self){Text($0)}}
                    Toggle("对白时压低配乐与音效",isOn:Binding(get:{part.mixAssist ?? true},set:{d.book.parts[e].mixAssist=$0}))
                }.disabled(d.queueing(s))
                Text("配乐情绪用于自动配乐，保留导入音乐。剪辑顺序独立于拍摄顺序。").font(.caption).foregroundStyle(.secondary)
            }else{Text("选入镜头后即可开始剪辑")}
        }.onDisappear{player.pause();player.replaceCurrentItem(with:nil);if let preview {try? FileManager.default.removeItem(at:preview)}}
    }
}

extension Drama {
    func editContext(_ e:Int)->String {
        let prior=e>0 ? parts[e-1].ending:""
        let next=e+1<parts.count ? String(parts[e+1].script.prefix(150)):""
        return String(prior.suffix(200))+" / "+next+Evo.instruction(.edit,self,parts[e].id.uuidString)
    }
}
@MainActor enum EditAdvice {
    static func plan(_ snapshot:Chapter,_ s:Studio,_ context:String)async throws->[EditPiece] {
        var next=snapshot.pieces
        let rows:[Obj]=next.enumerated().map{ i,c in
            let r=snapshot.shots.first{$0.id==c.source}
            var row:Obj=["i":i,"frames":c.length,"beat":r?.beat?.line ?? "","action":String((r?.framePrompt ?? "").prefix(220)),"dialogue":String((r?.caption ?? "").prefix(480))]
            if let r,let beats=try? ShotCues.intervals(r.framePrompt,end:r.end) {
                row["beats"]=beats.compactMap{beat -> Obj? in
                    let cut=beat.span.clamped(to:c.low..<c.high)
                    guard !cut.isEmpty else{return nil}
                    return ["from":cut.lowerBound-c.low,"toExclusive":cut.upperBound-c.low,"action":String(ShotCues.plain(beat.text).prefix(180))]
                }
            }
            row["keepSound"]=c.locked || r?.effect != nil || !c.soundCues.isEmpty
            return row
        }

            let writer=try s.unifiedWriter()
            let rules="根据动作起落、轴线、前后镜、对白停顿给每段剪辑建议。返回 {items:[{i:整数,music:舒缓或紧张或悲伤或燃点或留白,effect:无或破风或金属碰撞或木棍敲击或脚步或雨声,hit:镜内帧号,additionalSounds:[{effect:音效名,hit:镜内帧号}],note:40字内剪点建议}]}。按 beats 逐个动作核对声源与时点，24帧每秒，结束帧不含。首个落点放 effect、hit，后续最多5项，动作不明确或 keepSound 为真时用无、0、空数组。金属实际相撞才用金属碰撞，木质棍杆相击用木棍敲击。仅在动作有明确次数和时点时逐次安排，举起或即将相碰均无撞击。雨声只需一次。说话特写及情绪停顿留白，保留反应，不添加剧情。"
            let result=try await writer.client.writingReply(model:writer.model,rules:rules,input:["shots":rows,"continuity":context])
            guard let items=result["items"] as? [Obj],items.count==next.count else{throw Issue("素材变化或建议不完整，保留时间线")}
            var seen=Set<Int>()
            for row in items {
                guard let i=row["i"] as? Int,next.indices.contains(i),seen.insert(i).inserted,
                      let m=row["music"] as? String,EditPiece.moods.contains(m),
                      let sound=row["effect"] as? String,EditPiece.sounds.contains(sound),
                      let at=row["hit"] as? Int,(0..<next[i].length).contains(at),let note=row["note"] as? String else{throw Issue("剪辑建议未通过范围检查，保留时间线")}
                if next[i].locked {continue}
                next[i].note=String(note.prefix(100))
                if next[i].music=="跟随剧情" {next[i].music=m}
                if sound != "无",rows[i]["keepSound"] as? Bool == false {next[i].suggestSounds(row)}
            }

        return next
    }
}
@MainActor extension Director {
    func autoEdit(_ e:Int,_ s:Studio)async throws {
        guard book.editAdvisor==true,book.parts[e].montage==nil,!book.parts[e].pieces.isEmpty else{return}
        let snapshot=book.parts[e]
        do {
            let next=try await EditAdvice.plan(snapshot,s,book.editContext(e))
            guard !s.pause,!stop,book.parts.indices.contains(e),book.parts[e]==snapshot else{throw CancellationError()}
            book.parts[e].editSources=snapshot.shots.filter(\.included).map(\.id)
            book.parts[e].montage=next
        }catch is CancellationError {throw CancellationError()}
        catch {
            guard !s.pause,!stop,book.parts.indices.contains(e),book.parts[e]==snapshot else{throw CancellationError()}
            message="剪辑建议不可用，继续本机剪辑"
            if book.experienceEnabled==true {Evo.note(.edit,snapshot.id.uuidString,book.title,message,"本机回退")}
        }
    }
}
