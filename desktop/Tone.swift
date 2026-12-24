import AVFoundation
import CoreImage

// Match only neighbouring shots in the same scene and with the same art direction.
enum Tone {
    struct Match {
        let range:Range<Int>
        let gain:[Double]
    }
    static func gains(_ reference:[Double],_ sample:[Double])->[Double] {
        let neutral=[1.0,1.0,1.0]
        guard reference.count==3,sample.count==3,
              (reference+sample).allSatisfy({$0.isFinite && $0>28 && $0<235}) else{return neutral}
        let base=reference.reduce(0,+),current=sample.reduce(0,+)
        guard (0.65...1.5).contains(base/current) else{return neutral}
        return (0..<3).map{n in
            let ratio=reference[n]*current/(sample[n]*base)
            return min(1.06,max(0.94,1+0.5*(ratio-1)))
        }
    }
    static func average(_ cg:CGImage)throws->[Double] {
        var pixel=[UInt8](repeating:0,count:4)
        try pixel.withUnsafeMutableBytes{ raw in
            guard let c=CGContext(data:raw.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{throw Issue("无法采集场景色彩")}
            c.interpolationQuality = .high
            c.draw(cg,in:CGRect(x:0,y:0,width:1,height:1))
        }
        return pixel.prefix(3).map{Double($0)}
    }
    static func render(_ input:URL,_ book:Drama,_ scope:Range<Int>)async throws->URL {
        let asset=AVURLAsset(url:input)
        let gen=Cinema.generator(input)
        gen.maximumSize=CGSize(width:192,height:192)
        var offset=0,matches=[Match](),records=[String]()
        for e in scope {
            var reference=[Double](),lastGroup:Int?,lastLook=""
            for i in book.parts[e].shots.indices {
                let r=book.parts[e].shots[i]
                guard r.included else{continue}
                try Task.checkCancellation()
                let middle=offset+r.frames/2,group=book.group(e,i).min() ?? i
                let rgb=try average(try await gen.image(at:SeriesMix.time(middle)).image)
                if group != lastGroup || lastLook != book.look(r) {reference=rgb}
                lastGroup=group;lastLook=book.look(r)
                let gain=gains(reference,rgb)
                if gain.contains(where:{abs($0-1)>0.002}) {
                    matches.append(Match(range:offset..<(offset+r.frames),gain:gain))
                    records.append("第 "+String(e+1)+" 集 · 第 "+String(i+1)+" 镜 · RGB "+gain.map{String(format:"%.3f",$0)}.joined(separator:" / "))
                }
                offset+=r.frames
            }
        }
        let root=input.deletingLastPathComponent()
        try (records.isEmpty ? "未发现需调整的色差，使用原片。":records.joined(separator:"\n")).write(to:root.appendingPathComponent("调色记录.txt"),atomically:true,encoding:.utf8)
        guard !matches.isEmpty else{return input}
        let corrections=matches
        let composition=try await AVVideoComposition.videoComposition(with:asset,applyingCIFiltersWithHandler:{ request in
            let n=Int((request.compositionTime.seconds*24).rounded())
            let image=request.sourceImage
            guard let row=corrections.first(where:{$0.range.contains(n)}) else{request.finish(with:image,context:nil);return}
            let g=row.gain
            let out=image.applyingFilter("CIColorMatrix",parameters:[
                "inputRVector":CIVector(x:g[0],y:0,z:0,w:0),
                "inputGVector":CIVector(x:0,y:g[1],z:0,w:0),
                "inputBVector":CIVector(x:0,y:0,z:g[2],w:0)])
            request.finish(with:out,context:nil)
        })
        guard let session=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetHighestQuality) else{throw Issue("无法创建调色任务")}
        session.videoComposition=composition
        let target=root.appendingPathComponent("调色版.mp4")
        try await session.export(to:target,as:.mp4)
        return target
    }
}
