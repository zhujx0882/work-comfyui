import AVFoundation
import Vision
import SwiftUI

struct InkMark:Sendable {
    let frame:Int,text:String,box:CGRect,confidence:Float
}
struct InkPlan:Sendable {
    let summary:String
    var cut=0.0
    var blocked=false
    var mark:InkMark?
    var samples=[Int]()
    static let clean=Self(summary:"抽检未发现疑似画内字幕")
    static func normalized(_ value:String)->String {
        String(value.lowercased().filter{$0.isLetter || $0.isNumber})
    }
    static func decide(_ marks:[InkMark],_ words:String,_ context:String,_ protected:Bool,_ people:[CGRect])->Self {
        let lines=words.components(separatedBy:.newlines).map{normalized(String($0.split(whereSeparator:{$0=="：" || $0==":"}).last ?? ""))}
        let candidates=marks.filter{m in
            let b=m.box
            return m.confidence>=0.48 && abs(b.midX-0.5)<0.19 && b.midY<0.29 && b.height<0.14 && normalized(m.text).count>=2
        }
        guard let first=candidates.first else{return .clean}
        let label="第 \(first.frame) 帧「"+String(first.text.prefix(25))+"」"
        let review=Self(summary:label+"疑似画内文字，保留原画待复核",mark:first)
        let safe=["招牌","牌匾","书信","手机","屏幕","短信","路牌","看板","海报","账单","字幕卡","题字","车牌","signage","billboard","screen text","phone display","poster"]
        guard !safe.contains(where:context.lowercased().contains) else{return review}
        let matches=candidates.filter{m in
            let t=normalized(m.text)
            return m.confidence>=0.72 && t.count>=4 && lines.contains(where:{$0.contains(t)}) && abs(m.box.midX-0.5)<0.105
        }
        guard Set(matches.map(\.frame)).count>=2,
              let anchor=matches.first,matches.allSatisfy({abs($0.box.midY-anchor.box.midY)<0.035}) else{return review}
        let fail=Self(summary:label+"与对白重复，无法安全裁边，请换选片或单镜重做",blocked:true,mark:anchor)
        let crop=Double(matches.map{$0.box.maxY}.max() ?? 1)+0.018
        let keep=CGRect(x:crop/2+0.02,y:crop+0.015,width:1-crop-0.04,height:1-crop-0.015)
        guard !protected,crop<=0.135,people.allSatisfy({keep.contains($0)}),
              marks.allSatisfy({m in matches.contains(where:{$0.frame==m.frame && $0.box==m.box}) || keep.contains(m.box)}) else{return fail}
        return Self(summary:label+String(format:"匹配对白，整镜统一裁去底部 %.1f%%，待复检",crop*100),cut:crop,mark:anchor,samples:Array(Set(matches.map(\.frame))).sorted())
    }
}
actor CaptionGuard {
    static let shared=CaptionGuard()
    private var memo=[String:InkPlan]()
    private func read(_ cg:CGImage,_ frame:Int)throws->[InkMark] {
        let req=VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages=["zh-Hans","en-US"]
        req.usesLanguageCorrection=false
        req.minimumTextHeight=0.016
        try VNImageRequestHandler(cgImage:cg).perform([req])
        return (req.results ?? []).compactMap{ o in
            guard let t=o.topCandidates(1).first else{return nil}
            return InkMark(frame:frame,text:t.string,box:o.boundingBox,confidence:t.confidence)
        }
    }
    private func generator(_ file:URL)->AVAssetImageGenerator {
        let gen=AVAssetImageGenerator(asset:AVURLAsset(url:file))
        gen.appliesPreferredTrackTransform=true
        gen.maximumSize=CGSize(width:1280,height:1280)
        gen.requestedTimeToleranceBefore = .zero;gen.requestedTimeToleranceAfter = .zero
        return gen
    }
    func scan(_ r:Reel,_ size:CGSize)async throws->InkPlan {
        guard let t=r.media,r.end>r.start else{return InkPlan(summary:"待选择源片")}
        let file=t.url
        let props=try file.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey])
        let protected = !r.moves.isEmpty || r.tail || r.firstFrame != nil || r.lastFrame != nil || r.middleGuide != nil || r.editPiece?.locked==true || t.guidedEnd==true
        let context=r.scene+" "+r.prompt
        let key=[file.path,String(props.contentModificationDate?.timeIntervalSince1970 ?? 0),String(props.fileSize ?? 0),String(r.start),String(r.end),String(protected),r.caption,context,String(describing:size)].joined(separator:"\u{0}")
        if let hit=memo[key] {return hit}
        let gen=generator(file)
        let times=Array(Set(Array(stride(from:r.start+min(3,r.frames-1),to:r.end,by:12))+[r.end-1])).sorted()
        var hits=[InkMark](),mismatch=false
        for f in times {
            try Task.checkCancellation()
            let cg=try await gen.image(at:SeriesMix.time(f)).image
            mismatch = mismatch || abs(Double(cg.width)/Double(cg.height)-size.width/size.height)>0.01
            hits += try read(cg,f)
        }
        var plan=InkPlan.decide(hits,r.caption,context,protected || mismatch,[])
        if plan.cut>0 {
            var subjects=[CGRect]()
            for f in times {
                try Task.checkCancellation()
                let cg=try await gen.image(at:SeriesMix.time(f)).image
                let faces=VNDetectFaceRectanglesRequest(),humans=VNDetectHumanRectanglesRequest()
                humans.upperBodyOnly=false
                try VNImageRequestHandler(cgImage:cg).perform([faces,humans])
                subjects += (faces.results ?? []).map(\.boundingBox)
                subjects += (humans.results ?? []).map(\.boundingBox)
            }
            plan=InkPlan.decide(hits,r.caption,context,protected || mismatch,subjects)
        }
        if memo.count>=240 {memo.removeAll(keepingCapacity:true)}
        memo[key]=plan
        return plan
    }
    func verify(_ master:URL,_ times:[Int],_ label:String,_ words:String)async throws {
        let gen=generator(master)
        for f in times {
            try Task.checkCancellation()
            let cg=try await gen.image(at:SeriesMix.time(f)).image
            let hits=try read(cg,f)
            if hits.contains(where:{ $0.box.midY<0.30 && InkPlan.normalized($0.text).count>=3 && InkPlan.normalized(words).contains(InkPlan.normalized($0.text)) }){
                throw Issue(label+" 裁边后仍有重复文字，请在剪辑工作室检查源片。")
            }
        }
    }
}
