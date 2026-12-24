import Foundation
import CryptoKit

// Planning notes are deliberately separate from conditioning text. A question or a
// future answer must never be pasted into a reference label or an H3/FLUX prompt.
struct ShotLink:Codable,Equatable {
    var entry:String
    var transition:String
    var place:String
    var light:String
    var hook:String

    var valid:Bool {
        ["open","continue","match","cut","time"].contains(transition) &&
        !entry.clean.isEmpty && [entry,hook,place,light].allSatisfy{
            $0.count<=180 && !$0.contains("://") && !$0.lowercased().contains("sk-") && !$0.contains("\n")
        }
    }
    var label:String {
        switch transition {
        case "continue":return "连续动作"
        case "match":return "同场换机位"
        case "time":return "时间变化"
        case "cut":return "转场"
        default:return "开场"
        }
    }
}

enum StoryContinuity {
    static let editorial="""
    先在内部逐场核对因果。每段按上一段留下的具体问题、动作或证物起笔，给出一个新信息或反应，再留下原文支持的可见接点。不要倒退、重复已经完成的动作、提前兑现伏笔或虚构反转。
    跨集只承接上集尚未兑现的选择、疑问或后果。若本集原文开场直接回应，以本集已有的动作或对白回应一次；若有跳时、换地、倒叙、刻意延迟揭晓，保持原顺序，用本集已有线索交代变化，禁止重拍上集或强行解答。非终集结尾优先保留原有未决问题、反应、未完成动作或关键物件，给后续留钩子。剧终按原文收束，不追加预告。
    邻集摘录只供核对伏笔和边界，不得移入本集。时码、数字、说话人、否定与承诺含义不变，禁止擅自增加旁白解释、跨集人物、道具或台词。
    """
    static let direction="""
    每镜只有一个叙事目标。frame 定住开场的构图、人物方位、可见道具和光线。motion 按起势、发展、收势安排可拍的连续事件，写清谁先动、谁反应、相机何时跟随或停下。可写相对节奏，不硬塞多个场景，不虚构原文未给出的左右手或道具。
    逐镜校对上一镜最后可见状态与本镜首帧。接续动作从已经到达的位置继续，同场换机位保持人物左右、视线轴、持物手、道具数量与归属、服装、天气、窗外明暗。人物进入或离开要有来源和去向。明确转场只承接因果，不复制画面。相同布景各机位复用同一场景资产主图，同一实物复用同一道具编号。镜号与场号分开，换景别不换场号。时间以本场原文为准，夜戏不能套用日光风格。
    每镜另附 link 对象，含五个单行短字符串。entry 是本镜第一个可见状态，transition 是从前镜到本镜的方式（首镜 open、同动作 continue、同场换机位 match、换地 cut、跳时 time），place 是同一物理空间的固定名称（不含机位和编号），light 为本场时间与照明，hook 仅写本镜留下的一个可见接点或原文问题，不写后续答案。末镜若已完结则 hook 为空。
    在 frame 和 motion 里只拍本镜。衔接建议仅写在 continuity.next，剪辑时机写在 beat.cut。禁止把上下集摘要、剪辑口令、钩子标签、下一镜事件放进生成描述。
    """
    static let polish="""
    frame 只写可见的初态、场景、构图和光源。motion 按先后写清主体、动作、相机运动与最后停留的位置。道具转手时明确交出者、接收者和交接前后归属。不得为凑节奏加戏。
    对每一对相邻镜按 link.entry、前镜 handoff、hook 和本镜原文核对。previous、next 和邻集线索只供校验。跨批也要核对头尾。严禁回到已离开的空间、重新完成上镜动作、抢拍下镜、遗漏关键反应。时空切换保留原有过渡，正常反打可换构图。角色、动作、时段与道具以 sourceBeat 或本集原文为准。frame 和 motion 不写剪辑指令或邻集内容。
    """
    static let audit="""
    逐对检查接点是否兑现或有意保留。接错、重复、抢拍或无依据变天须 fix，给出本镜可拍的完整修正；若改了开场、空间、光线或钩子，同步给出完整 link。相邻角色变化要检查进出动机，首镜核对上集最后的问题，末镜核对下集边界。仅有原文无法支持的实质冲突才 block，不因缺少悬念而编造事件。
    """
}

