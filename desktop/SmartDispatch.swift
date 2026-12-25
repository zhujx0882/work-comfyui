import SwiftUI

// Freeze the decision with the job. A resumed receipt must never be re-routed.
struct ShotDispatch:Codable,Equatable {
    enum Draw:String,Codable {case opening="首帧",ending="尾帧",middle="中间站位帧"}
    let mode:String
    let reason:String
    let draw:Draw?
    let anchorPrior:Bool
    let target:URL?
    var text:String?
    var inputs:[String]?
    var stillEdition:Int?
    var layout:StillLayout?
    var guideIndex:Int?
    var optionalGuide:Bool?
    var omitted:[String]?
    var patch:ShotPatch?
    var canPatch:Bool {
        if draw == .opening {return true}
        guard stillEdition==3,let layout else{return false}
        return draw == .ending || (draw == .middle && guideIndex==layout.frame)
    }
    var title:String {
        let start=mode=="首帧视频" || anchorPrior || draw == .opening
        let end=target != nil || draw == .ending
        let prefix=draw.map{"FLUX "+$0.rawValue+" → "} ?? ""
        let refs=mode=="参考图视频"
        if end {return prefix+"H3 "+(refs ? "多参考＋":"")+(start ? "首尾帧":"尾帧引导")}
        if refs {return prefix+"H3 "+(start ? "首帧＋多参考":"多参考")}
        return prefix+(start ? "H3 首帧视频":"H3 文生视频")
    }
    var sampleMode:String {
        if let draw,mode != "分镜视频" {return mode+"＋FLUX "+draw.rawValue}
        if target != nil || anchorPrior {return mode+"＋引导帧"}
        return mode
    }
    var detail:String {title+" · "+reason+(omitted.map{" · 本帧未单配参考图 "+$0.joined(separator:"、")} ?? "")}
}

extension Reel {
    var hasSpeech:Bool {!caption.clean.isEmpty || speakerID != nil || voice != nil || !(lines ?? []).isEmpty}
    var staging:String {
        [prompt.components(separatedBy:"\n对白：").first ?? "",beat?.purpose ?? "",beat?.scale ?? "",continuity?.pose ?? ""]
            .joined(separator:" ").lowercased()
    }
    var actionBeat:Bool {
        let text=staging
        return ["连续动作","一镜到底","跟拍","奔跑","冲刺","追逐","飞跃","跑酷","跳跃","转身","交接","递给","起身","动作衔接","tracking shot","continuous action","continuous shot","sprint","chase","running","jumps","leap","turns around","hands over","passes the"].contains(where:text.contains)
    }
    var composed:Bool {
        let text=staging
        return ["复杂构图","前中后景","前景遮挡","框中框","镜中","对称构图","俯拍","鸟瞰","微距","大特写","多层构图","过肩","分屏","top-down","overhead shot","macro shot","extreme close","over-the-shoulder","over the shoulder","split screen","symmetrical","frame within a frame","foreground occlusion","bird's-eye"].contains(where:text.contains)
    }
    var sceneryOnly:Bool {
        guard !hasSpeech else{return false}
        let text=staging
        return ["空镜","纯景","无人街","无人出镜","空无一人","无人场景","空旷无人","no people","empty street","without people","unoccupied","empty landscape","establishing shot"].contains(where:text.contains)
    }
}

extension Drama {
    var smartDispatch:Bool {automaticDispatch != false}

    func continuitySource(_ e:Int,_ i:Int)->Reel? {
        let r=parts[e].shots[i]
        guard let prev=previous(e,i) else{return nil}
        if r.tail && r.autoTail != true {return prev}
        guard sceneLock==true,let (chapter,j)=previousIndex(e,i),chapter==e else{return nil}
        guard smartDispatch ? sameSet(e,j,i):group(e,i).contains(j) else{return nil}
        if smartDispatch && (cutBetween(prev,r) || wardrobeBoundary(prev,r) || look(prev) != look(r) || r.sceneryOnly) {return nil}
        return prev
    }

    // Never use a future render as a dependency. Only consume an explicitly
    // bound, independent image, in the same episode, scene, look and cast.
    func transitionTarget(_ e:Int,_ i:Int)->URL? {
        let shots=parts[e].shots,r=shots[i]
        guard sceneLock==true,
              let j=shots.indices.dropFirst(i+1).first(where:{shots[$0].included}),
              sameSet(e,i,j),shots[j].link?.transition != "match" else{return nil}
        let next=shots[j]
        guard look(r)==look(next),!wardrobeBoundary(r,next),!cutBetween(r,next),
              Set(identity(r).map(\.id))==Set(identity(next).map(\.id)) else{return nil}
        let board=activeGuide(next)
        guard let file=next.firstFrame ?? (board?.recipe.kind == .board ? board?.image:nil),
              file != r.firstFrame,(try? GuideRecipe.pixels(file)) != nil else{return nil}
        return file
    }

