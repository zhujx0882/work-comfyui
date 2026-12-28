import SwiftUI
import AVFoundation
import CryptoKit

struct ShotBoundary {
    let episode:Int
    let index:Int
    let prior:Reel
    let kind:String
    let rule:String
    var label:String {"第 \(episode+1) 集/章 · 第 \(index+1) 镜 → 当前镜 · "+kind}
}

extension Drama {
    // This context is for the critic only. Even an intentional cut may repeat an
    // event or contain an accidental insert; it must not be used as a render input.
    func reviewBoundary(_ e:Int,_ i:Int)->ShotBoundary? {
        let current=parts[e].shots[i]
        guard current.included,let (n,j)=previousIndex(e,i),n>=e-1 else{return nil}
        let old=parts[n].shots[j]
        let change=n != e
        let same = !change && sameSet(e,j,i)
        let kind=change ? "跨集承接":current.tail ? "接续动作":same ? "同场接镜":"转场"
        let rule:String
        if change {
            let end=old.link?.hook.clean ?? ""
            let cue=end.isEmpty ? parts[n].boundaryExcerpt(opening:false):end
            rule="核对上一集的未决问题与本集开场。上集线索「"+cue+"」。本集原文「"+parts[e].boundaryExcerpt(opening:true)+"」。允许延后揭晓、换机位和跳时。上集人物与物件无须继承，检查是否误拍上集、重复结尾或违背本集开场。"
        }else if current.tail || same {
            rule="核对动作是否从已完成的位置继续，人物相对位置、持物手、物件数量、服装和窗外时段是否无故跳变。允许换景别和按原文进出场。"
        }else{
            rule="允许主动转场、换人、反打和跳时，勿要求画面相同。只查明显重复上一动作、剧情倒退或提前插入后续画面。"
        }
        return ShotBoundary(episode:n,index:j,prior:old,kind:kind,rule:rule)
    }

    func reviewSource(_ e:Int,_ i:Int)->ShotBoundary? {
        guard let pair=reviewBoundary(e,i),pair.prior.job==nil,
              (smartDispatch && sceneLock==true) || continuitySource(e,i) != nil,
              pair.prior.media != nil,fresh(pair.episode,pair.index) else{return nil}
        // A failed trial is not the outgoing side of an independent cut.
        // Re-check the cut when the earlier take passes or is accepted manually.
        // A previous review tied to a different take still fails the key check.
        if pair.kind=="转场",["cut","time"].contains(parts[e].shots[i].link?.transition ?? ""),
           pair.prior.media?.inspection?.verdict=="fail",!pair.prior.manuallyAccepted {return nil}
        return pair
    }

    // Review validity is independent from render validity. Changing just a cut
    // or picking another version must not itself submit a new video.
    func reviewKey(_ e:Int,_ i:Int)->String {
        let r=parts[e].shots[i]
        func view(_ s:Reel)->[String] {
            let moves=s.moves.map{"\($0.frame),\($0.zoom),\($0.x),\($0.y)"}
            return [s.id.uuidString,s.choice?.uuidString ?? "",String(s.start),String(s.end)]+moves
        }
        var fields=[String(width)]+view(r)
        if let pair=reviewSource(e,i) {fields += [pair.kind,pair.rule]+view(pair.prior)}
        return Data(SHA256.hash(data:Data(fields.joined(separator:"\u{0}").utf8))).base64EncodedString()
    }
    func joinChanged(_ e:Int,_ i:Int)->Bool {
        let r=parts[e].shots[i]
        guard let media=r.media,media.inspection != nil,r.manualOK != media.id else{return false}
        if let key=media.checkedJoin {return key != reviewKey(e,i)}
        return media.inspection?.approved==true && reviewSource(e,i) != nil
    }
    func acceptedShot(_ e:Int,_ i:Int)->Bool {
        parts[e].shots[i].accepted && !joinChanged(e,i)
    }
}

