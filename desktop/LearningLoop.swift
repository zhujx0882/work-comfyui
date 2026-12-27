import Foundation

// 阶段 5 学习闭环：把历史修复结果按策略汇总成功率，供修复阶梯优先选择更有效的做法。
// 只读本工程审计和聚合后的经验事件，不修改经验库配置，也不自动发布策略。
struct StrategyStat: Equatable, Identifiable {
    let tactic: String
    let attempts: Int
    let passed: Int
    var id: String { tactic }
    var rate: Double { attempts == 0 ? 0 : Double(passed) / Double(attempts) }
    var label: String { RepairLadder.tacticLabel(tactic) + " " + String(passed) + "/" + String(attempts) }
}

enum LearningLoop {
    // 审计里的方法名称由修复方案生成，统一归一为策略键。
    // One resolved cycle per shot and phase. Orphans from the capped audit
    // buffer have no baseline. A cached frame recheck is not a new render.
    struct Acceptance {
        let initial:Int, cumulative:Int
        var count=0, first=0, latest=0
        mutating func add(_ history:[ShotAudit],stage:String) {
            var seen=Set<UUID>()
            let rows=history.reversed().filter{$0.stage==stage && seen.insert($0.job).inserted}.reversed()
            guard let base=rows.last(where:{$0.round==0}),let final=rows.last,
                  !base.method.contains("复用复检") else{return}
            count+=1
            if base.passed {first+=1}
            if final.passed {latest+=1}
        }
        var meetsTarget:Bool {count>0 && first*100>=count*initial && latest*100>=count*cumulative}
        func label(_ name:String)->String {
            guard count>0 else{return name+" · 暂无完整记录"}
            func metric(_ n:Int)->String {"\(n)/\(count)（\(n*100/count)%）"}
            return name+" · 首次 "+metric(first)+" · 修复后 "+metric(latest)+" · 目标 \(initial)% / \(cumulative)%"
        }
    }
    static func acceptance(_ book:Drama)->(guides:Acceptance,video:Acceptance) {
        var guides=Acceptance(initial:80,cumulative:95),video=Acceptance(initial:70,cumulative:90)
        for part in book.parts {
            for row in part.shots where row.included {
                guard let history=row.repairAudit else{continue}
                for stage in ["首帧","中间帧","尾帧"] {guides.add(history,stage:stage)}
                video.add(history,stage:"视频")
            }
        }
        return (guides,video)
    }
    static func tacticKey(_ method: String) -> String? {
        let text = method.lowercased()
        let pairs: [(String, [String])] = [
            ("patch", ["局部修复"]),
            ("ownership", ["数量归属"]),
            ("identity", ["人物身份"]),
            ("sequence", ["动作接续"]),
            ("blocking", ["站位重构", "站位构图"])
        ]
        for (key, words) in pairs where words.contains(where:{ text.contains($0) }) { return key }
        return nil
    }

    static func stats(audits: [ShotAudit]) -> [StrategyStat] {
        var counts = [String: (Int, Int)]()
        for audit in audits {
            guard !audit.method.contains("复用复检"),let key = tacticKey(audit.method) else { continue }
            var pair = counts[key] ?? (0, 0)
            pair.0 += 1
            if audit.passed { pair.1 += 1 }
            counts[key] = pair
        }
        return counts.map { StrategyStat(tactic:$0.key, attempts:$0.value.0, passed:$0.value.1) }
            .sorted { $0.rate > $1.rate || ($0.rate == $1.rate && $0.attempts > $1.attempts) }
    }

    // 经验事件（shotQC）中 genre 保存修复方法，result 为“通过/失败”。
    static func stats(events: [EvoFact]) -> [StrategyStat] {
        var counts = [String: (Int, Int)]()
        for event in events where event.id.hasPrefix("shotQC:") && event.stage == .repair {
            guard let key = tacticKey(event.genre) else { continue }
            var pair = counts[key] ?? (0, 0)
            pair.0 += 1
            if event.result == "通过" { pair.1 += 1 }
            counts[key] = pair
        }
        return counts.map { StrategyStat(tactic:$0.key, attempts:$0.value.0, passed:$0.value.1) }
            .sorted { $0.rate > $1.rate || ($0.rate == $1.rate && $0.attempts > $1.attempts) }
    }

    // 有至少 2 次样本的策略才影响排序；负向策略降权，正向策略加权。
    static func bonus(audits: [ShotAudit]) -> [String: Double] {
        var result = [String: Double]()
        for stat in stats(audits:audits) where stat.attempts >= 2 {
            result[stat.tactic] = (stat.rate - 0.5) * 2
        }
        return result
    }

    static func rankedTactics(defects: [VisualIssue], board: Bool, audits: [ShotAudit]) -> [String] {
        RepairLadder.rankedTactics(defects, board:board, bonus:bonus(audits:audits))
    }

    static func summary(audits: [ShotAudit]) -> String {
        let rows = stats(audits:audits)
        guard !rows.isEmpty else { return "暂无同镜策略样本" }
        return rows.map(\.label).joined(separator:" · ")
    }

    // 给修复员的只读提示：只给策略成功率，不泄露其他工程内容。
    static func guidance(audits: [ShotAudit], defects: [VisualIssue], board: Bool) -> String {
        let ranked = rankedTactics(defects:defects, board:board, audits:audits)
        let names = ranked.map(RepairLadder.tacticLabel).joined(separator:" > ")
        let sample = summary(audits:audits)
        return "按本镜历史与本缺陷，建议策略顺序：" + names + "。" + sample
    }
}
