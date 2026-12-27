import Foundation

// 阶段 1 策划门：在花钱绘制前发现不可拍镜头，必要时按既有动作分段自动拆镜；
// 同时为 FLUX 定格预检提供本地结构化走位草案，减少模型自由发挥导致的预检失败。
struct ShotFeasibility: Codable, Equatable {
    struct Risk: Codable, Equatable, Identifiable {
        let code: String
        let message: String
        let weight: Int
        var id: String { code }
    }
    var risks = [Risk]()
    var splitFrame: Int?
    var score: Int { risks.reduce(0) { $0 + $1.weight } }
    var needsReview: Bool { !risks.isEmpty }
    var summary: String { risks.map(\.message).joined(separator:"；") }
}

extension Reel {
    // A new round of a one-version trial starts at zero. Check distinct takes, not
    // the round counter. Discard stale choices, other scripts and reverse playback.
    var liveDisplayConflict:String? {
        let text=framePrompt.lowercased()
        guard let picked=media,picked.inspection?.verdict=="fail",!manuallyAccepted,
              !ScreenReplay.requested(text),
              ["大屏幕","监视器","显示屏","screen","display","monitor"].contains(where:text.contains),
              ["实时回放","同步显示","实时显示","实时画面","实时映出","live close-up","live feed","live image","mirrors her","mirrors his","in real time"].contains(where:text.contains)
        else{return nil}
        func lostSync(_ take:Take)->Bool {
            guard let qc=take.inspection,qc.verdict=="fail",take.signature==picked.signature,
                  qc.defects.contains(where:{[VisualIssue.prop,.continuity,.framing].contains($0)}) else{return false}
            let evidence=[qc.strictReason ?? "",qc.reason]+(qc.secondOpinion?.blockers ?? [])
            return evidence.contains { line in
                ["屏内","大屏","屏幕","监视器"].contains(where:line.contains) &&
                ["不同步","未同步","未随","仍正脸","没跟随","未逐帧","未跟随","屏内仍"].contains(where:line.contains)
            }
        }
        guard lostSync(picked) else{return nil}
        let failures=Set(takes.filter(lostSync).map{$0.job ?? $0.id}).count
        guard failures>=2 else{return nil}
        let count="同一分镜已有 \(failures) 版出现屏内外不同步。"
        let pose=text.contains("软垫") || text.contains("cushion") ? "和人物落座的软垫":"和本镜要求的景别"
        return count+"先固定机位，保留完整屏框"+pose+"。屏内只显示同一时刻的本人，转头和开合口同步。若仍不同步，分开拍人物和屏幕，剪辑时用同一段表演合成屏内画面。"
    }
}

enum ShotPlanning {
    private static let heavyActions = ["拔刀","拔剑","挥剑","劈","砍","刺出","刺向","踢","跃起","跳起","转身","翻滚","扑","摔","递出","递给","接过","夺","抓住","推开","拉起","举起","跪下","扑倒","缠斗","对打","抽刀","收刀","出拳","格挡"]
    private static let microPattern = #"(食指|指尖|手指|拇指).{0,14}(落在|点在|触|按|指|贴).{0,14}(眉|眼角|鼻|唇|画像|照片|真人)"#
    private static let transferPattern = #"递给|交给|交接|移交|接过|归还|递回|交还|推回|hands? (it |the )?over|pass(es|ed)? the|gives? back"#

    static func review(_ book: Drama, _ e: Int, _ i: Int) -> ShotFeasibility {
        let r = book.parts[e].shots[i]
        var result = ShotFeasibility()
        let cues = (try? ShotCues.intervals(r.framePrompt, end:r.end)) ?? []
        let text = r.framePrompt.lowercased()
        let cast = book.identity(r).filter { !$0.groupRole }
        let props = book.visualAssets(r).filter { $0.kind == "道具" }

        let heavy = heavyActions.filter { text.contains($0) }.count
        if ActionEvent.events(r).reduce(0,{$0+$1.count})>=3,cues.count>1 {
            result.risks.append(.init(code:"contact_chain",message:"多次接触后仍有动作，优先在完整动作段末拆镜",weight:2))
        }
        if cues.count >= 4 || heavy >= 3 {
            result.risks.append(.init(code:"multi_action", message:"动作分段或重动作过多，建议拆成两个镜头", weight:2))
        }
        if text.range(of:microPattern, options:.regularExpression) != nil {
            result.risks.append(.init(code:"micro_gesture", message:"手部指向过细，建议改为整体姿态或手掌描述", weight:2))
        }
        let transfers = ShotCues.matches(transferPattern, r.framePrompt).count
        if transfers >= 2 {
            result.risks.append(.init(code:"multi_transfer", message:"同镜多次交接，建议按交接点拆镜", weight:2))
        }
        if cast.count > 3 {
            result.risks.append(.init(code:"cast_count", message:"同镜主要角色超过 3 人，站位易出错", weight:1))
        }
        if props.count > 3 {
            result.risks.append(.init(code:"prop_count", message:"同镜道具超过 3 件，数量和归属易出错", weight:1))
        }
        if r.openingText.count > 900 || r.movementText.count > 900 {
            result.risks.append(.init(code:"long_prompt", message:"单镜描述过长，模型易忽略关键动作", weight:1))
        }
        if !r.caption.clean.isEmpty && result.risks.contains(where:{$0.code == "multi_action"}) {
            result.risks.append(.init(code:"dialogue_complex", message:"对白镜同时堆叠多个重动作，建议先减少动作再拍", weight:1))
        }
        if result.score >= 2, let cut = splitCandidate(r, cues:cues) {
            result.splitFrame = cut
        }
        return result
    }

