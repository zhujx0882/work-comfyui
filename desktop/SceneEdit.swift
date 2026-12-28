import SwiftUI
import AVFoundation

extension Drama {
    func group(_ e:Int,_ i:Int)->[Int] {
        let shots=parts[e].shots
        func key(_ r:Reel)->String {
            let s=r.scene.clean
            if let m=s.range(of:#"^\d+[-.－]\d+(?=\D|$)"#,options:.regularExpression){return String(s[m])}
            return s
        }
        if let id=shots[i].sceneID {return shots.indices.filter{shots[$0].sceneID==id && shots[$0].included==shots[i].included}}
        let k=key(shots[i])
        guard !k.isEmpty,shots[i].included else{return [i]}
        var result=[i]
        for step in [-1,1] {
            var j=i+step
            while shots.indices.contains(j) {
                if shots[j].included {
                    guard shots[j].sceneID==nil,key(shots[j])==k else{break}
                    result.append(j)
                }
                j+=step
            }
        }
        return result.sorted()
    }
    func sceneGuide(_ e:Int,_ i:Int,capture:Bool=false)->String {
        guard sceneLock==true else{return ""}
        let shots=parts[e].shots,r=shots[i],indices=group(e,i)
        let pool=Set(indices.flatMap{shots[$0].refs})
        let environment=art.filter{pool.contains($0.id) && !r.refs.contains($0.id) && $0.kind=="场景"}
        let cast=art.filter{r.refs.contains($0.id) && $0.kind=="角色"}.map(\.name)
        var rules=["保持服装、道具轮廓、花纹和左右手不变。仅自然环境声，禁止合成对白、旁白、配乐、字幕和水印。"]
        // Keep the archived scene guide stable for existing fingerprints.
        if capture,!cast.isEmpty,Reel.stagedAudience(r.framePrompt) {
            rules.append("表演区仅限 "+cast.joined(separator:"、")+"。"+Reel.audienceRule)
        }else if !cast.isEmpty { rules.append("仅允许出镜 "+cast.joined(separator:"、")+"，不增加路人，不复制人物。") }
        else if art.contains(where:{r.refs.contains($0.id) && ["道具","场景"].contains($0.kind)}) {
            rules.append("空镜或道具镜头，画面内禁止人物、手、倒影人像。")
        }
        if environment.count==1 && !art.contains(where:{r.refs.contains($0.id) && $0.kind=="场景"}) {
            rules.append("仅沿用光线与环境，不新增主体。"+(capture ? environment[0].name:environment[0].detail))
        }
        if let restriction=r.exclude?.clean,!restriction.isEmpty {rules.append("避免出现 "+restriction)}
        return rules.joined(separator:"\n")
    }
}

struct CameraKey:Codable,Equatable {
    var frame:Int
    var zoom,x,y:Double
    func transform(_ rect:CGRect,_ target:CGSize)->CGAffineTransform {
        let s=max(target.width/rect.width,target.height/rect.height)*min(4,max(1,zoom))
        return CGAffineTransform(a:s,b:0,c:0,d:s,tx:(target.width-rect.width*s)*min(1,max(0,x))-rect.minX*s,
                                 ty:(target.height-rect.height*s)*min(1,max(0,y))-rect.minY*s)
    }
}
extension Reel {
    var moves:[CameraKey] {(camera ?? []).sorted{$0.frame<$1.frame}}
    func point(_ f:Int)->CameraKey {
        let a=moves.last{$0.frame<=f} ?? moves.first ?? CameraKey(frame:f,zoom:1,x:0.5,y:0.5)
        let b=moves.first{$0.frame>f} ?? a
        let t=Double(max(0,f-a.frame))/Double(max(1,b.frame-a.frame))
        return CameraKey(frame:f,zoom:a.zoom+(b.zoom-a.zoom)*t,x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t)
    }
    func speechWindow(_ line:DubLine,_ duration:Double)->Range<Int> {
        let room=line.frames
        let length=min(room,Int(ceil(duration*24)))
        let lead=SpeechTiming.lead(line.file)
        // 没有手动延时时，扣除音频片头静音，让真正起声落在分配时段起点；上限仍保证完整放入本句时段。
        let lower=max(-line.offset,-lead)
        let upper=max(lower,room-length)
        let shift=min(max(lower,dialogueDelay ?? -lead),upper)
        let start=line.offset+shift
        return start..<(line.offset+min(room,shift+length+5))
    }
}

struct ShotPolish:View {
    @Binding var r:Reel
    let book:Drama
    var width:Int {book.width}
    @State private var f=0
    @State private var frame:NSImage?
    @State private var error=""
    var body:some View {
        DisclosureGroup("精剪 · 取景与对白") {
            let cursor=min(max(f,r.start),r.end-1)
            let key=r.point(cursor)
            let size=VideoFormat(rawValue:width)?.size ?? CGSize(width:1280,height:720)
            VStack(alignment:.leading) {
                if let url=r.media?.url {
                    Group {
                        if let frame {
                            Canvas {ctx,box in
                                let rect=CGRect(origin:.zero,size:frame.size)
                                ctx.draw(Image(nsImage:frame),in:rect.applying(key.transform(rect,box)))
                            }.clipped()
                        }else{Text(error.isEmpty ? "正在取帧…":error)}
                    }.aspectRatio(size.width/size.height,contentMode:.fit).frame(maxHeight:230)
                    .task(id:"\(url.path)|\(cursor)") {
                        frame=nil;error=""
                        do {
                            let gen=AVAssetImageGenerator(asset:AVURLAsset(url:url))
                            gen.appliesPreferredTrackTransform=true
                            gen.maximumSize=CGSize(width:960,height:960)
                            gen.requestedTimeToleranceAfter = .zero
                            gen.requestedTimeToleranceBefore=SeriesMix.time(1)
                            let cg=try await gen.image(at:SeriesMix.time(cursor)).image
                            if !Task.isCancelled {frame=NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))}
                        }catch let issue {if !Task.isCancelled {error=issue.localizedDescription}}
                    }
                    Stepper("源片第 \(cursor) 帧 · \(r.moves.count) 个关键帧",value:Binding(get:{cursor},set:{f=$0}),in:r.start...(r.end-1))
                    if r.frames>1 {Slider(value:Binding(get:{Double(cursor)},set:{f=Int($0)}),in:Double(r.start)...Double(r.end-1),step:1)}
                    if !r.speechLines.isEmpty {VoiceMarks(r:$r,book:book,frame:cursor){f=$0}}
                    control("放大",key,\.zoom,1...4)
                    control("左右",key,\.x,0...1)
                    control("上下",key,\.y,0...1)
                    ScrollView(.horizontal) {
                        HStack {
                            Button("定格取景"){save(key)}
                            ForEach(r.moves,id:\.frame){k in
                                Button("\(k.frame)"){f=k.frame}.disabled(k.frame<r.start || k.frame>=r.end)
                            }
                            Button("删除此点"){r.camera?.removeAll{$0.frame==cursor}}
                            Button("重置取景"){r.camera=nil}
                        }
                    }
                }
                Toggle("按配音时长收字幕，默认静音本镜原声",isOn:Binding(get:{r.tightDub==true},set:{r.tightDub=$0}))
                if r.tightDub==true && !r.speechLines.indices.contains(where:{r.vocalFrame($0) != nil}) {
                    if r.dialogueDelay != nil {Button("清除手动延时，跟随工程设置"){r.dialogueDelay=nil}}
                    Stepper("每句延后 \(r.dialogueDelay ?? 7) 帧 · 自动限制在台词时段内",value:Binding(get:{r.dialogueDelay ?? 7},set:{r.dialogueDelay=$0}),in:0...119)
                }
                if r.usesGeneratedDub {
                    Text("标准普通话配音已接管本镜。导出时静音视频原声，独立音效和配乐保留。").font(.caption)
                }else{
                    if let take=r.media,r.guardLocationSound(take) {
                        Label("无台词镜头会在预览和导出时检查说话声，疑似误语区间静音。原文件保留。",systemImage:"waveform").font(.caption)
                    }
                    if r.media?.job != nil && r.voice==nil && !r.speechLines.isEmpty {
                        Label("本镜仍用生成原声，可能多说或抢词。请先生成普通话配音，在开口帧核对台词。",systemImage:"waveform.badge.exclamationmark").font(.caption).foregroundStyle(.orange)
                    }
                    Toggle("自定义本镜原声",isOn:Binding(get:{r.sourceLevel != nil},set:{r.sourceLevel=$0 ? 0.2:nil}))
                    if let level=r.sourceLevel {
                        Slider(value:Binding(get:{level},set:{r.sourceLevel=$0}),in:0...1){Text("原声 \(Int(level*100))%")}
                    }
                }
            }
        }
    }
    func save(_ k:CameraKey){r.camera=r.moves.filter{$0.frame != k.frame}+[k]}
    func control(_ label:String,_ key:CameraKey,_ path:WritableKeyPath<CameraKey,Double>,_ range:ClosedRange<Double>)->some View {
        Slider(value:Binding(get:{key[keyPath:path]},set:{v in
            var next=r.point(key.frame);next[keyPath:path]=v;save(next)
        }),in:range,step:0.01){Text(label+String(format:" %.2f",key[keyPath:path]))}
    }
}

