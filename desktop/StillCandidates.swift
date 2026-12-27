import Foundation
import Vision
import ImageIO
import CoreImage

// 定格多候选：同一提示词换种子出 N 张，本地粗筛（人数、人脸、清晰度）后先检第一名，明确失败时再检一次同批不同图。
// 不调用任何云端或模型服务；粗筛只用于排序，不替代视觉质检结论。
enum StillCandidates {
    static let key="studio.still.candidates"
    // 默认 2 张；1 表示关闭。上限 3，避免一次占用过多云端时间。
    static func count(_ prefs:UserDefaults = .standard)->Int {
        let n=prefs.object(forKey:key)==nil ? 2:prefs.integer(forKey:key)
        return min(3,max(1,n))
    }
    static func seeds(_ base:Int,_ n:Int)->[Int] {
        var result=[base]
        for k in 1..<max(1,n) {
            let mixed:UInt64=UInt64(base) &+ UInt64(k) &* 2654435761
            result.append(Int(mixed % 2147483646)+1)
        }
        return Array(result.prefix(max(1,n)))
    }

    struct Score:Equatable,CustomStringConvertible {
        let people:Int,faces:Int,sharpness:Double
        let expected:Int
        // 人数吻合最重要；其次是清晰度。人数偏差每人扣 1 分，清晰度取 0–1。
        var value:Double {
            let off=expected<0 ? 0:abs(people-expected)
            return -Double(off)+min(1,sharpness)
        }
        var description:String {
            (expected>=0 ? "人物 \(people)/\(expected)":"人物 \(people)")+String(format:" · 清晰度 %.2f",sharpness)
        }
    }

    static func score(_ file:URL,expected:Int)->Score? {
        guard let src=CGImageSourceCreateWithURL(file as CFURL,nil) else{return nil}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:960]
        guard let cg=CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else{return nil}
        let humans=VNDetectHumanRectanglesRequest(),faces=VNDetectFaceRectanglesRequest()
        humans.upperBodyOnly=false
        do {try VNImageRequestHandler(cgImage:cg,options:[:]).perform([humans,faces])}catch{return nil}
        let people=(humans.results ?? []).filter{$0.confidence>=0.6 && $0.boundingBox.height>=0.18}.count
        let face=(faces.results ?? []).filter{$0.confidence>=0.8 && $0.boundingBox.width>=0.04}.count
        // 动画画风下人体检测可能漏检，取人体与人脸两者较大值作为人数估计。
        return Score(people:max(people,face),faces:face,sharpness:sharpness(cg),expected:expected)
    }

    // 灰度拉普拉斯响应的平均绝对值，归一到约 0–1；只用于同一提示词的候选间比较。
    static func sharpness(_ cg:CGImage)->Double {
        let w=min(480,cg.width),h=max(1,cg.height*w/max(1,cg.width))
        var pixels=[UInt8](repeating:0,count:w*h)
        guard let ctx=CGContext(data:&pixels,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else{return 0}
        ctx.interpolationQuality = .medium
        ctx.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
        guard w>2,h>2 else{return 0}
        var total=0.0
        for y in 1..<(h-1) {
            for x in 1..<(w-1) {
                let c=Int(pixels[y*w+x])*4
                let n=Int(pixels[(y-1)*w+x])+Int(pixels[(y+1)*w+x])+Int(pixels[y*w+x-1])+Int(pixels[y*w+x+1])
                total+=Double(abs(c-n))
            }
        }
        return total/Double((w-2)*(h-2))/40
    }

    // 返回得分最高的候选下标；无法评分的候选排在最后，全部无法评分时取第一张。
    static func best(_ scores:[Score?])->Int {
        var pick=0,top = -Double.infinity
        for (k,s) in scores.enumerated() {
            guard let s else{continue}
            if s.value>top {top=s.value;pick=k}
        }
        return pick
    }
}

// Only a reserve selected with the original winner can be used. A recovered
// legacy job, different shot, edited file or reused slot cannot opt itself in.
struct StillReserve:Codable,Equatable {
    let cursor:Int, winner:Int, alternate:Int
    let primaryHash:String, alternateHash:String
}

