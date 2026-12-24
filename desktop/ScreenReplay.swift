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
    static func clean(_ text:String,names:[String])->String {
        let chunks=text.replacingOccurrences(of:#"(\[\d+%\])"#,with:"\n$1\n",options:.regularExpression)
        return chunks.components(separatedBy:.newlines).map{ line in
            if line.range(of:#"^\[\d+%\]$"#,options:.regularExpression) != nil {return line+" "}
            return line.components(separatedBy:CharacterSet(charactersIn:"。；，,;.\n")).map { clause in
                let lower=clause.lowercased()
                if names.contains(where:clause.contains) || ["reverse playback","plays backwards","rewind","倒放","反向播放","回放","playback freezes"].contains(where:lower.contains) {
                    return "The monitor displays solid magenta"
                }
                return clause.clean
            }.filter{!$0.isEmpty}.joined(separator:". ")
        }.joined(separator:"\n")
    }
    func plateCheck(_ base:CaptureCheck,shot:Reel,style:String)throws->CaptureCheck {
        var check=base
        let remove=Set(check.cueAssets.filter{objects.contains($0.name)}.map(\.id))
        check.refs.removeAll{remove.contains($0.id)}
        check.cueAssets.removeAll{remove.contains($0.id)}
        check.decisions.removeAll{remove.contains($0.asset)}
        check.prompt=Self.clean(shot.framePrompt,names:objects)
        let speech=base.guide.components(separatedBy:.newlines).filter{$0.hasPrefix("Visible Mandarin articulation")}
        check.guide=([style,Self.plate]+speech).joined(separator:"\n")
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
        for k in 0..<(w*h) where rgba[k*4]>175 && rgba[k*4+1]<85 && rgba[k*4+2]>175 {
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
        let first=try await AVAssetImageGenerator(asset:base).image(at:.zero).image
        let anchor=try Self.corners(CIImage(cgImage:first),ctx)
        let cache=frames
        let video=AVVideoComposition(asset:base,applyingCIFiltersWithHandler:{ req in
            do {
                let input=req.sourceImage
                let pts=try Self.corners(input,ctx)
                for (a,b) in zip(pts,anchor) where hypot(a.x-b.x,a.y-b.y)>input.extent.width*0.025 {
                    throw Issue.shot("屏幕位置不稳定，停止合成")
                }
                let n=min(cache.count-1,max(0,Int((req.compositionTime.seconds*24).rounded())))
                let keys=["inputBottomLeft","inputBottomRight","inputTopRight","inputTopLeft"]
                let params=Dictionary(uniqueKeysWithValues:zip(keys,pts.map{CIVector(cgPoint:$0)}))
                let layer=cache[n].applyingFilter("CIPerspectiveTransform",parameters:params)
                req.finish(with:layer.composited(over:input).cropped(to:input.extent),context:ctx)
            } catch {req.finish(with:error)}
        })
        guard let out=AVAssetExportSession(asset:base,presetName:AVAssetExportPresetHighestQuality) else{throw Issue.shot("本机无法创建屏幕合成任务")}
        out.videoComposition=video
        do {try await out.export(to:result,as:.mp4)}
        catch {try? FileManager.default.removeItem(at:result);throw error}
        return result
    }
}

