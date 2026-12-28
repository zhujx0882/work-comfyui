import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

enum GuideKind:String,Codable,CaseIterable {
    case angle="人像多角度", pair="双图一致性", wardrobe="FLUX 换装", board="分镜预演", upscale="高清放大"
}
enum PortraitView:String,CaseIterable,Codable {
    case left="左前 45°", right="右前 45°", profile="左侧 90°", rear="背面", close="面部特写"
    var direction:String {
        switch self {
        case .left:return "从人物左前方 45 度拍摄，左脸靠近镜头"
        case .right:return "从人物右前方 45 度拍摄，右脸靠近镜头"
        case .profile:return "从人物左侧 90 度拍摄，严格侧脸，只见一侧眼睛"
        case .close:return "正面头肩特写，头顶完整，清晰呈现眉眼、五官和领口，保留发饰"
        case .rear:return "从人物正后方拍摄背影，保持发型轮廓，头部不回转"
        }
    }
}

// A recipe records the precise inputs the user reviewed. A generated picture
// never replaces a master or a style variant. One project job = one PNG.
struct GuideInput:Codable,Equatable {
    let id:UUID
    let file:URL
    let line:String
    let version:Int
    init(_ item:ArtItem)throws {
        guard item.kind != "声线",let url=item.image,url.isFileURL,!item.needsStandard else{throw Issue("请先绑定「"+item.name+"」的标准图")}
        id=item.id;file=url;line=item.standardLine;version=item.version
    }
    func matches(_ item:ArtItem)->Bool {
        id==item.id && file==item.image && version==item.version && line==item.standardLine
    }
}
struct GuideRecipe:Codable,Equatable {
    let kind:GuideKind
    let title:String
    let sources:[GuideInput]
    var frame:URL?
    let style:String
    let target:UUID?
    let shotText:String?
    let prompt:String
    let width:Int,height:Int
    let seed:Int
    var view:PortraitView?,baseDigest:String?,retake:Bool?
    var remedy:AssetRemedy?
    var mask:URL?
    var qwen:QwenStill?
    var motionKey:String?
    var motionSourceKey:String?  // Stable across changes to the per-frame repair advice.
    var motionEdit:Bool {motionKey != nil && kind == .board && qwen != nil && target != nil}
    var files:[URL] { sources.map(\.file)+[frame,mask].compactMap{$0} }
    var label:String {"\(width) × \(height) · PNG"}
    var workflow:String {
        if kind == .wardrobe {return "FLUX.2 Klein · 局部换装 · 8 步"+(enhance ? " + Real-ESRGAN":"")}
        if kind == .upscale {return "Real-ESRGAN · "+title}
        if qwen != nil {return QwenStill.label+" · "+title+(enhance ? " + Real-ESRGAN":"")}
        return "千问 2.1 Turbo · "+title+" · 8 步"+(enhance ? " + Real-ESRGAN":"")
    }
    var enhance:Bool {kind == .wardrobe ? (min(width,height)>1024 || max(width,height)>2048) : (kind == .upscale || max(width,height)>1536)}
    static func pixels(_ file:URL)throws->(Int,Int) {
        guard file.isFileURL,let length=try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              length<=32*1024*1024,let image=CGImageSourceCreateWithURL(file as CFURL,nil),
              let data=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString:Any],
              let w=data[kCGImagePropertyPixelWidth] as? Int,let h=data[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,max(w,h)<=16384, w*h<=32_000_000 else {throw Issue("参考图缺失或无法读取，请使用 32 MB 以内的 PNG 或 JPEG。")}
        return (data[kCGImagePropertyOrientation] as? Int ?? 1)>=5 ? (h,w):(w,h)
    }
    func checkResult(_ url:URL)throws {
        let (w,h)=try Self.pixels(url)
        guard w==width,h==height else{throw Issue("参考图返回尺寸与任务不符，已停止绑定。")}
    }
    func graph(_ paths:[String])throws->Obj {
        if kind == .wardrobe {return try wardrobeGraph(paths)}
        guard mask==nil,paths.count==files.count,(1...(motionEdit ? 9:2)).contains(paths.count),!paths.contains(where:{$0.clean.isEmpty}),
              kind != .pair || (sources.count==2 && sources[0].id != sources[1].id),
              width>0,height>0,max(width,height)<=4096 else{throw Issue("参考图数量、输入顺序或尺寸无效")}
        var g=Obj()
        func node(_ id:String,_ name:String,_ args:Obj){g[id]=["class_type":name,"inputs":args] as Obj}
        func link(_ id:String,_ index:Int=0)->[Any]{[id,index]}
        for (i,file) in paths.enumerated(){node(String(989+i),"LoadImage",["image":file])}
        var image="989"
        if let qwen,kind != .upscale {
            let factor=enhance ? 2:1
            g=qwen.graph(prompt,seed:seed,width:width/factor,height:height/factor,refs:paths,recipe:true)
            image="11"
        }else if kind != .upscale {
            node("1","UNETLoader",["unet_name":"Qwen/qwen_image_2.1_turbo_int8_convrot.safetensors","weight_dtype":"default"])
            node("2","CLIPLoader",["clip_name":"Qwen/qwen3vl_8b_int8_convrot.safetensors","type":"qwen_image","device":"default"])
            node("3","VAELoader",["vae_name":"Qwen/qwen_image_2.1_vae_bf16.safetensors"])
            var encode:Obj=["clip":link("2"),"vae":link("3"),"prompt":prompt,"negative_prompt":"","resolution":1024]
            for i in paths.indices {encode["images.image_\(i+1)"]=link(String(989+i))}
            node("4","TextEncodeQwenImage21",encode)
            let factor=enhance ? 2:1
            node("5","EmptyLatentImage",["width":width/factor,"height":height/factor,"batch_size":1])
            node("6","RandomNoise",["noise_seed":seed])
            node("7","QwenImage21Cache",["model":link("1"),"device":"cpu","dtype":"default"])
            node("8","CFGGuider",["model":link("7"),"positive":link("4"),"negative":link("4",1),"cfg":1.0])
            node("9","KSamplerSelect",["sampler_name":"euler"])
            // The distilled weights require the Turbo template's eight intervals.
            node("10","ManualSigmas",["sigmas":"1.0, 0.978453, 0.95418, 0.926626, 0.89508, 0.845148, 0.704534, 0.414568, 0"])
            node("11","SamplerCustomAdvanced",["noise":link("6"),"guider":link("8"),"sampler":link("9"),"sigmas":link("10"),"latent_image":link("5")])
            node("12","VAEDecode",["samples":link("11"),"vae":link("3")])
            image="12"
        }
        if enhance {
            node("13","UpscaleModelLoader",["model_name":"RealESRGAN_x4plus.safetensors"])
            node("14","ImageUpscaleWithModel",["image":link(image),"upscale_model":link("13")])
            node("15","ImageScale",["image":link("14"),"width":width,"height":height,"crop":"disabled","upscale_method":"area"])
            image="15"
        }
        node("16","SaveImage",["images":link(image),"filename_prefix":"Zhijia/Still_\(seed)"])
        return g
    }
}