extension Chapter {
    func boundaryExcerpt(opening:Bool)->String {
        let lines=script.components(separatedBy:.newlines).map(\.clean).filter{
            !$0.isEmpty && $0 != name && !$0.hasPrefix("《") &&
            $0.range(of:#"^第[一二三四五六七八九十百零两0-9 ]+[章集回]"#,options:.regularExpression)==nil
        }
        if opening {return String(lines.prefix(3).joined(separator:" ").prefix(145))}
        return String(lines.suffix(4).joined(separator:" ").suffix(175))
    }
}

extension Drama {
    func episodeContext(_ e:Int,sourceOnly:Bool=false)->String {
        guard parts.count>1 else{return "单篇作品，按原文结尾收束。"}
        var cues=[String]()
        if e>0 {
            let prev=parts[e-1]
            let end=prev.shots.last(where:\.included)
            let unresolved=end?.link?.hook.clean ?? ""
            let note=prev.ending.clean.isEmpty ? end?.captureOnly.handoff ?? "":prev.ending
            let excerpt=prev.boundaryExcerpt(opening:false)
            cues.append("上集收束（仅核对因果） "+excerpt)
            if !sourceOnly {
                if !unresolved.isEmpty {cues.append("上集未决点 "+unresolved)}
                let state=note.components(separatedBy:"下一镜").first?.clean ?? ""
                if !state.isEmpty {cues.append("离场状态（只核对本集仍在场的人物、持物与造型） "+String(state.prefix(160)))}
            }
        }
        if e+1<parts.count {
            cues.append("下集开场边界（严禁提前拍摄） "+parts[e+1].boundaryExcerpt(opening:true))
        }else{cues.append("当前为最后一集或章，按原作结局收束。")}
        return cues.joined(separator:"\n")
    }
}

enum SetLight:String {
    case night="夜间",dawn="清晨",day="白天",dusk="傍晚"
    static func detect(_ value:String)->Self? {
        let s=value.lowercased()
        if ["天亮","清晨","晨光","黎明","拂晓","破晓","dawn","sunrise"].contains(where:s.contains){return .dawn}
        if ["傍晚","黄昏","落日","日落","夕阳","dusk","sunset","twilight"].contains(where:s.contains){return .dusk}
        if ["夜","午夜","凌晨","night","after dark"].contains(where:s.contains){return .night}
        if ["清早","白天","白昼","日间","日景","正午","上午","下午","中午","日光","daytime","daylight","morning"].contains(where:s.contains){return .day}
        return nil
    }
    var instruction:String {
        switch self {
        case .night:return "Night scene, dark exterior and windows, consistent practical lighting."
        case .dusk:return "Dusk, fading evening light."
        case .dawn:return "Dawn, soft early light."
        case .day:return "Daytime, consistent daylight."
        }
    }
    func resolve(_ text:String)->String {
        guard self != .day else{return text}
        return text.replacingOccurrences(of:#"\b(?:natural|bright|broad|full|soft|direct|warm|clear)\s+(?:daylight|sunlight)\b"#,with:"motivated scene lighting",options:[.regularExpression,.caseInsensitive])
    }
}

extension Reel {
    var setLight:SetLight? {
        SetLight.detect(scene) ?? SetLight.detect(link?.light ?? "") ??
        SetLight.detect(String(framePrompt.split(separator:"\n").first?.prefix(160) ?? ""))
    }
    var placeNames:Set<String> {
        let name=scene.replacingOccurrences(of:#"^\s*\d+[-.－]\d+\s*"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"[（(].*?[）)]"#,with:"",options:.regularExpression)
        return Set(name.components(separatedBy:CharacterSet(charactersIn:"·｜| /")).filter{
            $0.count>=2 && SetLight.detect($0)==nil && !["近景","特写","远景","中景","全景","微距","俯拍","连续","内景","外景","次日","正面","背面"].contains($0)
        })
    }
    var detailInsert:Bool {
        let place=scene.replacingOccurrences(of:#"^\s*\d+[-.－]\d+\s*"#,with:"",options:.regularExpression)
        return ["工作台","临窗工作台","柜台","案台","桌面","桌边","台面","桌前","近景","微距"].contains(place) || (place.hasSuffix("特写") && place.count<=6)
    }
}

extension Drama {
    func previousIndex(_ e:Int,_ i:Int)->(Int,Int)? {
        if let j=parts[e].shots.indices.prefix(i).last(where:{parts[e].shots[$0].included}) {return (e,j)}
        for n in parts.indices.prefix(e).reversed() {
            if let j=parts[n].shots.indices.last(where:{parts[n].shots[$0].included}) {return (n,j)}
        }
        return nil
    }

    // This relation never changes user-defined scene groups, look scopes or shot IDs.
    func sameSet(_ e:Int,_ j:Int,_ i:Int)->Bool {
        let shots=parts[e].shots,a=shots[j],b=shots[i]
        guard a.included,b.included,look(a)==look(b),!wardrobeBoundary(a,b),
              !cutBetween(a,b),!["cut","time","open"].contains(b.link?.transition ?? "") else{return false}
        if let x=a.setLight,let y=b.setLight,x != y {return false}
        if a.sceneID != nil || b.sceneID != nil {return a.sceneID != nil && a.sceneID==b.sceneID}
        let p=a.link?.place.clean ?? "",q=b.link?.place.clean ?? ""
        if !p.isEmpty && !q.isEmpty {return p==q}
        if group(e,i).contains(j) {return true}
        let shared=Set(a.refs).intersection(b.refs)
        if art.contains(where:{$0.kind=="场景" && shared.contains($0.id)}) {return true}
        guard art.contains(where:{$0.kind=="角色" && shared.contains($0.id)}) else{return false}
        let lhs=a.placeNames,rhs=b.placeNames
        if !lhs.isDisjoint(with:rhs) {return true}
        if lhs.contains(where:{x in rhs.contains(where:{y in min(x.count,y.count)>=3 && (x.hasSuffix(y) || y.hasSuffix(x))})}) {return true}
        let cue=(a.continuity?.next ?? "")+" "+(a.beat?.cut ?? "")
        if b.detailInsert && rhs.contains(where:{cue.contains($0) || ($0.hasSuffix("特写") && cue.contains("特写"))}) {return true}
        // Return from an insert to the previous table or room. Never look through
        // a time jump or use a matching actor alone as evidence of the location.
        if a.detailInsert,let h=shots.indices.prefix(j).last(where:{shots[$0].included}) {
            let wide=shots[h]
            return wide.sceneID==nil && !cutBetween(wide,a) && look(wide)==look(a) &&
                   !wide.placeNames.isDisjoint(with:rhs) && (wide.setLight==nil || b.setLight==nil || wide.setLight==b.setLight)
        }
        return false
    }

    func lighting(_ e:Int,_ i:Int)->SetLight? {
        let shots=parts[e].shots
        let r=shots[i]
        if let light=r.setLight {return light}
        guard sceneLock==true,smartDispatch else{return nil}
        var n=i
        while let j=shots.indices.prefix(n).last(where:{shots[$0].included}) {
            if sameSet(e,j,n) {
                if let light=shots[j].setLight {return light}
                n=j
            }else{
                // A direct move indoors on a rainy night changes location, not time.
                let cue=shots[j].continuity?.next ?? ""
                if !cutBetween(shots[j],shots[n]),shots[j].setLight == .night,
                   ["店内","屋内","进门","室内"].contains(where:cue.contains) {return .night}
                break
            }
        }
        return nil
    }
    func captureLook(_ e:Int,_ i:Int)->String {
        let style=look(parts[e].shots[i])
        guard let light=lighting(e,i) else{return style}
        return light.resolve(style)+"\n"+light.instruction
    }
}

extension Drama {
    // Use the same empty set for a change of camera. Keep all editorial bindings,
    // including close-up details. A selected/locked plate always wins.
    func sharedPlate(_ prior:Reel,_ current:Reel)->UUID? {
        let here=visualAssets(current).filter{$0.kind=="场景"}
        guard here.count<=1,here.allSatisfy({!$0.locked && $0.image==nil && $0.pendingImage==nil}),
              current.photo==nil,current.guideID==nil else{return nil}
        let plates=visualAssets(prior).filter{$0.kind=="场景"}
        let primary=plates.first{$0.id==prior.sharedSet} ?? (plates.count==1 ? plates.first:nil)
        guard let primary,!(current.exclude ?? "").contains(primary.name),
              !primary.name.contains("特写") else{return nil}
        return primary.id
    }

    // Across the episode boundary share only a clearly named physical set.
    // A new chapter always starts with its own pose, cast and props.
    func returningPlate(_ e:Int,_ i:Int)->UUID? {
        guard e>0,let (n,j)=previousIndex(e,i),n==e-1 else{return nil}
        let r=parts[e].shots[i],old=parts[n].shots[j]
        guard r.sceneID==nil,old.sceneID==nil,look(r)==look(old),
              let light=lighting(e,i),lighting(n,j)==light,
              let id=sharedPlate(old,r),let asset=art.first(where:{$0.id==id}),
              let place=visualAssets(r).first(where:{$0.kind=="场景"}) else{return nil}
        let key=asset.name.components(separatedBy:"·").first ?? ""
        guard key.count>=4,place.name==key || place.name==key+"·"+light.rawValue ||
            (place.name.hasPrefix(key+"·") && SetLight.detect(place.name)==light &&
             place.name.split(separator:"·").count==2) else{return nil}
        return id
    }

    // Budget order is deterministic on resume. Do not auto-bind a new auxiliary
    // image to an old take, which would silently invalidate its render signature.
    func priorityStandards(_ rows:[(Int,Int)],from candidates:[ArtItem])->[ArtItem] {
        var demand=[UUID:Int](),keyProps=Set<UUID>(),protected=Set<UUID>(),pivotal=Set<UUID>()
        for p in parts {
            for shot in p.shots where shot.job != nil || !shot.takes.isEmpty {
                protected.formUnion(shot.refs)
            }
        }
        for (e,i) in rows {
            let r=parts[e].shots[i]
            guard r.job==nil,r.included,r.firstFrame==nil,r.many ?? multi ?? false,
                  dispatch(e,i).mode != "文生视频" else{continue}
            let visible=visualAssets(r)
            let shared=r.sharedSet.flatMap{id in visible.first{$0.id==id}}
            for a in visible where !protected.contains(a.id) && !a.locked {
                if a.kind=="场景" {
                    if shared != nil && shared?.id != a.id {continue}
                }else if a.kind=="道具" {
                    let hook=r.link?.hook ?? ""
                    if r.hasTransfer || r.handoff.contains(a.name) || hook.contains(a.name) {keyProps.insert(a.id)}
                    if hook.contains(a.name) || (r.hasTransfer && visible.filter{$0.kind=="道具"}.count==1) ||
                        (a.name.count>=2 && parts[e].name.contains(a.name)) {pivotal.insert(a.id)}
                }else{continue}
                demand[a.id,default:0]+=1
            }
        }
        let order=candidates.enumerated().compactMap{n,a -> (Int,Int,ArtItem)? in
            guard let count=demand[a.id],count>1 || keyProps.contains(a.id),a.pendingImage==nil else{return nil}
            let base=min(6,count)*3+(a.kind=="场景" ? 9:0)
            let score=base+(keyProps.contains(a.id) ? 3:0)+(pivotal.contains(a.id) ? 12:0)
            return (score,n,a)
        }
        return order.sorted{$0.0==$1.0 ? $0.1<$1.1:$0.0>$1.0}.map{$0.2}
    }
}