// A same-scene cut may change camera position. Only flag an actual pose
// contradiction when the reviewed exit and both descriptions of the entry
// are explicit. Never use unreviewed drafts or previous rejected takes.
enum JoinPose:String {
    case seated="坐姿",standing="站姿"
    static func exit(_ reason:String,actor:String,pair:Bool)->Self? {
        var found=Set<Self>()
        for clause in reason.components(separatedBy:CharacterSet(charactersIn:"。；，,;\n")) {
            let t=clause.clean
            guard !["不","未","像是","疑似","模糊","难辨","转为","可能","应为","无法"].contains(where:t.contains) else{continue}
            for pose in [Self.seated,.standing] {
                let name="末帧"+actor+pose.rawValue
                let shared="^末帧(?:两人|二人)(?:均为|都是|均|都)?(?:(?:朝向|表情|位置|动作)、){0,2}"+pose.rawValue+"(?:与收势符合|一致|保持不变)?$"
                if t==name || (pair && t.range(of:shared,options:.regularExpression) != nil) {
                    found.insert(pose)
                }
            }
        }
        return found.count==1 ? found.first:nil
    }
    static func entry(_ actor:String,link:String,opening:String)->Self? {
        let who=NSRegularExpression.escapedPattern(for:actor)
        let tag="(?:@\\["+who+"\\]|"+who+")"
        func matches(_ text:String,_ pattern:String)->Bool {
            text.range(of:pattern,options:[.caseInsensitive,.regularExpression]) != nil
        }
        let start=opening.clean
        guard !["起身","起立","站起","坐下","落座","坐回","由坐","从坐","正要","准备","起来","将要","并非","不再","not standing","not seated","并未","由站","stands up","sits down","rises","gets up","sit down","standing up"].contains(where:(link+start).lowercased().contains) else{return nil}
        let prefix=tag+"(?:红眼|仍|已|依旧|正|静静|保持|呈|含泪|双眼通红){0,2}"
        func both(_ zh:String,_ en:String)->Bool {
            matches(link,prefix+zh) && (matches(start,prefix+zh) || matches(start,tag+"\\s+"+en+"\\b") || matches(start,"\\b"+en+"\\s+"+tag))
        }
        let standing=both("(?:站姿|站立|站在|站于|立于)","(?:stands|standing)")
        let seated=both("(?:坐姿|坐着|坐在|坐于|坐定)","(?:sits|seated|sitting)")
        return standing==seated ? nil:(standing ? .standing:.seated)
    }
}

extension Drama {
    func entryConflict(_ e:Int,_ i:Int)->String? {
        let r=parts[e].shots[i]
        guard smartDispatch,sceneLock==true,!r.tail,r.firstFrame==nil,r.guideID==nil,r.start==0,
              let link=r.link,["match","continue"].contains(link.transition),!ScreenReplay.requested(r.framePrompt),
              let (n,j)=previousIndex(e,i),n==e,sameSet(e,j,i),acceptedShot(n,j),
              let pair=reviewSource(e,i),let take=pair.prior.media,pair.prior.manualOK != take.id,
              take.checkedJoin==reviewKey(n,j),let report=take.inspection,report.approved,
              report.secondOpinion==nil else{return nil}
        let old=identity(pair.prior),cast=identity(r)
        let uniquePair=old.count==2 && !old.contains(where:{$0.groupRole}) && Set(old.map(\.name)).count==2
        let prompt=r.captureOnly.framePrompt
        let opening=(try? ShotCues.intervals(prompt,end:r.end))?.first.map{(prompt as NSString).substring(to:$0.marker.location)} ?? prompt
        for person in cast where !person.groupRole && old.contains(where:{$0.id==person.id}) {
            let name=person.name.clean
            guard !name.isEmpty,!cast.contains(where:{$0.id != person.id && $0.name.contains(name)}),old.filter({$0.name==name}).count==1,cast.filter({$0.name==name}).count==1,
                  let end=JoinPose.exit(report.reason,actor:name,pair:uniquePair),
                  let start=JoinPose.entry(name,link:link.entry,opening:opening),start != end else{continue}
            return "第 \(n+1) 集第 \(j+1) 镜已选片尾为\(name)\(end.rawValue)，第 \(i+1) 镜接续卡与开场均为\(start.rawValue)。请核对两镜交界，保留原姿势并补足转换动作，或在剧本明确跳时时修改接镜类型。"
        }
        return nil
    }
}

import Accelerate

