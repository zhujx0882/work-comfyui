import Foundation

// 阶段 2 修复阶梯：失败先分类，再按“不耗重绘 → 结构化修复 → 查参考图资产 → 拆镜 → 人工”升级，
// 同类问题连续重复时不再原地抽卡。所有决策只读现有记录，不自行提交任务。
enum RepairLadder {
    enum FailureClass: String, Codable, CaseIterable {
        case preflight = "预检格式"
        case cloud = "云端失败"
        case asset = "参考图资产"
        case identity = "人物身份"
        case ownership = "数量归属"
        case sequence = "动作接续"
        case blocking = "站位构图"
        case manual = "人工复核"
        case unknown = "待归类"
    }
    enum Action: Equatable {
        case remedy(String)
        case checkAsset([UUID])
        case split
        case simplify(String)
        case manual(String)
        case stop(String)
        var label: String {
            switch self {
            case .remedy(let tactic): return "结构化修复 · " + RepairLadder.tacticLabel(tactic)
            case .checkAsset(let ids): return "先核查参考图资产 · " + String(ids.count) + " 项"
            case .split: return "按动作分段拆镜"
            case .simplify(let why): return "精简分镜后重拍 · " + why
            case .manual(let why): return "转人工复核 · " + why
            case .stop(let why): return "停止重做 · " + why
            }
        }
    }
    struct Decision: Equatable {
        let failure: FailureClass
        let action: Action
        let reason: String
        var label: String { failure.rawValue + " → " + action.label }
    }
    static func tacticLabel(_ key: String) -> String {
        ["ownership":"数量归属","identity":"人物身份","blocking":"站位构图","sequence":"动作接续","patch":"局部修复","manual":"人工核对"][key] ?? key
    }

    static func classify(report: Inspection, stage: String) -> FailureClass {
        if stage.contains("预检") || stage.contains("格式") { return .preflight }
        if report.repairPolicy == "manual" || report.strategy == "manual" { return .manual }
        let defects = report.defects
        if defects.contains(.identity) || defects.contains(.cast) { return .identity }
        if defects.contains(.prop) { return .ownership }
        if defects.contains(.action) || defects.contains(.continuity) { return .sequence }
        if defects.contains(.framing) || defects == [.detail] { return .blocking }
        return .unknown
    }

    static func validTactics(_ defects: [VisualIssue], board: Bool) -> [String] {
        var out = [String]()
        // 先针对主缺陷，再退到通用站位重构。
        if defects.contains(.identity) || defects.contains(.cast) { out.append("identity") }
        if defects.contains(.prop) { out.append("ownership") }
        if defects.contains(.action) || defects.contains(.continuity) { out.append("sequence") }
        out.append("blocking")
        if board && defects == [.prop] { out.append("patch") }
        return out
    }

    // 经验库里有成功率的策略排前面，其余保持默认顺序。
    static func rankedTactics(_ defects: [VisualIssue], board: Bool, bonus: [String: Double] = [:]) -> [String] {
        let base = validTactics(defects, board:board)
        guard !bonus.isEmpty else { return base }
        return base.enumerated().sorted { a, b in
            let sa = (bonus[a.element] ?? 0) - Double(a.offset) * 0.001
            let sb = (bonus[b.element] ?? 0) - Double(b.offset) * 0.001
            return sa > sb
        }.map(\.element)
    }

    // 只返回系统生成且未被锁定/手工替换的资产，自动修复只碰这些。
    static func suspectAssets(_ book: Drama, _ e: Int, _ i: Int, defects: [VisualIssue]) -> [ArtItem] {
        guard book.parts.indices.contains(e), book.parts[e].shots.indices.contains(i) else { return [] }
        let shot = book.parts[e].shots[i]
        var kinds = Set<String>()
        if defects.contains(.identity) || defects.contains(.cast) { kinds.insert("角色"); kinds.insert("造型") }
        if defects.contains(.prop) { kinds.insert("道具") }
        guard !kinds.isEmpty else { return [] }
        return book.visualAssets(shot).filter { a in
            kinds.contains(a.kind) && !a.locked && a.manualPicture != true &&
                !shot.refs.contains(where:{ id in id == shot.photo }) &&
                (a.standardJob != nil || a.needsStandard || a.imageIssue != nil)
        }
    }