struct SceneStrip:View {
    @ObservedObject var d:Director
    let e:Int
    private var groups:[[Int]] {
        let shots=d.book.parts[e].shots
        var list=[[Int]](),seen=Set<Int>()
        for i in shots.indices where !seen.contains(i) && shots[i].included {
            let g=d.book.group(e,i)
            list.append(g);seen.formUnion(g)
        }
        return list
    }
    var body:some View {
        let shots=d.book.parts[e].shots
        ScrollView(.horizontal) {
            HStack {
                ForEach(groups,id:\.self){indices in
                    if let start=indices.first {
                        let duration=indices.reduce(0){$0+shots[$1].frames}
                        let assets=Set(indices.flatMap{shots[$0].refs})
                        let names=d.book.art.filter{assets.contains($0.id)}.map(\.name)
                        let pending=indices.filter{shots[$0].job != nil}.count
                        let ready=indices.filter{shots[$0].media != nil && shots[$0].job==nil}.count
                        Button {d.focus=start} label:{
                            VStack(alignment:.leading,spacing:4){
                                Text(shots[start].scene.clean.isEmpty ? "镜头 \(start+1)":shots[start].scene).bold()
                                Text(String(format:"%.1f 秒",Double(duration)/24)+" · 已选片 \(ready)/\(indices.count) · 待核对 \(pending)")
                                Text(names.isEmpty ? "还未绑定资产":names.joined(separator:"、")).foregroundStyle(.secondary)
                            }.lineLimit(1).font(.caption).padding(9).frame(width:210,alignment:.leading)
                            .background(indices.contains(d.focus) ? iris.opacity(0.16):soft,in:RoundedRectangle(cornerRadius:9))
                        }.buttonStyle(.plain).help(names.joined(separator:"、"))
                    }
                }
            }
        }
    }
}