struct GuideRecord:Codable,Equatable,Identifiable {
    let id:UUID
    let recipe:GuideRecipe
    var image:URL?
    var pending:Bool {image==nil}
    var item:ArtItem {
        ArtItem(id:id,kind:"辅助参考",name:recipe.title,detail:"同一批角色的辅助画面，仅参考角度和构图，不增加人物，不改变标准图身份和服装。"+recipe.sources.map(\.line).joined(separator:"、"),image:image)
    }
}

extension Reel {
    var guideText:String {
        [scene,beat?.line,continuity?.line,prompt.components(separatedBy:"\n对白：").first].compactMap{$0}.joined(separator:"\n")
    }
}

extension Drama {
    func boardScene(_ shot:Reel)->String {
        ([shot.guideText]+displayInstructions(shot.captureOnly)).joined(separator:"\n")
    }
    func makeGuide(_ kind:GuideKind,_ ids:[UUID],shot:Reel?,angle:PortraitView = .left,
                   instruction:String="",frame:URL?=nil)throws->GuideRecipe {
        let assets=shot.map{styledArt($0)} ?? art
        let chosen=try ids.map{id->ArtItem in
            guard let a=assets.first(where:{$0.id==id}) else{throw Issue("所选资产已移除")}
            return a
        }
        guard let a=chosen.first,Set(ids).count==ids.count,
              frame==nil || (kind == .board && ids.count==1),
              kind == .board ? (1...2).contains(ids.count) : ids.count==(kind == .pair ? 2:1)
        else{throw Issue("请选择对应数量的不同参考图")}
        guard kind == .upscale || kind == .board || a.kind=="角色" else {throw Issue("请将角色设为主图")}
        let inputs=try chosen.map{try GuideInput($0)}
        let files=inputs.map(\.file)+(frame.map{[$0]} ?? [])
        guard Set(files).count==files.count else{throw Issue("两张图片相同，请更换第二张图")}
        let (w,h)=try GuideRecipe.pixels(files[0])
        if files.count==2 {_=try GuideRecipe.pixels(files[1])}
        let lookName=shot.map{look($0)} ?? style
        let tall=VideoFormat(rawValue:width)?.portrait ?? false
        var size: (Int,Int) = (tall ? StillFormat.tall2:StillFormat.wide2).size
        let title:String,rule:String
        switch kind {
        case .wardrobe:throw Issue("换装需要服装图和局部遮罩。")
        case .angle:
            title=a.name+" · "+angle.rawValue
            let crop=angle == .close ? "头肩构图。":"从发顶到双脚完整入画，保持站姿。"
            rule="以 <image1> 为唯一身份基准。"+angle.direction+"。"+crop+"只移动相机，严格保留原图画风、领型、配色、发型、年龄、配饰和左右不对称细节。纯色背景。"
            size=portraitQuality.format("角色").size
        case .pair:
            title=a.name+" × "+chosen[1].name
            switch chosen[1].kind {
            case "角色":rule="将 <image1> 和 <image2> 的两个人物放在同一个镜头中，第一人居画面左、第二人居右，各出现一次。不得交换或混合脸、服饰和发型；根据动作安排视线和手势。"
            case "造型":rule="保留 <image1> 的人物身份、面部和体型，只使用 <image2> 的服饰与造型，忽略第二张人脸。"
            case "场景":rule="将 <image1> 的人物置于 <image2> 的环境，保留原脸、衣服，匹配透视、地面接触和光影。"
            default:rule="保留 <image1> 中角色的身份与服饰，让其自然使用 <image2> 的道具。保持道具尺寸、颜色、朝向与手指接触。"
            }
        case .board:
            guard let r=shot,!r.prompt.clean.isEmpty else{throw Issue("请先完成本镜分镜")}
            if let e=parts.firstIndex(where:{$0.shots.contains(where:{$0.id==r.id})}),
               let i=parts[e].shots.firstIndex(where:{$0.id==r.id}) {
                title=parts[e].name+" · 第 \(i+1) 镜 · "+a.name
            }else{title="分镜预演 · "+a.name}
            rule="提取这一镜开场瞬间，生成单幅电影分镜。依序保持每张资产图的身份和物体归属。"+(frame==nil ? "":"<image2> 是构图示例，只借鉴景别、镜位和光线，不复制示例人物。")+"\n"+boardScene(r)
        case .upscale:
            title=a.name+" · 高清放大";rule=""
            let scale=min(2,4096/Double(max(w,h)),sqrt(8_388_608/Double(w*h)))
            guard scale>1.01 else{throw Issue("该图已达到高清尺寸上限，保留原图即可。")}
            size=(Int((Double(w)*scale).rounded()),Int((Double(h)*scale).rounded()))
        }
        let numbered=inputs.enumerated().map{index,input in
            let item=chosen[index]
            let line=item.displayType==nil ? input.line:(shot?.forThisShot(item.neutral).line ?? item.standardLine)
            // Only describe visible locks of hair in profile. Keep source metadata intact for review.
            if kind == .angle,angle == .profile,item.detail.contains("右鬓") {
                let visible=line.replacingOccurrences(of:"右鬓(?:垂|有)?一缕白发(?:（自身右侧）)?",with:"",options:.regularExpression)
                return "<image\(index+1)> "+visible
            }
            return "<image\(index+1)> "+line
        }.joined(separator:"\n")
        let drawingStyle=portraitTarget(a,style:lookName)?.text ?? (lookName.clean.isEmpty ? "严格沿用参考图的绘制媒介、线条、明暗和色彩。":lookName)
        let occlusion=kind == .angle && angle == .profile && a.detail.contains("右鬓") ? "严格左侧机位。左耳与左鬓在近侧，右鬓完全藏于头部远侧，右鬓的特征不得镜像到左侧。近侧发色沿用左鬓基准。腰带、编绳与挂件的颜色和层次保持原样。":""
        let prompt=kind == .upscale ? title:[numbered,"画风 "+drawingStyle,rule+occlusion,instruction.clean,ScreenLanguage.rule,"只输出单幅画面，标准图如含多视角只提取同一身份。避免拼贴、字幕、水印、重复人物和肢体错位。"].joined(separator:"\n")
        var recipe=GuideRecipe(kind:kind,title:title,sources:inputs,frame:frame,style:lookName,
                           target:kind == .board ? shot?.id:nil,shotText:kind == .board ? shot.map{boardScene($0)}:nil,prompt:prompt,width:size.0,height:size.1,seed:Int.random(in:1...2147483647))
        if kind != .upscale {recipe.qwen=qwen}
        if kind == .angle {recipe.view=angle;recipe.baseDigest=try PictureReview.hash(files[0])}
        return recipe
    }
    func usableGuide(_ guide:GuideRecord,for shot:Reel)->Bool {
        guard let url=guide.image,url.isFileURL,FileManager.default.fileExists(atPath:url.path),
              guide.recipe.style==look(shot),guide.recipe.target==nil || (guide.recipe.target==shot.id && guide.recipe.shotText==boardScene(shot)) else{return false}
        if let view=guide.recipe.view,let source=guide.recipe.sources.first,let a=art.first(where:{$0.id==source.id}),source.matches(a),!viewReady(guide,a,view) {return false}
        let styled=styledArt(shot)
        return guide.recipe.sources.allSatisfy{source in
            shot.refs.contains(source.id) && styled.contains(where:source.matches)
        }
    }
    func activeGuide(_ r:Reel)->GuideRecord? {
        guard let id=r.guideID,r.firstFrame==nil,r.many ?? multi ?? false,
              let guide=guides?.first(where:{$0.id==id}),usableGuide(guide,for:r) else{return nil}
        return guide
    }
    mutating func selectGuide(_ id:UUID?,_ e:Int,_ i:Int,checkBoundary:Bool=true)throws {
        guard parts.indices.contains(e),parts[e].shots.indices.contains(i) else{throw Issue("请先选择一个镜头")}
        var r=parts[e].shots[i]
        guard r.job==nil else{throw Issue("请先核对本镜已提交任务。")}
        if let id {
            guard let guide=guides?.first(where:{$0.id==id}),usableGuide(guide,for:r) else{throw Issue("请核对本镜的出场资产、风格和参考图版本。")}
            guard r.firstFrame==nil else{throw Issue("本镜已有指定首帧，请先确认是否清除。")}
            r.many=true
            guard guide.recipe.kind == .wardrobe || basePictures(r).count+(r.tail ? 1:0)<9 else{throw Issue("九个参考位已满，保留尾帧与原资产。")}
        }
        let costumeBefore=activeGuide(r)?.recipe.kind == .wardrobe
        r.guideID=id
        parts[e].shots[i]=r
        if checkBoundary && (costumeBefore || activeGuide(r)?.recipe.kind == .wardrobe) {
            detachOldOutfit(e,i)
        }
    }
}