    // 只在既有动作分段上拆镜，保留各段原时间顺序；无对白复杂动作才自动拆。
    static func splitCandidate(_ r: Reel, cues:[ShotCues.Interval]) -> Int? {
        guard !r.hasSpeech,!r.tail,r.start==0,r.manualOK==nil,!ScreenReplay.requested(r.framePrompt),
              r.end >= 192, r.end <= H3Timing.maxFrames, r.middleGuide == nil, r.guideID == nil,
              r.photo == nil, r.firstFrame == nil, r.lastFrame == nil, r.many != false,
              r.caption.clean.isEmpty, r.qcRepair == nil, cues.count >= 2 else { return nil }
        let candidates = cues.dropFirst().map(\.span.lowerBound).filter { $0 >= 96 && r.end - $0 >= 96 }
        return ActionEvent.boundary(r,candidates) ?? candidates.min { abs($0 * 2 - r.end) < abs($1 * 2 - r.end) }
    }

    static func split(_ r: Reel, at cut: Int) throws -> (first: Reel, second: Reel) {
        var first = try r.segment(cut, second:false)
        var second = try r.segment(cut, second:true)
        first.id = UUID(); second.id = UUID()
        first.blocking = nil; second.blocking = nil
        first.repairAudit = nil; second.repairAudit = nil
        second.qcRepair = nil; second.manualOK = nil
        second.autoTail = true
        return (first, second)
    }

    // 只处理刚编排、尚未拍摄的镜头；已有候选、任务或手工设置的镜头一律不动。
    static func applyGate(_ book: inout Drama, _ e: Int) -> [String] {
        guard book.parts.indices.contains(e) else { return [] }
        var notes = [String]()
        var output = [Reel]()
        for (i, r) in book.parts[e].shots.enumerated() {
            let fresh = r.takes.isEmpty && r.job == nil && r.repairAudit == nil && r.qcRepair == nil &&
                r.firstFrame == nil && r.middleGuide == nil && r.lastFrame == nil && r.photo == nil && r.guideID == nil
            guard fresh else { output.append(r); continue }
            let check = review(book, e, i)
            if let cut = check.splitFrame, let pair = try? split(r, at:cut) {
                output.append(pair.first)
                output.append(pair.second)
                notes.append("自动拆镜 · 第 \(i+1) 镜 → 第 \(output.count-1)、\(output.count) 镜 · "+check.summary)
            } else {
                output.append(r)
                if check.needsReview && !check.risks.isEmpty {
                    notes.append("可拍性提示 · 第 \(i+1) 镜 · "+check.summary)
                }
            }
        }
        book.parts[e].shots = output
        return notes
    }

    // 供 StillRequest 随请求发送的本机结构化草案；不新增人物、道具或动作。
    static func stagingPlan(_ book: Drama, _ e: Int, _ i: Int) -> String {
        let r = book.parts[e].shots[i]
        let cues = (try? ShotCues.intervals(r.framePrompt, end:r.end)) ?? []
        let cast = book.identity(r).map(\.name)
        let props = book.visualAssets(r).filter { $0.kind == "道具" }.map { a -> String in
            let count = a.objectCount.map { "×" + String($0) } ?? ""
            return a.name + count
        }
        var lines = ["【本地定格草案】目标帧 " + String(r.start) + "–" + String(r.end) + " 帧"]
        if !cast.isEmpty { lines.append("在场角色 · " + cast.joined(separator:"、")) }
        if !props.isEmpty { lines.append("本镜道具 · " + props.joined(separator:"、")) }
        if let axis = r.beat?.axis, !axis.clean.isEmpty { lines.append("轴线 · " + String(axis.prefix(80))) }
        if let entry = r.link?.entry, !entry.clean.isEmpty { lines.append("入点 · " + String(entry.prefix(100))) }
        if !cues.isEmpty {
            let rows = cues.prefix(8).map { cue in
                "[" + String(cue.span.lowerBound) + "–" + String(cue.span.upperBound) + " 帧] " + String(cue.text.prefix(90))
            }
            lines.append("动作分段 · " + rows.joined(separator:" ‖ "))
        }
        if r.hasTransfer { lines.append("交接 · 有，需明确件数、当前持有人与空手方") }
        let risks = review(book, e, i).risks.map(\.message)
        if !risks.isEmpty { lines.append("可拍性提示 · " + risks.joined(separator:"、")) }
        return String(lines.joined(separator:"\n").prefix(1400))
    }
}
