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
        case manual(String)
        case stop(String)
        var label: String {
            switch self {
            case .remedy(let tactic): return "结构化修复 · " + RepairLadder.tacticLabel(tactic)
            case .checkAsset(let ids): return "先核查参考图资产 · " + String(ids.count) + " 项"
            case .split: return "按动作分段拆镜"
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
                       bonus: [String: Double] = [:]) -> Decision {
        let failure = classify(report:report, stage:stage)
        if used >= limit {
            return Decision(failure:failure, action:.stop("已达质检重做上限（" + String(limit) + " 次）"), reason:"不再消耗重做额度")
        }
        if failure == .manual || failure == .preflight {
            return Decision(failure:failure, action:.manual(failure == .manual ? "证据不足，等待人工核对" : "先修正预检或格式，不重绘"), reason:report.reason)
        }
        let labels = Set(report.defects.map(\.label))
        let recent = ShotAudit.chain(audits, stage:stage).filter { !$0.passed }.suffix(2)
        let stalled = recent.count == 2 && !report.defects.isEmpty && recent.allSatisfy { !labels.isDisjoint(with:$0.defects) }

        if stalled {
            // 同类问题连续 2 次：先查参考图资产，再考虑拆镜或人工。
            if !suspectAssets.isEmpty {
                return Decision(failure:.asset, action:.checkAsset(suspectAssets), reason:"同类缺陷连续 2 次，先核查对应参考图资产")
            }
            if splitAvailable && (failure == .sequence || failure == .blocking) {
                return Decision(failure:failure, action:.split, reason:"同类动作或接续问题连续 2 次，按动作分段拆镜")
            }
            return Decision(failure:failure, action:.manual("同类" + report.defects.map(\.label).joined(separator:"、") + "连续 2 次未通过"), reason:report.reason)
        }
        if failure == .identity || failure == .ownership {
            if !suspectAssets.isEmpty && used >= 1 {
                return Decision(failure:.asset, action:.checkAsset(suspectAssets), reason:"身份或道具仍不符且参考图未稳定，先核查资产")
            }
        }
        let tactics = rankedTactics(report.defects, board:board, bonus:bonus)
        if let next = tactics.first(where:{ !previousTactics.contains($0) }) {
            return Decision(failure:failure, action:.remedy(next), reason:"采用未尝试过的策略：" + tacticLabel(next))
        }
        if splitAvailable, failure == .sequence || failure == .blocking {
            return Decision(failure:failure, action:.split, reason:"已有策略均未通过，改按动作分段拆镜")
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
        case .manual(let why): return .block("已暂停自动重绘 · " + why)
        case .stop(let why): return .block("停止重做 · " + why)
        }
    }
}
