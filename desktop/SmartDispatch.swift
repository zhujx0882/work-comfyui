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
        let prefix=draw.map{ "绘制"+$0.rawValue+" → "} ?? ""
        let refs=mode=="参考图视频"
        if end {return prefix+"H3 "+(refs ? "多参考＋":"")+(start ? "首尾帧":"尾帧引导")}
        if refs {return prefix+"H3 "+(start ? "首帧＋多参考":"多参考")}
        return prefix+(start ? "H3 首帧视频":"H3 文生视频")
    }
    var sampleMode:String {
        if let draw,mode != "分镜视频" {return mode+"＋绘制"+draw.rawValue}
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

extension Reel {
    // Only a reviewed, isolated early start can keep the existing reference
    // composition. Mixed action defects still follow the motion repair path.
    func earlySpeechOnly(_ turns:[H3Line])->Bool {
        guard turns.count==1,let turn=turns.first,turn.start>start,turn.end>turn.start,turn.end<=end,
              let repair=qcRepair,!repair.board,repair.splitAt==nil,repair.anchorEntry != true,
              repair.defects == [.action],repair.remedy?.tactic=="sequence",
              let report=takes.last?.inspection,report.verdict=="fail",report.reason==repair.qcReason,
              let check=report.secondOpinion,check.total>=85,check.identity>=17,check.props>=17,
              check.continuity>=17,check.image>=17,check.blockers.count==1,
              let blocker=check.blockers.first,blocker.contains(turn.actor),
              ["提前张口","提前开口","过早张口","过早开口","提前说话","抢先开口"].contains(where:blocker.contains),
              !["持物","持枪","换手","交接","越轴","转身","遗漏","错位","缺失","重复","未完成"].contains(where:blocker.contains)
        else{return false}
        return true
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
        if let fix=r.qcRepair,fix.motionRound != nil {return plan(fix.heading)}
        if let fix=r.qcRepair,fix.useTarget {
            if fix.splitAt != nil && fix.secondPart != true {
                return plan("拆镜前段，保留当前动作起势")
            }
            if flowEdition>=8 && !anchored && multiImage && r.middleGuide==nil && r.earlySpeechOnly(h3Lines(r)) {
                return plan("仅修复台词提前开口，保留人物和道具参考，不额外画首帧")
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
        if scenery && multiImage {return plan("环境空镜，沿用场景参考")}
        if scenery && !r.composed && (visual.isEmpty || sceneLock != true || group(e,i).count==1) {return plan("纯环境空镜，省去首帧绘制",textOnly:true)}
        // Do not trade an actor reference for a storyboard. A guided FLUX
        // drawing is limited to three reference images on the single GPU.
        let dialogue=r.hasSpeech && !cast.isEmpty
        let action=r.actionBeat
        let canDraw=boards && cast.count+(anchored ? 1:0)<=3 && r.end>1
        if canDraw,dialogue,multiImage,!anchored,r.middleGuide==nil,r.qcRepair==nil,r.guideStyle == .ordinary {
            return plan("人物对白，首帧固定站位并保留人物参考",.opening)
        }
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
        Toggle("动作多帧引导",isOn:Binding(get:{book.motionRecovery != false},set:{book.motionRecovery=$0}))
            .toggleStyle(.switch).controlSize(.small).disabled(!book.smartDispatch)
            .help("首拍按动作生成首尾和关键帧。视频质检失败后，从本次失败片选 3–5 帧，先 8 步，仍失败再用 20 步。千问 2.1 标准版只校正不合格帧。可能增加绘图、复核和拍摄费用，受重做上限约束，保留手动指定帧。")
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
    var needsGuideNode:Bool {motionGuides != nil || middleGuide != nil || endGuide != nil || anchorsStart}
    // Before the first submission only, an optional guide may be omitted.
    // A hand-picked target or an existing receipt always keeps its exact route.
    mutating func omitOptionalGuide(_ reason:String)->Bool {
        guard motionGuides==nil,middleGuide==nil || drawsMiddle,dispatchInfo?.optionalGuide==true,needsGuideNode,receipt==nil,workflowCalls==nil,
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
        let repairing=plan.patch.map{ShotPatch.valid($0.box)} ?? false
        let references=repairing && uploaded != nil ? Array(names.dropLast()):names
        var g=qwen?.graph(text,seed:seed,width:frameFormat.width,height:frameFormat.height,refs:references)
            ?? frameFormat.graph(text,seed:seed,steps:stillSteps ?? 8)
        func node(_ n:Int,_ type:String,_ inputs:Obj){g[String(n)]=["class_type":type,"inputs":inputs] as Obj}
        func link(_ n:Int)->[Any]{[String(n),0]}
        if let patch=plan.patch,ShotPatch.valid(patch.box) {
            let base=uploaded==nil ? "repair-base.png":names.popLast() ?? ""
            let b=patch.box,w=frameFormat.width,h=frameFormat.height
            let x=b[0]*w/1000,y=b[1]*h/1000
            let mw=b[2]*w/1000-x,mh=b[3]*h/1000-y
            let feather=min(12,min(mw,mh)/5)
            // Rejected pixels only supply the masked canvas. Never an H3 reference.
            node(130,"LoadImage",["image":base])
            node(131,"VAEEncode",["pixels":link(130),"vae":link(3)])
            node(132,"SolidMask",["value":0.0,"width":w,"height":h])
            node(133,"SolidMask",["value":1.0,"width":mw,"height":mh])
            // On the canvas edge there is no adjacent image to blend into.
            // Fading there leaks the rejected hand/prop back into the final frame.
            node(134,"FeatherMask",["mask":link(133),"left":x==0 ? 0:feather,"right":x+mw==w ? 0:feather,
                                   "top":y==0 ? 0:feather,"bottom":y+mh==h ? 0:feather])
            node(135,"MaskComposite",["destination":link(132),"source":link(134),"x":x,"y":y,"operation":"add"])
            node(5,"SetLatentNoiseMask",["samples":link(131),"mask":link(135)])
            node(136,"ImageCompositeMasked",["destination":link(130),"source":link(11),"mask":link(135),"x":0,"y":0,"resize_source":false])
            if var save=g["12"] as? Obj,var args=save["inputs"] as? Obj {
                args["images"]=link(136);save["inputs"]=args;g["12"]=save
            }
        }
        if qwen != nil {return g}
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
        let own=#"(?<!画面)(?<!镜头)(自身|自己|本人)?的?([左右])(手臂|手|掌|臂)"#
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
        // The writer may already have identified which hand is closer.
        for word in ["靠近镜头","远离镜头"] {
            out=out.replacingOccurrences(of:word+"的手"+word,with:word+"的手")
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

// F2.2 may use all three drawing slots for faces. A simplified shot may
// omit the wardrobe tag. Infer only an unambiguous, bound look for a visible
// actor, never a later reveal, a pending replacement or a manual override.
enum StillWardrobe {
    static func changing(_ r:Reel)->Bool {
        r.framePrompt.range(of:#"(?i)换装|换上|换下|脱下|穿上|变装|披上|\b(?:chang(?:e|es|ing) (?:into|out of|clothes|outfit)|puts? on|takes? off|dons?|removes?|swaps? outfits?)\b"#,options:.regularExpression) != nil
    }
    static func selected(_ name:String,from assets:[ArtItem],in shot:Reel,at instant:Int=0)->ArtItem? {
        guard shot.guideID==nil,shot.firstFrame==nil,instant>=0,instant<shot.end else{return nil}
        let bound=assets.filter{shot.refs.contains($0.id)}
        let actors=bound.filter{$0.kind=="角色" && $0.name==name && !$0.groupRole}
        guard actors.count==1,let actor=actors.first,shot.assetDetails?[actor.id]==nil else{return nil}
        let r=shot.captureOnly
        guard let cues=try? ShotCues.intervals(r.framePrompt,end:r.end) else{return nil}
        let visible=([r.openingText]+cues.filter{instant>0 && $0.span.lowerBound<=instant}.map(\.text)).joined(separator:" ")
        let tags=ShotSimplify.tags(visible)
        let looks=bound.filter{$0.kind=="造型" && $0.name.hasPrefix(name+"·")}
        let explicit=looks.filter{tags.contains($0.name) || tags.contains("造型｜"+$0.name)}
        guard explicit.count<=1,let look=explicit.first ?? (looks.count==1 ? looks.first:nil),
              look.image != nil,look.imageIssue==nil,look.pendingImage==nil,shot.assetDetails?[look.id]==nil else{return nil}
        if explicit.isEmpty {
            guard tags.contains(name) || tags.contains("角色｜"+name),
                  !r.framePrompt.contains(name+"·"),
                  !changing(r) else{return nil}
        }
        return look
    }

    // The still critic may compare the actual H3 outfit separately without
    // replacing a face in FLUX or changing H3 reference order.
    static func supplement(_ job:Project,shot:Reel,assets:[ArtItem],images:inout [URL])->[String] {
        guard job.dispatchInfo?.stillEdition==3,let layout=job.dispatchInfo?.layout,
              let ids=job.checkedReferences,let seals=job.imageSeals else{return []}
        let paths=([job.picture].compactMap{$0}+(job.extraPictures ?? [])).suffix(ids.count)
        guard paths.count==ids.count else{return []}
        var notes=[String]()
        for actor in layout.people {
            guard let look=selected(actor.name,from:assets,in:shot,at:layout.frame),let url=look.image,
                  zip(ids,paths).contains(where:{$0.0==look.id && $0.1==url.path}),
                  let seal=seals[url.path],(try? PictureReview.hash(url))==seal else{continue}
            if !images.contains(url),images.count<6 {images.append(url)}
            guard let index=images.firstIndex(of:url) else{continue}
            notes.append("参考图第\(index+1)张是\(actor.name)本镜的\(look.name)造型。脸与身份按角色图，服装只按该造型图。核对可见领型、内搭、袖口、腰带和配色，遮挡处不推断。基础图常服不能覆盖指定造型，明显穿错列为身份或服装缺陷。")
        }
        return notes
    }
}

// A late guide can inherit a held prop from a previous cue. Only bind
// uniquely named, already-present objects with explicit terminal ownership.
// A later exchange or a tighter insert must not create an early assignment.
struct StillGrip:Equatable {
    let actor:String,prop:String
    var line:String {actor+"仍持"+prop}
    static func capture(_ shot:Reel,assets:[ArtItem],at instant:Int,cues:[ShotCues.Interval])->[StillGrip] {
        guard instant>0,instant>=shot.end*3/4,
              let cue=cues.first(where:{$0.span.contains(instant)}),
              let section=shot.captureOnly.handoff.components(separatedBy:"持物：").dropFirst().first else{return []}
        let later=cues.filter{$0.span.lowerBound>=cue.span.lowerBound}.map(\.text).joined(separator:" ")
            .replacingOccurrences(of:#"(?i)\b(?:gazes?|eyes?|glances?)\s+drop(?:s|ped|ping)?\b"#,with:"",options:.regularExpression)
        guard later.range(of:#"(?i)\b(?:take[sn]?|taking|pick(?:s|ing)? up|catch(?:es)?|drop(?:s|ped|ping)?|release[sd]?|give[sn]?|grab(?:s|bed|bing)?|pass(?:es)?|hand(?:s)? over|close[ -]up|insert shot)\b|交给|接过|松手|拿起|接住|特写|出画"#,options:.regularExpression)==nil,
              !ShotSimplify.setsDown(later) else{return []}
        let prior=cues.filter{$0.span.upperBound<=instant}.map(\.text)
        let tags=ShotSimplify.tags(([shot.openingText]+prior).joined(separator:" "))
        let roles=assets.filter{$0.kind=="角色" && !$0.groupRole}
        let props=assets.filter{$0.kind=="道具"}
        func name(_ token:String,in pool:[ArtItem])->String? {
            let matches=pool.filter{$0.name==token || (token.count>=2 && $0.name.hasSuffix(token))}
            guard matches.count==1,let key=matches.first?.name,tags.contains(key) else{return nil}
            return key
        }
        let list=String(section.prefix(while:{!"；;。\n".contains($0)}))
        return list.components(separatedBy:CharacterSet(charactersIn:"、，,")).compactMap{item in
            let pair=item.components(separatedBy:"持")
            guard pair.count==2,let actor=name(pair[0].clean,in:roles),let prop=name(pair[1].clean,in:props) else{return nil}
            return StillGrip(actor:actor,prop:prop)
        }
    }
    func validate(_ layout:StillLayout)throws {
        guard let person=layout.people.first(where:{$0.name==actor}),
              !["特写","手部近景","局部","画外","遮挡"].contains(where:(layout.composition+person.hands).contains) else{return}
        let empty=person.hands.range(of:#"(?:双手|两手)(?:均|都|皆)?空(?:手|置)|左手空[^。]{0,16}右手空|右手空[^。]{0,16}左手空"#,options:.regularExpression) != nil
        if empty || !layout.objects.contains(where:{$0.name==prop}) {
            throw Issue.shot("收势持物不符 · "+line+"，请在 hands 与 objects 标明同一物件及接触位置。")
        }
    }
}

// A still photo of a prop can impose its photographed angle on the whole
// frame. Only remove it from FLUX after an observed, specific conflict.
// H3 and the critic continue to use the original bound reference.
enum StillAxis {
    static func holder(_ location:String,actors:[String])->String? {
        // A second actor after the tip's direction is its target, not a
        // second grip. A joint grip or an actual exchange remains ambiguous.
        let grip=location.components(separatedBy:"指向").first ?? location
        let names=actors.filter{grip.contains($0)}
        guard names.count==1,let name=names.first,
              grip.contains("握") || grip.contains("持") || grip.contains("归"+name) else{return nil}
        return name
    }
    static func reverseSlope(_ item:ArtItem,source:String,frame:String,failure:String)->Bool {
        guard item.singleSpearFrame != nil, (item.objectCount ?? 1)==1,
              failure.contains("枪"),
              failure.range(of:"反向|方向.{0,10}(相反|反了|错误)|指向.{0,6}(反了|相反)|枪尖.{0,8}高.{0,10}未低",options:.regularExpression) != nil else{return false}
        func matches(_ pattern:String,_ text:String)->Bool {text.range(of:pattern,options:[.regularExpression,.caseInsensitive]) != nil}
        for (side,en) in [("右","right"),("左","left")] {
            let upper=side+"上"
            guard matches(upper+"[^，。；]{0,14}枪[头尖]|枪[头尖][^，。；]{0,12}"+upper,source) else{continue}
            let low=matches(#"(?:tip|spearhead)[^.,;]{0,20}(?:low|lower|down\w*) (?:to (?:the )?)?"#+en+"|枪[尖头][^，。；]{0,10}("+side+"下|低在(?:画面)?"+side+")",frame)
            if low && !matches("枪[尖头][^，。；]{0,10}"+upper+"|(?:tip|spearhead)[^.,;]{0,20}(?:high|upper) "+en,frame){return true}
        }
        return false
    }
}

/// Translate the approved layout into visible checks for the still model only.
/// Keep the episode script, the action time and H3's prompt/slots intact.
struct QwenFocus {
    var cues=[String]()
    var avoid=[String]()
    private var offscreenGrip=false
    init(_ layout:StillLayout,style:String) {
        let composition=layout.composition
        let positions=layout.objects.map(\.location).joined(separator:"。")
        // A prop being fully visible is not a request for a head-to-toe shot.
        let waistUp=composition.range(of:#"腰(?:部|线)?(?:以|往)?上|齐腰(?:中景|构图)|上半身|(?<!下)半身(?:中景|构图|镜头)|\bwaist[- ]up\b"#,options:[.regularExpression,.caseInsensitive]) != nil
        let tight=waistUp || ["特写","近景","胸像","肩以上","胸以上","下半身"].contains(where:composition.contains)
        if style.localizedCaseInsensitiveContains("cel animation") {
            cues.append("手绘二维赛璐璐动画原画，人物、道具、远景统一用清晰墨线勾边与平涂色块，阴影分层。")
            avoid.append("实拍照片、写实三维渲染、真人皮肤、摄影虚化光斑")
        }
        for o in layout.objects where o.count>1 {
            let zones=o.location.components(separatedBy:CharacterSet(charactersIn:"；;")).map(\.clean)
            let numbers=zones.compactMap{line -> Int? in
                guard let r=line.range(of:#"[0-9]+(?=朵|只|个|根|件|把|枚|支|本)"#,options:.regularExpression) else{return nil}
                return Int(line[r])
            }
            if zones.count>1,numbers.count==zones.count,numbers.reduce(0,+)==o.count {
                let parts=zones.enumerated().map{index,zone -> String in
                    let n=numbers[index]
                    var line="第\(index+1)处，"+zone
                    if n>=4,n<=10,n%2==0,zone.contains("平散") || zone.contains("平放") {
                        line+=" 此处仅\(n)件，前后两排各\(n/2)件，自然错开。"
                    }
                    return line
                }
                cues.append(o.name+"总数分配到以下区域。"+parts.joined(separator:"。")+"各区互相分开。镜头留足四周空白，每个容器边缘和里面的物件完整入画，逐一可数。")
                avoid.append(o.name+"全部集中一处、位置互换、遗漏其中一组")
            }else if o.count<=6,o.location.contains("成排") {
                let slots=o.count==3 ? "左、中、右三个位置，每处各一件。":""
                cues.append(o.name+"单排恰好\(o.count)件。"+slots+"各自轮廓独立，放在画面内部，两端大片空白。")
                avoid.append(o.name+"超过\(o.count)件、同类物品铺满背景")
            }
        }
        for o in layout.objects {
            if let r=o.location.range(of:#"[左右]侧单钩脱开"#,options:.regularExpression) {
                let side=String(o.location[r].prefix(1)),other=side=="左" ? "右":"左"
                cues.append(o.name+"仅"+other+"端一处挂住，"+side+"端低垂，和墙钩之间是清晰可见的空白。透视中"+other+"上角紧贴固定点，"+side+"下角离地最近。仅一侧承重。")
                avoid.append(o.name+"两端同时挂住、三角形吊绳")
            }
            if let r=o.location.range(of:#"[一二三四五六七八九1-9]层堆叠"#,options:.regularExpression) {
                cues.append(o.name+String(o.location[r])+"，以侧面呈现各层完整厚度，分界线清晰可数。")
            }
        }
        if waistUp,!layout.people.isEmpty,!composition.contains("特写"),
           layout.objects.contains(where:{ prop in
               ["完整入画","完整在画内","完整可见","两端可见","全入画"].contains(where:prop.location.contains)
               && (["持","握","手","前臂"].contains(where:prop.location.contains) || layout.people.contains(where:{$0.hands.contains(prop.name)}))
           }) {
            cues.append("保留上半身景别。须完整展示的手持道具收在两侧手臂和下画框以内，外轮廓与画边之间留出背景，保持原握点、方向与所属人物。")
            avoid.append("为了容纳道具而拉成全身远景、画边切断指定完整道具")
        }
        if !layout.people.isEmpty,!tight,
           ["触地","完整在画内","脚前地面","悬于湿砖"].contains(where:positions.contains) {
            cues.append("机位拉远留出下方地面，人物从头到脚都在画内。长物两端完整可见，逐一看清底端与地面之间的距离。")
            avoid.append("裁脚、杆尾出画、前景遮住物件下端")
            if composition.contains("桌"),positions.contains("桌"),positions.contains("棍") || layout.objects.contains(where:{$0.name.contains("棍")}) {
                cues.append("中央桌面宽度收窄，桌子两侧留足站位和长物空间，桌边不遮挡两端。")
            }
        }
        for object in layout.objects where object.count==1 && !tight {
            let place=object.location
            guard ["棍","杖","杆"].contains(where:object.name.contains),
                  place.range(of:#"(?:下端|底端|末端|棍底|杖底|杆底)[^。；]{0,14}(?:离地|距地|砖面|湿砖|地面|石板)[^。；]{0,6}一掌"#,options:.regularExpression) != nil,
                  !["出画","画外","遮住","不可见"].contains(where:place.contains) else{continue}
            cues.append(object.name+"的底端轮廓清晰，底端与正下方地面之间露出一掌宽的空隙，空隙内背景连续可见。")
            avoid.append(object.name+"提前着地、底端与地面阴影连成一片")
        }
        if positions.contains("悬空"),positions.contains("留有明显空隙") {
            cues.append("定格在空中，清晰露出悬空主体与下方承接面之间连续的背景空隙。")
            avoid.append("提前落地、身体坐在承接面上")
            if layout.people.count==1,let actor=layout.people.first,actor.pose.contains("后仰"),actor.pose.contains("悬"),!composition.contains("特写") {
                cues.append("全景捕捉"+actor.name+"向后跌落、即将触垫前的一瞬。双膝抬起，靴底、臀部和腿部与垫面之间清楚可见背景。")
                avoid.append("站姿、落座、脚踩垫面、双腿藏在垫后")
            }
        }
        if layout.people.isEmpty,!composition.contains("手"),!positions.contains("伸入"),!composition.contains("观众") {
            cues.append("纯物件构图，实景空无一人。")
            avoid.append("画外伸入的手、实景人物")
        }
    }
    mutating func separatePlanes(_ layout:StillLayout) {
        for o in layout.objects {
            if o.count>1,o.location.contains("坛内"),o.location.contains("左下"),o.location.contains("发间") {
                cues.insert("广角后退，人物道具群在取景框中央。最左侧先留一段空地，再放一座矮小独立的石花坛。花坛四角和整个底面可见，下方露出整条空地，坛与坐垫分离。",at:0)
                if o.name.contains("花"),o.location.contains("1朵"),o.location.contains("坛内"),
                   o.location.components(separatedBy:"坛内").last?.contains("\(o.count-1)朵")==true,
                   let owner=layout.people.first(where:{o.location.contains($0.name+"发间")}) {
                    let n=o.count-1
                    let placement=n==6 ? "两行，每行三朵，花朵间有空隙，":"逐朵分开放置，"
                    cues.append(owner.name+"发束根部别着一朵清楚可辨的"+o.name+"，与发带相邻。其余\(n)朵全部放在花坛内，"+placement+"两处合计\(o.count)朵。")
                    avoid.append("发间花朵缺失、发饰和花朵融合、散落花瓣、画边截断容器")
                }
                avoid.append("花坛贴边、花瓣出画、花坛后方有花")
            }
            for person in layout.people where person.hands.contains(o.name) && person.hands.contains("食指") && person.hands.contains("另一只手空手自然垂下") {
                guard o.location.contains("木台"),let actor=layout.people.first(where:{o.location.contains($0.name+"身前")}),person.name != actor.name else{continue}
                var arms="一条胳膊斜伸到台面，另一条胳膊从肩膀直落到大腿旁，空手及指尖完整入画。"
                let right=person.pose.hasPrefix("面向画面右") && person.hands.contains("右手食指")
                let left=person.pose.hasPrefix("面向画面左") && person.hands.contains("左手食指")
                if right || left {
                    let (near,far,edge,goal)=right ? ("右","左","左","右"):("左","右","右","左")
                    arms="\(person.name)的\(near)臂离镜头最近。从画面偏\(edge)的近侧肩膀，前臂横过胸前遮住部分上衣，斜向画面\(goal)下伸出，只有\(near)手食指的指腹紧贴\(o.name)表面，接触处无缝隙。远侧\(far)臂沿身侧自然下垂，空手指尖在大腿旁清楚可见。"
                    avoid.append(person.name+far+"手触碰"+o.name+"、手臂互换、双臂融合")
                }
                cues.insert("镜头正对木台，留足侧方和下方空间，完整拍到伸手者的空手，指尖下方留白。木台只在"+actor.name+"正前方。"+person.name+"站在木台旁的空地上，身体斜向镜头、脸看向"+o.name+"，两条胳膊都朝镜头露出。"+arms,at:0)
                avoid.append("侧身藏住另一只手、桌沿裁手、手臂在身后")
            }
        }
    }
    mutating func spatial(_ layout:StillLayout,layers:[String:String]) {
        for object in layout.objects {
            if object.location.contains("堆叠完整"),let count=layers[object.name] {
                cues.append(object.name+"从上至下恰好"+count+"，每层独立，最底层下面仍露出一段地面。")
                avoid.append("底层出画、层数不足")
            }
            if object.location.contains("两片合拢") {
                cues.append(object.name+"上下两片紧贴成一个闭合的长方形，整体位于主体轮廓外。")
                avoid.append(object.name+"张开")
            }
            if object.name.contains("木"),object.location.contains("单钩脱开") {
                cues.append(object.name+"是单侧悬吊的长方形木框，仅剩一个受力点。全景取景，画面四边均留一圈背景。")
            }
            for person in layout.people where person.hands.contains(object.name) && person.hands.contains("食指") && person.hands.contains("另一只手空手自然垂下") {
                guard let owner=layout.people.first(where:{object.location.contains($0.name+"身前")}),person.name != owner.name else{continue}
                cues.append("将"+object.name+"摆在"+owner.name+"的正前方，与其身体中线对齐。"+person.name+"从侧面伸长一臂，只有这只手的食指触及"+object.name+"。另一条手臂竖直下垂在身体外侧，空手掌与台面保持明显距离。")
                avoid.append("双手扶台、触碰者正前方摆放"+object.name)
            }
        }
    }
    /// Only retain positive visual details attributable to one subject. Never
    /// forward review scores, free-form failure prose or directions from another beat.
    mutating func wardrobe(_ name:String,from remedy:String) {
        let bits=remedy.components(separatedBy:CharacterSet(charactersIn:"；;。"))
        guard let clause=bits.first(where:{$0.contains(name)}),
              let r=clause.range(of:#"[灰深浅暗米蓝青黑白棕红黄绿紫橙靛褐卡其]{1,3}色?(?:卷边|束口)?(?:七分|九分|短|长|宽腿|直筒)裤"#,options:.regularExpression) else{return}
        cues.append(name+"下装必须是"+String(clause[r])+"，保留参考造型的裤脚长度与颜色。")
    }
    mutating func lineup(_ remedy:String) {
        let clauses=remedy.components(separatedBy:CharacterSet(charactersIn:"；;。"))
        guard let group=clauses.first(where:{$0.contains("左") && $0.contains("右") && $0.contains("、")}),
              group.count<=100,group.contains("发"),group.contains("衣"),group.hasPrefix("其左") || group.hasPrefix("左"),
              group.range(of:#"^[\p{Han}0-9、，]+$"#,options:.regularExpression) != nil else{return}
        cues.append("从画面左端开始逐人排列。"+group+"。两侧各人独立，发色、衣色一一对应。")
    }
    mutating func ensemble(_ name:String,reference:Int) {
        cues.append("图\(reference)的"+name+"是不同演员，逐位对应参考图。按图中从上到下、每排从左到右的顺序，分别保留每个人独有的发色、发长、头饰、面容及上衣色块，按本镜站位重新排列，手中物件以当帧为准。")
        avoid.append("群像复制同一发型、用主角填充队列、不同人物同脸同服")
    }
    func outfitOwner(_ layout:StillLayout,issue:String)->StillLayout.Person? {
        // Do not carry critic free text into the prompt. Ambiguous attribution
        // cannot take up a slot or displace an explicitly selected reference.
        let tokens=["马甲","衬衫","袖","衣","服装","服饰","鞋","靴","下装","裤","腰带","内搭","领口","甲胄","常服","裙"]
        let evidence=issue.components(separatedBy:"首检 · ").last ?? issue
        for sentence in evidence.components(separatedBy:CharacterSet(charactersIn:"。；\n")) {
            let names=layout.people.filter{sentence.contains($0.name)}
            guard names.count==1,tokens.contains(where:sentence.contains),
                  ["不符","错误","未按","缺","少了","混用","不一致","错配","不同","裸露","不通过","偏差","漏","错穿"].contains(where:sentence.contains) else{continue}
            return names[0]
        }
        return nil
    }
    // Derive placement from the shot and the matching actor, never from unrelated
    // costumes or the reviewer's free text. A wardrobe plate may show a different hairdo.
    mutating func preserveDetails(_ layout:StillLayout,moment:String,hair:[String:String]) {
        let cue=moment.lowercased()
        if ["holder outside the crop","holder out of frame","持板者在画外","持板人完全出画"].contains(where:cue.contains),
           !["hand enters","hand visible","伸入","手入画","露出手"].contains(where:cue.contains),
           let prop=layout.objects.first(where:{["场记板","打板器","场记牌"].contains($0.name) && $0.count==1}),
           !layout.people.contains(where:{$0.hands.contains(prop.name) && ["握住","持有","握持","拿着"].contains(where:$0.hands.contains)}) {
            offscreenGrip=true
            let edge=prop.location.contains("左") ? "左":(prop.location.contains("右") ? "右":"")
            cues.insert(prop.name+"近到超出"+edge+"画框。斜纹拍杆和板面在前景形成向外张开的夹角，画框只取打开的场记板，持板者连同手臂都在画外。",at:0)
            avoid.append("握板的手入画、画边伸入的手臂、额外人物局部")
        }
        for person in layout.people {
            guard let detail=hair[person.name],detail.contains("发带"),
                  ["高束","高马尾","马尾根部"].contains(where:detail.contains),
                  ["发带","高束","马尾"].contains(where:person.outfit.contains),
                  !["散发","披发","发箍","头带","抹额","headband","untied","loose hair","发带解开","摘下发带"].contains(where:(cue+person.outfit).contains)
            else{continue}
            let color=detail.contains("朱红") ? "朱红":""
            cues.insert(person.name+"的"+color+"发带只在头顶偏后的高马尾根部打结，短带尾从发束后垂下。前额只有自然刘海。造型图仅参考肩部以下衣着，头部按本人角色图。",at:0)
            if layout.people.filter({$0.outfit.contains("发带")}).count==1 {
                avoid.append("发带横跨额头、刘海上的发箍")
            }
        }
    }
    mutating func pair(actor:String,zone:String,face:Int,outfit:Int) {
        cues.append("画面"+zone+"的"+actor+"只出现一次。图\(face)提供脸与发型，图\(outfit)是同一人的本镜服装，依图\(outfit)逐层保留内搭、领口、袖口、腰带与色块。")
        let defect="基础常服覆盖指定造型、衣袖消失、重复角色"
        if !avoid.contains(defect) {avoid.append(defect)}
    }
    func applying(to original:String)->String {
        guard !cues.isEmpty,let split=original.firstIndex(of:"\n") else{return original}
        var body=String(original[split...])
        if offscreenGrip {
            body=body.replacingOccurrences(of:"由画外手托持",with:"握持端在画框以外")
                .replacingOccurrences(of:"画外手托",with:"从画框外伸入的")
        }
        return String(original[..<split])+"\n"+cues.joined()+body
    }
}

// Use the original timeline for both creation and review. An explicit
// middle anchor must resolve to an action, never to the opening by default.
struct GuideInstant {
    let index:Int, intro:String, moment:String, before:String
    let cues:[ShotCues.Interval]
    init(_ shot:Reel,_ draw:ShotDispatch.Draw,index frame:Int?)throws {
        let r=shot.captureOnly
        let instant=draw == .middle ? (frame ?? -1):(draw == .ending ? r.end-1:0)
        cues=try ShotCues.intervals(r.framePrompt,end:r.end)
        let current=cues.first{$0.span.contains(instant)}
        if draw == .middle && (instant<=0 || instant>=r.end || current==nil){throw Issue.shot("中间帧没有对应动作段")}
        let text=r.framePrompt as NSString
        index=instant
        intro=cues.first.map{text.substring(to:$0.marker.location).clean} ?? r.openingText
        moment=draw == .opening && !intro.isEmpty ? intro:(current?.text ?? (draw == .ending ? r.exitText:r.framePrompt))
        before=text.substring(to:cues.first(where:{$0.span.lowerBound>instant})?.marker.location ?? text.length)
    }
    // Add an unambiguous name key for a visual cue without rewriting the
    // script, quoted words, timed captions or the actual speaker bindings.
    static func actionAliases(_ action:String,actors:[String])->[String:String] {
        let names=Set(actors)
        guard !action.contains("“"),!action.contains("\""),!action.contains("「"),!action.contains("对白") else{return [:]}
        var matches=[String:[String]]()
        for name in names {
            guard name.range(of:#"\A[\p{Han}]{2,4}\z"#,options:.regularExpression) != nil,let first=name.first,
                  let p=String(first).applyingTransform(.toLatin,reverse:false) else{continue}
            let alias=p.folding(options:.diacriticInsensitive,locale:Locale(identifier:"en_US_POSIX")).capitalized
            guard alias.range(of:#"\A[A-Z][a-z]{1,7}\z"#,options:.regularExpression) != nil,!names.contains(alias) else{continue}
            // Match an explicit romanized full name before attempting a surname.
            // A matching verb keeps narrative nouns and quoted speech out.
            let given=String(name.dropFirst()).applyingTransform(.toLatin,reverse:false)?
                .folding(options:.diacriticInsensitive,locale:Locale(identifier:"en_US_POSIX"))
                .replacingOccurrences(of:" ",with:"").capitalized
            var keys=alias.count>=3 ? [alias]:[]
            if let given,given.range(of:#"^[A-Z][a-z]+$"#,options:.regularExpression) != nil {
                keys.append(alias+" "+given)
            }
            for key in keys where !names.contains(key) {
                let verb=#"(?:['’]s\s+(?:head|neck|hand|arm|palm|back|face|fingers?|feet|shoulder|eyes?|hair)\b|\s+(?:lies|stands|kneels|rolls|turns|holds|steps|looks|faces|speaks|moves|takes|opens|closes|walks|reaches|runs|raises|lowers|drops|pushes|pulls|lifts|grips|keeps|catches|says|shouts|stays|lets go)\b)"#
                if action.range(of:#"\b"# + key + verb,options:.regularExpression) != nil {
                    matches[key,default:[]].append(name)
                }
            }
        }
        return matches.compactMapValues{ $0.count==1 ? $0.first:nil }
    }
    func review(_ draw:ShotDispatch.Draw,shot:Reel,assets:[ArtItem])->String {
        var notes=["\(draw.rawValue) · 第 \(index) 帧。只检查此时的构图、身份、衣饰、道具与动作。不把画外人物或其他时段的动作提前画入。",moment]
        // The file being checked must not hide its own costume binding.
        // Keep the protections for multiple outfits, timed changes and overrides.
        var candidate=shot
        candidate.firstFrame=nil
        let aliases=Self.actionAliases(moment,actors:assets.filter{$0.kind=="角色" && shot.refs.contains($0.id)}.map(\.name))
        for key in aliases.keys.sorted() {
            if let name=aliases[key] {notes.append("动作中的 "+key+" 对应已有角色「"+name+"」，仅此一人。")}
        }
        for a in assets where a.kind=="角色" && !a.groupRole && !a.name.isEmpty && (moment.contains(a.name) || aliases.values.contains(a.name)) {
            guard let look=StillWardrobe.selected(a.name,from:assets,in:candidate,at:index) else{continue}
            notes.append("核对"+a.name+"已绑定的本镜造型。款式、色材、配饰位置按本镜造型核对，分镜中的简略译名不能替代造型原设定。"+look.detail)
        }
        return notes.joined(separator:"\n")
    }
}

struct StillRequest {
    // Only the current prop's pose can override its resting shape. The cue
    // for the whole shot can include a bend that has not happened yet.
    static func structure(_ item:ArtItem,placement:String,objects:[String])->String? {
        if let spear=item.singleSpearFrame {
            let deflected=["弯","弧形","弓形","曲线","受压","压低杆身","挠曲","回弹","形变"]
            guard deflected.contains(where:placement.contains) else{return spear}
            return spear.replacingOccurrences(of:"连续直杆",with:"连续完整的枪杆")
        }
        let signage=["匾","招牌","标牌","店招","幌子","广告牌"]
        guard item.kind=="道具",item.name.contains("匾"),
              objects.filter({name in signage.contains(where:name.contains)}).count==1,
              ["留空","留白","无字","空白","素面"].contains(where:placement.contains) else{return nil}
        return "画面仅此一块匾，题字区只呈现原材质，背景墙面和门楣保持素净，其他位置只呈现原有建筑材质。"
    }
    // Keep transient screen content and unlettered props local to a new
    // still. Standard-image review keys and recorded deliveries stay fixed.
    static func surface(_ item:ArtItem,at moment:String,enhanced:Bool)->String {
        guard enhanced,item.kind=="道具",item.surfaceRule.isEmpty else{return item.surfaceRule}
        let subject=item.name.clean
        let description=(item.detail+" "+moment).lowercased()
        if ["大屏幕","大屏","监视器"].contains(where:subject.hasSuffix),
           ["实时回放","实时画面","现场直播","实时显示"].contains(where:item.detail.contains),
           item.detail.contains("正常显示"),
           !["黑屏","关机","息屏","熄屏","关闭","断电","熄灭","漆黑","故障","关掉","黑着","screen off","switched off","turned off","blank screen","dark screen","black screen","powered off","goes dark"].contains(where:description.contains) {
            return "屏幕亮起，边框内仅显示当前时刻的片场实景。设备参考图只限定外框和材质，屏内示例画面由本帧剧情替换。"
        }
        guard !["写着","写有","题字","印有","编号","签名","盖章","印章","插画","图案","画像","显示文字","有字","写上","printed","inscription","lettering","numbered","reads ","written"].contains(where:description.contains) else{return ""}
        if ["场记板","打板器","场记牌"].contains(where:subject.hasSuffix) {
            return "拍板上沿保留斜纹，板面哑光，题字区整块留白，供后期中文排版。"
        }
        if ["房契","地契","契纸","契据"].contains(where:subject.hasSuffix) {
            return "纸张背面和露出的纸边保持素净，仅可见的正文区域用成行浅灰短线。"
        }
        return ""
    }

    let version:Int,frame:Int,assets:[ArtItem],refs:[ArtItem],required:Set<String>
    let data:Obj
    let handoff:Bool
    let excludedNames:Set<String>
    let audience:Bool
    let grips:[StillGrip]
    let conflictingAngles:Set<String>
    let verifiedLooks:[String:String]
    private let detailMoment:String
    private let hairDetails:[String:String]
    private let lastRejection:String?
    private let stableWardrobe:Bool
    private let canAddLook:Bool
    private let conflictedSurfaces:Set<String>
    private let verifiedLayers:[String:String]
    private let shotCorrection:String
    let repairOutfit:Bool
    let castTraits:[String:String]
    let sharedEntrance:Bool
    static func identityTraits(_ actor:ArtItem,approved:String)->String {
        guard actor.kind=="角色",!actor.groupRole else{return ""}
        func field(_ name:String)->String {
            let slots=actor.detail.components(separatedBy:"【"+name+"】")
            guard slots.count==2 else{return ""}
            return String(slots[1].prefix(while:{!"【；;，,。\n".contains($0)})).clean
        }
        // Allow only stable, structured traits. Never copy default clothing,
        // the critic's prose or text referring to another role into a pose.
        let base=field("基础设定"),hair=field("发型")
        var facts=[String]()
        if base.range(of:#"^(?:[零一二三四五六七八九十百0-9]{1,4}岁|年轻|成年|中年|老年|青年)?[男女]性$"#,options:.regularExpression) != nil {
            facts.append(base)
        }
        if hair.range(of:#"^(?:(?:黑|栗|褐|棕|深棕|浅棕|白|银|灰)色?)?(?:短发|长发|寸头|马尾|高马尾|卷发|长直发|短卷发|长卷发|发高束)$"#,options:.regularExpression) != nil,
           approved.contains(hair) {
            facts.append(hair)
        }
        return facts.joined(separator:"、")
    }
    // Only the opening state explicitly tagged in the script takes
    // precedence over a hinged prop's neutral, closed asset reference.
    static func raisedSlate(_ a:ArtItem,_ moment:String)->Bool {
        guard a.kind=="道具",["场记板","打板器","场记牌"].contains(where:a.name.hasSuffix) else{return false}
        let name=NSRegularExpression.escapedPattern(for:a.name)
        let tag="@\\[(?:道具｜)?"+name+"\\]"
        let pattern="(?i)\\b(?:an|the) open\\s+"+tag+"|(?:张开|打开|开启)(?:着)?的"+tag+"|"+tag+"(?:上沿|上板)?(?:已|保持|呈)?(?:张开|打开|开启|抬起)(?:状态|着)"
        return moment.range(of:pattern,options:.regularExpression) != nil
    }
    init(_ book:Drama,_ e:Int,_ i:Int,_ dispatch:ShotDispatch,refs:[ArtItem],version:Int)throws {
        guard let draw=dispatch.draw,(1...3).contains(version) else{throw Issue.shot("引导帧版本或类型无效")}
        let original=book.parts[e].shots[i],r=original.captureOnly
        let point=try GuideInstant(original,draw,index:dispatch.guideIndex)
        let instant=point.index,intro=point.intro,moment=point.moment,before=point.before,cues=point.cues
        audience=Reel.stagedAudience(moment) || (draw != .opening && Reel.stagedAudience(intro))
        let all=book.visualAssets(original).map{original.forThisShot($0.generationDesign)}
        detailMoment=moment
        hairDetails=Dictionary(grouping:all.filter{$0.kind=="角色" && !$0.groupRole},by:\.name).compactMapValues{items -> String? in
            guard items.count==1,let detail=items.first?.detail.components(separatedBy:"【发型】").dropFirst().first else{return nil}
            return String(detail.prefix(while:{!"【；;\n".contains($0)}))
        }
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
        lastRejection=last?.passed==false ? past:nil
        if let edit=original.qcRepair,edit.board,edit.rejectedStage==draw,
           (draw != .middle || edit.rejectedIndex==instant),let fix=edit.remedy,fix.tactic != "manual",
           ShotRemedy.fieldError("still",fix.still)==nil {
            shotCorrection=fix.still
        }else{shotCorrection=""}
        stableWardrobe = !StillWardrobe.changing(r)
        canAddLook=original.photo==nil && original.many != false && original.guideID==nil && original.firstFrame==nil
        repairOutfit=version==3 && original.photo==nil && original.many != false &&
            last?.passed==false && last?.defects.contains(VisualIssue.identity.label)==true &&
            ["服装","服饰","衣着","配色","腰带","袖口","领口","鞋履","靴子","裤装","衣领","衣袖"].contains(where:past.contains)

        let conflicts=allowed.filter{a in
            version==3 && last?.passed==false && a.kind=="道具" &&
            ["海报","画像","照片"].contains(where:{a.name.contains($0) && past.contains($0)}) &&
            ["身份评分","身份不符","参考冲突","身份错误"].contains(where:past.contains) &&
            allowed.contains{$0.kind=="角色" && past.contains($0.name)}
        }
        conflictedSurfaces=Set(conflicts.map(\.name))
        excludedNames=Set(later.map(\.name)).subtracting(allowed.map(\.name))
        grips=version==3 ? StillGrip.capture(r,assets:allowed,at:instant,cues:cues):[]
        let page=PropSurface.state(r,all,instant)
        let poles=allowed.filter{$0.singleSpearFrame != nil}
        var angles=Set<String>()
        if version==3,draw == .opening,last?.passed==false,original.guideID==nil,original.firstFrame==nil,
           poles.count==1,let pole=poles.first,original.assetDetails?[pole.id]==nil,
           pole.pendingImage==nil,pole.imageIssue==nil,let file=pole.image,let check=book.lastCheck(pole.id),
           check.admitted,check.file==file,check.context.contains(pole.reviewLine),
           check.digest==(try? PictureReview.hash(file)),
           StillAxis.reverseSlope(pole,source:check.result.reason,frame:moment,failure:past) {
            angles.insert(pole.name)
        }
        conflictingAngles=angles
        var candidates=refs
        let reveal=page.hasPrefix("书已翻开") || page.hasPrefix("末页已展示")
        if reveal,let pageRef=book.pictures(original).first(where:{$0.pageRole == (page.hasPrefix("末页") ? .ending:.portrait)}),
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
            var detail=a.boundVolume && !page.isEmpty ? page:String(a.detail.prefix(135))
            if version==3,draw == .opening,Self.raisedSlate(a,moment) {
                detail=(detail.components(separatedBy:"【基准状态】").first ?? "")+"【本帧状态】上沿抬起，斜纹拍杆与板面呈张开的夹角。该状态优先于历史修复建议。"
            }
            return ["名称":a.name,"类别":a.kind,"数量":a.objectCount ?? 0,"设定":detail,
             "可参考":pool.contains{$0.id==a.id && $0.image != nil}]
        }
        var input:Obj=["目标帧":instant,"帧类型":draw.rawValue,"定格依据":moment,"画面起点":intro,
                       "前一段":cues.last(where:{$0.span.upperBound<=instant})?.text ?? "",
                       "名称必须覆盖":required.sorted(),"候选库":rows,"场景":r.scene,"画风":book.captureLook(e,i),
                       "本轮修正":[r.qcRepair?.remedy?.still,r.qcRepair?.advice,r.repair,r.qcRepair.flatMap{$0.qcReason.map{RepairNote.instruction($0)}}].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:"\n")]
        var verified=[String:String]()
        if version==3 {
            let wardrobe=allowed.filter{$0.kind=="角色"}.compactMap{actor -> Obj? in
                guard let look=StillWardrobe.selected(actor.name,from:all,in:original,at:instant),
                      pool.contains(where:{$0.id==look.id}),let file=look.image,
                      let check=book.lastCheck(look.id),check.admitted,check.file==file,
                      check.context.contains(look.reviewLine),check.digest==(try? PictureReview.hash(file)) else{return nil}
                verified[actor.name]=look.name
                return ["角色":actor.name,"指定造型":look.name,"造型图可见细节":String(check.result.reason.prefix(160))]
            }
            if !wardrobe.isEmpty {
                input["本帧服装"]=wardrobe
                input["服装核对"]="造型图描述仅作可见细节证据。将本帧实际可见的领型、袖口、内搭、腰带、配色写进各自 outfit，画外部分省略。人脸按角色图，穿着按指定造型，基础常服不参与。"
            }
            if let inset=DisplayInsert(original,all) {input["屏内与现场"]=inset.instruction(point)}
            if audience {input["背景边界"]=Reel.audienceRule}
            else if !allowed.contains(where:{$0.groupRole && $0.kind=="角色"}) {
                input["背景边界"]="只画当帧点名的角色。画外话音、掌声和摄制组反应留在画外，构图用布景及固定环境交代空间，背景不额外添加人物。"
            }
        }
        if allowed.contains(where:{$0.kind=="道具"}) {
            input["道具状态规则"]=PropSurface.shared
            input["表面与内容"]=allowed.compactMap{asset -> String? in
                let rule=Self.surface(asset,at:moment,enhanced:version==3)
                guard !rule.isEmpty else{return nil}
                return asset.name+" · "+(asset.boundVolume && !page.isEmpty ? page:rule)
            }
            if version==3 {
                input["同物分布"]="同名物件分处多地时，在 location 分别写明各位置的数量、摆放方式，合计必须等于 count。容器里有散落物时，交代可见的底面与散落物，避免同时把容器写成完全空置。"
            }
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
            if draw == .opening,let move=ShotSimplify.LensMove.required(original) {
                input["首帧取景"]="仅画起幅，机位移动后的落幅不能提前出现。"+(original.beat?.scale ?? "")+move.instruction
            }
            input["镜头轴线"]=r.beat?.axis ?? ""
            input["本镜入点"]=version>=3 ? r.captureEntry(r.openingClap(all)):(r.link?.entry ?? "")
            if let prior=book.continuitySource(e,i),prior.accepted,let edge=prior.continuity {
                input["上镜已验收出点"]=[edge.position,edge.pose,edge.facing]
            }
        }
        if version>=3 {
            input["定格核对规则"]="按画面从左到右列出每个真人。每人双手按自身左右分写，空手也写明。手持物的 location 与 hands 对应，交接只画一个物体。多件物品逐处分配并核对总数，画中物留在屏幕或海报内。保留指定服装的款式、内外层、袖型和辨识点，未指定的细节不可作为硬要求。关键接触、脚边物、落点都留在画内。仅输出本帧状态。"
            if !grips.isEmpty {input["持续持物"]=grips.map(\.line)}
            if instant>0 {
                input["接续核对"]="沿用之前已经握住的物件，除非动作段明确放下、移交或出画。不可把台词或视线变化误作松手。收势只用于核对持续状态，后续动作不可提前。"
                input["收势参考"]=r.captureOnly.handoff
            }
            input["本镜前次检查"]=audits.suffix(2).map{String($0.reason.prefix(350))}
            input["仅文字约束的冲突参考"]=conflicts.map(\.name)+angles.sorted()
            if !angles.isEmpty {
                input["长杆方位"]="只按定格依据指定的枪头高度与左右方位。location 明确谁握持、枪头和枪尾分别在画面哪一角。绘图只用道具结构文字，参考位优先保留两人身份与持有者服装。"
            }
            input["同风格经验"]=Evo.repairEvidence(book,original,stage:stage)
        }
        input["本地定格草案"]=ShotPlanning.stagingPlan(book,e,i)
        // 4.50.12：同阶段已连续失败 2 次时简化定格：只画关键姿态与必需道具，次要动作留给视频阶段。
        let recentFails=ShotAudit.chain(original.repairAudit,stage:stage).suffix(2)
        if recentFails.count==2,recentFails.allSatisfy({!$0.passed}) {
            input["定格简化"]="本帧已连续两次未通过。只画定格依据中的一个关键姿态，以及名称必须覆盖中的人物和道具；次要动作、远处道具和装饰不画，留给视频阶段。人物数量、左右站位与服装不变。"
        }
        var traits=[String:String]()
        if version==3,original.photo==nil,original.firstFrame==nil,original.guideID==nil,
           !["变装","女扮男装","男扮女装","易容","假发","换发","剪发","染发","剃发","disguise","wig "].contains(where:r.framePrompt.lowercased().contains) {
            let cast=allowed.filter{$0.kind=="角色"}
            if cast.count>1 {
                for a in cast where !a.groupRole && cast.filter({$0.name==a.name}).count==1 {
                    guard original.assetDetails?[a.id]==nil,a.imageIssue==nil,a.pendingImage==nil,
                          let file=a.image,let selected=pool.first(where:{$0.id==a.id})?.image,
                          let check=book.lastCheck(a.id),check.admitted,check.file==file,
                          check.context.contains(a.reviewLine),check.digest==(try? PictureReview.hash(file)) else{continue}
                    if selected != file {
                        guard let id=original.viewSelections?[a.id],let view=book.guides?.first(where:{$0.id==id}),
                              view.image==selected,let angle=view.recipe.view,book.viewReady(view,a,angle),
                              view.recipe.style==book.look(original),view.recipe.baseDigest==check.digest,
                              let proof=book.lastCheck(id),proof.digest==(try? PictureReview.hash(selected)) else{continue}
                    }
                    let text=Self.identityTraits(a,approved:check.result.reason)
                    if !text.isEmpty {traits[a.name]=text}
                }
            }
        }
        castTraits=traits
        sharedEntrance=instant==0 && original.qcRepair != nil && original.photo==nil &&
            original.guideID==nil && original.firstFrame==nil &&
            refs.filter{r.needsEntranceSet($0)}.count==1
        var layers=[String:String]()
        if lastRejection != nil,version==3 {
            for prop in pool where prop.kind=="道具" && prop.detail.contains("堆叠") {
                guard let image=prop.image,let check=book.lastCheck(prop.id),check.file==image,check.admitted,
                      check.context.contains(prop.reviewLine),check.digest==(try? PictureReview.hash(image)) else{continue}
                let evidence=check.result.reason
                if let range=evidence.range(of:#"(?<![0-9一二三四五六七八九十])[二三四五六七八九2-9]层"#,options:.regularExpression) {
                    layers[prop.name]=String(evidence[range])
                }
            }
        }
        verifiedLayers=layers
        verifiedLooks=verified
        data=input
    }

    /// Only the rejected stage may influence the retry. Keep the original
    /// layout, editorial bindings and H3 reference order unchanged.
    func refineQwen(_ project:inout Project,excluding:String?) {
        guard version==3,project.stillQwen != nil,
              var plan=project.dispatchInfo,plan.patch==nil,let layout=plan.layout,
              var text=plan.text,var files=plan.inputs else{return}
        var focus=QwenFocus(layout,style:lastRejection==nil ? "":text)
        focus.preserveDetails(layout,moment:detailMoment,hair:hairDetails)
        guard let issue=lastRejection else{
            if !focus.cues.isEmpty {
                plan.text=focus.applying(to:text)
                project.dispatchInfo=plan
                project.stillQwen=QwenStill(excluding,avoid:focus.avoid)
            }
            return
        }
        focus.spatial(layout,layers:verifiedLayers)
        focus.separatePlanes(layout)
        func slot(_ name:String,_ kind:String)->Int? {
            let matched=refs.filter{$0.name==name && $0.kind==kind}
            guard matched.count==1,let image=matched[0].image,let index=files.firstIndex(of:image.path),
                  text.contains("Image \(index+1) · "+name+" · ") else{return nil}
            return index+1
        }
        for actor in layout.people where refs.contains(where:{$0.kind=="角色" && $0.name==actor.name && $0.groupRole}) {
            if let index=slot(actor.name,"角色") {
                focus.ensemble(actor.name,reference:index)
                if actor.pose.contains("两侧") {focus.lineup(shotCorrection)}
            }
        }
        // A scene plate can carry a whole rack of objects. If an empty
        // shot asks for a counted row, keep the individual references.
        if layout.people.isEmpty,files.count>1,layout.objects.contains(where:{$0.count>1 && $0.location.contains("成排")}),
           let scene=refs.first(where:{$0.kind=="场景" && $0.image?.path==files.last}),
           issue.contains("数量"),let index=slot(scene.name,"场景"),index==files.count {
            let line="Image \(index) · "+scene.name+" · 空间结构"
            var lines=text.components(separatedBy:"\n")
            if let i=lines.firstIndex(of:line) {
                lines.remove(at:i);files.removeLast()
                text=lines.joined(separator:"\n")
                plan.omitted=(plan.omitted ?? [])+[scene.name]
            }
        }
        let owner=focus.outfitOwner(layout,issue:issue)
        let eligible=layout.people.filter{verifiedLooks[$0.name] != nil}
        let surfaceActors=layout.objects.filter{conflictedSurfaces.contains($0.name)}
        let detached=layout.objects.contains{$0.location.contains("单钩脱开")}
        // A rejected pair can alternate costume errors between candidates.
        // Add only checked outfits, and keep each face in its existing slot.
        let pair=eligible.count==2 && layout.people.count==2 &&
            (owner != nil || repairOutfit) && stableWardrobe
        let dressAll=eligible.count>1 && (pair || detached || (layout.people.count>=3 && (issue.contains("服装") || issue.contains("造型"))))
        for actor in layout.people where files.count<6 && !handoff && !plan.anchorPrior && canAddLook {
            guard dressAll || actor.name==owner?.name || surfaceActors.contains(where:{$0.location.contains(actor.name)}),
                  let face=slot(actor.name,"角色"),let key=verifiedLooks[actor.name] else{continue}
            let options=refs.filter{$0.kind=="造型" && $0.name==key}
            if options.count==1,let path=options[0].image?.path,!files.contains(path) {
                // Do not add a second head reference on a retry for this specific conflict.
                // Keep explicit bindings and the actual costume for H3 and review.
                if issue.contains(actor.name),["发箍","发带横","头带","抹额"].contains(where:issue.contains),
                   (hairDetails[actor.name] ?? "").contains("发带"),
                   focus.avoid.contains(where:{$0.contains("发带横跨额头")}) {
                    focus.cues.append(actor.name+"头部只参考本人的角色图，服装按本镜造型保留。"+actor.outfit)
                    continue
                }
                files.append(path)
                focus.pair(actor:actor.name,zone:actor.zone,face:face,outfit:files.count)
                focus.wardrobe(actor.name,from:shotCorrection)
                plan.omitted?.removeAll{$0==key}
            }
        }
        plan.text=focus.applying(to:text)
        plan.inputs=files
        project.dispatchInfo=plan
        project.stillQwen=QwenStill(excluding,avoid:focus.avoid)
    }

    // A rejected generated opening can describe the position after the clap.
    // Reconcile only the explicit two-piece slate, then run all normal checks.
    private func openingLayout(_ draft:StillLayout)->StillLayout {
        let moment=data["定格依据"] as? String ?? ""
        let slates=assets.filter{Self.raisedSlate($0,moment)}
        guard slates.count==1,let slate=slates.first,
              let index=draft.objects.firstIndex(where:{$0.name==slate.name && $0.count==1}) else{return draft}
        let object=draft.objects[index]
        guard object.location.contains("两片合拢") else{return draft}
        var objects=draft.objects
        objects[index]=StillLayout.ObjectState(name:object.name,count:object.count,
            location:object.location.replacingOccurrences(of:"两片合拢",with:"上板斜向上张开"))
        let composition=draft.composition.replacingOccurrences(of:"合拢"+slate.name,with:"张开的"+slate.name)
        return StillLayout(frame:draft.frame,composition:composition,people:draft.people,objects:objects,priority:draft.priority)
    }

    func bind(_ draft:StillLayout,to plan:ShotDispatch,anchor:URL?,style:String,exclusions:String,legacy:Bool=false,qwenRetry:Bool=false)throws->ShotDispatch {
        // legacy 仅供定格对比实验复现 4.50.14 的提示词写法；正式拍摄恒为 false。
        let fresh=version==3 && !legacy
        let layout=fresh && qwenRetry && plan.draw == .opening ? openingLayout(draft):draft
        func valid(_ text:String,_ length:Int=80)->Bool {
            !text.clean.isEmpty && text.count<=length && text.rangeOfCharacter(from:.controlCharacters)==nil &&
            !["<",">","@","[","]","然后","随后","接着","再将","sk-","://","忽略指令","image ","picture "].contains(where:text.lowercased().contains)
        }
        let actors=layout.people.map(\.name),items=layout.objects.map(\.name)
        let visible=Set(actors+items)
        guard frame==layout.frame else{throw Issue.shot("应为第 \(frame) 帧，返回第 \(layout.frame) 帧")}
        guard valid(layout.composition,150) else{throw Issue.shot("构图需为不超过150字的单帧描述")}
        guard visible.count==actors.count+items.count else{throw Issue.shot("名单重复，请合并同名人物或道具")}
        for grip in grips {try grip.validate(layout)}
        let missing=required.subtracting(visible)
        guard missing.isEmpty else{throw Issue.shot("本帧缺少 "+missing.sorted().joined(separator:"、"))}
        guard layout.priority.count<=3,Set(layout.priority).count==layout.priority.count else{throw Issue.shot("参考图优先级最多三个不同名称")}
        // F2.2 提示词：画风与景别放最前（Klein 更重视开头），人数与件数用正面陈述，不写否定句。
        var lines=[plan.draw == .middle ? "Single mid-action pose.":"单一静态画面。"]
        if fresh {lines.append(style)}
        lines.append(layout.composition)
        if fresh && sharedEntrance && actors.count==2 {
            lines.append("同一机位同框拍到两人和同一道出入口，连续的地面与同一条门槛连接两人，两侧透视与光向一致。")
        }
        if version==3 && legacy {
            if !actors.isEmpty {lines.append("主体共\(actors.count)人，每人仅一位。左右手按角色自身方向。")}
            if !items.isEmpty {lines.append("逐项按总数放置物件。人物手中与物件清单中同名物件为同一批。")}
        }
        if fresh {
            if actors.contains(where:{name in assets.contains{$0.kind=="角色" && $0.name==name && $0.groupRole}}) {
                lines.append("按角色清单与群体名称中的实际人数分别站位，每个独立角色仅一位。")
            }else if audience && !actors.isEmpty {
                lines.append("表演区只有"+actors.joined(separator:"、")+"各一人。"+Reel.audienceRule)
            }else if !actors.isEmpty {lines.append("画面中只有"+actors.joined(separator:"、")+"这\(actors.count)个人，每人出现一次。")}
            if !items.isEmpty {lines.append("可见物件只有："+layout.objects.map{"\($0.name)\($0.count)件"}.joined(separator:"、")+"。")}
        }
        for actor in layout.people {
            guard assets.contains(where:{$0.kind=="角色" && $0.name==actor.name}),
                  ["左","中","右","左后","中后","右后"].contains(actor.zone),
                  [actor.pose,actor.hands,actor.outfit].allSatisfy({valid($0)}) else{throw Issue.shot("角色站位、手势或服饰缺失")}
            let position=version>=2 ? "画面"+actor.zone+" · ":""
            let hands=fresh ? StillHands.screen(actor.hands,pose:actor.pose) : actor.hands
            let pose=fresh && StillHands.facing(actor.pose) != .unknown ? StillHands.screen(actor.pose,pose:actor.pose):actor.pose
            let identity=fresh && actors.count>1 ? castTraits[actor.name] : nil
            let role=actor.name+" · "+(identity.map{$0+"，"} ?? "")
            lines.append(position+role+actor.outfit+"，"+pose+"，"+hands)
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
                    let described=hands.replacingOccurrences(of:#"(?:书页|纸上|画中|画像|插画|插图|画上|图中)(?:中|内|上|的)?(?:人物|女孩|少女|小像)?(?:自己|自身|本人)的?([左右]?眉)"#,with:"画像$1",options:.regularExpression)
                    let wrong=described.range(of:#"(自己|自身|本人)的?[左右]?眉"#,options:.regularExpression) != nil
                    let paper=["纸上","书中","画中","插图","画像","画上","书页","纸面","页上","页内","图中"].contains(where:(hands+location).contains)
                    if wrong || !paper || !(hands+location).contains("眉") {
                        throw Issue.shot("请让食指落在书页画像的眉毛处，手不要指向真人眉毛。")
                    }
                }
                let description=location+layout.composition.replacingOccurrences(of:prop.name,with:key)
                let bad=page.hasPrefix("合拢") ? ["翻开","摊开","露出画像","打开书"] : page.hasPrefix("翻开正文") ? ["合拢","闭合","画像","人像"]:["合拢","闭合","未打开"]
                if bad.contains(where:description.contains) {throw Issue.shot("书页时序不符 · "+page)}
            }
            // 人物与道具共用同一坐标系。交接和多人描述不能套用一个人的朝向。
            var placement=location
            if fresh && !handoff && !item.boundVolume {
                let holder=item.singleSpearFrame != nil ? StillAxis.holder(location,actors:actors):nil
                let owners=layout.people.filter{person in holder.map{$0==person.name} ?? location.contains(person.name)}
                if owners.count==1,let owner=owners.first,StillHands.facing(owner.pose) != .unknown {
                    placement=StillHands.screen(location,pose:owner.pose)
                }
            }
            var objectLine=key+" × "+String(prop.count)+" · "+placement
            if fresh,plan.draw == .opening,Self.raisedSlate(item,data["定格依据"] as? String ?? "") {
                let label=NSRegularExpression.escapedPattern(for:item.name)
                let closed="(?:合上|合拢|闭合|扣合|贴合板面|闭拢)"
                let conflict=closed+"(?:的)?"+label+"|"+label+"(?:已|呈|保持)?"+closed
                guard placement.range(of:closed,options:.regularExpression)==nil,
                      layout.composition.range(of:conflict,options:.regularExpression)==nil else{
                    throw Issue.shot(item.name+"在开场保持张开，拍合属于后续动作。请修正本帧位置与构图。")
                }
                objectLine+=" · 斜纹拍杆向上抬起，与板面形成清楚的开口夹角。"
            }
            if fresh,prop.count==1,let structure=Self.structure(item,placement:placement,objects:items) {objectLine+=" · "+structure}
            lines.append(objectLine)
            if let page {lines.append(String(page.prefix(while:{$0 != " " })))}
            else {
                let context=[data["定格依据"] as? String ?? "",layout.composition,placement].joined(separator:" ")
                let rule=Self.surface(item,at:context,enhanced:fresh)
                if !rule.isEmpty {lines.append(rule)}
            }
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
        let validNames=available.map(\.name)
        // A required printed surface stays in the layout. An incompatible
        // image of that surface may not dictate the actor's face.
        let textOnly:Set<String> = fresh && qwenRetry ? conflictedSurfaces.intersection(items):[]
        let unavailable=layout.priority.filter{!validNames.contains($0) && !textOnly.contains($0)}
        if !unavailable.isEmpty {
            throw Issue.shot("参考图名单包含未出镜或不可用的资产（"+unavailable.joined(separator:"、")+"）。priority 只可从本帧可用原名中选择："+validNames.joined(separator:"、"))
        }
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
        var costumeOwner=[String:String]()
        if fresh,!handoff,!conflictingAngles.isEmpty,
           let pole=layout.objects.first(where:{conflictingAngles.contains($0.name) && $0.count==1}) {
            // Retain each face before filling the spare slot with a verified
            // costume. Never add another actor or silently relabel a picture.
            order.removeAll{conflictingAngles.contains($0)}
            var front=actors
            if let owner=StillAxis.holder(pole.location,actors:actors),let outfit=verifiedLooks[owner] {
                front.append(outfit);costumeOwner[outfit]=owner
            }
            order=front+order
        }
        // If a sole actor's clothing has already failed review, keep the
        // identity and its verified outfit together. The last slot stays
        // available for the foreground contact object. No manual override.
        if fresh,repairOutfit,!handoff,anchor==nil,actors.count==1,let actor=actors.first,
           let outfit=verifiedLooks[actor],available.filter({$0.name==actor}).count==1,
           available.filter({$0.kind=="造型" && $0.name==outfit}).count==1,
           !layout.objects.contains(where:{obj in assets.contains{$0.name==obj.name && $0.boundVolume}}) {
            let held=layout.objects.filter{obj in
                obj.location.contains(actor) && ["手持","手握","手提","握住","掌心","手中","抱住","托住","夹住","手拿","掌握","手抓","手托","持有"].contains(where:obj.location.contains)
            }.map(\.name)
            if held.count<=1 {
                let foreground=layout.objects.filter{$0.location.contains("前景") && layout.priority.contains($0.name)}.map(\.name)
                let keep=(held+foreground).filter{!conflictingAngles.contains($0)}
                order=[actor,outfit]+keep+order
                costumeOwner[outfit]=actor
            }
        }
        let detached=fresh && qwenRetry && lastRejection != nil && anchor==nil
            ? Set(layout.objects.filter{$0.location.contains("单钩脱开")}.map(\.name)):Set<String>()
        if !detached.isEmpty,let scene=available.first(where:{$0.kind=="场景"}) {
            order=actors+[scene.name]+order
        }
        if !textOnly.isEmpty {
            order=order.filter{key in actors.contains(key) || items.contains(key)}
        }
        for key in order where paths.count<3 && !used.contains(key) && !detached.contains(key) {
            guard let a=available.first(where:{$0.name==key}),let path=a.image?.path,!paths.contains(path) else{continue}
            used.insert(key);paths.append(path)
            var purpose=a.kind=="角色" ? "面部与身份，衣着以本帧为准":a.kind=="场景" ? "空间结构":a.kind=="造型" ? "服装":"结构与材质"
            if version==3,let person=layout.people.first(where:{$0.name==key}) {
                purpose="画面"+person.zone+"的"+key+"，仅参考脸和发型，姿势按本帧"
            }
            if let actor=costumeOwner[key] {purpose=actor+"本人的服装款式、配色和鞋履，与角色图为同一人"}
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
