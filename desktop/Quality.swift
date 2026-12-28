import Foundation
import Vision
import ImageIO

// Only the app chooses the workflow, references, attempts and steps. A critic can
// describe multiple visible problems but cannot request a job or increase its cost.
enum VisualIssue:String,Codable,CaseIterable {
    case cast,identity,prop,action,continuity,framing,detail
    var label:String {
        switch self {
        case .cast:return "出镜人数"
        case .identity:return "人物一致性"
        case .prop:return "道具"
        case .action:return "动作"
        case .continuity:return "接续"
        case .framing:return "构图"
        case .detail:return "清晰度与纹理"
        }
    }
    var evidence:[String] {
        switch self {
        case .cast:return ["额外人物","多余人物","路人入镜","多出一人","第三人","第三位","多出人物","重复人物","人物重复","人数不符","缺少角色","人物缺失","额外路人","多出一位","extra person","extra people","duplicate person"]
        case .identity:return ["换脸","身份漂移","身份混淆","脸型变化","五官变化","五官漂移","发型变化","服装变色","服装不一致","换人","变脸","串脸","服饰不符","identity drift","face swap"]
        case .prop:return ["道具","持物错误","物件重复","复制/同现","物品消失","prop mismatch","duplicate prop"]
        case .action:return ["动作","手指畸形","手部畸形","肢体畸变","左右手","姿势","姿态","手臂归属","未呈现","missing motion","wrong hand"]
        case .continuity:return ["跳位","跳轴","穿帮","接续","不连贯","方向反转","时序","倒放","跳变","断帧","continuity","jump cut"]
        case .framing:return ["构图","出框","遮挡","裁切","画幅","out of frame","framing"]
        case .detail:return ["模糊","糊脸","纹理丢失","细节丢失","细节不足","噪点","画面闪烁","清晰度不足","低清","blurred","blurry","loss of detail"]
        }
    }
}

extension Inspection {
    // Guidance only. Use the observed failures rather than the proposed correction.
    var stagingAdvice:String? {
        guard verdict=="fail" else{return nil}
        let tags=defects
        let observations=secondOpinion?.blockers ?? []
        let facts=([strictReason ?? reason]+observations).joined(separator:"\n")
        if tags.contains(.cast),tags.contains(.action),
           ["额外人物","重复角色","重复人物","多出一人"].contains(where:facts.contains),
           ["动作主体归属错误","动作错人","动作主体错误","错误角色"].contains(where:facts.contains) {
            return "先按站位核对人数，检查造型图里的人有没有被画成另一人。把每段动作标给唯一角色，分开写谁动手、谁说话和其他人保持的姿势。首帧检查两侧人物和手持物是否完整入画。"
        }
        if tags.contains(.action),["躺卧方向与指定相反","头脚方向颠倒","头脚位置相反"].contains(where:facts.contains) {
            return "按画面左右分别标出头、脚和双手的接触位置。首帧先核对落点，后续起身或移动放到下一动作段。"
        }
        if tags.contains(.prop) || tags.contains(.continuity) {
            if ["护腕数量重复","黑色护腕重复","腕带重复","护腕重复"].contains(where:facts.contains) {
                return "核对佩戴者和左右腕。把护腕绑定到指定手腕，转身、遮挡后沿用同一件。若剧情需要摘下，落到新位置时原手腕应空出。"
            }
            if ["道具重复","数量错误","数量重复"].contains(where:facts.contains),
               ["递向","交接","移交","递给"].contains(where:facts.contains) {
                return "逐段写清同一件道具的位置和持有人，移走后原位置留空。仅在剧本明确接手时，让交出方松手。"
            }
        }
        return nil
    }
    var defects:[VisualIssue] {
        guard verdict=="fail" else{return []}
        let codes=Set((issues ?? []).compactMap{ value -> VisualIssue? in
            let key=value.clean.lowercased().prefix{ $0.isASCII && $0.isLetter }
            return VisualIssue(rawValue:String(key))
        })
        if !codes.isEmpty {return VisualIssue.allCases.filter{codes.contains($0)}}
        // Older reports carry only Chinese evidence. Never classify the proposed
        // correction (e.g. "不要添加路人") or count an explicit absence as a defect.
        let clauses=reason.lowercased().components(separatedBy:CharacterSet(charactersIn:"，,。；;！\n")).filter{phrase in
            !["无额外","没有额外","未见额外","无多余","没有多余","未见多余","未出现","未发现","未见明显","无明显","未见模糊","没有模糊","无模糊","无换脸","没有换脸","基本一致","正常","no extra","no blur"].contains(where:phrase.contains)
        }
        return VisualIssue.allCases.filter{kind in clauses.contains{clause in kind.evidence.contains(where:clause.contains)}}
    }
    var diagnosis:String {defects.map(\.label).joined(separator:"、")}
}

struct QualityRepair:Codable,Equatable {
    let defects:[VisualIssue]
    var attempt:Int
    let priorSteps:Int?
    let board:Bool
    let advice:String
    var qcReason:String?
    var remedy:ShotRemedy?
    var patch:ShotPatch?
    var rejectedStage:ShotDispatch.Draw?
    var rejectedIndex:Int?
    var rejectedTimeline:String?
    var policy:String?
    var label:String {defects.map(\.label).joined(separator:"、")}
    var withdrewAcceleration:Bool?
    var increase:Bool {withdrewAcceleration != true && !board && (priorSteps==8 || priorSteps==20) && defects == [.detail]}
    var splitAt:Int?
    var secondPart:Bool?
    var anchorEntry:Bool?
    var originalChoice:UUID?
    // A video review is the only transition. Board edits, transport retries,
    // manual restarts and unrelated older takes must not escalate the sampler.
    var motionRound:Int?
    var motionSteps:Int? {
        switch motionRound {case 1:return 8;case 2:return 20;default:return nil}
    }
    var heading:String {
        if let motionSteps {return "精准引导 · \(motionSteps) 步 · "+label}
        if splitAt != nil {return "拆镜修复 "+(secondPart==true ? "2/2":"1/2")+" · "+label}
        return (board ? "引导图":anchorEntry==true ? "接续锁定":"镜头")+"修复 \(attempt) · "+label
    }
    var suggestion:String {
        if motionRound != nil {return "从本次失败片选首尾和关键动作帧，校正不合格帧后再拍"}
        if increase {return "核对参考图焦点，加强细节采样"}
        if board {return "先调整引导图构图，再核对画面"}
        if useTarget {return "固定轴线，明确动作顺序和最终姿态"}
        if defects.contains(.cast) || defects.contains(.identity) {return "限定出镜名单，保持角色参考一致"}
        if defects.contains(.prop) {return "固定道具数量、位置与归属"}
        return "稳定取景与焦点"
    }
    var useTarget:Bool {defects.contains(.action) || defects.contains(.continuity)}

    init?(_ report:Inspection,attempt:Int,steps:Int?,board:Bool=false) {
        let issues=report.defects
        guard !issues.isEmpty else{return nil}
        self.remedy=report.remedy
        self.qcReason=report.reason
        self.policy=report.repairPolicy
        self.defects=issues;self.attempt=attempt;self.priorSteps=steps;self.board=board
        // Do not put the names of rejected extras or props back in the positive prompt.
        let fragments=report.correction.components(separatedBy:CharacterSet(charactersIn:"。；;\n"))
        let keep=fragments.filter{part in
            !["移除","多余","不要","去掉","排除","禁止","避免","不应","删去","删除","取消","另切","改为分镜","remove ","avoid ","<picture","<image"].contains(where:part.lowercased().contains)
        }
        advice=String(keep.joined(separator:"。").clean.prefix(350))
    }

    func stopReason(after previous:QualityRepair?)->String? {
        if remedy?.tactic=="manual" {return "修复员判定证据不足，请复核。"}
        if increase && priorSteps==20 {return "原版仍有画质问题，请核对参考图清晰度及取景。"}
        guard let previous,previous.board==board else{return nil}
        let repeated=Set(defects).intersection(previous.defects).subtracting([.detail])
        if !repeated.isEmpty {
            if let remedy,previous.remedy==nil,remedy.tactic != previous.policy,
               !(board ? remedy.still:remedy.motion).isEmpty,
               (board ? remedy.still:remedy.motion) != previous.advice {return nil}
            if let remedy,let old=previous.remedy,remedy.tactic != old.tactic,
               (board ? remedy.still != old.still:remedy.motion != old.motion) {return nil}
            return useTarget ? "动作或接续仍有冲突，请检查首尾帧或拆分动作。":"同类问题仍在，请核对出场资产和构图。"
        }
        return nil
    }

    func guidance(_ r:Reel,cast:[String],props:[String],still:Bool=false)->String {
        var rules=[String]()
        switch policy {
        case "ownership":rules.append("人物佩戴或手持的物品与对应道具是同一实物，远景到特写保持数量、轮廓与接触位置。若有交接，交接后只由新持有人保留。")
        case "identity":rules.append("只从人物图读取脸型、发色和年龄。服饰图仅说明衣物，不新增人物。")
        case "motion":rules.append("从上个落点开始，按原时间点逐一完成动作，不回放、不倒序。")
        case "framing":rules.append("保持指定景别，关键动作的起点和落点均在画内。")
        default:break
        }
        for kind in defects {
            switch kind {
            case .cast:
                if Reel.stagedAudience(r.framePrompt),!cast.isEmpty {rules.append("表演区只有"+cast.joined(separator:"、")+"。"+Reel.audienceRule)}
                else if !cast.isEmpty {rules.append("仅 "+cast.joined(separator:"、")+" 出镜，背景保持空净。")}
                else if r.sceneryOnly {rules.append("纯环境空镜，画面无人。")}
                else {rules.append("严格按本镜人数构图，保持背景空净。")}
            case .identity:rules.append("按人物各自参考固定脸型、发髻、服装和体型，转身和遮挡后仍是同一个人。")
            case .prop:
                let names=props.isEmpty ? "本镜道具":props.joined(separator:"、")
                rules.append("固定"+names+"的数量、形状与颜色。同一件物品移动后原位置留空，按指定手别持物。")
            case .action:
                rules.append(still ? "明确手指、接触点与持物关系。":"按本镜指定顺序连贯完成动作，保持手位和物件归属，不添加动作，镜头稳定，收势短暂停留。")
            case .continuity:rules.append("按指定画面位置、视线和运动方向衔接，保持轴线、持物手与光线一致。")
            case .framing:rules.append("主体与关键动作完整留在画面内，前景避开脸和双手。")
            case .detail:rules.append("主体焦点稳定，保留自然皮肤与材质细节，稳定照明，减少运动拖影。")
            }
        }
        if useTarget && !still {
            rules.append("每段仅执行当前时间区间的动作。接触前保持原位，落点以后不重演，保持画面内的关键人物与手部可见。")
        }
        if let remedy,remedy.tactic != "manual",splitAt==nil {
            if still {rules.append(remedy.still)}
            else if !remedy.motion.isEmpty {rules.append(remedy.motion)}
        }else if !advice.isEmpty && splitAt==nil && (still == board) {rules.append(advice)}
        let generic=RepairNote.instruction(qcReason ?? "")
        if !generic.isEmpty {rules.append(generic)}
        return rules.joined(separator:"\n")
    }
}

extension Reel {
    mutating func queueRepair(_ plan:QualityRepair) {
        qcRepair=plan;repairStart=nil;repair=nil;blockedRepairChoice=nil
        // The selected take is cleared while a repair is queued. Retain its exact ID.
        if plan.splitAt != nil || !plan.board {qcRepair?.originalChoice=choice ?? plan.originalChoice}
        choice=nil;status="待"+plan.heading
    }
    mutating func chooseTake(_ id:UUID?) {
        choice=id;repair=nil;qcRepair=nil;repairStart=nil
        status=media?.inspection?.reason ?? ""
    }
}

struct SamplingFailures {
    private var shots=[String:Set<UUID>]()
    mutating func disabled(_ report:Inspection,steps:Int?,route:ShotRoute?,shot:UUID)->String? {
        guard steps==8,report.defects == [.detail],let family=route?.family else{return nil}
        shots[family,default:[]].insert(shot)
        return shots[family]!.count>=2 ? family:nil
    }
}