struct FramingReview:View {
    let r:Reel,url:URL,width:Int
    @Environment(\.dismiss) var close
    @State private var frames=[Int:Image]()
    @State private var error=""
    var samples:[Int] { [r.start,(r.start+r.end-1)/2,max(r.start,r.end-1)] }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack{Text("取景对比").font(.title2.bold());Spacer();Button("完成"){close()}}
            Text("换片后仍会沿用原取景。若主体被裁掉，请在「剪辑与导出 → 精剪 · 取景与对白」调整或重置。")
                .foregroundStyle(.secondary)
            ForEach([false,true],id:\.self){edited in
                Text(edited ? "导出取景 · "+String(r.moves.count)+" 个关键帧":"原始素材").bold()
                HStack{
                    ForEach(0..<3,id:\.self){n in
                        let frame=samples[n]
                        let key=r.point(frame)
                        let target=VideoFormat(rawValue:width)?.size ?? CGSize(width:1280,height:720)
                        VStack{
                            Canvas{context,box in
                                guard let image=frames[frame] else{return}
                                let source=context.resolve(image)
                                let rect=CGRect(origin:.zero,size:source.size)
                                let screen=AVMakeRect(aspectRatio:edited ? target:rect.size,insideRect:CGRect(origin:.zero,size:box))
                                context.clip(to:Path(screen))
                                context.translateBy(x:screen.minX,y:screen.minY)
                                let view=edited ? rect.applying(key.transform(rect,screen.size)):CGRect(origin:.zero,size:screen.size)
                                context.draw(source,in:view)
                            }.frame(height:174).background(.black)
                            Text(["开头","中间","结尾"][n]+" · 第 "+String(frame)+" 帧").font(.caption)
                        }
                    }
                }
            }
            if !error.isEmpty {Text(error).foregroundStyle(.orange)}
        }.padding(22).frame(width:884).background(graphite).preferredColorScheme(.dark)
        .task {
            do {
                let gen=AVAssetImageGenerator(asset:AVURLAsset(url:url))
                gen.appliesPreferredTrackTransform=true
                gen.maximumSize=CGSize(width:960,height:960)
                gen.requestedTimeToleranceAfter = .zero
                gen.requestedTimeToleranceBefore=SeriesMix.time(1)
                for n in samples {
                    let img=try await gen.image(at:SeriesMix.time(n)).image
                    try Task.checkCancellation()
                    frames[n]=Image(decorative:img,scale:1)
                }
            }catch{self.error="取帧失败，请核对原片路径和时长。"}
        }
    }
}

