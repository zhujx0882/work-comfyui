import Foundation
import AVFoundation
import CoreImage

// A source clip belongs to the editor, never to the set.
struct ScreenReplay:Codable,Equatable {
    let source:URL
    let take:UUID
    let start:Int,end:Int,freeze:Int
    let objects:[String]
    static func requested(_ text:String)->Bool {
        let s=text.lowercased()
        return ["监视器","电视","屏幕","monitor","screen"].contains(where:s.contains)
            && ["倒放","逆向回放","反向播放","reverse playback","plays backwards","rewind"].contains(where:s.contains)
    }
    static let plate="Fixed camera. A single rectangular monitor with its entire bezel visible, occupying at least one quarter of the frame width. The whole display surface stays flat solid bright magenta (#FF00FF) from start to finish. Opaque flat color, unobstructed corners, empty surface. Hands stop just beside the bezel. Only the named actors in an empty set."
    // Remove the playback clause without erasing the surrounding performance or timing markers.
    static func clean(_ text:String,names:[String],display:String?=nil)->String {
        let chunks=text.replacingOccurrences(of:#"(\[\d+%\])"#,with:"\n$1\n",options:.regularExpression)
        return chunks.components(separatedBy:.newlines).map{ line in
            if line.range(of:#"^\[\d+%\]$"#,options:.regularExpression) != nil {return line+" "}
            return line.components(separatedBy:CharacterSet(charactersIn:"。；，,;.\n")).map { clause in
                let lower=clause.lowercased()
                if names.contains(where:clause.contains) || ["reverse playback","plays backwards","rewind","倒放","反向播放","回放","playback freezes"].contains(where:lower.contains) {
                    // Keep the monitor's blocking when its cue and the replay
                    // object share a clause. Drop all on-screen action.
                    if let display,let device=clause.range(of:"@["+display+"]"),
                       let action=clause.range(of:#"\b(?:shows?|displays?|plays?)\b|显示|播放|倒放"#,options:[.caseInsensitive,.regularExpression],range:device.upperBound..<clause.endIndex) {
                        let place=String(clause[..<action.lowerBound]).clean
                        if !place.contains("倒放"),!names.contains(where:place.contains) {
                            return place+" displays solid magenta"
                        }
                    }
                    return "The monitor displays solid magenta"
                }
                return clause.clean
            }.filter{!$0.isEmpty}.joined(separator:". ")
        }.joined(separator:"\n")
    }
    func plateCheck(_ base:CaptureCheck,shot:Reel,style:String,turns:[H3Line]=[])throws->CaptureCheck {
        var check=base
        let remove=Set(check.cueAssets.filter{objects.contains($0.name)}.map(\.id))
        check.refs.removeAll{remove.contains($0.id)}
        check.cueAssets.removeAll{remove.contains($0.id)}
        check.decisions.removeAll{remove.contains($0.asset)}
        let devices=check.refs.filter{$0.kind=="道具" && Self.device($0.name)}
        check.prompt=Self.clean(shot.framePrompt,names:objects,display:devices.count==1 ? devices.first?.name:nil)
        let speech=base.guide.components(separatedBy:.newlines).filter{$0.hasPrefix("Visible Mandarin articulation")}
        let actors=check.cueAssets.filter{$0.kind=="角色"}
        let roster=actors.map(\.name)
        let fixedCast = !actors.isEmpty && !actors.contains(where:\.groupRole) && Set(roster).count==actors.count &&
            roster.allSatisfy{check.prompt.contains("@["+$0+"]")}
        let limit=fixedCast ? "Exactly \(actors.count) people on set: "+roster.joined(separator:", ")+". Each appears once and keeps their own place. Empty background. No spectators, doubles or reflections.":""
        let display=devices.count==1 ? "The set reference and device reference depict the same single monitor. Keep that one bezel visible.":""
        var handoffs=[String]()
        if fixedCast,!speech.isEmpty,!turns.isEmpty,
           turns.allSatisfy({roster.contains($0.actor) && $0.start>=0 && $0.end>$0.start && $0.end<=shot.end}),
           zip(turns,turns.dropFirst()).allSatisfy({$0.end <= $1.start}) {
            func seconds(_ n:Int)->String {String(format:"%.2fs",locale:Locale(identifier:"en_US_POSIX"),Double(n)/24)}
            for (old,next) in zip(turns,turns.dropFirst()) where old.actor != next.actor {
                handoffs.append("\(old.actor) closes lips by \(seconds(old.end)). Only \(next.actor) speaks at \(seconds(next.start)).")
            }
            if let end=turns.last?.end,end<shot.end {
                handoffs.append("From \(seconds(end)) to the cut, every mouth is closed. React with eyes and hands.")
            }
        }
        check.guide=([style,Self.plate,limit,display]+speech+handoffs).filter{!$0.isEmpty}.joined(separator:"\n")
        check.fixes.append("屏内倒放使用上镜已验收素材，现场仅拍空屏与人物。")
        guard check.refs.contains(where:{$0.kind=="道具" && Self.device($0.name)}),
              !objects.contains(where:check.prompt.contains) else{throw Issue.shot("屏幕回放需绑定监视器或电视标准图，请核对现场道具")}
        return check
    }
    static func device(_ name:String)->Bool {
        ["监视器","电视","屏幕","显示器","monitor","screen"].contains(where:name.lowercased().contains)
    }
    func index(_ frame:Int)->Int {
        end-1-(end-start-1)*min(max(0,frame),freeze-1)/max(1,freeze-1)
    }
}
extension Drama {
    // Recover an already paid plate, never an empty screen as a take.
    // Older releases cleared job on a compositor error. Match both ends
    // of the edit and reject ambiguous jobs, even with identical names.
    func replayPlate(_ e:Int,_ i:Int,jobs:[Project])throws->Project? {
        let r=parts[e].shots[i]
        guard r.job==nil,!r.accepted,r.status.contains("屏幕合成失败"),
              let plan=try replayPlan(e,i) else{return nil}
        let signature=fingerprint(e,i)
        let matches=jobs.filter { p in
            p.completed && p.flowProject==id && p.directorKey==signature &&
            p.screenReplay==plan && p.shots.count==1 && p.receipt==nil &&
            r.takes.allSatisfy{$0.job != p.id} &&
            (r.replayPlateID==nil || p.id==r.replayPlateID)
        }
        guard matches.count==1,let p=matches.first,
              ExhibitAsset(url:p.clip(0),label:"").available else{
            throw Issue.shot("屏幕合成失败 · 未能唯一匹配已下载的底片，请核对原片和上镜选片。未重复提交视频")
        }
        return p
    }
    func replayPlan(_ e:Int,_ i:Int)throws->ScreenReplay? {
        let r=parts[e].shots[i]
        guard ScreenReplay.requested(r.framePrompt) else{return nil}
        guard let (n,j)=previousIndex(e,i),n==e else{throw Issue.shot("倒放需要本集上一镜作为回放源")}
        let prev=parts[e].shots[j]
        guard let t=prev.media,prev.job==nil,acceptedShot(e,j),fresh(e,j),prev.end>prev.start,prev.start>=0 else{
            throw Issue.shot("屏幕倒放缺少合格源片，请先完成第 \(e+1) 集第 \(j+1) 镜并通过质检")
        }
        guard r.firstFrame==nil,r.lastFrame==nil,r.middleGuide==nil,!r.tail,r.qcRepair?.splitAt==nil else{
            throw Issue.shot("屏幕回放需要独立的空屏镜头，请核对指定帧、接镜与拆镜设置")
        }
        let props=visualAssets(r).filter{$0.kind=="道具" && !ScreenReplay.device($0.name) && !$0.name.clean.isEmpty}
        let clauses=r.framePrompt.components(separatedBy:CharacterSet(charactersIn:"。；，,;.\n"))
        let names=props.filter{item in
            let mentions=clauses.filter{$0.contains(item.name)}
            return !mentions.isEmpty && mentions.allSatisfy{line in
                let l=line.lowercased()
                return ["监视器","电视","屏幕","屏内","画面中","回放","倒放","monitor","screen","backward","rewind"].contains(where:l.contains)
            }
        }.map(\.name)
        guard !names.isEmpty,names.allSatisfy({prev.framePrompt.contains($0) || visualAssets(prev).map(\.name).contains($0)}) else{
            throw Issue.shot("无法确定仅在屏内展示的物件，请在分镜标明“监视器内倒放上一镜的道具名称”，并核对上一镜素材")
        }
        let cues=try ShotCues.intervals(r.framePrompt,end:r.end)
        let stop=cues.first{cue in ["按停","停格","暂停","presses stop","playback freezes"].contains(where:cue.text.lowercased().contains)}?.span.lowerBound ?? r.end
        guard stop>0 else{throw Issue.shot("回放停格时间必须晚于起点")}
        return ScreenReplay(source:t.url,take:t.id,start:prev.start,end:prev.end,freeze:stop,objects:names)
    }
}

extension ScreenReplay {
    static func corners(_ image:CIImage,_ context:CIContext)throws->[CGPoint] {
        let rect=image.extent
        let w=256,h=Int((rect.height*256/rect.width).rounded())
        guard h>0,h<=1024 else{throw Issue.shot("屏幕比例不支持")}
        let sx=rect.width/CGFloat(w),sy=rect.height/CGFloat(h)
        var rgba=[UInt8](repeating:0,count:w*h*4)
        let small=image.transformed(by:CGAffineTransform(translationX:-rect.minX,y:-rect.minY)).transformed(by:CGAffineTransform(scaleX:1/sx,y:1/sy))
        rgba.withUnsafeMutableBytes { bytes in
            context.render(small,toBitmap:bytes.baseAddress!,rowBytes:w*4,bounds:CGRect(x:0,y:0,width:w,height:h),format:.RGBA8,colorSpace:CGColorSpaceCreateDeviceRGB())
        }
        var points=[CGPoint]()
        // The monitor can dim during playback. Key on chroma instead of
        // absolute brightness so the same panel can still be tracked.
        for k in 0..<(w*h) {
            let rb=min(Int(rgba[k*4]),Int(rgba[k*4+2]))
            guard rb>=100,rb-Int(rgba[k*4+1])>=80 else{continue}
            points.append(CGPoint(x:k%w,y:h-1-k/w))
        }
        let error=Issue.shot("无法可靠定位屏幕四角，存在遮挡、色块缺失或多屏，请重拍固定机位空屏")
        guard points.count>w*h/50,points.count<w*h*3/4 else{throw error}
        let signs=[(-1.0,-1.0),(1.0,-1.0),(1.0,1.0),(-1.0,1.0)]
        var quad=[CGPoint]()
        for (a,b) in signs {
            guard let p=points.max(by:{a*$0.x+b*$0.y<a*$1.x+b*$1.y}),
                  p.x>1,p.y>1,p.x<CGFloat(w-2),p.y<CGFloat(h-2) else{throw error}
            quad.append(p)
        }
        var area=0.0
        for i in 0..<4 {
            let p=quad[i],q=quad[(i+1)%4],r=quad[(i+2)%4]
            guard hypot(q.x-p.x,q.y-p.y)>14,(q.x-p.x)*(r.y-q.y)>(q.y-p.y)*(r.x-q.x) else{throw error}
            area+=p.x*q.y-q.x*p.y
        }
        let coverage=Double(points.count)*2/area
        guard coverage>0.985,coverage<1.16 else{throw error}
        // Bitmap rows were converted to bottom-left CI coordinates above.
        return quad.enumerated().map { i,p in
            CGPoint(x:rect.minX+(p.x+0.5+signs[i].0*0.6)*sx,y:rect.minY+(p.y+0.5+signs[i].1*0.6)*sy)
        }
    }
    static func verifyTrack(_ pts:[CGPoint],first:[CGPoint],previous:[CGPoint],width:CGFloat)throws {
        let error=Issue.shot("屏幕跳位或变形，已停止合成")
        guard pts.count==4,first.count==4,previous.count==4,width>0 else{throw error}
        for i in pts.indices {
            let next=(i+1)%4
            func distance(_ p:CGPoint,_ q:CGPoint)->CGFloat {hypot(p.x-q.x,p.y-q.y)}
            let edge=distance(first[i],first[next])
            let ratio=distance(pts[i],pts[next])/edge
            // Bound motion against the preceding frame AND the original
            // panel. A cut to another screen must not inherit the overlay.
            guard (0.70...1.35).contains(ratio),
                  distance(pts[i],previous[i])<=min(width*0.03,edge*0.13),
                  distance(pts[i],first[i])<=min(width*0.10,edge*0.34) else{throw error}
        }
    }

    // AVVideoComposition may request frames out of order. Validate the
    // entire trajectory in presentation order before emitting any media.
    static func trajectory(_ asset:AVAsset,_ ctx:CIContext)async throws->[[CGPoint]] {
        guard let track=try await asset.loadTracks(withMediaType:.video).first else{throw Issue.shot("回放底片没有视频轨")}
        let reader=try AVAssetReader(asset:asset)
        let stream=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        stream.alwaysCopiesSampleData=false
        reader.add(stream)
        guard reader.startReading() else{throw Issue.shot("无法读取回放底片")}
        defer{if reader.status == .reading {reader.cancelReading()}}
        var path=[[CGPoint]]()
        while let sample=stream.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let n=path.count
            let time=CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard n<384,abs(time*24-Double(n))<0.1,let buffer=CMSampleBufferGetImageBuffer(sample) else{
                throw Issue.shot("回放底片时序异常，请核对 24 帧素材")
            }
            do {
                let image=CIImage(cvPixelBuffer:buffer)
                let pts=try corners(image,ctx)
                if let first=path.first,let previous=path.last {
                    try verifyTrack(pts,first:first,previous:previous,width:image.extent.width)
                }
                path.append(pts)
            }catch{throw Issue.shot("第 \(n) 帧 · "+error.localizedDescription)}
        }
        guard reader.status == .completed,!path.isEmpty else{throw Issue.shot("回放底片读取不完整")}
        return path
    }
    // Only replace magenta pixels inside the tracked quadrilateral. Skin,
    // clothing and the bezel remain in front even when a hand crosses it.
    static func keyed(_ layer:CIImage,over input:CIImage)->CIImage {
        func channel(_ v:CIVector)->CIImage {
            input.applyingFilter("CIColorMatrix",parameters:["inputRVector":v,"inputGVector":v,"inputBVector":v])
        }
        let red=channel(CIVector(x:12,y:-12,z:0,w:0))
        let blue=channel(CIVector(x:0,y:-12,z:12,w:0))
        let matte=red.applyingFilter("CIMinimumCompositing",parameters:[kCIInputBackgroundImageKey:blue])
            .applyingFilter("CIColorClamp",parameters:["inputMinComponents":CIVector(x:0,y:0,z:0,w:0),"inputMaxComponents":CIVector(x:1,y:1,z:1,w:1)])
        return layer.composited(over:input).applyingFilter("CIBlendWithMask",parameters:[
            kCIInputBackgroundImageKey:input,kCIInputMaskImageKey:matte]).cropped(to:input.extent)
    }
    func composite(_ plate:URL)async throws->URL {
        let result=plate.deletingLastPathComponent().appendingPathComponent("回放-"+UUID().uuidString+".mp4")
        let base=AVURLAsset(url:plate)
        let generator=AVAssetImageGenerator(asset:AVURLAsset(url:source))
        generator.appliesPreferredTrackTransform=true
        generator.maximumSize=CGSize(width:512,height:512)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard end>start,start>=0,freeze>0,freeze<=360 else{throw Issue.shot("回放源范围无效")}
        var frames=[CIImage]()
        for i in 0..<freeze {
            try Task.checkCancellation()
            let cg=try await generator.image(at:CMTime(value:Int64(index(i)),timescale:24)).image
            frames.append(CIImage(cgImage:cg))
        }
        let ctx=CIContext(options:[.cacheIntermediates:false])
        let path=try await Self.trajectory(base,ctx)
        let cache=frames
        let video=AVVideoComposition(asset:base,applyingCIFiltersWithHandler:{ req in
            do {
                let input=req.sourceImage
                let frame=Int((req.compositionTime.seconds*24).rounded())
                guard path.indices.contains(frame) else{throw Issue.shot("屏幕轨迹与画面帧号不一致")}
                let pts=path[frame]
                let n=min(cache.count-1,frame)
                let keys=["inputBottomLeft","inputBottomRight","inputTopRight","inputTopLeft"]
                let params=Dictionary(uniqueKeysWithValues:zip(keys,pts.map{CIVector(cgPoint:$0)}))
                let layer=cache[n].applyingFilter("CIPerspectiveTransform",parameters:params)
                req.finish(with:Self.keyed(layer,over:input),context:ctx)
            } catch {req.finish(with:error)}
        })
        guard let out=AVAssetExportSession(asset:base,presetName:AVAssetExportPresetHighestQuality) else{throw Issue.shot("本机无法创建屏幕合成任务")}
        out.videoComposition=video
        do {try await out.export(to:result,as:.mp4)}
        catch {try? FileManager.default.removeItem(at:result);throw error}
        return result
    }
}