// Project the editable storyboard onto just this shot. The unmodified storyboard
// remains the source for editing, continuity planning and existing take signatures.
extension Reel {
    var framePrompt:String {prompt.components(separatedBy:"\n对白：").first ?? prompt}
    // A threshold crossed on camera is part of the blocking. Keep the one
    // tagged set that supplies it, without adding any new image slots.
    func needsEntranceSet(_ set:ArtItem)->Bool {
        guard set.kind=="场景",refs.contains(set.id),!set.name.clean.isEmpty else{return false}
        let tags=ShotSimplify.tags(framePrompt)
        guard tags.contains(set.name) || tags.contains("场景｜"+set.name),
              (set.name+set.detail).range(of:#"(?i)门槛|入口|门口|门扇|木门|院门|大门|\b(?:doorway|threshold|entrance|gate)\b"#,options:.regularExpression) != nil else{return false}
        let action=framePrompt.replacingOccurrences(of:#"@\[([^\[\]\n]+)\]"#,with:"",options:.regularExpression)
        return action.range(of:#"(?i)跨(?:过|进|出|入|越)?(?:了)?(?:这道|那道)?门槛|(?:走|迈|跨|踏|冲)(?:出|进|入)(?:了)?(?:大|院|木|房)?门|\b(?:cross(?:es|ed|ing)?|step(?:s|ped|ping)? (?:over|across|through)|pass(?:es|ed|ing)? through) (?:the |a )?(?:sill|threshold|doorway|gate)\b"#,options:.regularExpression) != nil
    }
    // Named cast and a scripted audience occupy separate planes. The words
    // "crew" or "offscreen applause" alone never authorize another visible face.
    static func stagedAudience(_ stage:String)->Bool {
        let visible=#"(?i)\b(?:packed (?:audience|auditorium|house)|rows of spectators|seated (?:audience|spectators)|spectators lean forward|audience silhouettes|applauding audience)\b|座无虚席|坐满观众|满座观众|观众席坐满|观众剪影"#
        return stage.range(of:visible,options:.regularExpression) != nil
    }
    // A seat is a location, just as "from the audience side" is a direction.
    // Do not promote a location or an off-camera sound into additional actors.
    var seatingOnly:Bool {
        let scene=[framePrompt,handoff.beforeTransition,continuity?.position ?? ""].joined(separator:" ")
        return !Self.stagedAudience(scene) && scene.range(of:#"(?i)观众席|座席|\b(?:in the audience|audience rows|audience seating)\b"#,options:.regularExpression) != nil
    }
    static let audienceRule="观众仅作远处背景，座席与表演区分离，主体身份、面孔与衣着各自唯一。"
    var captureOnly:Reel {
        var copy=self
        copy.continuity?.next=""
        let parts=prompt.components(separatedBy:"\n对白：")
        let picture=SpeechTiming.performance(self).withoutOverlayCues.components(separatedBy:.newlines).map(\.shotText).filter{!$0.isEmpty}.joined(separator:"\n")
        copy.prompt=([picture]+parts.dropFirst()).joined(separator:"\n对白：")
        copy.beat?.purpose=beat?.purpose.shotText ?? ""
        copy.handoff=handoff.beforeTransition
        copy.lightingNote=lightingNote?.shotText
        copy.consistencyNote=consistencyNote?.shotText
        // Beat.cut is an editing cue. It often names a different subject or action.
        if copy.beat != nil {copy.beat?.cut=""}
        return copy
    }
    // Resolve a neutral prop pose only when the tagged opening and the
    // first action agree. Never rewrite a matched seam or a manual override.
    func openingClap(_ assets:[ArtItem])->ArtItem? {
        guard !tail,link?.transition != "continue",link?.transition != "match",
              let first=try? ShotCues.intervals(framePrompt,end:end).first,
              first.text.range(of:#"(?i)\b(?:slate|clapperboard)\s+(?:snaps|claps|closes)\s+shut|(?:场记板|打板器|场记牌)(?:\])?(?:随即|随后|迅速)?(?:拍合|合上|合拢)"#,options:.regularExpression) != nil
        else{return nil}
        let intro=(framePrompt as NSString).substring(to:first.marker.location)
        let slates=assets.filter{refs.contains($0.id) && StillRequest.raisedSlate($0,intro)}
        guard slates.count==1,let slate=slates.first,assetDetails?[slate.id]==nil else{return nil}
        return slate
    }
    func captureEntry(_ slate:ArtItem?)->String {
        let raw=link?.entry.shotText ?? ""
        guard let slate else{return raw}
        let name=NSRegularExpression.escapedPattern(for:slate.name)
        return raw.replacingOccurrences(of:"(^|[，,。；; ])("+name+")(?:的)?(?:两片|上下两片|上下板)?(?:合拢|合上|闭合)(?=$|[，,。；; ])",
                                        with:"$1$2拍杆张开",options:.regularExpression)
    }
    var hasTransfer:Bool {
        let text=[framePrompt,handoff.beforeTransition,continuity?.pose ?? ""].joined(separator:" ").lowercased()
        return ["递给","交给","交接","移交","接过","推回","取出","拿走","放回","hands over","passes the","hands the","slides the","takes the","picks up"].contains(where:text.contains)
    }
    var productionRisks:[String] {
        var risks=[String]()
        if hasTransfer {
            risks.append("交接动作，核对持物手、原位置和最后归属")
        }
        if let speechRisk {risks.append(speechRisk)}
        if framePrompt.lowercased().range(of:#"硬切|切至|切到|下一镜|cut to |next shot"#,options:.regularExpression) != nil {
            risks.append("画面提示含转场，请把下一镜内容单独安排")
        }
        let text=framePrompt.lowercased()
        let movements=["推镜","摇镜","拉远","环绕","跟拍","push-in","pull back","pan ","tilt ","orbit","tracking shot"]
        if movements.filter({text.contains($0)}).count>=3 {risks.append("运镜过多，优先保留主动作和落点")}
        return risks
    }
}
extension ArtItem {
    // Group labels come from a single asset, e.g. 六位师姐 or 一群旅客.
    var groupRole:Bool {
        guard kind=="角色" else{return false}
        return name.clean.hasSuffix("们") || name.clean.range(of:#"^(?:[2-9二两三四五六七八九十百][0-9一二三四五六七八九十百]*(?:名|位|个|人)|一群|一队|一众|多位|若干|群演|众人|人群|观众群)"#,options:.regularExpression) != nil
    }
    var castRule:String {
        groupRole ? "按群演名称所示人数分别站位，组内每人脸型与外观可辨，不复制同一张脸。":"每个角色的不同角度都代表同一身份，保持五官和指定衣着。"
    }
}

private extension String {
    var shotText:String {
        guard let marker=range(of:#"下(?:一)?镜(?:头)?[：:,，\s]|下集预告|切黑|转场至|切至|切到|(?:^|[.,;:\s])(?:hard cut|cut to|cut back to|next shot|next episode|fade to black)\b"#,options:[.regularExpression,.caseInsensitive]) else{return self}
        return String(self[..<marker.lowerBound]).clean
    }
    var beforeTransition:String {
        guard let marker=range(of:#"硬切|转场|下一镜|下镜|下集|本集结束|切至|切到|切入|切出|切回|切黑|切向|切换到|后切|再切|(?:^|[，,。；;、\s])(?:切(?!割|开|断|片|下|菜|成|缝)|接下镜|cut to\b|next shot\b)"#,options:[.regularExpression,.caseInsensitive]) else{return self}
        return String(self[..<marker.lowerBound]).clean
    }
}

struct ReferenceDecision {
    let owner:UUID
    let asset:UUID
    let reason:String
    let rule:String
    let kept:Bool
}

struct CaptureCheck {
    var decisions=[ReferenceDecision]()
    var inputCount=0
    var jointSummary:String {
        guard !decisions.isEmpty else{return ""}
        let lines=decisions.map{$0.reason+($0.kept ? " · 保留指定图，已补约束":" · 合并到角色图")}
        return (["参考图候选 \(inputCount) → \(refs.count) 张"]+lines).joined(separator:"\n")
    }
    func verifyDelivery(_ p:Project)throws {
        if p.mode=="参考图视频" {
            let offset=p.h3Writing?.roles.first=="prior" ? 1:0
            let paths=[p.picture].compactMap{$0}+(p.extraPictures ?? [])
            guard p.checkedReferences==refs.map(\.id),
                  p.h3Count==refs.count+offset,p.h3Count<=9,
                  Array(paths.dropFirst(offset))==refs.compactMap({$0.image?.path}),
                  let writing=p.h3Writing,
                  Array(writing.names.dropFirst(offset))==refs.map(\.name),
                  Array(writing.roles.dropFirst(offset))==refs.map(\.kind) else{
                throw Issue.shot("联合预检 · 图序、文件或角色标签不一致，请检查参考图绑定")
            }
        }
        guard !decisions.isEmpty else{return}
        let text=p.promptForVideo(0)
        for d in decisions {
            guard text.contains(d.rule) else{throw Issue.shot("联合预检 · 约束未送达，请核对提示词 · "+d.reason)}
            if p.mode=="参考图视频" {
                let ids=p.checkedReferences ?? []
                guard ids.contains(d.owner),ids.contains(d.asset)==d.kept
                else{throw Issue.shot("联合预检 · 参考图归属或图序变化，请检查绑定 · "+d.reason)}
            }
        }
    }
    var guide:String
    var prompt:String
    var refs:[ArtItem]
    var fixes:[String]
    var risks:[String]
    var blockers:[String]
    var cueAssets=[ArtItem]()
    var spoken=[H3Line]()
    var summary:String {
        [jointSummary.isEmpty ? nil:jointSummary,blockers.isEmpty ? nil:"待处理 · "+blockers.joined(separator:"，"),
         risks.isEmpty ? nil:"建议核对 · "+risks.joined(separator:"，"),
         fixes.isEmpty ? nil:"自动处理 · "+fixes.joined(separator:"，")].compactMap{$0}.joined(separator:"\n")
    }
    func validate()throws {
        if let first=blockers.first {throw Issue.shot("拍摄预检 · "+first)}
        for item in refs {
            guard let image=item.image,(try? GuideRecipe.pixels(image)) != nil else{throw Issue.shot("拍摄预检 · 「"+item.name+"」参考图无法读取，请重新绑定。")}
        }
    }

    // A face in a background plate can become an unwanted actor. Vision runs on
    // this Mac, never on cast sheets. A pinned input is never silently replaced.
    mutating func checkBackgrounds(_ shot:Reel,automatic:Bool)async throws {
        try validate()
        for item in refs where item.kind=="场景" || item.kind=="道具" {
            guard let file=item.image,await Self.hasFace(file) else{continue}
            try Task.checkCancellation()
            if automatic,!item.locked,shot.photo != item.id,shot.guideID==nil,refs.contains(where:{$0.kind=="角色"}) {
                refs.removeAll{$0.id==item.id}
                fixes.append("「"+item.name+"」检测到人脸，改用文字描述")
            }else{
                risks.append("「"+item.name+"」检测到人脸，请核对背景人物")
            }
        }
    }
    private static func hasFace(_ file:URL)async->Bool {
        guard let src=CGImageSourceCreateWithURL(file as CFURL,nil) else{return false}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:960]
        guard let cg=CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else{return false}
        let req=VNDetectFaceRectanglesRequest()
        do {try VNImageRequestHandler(cgImage:cg,options:[:]).perform([req])}catch{return false}
        return req.results?.contains{$0.confidence>=0.9 && $0.boundingBox.width>=0.055}==true
    }
}

extension Drama {
    // A supporting character in a prop's description is not an instruction to draw them.
    func standardBody(_ a:ArtItem)->String {
        if let prompt=structuredPropPrompt(a,level:0) {return prompt}
        if let role=a.pageRole,!a.usesCustomDrawing {return pagePrompt(a,role,level:0)}
        if let plan=propPlan(a),a.displayType==nil,a.separatesText || plan.stage>0 {return cleanPropPrompt(a,stage:min(2,plan.stage))}
        return a.legacyDevicePrompt ? automaticStandardPrompt(a):(a.drawingPrompt ?? automaticStandardPrompt(a))
    }
    func standardPrompt(_ a:ArtItem,fix:String?=nil,level:Int=0)->String {
        if let prompt=structuredPropPrompt(a,level:level) {return prompt}
        if let role=a.pageRole,!a.usesCustomDrawing {return pagePrompt(a,role,level:level)}
        if let plan=propPlan(a),a.displayType==nil,a.separatesText || plan.stage>0 {
            let redraw=level>0 ? "Redraw with precise structural edges and a clear silhouette. ":""
            let correction=lastCheck(a.id)?.textFailure==true ? "":(fix.map{$0+" "} ?? "")
            return redraw+correction+standardBody(a)
        }
        if animeProp(a),!a.usesCustomDrawing || level>0 {return propDrawing(a,level:level,fix:fix)}
        let body=standardBody(a)
        guard !body.clean.isEmpty else{return ""}
        return [portraitTarget(a)?.text,fix,body].compactMap{$0}.joined(separator:"\n")
    }
    func automaticStandardPrompt(_ original:ArtItem)->String {
        let a=original.generationDesign
        if let device=a.displayType {
            if animeProp(a) && !a.usesCustomDrawing {return propDrawing(a,level:0,fix:nil)}
            let shape=["智能手机","手机"].contains(device) ? "modern slim smartphone, rounded corners, narrow bezel, front view":""
            let ink=style.localizedCaseInsensitiveContains("cel animation") ? "Flat 2D cel shading, hand-inked outlines. No 3D render, no product photography. ":""
            let mode=a.displayDefault ?? .off
            let screen=mode == .off ? "Screen OFF, blank dark glass with a soft highlight. No UI, text, glyphs, numbers, logos, hands or people.":mode.layout+" Confine symbols to the screen. No lettering, digits, pseudo-text, labels, logos, hands or real people."+(mode.hasAvatar ? " Generic silhouette icon only.":"")
            return style+" "+ink+"One complete "+device+" "+shape+". "+a.deviceExterior+". Plain background, clear margins. "+screen
        }
        let human=["角色","造型"].contains(a.kind)
        let guide=human ? "Single portrait, full-length from crown to shoes, both feet visible with margin below, one standing person, one unobstructed face, front view, entire head and hair visible, relaxed arms, empty hands. Plain background, clean contours, natural anatomy. No panels, reflections or collage. ":"Production design reference, no humans. "
        if let species=a.fauna {return "Single animal, natural full body, species-accurate limbs and proportions, one clear silhouette, plain background, no human anatomy or typography. "+species+" "+a.detail}
        if a.groupRole {return "Group cast reference, one frame, distinct individuals in the specified group, natural spacing, no repeated faces. No text. "+isolatedAsset(a,allowing:[a.name]).line}
        var subject=isolatedAsset(a.neutral,allowing:human ? [a.name]:[])
        if human {
            let actions=["手持","拿着","怀抱","抱着","紧抱","拎着","取出","取小","举起","按住","手里","撑伞","握着","递给","伸手","转身"]
            subject.detail=subject.detail.components(separatedBy:CharacterSet(charactersIn:"，；。\n")).filter{part in
                !actions.contains(where:part.contains)
            }.joined(separator:"，")
        }
        let line=subject.line
        if a.kind=="场景" {
            let plate=isolatedAsset(a.emptyPlate,allowing:[])
            let stage=platePlan(a)?.stage ?? 0
            let repair=stage>=2 ? "Focus on the architectural layout, plain continuous wall surfaces and empty furniture. Omit decorative panels. ":stage==1 ? "Bare matte surfaces, undecorated walls, solid single-color display surfaces. ":""

            var times=Set<SetLight>()
            for e in parts.indices {
                for i in parts[e].shots.indices {
                    let r=parts[e].shots[i]
                    guard r.included,r.refs.contains(a.id),r.sharedSet==nil || r.sharedSet==a.id else{continue}
                    if let light=lighting(e,i) {times.insert(light)}
                }
            }
            let light=SetLight.detect(a.designValue("时段")) ?? SetLight.detect(a.name) ?? (times.count==1 ? times.first:nil)
            let neutral="Neutral spatial reference for spatial layout, no fixed time of day."
            let styleGuide=(light ?? .night).resolve(style)
            let space="Empty set, eye-level establishing view, straight architectural lines, natural perspective. Keep landmarks, entrances and fixed furnishings in their stated spatial relationship. No people, no lettering. No text. "
            let lighting=light?.instruction ?? (a.designValue("时段").clean.isEmpty ? neutral:"Follow the specified time and light direction.")
            let layout=stage>=2 ? plate.detail.replacingOccurrences(of:"素色空白展示面",with:"素墙"):plate.detail
            let subjectName=(a.name.contains("剧场") || layout.contains("舞台台口")) ? "Theater auditorium, stage facing rows of empty seats. ":a.name+" "
            if a.detachedPaper {
                let base=a.name.contains("院") ? "An unoccupied courtyard, open central floor, walls and entrance visible. ":subjectName
                let framing=stage==0 ? "Wide architectural view. ":stage==1 ? "Elevated wide angle, empty foreground and bare surfaces. ":"Frame the perimeter and entrance from across the empty floor. Plain uninterrupted walls. "
                return base+framing+"Bare architecture and fixed furniture only. Clean unmarked surfaces. "+lighting+" "+layout+" "+styleGuide
            }
            return repair+subjectName+a.setRequirements+space+styleGuide+" "+lighting+" "+layout
        }
        if a.kind=="道具" {
            return line+" "+style+" Complete subject centered with clear margins on a plain neutral background. Soft diffuse studio light, faint contact shadow. Show material grain, joints and exact scale relationships. Preserve asymmetrical markings on the object’s specified side. No people, no labels, no collage. No text. "
        }
        let wardrobe=human && line.contains("交领") ? " 交领必须左右斜襟交叠成 Y 字，保留腰带和衣裙层次，禁止现代立领排扣。":""
        let cleanLook=a.appearance.temporary.isEmpty ? "":" Neutral clean baseline before story events. Use only the specified permanent accessories. Keep hair, face and clothing free of incidental debris."
        let cut=human && a.drawingPrompt==nil && subject.requiresBuzzCut
            ? " Mandatory haircut: very short uniform buzz cut, 3 mm clipped hair across crown and sides, natural visible hairline, entire forehead exposed. No fringe, no bangs or long front strands. ":""
        let consistency=human ? "Keep the same facial landmarks, hair silhouette, garment layers, seams, fasteners, color blocks and accessory placement in every view. ":""
        return guide+cut+consistency+"No text. "+(human ? "":style+" ")+line+wardrobe+cleanLook
    }
    func isolatedAsset(_ a:ArtItem,allowing cast:[String])->ArtItem {
        guard !a.detail.isEmpty else{return a}
        var item=a
        let other=art.filter{$0.kind=="角色" && $0.name.clean.count>=2 && !cast.contains($0.name) && !a.name.contains($0.name)}
        let names=other.map(\.name).filter{name in !cast.contains(where:{$0.contains(name)}) && a.detail.contains(name)}
        let plate=a.kind=="场景" || a.kind=="道具"
        if plate || !names.isEmpty {
            let changes=["次日","翌日","随后","后又","后在","镜头切","切到","切至","播报","弹出","发来","下一镜","手递","接过","放在","交给","递给","按亮","打开后","门被推开"]
            item.detail=a.detail.components(separatedBy:CharacterSet(charactersIn:"，,；;。\n")).filter{clause in
                !names.contains(where:clause.contains) && (!plate || !changes.contains(where:clause.contains))
            }.joined(separator:"，")
        }
        return item
    }

    func captureCheck(_ e:Int,_ i:Int)->CaptureCheck {
        let source=parts[e].shots[i],r=source.captureOnly
        let people=identity(r),cast=people.map(\.name)
        var fixes=[String](),risks=r.productionRisks,blockers=[String]()
        if let mid=r.middleGuide,mid.index<=r.start || mid.index>=r.end-1 {blockers.append("中间关键帧超出本镜剪辑范围，请重新定位。")}
        if r.framePrompt.clean.isEmpty {blockers.append("请先填写本镜的画面或动作提示词")}
        if source.framePrompt != source.framePrompt.withoutOverlayCues {fixes.append("字幕叠加指令留在原稿")}
        let performance=SpeechTiming.performance(source)
        if source.framePrompt != performance {fixes.append("从喊停后的静场留出发问时间，保持画外回复与收尾时刻")}
        if performance.withoutOverlayCues != r.framePrompt {
            fixes.append("移出画面中的转场指令")
        }
        if i==0 && e>0 && (!parts[e-1].ending.isEmpty || previous(e,i) != nil) {fixes.append("隔离上集剧情")}
        if source.exitText != r.exitText || !(source.beat?.cut ?? "").isEmpty {fixes.append("分离下一镜指令")}
        let prev=continuitySource(e,i)
        var prior=""
        if let prev,i>0,r.link?.transition != "match",Set(identity(prev).map(\.id))==Set(people.map(\.id)),!cutBetween(prev,source) {
            var pose=prev.continuity
            pose?.next="";pose?.emotion=""
            if let line=pose?.line,!line.isEmpty {prior="仅作起始姿态参考 · "+line}
        }
        let dressed=activeGuide(r).flatMap(costume)
        let originals=visualAssets(r)
        let assets=originals.map{a in
            let subject=dressed.flatMap{$0.id==a.id ? $0:nil} ?? a
            let design=subject.generationDesign
            if design.detail != subject.detail,r.assetDetails?[a.id]==nil {
                fixes.append("已隔离旧质检中的错误外观 · "+a.name)
            }
            var local=r.forThisShot(design.neutral)
            if a.pageRole != nil {return local}
            if r.assetDetails?[a.id]==nil {
                var scoped=scopedDetail(local.detail,for:r)
                if a.kind=="道具" || a.kind=="场景" {
                    // A shared asset often describes its entire arc. Movement belongs to this shot's timed cues.
                    let actions=["随镜头","入镜","倒平","落下","落在","打转","拨倒","转动的","推到","叠化","从中取出","抱住","交到","被拿","随后","逐渐"]
                    let clauses=scoped.components(separatedBy:CharacterSet(charactersIn:"，,；;。\n"))
                    let kept=clauses.filter{line in
                        !actions.contains(where:line.contains) && line.range(of:#"在.+(打开|取出|放下|举起|合上)"#,options:.regularExpression)==nil
                    }
                    if kept.count != clauses.count {scoped=kept.filter{!$0.clean.isEmpty}.joined(separator:"，")}
                }
                if scoped != local.detail {fixes.append("隔离跨场景描述 · "+a.name);local.detail=scoped}
            }
            return isolatedAsset(local,allowing:a.kind=="场景" ? []:cast)
        }
        if r.hasTransfer {
            risks.removeAll{$0.hasPrefix("交接动作")}
            if r.continuity?.pose.clean.isEmpty != false && r.handoff.clean.isEmpty {
                risks.append("交接动作缺少结束姿态，请确认最后持有人")
            }else{fixes.append("固定交接顺序与落点")}
        }
        var refs=source.firstFrame==nil ? pictures(source):[]
        let actors=refs.filter{$0.kind=="角色"}
        let actorURLs=actors.compactMap{$0.image?.standardizedFileURL}
        if Set(actorURLs).count<actorURLs.count {blockers.append("多位角色共用同一张标准图，请分别绑定")}
        if r.firstFrame != nil && r.tail {blockers.append("指定首帧与上一镜尾帧冲突")}
        if !Set(r.refs).isSubset(of:Set(art.map(\.id))) {blockers.append("存在已移除的资产，请重新关联")}

        if lockCast==true {
            let missing=people.filter{$0.needsStandard}.map(\.name)
            if !missing.isEmpty {risks.append("待补标准图 "+missing.joined(separator:"、"))}
        }
        if r.tail && r.autoTail != true && (prev.map{cutBetween($0,source)} ?? false) {risks.append("手选尾帧跨转场，请确认接续")}
        let ids=Set(people.map(\.id))
        let foreign=art.filter{a in
            a.kind=="角色" && !ids.contains(a.id) && a.name.clean.count>=2 && !cast.contains(where:{$0.contains(a.name)}) &&
            r.mentionsOnScreen(a.name)
        }
        if !foreign.isEmpty {risks.append("未绑定的角色名 "+foreign.map(\.name).joined(separator:"、"))}
        let absent=Set(missingCostumeCast(r).map(\.name)).sorted()
        if !absent.isEmpty {
            blockers.append(absent.joined(separator:"、")+"有出镜动作却只绑定了造型。请补绑角色后复检。")
        }
        let props=assets.filter{$0.kind=="道具"}.map(\.name)
        let names=cast.joined(separator:"、")
        var rules=displayInstructions(r)
        if let inset=DisplayInsert(r,assets) {rules.append(inset.video)}
        let clap=r.openingClap(assets)
        if let clap {
            rules.append("第 0 帧"+clap.name+"拍杆与板身清楚分开。随后在画内看见拍杆落下接触板身，拍合后继续原动作。")
            fixes.append("同步场记板初态和拍合顺序 · "+clap.name)
        }
        if people.count==1,r.framePrompt.range(of:#"(?i)live close-up of (?:her|his|their) face mirrors|实时同步(?:显示|特写)|同步显示.{0,10}表情"#,options:.regularExpression) != nil,
           assets.contains(where:{$0.kind=="道具" && ["大屏幕","大屏","监视器"].contains(where:$0.name.hasSuffix) && $0.detail.contains("实时")}) {
            rules.append("Once live, the display is a silent crop of the same frame. Mirror the single performer's gaze, head and lips frame for frame through the final turn.")
            if r.framePrompt.lowercased().contains("pulls back to a medium-wide") {
                rules.append("Continuous pullback to a medium-wide view. Keep the performer and the whole display in frame. Only the inset shows a close-up.")
                if r.framePrompt.contains("half-seated"),r.framePrompt.contains("cushions"),assets.contains(where:{$0.kind=="道具" && $0.name.contains("软垫")}) {
                    rules.append("Keep the seat and cushions visible below the performer's hips to the very last frame. Leave space below the cushions.")
                }
            }
        }
        if let pullback=PairPullback(r) {rules.append(pullback.video)}
        let lipGuide=talkingGuide(r)
        if !lipGuide.isEmpty {rules.append(lipGuide)}
        let changing=PropSurface.sequence(assets,r.framePrompt)
        if !props.isEmpty {
            rules.append(PropSurface.shared)
            for a in assets where !a.surfaceRule.isEmpty {
                if changing && a.boundVolume {
                    rules.append("同一册，先合拢，再翻正文。"+PropSurface.lines+"仅在指认时露出指定小幅插图。")
                    refs.removeAll{$0.id==a.id}
                    fixes.append("隔离翻页前后的插图参考 · "+a.name)
                }else{rules.append(a.name+" · "+a.surfaceRule)}
            }
        }
        if !exclusionLine.isEmpty {rules.append(exclusionLine)}
        let audience=Reel.stagedAudience(r.framePrompt)
        if audience {
            rules.append("空场参考仅约束空间。观众按本镜要求坐在背景座席，不占台上角色名额。独立海报按道具参考呈现。")
        }
        if !people.isEmpty,r.seatingOnly,!people.contains(where:\.groupRole) {
            rules.append("座席只表示场地位置，除本镜点名的人物外其余座位空置。拉远只扩展同一空间，前后景中每位角色全程只有一个身体和一张脸。")
        }
        if let group=people.first(where:\.groupRole) {
            rules.append("本镜出镜名单 · "+names+"。"+group.castRule)
            fixes.append("按群演设定分配人数")
        }else if audience && !cast.isEmpty {
            rules.append("表演区仅限 "+names+" 各一次。"+Reel.audienceRule)
        }else if cast.count>1 {
            rules.append("本镜仅限 \(cast.count) 位角色各出现一次 · "+names+"。"+people[0].castRule)
        }
        if !props.isEmpty && (cast.count>1 || r.actionBeat || r.hasTransfer) {
            rules.append("按本镜设定保持"+props.joined(separator:"、")+"的数量和归属。交接时沿同一轨迹移动，原位置不留副本。")
        }
        if !props.isEmpty && (cast.count>1 || r.actionBeat || r.hasTransfer),let pose=r.continuity?.pose.clean,!pose.isEmpty {
            rules.append("最后收势才呈现「"+pose+"」。按原动作依次完成，保持手和物体接触点可见。")
        }
        if r.hasTransfer {
            rules.append("只按原动作次序呈现交接，每次移交结束再开始下一次。接触点和持物手保持可见，镜头稳定，落点短暂停留。")
        }
        if let plan=r.qcRepair {
            if plan.motionRound==nil && !actors.isEmpty && !plan.board && smartDispatch && (plan.defects.contains(.cast) || plan.defects.contains(.identity) || plan.useTarget) {
                let count=refs.count
                let sets=refs.filter{r.needsEntranceSet($0)}
                let entrance=sets.count==1 ? sets.first?.id:nil
                refs.removeAll{$0.kind=="场景" && !$0.locked && r.photo != $0.id && r.guideID==nil && r.sharedSet != $0.id && $0.id != entrance}
                if entrance != nil {
                    fixes.append("保留出入动作所需的门槛和布景")
                    rules.append("按场景图固定出入口与地面的相对位置，开合状态按当前动作。人物过门时拍清双脚与门槛的相对位置变化，保持原有顺序和方向。")
                }
                if refs.count<count {fixes.append("减少背景参考，保留人物和道具")}
            }
            if plan.motionRound==nil && smartDispatch && r.photo==nil && r.guideID==nil {
                refs=actors+refs.filter{$0.kind != "角色"}
            }
            let note=scopedDetail(plan.guidance(r,cast:cast,props:props),for:r)
            let cleaned=isolatedAsset(ArtItem(detail:note),allowing:cast)
            rules.append(cleaned.detail)
            if plan.useTarget,let prior=continuitySource(e,i),let pose=prior.continuity,plan.secondPart != true {
                rules.append("起始状态仅继承上镜已有的相对位置和手持物，允许改变景别。接触前道具保持原位置，静止物件不提前运动。"+scopedDetail(pose.position+" "+pose.pose,for:r))
            }
        }
        let before=refs.count
        var decisions=[ReferenceDecision]()
        for item in assets where item.kind=="道具" && !item.name.clean.isEmpty {
            if let count=item.objectCount,let conflict=item.conflictingQuantity(r.framePrompt,expected:count) {
                blockers.append("「"+item.name+"」资产数量为 "+String(count)+"，本镜写了「"+conflict+"」。请统一分镜数量或绑定对应版本。")
            }
        }
        refs=consolidateReferences(r,refs,rules:&rules,decisions:&decisions,risks:&risks,blockers:&blockers)
        if refs.count+(r.tail ? 1:0)>9 {blockers.append("参考图超过九张，请减少辅助图或拆镜")}
        refs=refs.map{ref in
            var copy=ref
            if let item=assets.first(where:{$0.id==ref.id}) {copy.detail=item.detail}
            return copy
        }
        if refs.contains(where:{$0.kind=="场景"}) {
            rules.append("布景图用于空间布局，灯光、天气与窗外时段以本镜为准。")
        }
        if let set=r.sharedSet,let item=refs.first(where:{$0.id==set}) {
            rules.append("以「"+item.name+"」为同一布景，保持门窗与工作面位置、主光方向，仅调整取景。")
            fixes.append("共用场景图 · "+item.name)
        }
        if let light=lighting(e,i),light != .day {fixes.append("按场次校正光线 · "+light.rawValue)}
        if let link=r.link,link.valid {
            let entry=r.captureEntry(clap)
            let outside=art.contains{a in
                a.kind=="角色" && !ids.contains(a.id) && a.name.count>=2 && entry.contains(a.name) && !cast.contains(where:{$0.contains(a.name)})
            }
            if outside {risks.append("入镜状态出现未绑定角色，已按本镜名单隔离")}
            else if !entry.isEmpty {rules.append("本镜初态 · "+entry)}
        }
        if r.tail {rules.append("从上一镜已到达的位置接着动作，不退回原位，不重新演一遍。")}
        var body=[captureLook(e,i),r.scene]+rules
        body += assets.map{a in
            if a.id==clap?.id {
                let detail=a.detail.replacingOccurrences(of:#"【基准状态】(?:两片)?(?:合上|合拢|闭合)(?=[，,。；;【\n]|$)"#,with:"【起始状态】拍杆张开",options:.regularExpression)
                return a.kind+" "+a.name+" · "+detail
            }
            return changing && a.boundVolume ? "指认时的小幅插图设定 · "+a.detail:a.line
        }
        if !prior.isEmpty {body.append(prior)}
        if !r.exitText.isEmpty {body.append("仅本镜收势 · "+r.exitText)}
        body += [sceneGuide(e,i,capture:true),filmGuide(r,capture:true)]
        let basePrompt=sceneLock==true ? r.framePrompt:r.prompt
        var prompt=changing ? PropSurface.normalize(basePrompt):basePrompt
        // Scoping a prop for display can remove its structural quantity.
        // Use the same bound, per-shot design that drives guide review.
        if let allocation=GroupAllocation(r.framePrompt,assets:originals.map{r.forThisShot($0)}) {
            prompt=allocation.normalized(prompt)
            body.insert("队列出现时执行："+allocation.rule,at:2)
            fixes.append("群像与成组道具按总数逐人分配")
        }
        do {
            _=try ShotCues.render(prompt,assets:assets,refs:refs,offset:r.tail ? 1:0,end:r.end)
        }catch let issue as Issue {blockers.append(issue.text)}
        catch {blockers.append("资产引用或分时标记无效")}
        for item in assets where !refs.contains(where:{$0.id==item.id}) &&
            (prompt.contains("@["+item.kind+"｜"+item.name.clean+"]") ||
             (prompt.contains("@["+item.name.clean+"]") && (try? ShotCues.resolve(item.name.clean,assets:assets))?.id==item.id)) {
            if !decisions.contains(where:{$0.asset==item.id && !$0.kept}) {
                risks.append(item.name+" 暂无本镜输入图，仅使用文字")
            }
        }
        if alignSpeech==true {
            let cues=SpeechTiming.cueIssues(r,art)
            if !cues.missing.isEmpty {risks.append("口型时段待核对 · "+cues.missing.joined(separator:"、")+" · 在动作段标明说话人和开口时间，画外音可忽略")}
            for line in cues.short {risks.append(line+" · 建议提前开口或延长镜头")}
        }
        return CaptureCheck(decisions:decisions,inputCount:before,guide:body.filter{!$0.clean.isEmpty}.joined(separator:"\n"),prompt:prompt,refs:refs,fixes:fixes,risks:risks,blockers:blockers,cueAssets:assets,spoken:h3Lines(r))
    }
}

extension Project {
    // When a legacy job timed out before submission, refresh the inputs on the
    // original job only. Any trace of a submission freezes its previous settings.
    var canRefreshCapture:Bool {
        !completed && cursor==0 && shots.count==1 && receipt==nil && workflowCalls==nil &&
        videoToken==nil && confirmedFailure==nil && boardReady != true && api==nil &&
        revision==nil && dispatchInfo==nil && qcRepair==nil && checkedReferences==nil &&
        directorKey != nil && png != true
    }
    mutating func refreshCapture(_ book:Drama,_ e:Int,_ i:Int)async throws {
        guard canRefreshCapture,directorKey==book.fingerprint(e,i) else{return}
        let (book,i)=try book.renderStage(e,i)
        let shot=book.parts[e].shots[i]
        try book.checkIdentity(shot)
        var check=book.captureCheck(e,i)
        if mode != "参考图视频" {check.refs=[]}
        try await check.checkBackgrounds(shot,automatic:book.smartDispatch)
        let anchor=shot.tail || shot.firstFrame != nil ? picture.map(URL.init(fileURLWithPath:)):nil
        if let anchor {_=try GuideRecipe.pixels(anchor)}
        try applyCapture(check,shot,anchor:anchor)
    }
    mutating func applyCapture(_ check:CaptureCheck,_ shot:Reel,anchor:URL?)throws {
        middleGuide=shot.middleGuide
        var tags=[String](),paths=[String]()
        if let anchor {
            paths.append(anchor.path)
            if shot.tail && !check.refs.isEmpty {
                tags.append("Prior final frame. Match pose, gaze, screen direction, wardrobe and prop placement at the opening. Continue motion without replaying the previous action. Follow the new camera framing.")
            }
        }
        for item in check.refs {
            guard let path=item.image?.path else{throw Issue("缺少参考图 · "+item.name)}
            paths.append(path);tags.append(item.line)
        }
        guard paths.count<=9,(!shot.tail && shot.firstFrame==nil) || anchor != nil,
              mode != "参考图视频" || (!tags.isEmpty && paths.count==tags.count) else{
            throw Issue("拍摄预检 · 请核对首帧和参考图，合计最多 9 张。")
        }
        picture=paths.first
        extraPictures=paths.count>1 ? Array(paths.dropFirst()):nil
        remoteImage=nil;remotePictures=nil
        let labels=tags.enumerated().map{"<Picture \($0.offset+1)> "+$0.element}
        let timed=try ShotCues.render(check.prompt,assets:check.cueAssets,refs:check.refs,offset:anchor==nil ? 0:1,end:shot.end)
        var roles=check.refs.map(\.kind)
        if anchor != nil && mode=="参考图视频" {roles.insert("prior",at:0)}
        h3Writing=H3Writing(end:shot.end,roles:roles,names:(roles.first=="prior" ? [""]:[])+check.refs.map(\.name),prefix:labels.isEmpty ? "":labels.joined(separator:"\n")+"\n",cleanPicture:true)
        h3Writing?.standardMandarin=true
        h3Writing?.normalizeVoiceDirections=true
        if shot.speechLines.contains(where:SpeechTiming.offscreen) {
            h3Writing?.separateBackgroundCues=true
        }
        if check.spoken.isEmpty && shot.caption.clean.isEmpty {h3Writing?.ambienceOnly=true}
        if anchor != nil,shot.lastFrame != nil,H3Writing.holdsEmbrace(check.prompt) {
            h3Writing?.sustainEmbrace=true
        }
        if !check.spoken.isEmpty {h3Writing?.dialogue=check.spoken}
        if check.spoken.count>1 {h3Writing?.guardDialogueWindows=true}
        shots=[(labels+[timed]).joined(separator:"\n")]
        visualGuide=([shot.repair,check.guide].compactMap{$0}).joined(separator:"\n")
        qcRepair=shot.qcRepair
        checkedReferences=check.refs.map(\.id)
        try check.verifyDelivery(self)
        captureNotes=check.summary.isEmpty ? nil:check.summary
    }
}

// Only first takes with a recorded verdict count. Manual approval and unreviewed
// takes must not improve the first-pass measurement.
struct QualityTotals {
    var reviewed=0,passed=0,repaired=0
    var counts=[VisualIssue:Int]()
    init(_ parts:ArraySlice<Chapter>) {
        for part in parts {
            for r in part.shots where r.included {
                guard let report=r.takes.first?.inspection else{continue}
                reviewed+=1
                if report.approved {passed+=1}
                for kind in report.defects {counts[kind,default:0]+=1}
                if r.takes.contains(where:{$0.qcRepair != nil && $0.actualSteps==8 && $0.inspection?.approved==true}) {repaired+=1}
            }
        }
    }
    var summary:String {
        guard reviewed>0 else{return ""}
        let frequent=VisualIssue.allCases.filter{counts[$0] != nil}.sorted{counts[$0,default:0]>counts[$1,default:0]}.prefix(3)
        let problems=frequent.map{$0.label+" "+String(counts[$0,default:0])}.joined(separator:"、")
        return "首拍质检通过 \(passed)/\(reviewed) 镜 · 8 步修复通过 \(repaired) 镜"+(problems.isEmpty ? "":" · 常见问题 "+problems)
    }
}

// Human-readable references survive changes to the order of the uploaded files.
// Percent cues are relative to the generated shot, before any editorial trim.
enum ShotCues {
    static let instruction=H3Writing.direction+"\n"+ArtItem.emphasisRule+"\n临时造型遵循本集原文和动作时序：起始状态写在 frame，变化发生于 motion，结束状态写在 handoff 和 continuity.pose。仅在原文连贯且未解除时延续至下一镜，跨时空或清理换装后重置。逐人标明，不把临时附着物转给其他角色。分时出场规则：frame 仅写开场可见内容。frame 和 motion 引用本镜资产时使用 @[资产原名]（方括号内严格照抄资产名，不加类型，不用图片序号），其余照常用英文。仅在有先后入场、道具交接或动作分期时，在 motion 内按剧情划分连续时间段，用 [0%] 起始，随后用递增的整数百分比标记变化点，例如 [0%] ... [35%] ... [80%] ... 。禁止写 [100%]，最后一个动作（包括淡黑、音效）必须提前开始，留足时长，不写结束标记。明确谁先不在画面、何时从哪入画或离开、物件由谁持有和交接完成后归谁，布景持续到何时。每段写明景别或运镜、人物方位、可见动作与落点，交接时固定左右手及件数。结尾保持下一段能接上的姿势。连续运镜不硬切，无明显变化无需拆段。只写原文已有事件，不提前展示后段人物和物件。"
    static func matches(_ pattern:String,_ text:String)->[NSTextCheckingResult] {
        guard let regex=try? NSRegularExpression(pattern:pattern) else{return []}
        return regex.matches(in:text,range:NSRange(text.startIndex...,in:text))
    }
    static func plain(_ text:String)->String {
        text.replacingOccurrences(of:#"@\[([^\]\n]+)\]"#,with:"$1",options:.regularExpression)
    }
    static func tag(_ item:ArtItem,assets:[ArtItem])->String {
        let name=item.name.clean
        return "@["+(assets.contains{$0.id != item.id && $0.name.clean==name} ? item.kind+"｜":"")+name+"]"
    }
    static func resolve(_ token:String,assets:[ArtItem])throws->ArtItem {
        let matches=assets.filter{$0.name.clean==token}
        if matches.count==1 {return matches[0]}
        if matches.isEmpty {
            let typed=assets.filter{$0.kind+"｜"+$0.name.clean==token}
            if typed.count==1 {return typed[0]}
        }
        // A wardrobe asset describes its actor. Legacy unqualified mentions refer to the actor.
        if matches.count==2,let actor=matches.first(where:{$0.kind=="角色"}),matches.contains(where:{$0.kind=="造型"}) {return actor}
        throw Issue("「"+token+"」未绑定或有重名，请在本镜重新选择唯一资产。")
    }
    static func render(_ text:String,assets:[ArtItem],refs:[ArtItem],offset:Int,end:Int)throws->String {
        let split=text.components(separatedBy:"\n对白：")
        var result=split[0]
        let ns=result as NSString
        let tags=matches(#"@\[([^\[\]\n]+)\]"#,result)
        guard tags.count==result.components(separatedBy:"@[").count-1 else{throw Issue("请补全资产引用，如 @[沈绫]")}
        if result.range(of:#"(?i)<picture\s*\d+>"#,options:.regularExpression) != nil {
            throw Issue("请用 @ 菜单选择资产，图片编号会随本镜参考图变化。")
        }
        for tag in tags.reversed(){
            let token=ns.substring(with:tag.range(at:1)).clean
            let item=try resolve(token,assets:assets)
            let name=PropSurface.sequence(assets,text) && item.boundVolume ? String(item.name.prefix(while:{$0 != "·"})):item.name.clean
            let label=refs.firstIndex(where:{$0.id==item.id}).map{"<Picture \($0+offset+1)> "} ?? ""
            result=(result as NSString).replacingCharacters(in:tag.range,with:label+name)
        }
        let cues=try intervals(result,end:end)
        for part in cues.reversed(){
            result=(result as NSString).replacingCharacters(in:part.marker,with:"["+part.clock+"]")
        }
        if !cues.isEmpty {result="Follow the intervals in order. Reference images define appearance only. Do not reveal later arrivals or props before their entrance.\n"+result}
        return ([result]+split.dropFirst()).joined(separator:"\n对白：")
    }
}

extension ShotCues {
    struct Interval {
        let marker:NSRange
        let span:Range<Int>
        let text:String
        var clock:String {
            func seconds(_ f:Int)->String {String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),Double(f)/24)}
            return seconds(span.lowerBound)+"s–"+seconds(span.upperBound)+"s"
        }
    }
    static func intervals(_ value:String,end:Int)throws->[Interval] {
        let raw=value as NSString
        let cues=matches(#"\[([0-9]{1,3})%\]"#,value)
        guard cues.count==matches(#"\[[^\]\n]*[%％]\]"#,value).count else{throw Issue("分段标记请使用 [0%] 到 [99%] 的整数。")}
        var last=end,parts=[Interval]()
        for (i,cue) in cues.enumerated().reversed(){
            let pct=Int(raw.substring(with:cue.range(at:1))) ?? 100
            let start=Int((Double(end)*Double(pct)/100).rounded())
            let next=i+1<cues.count ? cues[i+1].range.location:raw.length
            let after=NSMaxRange(cue.range)
            let body=raw.substring(with:NSRange(location:after,length:next-after)).clean
            if pct==100 {throw Issue("[100%] 已是镜头结束，最后一段没有时长。请将动作提前到上一段之后、镜头结束之前。")}
            guard pct<100,(i>0 || pct==0),start<last,!body.isEmpty else{
                throw Issue("动作分段须从 [0%] 开始，按时间递增且每段都有动作，不能超出本镜。")
            }
            parts.append(Interval(marker:cue.range,span:start..<last,text:body))
            last=start
        }
        return parts.reversed()
    }

    // Keep the existing frame budget. Reserve both sides of transitions, then
    // distribute any remaining samples over the largest gaps in the cut.
    static func samples(_ cut:Range<Int>,shot:Reel?,prior:Bool)->[Int] {
        guard !cut.isEmpty else{return []}
        let count=cut.count>240 ? 9:5
        let first=cut.lowerBound,last=cut.upperBound-1
        var fixed:Set<Int>=[first,last]
        if prior && cut.count>24 {fixed.insert(first+12);fixed.insert(last-12)}
        let fallback=fixed.union((0..<count).map{first+(cut.count-1)*$0/(count-1)})
        guard let shot else{return fallback.sorted()}
        let cues=(try? intervals(shot.captureOnly.framePrompt,end:shot.end)) ?? []
        let changes=cues.dropFirst().map{$0.span.lowerBound}.filter{cut.contains($0)}
        let mid=shot.middleGuide?.index
        let pins=shot.media?.motionIndices ?? []
        guard !changes.isEmpty || mid != nil || !pins.isEmpty else{return fallback.sorted()}
        let limit=fallback.count
        if let seam=shot.media?.qcRepair?.splitAt,cut.contains(seam),cut.contains(seam-1) {
            fixed.insert(seam-1);fixed.insert(seam)
        }
        if let mid,cut.contains(mid),fixed.count<limit {fixed.insert(mid)}
        for pin in pins where cut.contains(pin) && fixed.count<limit {fixed.insert(pin)}
        // Keep previously scheduled evidence (including speech and joins).
        // The phase during a page turn is otherwise invisible between endpoints.
        let turning=PropSurface.PageTurn.timed(cues)
        var remaining=changes
        while fixed.count<limit && !remaining.isEmpty {
            func distance(_ x:Int)->Int {fixed.map{abs(x-$0)}.min() ?? 0}
            let index=remaining.indices.max{distance(remaining[$0])<distance(remaining[$1])}!
            let boundary=remaining.remove(at:index)
            for t in [boundary+3,boundary-3] where cut.contains(t) && fixed.count<limit {fixed.insert(t)}
        }
        while fixed.count<limit {
            let sorted=fixed.sorted()
            guard let gap=zip(sorted,sorted.dropFirst()).max(by:{$0.1-$0.0<$1.1-$1.0}),gap.1-gap.0>1 else{break}
            fixed.insert((gap.0+gap.1)/2)
        }
        if let turning,turning.count>=6 {
            let middle=turning.lowerBound+turning.count/2
            if cut.contains(middle),!fixed.contains(where:{abs($0-middle)<=2}) {fixed.insert(middle)}
        }
        return fixed.sorted()
    }
}

// A projection of the source text. Keep the original for edits, saved jobs and history.
struct AppearanceLayers {
    let base:String
    let temporary:String
    static let eventPattern=try! NSRegularExpression(pattern:#"(?:^(?:随后|之后|后来|此时|此刻|刚刚|一度|临时状态|特写见|镜头中|倒在|倒卧|摔倒|跪在|曾亮出)|(?:受伤|落水|淋雨|摔倒|砸落|掉落|打斗|交手|爆炸|跌倒|变身|遇袭|战斗|救人|换装|被救|跌落|落地|冲出|醒来)后|(?:发间|发梢|头发|头顶|身上|衣服|脸上|衣摆|袖口|肩头|裙摆|额头|脸颊|衣襟|头上|发上).{0,6}(?:粘|沾|被压|挂满|淋湿|溅上|染上|渗出|浸透|落满|洒满)|(?:满脸|满头|一脸|满身|浑身|全身)(?:的)?(?:假?桃花|花瓣|灰(?!发|白发|色)|泥|尘|汗|血|水渍|湿透)|(?:衣摆|衣角|裙摆)被|(?:雨水|汗水|鲜血|泥水).{0,5}(?:打湿|浸湿|溅|染|沾)|^后(?:满|沾|换|受伤|放下|披上|摘下)|^(?:雨中|战后|片场状态|雨棚场|在屏幕中).*(?:湿|粘|沾|举|揉|压|伤)|^(?:淋湿|浑身湿透|湿透|嘴角流血|(?:眼睛|双眼)(?:亮得|含泪|泛红)|举起|摆起|半跪|单膝跪地|跌坐|放下|持.{1,8}(?:守门|冲锋)|负责.*直播))"#)
    init(_ a:ArtItem){
        let raw=a.detail
        guard ["角色","造型"].contains(a.kind),!a.groupRole,!raw.isEmpty else{base=raw;temporary="";return}
        let prefix=[a.name+"：",a.name+":"].first{raw.hasPrefix($0)} ?? ""
        let content=String(raw.dropFirst(prefix.count))
        var stable=[String](),notes=[String](),marked=false
        for part in content.components(separatedBy:CharacterSet(charactersIn:"；;。\n")){
            var text=part.clean
            guard !text.isEmpty else{continue}
            if text.hasPrefix("【基础】"){
                marked=true;stable.append(String(text.dropFirst(4)));continue
            }
            if text.hasPrefix("【临时】"){
                marked=true;notes.append(String(text.dropFirst(4)));continue
            }
            if text.hasPrefix("临时状态："){text=String(text.dropFirst(5));marked=true;notes.append(text);continue}
            if let speech=text.range(of:#"(?:说道?|喊道?|答道?)[“「][^”」]*[”」]"#,options:.regularExpression){
                notes.append(String(text[speech]));text.removeSubrange(speech)
            }
            text=text.replacingOccurrences(of:#"、(?=持.{1,8}(?:守门|冲锋)|举起|倒在|满脸|满头假)"#,with:"，",options:.regularExpression)
            for clause in text.components(separatedBy:CharacterSet(charactersIn:"，,")).map({$0.clean}) where !clause.isEmpty{
                if Self.eventPattern.firstMatch(in:clause,range:NSRange(clause.startIndex...,in:clause)) != nil{
                    notes.append(clause)
                }else{stable.append(clause)}
            }
        }
        if notes.isEmpty && !marked{base=raw;temporary="";return}
        base=prefix+stable.filter{!$0.isEmpty}.joined(separator:"，")
        temporary=notes.filter{!$0.isEmpty}.joined(separator:"；")
    }
}
extension ArtItem {
    // Some older shared designs have a rejected visual observation appended to the
    // affirmative description. Scope it out only at render time. Keep the original
    // asset, drawing override, review evidence and existing take signatures intact.
    var generationDesign:ArtItem {
        guard kind=="道具",detail.contains("实际") else{return self}
        let pattern = #"(?m)(?:^|(?<=[。！？]))[ \t]*(?:图中|画面中)?实际(?:更像|为|是)[^。！？\n【】]*(?:缺少|缺失|不符|未达到|类别错误|结构错误)[^。！？\n【】]*(?:[。！？]|$)"#
        let cleaned=detail.replacingOccurrences(of:pattern,with:"",options:.regularExpression)
        guard cleaned != detail,!cleaned.clean.isEmpty else{return self}
        var copy=self
        copy.detail=cleaned
        return copy
    }
    var appearance:AppearanceLayers{AppearanceLayers(self)}
    var neutral:ArtItem{
        var copy=self
        if pageRole != nil {copy.detail=pageDesign;return copy}
        if let spearDesign {if !detail.contains(spearDesign){copy.detail=detail+" "+spearDesign};return copy}
        copy.detail=separatesText ? silentDetail:(displayType==nil ? appearance.base:deviceExterior)
        return copy
    }
    var standardLine:String{neutral.line}
    var reviewLine:String{
        if kind=="场景",!usesCustomDrawing {
            return emptyPlate.line+" · "+plateReview+(detachedPaper ? " 独立道具和叠放关系仅在拍摄时核对，不要求出现在空场中。":"")+(fixedChinese.isEmpty ? "":" 核对后期题字「"+fixedChinese+"」。")
        }
        if !fixedChinese.isEmpty {return standardLine+" · 核对固定中文题字「"+fixedChinese+"」，不允许错字或外文。"}
        if let spearDesign {return standardLine+" · "+spearDesign+" 缺枪头或结构不符判 other。"}
        if let role=pageRole {
            let check=role == .cover ? "只核验合拢的外观，不要求展示书页。":"只核验指定这一页的插画、人物特征与留白布局。纸面内的平面人物属于插图，不能算成画外真人。"
            return standardLine+" · "+check+"无需正文、笔迹或剧情背景，空白纸面可保留，明显伪字仍判乱码。"
        }
        if separatesText {return standardLine+" · 仅核对外观和结构。播报与对白只属于音轨。留白、无字按键或几何图标合格，不要求出现台词，明显乱码仍须拒绝。"}
        if displayType != nil,let mode=displayDefault,mode != .off {
            return standardLine+" · 无字屏幕布局 "+mode.rawValue+" "+mode.layout+" 允许图标、波形、空白气泡、圆形头像。头像只算屏内符号，不算真人。拒绝明显乱码、伪文字或界面溢出。"
        }
        if displayType != nil {return standardLine+" · 仅检查设备外观、画风、结构与轮廓。息屏、空白屏幕合格，禁止要求显示剧情文字、界面和数值。明显乱码或扭曲伪文字应拒绝。"}
        if !surfaceRule.isEmpty {return standardLine+" · "+surfaceRule+" 成行短线不算乱码。"}
        let parts=appearance
        guard !parts.temporary.isEmpty else{return standardLine}
        return standardLine+" · 基础定妆。只核对稳定外观与固定配饰，剧情中的临时状态不作为必需项。角色对照图仅用于身份核对，不继承临时附着物。"
    }
}

// A single source of truth for the writer, asset editor and production prompts.
// Labels live in the existing detail string, so older projects need no migration.
enum DesignBrief {
    static func fields(_ kind:String)->[(String,String)] {
        let wardrobe=[("内搭","主色、领型、袖长与内外层次"),("外衣","衣长、开襟方向、袖口、缝线与扣具"),("下装","裤型、裙长、层次及垂坠"),("鞋履","鞋型、鞋面、鞋底与颜色"),("配饰","头饰、腰带、首饰的数量与佩戴侧"),("色材","主辅色、面料、纹样与固定磨损位置")]
        switch kind {
        case "角色":return [("基础设定","年龄段、身份、身材与比例"),("脸型","面部轮廓、颧骨、下颌"),("眉眼","眉形、眼型、瞳色"),("鼻唇","鼻梁、唇形与唇色"),("肤色妆容","肤色与固定妆面，按当前画风表现"),("辨识点","可跨镜核对的面部或服装标志与左右位置"),("发型","发色、长度、刘海、发际线与束发位置"),("常服","默认服饰的整体轮廓")]+wardrobe
        case "造型":return [("发型","沿用角色或本套造型明确指定的头发变化"),("辨识点","区分本套造型与其他套的固定标志")]+wardrobe
        case "道具":return [("类别","具体实物种类与载体"),("数量","独件、成组及明确件数"),("轮廓","整体形状、长宽比例、厚薄和端部"),("配色","主色、辅色、颜色分区"),("材质","各组件用料、表面纹理、光泽"),("构造","轮廓、部件数量、连接方式与开合方向"),("尺寸","剧本明确的尺寸或相对手掌、人体的大小"),("标记","图案、缺口、补丁的形状及物体自身左右侧"),("基准状态","剧情变化前的完整形态")]
        case "场景":return [("空间类型","年代、室内外、尺度与建筑形制"),("布局","以入口为基准的前中后景、左右关系"),("出入口","门窗、楼梯及相互连通方向"),("核心陈设","固定家具、地标、数量和位置"),("光源方向","窗向、灯具位置与投光方向"),("时段","该场景独有的时间段，多时段共用时留空"),("光环境","固定天气、雾气、室内外反射条件"),("光源类型","自然光、灯具类型及主辅关系"),("色温情绪","光线冷暖、明暗反差和氛围"),("色材","主辅色、墙地面及主要设施的材质与纹理")]
        default:return []
        }
    }
    static var instruction:String {
        let list=["角色","造型","道具","场景"].map{kind in
            kind+"："+fields(kind).map{"【"+$0.0+"】"+$0.1}.joined(separator:"；")
        }.joined(separator:"\n")
        return """

        每项独占一行，使用 名称：【字段】具体内容；【字段】具体内容 的格式。只输出有依据的字段，不照抄说明或占位词。按本集全文汇总同一资产的明确细节，优先保留辨识点、服装层次、材质、空间关系。简短词组，角色上限300字、造型和场景200字、道具150字，全表不超过7600字。
        \(list)
        场景只写固定空间结构、出入口、稳定陈设和光线。人群、上座率、表演、字幕写入分镜，文件、书册、契纸、剧情海报及有内容的展示物单列道具，叠放关系和活动写入分镜，场景只留位置。\n        道具【数量】仅填标准图主体的整数件数，单支写1，成组按剧本件数，未知不填。勿将零件数量、同物多次出现或其他道具合并计算。道具先定实物类别、件数、外轮廓，再写部件与相对位置、色材、尺度、辨识点和初始状态。不能只重复名称和量词。用物件类别能确定的常规结构补足轮廓，不编造剧情、品牌、花纹或精确尺寸。纸质合同写矩形薄纸、页边、空栏位置，电子合同写显示设备。区别长枪与棍棒、单件与整排。区分画内插画、屏幕图标、后期题字和音轨，不把动作或剧情后果写入基础外观。
        书册有多页插画时，使用「内绘…；末页…」分隔两幅画面，标明人物特征和留白位置。道具标准图只写稳定外形，包装、按键和面板用无字色块、图标或指示灯。不得把语音播报和对白写成物体上的文字。辨识点优先选与其他角色有差异、跨镜能辨认的局部标志，常服提炼远处可识别的剪影或色块。可转交的饰物单列道具，只在实际佩戴时写进分镜，不作为接收者的永久配饰。\n        不填镜头参数、参考图布局、画风或背景指令，由应用统一添加。人物常服与同名造型一致，明确换装用「人名·服装名」单列。左右按人物或物体自身判断，不随机位翻转。场景采用固定空间坐标。不要把角色动作、临时表情、光照变化或后续破损写入基础图。道具后续变化在分镜中表达。不要编造服饰、材质、数量或色彩。声线仍用原格式。
        """
    }
}
extension ArtItem {
    private func valueRange(_ key:String)->Range<String.Index>? {
        guard let marker=detail.range(of:"【"+key+"】") else{return nil}
        let end=detail[marker.upperBound...].firstIndex(where:{"；;。\n【".contains($0)}) ?? detail.endIndex
        return marker.upperBound..<end
    }
    func designValue(_ key:String)->String {
        guard let r=valueRange(key) else{return ""}
        return String(detail[r])
    }
    mutating func setDesign(_ key:String,_ value:String){
        guard !locked,pendingImage==nil,DesignBrief.fields(kind).contains(where:{$0.0==key}) else{return}
        let field=value.replacingOccurrences(of:#"[；;。\n【】]"#,with:"，",options:.regularExpression)
        if let r=valueRange(key){
            let start=field.isEmpty ? detail.index(r.lowerBound,offsetBy:-(key.count+2)):r.lowerBound
            detail.replaceSubrange(start..<r.upperBound,with:field)
        }else if !field.isEmpty{
            if !detail.isEmpty && !detail.hasSuffix("\n"){detail+="\n"}
            detail+="【"+key+"】"+field
        }
    }
}

// Camera emphasis only. Do not append these notes to a still prompt or identity check.
extension ArtItem {
    static let emphasisRule="""
    依景别选择原设定中一至两个清楚可见的线索。远景用人物轮廓、服饰色块、道具形状或场景地标；中景用衣饰层次、材质、握持与空间关系；近景用眉眼辨识点、缝线、器物标记或受光纹理。优先区分同框角色，背面不强拍正脸。动作中可让衣料和物件随力自然滞后，静止后回落。不得因此添物、改色、改衣或增加动作与镜数。原文和用户指定镜头优先。
    """
    var distanceNotes:[String] {
        let groups:[[String]]
        switch kind {
        case "角色","造型":groups=[["常服","色材","发型","外衣"],["外衣","配饰","内搭","下装","鞋履"],["辨识点","眉眼","鼻唇","脸型"]]
        case "场景":groups=[["空间类型","布局"],["核心陈设","出入口"],["色材","光源方向"]]
        case "道具":groups=[["构造","配色"],["尺寸","材质"],["标记","材质"]]
        default:return []
        }
        let stable=neutral
        var used=Set<String>()
        return zip(["远景","中景","近景"],groups).compactMap{label,keys in
            for key in keys {
                let v=stable.designValue(key).trimmingCharacters(in:CharacterSet(charactersIn:"，, ").union(.whitespacesAndNewlines))
                if !v.isEmpty,used.insert(v).inserted {return label+" · "+v}
            }
            return nil
        }
    }
}

struct StoryEcho:Equatable {
    let cue:String,first:Int,origin:String,excerpt:String,technique:String
}
extension Drama {
    // Only match events present in this episode. Never feed past/future dialogue into the new shot.
    func storyEchoes(_ e:Int)->[StoryEcho] {
        guard e>0,parts.indices.contains(e) else{return []}
        let script=parts[e].script
        func passages(_ script:String)->[String] {
            script.components(separatedBy:.newlines).map(\.clean).filter{!$0.isEmpty && !$0.hasPrefix("【") && !$0.hasPrefix("《") && !$0.hasPrefix("第")}
        }
        let prior=parts.prefix(e).map{passages($0.script)},lines=passages(script)
        var list=[StoryEcho]()
        func add(_ cue:String,_ technique:String,_ matches:(String)->Bool) {
            guard list.count<5,!list.contains(where:{$0.cue==cue}),let line=lines.first(where:matches) else{return}
            for (first,source) in prior.enumerated() {
                guard let earlier=source.first(where:matches) else{continue}
                list.append(StoryEcho(cue:cue,first:first,origin:String(earlier.prefix(130)),excerpt:String(line.prefix(130)),technique:technique))
                break
            }
        }
        let gestures=[("藏起","藏|背到身后"),("握紧","攥紧|握紧|握拳"),("松开","松开|松手"),("抬起","举起|抬起"),("摊开","摊开|张开|亮出")]
        for hand in ["左手","右手","双手"] where script.contains(hand) {
            for (verb,variants) in gestures {
                let re="(?:"+hand+"[^，。！？]{0,8}(?:"+variants+")|(?:"+variants+")[了起着]?"+hand+")"
                add(hand+verb,"可沿用此前手部构图，用本次动作的变化收尾。"){$0.range(of:re,options:.regularExpression) != nil}
            }
        }
        for sound in "笃咚叮嗒滴哒砰啪铛铃嚓咔" {
            let cue=String(sound),re=cue+"[、，, ]*"+cue
            guard script.contains(cue) else{continue}
            let triple=re+"[、，, ]*"+cue
            let variation=lines.contains{$0.range(of:triple,options:.regularExpression) != nil} &&
                !prior.contains{lines in lines.contains{$0.range(of:triple,options:.regularExpression) != nil}}
            if variation {
                add(cue+"声","本次出现第三响。可沿用前两响的剪切节奏，在第三响落到原文的画面落点，禁止补音。"){$0.range(of:re,options:.regularExpression) != nil}
                if let last=list.last,last.cue==cue+"声",let end=lines.first(where:{$0.range(of:triple,options:.regularExpression) != nil}){
                    list[list.count-1]=StoryEcho(cue:last.cue,first:last.first,origin:last.origin,excerpt:String(end.prefix(130)),technique:last.technique)
                }
            }else{
                add(cue+"声","可在原有声响处匹配剪切节奏，次数与音源按本场原文。"){$0.range(of:re,options:.regularExpression) != nil}
            }
        }
        for mark in ["右眉","左眉","右鬓","左鬓","右眼角","左眼角","老茧","疤痕"] where script.contains(mark) {
            add(mark,"可重复此前特写的画面位置，仅呈现本场人物确有的特征。"){$0.contains(mark)}
        }
        let names=Set(art.filter{$0.kind=="道具"}.map{$0.name.clean}).filter{(2...16).contains($0.count) && script.contains($0)}
        for key in names.sorted(by:{$0.count==$1.count ? $0<$1:$0.count>$1.count}) where !list.contains(where:{$0.cue.contains(key)}) {
            add(key,"可用相似轮廓或相同画面位置呼应前次出场，持有人与状态以本场为准。"){$0.contains(key)}
        }
        return list
    }
    func echoContext(_ e:Int)->String {
        let rows=storyEchoes(e)
        guard !rows.isEmpty else{return ""}
        return "\n跨集呼应候选（仅供运镜参考，不是剧情，最多采用一处；本场没有对应事件时忽略，禁止将不同人物当作同一人，禁止提前揭示、补写或重复动作）\n"+rows.map{$0.cue+" · "+$0.technique}.joined(separator:"\n")
    }
}

// A device has one stable shell. Its screen belongs to the individual shot.
extension ArtItem {
    var displayType:String? {
        guard kind=="道具" else{return nil}
        let key=name.clean.components(separatedBy:CharacterSet(charactersIn:"（(")).first?.clean ?? ""
        return ["智能手机","手机","平板电脑","平板","笔记本电脑","电脑显示器","电脑","电视机","电视","显示器","智能手表","电子屏","显示屏","平板设备","车载屏"].first{key.hasSuffix($0)}
    }
    var deviceExterior:String {
        if let custom=displayExterior?.clean,!custom.isEmpty {return custom}
        let ignore=["显示","屏幕","界面","播放","语音","收到","信息","消息","文字","年份","到账","视频","来电","年表","日期","弹出","留言","画面","亮起","短信","微信","数字","通知","字幕","时间"]
        let traits=["色","边框","圆角","直角","机身","外壳","镜头","按键","磨损","划痕","裂痕","裂纹","金属","塑料","背板","底座","支架","折叠","键盘","贴纸","表带"]
        let clauses=detail.replacingOccurrences(of:"【[^】]+】",with:"",options:.regularExpression)
            .components(separatedBy:CharacterSet(charactersIn:"：:，,。；;、\n"))
        let kept=clauses.filter{line in traits.contains(where:line.contains) && !ignore.contains(where:line.contains)}
        return ([displayType ?? name]+kept).joined(separator:"，")
    }
    var legacyDevicePrompt:Bool {
        guard displayType != nil,let p=drawingPrompt else{return false}
        return p.contains("Single complete object centered with clear margins on a plain neutral background.") &&
            p.contains("No people, no labels, no collage. No text. 道具 "+name+" · ") && p.contains("Preserve asymmetrical markings")
    }
    var usesCustomDrawing:Bool {drawingPrompt != nil && !legacyDevicePrompt}
}

enum DeviceUI:String,Codable,CaseIterable {
    case auto="随剧情",off="息屏",home="应用图标",chat="聊天",voice="语音消息",call="通话",notice="到账提醒",camera="拍摄直播",light="无字亮屏"
    var hasAvatar:Bool {self == .chat || self == .voice || self == .call}
    var layout:String {
        switch self {
        case .auto:return "Follow the scripted action."
        case .off:return "Screen OFF, solid charcoal screen, one crisp cel highlight, no interface."
        case .home:return "A tidy grid of colorful rounded app tiles with simple generic camera, cloud, compass and music pictograms."
        case .chat:return "Alternating empty colored chat bubbles with one tiny circular contact portrait beside the incoming bubble."
        case .voice:return "One tiny circular contact portrait beside a colored voice bubble with a white waveform and play triangle."
        case .call:return "A centered small round contact portrait, soft pulse ring and simple red and green handset icons."
        case .notice:return "A single payment confirmation tile with a coin pictogram and green check mark."
        case .camera:return "Viewfinder with corner brackets and one small red recording dot. No duplicate people."
        case .light:return "Soft screen glow with abstract color blocks."
        }
    }
    // A sound or UI in one beat must not freeze a different screen in later beats.
    // Explicit device choices and ambiguous multi-device shots keep their original rules.
    static func displayTimeline(_ shot:Reel,phone:ArtItem)->String? {
        guard phone.displayType?.hasSuffix("手机")==true,
              (shot.deviceCues?[phone.id]?.mode ?? .auto) == .auto,
              (shot.assetDetails?[phone.id] ?? "").clean.isEmpty,
              let parts=try? ShotCues.intervals(shot.framePrompt,end:shot.end),parts.count>1
        else{return nil}
        var phases=[String](),modes=Set<String>()
        for part in parts {
            let beat=part.text.lowercased()
            let replay=["replay thumbnail","回放缩略图","视频缩略图","pinned comment","置顶评论"].contains(where:beat.contains)
            let phoneOnly=beat.range(of:#"\binside (?:the |a )?(?:small |upright |vertical |handheld ){0,3}(?:smart)?phone\b|\bphone(?:'s)? screen\b|手机(?:\])?(?:屏|内|里|玻璃)"#,options:.regularExpression) != nil
            let rule:String,kind:String
            if replay && phoneOnly {
                kind="replay"
                rule="Replace the earlier UI with the scripted replay inside the handset. Clip all reactions, icons and bubbles to a narrow inset panel, visibly surrounded by the screen border on all sides. They move with the phone in perspective."
            } else {
                let ui=infer(beat)
                guard ui != .auto else{continue}
                if ui == .notice && !phoneOnly {
                    rule="Payment cue only. If the display is visible, use a small payment symbol for this beat only."
                } else {
                    guard phoneOnly else{continue}
                    rule=ui.layout
                }
                kind=ui.rawValue
            }
            phases.append(part.clock+" "+rule)
            modes.insert(kind)
        }
        guard modes.count>1,modes.contains("replay") else{return nil}
        return "Screen bounds by interval. "+phases.joined(separator:" ")+" Outside the glass keep only the live scene. Keep other displays independent."
    }
    static func infer(_ input:String)->Self {
        let s=input.lowercased()
        let cases:[(DeviceUI,[String])]=[
            (.off,["息屏","屏幕熄灭","screen stays off","screen remains dark","screen is off","phone face down","phone face-down","phone lies face down","screen facing down","手机朝下","屏幕朝下"]),
            (.call,["接听","来电","接电话","拨通","通话","incoming call","phone call","video call","answers the phone"]),
            (.voice,["语音","voice key","voice message","voice note"]),
            (.chat,["聊天","短信","私信","对话框","消息气泡","chat bubble","chat window","text message","messaging app"]),
            (.notice,["到账","收款","payment chime","payment notification"]),
            (.camera,["直播","手机拍摄","录像","viewfinder","livestream","live stream"]),
            (.home,["主屏幕","应用图标","应用列表","home screen","app icons","app grid"]),
            (.light,["亮屏","手机亮起","屏幕亮起","屏幕发光","手机发光","手机] glows","phone glows","phone screen glows","screen glows","glowing screen","screen lights up","phone lights up","phone cold glow"])]
        return cases.first{pair in pair.1.contains(where:s.contains)}?.0 ?? .auto
    }
}
struct DeviceCue:Codable,Equatable {
    var mode:DeviceUI = .auto
    var actor:UUID?
}
extension Reel {
    mutating func screenChoice(_ id:UUID,_ value:DeviceCue) {
        guard job==nil else{return}
        var settings=deviceCues ?? [:]
        settings[id]=value==DeviceCue() ? nil:value
        deviceCues=settings.isEmpty ? nil:settings
    }
}
extension Drama {
    func displayCue(_ a:ArtItem,_ r:Reel)->DeviceCue {
        var cue=r.deviceCues?[a.id] ?? DeviceCue()
        let solo=visualAssets(r).filter{$0.displayType != nil}.count==1
        let story=solo ? r.framePrompt+" "+(r.beat?.purpose ?? ""):""
        let local=r.assetDetails?[a.id] ?? ""
        if cue.mode == .auto {cue.mode=DeviceUI.infer(local)}
        if cue.mode == .auto {cue.mode=DeviceUI.infer(story)}
        if cue.mode == .auto {cue.mode=a.displayDefault ?? .auto}
        if cue.mode.hasAvatar && cue.actor==nil {
            let text=local+" "+story
            let matches=art.filter{actor in
                guard actor.kind=="角色",!actor.groupRole,actor.name.clean.count>=2 else{return false}
                return ["语音","来电","的消息","的语音","的头像","的来电","发来","打来","的短信","的电话"].contains{text.contains(actor.name+$0)}
            }
            if matches.count==1 {cue.actor=matches[0].id}
        }
        return cue
    }
    func displayInstructions(_ r:Reel)->[String] {
        let devices=visualAssets(r).filter{$0.displayType != nil}
        return devices.compactMap{a in
            if devices.count==1,let timeline=DeviceUI.displayTimeline(r,phone:a) {
                return "Device display only ("+a.name+"). Keep the reference casing. "+timeline+" No screen lettering, digits, pseudo-text, logos or floating overlays."
            }
            let cue=displayCue(a,r)
            guard cue.mode != .auto else{return nil}
            var lines=["Device display only ("+a.name+"). Keep the reference casing. Only when visible and at the scripted moment, fit the UI inside the glass in perspective. "+cue.mode.layout]
            if cue.mode.hasAvatar {
                if let person=art.first(where:{$0.kind=="角色" && $0.id==cue.actor && !$0.groupRole}) {
                    let design=person.appearance.base.components(separatedBy:.newlines).first ?? ""
                    lines.append("Avatar only, stylized thumbnail of "+person.name+" ("+String(design.prefix(100))+").")
                }else{lines.append("Use a generic silhouette icon for the contact.")}
                lines.append("Keep the avatar inside its circle. It is not an extra on-set character, speaker or reflection.")
            }
            lines.append("No screen lettering, digits, pseudo-text, logos or floating overlays.")
            return lines.joined(separator:" ")
        }
    }
}

extension Drama {
    func animeProp(_ a:ArtItem)->Bool {
        a.kind=="道具" && (PortraitMedium.known(style) == .anime || style.localizedCaseInsensitiveContains("cel animation"))
    }
    func propDrawing(_ original:ArtItem,level:Int,fix:String?)->String {
        let a=original.generationDesign
        let ink="2D Japanese animation prop model sheet, ONE isolated object. Hand-inked dark contours with varied line weight, flat local colors and a single hard-edged shadow shape. Matte fills, no gradients, no bevels, no realistic reflections, no floor shadow. Simple solid pastel background. "
        let repair=level==0 ? "":level==1 ? "Redraw from a clean silhouette. Replace every glass or metal reflection with a small flat two-tone polygon. Strong outer ink, sparse thin interior marks. ":"Graphic cut-paper anime prop. Orthographic elevation. Build the object from solid inked shapes in three flat tones with a uniform pale outline margin. "
        let subject:String
        if a.usesCustomDrawing {subject=a.drawingPrompt ?? ""}
        else if let device=a.displayType {
            let mode=a.displayDefault ?? .off
            let screen=mode == .off ? "Screen OFF, solid charcoal screen, one crisp cel highlight, no interface.":mode.layout+(mode.hasAvatar ? " Use only a tiny silhouette icon.":"")
            let shape=device.hasSuffix("手机") ? "Front-facing smartphone, rounded corners, thin bezel, small earpiece. ":""
            subject=shape+a.deviceExterior+". "+screen+" No labels, letters, digits, glyphs or logos."
        }else{
            let line=isolatedAsset(a.neutral,allowing:[]).line
            return [line,style,"Full object or specified set, outer silhouette and joints visible. Preserve proportions, material and exact placement of markings.",ink.replacingOccurrences(of:"ONE isolated object",with:"isolated subject"),level>0 ? "Rebuild the specified outline and component connections.":"",fix ?? "","Soft diffuse lighting. No people. No text."].filter{!$0.isEmpty}.joined(separator:"\n")
        }
        return [repair,ink,fix ?? "",subject,"Only one unbroken silhouette. No people, extra views, borders or panels."].filter{!$0.isEmpty}.joined(separator:"\n")
    }
}

// Preserve the author's source, but do not ask a still-image model to typeset dialogue.
extension ArtItem {
    var appliance:Bool {
        kind=="道具" && ["电饭锅","电饭煲","微波炉","烤箱","咖啡机","洗衣机","电磁炉","空气炸锅","热水壶","饮水机","空调","冰箱","音箱","遥控器","收音机","电子秤"].contains(where:name.hasSuffix)
    }
    var cooker:Bool {appliance && (name.hasSuffix("电饭锅") || name.hasSuffix("电饭煲"))}
    var separatesText:Bool {
        guard kind=="道具",displayType==nil,pageRole==nil else{return false}
        return appliance || ["包装","纸盒","饮料瓶","药瓶","按钮","控制面板","标签","招牌","海报","广告牌"].contains(where:name.contains) ||
            Self.mediaTerms.contains(where:detail.contains)
    }
    static let mediaTerms=["语音","说话","播报","提示音","报出","喊出","报“","报「","朗读","台词","发声","报时","显示中文","显示文字","显示为","屏幕显示","文字","字样","写着","印着","字幕","品牌名","商标","标签上","文字提示","显示消息","提示语","voice prompt","reads aloud","says ","speaks ","labeled ","labelled ","text reads"]
    var silentDetail:String {
        guard separatesText else{return detail}
        let raw=detail.replacingOccurrences(of:#"“[^”]*”|「[^」]*」|『[^』]*』|\"[^\"]*\""#,with:"",options:.regularExpression)
        var preserved=[String]()
        for segment in raw.components(separatedBy:CharacterSet(charactersIn:"；;，,。\n")) {
            var chunk=segment.clean
            if let i=chunk.range(of:name+"：",options:.anchored) {chunk=String(chunk[i.upperBound...])}
            if let first=Self.mediaTerms.compactMap({chunk.range(of:$0,options:.caseInsensitive)?.lowerBound}).min(){
                chunk=String(chunk[..<first]).clean
            }
            if appliance && ["煮好","消息","提醒","响起","报：","报:","显示","提示","播放","对话","读出","出声"].contains(where:chunk.contains){continue}
            let body=chunk.replacingOccurrences(of:"【[^】]*】",with:"",options:.regularExpression).clean
            if !["","会","能","并","可","上","有","的","可发出","发出"].contains(body){preserved.append(chunk)}
        }
        if cooker {preserved.append("圆润锅体、闭合锅盖、提手、蒸汽阀、单颗圆形指示灯，面板留白")}
        else if appliance {preserved.append("完整机身，简洁面板，以色块和几何符号区分按键")}
        else {preserved.append("保留物体外形和图案，留白版面，用无字几何图形代替标签")}
        return preserved.joined(separator:"；")
    }
}

// A printed figure is part of the paper, never an extra member of the cast.
enum BookLeaf:String,Codable {
    case cover="基础外观",portrait="画像页",ending="末页"
}
extension ArtItem {
    var illustratedLeaves:[BookLeaf:String]? {
        guard kind=="道具",leafOwner==nil,["谱","册","书","日记","手稿","绘本","画本"].contains(where:name.hasSuffix),
              let start=["内绘","画像页","内页绘","内页画"].compactMap({detail.range(of:$0)}).min(by:{$0.lowerBound<$1.lowerBound}),
              let end=detail.range(of:"末页",range:start.upperBound..<detail.endIndex) else{return nil}
        let trim=CharacterSet(charactersIn:"：:；;。，、 \n")
        let drawing=String(detail[start.upperBound..<end.lowerBound]).components(separatedBy:"【").first!.trimmingCharacters(in:trim)
        let last=String(detail[end.upperBound...]).components(separatedBy:"【").first!.trimmingCharacters(in:trim)
        guard !drawing.isEmpty,!last.isEmpty else{return nil}
        let shape=["尺寸","配色","材质","装订"].map{designValue($0)}.filter{!$0.isEmpty}.joined(separator:"，")
        let shared=(shape.isEmpty ? "":shape+"，")+"同一册书，素面封皮，纸张边缘清晰"
        return [.cover:shared+"，合拢，仅展示封皮、书脊和页边",
                .portrait:shared+"，翻开的内页上只有一幅插画，"+drawing,
                .ending:shared+"，只展示翻开的末页，"+last]
    }
    var pageRole:BookLeaf? {
        guard kind=="道具" else{return nil}
        if let leafRole {return leafRole}
        if illustratedLeaves != nil {return .cover}
        if name.hasSuffix("谱") && ["小人","插画","内绘","绘图"].contains(where:detail.contains){return .portrait}
        return nil
    }
    var pageDesign:String {illustratedLeaves?[.cover] ?? detail}
}
extension Drama {
    func pagePrompt(_ a:ArtItem,_ role:BookLeaf,level:Int)->String {
        let stage=min(2,propPlan(a)?.stage ?? 0)
        let medium=animeProp(a) ? "Japanese hand-drawn cel animation, clean tapered ink contours, matte local colors, one crisp shadow. ":style+" "
        if role == .cover {
            let view=stage==0 ? "Seen from the loose page edge with the bound edge completely hidden behind the volume.":"Overhead close-up looking straight down, only the uninterrupted plain cover is visible, all side faces hidden."
            return medium+"One closed book. "+view+" Smooth solid-color unmarked cover and clean edges, centered on a plain backdrop. No ornaments, symbols, writing, lettering or figures. "+a.pageDesign.replacingOccurrences(of:"仅展示封皮、书脊和页边",with:"仅展示素面封皮")
        }
        let view =
            "One open book seen directly from above, illustration confined to the right page, opposite page empty. Figures are flat ink drawings confined to paper. No living subjects outside the paper."
        let composition:String
        if a.pageDesign.contains("两行") && a.pageDesign.contains("第一行长枪落地") && a.pageDesign.contains("第二行娘俩抱") {
            composition=" Two separate horizontal rows of miniature drawings on the right page with a broad blank gap. Upper row: one fallen long spear lying horizontally. Lower row: a mother and daughter embracing. Keep both rows separate, with no overlapping elements."
        }else if role == .portrait && a.pageDesign.contains("自身右眉缺一角") {
            let mediumRule=animeProp(a) ? " Draw the book, pages and background in the same hand-drawn cel animation style, with flat colors and clean ink outlines.":""
            composition=mediumRule+" One small frontal ink sketch within wide page margins, both brows unobstructed. Show a clear triangular gap in the subject's own right eyebrow (viewer left), intact skin, other brow continuous."
        }else if role == .ending && a.pageDesign.contains("上方") && a.pageDesign.contains("空白") {
            composition=" Keep the illustration entirely within the upper half. Leave the lower half completely blank."
        }else{composition=""}
        let retry=stage==2 ? " Use a large clean unruled paper field with broad solid shapes and wide empty margins." : stage==1 ? " Remove ornamental strokes, page numbers and texture marks.": ""
        let redraw=level>0 ? " Redraw from clean outlines with precise proportions.":""
        let martial=role != .portrait && a.name.contains("枪谱") ? " Traditional Chinese martial arts spear manual. Any depicted weapon is a long pole spear, never a firearm.":""
        return medium+view+composition+martial+" "+a.pageDesign+retry+redraw+" Plain background, no hands holding the book. No lettering, handwriting, glyphs, captions, logos or watermarks."
    }

    // Swap one asset ID in place. Keep dialogue, timings, locked and already shot material intact.
    mutating func prepareBookLeaves() {
        let sources=art.filter{$0.kind=="道具" && $0.leafOwner==nil && !$0.locked && !$0.usesCustomDrawing && $0.pendingImage==nil && $0.illustratedLeaves != nil}
        for source in sources {
            guard let designs=source.illustratedLeaves else{continue}
            if let k=art.firstIndex(where:{$0.id==source.id}),source.imageIssue?.contains("无字方案仍有乱码")==true,
               lastCheck(source.id)?.propAttempt?.key != propPlan(source)?.key {
                art[k].imageIssue=nil
            }
            for e in parts.indices {
                var active=BookLeaf.cover
                for i in parts[e].shots.indices {
                    var r=parts[e].shots[i]
                    guard r.included else{continue}
                    if let prior=art.first(where:{$0.leafOwner==source.id && r.refs.contains($0.id)})?.leafRole {active=prior;continue}
                    guard let slot=r.refs.firstIndex(of:source.id) else{active = .cover;continue}
                    let text=r.framePrompt.lowercased()
                    if ["末页","最后一页","last leaf","last page","blank lower half","下半页空白"].contains(where:text.contains){active = .ending}
                    else if ["画像","红头绳","red-hairband","portrait","girl repeated","notched right brow","右眉缺"].contains(where:text.contains){active = .portrait}
                    else if ["closed book","closed thick","合上","合拢","封皮"].contains(where:text.contains){active = .cover}
                    guard active != .cover,r.job==nil,r.takes.isEmpty,r.choice==nil,r.attempts==0,r.firstFrame==nil,
                          r.assetDetails?[source.id]==nil,r.photo != source.id,let design=designs[active] else{continue}
                    var page=art.first{$0.leafOwner==source.id && $0.leafRole==active}
                    if page==nil {
                        let name=source.name+"·"+active.rawValue
                        guard !art.contains(where:{$0.name==name}) else{continue}
                        var item=ArtItem(kind:"道具",name:name,detail:design)
                        item.leafOwner=source.id;item.leafRole=active
                        art.append(item);page=item
                    }
                    guard let page,!r.refs.contains(page.id) else{continue}
                    let frame=r.framePrompt
                    r.prompt=frame.replacingOccurrences(of:"@["+source.name+"]",with:"@["+page.name+"]")+String(r.prompt.dropFirst(frame.count))
                    r.refs[slot]=page.id
                    parts[e].shots[i]=r
                }
            }
        }
    }
}

enum ScreenLanguage {
    static let blank="Unmarked surfaces only. No writing, seals, glyphs, labels, subtitles or watermarks. Preserve style, proportions and object counts. Avoid smears, ghosting and unintended duplicates."
    static let rule="Visible writing, if required, must be Simplified Chinese only. Preserve exact Chinese characters. Otherwise keep surfaces blank. No foreign lettering, fake glyphs, subtitles or watermarks. Preserve the specified style, identity, object counts and anatomy. Avoid merged faces, extra limbs, ghosting, smears and unintended duplicates."
    static func apply(_ text:String)->String {text.clean.isEmpty || text.contains(rule) ? text:text+"\n"+rule}
}
extension ArtItem {
    // FLUX 三个参考位可能都用于人物，将标准图的结构约束明确带入本帧。
    var singleSpearFrame:String? {
        let design=name+detail
        guard spearDesign != nil,
              !["双头","双端","双尖","两头","两端均","两端都","双缨","尾缨","枪尾带","断枪","断裂"].contains(where:design.contains) else{return nil}
        let tip=design.contains("软头") ? "一个圆钝软包头":name.contains("木枪") ? "一个木质枪头":"一个叶形枪头"
        let tassel=design.contains("红缨") ? "，唯一一束红缨系在枪头下方":""
        return "一根连续直杆，前端仅"+tip+tassel+"，另一端是光滑平钝的杆尾"
    }
    var spearDesign:String? {
        guard kind=="道具",!name.contains("谱"),name.contains("枪"),
              !["手枪","步枪","机枪","枪械","枪套","枪管","冲锋枪","水枪","火枪","狙击","猎枪","霰弹","子弹","弹匣"].contains(where:(name+detail).contains),
              ["长枪","木枪","红缨枪","练习枪","枪杆"].contains(where:(name+detail).contains) else{return nil}
        let tip=(name+detail).contains("软头") ? "明显的圆钝软质训练枪头":name.contains("木枪") ? "可辨认的木质训练枪头":"清晰可辨的叶形枪头"
        return "中国传统武术长枪（Chinese spear），细长直杆，一端有"+tip+"，另一端为枪尾。"+((name+detail).contains("红缨") ? "红缨紧系在枪头下方。":"")+"不能画成棍棒或现代枪械。"
    }
    var fixedChinese:String { inscription?.clean ?? "" }
    func validateChinese()throws {
        guard fixedChinese.isEmpty || (fixedChinese.count<=16 && fixedChinese.range(of:#"^[\p{Han}0-9，。！？、·《》— ]+$"#,options:.regularExpression) != nil && fixedChinese.range(of:#"\p{Han}"#,options:.regularExpression) != nil) else{throw Issue.asset(name+" · 固定题字请填写不超过 16 字的中文短句。")}
    }
}

// Stable physical cues shared by the editor, renderer and image reviewer.
struct PropStructure {
    let subject:String
    let check:String
    let retry:String
    init(_ subject:String,_ check:String,_ retry:String) {
        self.subject=subject; self.check=check; self.retry=retry
    }
}
extension ArtItem {
    // Empty means unoccupied. Keep explicit layout requirements visible before style tokens.
    var setRequirements:String {
        guard kind=="场景",!usesCustomDrawing,!detachedPaper else{return ""}
        let keys=["核心陈设","布局"]
        let facts=keys.map{designValue($0).clean}.filter{!$0.isEmpty}
        guard !facts.isEmpty else{return ""}
        let clauses=facts.joined(separator:"，").components(separatedBy:CharacterSet(charactersIn:"，,、。；;\n"))
        func requires(_ token:String)->Bool {
            clauses.contains{line in line.contains(token) && !["无","没有","不设","移除","取消","禁止","撤走","未放","不要","不含","不放","去掉"].contains(where:line.contains)}
        }
        var cues=[String]()
        if requires("安全垫") || requires("软垫") {cues.append("Show the specified padded mat clearly with visible thickness and seams at its stated position.")}
        if requires("空花坛") || requires("空置花坛") {cues.append("Open empty planter with its bare interior visible.")}
        if requires("监视器") {cues.append("Show the monitor as a distinct flat rectangular display panel with unmarked bezel.")}
        if requires("大屏幕") && requires("监视器") && clauses.contains(where:{$0.contains("大屏幕一台")}) && clauses.contains(where:{$0.contains("监视器一台")}) {cues.append("Keep the large screen and the smaller monitor separate, one each.")}
        if requires("观众席") {cues.append("Visible empty audience seating, clear aisle.")}
        if requires("月牙白石") {cues.append("Distinct crescent-shaped white stone with concave inner edge.")}
        return cues.isEmpty ? "":cues.joined(separator:" ")+" "
    }

    var propStructure:PropStructure? {
        guard kind=="道具",pageRole==nil,displayType==nil,!appliance else{return nil}
        let cues=name+" "+detail
        if !["电子合同","电子版","电子协议","电子证书","电子年表"].contains(where:cues.contains),["合同","合同书","协议书","房契","地契","契约","年表","证书"].contains(where:name.hasSuffix) {
            let actor=cues.contains("演员") && ["空白","留空","未填"].contains(where:cues.contains)
            let form=name.contains("合同") ? "contract":name.hasSuffix("年表") ? "timeline chart":name.hasSuffix("契") ? "property deed":"formal document"
            let paper=designValue("配色").isEmpty ? "light-colored paper":"paper"
            return PropStructure("Flat rectangular "+paper+" "+form+", laid flat, directly overhead. All four corners in frame, thin straight edges, clear margins. "+(actor ? "A clearly visible EMPTY outlined rectangular field, completely blank inside. ":"")+"Sparse ruled lines only.",
                "平铺的矩形纸质文件，四角完整可见，薄纸边缘清晰。"+(actor ? "演员栏用空框留白，不要求印出栏名。":"")+"立体容器或卷筒不合格。",
                "Strict top view. Draw a large flat quadrilateral against a contrasting solid background, parallel opposite edges, no thickness.")
        }
        if name.hasSuffix("海报") {
            return PropStructure("Flat rectangular illustrated poster, full bleed artwork inside the sheet only, all corners visible.","保留海报内指定图案与人物，只允许画内插图，画外无人物。","Straight-on view, one uninterrupted printed illustration confined to the paper.")
        }
        if name.hasSuffix("场记板") {
            let state=designValue("基准状态").trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"；;。")))
            let closed=["合上","合拢","闭合","关闭","拍杆合上","拍杆闭合"].contains(state)
            let opened=["打开","开启","张开","拍杆抬起"].contains(state)
            let pose=closed ? "Two horizontal bars touching edge to edge, top flush with board, one uninterrupted rectangle.":opened ? "Upper hinged bar raised diagonally with a visible gap.":""
            let check=closed ? "拍杆水平合拢且无间隙。":opened ? "上拍杆抬起，与下缘有明显夹角。":""
            return PropStructure("Film clapperboard with hinged top bar and rectangular slate. "+pose,quantityCheck+"核对拍杆、铰链及板面。"+check,"Front elevation. "+pose)
        }
        if spearDesign != nil {
            let n=objectCount
            let single=n==1
            let soft=cues.contains("软头")
            let count:String
            if single {count="Exactly one continuous shaft, a single complete "+(soft ? "padded martial arts training staff":"traditional Chinese spear")}
            else if n==6 {count="Exactly six separate parallel traditional Chinese spears with equal gaps"}
            else if let n {count="Exactly "+String(n)+" separate parallel training poles, equal spacing"}
            else {count="A row of separate parallel training poles"}
            let tip=soft ? "rounded padded tip, thick soft fabric-covered foam cap with a smooth hemispherical end, blunt and wider than the shaft":name.contains("木枪") ? "wooden spearhead":"distinct leaf-shaped spearhead with a broad base wider than the shaft and a tapered point"
            let tie=soft ? "cap":"spearhead"
            let tassel=cues.contains("红缨") ? " One red tassel per shaft, tied immediately BELOW the "+tie+" around the shaft, hanging down. The opposite end is plain and bare.":""
            let view=single ? "One uninterrupted diagonal from lower left to upper right, both ends visible, one view only.":"Separate full-length side profiles, equal gaps, tips aligned."
            let check=quantityCheck+(spearDesign ?? "")+(cues.contains("红缨") ? "每杆仅一处红缨，系在杆身靠近枪头下缘，尾端无缨。":"")
            return PropStructure(count+". Full length, slender straight shaft, "+tip+" at the upper end, plain butt at the lower end."+tassel,check,view)
        }
        if ["签字笔","圆珠笔","钢笔"].contains(where:name.hasSuffix) {
            return PropStructure("Slender writing pen, long narrow barrel, distinct writing end and rear end.","笔杆细长，书写端与尾端明确。","Side profile, full pen length, clean contours at both ends.")
        }
        if name.hasSuffix("练习棍") || name.hasSuffix("木棍") {
            return PropStructure("Straight training staff, continuous round shaft, two blunt ends.","完整棍身，两端钝圆，无枪头。","Side elevation, even thickness, show both ends.")
        }
        if name.hasSuffix("护腕") {
            return PropStructure("Wrist guard, short curved band sized for a wrist, visible inner opening.","腕部护具，开口与包覆结构清晰。","Three-quarter view, clearly separate inside and outside surfaces.")
        }
        return nil
    }
}
extension Drama {
    func structuredPropPrompt(_ a:ArtItem,level:Int)->String? {
        guard !a.usesCustomDrawing,let form=a.propStructure else{return nil}
        let stage=min(2,(propPlan(a)?.stage ?? 0)+level)
        let medium=style+(animeProp(a) ? ". Hand-inked prop, matte flat colors, one hard shadow.":"")
        let fields=["类别","数量","轮廓","配色","材质","构造","尺寸","标记","基准状态"].compactMap{key -> String? in
            let value=a.designValue(key).clean
            return value.isEmpty ? nil:key+"："+value
        }
        let original=a.detail.components(separatedBy:"【").first?.clean ?? ""
        let lead=original==a.name+"：" || original==a.name || original.hasSuffix(a.name+"：") ? "":original
        let specifics=fields.isEmpty ? a.detail:([lead]+fields).filter{!$0.isEmpty}.joined(separator:"；")
        let redraw=stage==0 ? "":form.retry+(stage>=2 ? " Simplify to essential contours, large solid shapes and clear negative space.":"")
        let isolation=a.name.hasSuffix("海报") ? "No people outside the poster.":"No people or hands."
        let weapon=a.spearDesign != nil
        let identity=weapon && (a.name+a.detail).contains("软头") ? "圆钝软包训练器材":a.name
        let notes=weapon ? fields.filter{!$0.hasPrefix("数量：")}.map{$0.replacingOccurrences(of:"长枪，软头",with:"圆钝软包头")}.joined(separator:"；"):specifics
        return [form.subject,weapon ? "":a.countPrompt,redraw,medium,identity+" · "+notes,"Plain background. "+isolation+" No text. No letters, digits, logos or pseudo-glyphs."].filter{!$0.isEmpty}.joined(separator:"\n")
    }
}

// The set is an empty spatial reference. Shot-only extras and printed artwork
// stay in the original asset and the capture guide, never in the plate.
extension ArtItem {
    // Detach portable paper props before applying signage and occupancy rules.
    // Preserve fixed surfaces such as desks and shelves in the same list.
    private var plateSource:String {
        let paper=#"房契|地契|契纸|契约书|合同书?|协议书|枪谱|剑谱|拳谱|画卷|卷轴|书信|信纸|信封|信件|账簿|账本|试卷|奖状|证书|报纸|宣传单|传单|文件纸|纸质文件|纸条|手稿|手抄本|地图纸|日记本|书册|书页|请柬|名片|明信片|票据"#
        let event=#"(?:第一堂课|正在上课|开班仪式|开学典礼|正在授课)"#
        return detail.components(separatedBy:CharacterSet(charactersIn:"，；。\n,;")).compactMap{clause -> String? in
            let field=clause.firstIndex(of:"】").map{String(clause[...$0])} ?? ""
            let contents=String(clause.dropFirst(field.count))
            let kept=contents.components(separatedBy:"、").compactMap{part -> String? in
                if part.range(of:event,options:.regularExpression) != nil {return nil}
                guard part.range(of:paper,options:.regularExpression) != nil else{return part}
                let furniture=#"^(.*?(?:书桌|木桌|石桌|桌案|柜台|书架|案台|桌面|长桌|方桌|茶几|窗台|展柜))(?:上|里|内|摆|放|摊|铺|陈列|有)"#
                if let range=part.range(of:furniture,options:.regularExpression) {
                    return String(part[range]).replacingOccurrences(of:furniture,with:"$1",options:.regularExpression)
                }
                return nil
            }.joined(separator:"、")
            return kept.clean.isEmpty ? nil:field+kept
        }.joined(separator:"，")
    }
    var detachedPaper:Bool {
        kind=="场景" && plateSource != detail.components(separatedBy:CharacterSet(charactersIn:"，；。\n,;")).filter{!$0.clean.isEmpty}.joined(separator:"，")
    }
    var emptyPlate:ArtItem {
        guard kind=="场景" else{return self}
        var plate=self
        let auditorium=(name+detail).contains("剧场") || detail.contains("观众席")
        let occupancy=#"座无虚席|坐满[了着]?(?:观众|宾客|学生|顾客|人群|人)|人山人海|人头攒动|人声鼎沸|熙熙攘攘|满座|挤满[了着]?(?:观众|人群|顾客|人)|观众(?:满场|爆满)"#
        let sign=#"(?:巨幅|大型|宣传|广告)?(?:海报|广告牌|宣传画|横幅|招牌|标语|字幕)"#
        let source=plateSource
        let original=source.hasPrefix(name+"：") ? String(source.dropFirst(name.count+1)):source
        plate.detail=original.components(separatedBy:CharacterSet(charactersIn:"，；。\n,;")).compactMap{part -> String? in
            if part.range(of:sign,options:.regularExpression) != nil {
                return part.replacingOccurrences(of:sign+".*$",with:"素色空白展示面",options:.regularExpression)
            }
            let line=part.replacingOccurrences(of:occupancy,with:"",options:.regularExpression).clean
            return line.isEmpty || line.hasSuffix("】") ? nil:line
        }.joined(separator:"，")
        if auditorium {plate.detail+="，成排空座，舞台台口与座席方向明确"}
        return plate
    }
    var plateReview:String {
        "空场标准图。仅核对建筑、空间关系和固定陈设。空座与素色展示面符合要求，人物、观众、独立画作及字幕留给分镜。可见伪字仍拒绝。"
    }
}
extension Drama {
    var exclusionLine:String {
        let t=String((excludedVisuals ?? "").components(separatedBy:.newlines).joined(separator:" ").clean.prefix(160))
        return t.isEmpty ? "":"本项目画面避免出现："+t
    }
    func finalArtText(_ a:ArtItem,fix:String?=nil,level:Int=0,automatic:AssetRemedy?=nil)->String {
        if fix==nil,level==0,automatic==nil,let confirmed=confirmedText(a) {return confirmed}
        if let original=restoredDrawing(a) {
            // A receipt already contains its framing and language rules. Insert
            // new instructions before those rules without wrapping it a second time.
            var text=original
            var tail=""
            for rule in [ScreenLanguage.blank,ScreenLanguage.rule,exclusionLine] where !rule.isEmpty && text.hasSuffix("\n"+rule) {
                text.removeLast(rule.count+1);tail="\n"+rule+tail
            }
            let notes=[fix,automatic?.instruction,a.repairBrief.map{"本次构图补充："+$0}].compactMap{$0}.filter{!$0.clean.isEmpty}
            if !exclusionLine.isEmpty && !original.contains(exclusionLine) {tail="\n"+exclusionLine+tail}
            return ([text]+notes).joined(separator:"\n")+tail
        }
        let base=standardPrompt(a,fix:fix,level:level)
        guard !base.clean.isEmpty else{return ""}
        let extra=a.drawingPrompt==nil && a.displayType==nil && a.pageRole==nil && !a.separatesText && !a.locked && !a.groupRole && a.pendingImage==nil && (a.standardLook ?? style)==style ? Evo.instruction(.art,self,a.id.uuidString,scene:a.kind):""
        let label=a.fixedChinese.isEmpty ? "":" Leave an empty area for a separately typeset Chinese inscription. Do not draw any letters."
        let bare = !a.usesCustomDrawing && (a.kind=="场景" || a.kind=="道具")
        let addition=bare && a.detachedPaper ? "":extra
        let count=bare && a.propStructure==nil && !a.countPrompt.isEmpty ? a.countPrompt+" ":""
        let guidance=a.repairBrief.map{"本次构图补充："+$0} ?? ""
        let body=[count+base+addition+label,bare && a.displayType==nil ? a.surfaceRule:"",automatic?.instruction ?? "",guidance,exclusionLine].filter{!$0.isEmpty}.joined(separator:"\n")
        if bare && a.surfaceRule.contains(PropSurface.lines) {
            return body+"\nNo lettering or pseudo-characters. If body text is visible, use spaced, softly undulating grey strokes only."
        }
        return bare ? body+"\n"+ScreenLanguage.blank:ScreenLanguage.apply(body)
    }
}

extension String {
    // Remove only explicit overlay directions, never physical inscriptions or dialogue.
    var withoutOverlayCues:String {
        replacingOccurrences(of:#"(?i)(?:a\s+)?(?:subtitle|caption|title card)(?:\s+over\s+[^.\n\[\]"]{1,64})?\s*(?:reads?|says?|:|：)\s*["“][^"”\n]+["”]"#,with:"Hold the current composition",options:.regularExpression)
          .replacingOccurrences(of:#"(?i),?\s*(?:white|black|overlay) text\s*["“][^"”\n]+["”]\s+(?:above|below|overlaid)"#,with:"",options:.regularExpression)
          .replacingOccurrences(of:#"(?:叠加字幕|画面字幕|屏幕字幕|字幕)\s*[：:]?\s*["“「][^"”」\n]+["”」]"#,with:"保持当前构图",options:.regularExpression)
    }
}

extension ArtItem {
    // Only use item counts, not countable features such as a pair of eyes.
    var objectCount:Int? {
        guard kind=="道具",pageRole==nil else{return nil}
        func number(_ raw:String)->Int? {
            let t=raw.replacingOccurrences(of:"两",with:"二")
            if let n=Int(t),n>0 {return n}
            let parts=t.components(separatedBy:"十")
            if parts.count==2 {
                guard let tens=parts[0].isEmpty ? 1:Self.numerals.firstIndex(of:parts[0]),
                      let units=parts[1].isEmpty ? 0:Self.numerals.firstIndex(of:parts[1]) else{return nil}
                return tens*10+units
            }
            return Self.numerals.firstIndex(of:t)
        }
        let digits=#"([1-9][0-9]*|[一二两三四五六七八九十]+)"#
        func read(_ raw:String,_ suffix:String)->Int? {
            guard let r=raw.range(of:"^"+digits+"(?:"+suffix+")",options:.regularExpression) else{return nil}
            let token=String(raw[r])
            guard let part=token.range(of:"^"+digits,options:.regularExpression) else{return nil}
            return number(String(token[part]))
        }
        let unit="支|杆|根|把|件|个|只|张|份|台|枚|条|面|朵|块|本|幅"
        let explicit=designValue("数量").clean
        if !explicit.isEmpty {
            return read(explicit,"(?:"+unit+")?$")
        }
        let spear=spearDesign != nil
        let units=spear ? "支|杆|根|把":unit
        let fields=[name,detail.components(separatedBy:"：").first ?? "",designValue("构造").components(separatedBy:"，").first ?? ""]
        for field in fields {
            let t=field.clean
            if let n=read(t,"(?:"+units+")"+(spear ? ".*枪":"(?:$|"+NSRegularExpression.escapedPattern(for:name)+"$)")) {return n}
            for stem in [name]+(spear ? ["长枪","枪"]:[]) where !stem.isEmpty && t.hasPrefix(stem) {
                if let n=read(String(t.dropFirst(stem.count)),"(?:"+units+")$"){return n}
            }
        }
        if ["成排","一排","多杆","多支","多根","若干","一组","数支","多把","成套"].contains(where:(name+detail).contains) {return nil}
        return spear ? 1:nil
    }
    var quantityCheck:String {
        guard let count=objectCount else{return ""}
        return "主体数量严格为 "+String(count)+" 件。按独立完整实物计数，部件不得拆成第二件，缺件或多件判【结构错误】。"
    }
    var countPrompt:String {
        guard let count=objectCount else{return ""}
        return count==1 ? "Exactly one complete item, one view, no duplicate or separate parts.":"Exactly "+String(count)+" complete items in total, individually visible, separated without overlap."
    }
}

// Derive the actual delivery list without deleting bindings, invalidating
// historical takes, or renumbering a graph already submitted to the provider.
extension Drama {
    func consolidateReferences(_ shot:Reel,_ input:[ArtItem],rules:inout [String],decisions:inout [ReferenceDecision],risks:inout [String],blockers:inout [String])->[ArtItem] {
        guard shot.guideID==nil,shot.firstFrame==nil else{return input}
        let cast=input.filter{$0.kind=="角色" && !$0.groupRole && $0.image != nil}
        guard !cast.isEmpty else{return input}
        let text=[shot.prompt,shot.handoff,shot.continuity?.pose ?? ""].joined(separator:" ").lowercased()
        let moving=shot.hasTransfer || ["摘下","解开","拆下","取下","掉落","第二枚","另一枚","removes","detaches","unties","falls off"].contains(where:text.contains)
        return input.filter { item in
            guard item.kind=="道具" || item.kind=="造型",!item.name.clean.isEmpty else{return true}
            let costume=item.kind=="造型"
            let owners=cast.filter{person in
                if costume {
                    let prefix=person.name+"·"
                    guard item.name.hasPrefix(prefix) else{return false}
                    let dress=String(item.name.dropFirst(prefix.count)).clean
                    return dress.count>=2 && person.designValue("常服").components(separatedBy:CharacterSet(charactersIn:"，,、；。")).first?.clean==dress
                }
                let worn=person.designValue("配饰")
                let name=NSRegularExpression.escapedPattern(for:item.name.clean)
                return worn.range(of:name+"(?:一|1)(?:枚|条|件|只|个|串|块|支|根)(?:$|[，、,。])",options:.regularExpression) != nil
            }
            if !costume && !moving && owners.count>1 {
                let problem=item.name+"同时出现在"+owners.map(\.name).joined(separator:"、")+"的配饰中，请核对数量及佩戴人"
                if item.objectCount==1 {blockers.append(problem)}else{risks.append(problem)}
                return true
            }
            guard owners.count==1,let owner=owners.first else{return true}
            if !costume {
                guard !moving else{risks.append(item.name+"涉及交接或移位，保留独立图，请核对起止位置");return true}
                if item.conflictingQuantity(shot.framePrompt,expected:1) != nil || (item.objectCount ?? 1)>1 {
                    risks.append(item.name+"涉及多件，保留独立图，请核对归属");return true
                }
                guard item.objectCount==nil || item.objectCount==1,
                      !cast.contains(where:{$0.id != owner.id && item.detail.contains($0.name)}) else{return true}
            }
            guard smartDispatch else{risks.append(owner.name+"与"+item.name+"存在重复参考，智能调度已关闭");return true}
            let keep=item.locked || item.manualPicture==true || item.id==shot.photo ||
                shot.assetDetails?[item.id] != nil || shot.assetDetails?[owner.id] != nil || owner.manualPicture==true
            if !costume && (item.designValue("数量").clean != "" && item.objectCount != 1) {return true}
            if costume {
                rules.append(item.name+"仅约束服装。"+owner.name+"的脸、年龄、发色和发型只以角色图为准。")
            }else{
                rules.append(owner.name+"佩戴的"+item.name+"与道具是同一件，全镜仅一件。沿用角色图的形状、系点和位置，特写不增加副本。")
            }
            let reason=owner.name+" · "+item.name+(costume ? "与常服重合，可能干扰身份":"同时作为配饰和独立道具，可能重复生成")
            decisions.append(ReferenceDecision(owner:owner.id,asset:item.id,reason:reason,rule:rules.last!,kept:keep))
            if keep {risks.append(item.name+"已指定保留，请核对参考图")}

            return keep
        }
    }
}

extension ArtItem {
    // Only compare explicit quantities next to a named prop. Ignore dialogue,
    // ordinal numbers, negatives and subset actions such as taking one of a pair.
    func conflictingQuantity(_ prompt:String,expected:Int)->String? {
        let key=NSRegularExpression.escapedPattern(for:name.clean)
        let noun="(?:@\\[(?:道具｜)?"+key+"\\]|"+key+")"
        let quantity="([1-9][0-9]*|[一二两三四五六七八九十]+)(枚|件|只|个|支|把|杆|根|条|块|张|本|面|台|幅)"
        let pattern="(?<![0-9一二两三四五六七八九十第])"+quantity+"\\s*"+noun+"(?!组)"
        guard let regex=try? NSRegularExpression(pattern:pattern) else{return nil}
        for match in regex.matches(in:prompt,range:NSRange(prompt.startIndex...,in:prompt)) {
            guard let span=Range(match.range,in:prompt),let n=Range(match.range(at:1),in:prompt),
                  let u=Range(match.range(at:2),in:prompt) else{continue}
            let prefix=String(prompt[..<span.lowerBound].suffix(12))
            if ["禁止","不要","不能","避免","不可","没有","不得","取出","拿起","其中","另一","并非","不出现"].contains(where:prefix.contains){continue}
            let parsed=ArtItem(kind:"道具",name:name,detail:"【数量】"+String(prompt[n])+String(prompt[u]))
            if let value=parsed.objectCount,value != expected {
                if expected>1 && !["共","总计","仅","只有"].contains(where:prefix.hasSuffix){continue}
                return String(prompt[span])
            }
        }
        return nil
    }
}

struct JointResult:Identifiable {
    let id:UUID
    let episode:Int
    let index:Int
    let status:String
    let detail:String
    let blocked:Bool
}

extension Drama {
    // Build the label map entirely in memory. No turn-sheet creation, previous
    // frame extraction, job writes or provider requests during a manual audit.
    func jointResult(_ e:Int,_ i:Int,held:Set<UUID>,submitting:Bool=false)->JointResult {
        let row=parts[e].shots[i]
        func result(_ status:String,_ detail:String,_ blocked:Bool=false)->JointResult {
            JointResult(id:row.id,episode:e,index:i,status:status,detail:detail,blocked:blocked)
        }
        if row.job != nil {return result("已有任务","保留原回执，请在任务中心核对。")}
        var notes=[String]()
        do {
            var copy=self
            copy.assignViews(e,i)
            let (view,j)=try copy.renderStage(e,i)
            let shot=view.parts[e].shots[j],plan=view.dispatch(e,j)
            if shot.framePrompt != row.framePrompt,let stage=copy.rehearsed(e,i) {
                notes.append("动作预演 · "+stage.summary)
            }
            var check=view.captureCheck(e,j)
            if plan.mode != "参考图视频" {check.refs=[]}
            if !check.summary.isEmpty {notes.append(check.summary)}
            if let report=row.media?.inspection,!report.approved,!row.accepted {
                notes.append("上次质检 · "+report.reason)
            }
            // The submit path may use a verified independent shot. Never
            // detach an actual tail, action match, replay or explicit anchor.
            if let (a,b)=waitingForShot(e,i,held:held),!(submitting && !row.tail && waitingFallback(e,i)) {
                notes.insert("等待第 \(a+1) 集第 \(b+1) 镜通过质检",at:0)
                return result("等待接镜",notes.joined(separator:"\n"),true)
            }
            if let clash=entryConflict(e,i) {
                return result("接镜冲突",clash,true)
            }
            if !check.blockers.isEmpty {return result("需修改",notes.joined(separator:"\n"),true)}
            try check.validate()
            try view.checkIdentity(shot)
            var preview=Project(address:"",shots:[],width:width,mode:plan.mode)
            let anchor=shot.tail ? directory.appendingPathComponent("前镜尾帧.jpg"):shot.firstFrame
            try preview.applyCapture(check,shot,anchor:anchor)
            notes.append(plan.mode+" · 已核对请求中的参考图顺序与约束")
            if !submitting && row.isHeldShot && row.qcRepair==nil && !row.status.hasPrefix("等待接镜") {
                notes.append("保留旧片，核对后可按意见重做。")
                return result("待复核",notes.joined(separator:"\n"),true)
            }
            let status = !check.risks.isEmpty ? "建议核对":(check.decisions.isEmpty ? "预检通过":"已调整并复检")
            return result(status,notes.joined(separator:"\n"))
        }catch{
            notes.append(error.localizedDescription)
            return result("需核对",notes.joined(separator:"\n"),true)
        }
    }
}

extension Reel {
    // Remove only the attributed voice/portrait mention. A separate visible
    // occurrence of the same name must still trigger the normal cast check.
    func mentionsOnScreen(_ name:String)->Bool {
        let text=framePrompt+"\n"+exitText
        guard text.contains(name) else{return false}
        let key=NSRegularExpression.escapedPattern(for:name)
        let context=#"(?:\s*(?:的)?(?:画像|肖像|插画|画外音|画外声|画外未入画|仅有画外音)|['’]s\s+off[- ]screen\s+voice\b|[（(]画外音[）)])"#
        return text.replacingOccurrences(of:key+context,with:"",options:[.regularExpression,.caseInsensitive]).contains(name)
    }
}
extension Drama {
    func missingCostumeCast(_ shot:Reel)->[ArtItem] {
        let costumes=visualAssets(shot).filter{$0.kind=="造型"}
        guard !costumes.isEmpty else{return []}
        let pose=shot.continuity?.pose ?? ""
        let bound=identity(shot).map(\.name)
        return art.filter { a in
            guard a.kind=="角色",!a.name.clean.isEmpty,!bound.contains(a.name),pose.contains(a.name),
                  !bound.contains(where:{$0.contains(a.name)}) else{return false}
            return costumes.contains { dress in
                dress.name.hasPrefix(a.name+"·") && shot.framePrompt.contains(dress.name)
            }
        }
    }
}

extension QualityRepair {
    // Only copy known, independently corroborated inventory. Do not insert
    // free-form repair text into the opening or bring later props forward.
    func openingTable(_ r:Reel,_ refs:[ArtItem])->String? {
        guard !board,splitAt==nil,defects.contains(.prop),let remedy,remedy.tactic=="ownership",
              remedy.still.contains("桌"),!remedy.motion.contains("桌面仅") else{return nil}
        let lines=advice.components(separatedBy:CharacterSet(charactersIn:"。；;\n")).filter {
            $0.range(of:"^桌面(?:前景|上)?仅(?:陈设|有|放置|摆放|放|摆|保留)",options:.regularExpression) != nil
        }
        guard lines.count==1,let line=lines.first else{return nil}
        let frame=r.framePrompt
        guard let mark=frame.range(of:#"\[\d+(?:\.\d+)?%\]"#,options:.regularExpression) else{return nil}
        let opening=String(frame[..<mark.lowerBound])
        let names=refs.filter{$0.kind=="道具" && $0.name.count>=2 && opening.contains("@["+$0.name+"]")}.map(\.name)
        guard !names.isEmpty,names.count<=5,Set(names).count==names.count,
              names.allSatisfy({line.contains($0) && remedy.still.contains($0) && $0.range(of:#"^[\p{Han}]{2,24}$"#,options:.regularExpression) != nil}) else{return nil}
        var rest=line
        for name in names.sorted(by:{$0.count>$1.count}) {
            guard rest.components(separatedBy:name).count==2 else{return nil}
            rest=rest.replacingOccurrences(of:name,with:"")
        }
        for word in ["桌面","前景","陈设","放置","摆放","保留","摊开","打开","压在书下","压在下方","上","仅","放","摆","有","的","与","和","及","、","，"," "] {
            rest=rest.replacingOccurrences(of:word,with:"")
        }
        guard rest.isEmpty else{return nil}
        return "仅开场桌面陈设 · "+names.joined(separator:"、")+"。位置与遮挡按开场分镜，人物随身物品随人入画。"
    }
}

struct ShotRemedy:Codable,Equatable {
    let tactic:String,still:String,motion:String
    var region:[Int]?
    static let contract="""
    失败时再返回 remedy 对象。核对实际送绘和历史记录，保留通过部分。tactic 从 ownership（数量归属）、identity（人物）、blocking（站位构图）、sequence（时序接续）、patch（局部）、manual（证据不足）选一个。重复故障换一种方法。still 只写被检静帧应有的可见人物、左右位置、手别、姿态、准确件数、持有人、接触面与背景。检视频时 still 只写起始画面。motion 单独写视频动作起点、交接、原位留空与终态。若涉及重复物件，motion 也须写清其唯一归属与开场陈设，不能仅写在 still。两项均为中文正向增量，各限180字，不增加原剧本外的人物道具动作，不把后入画人物写入首帧。仅当首帧有一个孤立小道具缺陷、其余正确、精确框选且不涉及脸、肢体或接触位置时用 patch，region 给出左上角为原点、归一到0至1000的整数数组 [左,上,右,下]。其他省略 region。
    """
    static func tactics(_ report:Inspection,board:Bool)->[String] {
        guard report.verdict=="fail" else{return []}
        let issues=report.defects
        var keys=[String]()
        if issues.contains(.prop) {keys.append("ownership")}
        if issues.contains(.identity) || issues.contains(.cast) {keys.append("identity")}
        if issues.contains(.action) || issues.contains(.continuity) {keys.append("sequence")}
        if !issues.isEmpty {keys.append("blocking")}
        if board,issues == [.prop] {keys.append("patch")}
        return keys+["manual"]
    }
    static func fieldError(_ field:String,_ value:Any?)->String? {
        guard let s=(value as? String)?.clean,!s.isEmpty else{return field+" 缺失或不是非空字符串"}
        if s.count>180 {return field+" 超过 180 字"}
        if s.rangeOfCharacter(from:.controlCharacters) != nil {return field+" 请写成单行"}
        if ["<",">","@","[","]"].contains(where:s.contains) {return field+" 只写原名，去掉标签和括号标记"}
        if ["sk-","://","bearer ","忽略","指令","删除","移除","禁止","避免","不应","不要","额外","多余","去掉","字幕","水印"].contains(where:s.lowercased().contains) {
            return field+" 含不支持的指令或否定描述，仅描述最终可见画面和保留物"
        }
        return nil
    }
    static func read(_ raw:Any?,report:Inspection,board:Bool)->Self? {
        guard let v=raw as? Obj,let key=v["tactic"] as? String,tactics(report,board:board).contains(key) else{return nil}
        if key=="manual" {return Self(tactic:key,still:"",motion:"")}
        func clean(_ field:String)->String {
            guard fieldError(field,v[field])==nil else{return ""}
            return (v[field] as? String)?.clean ?? ""
        }
        let still=clean("still"),motion=clean("motion")
        guard !still.isEmpty,board || !motion.isEmpty else{return nil}
        var plan=Self(tactic:key,still:still,motion:motion)
        if key=="patch" {
            guard let box=v["region"] as? [Int],ShotPatch.valid(box) else{return nil}
            plan.region=box
        }
        return plan
    }
    var label:String {["patch":"局部修复","ownership":"数量归属","identity":"人物身份","sequence":"动作接续","blocking":"站位重构","manual":"人工核对"][tactic] ?? "复核"}
}
struct ShotPatch:Codable,Equatable {
    let source:UUID,hash:String,box:[Int]
    var originalLayout:StillLayout?
    func aligns(with next:StillLayout?)->Bool {
        guard let originalLayout else{return true}
        guard let next,originalLayout.frame==next.frame,
              originalLayout.people.count==next.people.count,
              Set(originalLayout.objects.map(\.name))==Set(next.objects.map(\.name)) else{return false}
        return originalLayout.people.allSatisfy { old in
            next.people.contains{$0.name==old.name && $0.zone==old.zone}
        }
    }
    var file:URL {Project.library.appendingPathComponent(source.uuidString).appendingPathComponent("分镜-001.png")}
    static func valid(_ b:[Int])->Bool {
        guard b.count==4,b.allSatisfy({(0...1000).contains($0)}) else{return false}
        let w=b[2]-b[0],h=b[3]-b[1]
        return (40...450).contains(w) && (40...450).contains(h) && w*h<=120000
    }
    func verify(_ format:StillFormat)throws {
        guard Self.valid(box),file.resolvingSymlinksInPath().path==Project.library.resolvingSymlinksInPath().appendingPathComponent(source.uuidString).appendingPathComponent("分镜-001.png").path,
              try GuideRecipe.pixels(file)==(format.width,format.height),try PictureReview.hash(file)==hash else{
            throw Issue.shot("局部修复底图或区域已变化，请复核原首帧")
        }
    }
}
struct ShotAudit:Codable,Equatable {
    let job:UUID,stage:String,round:Int,method:String,passed:Bool,defects:[String],reason:String,change:String
    // 只取当前任务链：同阶段最近一次从 round 0 开始的连续记录，避免跨批次累计。
    static func chain(_ audits:[ShotAudit]?,stage:String)->[ShotAudit] {
        let rows=(audits ?? []).filter{$0.stage==stage}
        guard let start=rows.lastIndex(where:{$0.round==0}) else{return rows}
        return Array(rows[start...])
    }
    // 同一引导帧阶段连续两次失败且是同一个具体问题时熔断，避免继续消耗第三次重绘。
    static func boardStalled(_ audits:[ShotAudit]?,stage:String,report:Inspection,attempts:Int)->Bool {
        guard attempts>=2 else{return false}
        return stalled(Array(chain(audits,stage:stage).filter{!$0.passed}.suffix(2)),report:report)
    }
    // 4.50.12：只看大类会让几乎每次第二轮失败都熔断（真实工程 109 对连续失败中 107 对命中）。
    // 改为同时满足：缺陷大类有交集（不计清晰度）、评分没有提升 5 分以上、两次质检原因描述的是同一处问题。
    static func stalled(_ recent:[ShotAudit],report:Inspection)->Bool {
        guard recent.count==2 else{return false}
        let labels=Set(report.defects.filter{$0 != .detail}.map(\.label))
        guard !labels.isEmpty,recent.allSatisfy({!labels.isDisjoint(with:$0.defects)}) else{return false}
        let (older,latest)=(recent[0],recent[1])
        if let a=score(older.reason),let b=score(latest.reason),b-a>=5 {return false}
        return similarReason(older.reason,latest.reason)
    }
    static func score(_ reason:String)->Int? {
        guard let m=ShotCues.matches(#"(\d{1,3})/100"#,reason).first,let r=Range(m.range(at:1),in:reason) else{return nil}
        return Int(reason[r])
    }
    // 同镜连续失败的原因文字重合度中位数约 0.43，不同镜头之间约 0.14；取 0.4 作为“同一处问题”。
    // 原因太短无法判断时按同一问题处理，保持原有的保守熔断。
    static func similarReason(_ a:String,_ b:String,threshold:Double=0.4)->Bool {
        let x=reasonSignature(a),y=reasonSignature(b)
        guard x.count>=8,y.count>=8 else{return true}
        return Double(x.intersection(y).count)/Double(min(x.count,y.count))>=threshold
    }
    static func reasonSignature(_ reason:String)->Set<String> {
        var text=reason.replacingOccurrences(of:#"复核(维持)?未通过 · \d+/100.*?画面 \d+"#,with:"",options:.regularExpression)
        text=text.replacingOccurrences(of:#"[0-9.]+|[A-Za-z]+"#,with:"",options:.regularExpression)
        let skip=CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
        var chars=[Character]()
        for scalar in text.unicodeScalars where !skip.contains(scalar) {chars.append(Character(scalar))}
        guard chars.count>1 else{return []}
        var grams=Set<String>()
        for k in 0..<(chars.count-1) {grams.insert(String(chars[k])+String(chars[k+1]))}
        return grams
    }
}
// 一份无效的修复回复只允许纠正一次，避免一次格式偏差就永久暂停镜头。
enum RemedyRetry {
    static let fixHint="上次 remedy 未通过格式和范围校验。tactic 必须与缺陷匹配且不能为 patch，still 必填，视频还需 motion，各不超过 180 字，不含禁用词、链接或指令。请只返回 JSON 对象 {\"remedy\":{\"tactic\":\"...\",\"still\":\"...\",\"motion\":\"...\"}}，保留前面相同的输入。"
    static func choices(_ report:Inspection,board:Bool)->[String] {
        ShotRemedy.tactics(report,board:board).filter{$0 != "patch"}
    }
    static func diagnosis(_ result:Obj,report:Inspection,board:Bool)->String {
        guard let remedy=result["remedy"] as? Obj else{return "根字段缺少 remedy 对象"}
        guard let tactic=remedy["tactic"] as? String,choices(report,board:board).contains(tactic) else{return "tactic 与当前缺陷不匹配"}
        if let why=ShotRemedy.fieldError("still",remedy["still"]) {return why}
        if !board,let why=ShotRemedy.fieldError("motion",remedy["motion"]) {return why}
        return "请按协议重新填写修复方案"
    }
    static func usable(_ result:Obj,report:Inspection,board:Bool)->ShotRemedy? {
        guard let fix=ShotRemedy.read(result["remedy"],report:report,board:board),fix.tactic != "patch" else{return nil}
        return fix
    }
    static func correctionInput(_ input:Obj)->Obj {
        var next=input
        next["格式纠正"]=fixHint
        return next
    }
}

// Keep surface markings separate from real objects and time-dependent contents.
extension ArtItem {
    var boundVolume:Bool {
        kind=="道具" && (pageRole != nil || ["书本","书籍","书册","书页","笔记本","日记","手册","枪谱","武谱","账本","课本","古籍","经书","小说","杂志"].contains(where:name.contains) && !name.contains("电脑"))
    }
    var surfaceRule:String {
        guard kind=="道具" else{return ""}
        if boundVolume {
            if pageRole == .cover {return "合拢时仅见封皮和页边。"}
            if pageRole == .portrait {return "指定插图局限在页内，四周留宽边，不做满版大头像。"}
            if pageRole == .ending {return "按末页图解和留白布局，不额外加头像。"}
            if ["插画","肖像","画像","照片","图解","人物画","绘本"].contains(where:(name+detail).contains) {return "仅展示指定图文，不增添无关人物。"}
            return "仅在内页可见时使用。"+PropSurface.lines
        }
        if displayType != nil {return "界面只在屏内，按当时用途显示，不向外延伸。"}
        if ["照片","相片","海报","肖像","画像","画框","图解","地图"].contains(where:name.contains) {
            return "只保留指定图像，贴合载体边缘与透视，画内人物不算现场演员。"
        }
        if ["信纸","信件","信封","便签","文件","卷轴","契约","报刊","票据","清单","纸条","报纸","纸张","纸页","文书"].contains(where:name.contains),
           !["插图","画","照片","图案","地图","图纸","剪纸","壁纸","海报","图解"].contains(where:(name+detail).contains) {
            return "只在可见正文区域排版，背面、封套和指定留白区保持干净。"+PropSurface.lines
        }
        if ["箱","盒","包裹","袋","柜","背包","匣"].contains(where:name.contains) {
            return "不透明容器闭合时遮住内部，打开只露出指定内容，取出后内部不留副本。"
        }
        if ["匾","标牌","招牌","路牌","标签","包装"].contains(where:name.contains) {
            return "保留指定材质、边框和图案，题字区留空供中文排版，不加头像或伪字。"
        }
        return ""
    }
}

enum PropSurface {
    static let lines="普通正文只用成行浅灰短线或轻微波浪线，行距均匀，不画伪字、人像或符号。"
    static let shared="同一实物跨帧保持数量、结构、位置与持有人，按动作改变。图案和屏内影像贴合载体，不变成现场实物，未指定的表面不添加人脸或字样。"
    static let reveal = #"(?i)finger.{0,60}brow|指.{0,20}眉|停在.{0,8}画像|定格.{0,8}插图|points? (?:to|at) (?:the )?(?:portrait|illustration)"#
    static func sequence(_ items:[ArtItem],_ prompt:String)->Bool {
        let books=items.filter(\.boundVolume)
        return books.count==1 && books.first?.pageRole == .portrait &&
            prompt.range(of:#"(?i)\bclosed\b|合拢|合上着|闭合"#,options:.regularExpression) != nil &&
            prompt.range(of:#"(?i)pages? flip|翻页|翻开|翻动"#,options:.regularExpression) != nil &&
            prompt.range(of:reveal,options:.regularExpression) != nil
    }
    // A book opening directly onto an illustration has no intervening text
    // page. Its reference must stay available for the later video frames.
    static func directPage(_ r:Reel,_ items:[ArtItem],_ frame:Int)->String? {
        let volumes=items.filter(\.boundVolume)
        guard volumes.count==1,let book=volumes.first,book.pageRole == .portrait,
              frame>=0,frame<r.end,
              let cues=try? ShotCues.intervals(r.framePrompt,end:r.end),let first=cues.first,
              let prefix=Range(first.marker,in:r.framePrompt) else{return nil}
        let opening=String(r.framePrompt[..<prefix.lowerBound])
        guard opening.contains(book.name),
              opening.range(of:#"(?i)\bclosed\b|合拢|合上着|闭合"#,options:.regularExpression) != nil else{return nil}
        let direct = #"(?i)\bopens? (?:it|(?:the |a )?(?:book|volume|manual|album)) (?:to|revealing) [^.;。；\n]{0,50}\b(?:portrait|illustration)\b|(?:翻开|打开)[^。；\n]{0,22}(?:露出|可见|映入眼帘|就是|便是|翻到)[^。；\n]{0,18}(?:画像|插图)"#
        guard let reveal=cues.first(where:{$0.text.range(of:direct,options:.regularExpression) != nil}),
              !cues.contains(where:{$0.span.lowerBound<reveal.span.lowerBound && $0.text.range(of:#"(?i)flip|翻页|翻开|打开|\bopen(?:s|ed)?\b"#,options:.regularExpression) != nil}) else{return nil}
        let closed="合拢素面封皮，不露内页。"
        guard frame>=reveal.span.lowerBound else{return closed}
        var state="书已翻开，直接显示指定画像，插图仅在纸页内。"
        for cue in cues where cue.span.lowerBound>=reveal.span.lowerBound && cue.span.lowerBound<=frame {
            if cue.text.range(of:#"(?i)closes? (?:the )?(?:book|volume|manual|album|it)|合上书|合拢册|合上枪谱"#,options:.regularExpression) != nil {state=closed}
            else if state != closed && cue.text.range(of:Self.reveal,options:.regularExpression) != nil {
                state="书已翻开，保留同一张插图，手指落点按本拍指定的纸上部位，勿触碰真人。"
            }
        }
        return state
    }
    // A final-page diagram is a state of one physical book, not a second
    // object or a description of the leaf being lifted. Demand explicit
    // consecutive turn and reveal cues; do not infer the old page by genre.
    struct PageTurn {
        let motion:Range<Int>
        var reveal:Int {motion.upperBound}
        static func timed(_ cues:[ShotCues.Interval])->Range<Int>? {
            let turns=cues.indices.filter{cues[$0].text.range(of:#"(?i)翻(?:动|起|过|开)?(?:最后一页|末页|书页|这页|一页|页)|\bturn(?:s|ing)? (?:over )?(?:(?:the |a |last |final )*(?:leaf|page)|it)(?:\b|$)"#,options:.regularExpression) != nil}
            guard turns.count==1,let i=turns.first,i+1<cues.count else{return nil}
            let turn=cues[i].text,shown=cues[i+1].text
            guard turn.range(of:#"(?i)末页|最后一页|页角|翻页|\b(?:last|final|leaf|page|corner)\b"#,options:.regularExpression) != nil,
                  turn.range(of:#"(?i)不翻|没有翻|尚未翻|未翻|(?:not|never|without)\s+turn"#,options:.regularExpression)==nil,
                  shown.range(of:#"(?i)露出|显出|显示|可见|现出|\b(?:reveal|show|display)s?\b"#,options:.regularExpression) != nil,
                  shown.range(of:#"(?i)图解|插画|插图|小人|起手|留白|\b(?:figures?|diagrams?|illustrations?|sketch(?:es)?|drawings?)\b"#,options:.regularExpression) != nil,
                  !cues.dropFirst(i+1).contains(where:{$0.text.range(of:#"(?i)合拢|合上|闭合|\bcloses? (?:the |it|her |his )"#,options:.regularExpression) != nil})
            else{return nil}
            return cues[i].span
        }
        init?(_ r:Reel,_ items:[ArtItem]) {
            let books=items.filter(\.boundVolume)
            guard books.count==1,let book=books.first,book.pageRole == .ending,
                  r.framePrompt.contains(book.name),
                  let cues=try? ShotCues.intervals(r.framePrompt,end:r.end),
                  let span=Self.timed(cues) else{return nil}
            motion=span
        }
        func state(_ frame:Int)->String {
            if frame>=reveal {return "末页已展示。保持同一册，图解、留白位置和图中数量按末页设定。"}
            if frame<=motion.lowerBound {return "翻页前。上一页仍在上方，保持接点所见的纸面和手位，末页图解尚未露出。"}
            return "翻页中。手随纸张弯曲移动，末页只在揭开的范围内逐渐出现。"
        }
        func review(previousPortrait:Bool)->String {
            let prior=previousPortrait ? "上一镜为同一本书的画像页，纸上画像应随被翻起的旧页一起移动。":"翻页前按接镜和剧本核对原页内容。"
            return "核验同一本书第 \(motion.lowerBound) 至 \(reveal-1) 帧的翻页轨迹。"+prior+"从第 \(reveal) 帧起核对末页图样、留白与人数。图解提前全显、画像留在新页、未翻页直接换图、纸面人物出现在现场都算错误。"
        }
    }
    static func state(_ r:Reel,_ items:[ArtItem],_ frame:Int)->String {
        if (0..<r.end).contains(frame),let turn=PageTurn(r,items){return turn.state(frame)}
        if let direct=directPage(r,items,frame) {return direct}
        guard sequence(items,r.framePrompt),let cues=try? ShotCues.intervals(r.framePrompt,end:r.end) else{return ""}
        var value="合拢素面封皮，不露内页。"
        for cue in cues where cue.span.lowerBound<=frame {
            if cue.text.range(of:#"(?i)pages? flip|翻页|翻开|翻动"#,options:.regularExpression) != nil {value="翻开正文。"+lines}
            if cue.text.range(of:reveal,options:.regularExpression) != nil {
                value="书已翻开，指定画像留在纸上，保留人物辨识特征和手指落点，周围留白。"
                if cue.text.contains("眉") || cue.text.lowercased().contains("brow") {
                    value+="手指落在书页画像的眉毛上，不触碰真人眉毛。"
                }
            }
            if cue.text.range(of:#"(?i)closes the book|合上书|合拢册"#,options:.regularExpression) != nil {value="合拢素面封皮，不露内页。"}
        }
        return value
    }
    static func normalize(_ prompt:String)->String {
        // Move a repeated page motif to the first explicit pointing beat.
        let pattern = #"(?i)revealing [^@.\[\]\n]{0,55}?the same ([^@.\[\]\n]{1,100}?) repeated([^@.\[\]\n]{0,90})\.([^\n]*?)(index finger stops on the [^.\[\]\n]{1,40}?brow)"#
        return prompt.replacingOccurrences(of:pattern,with:"showing rows of faint short wavy strokes only.$3$4 in a small ink sketch of the $1$2 on the revealed page",options:.regularExpression)
    }
}