extension Drama {
    // The previous frame is a visual reference. Never inherit it across a hard cut.
    func cutBetween(_ prev:Reel,_ r:Reel)->Bool {
        if ["cut","time","open"].contains(r.link?.transition ?? "") {return true}
        let cue=prev.continuity?.next ?? ""
        // A shared scene heading can still read “next morning” long after
        // the change of day. Discount that label only in the repeated
        // heading, never in a cut instruction, the action or the new prompt.
        var heading=r.scene.lowercased()
        if r.link?.transition=="continue",let old=prev.link,let current=r.link,
           !old.place.clean.isEmpty,old.place.clean==current.place.clean,
           !old.light.clean.isEmpty,old.light.clean==current.light.clean {
            let markers=["次日上午","次日清晨","次日早晨","翌日清晨","翌日上午","第二天早上","第二天上午","翌晨","次晨","the next morning","next morning"]
            for tag in markers where prev.scene.lowercased().hasSuffix(tag) && heading.hasSuffix(tag) {
                heading.removeLast(tag.count)
                break
            }
        }
        let boundary=[heading,cue,prev.beat?.cut ?? "",String(r.prompt.prefix(65))].joined(separator:" ").lowercased()
        let cuts=["时间跳跃","数年","流转","叠化","翌晨","换景","第二天","the next day","next morning","days later","hard-cut","硬切","跳切","转场","闪回","梦境","次日","翌日","天亮","次晨","多年后","小时后","分钟后","蒙太奇","空镜","切俯拍","切过肩","反打","换装","换上","reverse shot","hard cut","flashback","time lapse"]
        return cuts.contains(where:boundary.contains)
    }
    func canBridge(_ e:Int,_ i:Int)->Bool {
        let shots=parts[e].shots,r=shots[i]
        guard sceneLock==true,r.included,r.firstFrame==nil,r.photo==nil,
              let j=shots.indices.prefix(i).last(where:{shots[$0].included}) else{return false}
        let prev=shots[j]
        guard look(prev)==look(r),!wardrobeBoundary(prev,r) else{return false}
        let cast=Set(identity(r).map(\.id)),prior=Set(identity(prev).map(\.id))
        guard !prior.isEmpty,prior.isSubset(of:cast),cast.count<=8,
              r.many ?? multi ?? false else{return false}
        guard !cutBetween(prev,r),r.link?.transition != "match",sameSet(e,j,i) else{return false}
        if r.link?.transition=="continue" || group(e,i).contains(j) {return true}
        // For legacy shot-numbered scenes require shared physical evidence as well as place.
        let shared=Set(prev.refs).intersection(r.refs)
        return cast==prior && art.contains{shared.contains($0.id) && ["场景","道具"].contains($0.kind)}
    }

    @discardableResult mutating func bridgePending(_ rows:[(Int,Int)])->Int {
        var count=0
        for (e,i) in rows {
            let r=parts[e].shots[i]
            guard r.job==nil,r.takes.isEmpty,r.autoTail != false,
                  !r.tail || r.autoTail==true else{continue}
            let enabled=canBridge(e,i)
            if enabled != r.tail {
                parts[e].shots[i].tail=enabled
                parts[e].shots[i].autoTail=enabled ? true:nil
                count+=1
            }
        }
        return count
    }
}