    static func decide(report: Inspection, stage: String, board: Bool, audits: [ShotAudit]?,
                       used: Int, limit: Int, previousTactics: Set<String> = [],
                       suspectAssets: [UUID] = [], splitAvailable: Bool = false,
                       failures: Int = 0, simplifyAvailable: Bool = false, feasibility: ShotFeasibility? = nil,
                       bonus: [String: Double] = [:]) -> Decision {
        let failure = classify(report:report, stage:stage)
        if used >= limit {
            return Decision(failure:failure, action:.stop("已达质检重做上限（" + String(limit) + " 次）"), reason:"不再消耗重做额度")
        }
        if failure == .manual || failure == .preflight {
            return Decision(failure:failure, action:.manual(failure == .manual ? "证据不足，等待人工核对" : "先修正预检或格式，不重绘"), reason:report.reason)
        }
        // 止损：本镜（精简后重新计数）累计失败达到上限，不再在低通过率的重绘上花钱。
        if failures >= ShotSimplify.stopLoss {
            if simplifyAvailable {
                return Decision(failure:failure, action:.simplify("累计失败 " + String(failures) + " 轮"), reason:report.reason)
            }
            return Decision(failure:failure, action:.manual("累计失败 " + String(failures) + " 轮，请人工改写分镜"), reason:report.reason)
        }
        let chain = ShotAudit.chain(audits, stage:stage)
        let recent = Array(chain.filter { !$0.passed }.suffix(2))
        let stalled = ShotAudit.stalled(recent, report:report)
        let crowded = !(feasibility?.risks.isEmpty ?? true)

        if stalled {
            // 4.50.12：同一个具体问题连续 2 次：先查参考图资产，再拆镜，再精简分镜文字；最后才人工。
            let same = report.defects.map(\.label).joined(separator:"、")
            if !suspectAssets.isEmpty {
                return Decision(failure:.asset, action:.checkAsset(suspectAssets), reason:"同一问题连续 2 次，先核查对应参考图资产")
            }
            if splitAvailable && failure != .identity {
                return Decision(failure:failure, action:.split, reason:"同一" + same + "问题连续 2 次，按动作分段拆镜")
            }
            if simplifyAvailable {
                return Decision(failure:failure, action:.simplify("同一" + same + "问题连续 2 次"), reason:report.reason)
            }
            return Decision(failure:failure, action:.manual("同一" + same + "问题连续 2 次未通过"), reason:report.reason)
        }
        if failure == .identity || failure == .ownership {
            if !suspectAssets.isEmpty && used >= 1 {
                return Decision(failure:.asset, action:.checkAsset(suspectAssets), reason:"身份或道具仍不符且参考图未稳定，先核查资产")
            }
        }
        // 可拍性预检已标风险的镜头，参考图没有嫌疑时，首次修复失败后先改写分镜，不继续用约 6% 通过率的重绘去碰。
        if crowded && simplifyAvailable && chain.filter({ !$0.passed }).count >= 2 && failure != .identity {
            return Decision(failure:failure, action:.simplify("镜头过满 · " + (feasibility?.summary ?? "")), reason:report.reason)
        }
        let tactics = rankedTactics(report.defects, board:board, bonus:bonus)
        if let next = tactics.first(where:{ !previousTactics.contains($0) }) {
            return Decision(failure:failure, action:.remedy(next), reason:"采用未尝试过的策略：" + tacticLabel(next))
        }
        if splitAvailable, failure != .identity {
            return Decision(failure:failure, action:.split, reason:"已有策略均未通过，改按动作分段拆镜")
        }
        if simplifyAvailable {
            return Decision(failure:failure, action:.simplify("已有策略均未通过"), reason:report.reason)
        }
        if let last = tactics.last {
            return Decision(failure:failure, action:.remedy(last), reason:"改换通用策略再试一次")
        }
        return Decision(failure:failure, action:.manual("没有可用的结构化策略"), reason:report.reason)
    }