// Hard-cut detection finds edit points, never a verdict. Use the presentation
// timestamps on the same 24 fps grid as SeriesMix, even with alignment padding.
struct EdgeCut:Equatable,Identifiable {
    let frame:Int
    let head:Bool
    let removed:Int
    var id:Int {frame}
    var title:String {String(format:head ? "试剪开头 %.2f 秒":"试剪末尾 %.2f 秒",Double(removed)/24)}
}
enum JoinScan {
    static func candidates(_ delta:[Int:Double],_ clip:Range<Int>)->[EdgeCut] {
        let edge=min(72,clip.count/4)
        guard edge>3 else{return []}
        var result=[EdgeCut]()
        for head in [true,false] {
            let hits=delta.filter{index,value in
                let distance=head ? index-clip.lowerBound:clip.upperBound-index
                guard distance>=3,distance<=edge,value>30 else{return false}
                let near=(-2...2).compactMap{$0==0 ? nil:delta[index+$0]}
                return near.count==4 && value>3*(near.max() ?? 0)
            }
            if let best=hits.max(by:{$0.value<$1.value}) {
                let removed=head ? best.key-clip.lowerBound:clip.upperBound-best.key
                result.append(EdgeCut(frame:best.key,head:head,removed:removed))
            }
        }
        return result
    }
    static func scan(_ shot:Reel)async throws->[EdgeCut] {
        guard let url=shot.media?.url,shot.frames>=16 else{return []}
        let asset=AVURLAsset(url:url)
        guard let track=try await asset.loadTracks(withMediaType:.video).first else{throw Issue("缺少视频轨道")}
        let reader=try AVAssetReader(asset:asset)
        let type=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let out=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:type])
        out.alwaysCopiesSampleData=false
        reader.add(out)
        reader.timeRange=CMTimeRange(start:SeriesMix.time(shot.start),end:SeriesMix.time(shot.end))
        guard reader.startReading() else{throw Issue("无法读取选片")}
        defer{reader.cancelReading()}
        let edge=min(72,shot.frames/4)+4
        var prev=[UInt8](),prior = -2,delta=[Int:Double]()
        while let sample=out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let time=CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard time.isFinite else{continue}
            let i=Int((time*24).rounded())
            if i<shot.start || i>=shot.end || (i>shot.start+edge && i<shot.end-edge) {continue}
            guard let b=CMSampleBufferGetImageBuffer(sample),CVPixelBufferGetPlaneCount(b)>=1,
                  CVPixelBufferLockBaseAddress(b,.readOnly)==kCVReturnSuccess else{continue}
            defer{CVPixelBufferUnlockBaseAddress(b,.readOnly)}
            var src=vImage_Buffer(data:CVPixelBufferGetBaseAddressOfPlane(b,0),height:UInt(CVPixelBufferGetHeightOfPlane(b,0)),width:UInt(CVPixelBufferGetWidthOfPlane(b,0)),rowBytes:CVPixelBufferGetBytesPerRowOfPlane(b,0))
            var pixels=[UInt8](repeating:0,count:32*18)
            let status=pixels.withUnsafeMutableBytes{buf in
                var target=vImage_Buffer(data:buf.baseAddress,height:18,width:32,rowBytes:32)
                return vImageScale_Planar8(&src,&target,nil,vImage_Flags(kvImageNoFlags))
            }
            guard status==kvImageNoError else{continue}
            if i==prior+1 {
                var sum=0
                for j in pixels.indices {sum+=abs(Int(pixels[j])-Int(prev[j]))}
                delta[i]=Double(sum)/Double(pixels.count)
            }
            prev=pixels;prior=i
        }
        if reader.status == .failed {throw Issue("本机读取失败，请检查视频文件。")}
        return candidates(delta,shot.start..<shot.end)
    }
}

