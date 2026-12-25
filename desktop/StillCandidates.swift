import Foundation
import Vision
import ImageIO
import CoreImage

// FLUX 定格多候选：同一提示词换种子出 N 张，本地粗筛（人数、人脸、清晰度）后只把最优一张送视觉质检。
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

extension Project {
    func stillCandidate(_ k:Int)->URL {
        folder.appendingPathComponent(String(format:"分镜-%03d-候选%d.png",cursor+1,k+1))
    }
    // 只对 F2.2 结构化定格启用多候选；局部修复、实验步数之外的旧版定格保持单张。
    mutating func planStillCandidates(_ n:Int) {
        guard n>1,drawingFrame,dispatchInfo?.stillEdition==3,dispatchInfo?.patch==nil,receipt==nil,stillSeeds==nil else{return}
        let base=videoSeed ?? Int.random(in:1...2147483647)
        videoSeed=base
        stillSeeds=StillCandidates.seeds(base,n);stillDone=0;stillPick=nil
    }
    // 本地粗筛后把最优候选复制为分镜图；其余候选保留在任务目录，便于人工比对。
    mutating func pickStillCandidate(into target:URL)throws {
        guard let seeds=stillSeeds else{return}
        let files=seeds.indices.map(stillCandidate)
        guard files.allSatisfy({FileManager.default.fileExists(atPath:$0.path)}) else{throw Issue("定格候选图不完整，已保留任务号，请核对。")}
        let expected=dispatchInfo?.layout?.people.count ?? -1
        let scores=files.map{StillCandidates.score($0,expected:expected)}
        let k=StillCandidates.best(scores)
        if FileManager.default.fileExists(atPath:target.path) {try FileManager.default.removeItem(at:target)}
        try FileManager.default.copyItem(at:files[k],to:target)
        let notes=scores.enumerated().map{n,s in "候选\(n+1) "+(s?.description ?? "无法评分")}
        stillPick="选用候选 \(k+1)/\(seeds.count) · "+notes.joined(separator:"；")
        videoSeed=seeds[k]
    }
}