    // 批次级提醒：连续多镜同组根因失败时记录提醒并进入集中处理；不再中止本批其余独立镜头。
    static func pauseBatch(consecutive: Int, threshold: Int = 3) -> Bool {
        consecutive >= threshold
    }

    enum BatchOutcome: Equatable {
        case cancel                 // 任务取消或工程切换：立即结束
        case pause                  // 用户主动暂停或停止：保留现场
        case deferShot(String)      // 记为待处理，继续拍完其余独立镜头
        case fail                   // 单镜拍摄的非本地异常：按原方式报错
    }
    // 拍摄批次的统一处置：批次内任何单镜失败都先集中记为待处理，不再中止后续独立镜头；
    // 只有取消、用户主动停止/暂停，以及单镜模式的非本地异常立即返回。
    static func batchOutcome(single: Bool, local: Bool, hasJob: Bool, stop: Bool, pause: Bool, cancelled: Bool, fatal: Bool = false) -> BatchOutcome {
        if cancelled { return .cancel }
        if stop || pause { return .pause }
        if fatal { return .fail }
        if single { return local && !hasJob ? .deferShot("暂缓质检 · ") : .fail }
        return .deferShot(local ? "暂缓质检 · " : "暂缓处理 · ")
    }
    // 云端未连接、实例不匹配或工程已变化等全局问题，继续拍下一镜也无法提交，立即报错。
    static func fatalBatchError(_ error: Error) -> Bool {
        guard let issue=error as? Issue else { return false }
        let text=issue.text
        return ["请先连接此项目对应的云端","请连接到创建该项目的网关","项目与当前实例不匹配",
                "分镜已变化或暂停","工程已切换"].contains{text.hasPrefix($0)}
    }

    // 修复拆镜不再要求镜头无对白：repairCut 已优先选择对白结束点，且拆后用时间分段保持动作。
    static func splitAvailable(_ shot: Reel) -> Bool {
        shot.repairCut() != nil
    }

    enum Enforcement: Equatable {
        case remedy(String)
        case split
        case simplify(String)
        case block(String)
    }
    // 4.50.1：把阶梯结论变成提交前硬闸门，而不是只写进修复提示。
    static func enforce(_ decision: Decision, suspectNames: [String], splitApplies: Bool) -> Enforcement {
        switch decision.action {
        case .remedy(let tactic): return .remedy(tactic)
        case .split: return splitApplies ? .split : .block("建议按动作分段拆镜 · " + decision.reason)
        case .checkAsset:
            let names = suspectNames.filter { !$0.clean.isEmpty }
            return .block("需先核查参考图资产" + (names.isEmpty ? "" : "（" + names.joined(separator:"、") + "）") + " · " + decision.reason)
        case .simplify(let why): return .simplify(why)
        case .manual(let why): return .block("已暂停自动重绘 · " + why)
        case .stop(let why): return .block("停止重做 · " + why)
        }
    }
}

// 4.50.12：分镜精简改写。镜头过满（多动作、多道具、对白叠重动作）时重绘只有约 6% 通过率，
// 改为让写作模型在原资产、原对白、原时长内把本镜精简成一个主动作，再从头拍。
// 原提示词与历史审计完整保留在 rewrite 中，可在分镜页一键恢复。每镜只自动改写一次。
struct ShotRewrite: Codable, Equatable {
    let original: String
    let audits: [ShotAudit]
    let reason: String
}

enum ShotSimplify {
    static let stopLoss = 6
    static let speaking = #"(?i)\b(speaks?|speaking|says?|answers?|replies|lip movement)\b|说话|回答|开口|口型"#
    static let rules = "你是分镜精简编辑。本镜多次生成失败，原因是同一镜头内动作、交接或道具过多。只返回 JSON 对象 {\"opening\":\"...\",\"motion\":\"...\"}。opening 是英文单行首帧描述，motion 是英文动作描述。保持原画风、场景、全部出场角色、角色左右站位、光线和镜头时长；只保留推动剧情的一个主动作及其收势，次要动作、次要道具和多余运镜删去。资产引用照抄原文的 @[名称]，不得新增资产、人物或动作。原文有分段时用 [0%] 起始的递增整数百分比，段数不多于原文，禁止 [100%]；原文有说话或口型描述时保留说话时段。不写对白文本、字幕或分析。"