extension Reel {
    func markKey(_ i:Int)->String { (choice?.uuidString ?? "")+"|"+deliveryKey(i) }
    func vocalFrame(_ i:Int)->Int? {
        guard choice != nil,let f=vocalFrames?[markKey(i)],f>=start,f<end else{return nil}
        return f-start
    }
    mutating func markVoice(_ i:Int,_ frame:Int?,keepTiming:Bool=false) {
        guard choice != nil,speechLines.indices.contains(i) else{return}
        let key=markKey(i)
        if let frame {
            guard frame>=start,frame<end else{return}
            if vocalFrames==nil {vocalFrames=[:]}
            vocalFrames?[key]=frame
            // A mark on a locked cut must not also move unmarked dialogue.
            if !keepTiming && editPiece?.locked != true {tightDub=true;dialogueDelay=nil}
        }else{vocalFrames?[key]=nil}
    }
}
private struct VoiceMarks:View {
    @Binding var r:Reel
    let book:Drama
    let frame:Int
    let seek:(Int)->Void
    @State private var requested=false
    @State private var checks=[SpeechTiming.Check]()
    @State private var message=""
    private var lockedTiming:Bool {
        r.lines?.isEmpty==false && book.parts.contains { chapter in
            chapter.montage?.contains{ $0.locked && $0.source==r.id && $0.take==r.choice }==true
        }
    }
    private func jump(_ label:String,_ offset:Int)->some View {
        Button(label+String(format:" %.2f 秒",Double(offset)/24)){seek(r.start+offset)}
            .help("跳到源片第 \(r.start+offset) 帧，仅定位，不改变配音")
    }
    @ViewBuilder private func timing(_ item:SpeechTiming.Check)->some View {
        if let span=item.span {
            HStack {
                jump("计划开口",span.lowerBound)
                if let rise=item.rise {
                    jump("原声变化",rise)
                    let delta=rise-span.lowerBound
                    Text(delta==0 ? "同帧":(delta>0 ? "晚":"早")+String(abs(delta))+" 帧")
                        .foregroundStyle(item.warning ? Color.orange:Color.secondary)
                }else if let late=item.lateBookmark {
                    jump("较晚声响",late)
                    Text("晚 \(late-span.lowerBound) 帧 · 仅定位").foregroundStyle(.orange)
                }else{Text("未找到明确起声").foregroundStyle(.secondary)}
            }.font(.caption).controlSize(.small)
        }else{Text("无可用的出镜说话时段").font(.caption).foregroundStyle(.secondary)}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text("逐句对齐 · 当前候选片").font(.caption.bold())
                Spacer()
                Button(requested ? "正在读取原片…":"核对本镜口型"){requested=true}
                    .controlSize(.small).disabled(requested)
            }
            if !message.isEmpty {Text(message).font(.caption).foregroundStyle(.secondary)}
            ForEach(Array(r.speechLines.enumerated()),id:\.offset){i,line in
                HStack {
                    Text(line).lineLimit(2).help(line)
                    Spacer()
                    if let f=r.vocalFrame(i) {
                        Text(String(format:"%.2f 秒",Double(f)/24)).monospacedDigit()
                        Button("清除"){r.markVoice(i,nil)}
                    }
                    Button(SpeechTiming.offscreen(line) ? "设为起声帧":"设为开口帧"){
                        let keep=lockedTiming
                        r.markVoice(i,frame,keepTiming:keep)
                    }
                }
                if checks.indices.contains(i) {timing(checks[i])}
            }
            Text(lockedTiming ? "片段已锁定。先标记，再在剪辑时间线勾选「按开口帧校准配音和字幕」。未标记的句子保留原排点。":"拖到人物刚开口的画面再标记。标记会替代统一延时。").font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of:r){_,_ in requested=false;checks=[];message=""}
        .task(id:requested){
            guard requested else{return}
            let source=r
            do {
                let plan=try book.partsForSpeech(source)
                let spans=SpeechTiming.turns(source,book.identity(source),plan.map(\.who))
                let levels=try await SpeechTiming.sourceLevels(source)
                guard !Task.isCancelled,r==source else{return}
                checks=spans.indices.map{SpeechTiming.check(spans,$0,levels)}
                message=levels.isEmpty ? "原片没有可分析的音轨，可按计划帧查看。":"时间从入点算起。原声变化可能是音效，请看说话人嘴部再标记。"
            }catch {
                guard !Task.isCancelled,r==source else{return}
                checks=[];message=error.localizedDescription
            }
            requested=false
        }
    }
}
