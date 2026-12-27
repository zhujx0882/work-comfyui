import AVFoundation
import Foundation

/// A record for built-in stages only. Never persist HTTP headers, the response,
/// or a third-party workflow. Text equality here is UTF-8, not Unicode equivalence.
struct PromptDelivery:Codable,Equatable {
    enum State:String,Codable {
        case sent="本机请求已核对 · 待云端核验"
        case history="云端工作流一致"
        case media="原文件工作流一致"
        case missing="未返回完整工作流 · 暂停核对"
        case mismatch="云端输入不一致 · 已暂停"
    }
    let kind:String
    let text:String
    let pictures:[String]
    var taskID:String?
    var originals:[String]?
    var middleIndex:Int?
    var motionIndices:[Int]?
    var endIndex:Int?
    var generatedLength:Int?
    var h3Chain:Data?
    var negative:String?
    var qwenChain:String?
    var state:State = .sent
    var isVideo:Bool {kind.hasPrefix("MiniMaxH3")}
    var verified:Bool {state == .media || state == .history}

    static func fields(_ graph:Obj,_ id:String)->Obj? {
        (graph[id] as? Obj)?["inputs"] as? Obj
    }
    // Verify the actual encoder ports, sampler and saved image, including reference order.
    // Ignore ComfyUI's per-node runtime metadata, never the transmitted inputs.
    static func qwenInput(_ graph:Obj)->Self? {
        func entry(_ id:String,_ type:String)->Obj? {
            guard (graph[id] as? Obj)?["class_type"] as? String==type else{return nil}
            return fields(graph,id)
        }
        func linked(_ value:Any?,_ id:String,_ slot:Int=0)->Bool {
            guard let pair=value as? [Any],pair.count==2 else{return false}
            return pair[0] as? String==id && pair[1] as? Int==slot
        }
        let recipe=graph["16"] != nil
        guard entry("1","UNETLoader")?["unet_name"] as? String==QwenStill.model,
              let clip=entry("2","CLIPLoader"),clip["type"] as? String=="qwen_image",
              clip["clip_name"] as? String==QwenStill.encoder,
              entry("3","VAELoader")?["vae_name"] as? String==QwenStill.vae,
              let encoder=entry("4",QwenStill.node),linked(encoder["clip"],"2"),linked(encoder["vae"],"3"),
              let text=encoder["prompt"] as? String,linked(encoder["negative_prompt"],"18"),
              let negative=entry("18","PrimitiveStringMultiline")?["value"] as? String,!negative.clean.isEmpty,
              linked(entry("7","QwenImage21Cache")?["model"],"1"),
              let sample=entry("9","KSampler"),linked(sample["model"],"7"),
              sample["steps"] as? Int==QwenStill.steps,sample["cfg"] as? Double==QwenStill.cfg,
              sample["sampler_name"] as? String=="euler",sample["scheduler"] as? String=="simple",
              sample["denoise"] as? Double==1,linked(sample["positive"],"4"),linked(sample["negative"],"4",1),
              linked(sample["latent_image"],"5"),let decode=entry("11","VAEDecode"),
              linked(decode["samples"],"9"),linked(decode["vae"],"3"),
              let save=entry(recipe ? "16":"12","SaveImage") else{return nil}
        let count=encoder.keys.filter{$0.hasPrefix("images.")}.count
        guard count<=10 else{return nil}
        var names=[String]()
        for i in 0..<count {
            let id=String(recipe ? 989+i:100+i*4)
            guard linked(encoder["images.image_\(i+1)"],id),
                  let file=entry(id,"LoadImage")?["image"] as? String,!file.clean.isEmpty else{return nil}
            names.append(file)
        }
        var output="11"
        if let mask=entry("5","SetLatentNoiseMask") {
            guard !recipe,linked(mask["samples"],"131"),linked(mask["mask"],"135"),
                  linked(entry("131","VAEEncode")?["pixels"],"130"),
                  let merge=entry("136","ImageCompositeMasked"),linked(merge["destination"],"130"),
                  linked(merge["source"],"11"),linked(merge["mask"],"135"),
                  let file=entry("130","LoadImage")?["image"] as? String,!file.clean.isEmpty else{return nil}
            names.append(file);output="136"
        }else if entry("5","EmptyLatentImage")==nil {return nil}
        if recipe,graph["15"] != nil {
            guard linked(entry("15","ImageScale")?["image"],"14"),
                  linked(entry("14","ImageUpscaleWithModel")?["image"],"11") else{return nil}
            output="15"
        }
        guard linked(save["images"],output) else{return nil}
        let nodes=graph.mapValues{($0 as? Obj ?? [:]).filter{$0.key=="class_type" || $0.key=="inputs"}}
        guard let bytes=try? json(nodes) else{return nil}
        return Self(kind:QwenStill.node,text:text,pictures:names,negative:negative,
                    qwenChain:Evo.hash(String(decoding:bytes,as:UTF8.self)))
    }
    func samePrompts(as other:Self)->Bool {
        text.utf8.elementsEqual(other.text.utf8) && negative?.utf8.map{$0}==other.negative?.utf8.map{$0}
    }
    static func read(_ graph:Obj,video:Bool)->Self? {
        if !video,(graph["4"] as? Obj)?["class_type"] as? String==QwenStill.node {return qwenInput(graph)}
        let id=video ? "8":"4"
        guard let kind=(graph[id] as? Obj)?["class_type"] as? String,
              video ? ["MiniMaxH3ImageToVideo","MiniMaxH3ReferenceToVideo"].contains(kind):kind=="CLIPTextEncode",
              let fields=fields(graph,id),let text=fields[video ? "prompt":"text"] as? String else{return nil}
        var inputs=[String]()
        var middleIndex:Int?
        var indices=[Int]()
        func image(_ node:String)->String? {
            guard (graph[node] as? Obj)?["class_type"] as? String=="LoadImage" else{return nil}
            return Self.fields(graph,node)?["image"] as? String
        }
        func source(_ value:Any?,output:Int=0)->String? {
            guard let pair=value as? [Any],pair.count==2,pair[1] as? Int==output else{return nil}
            return pair[0] as? String
        }
        if video {
            let keys=fields.keys.filter{$0=="first_frame" || $0.hasPrefix(H3Inputs.prefix)}.sorted()
            for key in keys {
                guard let node=source(fields[key]),let file=image(node) else{return nil}
                inputs.append(key+"="+file)
            }
            // Ignore disconnected loaders as evidence. Trace each actual guide
            // from the sampler's conditioning input back to the H3 encoder.
            guard (graph["10"] as? Obj)?["class_type"] as? String=="BasicGuider",
                  var head=source(Self.fields(graph,"10")?["conditioning"]) else{return nil}
            var guides=[String]()
            for (node,loader) in [("89","88"),("95","94"),("93","92"),("91","90"),("87","86")] where graph[node] != nil || graph[loader] != nil {
                guard head==node,(graph[node] as? Obj)?["class_type"] as? String==EndGuide.node,
                      let guide=Self.fields(graph,node),source(guide["image"])==loader,
                      source(guide["latent"],output:1)=="8",source(guide["vae"])=="3",let position=guide["frame_idx"] as? Int,
                      (node=="87" ? position==0:position>0),let name=image(loader),
                      let previous=source(guide["positive"]) else{return nil}
                if node=="91" {middleIndex=position}
                indices.insert(position,at:0)
                head=previous
                guides.insert(loader+"="+name,at:0)
            }
            guard head=="8" else{return nil}
            if graph["93"] != nil || graph["95"] != nil {
                guard indices.count==(graph["95"]==nil ? 4:5),indices.first==0,
                      graph["89"] != nil,graph["91"] != nil,graph["93"] != nil,
                      zip(indices,indices.dropFirst()).allSatisfy({$0<$1}) else{return nil}
            }
            inputs+=guides
        }else{
            // Traverse the actual FLUX reference chain from the guider back to the encoder.
            guard (graph["7"] as? Obj)?["class_type"] as? String=="BasicGuider",
                  var ref=source(Self.fields(graph,"7")?["conditioning"]) else{return nil}
            while ref != "4" {
                guard inputs.count<9,let f=Self.fields(graph,ref),
                      let inVAE=source(f["latent"]),
                      let scale=source(Self.fields(graph,inVAE)?["pixels"]),
                      let loader=source(Self.fields(graph,scale)?["image"]),
                      let name=image(loader),let prior=source(f["conditioning"]) else{return nil}
                inputs.insert(name,at:0)
                ref=prior
            }
            if graph["136"] != nil {
                guard source(Self.fields(graph,"12")?["images"])=="136",
                      source(Self.fields(graph,"136")?["destination"])=="130",
                      source(Self.fields(graph,"136")?["mask"])=="135",
                      source(Self.fields(graph,"136")?["source"])=="11",
                      source(Self.fields(graph,"131")?["pixels"])=="130",
                      source(Self.fields(graph,"5")?["samples"])=="131",
                      source(Self.fields(graph,"5")?["mask"])=="135",
                      let name=image("130") else{return nil}
                inputs.append(name)
            }
        }
        return Self(kind:kind,text:text,pictures:inputs,middleIndex:middleIndex,motionIndices:indices.count>3 ? indices:nil,endIndex:video ? Self.fields(graph,"89")?["frame_idx"] as? Int:nil,generatedLength:video ? fields["length"] as? Int:nil)
    }
    func samePictures(as other:Self)->Bool {
        (generatedLength==nil || (generatedLength==other.generatedLength && endIndex==other.endIndex)) && motionIndices==other.motionIndices && middleIndex==other.middleIndex && pictures.elementsEqual(other.pictures,by:{$0.utf8.elementsEqual($1.utf8)})
    }
    func check(_ graph:Obj)->Bool {
        guard let other=Self.read(graph,video:isVideo),other.kind==kind else{return false}
        return (h3Chain == nil || h3Chain==H3Path.chain(graph)) && qwenChain==other.qwenChain && samePrompts(as:other) && samePictures(as:other)
    }
    static func embedded(_ file:URL)async->Obj? {
        if file.pathExtension.lowercased()=="png" {
            guard let bytes=try? Data(contentsOf:file,options:.mappedIfSafe),
                  bytes.starts(with:[137,80,78,71,13,10,26,10]) else{return nil}
            var offset=8
            while offset+12<=bytes.count {
                let size=bytes[offset..<offset+4].reduce(0){$0*256+Int($1)}
                guard size<=bytes.count-offset-12 else{return nil}
                let chunk=bytes[(offset+4)..<(offset+8+size)]
                if chunk.starts(with:"tEXtprompt\0".utf8),size<4_000_000 {
                    return try? obj(Data(chunk.dropFirst(11)))
                }
                offset+=12+size
            }
            return nil
        }
        let asset=AVURLAsset(url:file)
        for format in (try? await asset.load(.availableMetadataFormats)) ?? [] {
            for item in (try? await asset.loadMetadata(for:format)) ?? [] {
                guard let value=try? await item.load(.stringValue),value.utf8.count<4_000_000,
                      value.contains("MiniMaxH3"),let graph=try? obj(Data(value.utf8)),graph["8"] != nil else{continue}
                return graph
            }
        }
        return nil
    }
}