    // 可自动精简：从未改写过，没有未核对任务，不是屏幕回放、拆镜修复中的镜头。
    static func available(_ shot: Reel, enabled: Bool) -> Bool {
        enabled && shot.rewrite == nil && shot.job == nil && shot.qcRepair?.splitAt == nil &&
            !ScreenReplay.requested(shot.framePrompt) && !shot.openingText.clean.isEmpty
    }
    // 拍前自动精简的门槛：预检风险分 ≥3（如多动作 + 对白叠重动作，或多动作 + 道具过多）。
    static func preflight(_ book: Drama, _ e: Int, _ i: Int, enabled: Bool) -> ShotFeasibility? {
        let r = book.parts[e].shots[i]
        guard available(r, enabled:enabled), r.takes.isEmpty, r.repairAudit == nil else { return nil }
        let check = ShotPlanning.review(book, e, i)
        return check.score >= 3 ? check : nil
    }
    static func tags(_ text: String) -> Set<String> {
        Set(ShotCues.matches(#"@\[([^\[\]\n]+)\]"#, text).compactMap { m in Range(m.range(at:1), in:text).map { String(text[$0]) } })
    }
    static func input(_ book: Drama, _ e: Int, _ i: Int, feasibility: ShotFeasibility, reasons: [String]) -> Obj {
        let r = book.parts[e].shots[i]
        let assets = book.visualAssets(r).map { a -> Obj in ["名称":a.name, "类型":a.kind] }
        return ["opening":r.openingText, "motion":r.movementText, "对白":r.caption, "时长帧":r.end - r.start,
                "绑定资产":assets, "可拍性风险":feasibility.risks.map(\.message),
                "最近质检":reasons.suffix(3).map { String($0.prefix(300)) }, "画风":book.look(r)]
    }
    // 第二次改写：说明上一稿为何被拒，并给出可量化的硬指标（字数、段数），避免模型凭感觉"精简"。
    static func correction(_ book: Drama, _ e: Int, _ i: Int, input: Obj, rejected: String) -> Obj {
        let r = book.parts[e].shots[i]
        let cues = ((try? ShotCues.intervals(r.framePrompt, end:r.end)) ?? []).count
        var payload = input
        payload["上次精简稿被拒原因"] = rejected
        payload["硬性要求"] = [
            "opening 与 motion 合计不超过 \(r.framePrompt.count * 4 / 5) 个字符（原文 \(r.framePrompt.count)）",
            cues >= 4 ? "motion 分段不超过 3 段（原文 \(cues) 段）" : "motion 分段不多于原文 \(max(1, cues)) 段",
            "保留全部 @[名称] 角色引用，不新增任何 @[名称]",
        ]
        return payload
    }
    // 只接受更简单、可解析、不越出原资产与角色的改写。
    static func validate(_ book: Drama, _ e: Int, _ i: Int, reply: Obj) throws -> String {
        let old = book.parts[e].shots[i]
        let opening = ((reply["opening"] as? String) ?? "").components(separatedBy:.newlines).joined(separator:" ").clean
        let motion = ((reply["motion"] as? String) ?? "").components(separatedBy:.newlines).joined(separator:" ").clean
        let frame = opening + (motion.isEmpty ? "" : "\n" + motion)
        guard !opening.isEmpty else { throw Issue("精简稿缺少首帧描述") }
        guard !["://", "sk-", "bearer ", "<", ">", "```", "对白：", "[100%]"].contains(where:frame.lowercased().contains) else {
            throw Issue("精简稿包含不允许的内容")
        }
        guard frame.count <= old.framePrompt.count else { throw Issue("精简稿没有比原文更短") }
        let before = tags(old.framePrompt), after = tags(frame)
        guard after.isSubset(of:before) else { throw Issue("精简稿新增了资产：" + after.subtracting(before).sorted().joined(separator:"、")) }
        let cast = Set(book.identity(old).filter { !$0.groupRole }.map(\.name.clean)).intersection(before)
        guard cast.isSubset(of:after) else { throw Issue("精简稿删去了角色：" + cast.subtracting(after).sorted().joined(separator:"、")) }
        let oldCues = (try? ShotCues.intervals(old.framePrompt, end:old.end)) ?? []
        let newCues = try ShotCues.intervals(frame, end:old.end)
        guard newCues.count <= max(1, oldCues.count) else { throw Issue("精简稿动作分段多于原文") }
        if old.framePrompt.range(of:speaking, options:.regularExpression) != nil {
            guard frame.range(of:speaking, options:.regularExpression) != nil else { throw Issue("精简稿删去了说话时段，口型将无法对齐") }
        }
        var probe = book
        probe.parts[e].shots[i].prompt = frame + String(old.prompt.dropFirst(old.framePrompt.count))
        let was = ShotPlanning.review(book, e, i).score, now = ShotPlanning.review(probe, e, i).score
        guard was == 0 || now < was else { throw Issue("精简稿的可拍性风险没有下降") }
        return probe.parts[e].shots[i].prompt
    }
}

extension Reel {
    // 换成精简稿：旧审计移入 rewrite，修复链从第 0 轮重新开始；保留已有候选片，只取消选中。
    mutating func applyRewrite(_ prompt: String, reason: String) {
        rewrite = ShotRewrite(original:self.prompt, audits:repairAudit ?? [], reason:reason)
        self.prompt = prompt
        repairAudit = nil; qcRepair = nil; repairStart = nil; blockedRepairChoice = nil; repair = nil
        choice = nil
        status = "已精简分镜 · 待重拍 · " + reason
    }
    mutating func restoreRewrite() {
        guard job == nil, let saved = rewrite else { return }
        prompt = saved.original
        repairAudit = Array((saved.audits + (repairAudit ?? [])).suffix(36))
        rewrite = nil; qcRepair = nil; repairStart = nil; choice = nil
        status = "已恢复原分镜"
    }
}

@MainActor extension Director {
    // 调用写作模型精简本镜；成功则写回工程，失败抛出原因且不改动工程。
    func simplifyShot(_ s: Studio, _ e: Int, _ i: Int, feasibility: ShotFeasibility, why: String) async throws -> String {
        let writer = try s.unifiedWriter()
        #if TESTING
        guard let service = s.testWriter, s.testBlocking else { throw Issue("本地验证") }
        #else
        let service = writer.client
        #endif
        let snapshot = book
        let reasons = (book.parts[e].shots[i].repairAudit ?? []).filter { !$0.passed }.map(\.reason)
        let input = ShotSimplify.input(book, e, i, feasibility:feasibility, reasons:reasons)
        message = "第 \(e+1) 集第 \(i+1) 镜 · DeepSeek 精简分镜"
        s.shotBatch?.label = message
        // 精简稿未通过校验时，带上具体原因和硬性指标再改写一次；两次都不合格才放弃。
        var payload = input
        var prompt: String?
        var rejected = ""
        for pass in 0..<2 {
            let reply = try await s.duringAssetRepair {
                try await service.writingReply(model:writer.model, rules:ShotSimplify.rules, input:payload)
            }
            guard book == snapshot, !Task.isCancelled, !stop, !s.pause, s.model == writer.model else { throw CancellationError() }
            do { prompt = try ShotSimplify.validate(book, e, i, reply:reply); break }
            catch let issue as Issue where pass == 0 {
                rejected = issue.text
                payload = ShotSimplify.correction(book, e, i, input:input, rejected:issue.text)
            }
        }
        guard let prompt else { throw Issue(rejected.isEmpty ? "精简稿未通过校验" : rejected) }
        book.parts[e].shots[i].applyRewrite(prompt, reason:why)
        do { try save() } catch { book = snapshot; throw error }
        let note = "已精简分镜 · " + why
        Recovery.shared.note("第 \(e+1) 集第 \(i+1) 镜", "精简分镜", note, 1)
        return note
    }
}
