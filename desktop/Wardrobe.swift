import Foundation

extension Drama {
    func makeWardrobe(_ id:UUID,garment:URL,mask:URL,shot:Reel?,
                      instruction:String="",seed:Int)throws->GuideRecipe {
        let assets=shot.map{styledArt($0)} ?? art
        guard let actor=assets.first(where:{$0.id==id && $0.kind=="角色"}) else{throw Issue("请选择已有标准图的角色。")}
        let source=try GuideInput(actor)
        guard Set([source.file,garment,mask]).count==3 else{throw Issue("请选择独立的服装图。")}
        let (w,h)=try GuideRecipe.pixels(source.file)
        _=try GuideRecipe.pixels(garment)
        let (mw,mh)=try GuideRecipe.pixels(mask)
        guard abs(Double(mw*h)/Double(mh*w)-1)<0.02 else{throw Issue("遮罩与人物比例不一致，请重新涂画。")}
        let styleName=shot.map{look($0)} ?? style
        let ratio=min(1024/Double(min(w,h)),2048/Double(max(w,h)))
        let scale=portraitQuality == .two ? 2:1
        func side(_ value:Int)->Int {Int((Double(value)*ratio/16).rounded())*16*scale}
        guard min(side(w),side(h))>=256*scale else{throw Issue("人物图过于狭长，请使用普通半身或全身照。")}
        let prompt="""
        Edit the clothing on the person in image 1. Use image 2 only as a clothing reference. Match its cut, fabric, colors, pattern and seams to the original pose and lighting. Ignore any face, body, pose or background from image 2. Keep the face, hair, skin, hands, body shape, viewpoint and background of image 1 unchanged. Natural folds and realistic contact shadows. Single image, no collage.
        \(portraitTarget(actor,style:styleName)?.text ?? styleName)
        \(instruction.clean)
        """
        return GuideRecipe(kind:.wardrobe,title:actor.name+" · 局部换装",sources:[source],
                           frame:garment,style:styleName,target:nil,shotText:nil,prompt:prompt,
                           width:side(w),height:side(h),seed:seed,mask:mask)
    }

    // Replace exactly one reference in this shot. Never mutate the master or
    // send the old outfit as a competing image reference to H3.
    func costume(_ record:GuideRecord)->ArtItem? {
        guard record.recipe.kind == .wardrobe,let id=record.recipe.sources.first?.id,
              var actor=art.first(where:{$0.id==id && $0.kind=="角色"}),let image=record.image else{return nil}
        actor.image=image
        actor.detail="沿用换装参考图中的脸、发型和服装，服饰以本镜换装图为准。"
        return actor
    }
}

extension GuideRecipe {
    func wardrobeGraph(_ paths:[String])throws->Obj {
        guard sources.count==1,frame != nil,mask != nil,paths.count==3,
              !paths.contains(where:{$0.clean.isEmpty}),min(width,height)>0,
              max(width,height)<=4096,width*height<=8_388_608 else{throw Issue("请检查人物、衣服、遮罩和成图尺寸。")}
        let step=enhance ? 2:1,w=width/step,h=height/step
        guard width%(16*step)==0,height%(16*step)==0 else{throw Issue("换装画幅不符合 FLUX 要求。")}
        var g=StillFormat.cast1.graph(prompt,seed:seed)
        g.removeValue(forKey:"12")
        func node(_ id:String,_ name:String,_ args:Obj){g[id]=["class_type":name,"inputs":args] as Obj}
        func link(_ id:String)->[Any]{[id,0]}
        func resize(_ id:String,_ input:String,_ x:Int,_ y:Int) {
            node(id,"ImageScale",["image":link(input),"width":x,"height":y,"crop":"disabled","upscale_method":"area"])
        }
        for (n,file) in paths.enumerated() {node(String(989+n),"LoadImage",["image":file])}
        resize("20","989",w,h)
        node("21","ImageScaleToTotalPixels",["image":link("990"),"upscale_method":"area","megapixels":1.0,"resolution_steps":16])
        node("22","VAEEncode",["pixels":link("20"),"vae":link("3")])
        node("23","VAEEncode",["pixels":link("21"),"vae":link("3")])
        node("24","ReferenceLatent",["conditioning":link("4"),"latent":link("22")])
        node("25","ReferenceLatent",["conditioning":link("24"),"latent":link("23")])
        node("7","BasicGuider",["model":link("1"),"conditioning":link("25")])
        resize("26","991",w,h)
        node("27","ImageToMask",["image":link("26"),"channel":"red"])
        node("5","SetLatentNoiseMask",["samples":link("22"),"mask":link("27")])
        node("9","Flux2Scheduler",["width":w,"height":h,"steps":8])
        if enhance {
            node("13","UpscaleModelLoader",["model_name":"RealESRGAN_x4plus.safetensors"])
            node("14","ImageUpscaleWithModel",["image":link("11"),"upscale_model":link("13")])
        }
        resize("15",enhance ? "14":"11",width,height)
        // Composite at delivery resolution so even the upscaler cannot redraw
        // the face or background outside the painted region.
        resize("28","989",width,height)
        resize("29","991",width,height)
        node("30","ImageToMask",["image":link("29"),"channel":"red"])
        node("31","ImageCompositeMasked",["destination":link("28"),"source":link("15"),"mask":link("30"),"resize_source":false,"x":0,"y":0])
        node("16","SaveImage",["images":link("31"),"filename_prefix":"Zhijia/Still_\(seed)"])
        return g
    }
}

extension Drama {
    func wardrobeRows(_ guide:GuideRecord,_ e:Int,_ i:Int)->[Int] {
        guard guide.recipe.kind == .wardrobe,parts.indices.contains(e),parts[e].shots.indices.contains(i),
              parts[e].shots[i].included else{return []}
        return group(e,i).filter{row in
            let shot=parts[e].shots[row]
            return shot.job==nil && shot.takes.isEmpty && shot.guideID==nil &&
                shot.firstFrame==nil && shot.photo==nil && usableGuide(guide,for:shot)
        }
    }
    mutating func applyWardrobe(_ guide:GuideRecord,_ e:Int,_ i:Int,expected:[UUID])throws {
        let rows=wardrobeRows(guide,e,i)
        guard !rows.isEmpty,rows.map({parts[e].shots[$0].id})==expected,
              guides?.contains(guide)==true else{throw Issue("本场镜头或造型已发生变化，请重新确认范围。")}
        var updated=self
        for row in rows {try updated.selectGuide(guide.id,e,row,checkBoundary:false)}
        for row in rows {updated.detachOldOutfit(e,row)}
        self=updated
    }

    mutating func detachOldOutfit(_ e:Int,_ i:Int) {
        let next=parts[e].shots.indices.dropFirst(i+1).first{parts[e].shots[$0].included}
        for row in [i,next].compactMap({$0}) {
            let shot=parts[e].shots[row]
            guard shot.job==nil,shot.autoTail==true,shot.takes.isEmpty,
                  let prior=previous(e,row),wardrobeBoundary(prior,shot) else{continue}
            parts[e].shots[row].tail=false
            parts[e].shots[row].autoTail=nil
        }
    }

    func wardrobeBoundary(_ previous:Reel,_ current:Reel)->Bool {
        let old=activeGuide(previous).flatMap(costume)
        let new=activeGuide(current).flatMap(costume)
        // An actor entering for the first time doesn't change the prior cast.
        if let old,current.refs.contains(old.id),new?.id != old.id || new?.image != old.image {return true}
        if let new,previous.refs.contains(new.id),old?.id != new.id || old?.image != new.image {return true}
        return false
    }
}