extension Project {
    func preparedRequest(_ graph:Obj,id:String,boardImages:[String],start:String?,end:String?,middle:String?=nil,motionImages:[String]=[])throws->(Data,PromptDelivery?) {
        try SamplingPolicy.validate(graph)
        let data=try json(["prompt":graph,"client_id":id,"prompt_id":id])
        let referenceEdit=guideRecipe?.qwen != nil
        guard referenceEdit || (guideRecipe==nil && ((api==nil && png != true) || (png==true && stillFormat != nil))) else{return (data,nil)}
        let video = !drawingFrame && png != true
        // Decode the exact Data passed to URLSession. Check both the original
        // project and the actual socket payload before recording any receipt.
        guard shots.indices.contains(cursor),let body=try obj(data)["prompt"] as? Obj,
              var input=PromptDelivery.read(body,video:video) else{
            throw Issue("无法核对工作流提示词节点，已在提交前暂停。")
        }
        if video {try validateH3(body)}
        else if let qwen {
            guard input.kind==QwenStill.node,let negative=input.negative,negative.utf8.elementsEqual(qwen.negative.utf8) else{
                throw Issue("千问标准版或负面提示词与定稿不一致，已停止提交。")
            }
        }
        let expected=video ? promptForVideo(cursor):(drawingFrame ? promptForBoard(cursor):shots[cursor])
        guard let expected,expected.utf8.elementsEqual(input.text.utf8) else{
            throw Issue("工作流提示词与任务定稿不同，已在提交前暂停。")
        }
        var files=[String]()
        if video {
            if mode=="参考图视频" {
                let names=[remoteImage].compactMap{$0}+(remotePictures ?? [])
                files=names.enumerated().map{H3Inputs.port($0.offset)+"="+$0.element}
            }else if let remoteImage {files=["first_frame="+remoteImage]}
            if anchorsStart,let name=drawsRefStart ? start:remoteImage {files.append("86="+name)}
            if let motion=motionGuides {
                try checkMotionPlan()
                guard motionImages.count==motion.frames.count,Set(motionImages).count==motionImages.count,
                      motion.indices[1]==input.middleIndex,motion.indices.last==input.endIndex,
                      motion.indices==(input.motionIndices ?? [0,input.middleIndex ?? -1,input.endIndex ?? -1]) else{
                    throw Issue.shot("动作引导图或绑定帧号与定稿不一致，未提交视频")
                }
                files+=zip(motion.ports,motionImages).map{String($0)+"="+$1}
            }else if middleGuide?.index != input.middleIndex || input.motionIndices != nil {
                throw Issue("中间关键帧位置不一致，已暂停。")
            }
            if middleGuide != nil,let middle {files.append("90="+middle)}
            if endGuide != nil,let end {files.append("88="+end)}
        }else if referenceEdit {
            files=[remoteImage].compactMap{$0}+(remotePictures ?? [])
            guard files.count==guideRecipe?.files.count else{throw Issue("千问参考图上传回执缺失")}
        }else{files=boardImages}
        guard files.count==input.pictures.count,zip(files,input.pictures).allSatisfy({$0.utf8.elementsEqual($1.utf8)}) else{
            throw Issue("工作流参考图数量或顺序与任务定稿不同，已在提交前暂停。")
        }
        if video,h3Path != nil {
            guard let chain=H3Path.chain(body),chain==H3Path.chain(graph) else{throw Issue("H3 加速参数与请求不符")}
            input.h3Chain=chain
        }
        input.taskID=id
        if video {
            var paths=[String]()
            if remoteImage != nil {
                if usesBoards && !drawsEnd && !drawsMiddle && !drawsRefStart {paths.append(board(cursor).path)}
                else if let picture {paths.append(picture)}
                paths += extraPictures ?? []
            }
            if anchorsStart,let path=drawsRefStart ? board(cursor).path:picture {paths.append(path)}
            if let motionGuides {paths+=motionGuides.frames.map{$0.file.path}}
            if let middleGuide {paths.append(middleGuide.file.path)}
            if let endGuide {paths.append(endGuide.file.path)}
            if paths.count==files.count {input.originals=paths}
        }else{
            input.originals=guideRecipe?.files.map(\.path) ?? dispatchInfo?.inputs
            if let patch=dispatchInfo?.patch {input.originals=(input.originals ?? [])+[patch.file.path]}
        }
        return (data,input)
    }
    mutating func verifyDelivery(history:Obj?,file:URL)async throws {
        guard let k=workflowCalls?.indices.last,workflowCalls?[k].shot==cursor+1,
              var record=workflowCalls?[k].delivery else{return} // legacy or custom job
        if let history {
            record.state=record.check(history) ? .history:.mismatch
        }else if let graph=await PromptDelivery.embedded(file) {
            record.state=record.check(graph) ? .media:.mismatch
        }else{
            record.state = .missing
        }
        workflowCalls?[k].delivery=record
        guard record.verified else{
            status=record.state.rawValue+"。已保留原任务号，请在任务中心核对，勿重复提交。"
            throw Issue(status)
        }
    }
}