// Preview never changes the project. Only the explicit Apply button changes the
// editable in/out points and clears manual acceptance. It never deletes a file.
struct JoinPanel:View {
    let pair:ShotBoundary?
    @Binding var r:Reel
    let protectsEnd:Bool
    @State private var open=false
    @State private var cuts=[EdgeCut]()
    @State private var preview:EdgeCut?
    @State private var images=[Image]()
    @State private var message=""
    @State private var scanning=false
    var body:some View {
        DisclosureGroup("接镜对照与试剪 · 本机分析",isExpanded:$open) {
            if open {
                VStack(alignment:.leading,spacing:8) {
                    if let pair {Text(pair.label).foregroundStyle(iris)}
                    HStack{
                        ForEach(images.indices,id:\.self){n in
                            VStack {
                                images[n].resizable().aspectRatio(contentMode:.fit).frame(maxHeight:142)
                                Text(["上镜出点","本镜入点","本镜出点"][3-images.count+n]).font(.caption)
                            }
                        }
                    }
                    if scanning {ProgressView().controlSize(.small)}
                    if !message.isEmpty {Text(message).font(.caption).foregroundStyle(.secondary)}
                    HStack {
                        ForEach(cuts){cut in
                            Button(cut.title){preview=cut}
                                .disabled(cut.head ? (r.tail || r.firstFrame != nil):protectsEnd)
                        }
                        if let preview {
                            Button("取消预览"){self.preview=nil}
                            Button("应用剪点") {
                                if preview.head {r.start=preview.frame}else{r.end=preview.frame}
                                r.manualOK=nil
                                if let k=r.takes.firstIndex(where:{$0.id==r.choice}),r.takes[k].inspection != nil {
                                    r.takes[k].checkedJoin="edited"
                                }
                                r.status="剪点已改，请复核接镜、字幕和配音。"
                                self.preview=nil
                            }.disabled(r.job != nil || !cuts.contains(preview) || (preview.head ? r.tail || r.firstFrame != nil:protectsEnd))
                        }
                    }
                    if !cuts.isEmpty {Text("突变可能是正常转场。试剪仅预览，应用后保留原片，请复核时长和对白。已绑定的首尾帧受保护。").font(.caption)}
                }
                .task(id:scanKey){await scan()}
                .task(id:scanKey+String(preview?.frame ?? -1)){await showFrames()}
            }
        }
    }
    var scanKey:String {
        [r.choice?.uuidString ?? "",String(r.start),String(r.end),pair?.prior.choice?.uuidString ?? "",String(pair?.prior.end ?? 0)].joined(separator:"/")
    }
    func scan()async {
        preview=nil;cuts=[];message="";scanning=true
        do {
            let suggestions=try await JoinScan.scan(r)
            try Task.checkCancellation()
            cuts=suggestions
            if cuts.isEmpty {message="首尾未发现明显硬切。请结合相邻画面核对人物、动作与时序。"}
        }catch {if !Task.isCancelled {message=error.localizedDescription}}
        if !Task.isCancelled {scanning=false}
    }
    func showFrames()async {
        guard let url=r.media?.url else{return}
        images=[]
        let candidate=preview.flatMap{cuts.contains($0) ? $0:nil}
        let start=candidate.flatMap{$0.head ? $0.frame:nil} ?? r.start
        let end=candidate.flatMap{$0.head ? nil:$0.frame} ?? r.end
        var points=[(url,start),(url,end-1)]
        if let prev=pair?.prior,let file=prev.media?.url,FileManager.default.fileExists(atPath:file.path){
            points.insert((file,prev.end-1),at:0)
        }
        var frames=[Image]()
        do {
            for (file,f) in points {
                let gen=Cinema.generator(file)
                gen.requestedTimeToleranceBefore = .zero
                let frame=try await gen.image(at:SeriesMix.time(f))
                frames.append(Image(decorative:frame.image,scale:1))
            }
            try Task.checkCancellation()
            images=frames
        }catch {if !Task.isCancelled {message="无法读取对照帧，请核对素材和剪点。"}}
    }
}

extension Drama {
    func protectsOutPoint(_ e:Int,_ i:Int)->Bool {
        let r=parts[e].shots[i]
        if r.middleGuide != nil || r.lastFrame != nil || r.media?.guidedEnd==true {return true}
        let next=parts[e].shots.dropFirst(i+1).first(where:\.included) ?? parts.dropFirst(e+1).lazy.compactMap{$0.shots.first(where:\.included)}.first
        return next?.tail==true
    }
}

struct JoinNotes:View {
    let book:Drama
    let e:Int,i:Int
    var body:some View {
        let r=book.parts[e].shots[i]
        let pair=book.reviewBoundary(e,i)
        let title=r.link?.label ?? pair?.kind ?? "开场"
        DisclosureGroup("剧情接续 · "+title) {
            VStack(alignment:.leading,spacing:6) {
                if let pair {
                    Text(pair.label).foregroundStyle(iris)
                    let cue=pair.prior.link?.hook.clean ?? ""
                    let prev=pair.prior.captureOnly.handoff
                    Text("承接  "+(cue.isEmpty ? prev:cue))
                }
                let first=String(r.framePrompt.split(separator:"\n").first ?? "")
                Text("入镜  "+(r.link?.entry ?? first))
                Text("收势  "+r.captureOnly.handoff)
                if let light=book.lighting(e,i) {Text("时间  "+light.rawValue)}
                if let hook=r.link?.hook,!hook.clean.isEmpty {Text("钩子  "+hook).foregroundStyle(iris)}
                else if book.parts[e].shots.last(where:\.included)?.id==r.id,e+1<book.parts.count {
                    Text("本集收束  "+book.parts[e].boundaryExcerpt(opening:false)).foregroundStyle(iris)
                }
                if let next=r.continuity?.next,!next.isEmpty {Text("剪辑提示  "+next)}
                if book.parts[e].shots.last(where:\.included)?.id==r.id,e+1<book.parts.count {
                    Text("下集原文开场  "+book.parts[e+1].boundaryExcerpt(opening:true)).foregroundStyle(.secondary)
                }
            }.font(.callout).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
        }
    }
}