extension Project {
    func stillCandidate(_ k:Int)->URL {
        folder.appendingPathComponent(String(format:"分镜-%03d-候选%d.png",cursor+1,k+1))
    }
    // 只对 F2.2 结构化定格启用多候选；局部修复、实验步数之外的旧版定格保持单张。
    // Same-shot audit is supplied by the director. Never import an old
    // receipt, cloud filename, seed, video choice or approval into a new job.
    mutating func reuseGuide(from source:Project,audit:ShotAudit)throws ->Bool {
        guard drawingFrame,receipt==nil,cursor==0,shots.count==1,source.shots.count==1,
              source.id != id,source.id==audit.job,audit.passed,source.receipt==nil,
              let key=directorKey,!key.isEmpty,key==source.directorKey,
              let owner=flowProject,owner==source.flowProject,flowEdition==source.flowEdition,
              frameFormat==source.frameFormat,width==source.width,
              let recipe=stillQwen,recipe==source.stillQwen,source.reusedGuide==nil,
              let plan=dispatchInfo,plan.stillEdition==3,plan.patch==nil,
              let draw=plan.draw,let layout=plan.layout,let text=plan.text,!text.clean.isEmpty,
              let prior=source.dispatchInfo,prior.stillEdition==3,prior.patch==nil,
              prior.draw==draw,prior.layout==layout,prior.guideIndex==plan.guideIndex,
              prior.text==text,prior.inputs==plan.inputs,
              let actual=source.workflowCalls?.compactMap(\.delivery).last(where:{!$0.isVideo}),
              actual.verified,actual.kind==QwenStill.node,actual.text.utf8.elementsEqual(text.utf8),actual.negative==recipe.negative,
              audit.stage==(draw == .middle ? "中间帧":draw.rawValue),
              (draw != .middle || (middleGuide?.index==layout.frame && source.middleGuide?.index==layout.frame)),
              (draw != .ending || (endGuide?.index==layout.frame && source.endGuide?.index==layout.frame)),
              staticInputs.map(\.path)==source.staticInputs.map(\.path),
              staticInputs.allSatisfy({let k=$0.path;return imageSeals?[k] != nil && imageSeals?[k]==source.imageSeals?[k]}),
              let hash=source.imageSeals?[source.board(0).path],
              let bytes=try? Data(contentsOf:source.board(0)),PictureReview.hashBytes(bytes)==hash,
              !FileManager.default.fileExists(atPath:board(0).path) else{return false}
        try verifyImages(boardOnly:true)
        try validateMiddleBinding()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try bytes.write(to:board(0),options:.withoutOverwriting)
        boardReady=true;reusedGuide=source.id
        stillSeeds=nil;stillDone=nil;stillReserve=nil
        stillPick="复用已核验的"+audit.stage+" · 送拍前重新质检"
        return true
    }
    mutating func planStillCandidates(_ n:Int) {
        guard n>1,drawingFrame,dispatchInfo?.stillEdition==3,dispatchInfo?.patch==nil,receipt==nil,stillSeeds==nil else{return}
        let base=videoSeed ?? Int.random(in:1...2147483647)
        videoSeed=base
        stillSeeds=StillCandidates.seeds(base,n);stillDone=0;stillPick=nil;stillReserve=nil
    }
    // 本地粗筛后把最优候选复制为分镜图；其余候选保留在任务目录，便于人工比对。
    mutating func pickStillCandidate(into target:URL)throws {
        guard let seeds=stillSeeds else{return}
        let files=seeds.indices.map(stillCandidate)
        guard files.allSatisfy({FileManager.default.fileExists(atPath:$0.path)}) else{throw Issue("定格候选图不完整，已保留任务号，请核对。")}
        let expected=dispatchInfo?.layout?.people.count ?? -1
        let scores=files.map{StillCandidates.score($0,expected:expected)}
        let k=StillCandidates.best(scores)
        try Data(contentsOf:files[k]).write(to:target,options:.atomic)
        stillReserve=nil
        let digest=try PictureReview.hash(target)
        // Pick at most one distinct, readable runner-up. Never copy an old file
        // merely because its name matches a candidate from a different attempt.
        let order=files.indices.filter{$0 != k && scores[$0] != nil}.sorted{
            (scores[$0]?.value ?? 0) > (scores[$1]?.value ?? 0)
        }
        for index in order {
            guard let other=try? PictureReview.hash(files[index]),other != digest else{continue}
            stillReserve=StillReserve(cursor:cursor,winner:k,alternate:index,primaryHash:digest,alternateHash:other)
            break
        }
        let notes=scores.enumerated().map{n,s in "候选\(n+1) "+(s?.description ?? "无法评分")}
        stillPick="选用候选 \(k+1)/\(seeds.count) · "+notes.joined(separator:"；")
        videoSeed=seeds[k]
    }

    mutating func tryAlternateStill(_ report:Inspection,reviewed:String)throws -> Bool {
        guard report.verdict=="fail",report.repairPolicy != "manual",report.strategy != "manual",
              dispatchInfo?.stillEdition==3,dispatchInfo?.patch==nil,receipt==nil,boardReady==true,
              let reserve=stillReserve,reserve.cursor==cursor,let seeds=stillSeeds,stillDone==seeds.count,
              seeds.indices.contains(reserve.winner),seeds.indices.contains(reserve.alternate),
              videoSeed==seeds[reserve.winner],reserve.primaryHash==reviewed,
              reserve.alternateHash != reviewed else{return false}
        let target=board(cursor),other=stillCandidate(reserve.alternate)
        guard try PictureReview.hash(target)==reviewed else{throw Issue("待检帧已更改，停止切换候选。")}
        guard let data=try? Data(contentsOf:other),PictureReview.hashBytes(data)==reserve.alternateHash,
              (try? PictureReview.hash(stillCandidate(reserve.winner)))==reviewed else{return false}
        try data.write(to:target,options:.atomic)
        guard try PictureReview.hash(target)==reserve.alternateHash else{throw Issue("备用帧已更改，请核对后重新质检。")}
        imageSeals?[target.path]=nil
        videoSeed=seeds[reserve.alternate]
        stillPick=(stillPick ?? "")+" · 首选未通过（"+report.reason+"） · 改检候选 \(reserve.alternate+1)/\(seeds.count)"
        stillReserve=nil
        return true
    }
}