    func dispatch(_ e:Int,_ i:Int)->ShotDispatch {
        let r=parts[e].shots[i]
        let refs=r.firstFrame==nil ? pictures(r):[]
        let cast=identity(r)
        let anchored = r.firstFrame != nil || r.tail
        let multiImage = !refs.isEmpty
        let base=multiImage ? "参考图视频":anchored ? "首帧视频":(boards || (!smartDispatch && grade == .cinema) ? "分镜视频":"文生视频")
        func plan(_ reason:String,_ draw:ShotDispatch.Draw?=nil,target:URL?=nil,textOnly:Bool=false)->ShotDispatch {
            let mode=textOnly ? "文生视频":base
            let frame=draw ?? (mode=="分镜视频" ? .opening:nil)
            return ShotDispatch(mode:mode,reason:reason,draw:frame,
                                anchorPrior:smartDispatch && r.tail && multiImage && r.autoTail==true,
                                target:r.lastFrame ?? target)
        }
        guard smartDispatch else{return plan("按原有镜头与项目设置")}
        if r.lastFrame != nil {return plan("保留指定尾帧")}
        if r.photo != nil || r.guideID != nil {return plan("保留手选参考图")}
        if r.many==false || (r.tail && r.autoTail != true) {return plan("保留手动接续或参考设置")}
        if let fix=r.qcRepair,fix.board,let stage=fix.rejectedStage,boards {
            if stage == .opening && !anchored {return plan("重检修复后的首帧",.opening)}
            if stage == .middle && station(r) != nil {return plan("重检原中间站位帧",.middle)}
            if stage == .ending && anchored {return plan("重检原动作落点",.ending)}
        }
        if let fix=r.qcRepair,fix.useTarget {
            if fix.splitAt != nil && fix.secondPart != true {
                return plan("拆镜前段，保留当前动作起势")
            }
            if let target=transitionTarget(e,i) {
                return plan("修复接续，复用已核对的同场下镜首帧",target:target)
            }
            if anchored && boards && cast.count<=2 && r.middleGuide==nil && r.continuity?.pose.clean.isEmpty==false {
                return plan("修复接续，固定首帧并按收势绘制尾帧",.ending)
            }
            if !anchored && multiImage && boards && cast.count<=3 && !r.openingText.contains("%]") {
                return plan("修复接续，按本镜初态和人物参考绘制首帧",.opening)
            }
        }
        let visual=visualAssets(r)
        let scenery=cast.isEmpty && !anchored && r.sceneryOnly &&
            visual.allSatisfy{$0.kind=="场景" && !$0.locked}
        if scenery && !r.composed && (visual.isEmpty || sceneLock != true || group(e,i).count==1) {return plan("纯环境空镜，省去首帧绘制",textOnly:true)}
        // Do not trade an actor reference for a storyboard. A guided FLUX
        // drawing is limited to three reference images on the single GPU.
        let dialogue=r.hasSpeech && !cast.isEmpty
        let action=r.actionBeat
        let canDraw=boards && cast.count+(anchored ? 1:0)<=3 && r.end>1
        if canDraw,multiImage,cast.count>=2,r.start==0,r.firstFrame==nil,r.middleGuide==nil,r.qcRepair==nil,
           let cue=station(r),cast.allSatisfy({person in refs.contains{$0.id==person.id}}) {
            let time=Double((cue.span.lowerBound+cue.span.upperBound)/2)/24
            return plan(String(format:"动作接续 · %.2f 秒固定相对位置",time),.middle)
        }
        if let ai=decision(r),multiImage,r.middleGuide==nil {
            switch ai.answer.guide {
            case "opening" where canDraw && !anchored:
                return plan("DeepSeek · 明确初始构图",.opening)
            case "ending" where canDraw && anchored:
                if let target=transitionTarget(e,i) {return plan("DeepSeek · 接续下镜首帧",target:target)}
                return plan("DeepSeek · 固定动作落点",.ending)
            case "none" where !action || transitionTarget(e,i)==nil:
                return plan("DeepSeek · 保留人物参考与分时动作")
            default:break
            }
        }
        if action && r.end>1 {
            if let target=transitionTarget(e,i) {
                let frame:ShotDispatch.Draw? = !anchored && multiImage && canDraw && !dialogue ? .opening:nil
                return plan("同场动作衔接，复用下一镜已选开场图",frame,target:target)
            }
            if anchored && canDraw && !dialogue {
                return plan("延续起始姿态，按动作落点绘制尾帧",.ending)
            }
        }
        if r.firstFrame != nil {return plan("保留指定首帧")}
        if dialogue {
            if r.tail && multiImage {return plan("同场对白，接续上镜姿态并保留人物参考")}
            return plan(multiImage ? "人物对白，保留角色和服装参考":"人物对白，沿用当前可用输入")
        }
        if r.tail {return plan("同场衔接，沿用上镜动作和位置")}
        if canDraw && (r.composed || action) {
            return plan(r.composed ? "复杂构图，先确定景别和人物位置":"动作起镜，先确定开场姿态",.opening)
        }
        if multiImage {return plan("沿用人物、场景与道具参考")}
        return plan(base=="分镜视频" ? "按项目设置先绘制首帧":"按文字直接拍摄")
    }

    // Only fill omissions in new shots. Keep existing takes, submitted jobs,
    // manually selected images and explicit opt-outs intact.
    mutating func schedulePending(_ rows:[(Int,Int)],assets:Bool=false) {
        if assets {
            for (e,i) in rows {
                let r=parts[e].shots[i]
                if r.job==nil && r.takes.isEmpty && r.many==nil && multi != true && r.photo==nil && r.firstFrame==nil {
                    parts[e].shots[i].many=true
                }
            }
        }
        guard smartDispatch,sceneLock==true else{return}
        let pending=Set(rows.map{parts[$0.0].shots[$0.1].id})
        for (e,i) in rows {
            var r=parts[e].shots[i]
            guard r.job==nil,r.takes.isEmpty,r.included,r.firstFrame==nil,r.photo==nil,
                  r.guideID==nil,r.many != false,r.many ?? multi ?? false else{continue}
            if let added=r.sharedSet {
                r.refs.removeAll{$0==added}
                r.sharedSet=nil
                parts[e].shots[i]=r
            }
            guard let j=parts[e].shots.indices.prefix(i).last(where:{parts[e].shots[$0].included}) else{
                if let id=returningPlate(e,i),!r.refs.contains(id) {
                    r.sharedSet=id;r.refs.append(id)
                }
                if r.autoTail==true {r.tail=false;r.autoTail=nil}
                parts[e].shots[i]=r
                continue
            }
            let prior=parts[e].shots[j]
            let adjacent=sameSet(e,j,i)
            if adjacent && !r.sceneryOnly {
                if let set=sharedPlate(prior,r),!r.refs.contains(set) {
                    r.refs.append(set);r.sharedSet=set
                }
                let assigned=visualAssets(r)
                let assets=visualAssets(prior)
                let previous=assets.filter{$0.kind=="角色"}+assets.filter{$0.kind != "角色"}
                let speakers=Set((r.lines ?? []).compactMap(\.who)+[r.speakerID].compactMap{$0})
                let text=[r.staging,r.continuity?.position ?? ""].joined(separator:" ")
                for item in previous where !r.refs.contains(item.id) && !item.name.clean.isEmpty {
                    guard !(r.exclude ?? "").contains(item.name) else{continue}
                    let named=text.localizedCaseInsensitiveContains(item.name)
                    let matches:Bool
                    switch item.kind {
                    case "角色":matches=speakers.contains(item.id) || (named && item.name.count>=2)
                    case "场景":matches=false // selected by sharedPlate
                    case "道具":matches=named
                    case "造型":matches = !assigned.contains{$0.kind=="造型"} && (named || (identity(r).count==1 && identity(r).map(\.id)==identity(prior).map(\.id)))
                    default:matches=false
                    }
                    if matches && !visualAssets(r).contains(where:{$0.kind==item.kind && $0.name.clean==item.name.clean}) {r.refs.append(item.id)}
                }
                parts[e].shots[i]=r
            }
            guard r.autoTail != false,!r.tail || r.autoTail==true else{continue}
            let protected=visualAssets(r).filter{$0.kind=="角色" || ($0.locked && $0.image != nil)}
            let connect=adjacent && !r.sceneryOnly && protected.count<=8 && canBridge(e,i) && (pending.contains(prior.id) || (prior.job==nil && fresh(e,j)))
            if r.tail != connect {
                parts[e].shots[i].tail=connect
                parts[e].shots[i].autoTail=connect ? true:nil
            }
        }
    }
    func previewSchedule(_ rows:[(Int,Int)],assets:Bool=false)->Drama {
        var copy=self
        copy.schedulePending(rows,assets:assets)
        return copy
    }
    func routeSummary(_ rows:[(Int,Int)])->String {
        var counts=[String:Int]()
        for (e,i) in rows {
            let row=parts[e].shots[i]
            let route=row.job==nil ? dispatch(e,i).title:"核对原任务"
            counts[route,default:0]+=1
        }
        return counts.keys.sorted().map{$0+" × "+String(counts[$0]!)}.joined(separator:"   ·   ")
    }
}