extension Director {
    func guideProject(_ s:Studio,_ recipe:GuideRecipe)throws->Project {
        guard s.ready || s.managed else{throw Issue("请先连接烟火 AI 或绑定优云。")}
        var p=Project(address:s.ready ? s.client?.root.absoluteString ?? "":Studio.loop,shots:[recipe.prompt],width:book.width,mode:recipe.kind.rawValue)
        if !s.ready || (s.managed && s.connectedHost != nil && s.connectedHost==(try? s.cloudAPI().account.binding)){p.cloudID=s.boundID}
        p.png=true;p.guideRecipe=recipe
        p.api=try json(recipe.graph(recipe.files.indices.map{"pending-\($0).png"}))
        p.picture=recipe.files.first?.path
        p.extraPictures=recipe.files.dropFirst().map(\.path)
        p.creationGoal=book.title+" · "+recipe.title
        return p
    }
    func collectGuide(_ project:Project)throws {
        guard let k=book.guides?.firstIndex(where:{$0.id==project.id && $0.pending && $0.recipe==project.guideRecipe}),
              let url=project.localStill,let recipe=project.guideRecipe else{return}
        try recipe.checkResult(url)
        let dest=try book.copyIn(url)
        book.guides?[k].image=dest
        try save()
    }
    func createGuides(_ s:Studio,_ recipes:[GuideRecipe],resume:UUID?=nil,nested:Bool=false)async throws {
        guard (1...5).contains(recipes.count) else{throw Issue("每批最多五张辅助图")}
        guard resume != nil || book.guides?.contains(where:\.pending) != true else{throw Issue("先核对上次辅助图任务，避免重复提交。")}
        let wasDirecting=s.directing
        if nested {guard !s.pause,!stop,!Task.isCancelled else{throw CancellationError()}}else{s.pause=false;stop=false}
        s.directing=true;s.cancelIdle()
        defer{s.directing=wasDirecting;if !nested {s.pause=false;s.monitorAfterInterruption()}}
        for (n,recipe) in recipes.enumerated() {
            if stop || s.pause {return}
            var job:Project
            if let resume {
                guard recipes.count==1,book.guides?.contains(where:{$0.id==resume && $0.pending})==true,
                      let existing=Project.read().first(where:{$0.id==resume && $0.guideRecipe==recipe}) else{throw Issue("找不到原任务记录，未重新提交")}
                job=existing
            }else{
                if !nested,recipe.view != nil,let input=recipe.sources.first {
                    guard var actor=book.art.first(where:{$0.id==input.id}) else{throw Issue("缺少视角原图")}
                    if let variant=actor.variants?[recipe.style] {actor.image=variant}
                    guard input.matches(actor),let digest=recipe.baseDigest,
                          try PictureReview.hash(input.file)==digest else{throw Issue("视角原图已变化，请重新选择")}
                    try await inspectPicture(s,actor,style:recipe.style)
                }
                job=try guideProject(s,recipe)
                try job.save()
                book.guides=(book.guides ?? [])+[GuideRecord(id:job.id,recipe:recipe)]
                try save()
            }
            message="辅助图 \(n+1)/\(recipes.count) · "+recipe.title
            if job.localStill==nil {try await s.launch(job)}
            guard let savedJob=Project.read().first(where:{$0.id==job.id}),savedJob.localStill != nil else{
                message="已保留辅助图任务，请核对回执后继续"
                return
            }
            try collectGuide(savedJob)
            if !nested,recipe.view != nil,let row=book.guides?.first(where:{$0.id==job.id}) {try await reviewGuide(s,row)}
            if !wasDirecting,n==recipes.count-1 {s.status=await s.finishPower(savedJob)}
        }
        message="已保存 \(recipes.count) 张候选图，预览后可加入本镜。"
    }
}

extension Drama {
    func boardBatch(_ e:Int,_ start:Int,count:Int,instruction:String="")throws->[GuideRecipe] {
        guard parts.indices.contains(e),parts[e].shots.indices.contains(start),(1...5).contains(count) else{throw Issue("请选择本集的起始镜头")}
        let rows=parts[e].shots.indices.dropFirst(start).filter{parts[e].shots[$0].included}.prefix(count)
        guard rows.count==count else{throw Issue("本集剩余入选镜头不足，请减少预演数")}
        return try rows.map{i in
            let r=parts[e].shots[i]
            let available=styledArt(r).filter{r.refs.contains($0.id) && $0.kind != "声线" && !$0.needsStandard}
            let cast=available.filter{$0.kind=="角色"}
            guard cast.count<=2 else{throw Issue("第 \(i+1) 镜有多位角色，请单镜选择预演主角，正式拍摄仍保留原角色参考。")}
            guard !available.isEmpty,cast.count==identity(r).count else{throw Issue("第 \(i+1) 镜请先补齐人物和所需参考图。")}
            let primary=cast+available.filter{$0.kind != "角色"}
            return try makeGuide(.board,Array(primary.prefix(2).map(\.id)),shot:r,instruction:instruction)
        }
    }
}