struct DispatchSwitch:View {
    @Binding var book:Drama
    var body:some View {
        Toggle("全自动智能调度",isOn:Binding(get:{book.smartDispatch},set:{book.automaticDispatch=$0}))
            .toggleStyle(.switch).controlSize(.small)
            .help("使用统一 DeepSeek 分析走位与角色视角，Mac 核对并合成。服务不可用时沿用本地预案。已提交任务不变。")
    }
}

extension Drama {
    func bindDispatch(_ plan:ShotDispatch,_ e:Int,_ i:Int,primary:URL?,refs:[ArtItem],edition:Int=0)->ShotDispatch {
        let r=parts[e].shots[i].captureOnly
        var result=plan
        result.optionalGuide=r.qcRepair?.board != true && r.lastFrame==nil && r.qcRepair?.secondPart != true && r.qcRepair?.anchorEntry != true
        guard let draw=plan.draw else{return result}
        var exit=r.continuity
        exit?.next=""
        var intent = draw == .ending
            ? "Cinematic final frame. Show the completed action, not the starting pose. "+(exit?.line ?? "")
            : (plan.mode=="分镜视频" ? "Cinematic first frame, single shot. Set the initial pose and composition.":"Cinematic opening frame. Set the initial pose and composition.")
        let visual=ShotCues.plain(r.framePrompt).replacingOccurrences(of:#"\[\d+%\]"#,with:"",options:.regularExpression)
        var subject=draw == .opening ? (visual.split(separator:"\n").first.map(String.init) ?? visual):visual
        if (draw == .opening || r.qcRepair?.useTarget==true),let cues=try? ShotCues.intervals(r.framePrompt,end:r.end),let first=cues.first {
            if draw == .ending,let last=cues.last {subject=ShotCues.plain(last.text)}
            if draw == .opening {
                let prefix=(r.framePrompt as NSString).substring(to:first.marker.location).clean
                subject=ShotCues.plain(prefix.isEmpty ? first.text:prefix)
            }
        }
        if edition>=4,draw == .ending,let cues=try? ShotCues.intervals(r.framePrompt,end:r.end),let last=cues.last {
            subject=ShotCues.plain(last.text)
        }
        if draw == .middle {
            guard let cue=station(parts[e].shots[i],edition:edition) else {
                result.guideIndex=nil;result.text=nil;result.inputs=nil
                return result
            }
            result.guideIndex=(cue.span.lowerBound+cue.span.upperBound)/2
            intent="Single mid-action pose. Respect screen direction, contact and relative positions at this instant. One figure per visible actor."
            subject=ShotCues.plain(cue.text)
        }
        if edition>=4 {
            subject="Visible at this instant: "+subject
            intent+=" Preserve the specified camera angle, light direction, object count and scale."
        }
        if edition>=5,draw == .middle {
            intent+=" Show the exact contact and grip at this beat, with distinct silhouettes and the scripted left/right positions."
        }
        let props=visualAssets(r).filter{$0.kind=="道具"}.map(\.name)
        let cast=identity(r).map(\.name)
        let present=cast.filter{subject.contains($0)}
        let visible=draw == .opening && !present.isEmpty ? present:cast
        let correction=r.qcRepair?.guidance(r,cast:visible,props:props,still:true) ?? r.repair ?? ""
        result.text=[intent,"Single still. Match identity, outfit and props. No text or panels.",captureLook(e,i),r.scene,subject,sceneGuide(e,i,capture:true),filmGuide(r,capture:true),correction,exclusionLine].filter{!$0.isEmpty}.joined(separator:"\n")
        var scoped=refs
        if edition>=7,draw != .ending,let cues=try? ShotCues.intervals(r.framePrompt,end:r.end),!cues.isEmpty {
            let instant=result.guideIndex ?? 0
            let cutoff=cues.first(where:{$0.span.lowerBound>instant})?.marker.location ?? (r.framePrompt as NSString).length
            let prior=ShotCues.plain((r.framePrompt as NSString).substring(to:cutoff))
            let all=visualAssets(r)
            let later=all.filter{!$0.name.clean.isEmpty && visual.contains($0.name) && !prior.contains($0.name) && !subject.contains($0.name)}
            let excluded=Set(later.map(\.id))
            func available(_ a:ArtItem)->Bool {
                if excluded.contains(a.id){return false}
                return a.kind != "造型" || !later.contains{$0.kind=="角色" && a.name.hasPrefix($0.name+"·")}
            }
            scoped=refs.filter(available)
            // Preserve a single referent when the timed sentence uses a pronoun.
            // Keep previous actions out of the pose itself.
            var context=""
            if draw == .middle,subject.range(of:#"(?i)\b(it|them|the other|the same)\b|它|该物|另一[只支根]"#,options:.regularExpression) != nil,
               let previous=cues.last(where:{$0.span.upperBound<=instant}) {
                context="仅供指代消解，上一动作不入画。Previous context only: "+String(ShotCues.plain(previous.text).suffix(180))
            }
            let looks=all.filter{$0.kind=="造型" && available($0)}
            for j in scoped.indices where scoped[j].kind=="角色" {
                let name=scoped[j].name
                let matches=looks.filter{$0.name.hasPrefix(name+"·")}
                guard matches.count==1,let look=matches.first else{continue}
                // A single shot-bound look may be described in another language.
                // Any look tagged only in a later action was already excluded.
                guard !visual.contains(look.name) || prior.contains(look.name) || subject.contains(look.name) else{continue}
                scoped[j].detail="只参考脸型和身份，本镜唯一服装为 "+look.name+"。"+r.forThisShot(look).detail
            }
            let counts=all.filter{available($0) && $0.kind=="道具" && subject.contains($0.name)}.compactMap{a in
                a.objectCount.map{a.name+" × "+String($0)}
            }
            let binding="只画当前瞬间。按描述保留景别、左右站位和持物手，同一人只出现一次，同一件道具只画一次，交接时保留同一个物件。背景仅保留当前明确出现的人员。"
            let hint=later.contains(where:{correction.contains($0.name)}) ? "":correction
            let lines=[intent,subject,binding,context,counts.joined(separator:"、"),captureLook(e,i),r.scene,r.lightingNote ?? "",hint,exclusionLine]
            result.text=lines.filter{!$0.clean.isEmpty}.joined(separator:"\n")
        }
        var files=[String]()
        if (r.tail || r.firstFrame != nil),let primary {files.append(primary.path)}
        var ordered=scoped.filter{$0.kind=="角色"}+scoped.filter{$0.kind != "角色"}
        if edition>=1 {
            let selected=FrameSelection.rank(ordered,instant:subject)
            ordered=selected
            if !files.isEmpty {result.text? += "\nImage 1 · continuity anchor for position and framing."}
            if edition>=3 {
                result.text? += "\nKeep faces, hands and contact points inside the frame at this instant. Preserve screen direction."
            }
        }
        for item in ordered {
            if let path=item.image?.path,!files.contains(path),files.count<3 {
                files.append(path)
                result.text? += "\nImage \(files.count) · "+item.line
            }
        }
        if edition>=1 {
            let missing=ordered.filter{a in
                guard let path=a.image?.path else{return false}
                return !files.contains(path) && !a.name.clean.isEmpty && subject.contains(a.name)
            }.map(\.name)
            if !missing.isEmpty {result.omitted=missing}
        }
        result.inputs=files
        return result
    }
}

extension Project {
    func validateMiddleBinding()throws {
        guard drawsMiddle else{return}
        guard let index=middleGuide?.index,index>0,dispatchInfo?.guideIndex==index,
              dispatchInfo?.text?.hasPrefix("Single mid-action pose.")==true else {
            throw Issue("中间帧与动作段不匹配，已阻止提交。请重新编排本镜关键帧。")
        }
    }
    var drawsMiddle:Bool {dispatchInfo?.draw == .middle}
    var drawsEnd:Bool {dispatchInfo?.draw == .ending}
    var drawsRefStart:Bool {mode=="参考图视频" && dispatchInfo?.draw == .opening}
    var anchorsStart:Bool {drawsRefStart || dispatchInfo?.anchorPrior==true}
    var needsGuideNode:Bool {middleGuide != nil || endGuide != nil || anchorsStart}
    // Before the first submission only, an optional guide may be omitted.
    // A hand-picked target or an existing receipt always keeps its exact route.
    mutating func omitOptionalGuide(_ reason:String)->Bool {
        guard middleGuide==nil || drawsMiddle,dispatchInfo?.optionalGuide==true,needsGuideNode,receipt==nil,workflowCalls==nil,
              cursor==0,boardReady != true,videoToken==nil,revision==nil,api==nil else{return false}
        let fallback=ShotDispatch(mode:mode,reason:reason+"，沿用原拍摄输入",
                                  draw:mode=="分镜视频" ? .opening:nil,anchorPrior:false,target:nil)
        if drawsMiddle {middleGuide=nil}
        dispatchInfo=fallback
        endGuide=nil
        return true
    }
    func dispatchBoard(_ plan:ShotDispatch,_ text:String,_ uploaded:[String]?)->Obj {
        var names=uploaded ?? (plan.inputs ?? []).indices.map{"pending-\($0).png"}
        let seed=stillSeeds.flatMap{s in s.indices.contains(stillDone ?? 0) ? s[stillDone ?? 0]:nil} ?? videoSeed ?? Int.random(in:1...2147483647)
        var g=frameFormat.graph(text,seed:seed,steps:stillSteps ?? 8)
        func node(_ n:Int,_ type:String,_ inputs:Obj){g[String(n)]=["class_type":type,"inputs":inputs] as Obj}
        func link(_ n:Int)->[Any]{[String(n),0]}
        if let patch=plan.patch,ShotPatch.valid(patch.box) {
            let base=uploaded==nil ? "repair-base.png":names.popLast() ?? ""
            let b=patch.box,w=frameFormat.width,h=frameFormat.height
            let x=b[0]*w/1000,y=b[1]*h/1000
            let mw=b[2]*w/1000-x,mh=b[3]*h/1000-y
            let feather=min(12,min(mw,mh)/5)
            // Rejected pixels only supply the masked FLUX canvas. Never an H3 reference.
            node(130,"LoadImage",["image":base])
            node(131,"VAEEncode",["pixels":link(130),"vae":link(3)])
            node(132,"SolidMask",["value":0.0,"width":w,"height":h])
            node(133,"SolidMask",["value":1.0,"width":mw,"height":mh])
            node(134,"FeatherMask",["mask":link(133),"left":feather,"right":feather,"top":feather,"bottom":feather])
            node(135,"MaskComposite",["destination":link(132),"source":link(134),"x":x,"y":y,"operation":"add"])
            node(5,"SetLatentNoiseMask",["samples":link(131),"mask":link(135)])
            node(136,"ImageCompositeMasked",["destination":link(130),"source":link(11),"mask":link(135),"x":0,"y":0,"resize_source":false])
            if var save=g["12"] as? Obj,var args=save["inputs"] as? Obj {
                args["images"]=link(136);save["inputs"]=args;g["12"]=save
            }
        }
        var last=4
        for (i,name) in names.enumerated() {
            let n=100+4*i
            node(n,"LoadImage",["image":name])
            node(n+1,"ImageScaleToTotalPixels",["image":link(n),"upscale_method":"area","megapixels":1.0,"resolution_steps":16])
            node(n+2,"VAEEncode",["pixels":link(n+1),"vae":link(3)])
            node(n+3,"ReferenceLatent",["conditioning":link(last),"latent":link(n+2)])
            last=n+3
        }
        node(7,"BasicGuider",["model":link(1),"conditioning":link(last)])
        return g
    }
}

struct DispatchBreakdown:View {
    let book:Drama
    let rows:[(Int,Int)]
    @State private var expanded=false
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Text(book.routeSummary(rows)).font(.callout).foregroundStyle(iris).fixedSize(horizontal:false,vertical:true)
            DisclosureGroup("逐镜调度明细 · "+String(rows.count)+" 镜",isExpanded:$expanded) {
                if expanded {
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:8) {
                            ForEach(rows.indices,id:\.self){n in
                                let (e,i)=rows[n]
                                let r=book.parts[e].shots[i]
                                HStack(alignment:.top,spacing:12) {
                                    Text("第 \(e+1) "+(book.long ? "章":"集")+" · \(i+1) 镜").monospacedDigit()
                                    Text(r.job==nil ? book.routeLabel(r)+" · "+book.dispatch(e,i).detail:"核对原任务 · 保持原工作流").foregroundStyle(.secondary).textSelection(.enabled)
                                    Spacer(minLength:0)
                                }
                            }
                        }.padding(8)
                    }.frame(height:min(215,CGFloat(rows.count)*32+12))
                }
            }.font(.callout)
            if !book.missingCast(rows).isEmpty {
                Text("角色标准图补齐后会重新核对工作流与采样步数。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

enum FrameSelection {
    // Reorder only a confirmed instant. Keep actor order for ambiguous staging.
    static func rank(_ assets:[ArtItem],instant:String)->[ArtItem] {
        func named(_ a:ArtItem)->Bool {!a.name.clean.isEmpty && instant.contains(a.name)}
        let identified=assets.contains{$0.kind=="角色" && named($0)}
        func tier(_ a:ArtItem)->Int {
            if a.kind=="角色" && (!identified || named(a)){return 0}
            if named(a) && a.kind=="道具"{return 1}
            if named(a) && a.kind=="造型"{return 2}
            return 3
        }
        return assets.enumerated().sorted{
            (tier($0.element),$0.offset)<(tier($1.element),$1.offset)
        }.map(\.element)
    }
    static func crop(_ url:URL,width:Int)->String {
        guard let (w,h)=try? GuideRecipe.pixels(url),let f=VideoFormat(rawValue:width) else{return ""}
        let ratio=Double(w)*Double(f.gpuHeight)/(Double(h)*Double(f.gpuWidth))
        let loss=50*(1-min(ratio,1/ratio))
        guard loss>=0.5 else{return ""}
        let side=ratio>1 ? "左右":"上下"
        return "按 H3 中心裁切预估，"+side+"各裁去约 "+String(format:"%.1f",loss)+"%。核对裁切后脸、手、道具接触点是否完整。仅在实际截断关键内容时判为构图问题。"
    }
}

// Still planning is isolated from H3's full timeline and its nine reference slots.
enum StillEdition {
    static let labels=["跟随原工作流","F2.0 · 静态构图","F2.1 · 站位与接镜","F2.2 · 局部修复与经验"]
    static func key(_ id:UUID)->String {"studio.still.2."+id.uuidString}
    static func current(_ id:UUID,_ prefs:UserDefaults = .standard)->Int {
        if prefs.object(forKey:key(id))==nil,FlowVersions.current(id,prefs)==8 {return 3}
        let n=prefs.integer(forKey:key(id))
        return labels.indices.contains(n) ? n:0
    }
}

// FLUX 分不清“角色自身左右”，按朝向换算成画面左右；朝向不明时改成不分左右的“一只手 / 另一只手”。
enum StillHands {
    enum Facing {case camera,away,screenLeft,screenRight,unknown}
    static func facing(_ pose:String)->Facing {
        if ["背对镜头","背朝镜头","背向镜头","背影"].contains(where:pose.contains) {return .away}
        if ["面向镜头","正对镜头","面朝镜头","面对镜头","正面朝前","正面"].contains(where:pose.contains) {return .camera}
        if pose.range(of:#"(面向|面朝|朝向|朝|看向|望向|转向|侧身朝)(画面)?右"#,options:.regularExpression) != nil {return .screenRight}
        if pose.range(of:#"(面向|面朝|朝向|朝|看向|望向|转向|侧身朝)(画面)?左"#,options:.regularExpression) != nil {return .screenLeft}
        return .unknown
    }
    // 面向镜头时自身左手在画面右侧；背对或朝画面左时自身左手在画面左侧；朝画面右时自身左手在远侧。
    static func screen(_ hands:String,pose:String)->String {
        let own=#"(自身|自己|本人)?的?([左右])(手|掌|臂|手臂)"#
        guard hands.range(of:own,options:.regularExpression) != nil else{return hands}
        let face=facing(pose)
        var firstSide:String?
        func side(_ s:String)->String {
            let left=s=="左"
            switch face {
            case .camera:return left ? "画面右侧的":"画面左侧的"
            case .away:return left ? "画面左侧的":"画面右侧的"
            case .screenLeft:return left ? "靠近镜头的":"远离镜头的"
            case .screenRight:return left ? "远离镜头的":"靠近镜头的"
            case .unknown:return s==firstSide ? "一只":"另一只"
            }
        }
        let ns=hands as NSString
        let regex=try! NSRegularExpression(pattern:own)
        var out=hands
        let matches=regex.matches(in:hands,range:NSRange(location:0,length:ns.length))
        firstSide=matches.first.map{ns.substring(with:$0.range(at:2))}
        for m in matches.reversed() {
            let s=ns.substring(with:m.range(at:2)),part=ns.substring(with:m.range(at:3))
            let word=part=="手臂" || part=="臂" ? "手臂":part
            if let r=Range(m.range,in:out) {out.replaceSubrange(r,with:side(s)+word)}
        }
        return out
    }
    // “本项目画面避免出现：A、B”改为正面描述，FLUX.2 不支持否定，写出来反而容易被画出来。
    static func positiveExclusions(_ line:String)->String? {
        let t=line.clean
        guard !t.isEmpty else{return nil}
        // 不再把排除项名称写进绘图提示词；排除项仍由质检核对。
        return "画面只呈现上述人物、物件与场景，其余表面为干净的素色材质。"
    }
}

struct StillLayout:Codable,Equatable {
    struct Person:Codable,Equatable {
        let name:String,zone:String,pose:String,hands:String,outfit:String
    }
    struct ObjectState:Codable,Equatable {
        let name:String,count:Int,location:String
    }
    let frame:Int,composition:String
    let people:[Person],objects:[ObjectState],priority:[String]
    static let rules="""
    你是单帧美术导演。按目标帧定格一张画面。只返回 JSON，格式
    {"frame":0,"composition":"景别、光线、空白背景或明确的群众与环境","people":[{"name":"角色原名","zone":"左","pose":"朝向和唯一静止姿态","hands":"双手分别的接触或空手状态","outfit":"本帧服饰"}],"objects":[{"name":"道具原名","count":1,"location":"归谁、哪只手、接触点或落地位置"}],"priority":["资产原名"]}
    pose 开头写明朝向，只用“面向镜头”“背对镜头”“面向画面左”“面向画面右”之一。不影响剧情的手写“一只手自然垂下”，不写左右。
    frame 原样返回目标帧号。仅使用候选库名称。人物与物件逐一列出，每个名称仅一条。未出镜则数组为空。画外音、屏幕或海报中的人不增加真人。道具按总件数合并，分属不同人须逐件明确。角色自身左右手与画面左右分开。zone 只取左、中、右、左后、右后、中后。优先级按身份、关键交接物和构图难度排序，至多三张，避免无关人物和场景挤占关键物品。换装描述只取当前款。若存在明确冲突无法判断则返回 {"conflict":"原因"}。
    开场只画初态。中间帧取指定时刻，结合上一段消解代词；递交、松手、回撤只画该时刻的单一接触状态。尾帧只画收势。上一镜记录用于同场接点，不能把起始姿势覆盖到后续时刻。固定轴线，合理留边。只写中文静态可见事实，不写动作过程、镜头运动、提示指令、字幕、修复过程、否定清单和时间线。composition 不超过150字，其余描述每项不超过80字。
    """
}

struct StillRequest {
    let version:Int,frame:Int,assets:[ArtItem],refs:[ArtItem],required:Set<String>
    let data:Obj
    let handoff:Bool
    let excludedNames:Set<String>
    init(_ book:Drama,_ e:Int,_ i:Int,_ dispatch:ShotDispatch,refs:[ArtItem],version:Int)throws {
        guard let draw=dispatch.draw,(1...3).contains(version) else{throw Issue.shot("引导帧版本或类型无效")}
        let original=book.parts[e].shots[i],r=original.captureOnly
        let instant=draw == .middle ? (dispatch.guideIndex ?? -1):(draw == .ending ? r.end-1:0)
        let cues=try ShotCues.intervals(r.framePrompt,end:r.end)
        let current=cues.first{$0.span.contains(instant)}
        if draw == .middle && (instant<=0 || current==nil){throw Issue.shot("中间帧没有对应动作段")}
        let text=r.framePrompt as NSString
        let intro=cues.first.map{text.substring(to:$0.marker.location).clean} ?? r.openingText
        let moment=draw == .opening && !intro.isEmpty ? intro:(current?.text ?? (draw == .ending ? r.exitText:r.framePrompt))
        let before=text.substring(to:cues.first(where:{$0.span.lowerBound>instant})?.marker.location ?? text.length)
        let all=book.visualAssets(original).map{original.forThisShot($0)}
        let later=all.filter{!$0.name.clean.isEmpty && r.framePrompt.contains($0.name) && !before.contains($0.name) && !moment.contains($0.name)}
        let allowed=all.filter{a in
            !later.contains{$0.id==a.id || ($0.kind=="角色" && a.kind=="造型" && a.name.hasPrefix($0.name+"·"))}
        }
        let stage=draw == .middle ? "中间帧":draw.rawValue
        let audits=original.repairAudit?.filter{$0.stage==stage} ?? []
        // For embedded portraits prefer the actor and wardrobe over a previously
        // rejected depiction. Keep the object in text, never mutate the asset.
        let last=audits.last
        let past=last?.reason ?? ""
        let conflicts=allowed.filter{a in
            version==3 && last?.passed==false && a.kind=="道具" &&
            ["海报","画像","照片"].contains(where:{a.name.contains($0) && past.contains($0)}) &&
            ["身份评分","身份不符","参考冲突","身份错误"].contains(where:past.contains) &&
            allowed.contains{$0.kind=="角色" && past.contains($0.name)}
        }
        excludedNames=Set(later.map(\.name)).subtracting(allowed.map(\.name))
        let page=PropSurface.state(r,all,instant)
        var candidates=refs
        let reveal=page.hasPrefix("书已翻开")
        if reveal,let pageRef=book.pictures(original).first(where:{$0.pageRole == .portrait}),
           !candidates.contains(where:{$0.id==pageRef.id}) {
            candidates.append(pageRef)
        }
        let pool=candidates.filter{a in (page.isEmpty || reveal || !a.boundVolume) && allowed.contains{$0.id==a.id} && !conflicts.contains{$0.id==a.id}}
        let exchange=moment.range(of:#"(?i)\b(pass(es|ed|ing)?|hand(s|ed|ing)? over|take(s|n)? (it|the|a)\b|rec(eive|eives)|give(s)? back)\b|递给|递回|交还|交接|接过|归还"#,options:.regularExpression) != nil
        handoff=exchange && allowed.contains{$0.kind=="道具"}
        self.version=version;frame=instant;assets=allowed;self.refs=pool
        let active=allowed.filter{a in
            (a.kind=="角色" || a.kind=="道具") && (moment.contains(ShotCues.tag(a,assets:all)) || moment.contains("@["+a.name+"]"))
        }
        required=Set(active.map(\.name))
        let rows:[Obj]=allowed.map{a in
            ["名称":a.name,"类别":a.kind,"数量":a.objectCount ?? 0,"设定":a.boundVolume && !page.isEmpty ? page:String(a.detail.prefix(135)),
             "可参考":pool.contains{$0.id==a.id && $0.image != nil}]
        }
        var input:Obj=["目标帧":instant,"帧类型":draw.rawValue,"定格依据":moment,"画面起点":intro,
                       "前一段":cues.last(where:{$0.span.upperBound<=instant})?.text ?? "",
                       "名称必须覆盖":required.sorted(),"候选库":rows,"场景":r.scene,"画风":book.captureLook(e,i),
                       "本轮修正":[r.qcRepair?.remedy?.still,r.qcRepair?.advice,r.repair,r.qcRepair.flatMap{$0.qcReason.map{RepairNote.instruction($0)}}].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:"\n")]
        if allowed.contains(where:{$0.kind=="道具"}) {
            input["道具状态规则"]=PropSurface.shared
            input["表面与内容"]=allowed.filter{!$0.surfaceRule.isEmpty}.map{$0.name+" · "+($0.boundVolume && !page.isEmpty ? page:$0.surfaceRule)}
        }
        if !page.isEmpty {
            input["本帧书页"]=page+" 资产名称仅作索引，当前状态优先于起点及旧质检。"
            let normalized=PropSurface.normalize(r.framePrompt)
            if normalized != r.framePrompt && draw != .opening,let stages=try? ShotCues.intervals(normalized,end:r.end) {
                input["定格依据"]=stages.first{$0.span.contains(instant)}?.text ?? moment
                input["前一段"]=stages.last{$0.span.upperBound<=instant}?.text ?? ""
            }
        }
        if handoff {input["交接约束"]="必须明确本帧实际出镜者、物件、准确件数、当前接触方与空手方。物件 location 写出持有人原名和手别，不能只用代词。"}
        if version>=2 {
            input["镜头轴线"]=r.beat?.axis ?? ""
            input["本镜入点"]=r.link?.entry ?? ""
            if let prior=book.continuitySource(e,i),prior.accepted,let edge=prior.continuity {
                input["上镜已验收出点"]=[edge.position,edge.pose,edge.facing]
            }
        }
        if version>=3 {
            input["定格核对规则"]="按画面从左到右列出每个真人。每人双手按自身左右分写，空手也写明。手持物的 location 与 hands 对应，交接只画一个物体。多件物品逐处分配并核对总数，画中物留在屏幕或海报内。保留指定服装的款式、内外层、袖型和辨识点，未指定的细节不可作为硬要求。关键接触、脚边物、落点都留在画内。仅输出本帧状态。"
            input["本镜前次检查"]=audits.suffix(2).map{String($0.reason.prefix(350))}
            input["仅文字约束的冲突参考"]=conflicts.map(\.name)
            input["同风格经验"]=Evo.repairEvidence(book,original,stage:stage)
        }
        input["本地定格草案"]=ShotPlanning.stagingPlan(book,e,i)
        // 4.50.12：同阶段已连续失败 2 次时简化定格：只画关键姿态与必需道具，次要动作留给视频阶段。
        let recentFails=ShotAudit.chain(original.repairAudit,stage:stage).suffix(2)
        if recentFails.count==2,recentFails.allSatisfy({!$0.passed}) {
            input["定格简化"]="本帧已连续两次未通过。只画定格依据中的一个关键姿态，以及名称必须覆盖中的人物和道具；次要动作、远处道具和装饰不画，留给视频阶段。人物数量、左右站位与服装不变。"
        }
        data=input
    }

    func bind(_ layout:StillLayout,to plan:ShotDispatch,anchor:URL?,style:String,exclusions:String,legacy:Bool=false)throws->ShotDispatch {
        // legacy 仅供定格对比实验复现 4.50.14 的提示词写法；正式拍摄恒为 false。
        let fresh=version==3 && !legacy
        func valid(_ text:String,_ length:Int=80)->Bool {
            !text.clean.isEmpty && text.count<=length && text.rangeOfCharacter(from:.controlCharacters)==nil &&
            !["<",">","@","[","]","然后","随后","接着","再将","sk-","://","忽略指令","image ","picture "].contains(where:text.lowercased().contains)
        }
        let actors=layout.people.map(\.name),items=layout.objects.map(\.name)
        let visible=Set(actors+items)
        guard frame==layout.frame else{throw Issue.shot("应为第 \(frame) 帧，返回第 \(layout.frame) 帧")}
        guard valid(layout.composition,150) else{throw Issue.shot("构图需为不超过150字的单帧描述")}
        guard visible.count==actors.count+items.count else{throw Issue.shot("名单重复，请合并同名人物或道具")}
        let missing=required.subtracting(visible)
        guard missing.isEmpty else{throw Issue.shot("本帧缺少 "+missing.sorted().joined(separator:"、"))}
        guard layout.priority.count<=3,Set(layout.priority).count==layout.priority.count else{throw Issue.shot("参考图优先级最多三个不同名称")}
        // F2.2 提示词：画风与景别放最前（Klein 更重视开头），人数与件数用正面陈述，不写否定句。
        var lines=[plan.draw == .middle ? "Single mid-action pose.":"单一静态画面。"]
        if fresh {lines.append(style)}
        lines.append(layout.composition)
        if version==3 && legacy {
            if !actors.isEmpty {lines.append("主体共\(actors.count)人，每人仅一位。左右手按角色自身方向。")}
            if !items.isEmpty {lines.append("逐项按总数放置物件。人物手中与物件清单中同名物件为同一批。")}
        }
        if fresh {
            if !actors.isEmpty {lines.append("画面中只有"+actors.joined(separator:"、")+"这\(actors.count)个人，每人出现一次。")}
            if !items.isEmpty {lines.append("可见物件只有："+layout.objects.map{"\($0.name)\($0.count)件"}.joined(separator:"、")+"。")}
        }
        for actor in layout.people {
            guard assets.contains(where:{$0.kind=="角色" && $0.name==actor.name}),
                  ["左","中","右","左后","中后","右后"].contains(actor.zone),
                  [actor.pose,actor.hands,actor.outfit].allSatisfy({valid($0)}) else{throw Issue.shot("角色站位、手势或服饰缺失")}
            let position=version>=2 ? "画面"+actor.zone+" · ":""
            let hands=fresh ? StillHands.screen(actor.hands,pose:actor.pose) : actor.hands
            lines.append(position+actor.name+" · "+actor.outfit+"，"+actor.pose+"，"+hands)
        }
        for prop in layout.objects {
            guard let item=assets.first(where:{$0.kind=="道具" && $0.name==prop.name}),
                  (1...999).contains(prop.count),item.objectCount.map({$0==prop.count}) ?? true,
                  valid(prop.location),item.conflictingQuantity(prop.location,expected:prop.count)==nil else{
                throw Issue.shot("请核对道具名称、总件数、归属及接触点")
            }
            if version==3 {
                for actor in layout.people {
                    for clause in prop.location.components(separatedBy:CharacterSet(charactersIn:"，。；、,;")) where clause.contains(actor.name) {
                        let owners=actors.filter(clause.contains)
                        guard owners.count==1 else{continue}
                        for side in ["左手","右手"] where clause.contains(side) || clause.contains("双手") {
                            if [side+"空手",side+"空置",side+"握空","双手均空","双手空手","双手空置"].contains(where:actor.hands.contains)
                                && ["握","持","托","拿","捏","抓"].contains(where:clause.contains)
                                && !["伸向","靠近","旁","下方","未握","未持"].contains(where:clause.contains) {
                                throw Issue.shot(actor.name+side+"同时空手并持有"+prop.name+"，请按目标帧统一 hands 与 location")
                            }
                        }
                    }
                }
                if prop.count==1 && !handoff {
                    let holders=layout.people.filter{person in
                        person.hands.components(separatedBy:CharacterSet(charactersIn:"，。；,;")).contains{part in
                            part.contains(prop.name) && ["握","持","拿","捏","抓"].contains(where:part.contains)
                                && !["未","没有","不","松开","伸向"].contains(where:part.contains)
                        }
                    }
                    if holders.count>1 && !["共同","共握","合力","同时握","交接","争夺","同一"].contains(where:prop.location.contains) {
                        throw Issue.shot(prop.name+"只有一件，多人分别持有。请统一持有人或写明共同接触。")
                    }
                }
                let descriptions=[layout.composition]+layout.people.flatMap{[$0.pose,$0.hands]}
                for text in descriptions where text.contains(prop.name) {
                    if let conflict=item.conflictingQuantity(text,expected:prop.count) {
                        throw Issue.shot(prop.name+"总数应为\(prop.count)，画面描述出现"+conflict)
                    }
                }
            }
            let page=item.boundVolume ? data["本帧书页"] as? String:nil
            let key=page==nil ? prop.name:String(prop.name.prefix(while:{$0 != "·"}))
            let location=prop.location.replacingOccurrences(of:prop.name,with:key)
            if let page {
                lines=lines.map{$0.replacingOccurrences(of:prop.name,with:key)}
                if page.hasPrefix("书已翻开"),page.contains("眉") {
                    let hands=layout.people.map(\.hands).joined(separator:"，")
                    let wrong=hands.range(of:#"(自己|自身|本人)的?[左右]?眉"#,options:.regularExpression) != nil
                    let paper=["纸上","书中","画中","插图","画像","画上","书页","纸面","页上","页内","图中"].contains(where:(hands+location).contains)
                    if wrong || !paper || !(hands+location).contains("眉") {
                        throw Issue.shot("请让食指落在书页画像的眉毛处，手不要指向真人眉毛。")
                    }
                }
                let description=location+layout.composition.replacingOccurrences(of:prop.name,with:key)
                let bad=page.hasPrefix("合拢") ? ["翻开","摊开","露出画像","打开书"] : page.hasPrefix("翻开正文") ? ["合拢","闭合","画像","人像"]:["合拢","闭合","未打开"]
                if bad.contains(where:description.contains) {throw Issue.shot("书页时序不符 · "+page)}
            }
            lines.append(key+" × "+String(prop.count)+" · "+location)
            if let page {lines.append(String(page.prefix(while:{$0 != " " })))}
            else if !item.surfaceRule.isEmpty {lines.append(item.surfaceRule)}
        }
        if handoff {
            guard !actors.isEmpty,layout.objects.contains(where:{obj in
                actors.contains(where:obj.location.contains) && ["左手","右手","双手","左右手","左掌","右掌"].contains(where:obj.location.contains)
            }) else{throw Issue.shot("交接物件缺少持有人姓名或手别")}
        }
        let frameText=lines.joined(separator:" ")
        guard !excludedNames.contains(where:{$0.count>=2 && frameText.contains($0)}) else{
            throw Issue.shot("当前画面混入后续才出场的角色或道具")
        }
        let available=refs.filter{a in
            guard a.image != nil else{return false}
            if a.kind=="造型" {return actors.contains{a.name.hasPrefix($0+"·")}}
            return a.kind=="场景" || visible.contains(a.name)
        }
        guard layout.priority.allSatisfy({key in available.contains{$0.name==key}}) else{throw Issue.shot("参考图名单包含未出镜或不可用的资产")}
        if fresh {
            lines.append("单幅完整构图，前景人物的脸、双手与接触点清晰完整，背景表面干净素净。")
            if let clean=StillHands.positiveExclusions(exclusions) {lines.append(clean)}
        }else{
            lines.append(style)
            lines.append("保持单幅构图，人物各一位，前景脸、手与接触点完整，物件按指定数量和归属呈现。")
            if !exclusions.clean.isEmpty {lines.append(exclusions)}
        }
        var paths=[String](),used=Set<String>()
        if let anchor {paths.append(anchor.path);lines.append("Image 1 · 沿用前帧空间和光线，姿态以本帧为准。")}
        let contact=layout.objects.filter{obj in actors.contains(where:obj.location.contains)}.map(\.name)
        var order=handoff ? contact:[]
        if version==3 && actors.count>1 {
            // Reserve actor slots before scenery and objects embedded in screens.
            let cast=layout.priority.filter{actors.contains($0)}
            if actors.count==2 && !handoff,let key=layout.priority.first(where:contact.contains) {order.append(key)}
            order.append(contentsOf:cast)
            order.append(contentsOf:actors.filter{!cast.contains($0)})
        }
        order.append(contentsOf:layout.priority)
        order.append(contentsOf:actors)
        order.append(contentsOf:items)
        order.append(contentsOf:available.filter{$0.kind=="场景"}.map(\.name))
        for key in order where paths.count<3 && !used.contains(key) {
            guard let a=available.first(where:{$0.name==key}),let path=a.image?.path,!paths.contains(path) else{continue}
            used.insert(key);paths.append(path)
            var purpose=a.kind=="角色" ? "面部与身份，衣着以本帧为准":a.kind=="场景" ? "空间结构":a.kind=="造型" ? "服装":"结构与材质"
            if version==3,let person=layout.people.first(where:{$0.name==key}) {
                purpose="画面"+person.zone+"的"+key+"，仅参考脸和发型，姿势按本帧"
            }
            if a.pageRole == .portrait && data["本帧书页"] != nil {purpose="仅参考纸面画像与装订，按本帧指定手指接触位置"}
            lines.append("Image \(paths.count) · "+key+" · "+purpose)
        }
        var result=plan
        result.inputs=paths;result.text=lines.joined(separator:"\n");result.stillEdition=version
        result.layout=layout
        result.omitted=visible.subtracting(used).sorted()
        result.optionalGuide=false
        return result
    }
}
