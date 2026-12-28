import Foundation
import SQLite3

// 只读流程体检：不提交任务、不改工程与任务文件，只汇总镜头、根因、依赖和额度。
struct PipelineAudit {
    struct Row: Identifiable {
        let id: UUID
        let episode: Int
        let shot: Int
        let group: ShotConcern.Group?
        let waiting: Bool
        let audits: Int
        let defects: [String]
        let attempts: Int
    }
    struct Report {
        let title: String
        let chapters: Int
        let included: Int
        let accepted: Int
        let rows: [Row]
        let concerns: [ShotConcern]
        let defectTotals: [(String, Int)]
        let spent: Int
        let cap: Int
        let perChapter: Int
        let unfinishedJobs: Int
        let pendingReceipts: Int
        let confirmedFailures: Int
        var rootCauses: Int { concerns.filter { !$0.waiting }.count }
        var waiting: Int { concerns.filter(\.waiting).count }
        var auditRounds: Int { rows.reduce(0) { $0 + $1.audits } }
        func count(_ group: ShotConcern.Group) -> Int { concerns.filter { $0.group == group }.count }
        var summary: String {
            "分集 \(chapters) · 入片 \(included) 镜 · 已验收 \(accepted) 镜 · 需检查 \(concerns.count) 镜（直接 \(rootCauses) · 等待 \(waiting)）"
        }
        var groupLines: [String] {
            ShotConcern.Group.order.compactMap { group in
                let n = count(group)
                return n > 0 ? group.rawValue + " " + String(n) : nil
            }
        }
        var nextSteps: [String] {
            var steps = [String]()
            if count(.join)>0 {steps.append("先只复核接镜 "+String(count(.join))+" 镜，保留原选片。")}
            if rootCauses > count(.join) {
                steps.append("处理其余 \(rootCauses-count(.join)) 个直接问题；每组按处理提示调整参考图、站位或分镜文字后再重做。")
            }
            if waiting > 0 {
                steps.append("等待上游 \(waiting) 镜会随上游通过自动续拍，无需单独重绘。")
            }
            if pendingReceipts > 0 {
                steps.append("到任务中心核对 \(pendingReceipts) 个待核回执，回执不明时先核账，不重复提交。")
            }
            if confirmedFailures > 0 {
                steps.append("\(confirmedFailures) 个云端明确失败已核销，按任务中心原因确认后重做。")
            }
            if rootCauses == 0 && waiting == 0 && pendingReceipts == 0 && unfinishedJobs == 0 {
                steps.append(accepted == included && included > 0 ? "镜头已全部验收，可进入交付验收。" : "当前无阻塞镜头，可继续生成待拍镜头。")
            }
            return steps
        }
        var text: String {
            var lines = [String]()
            lines.append("流程体检 · 作品《" + title + "》")
            lines.append(summary)
            if !groupLines.isEmpty { lines.append("根因分组 · " + groupLines.joined(separator:" · ")) }
            if !defectTotals.isEmpty {
                lines.append("缺陷分布 · " + defectTotals.map { $0.0 + " " + String($0.1) }.joined(separator:" · "))
            }
            lines.append("修复审计 " + String(auditRounds) + " 轮 · 已验收 " + String(accepted) + "/" + String(included))
            let limit = cap == 0 ? "项目上限不限" : "项目上限 " + String(cap)
            let chapterLimit = perChapter == 0 ? "分集上限不限" : "分集上限 " + String(perChapter)
            lines.append("预算 · 已用 " + String(spent) + " 次 · " + limit + " · " + chapterLimit)
            lines.append("任务 · 未完成 " + String(unfinishedJobs) + " · 待核回执 " + String(pendingReceipts) + " · 明确失败 " + String(confirmedFailures))
            for step in nextSteps { lines.append("下一步 · " + step) }
            return lines.joined(separator:"\n")
        }
    }
    static func report(_ book: Drama, jobs: [Project]) -> Report {
        let concerns = ShotConcern.collect(book)
        var byShot = [UUID: ShotConcern]()
        for row in concerns { byShot[row.id] = row }
        var rows = [Row]()
        var included = 0, accepted = 0, spent = 0, audits = 0
        var defects = [String: Int]()
        for (e, chapter) in book.parts.enumerated() {
            spent += chapter.spent
            for (i, r) in chapter.shots.enumerated() where r.included {
                included += 1
                if book.pictureConfirmed(e,i) { accepted += 1 }
                let audit = r.repairAudit ?? []
                audits += audit.count
                for entry in audit { for label in entry.defects { defects[label, default:0] += 1 } }
                let concern = byShot[r.id]
                rows.append(Row(id:r.id, episode:e, shot:i, group:concern?.group, waiting:concern?.waiting ?? false,
                                audits:audit.count, defects:audit.flatMap(\.defects), attempts:r.attempts))
            }
        }
        let unfinished = jobs.filter { !$0.completed && DeliveryGate.belongs($0,book) }
        let pending = unfinished.filter { $0.receipt != nil && $0.receipt != $0.confirmedFailure }
        let failed = unfinished.filter { $0.receipt != nil && $0.receipt == $0.confirmedFailure }
        let totals = defects.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
        return Report(title:book.title, chapters:book.parts.count, included:included, accepted:accepted,
                      rows:rows, concerns:concerns, defectTotals:totals, spent:spent, cap:book.cap,
                      perChapter:book.perChapter, unfinishedJobs:unfinished.count,
                      pendingReceipts:pending.count, confirmedFailures:failed.count)
    }
    static func text(_ report: Report) -> String { report.text }

    // 命令行入口只读取最新草稿与 project.json，不打开写连接，不触发任何生成。
    @MainActor static func command(project: String? = nil) throws -> String {
        let book = try latestDraft(project)
        return report(book, jobs:Project.read()).text
    }
    static func latestDraft(_ project: String? = nil) throws -> Drama {
        let file = Project.library.appendingPathComponent("导演工程/工程.sqlite3")
        guard FileManager.default.fileExists(atPath:file.path) else { throw Issue("未找到导演工程库") }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db = handle else {
            throw Issue("工程库暂不可读")
        }
        defer { sqlite3_close(db) }
        let sql: String
        if project != nil {
            sql = "SELECT data FROM drafts WHERE work = ? ORDER BY rev DESC LIMIT 1"
        } else {
            sql = "SELECT data FROM drafts WHERE rev IN (SELECT MAX(rev) FROM drafts GROUP BY work) ORDER BY rev DESC LIMIT 1"
        }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Issue("工程库读取失败") }
        if let project {
            let transient = unsafeBitCast(-1, to:sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, project, -1, transient)
        }
        guard sqlite3_step(stmt) == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else {
            throw Issue("未找到对应的导演工程")
        }
        let data = Data(bytes:bytes, count:Int(sqlite3_column_bytes(stmt, 0)))
        return try JSONDecoder().decode(Drama.self, from:data)
    }
}

// 只读回放：把真实工程里历史质检失败记录按 4.50.0 修复阶梯重放，看新规则当时会怎么决策。
extension PipelineAudit {
    struct ReplayShot {
        let episode: Int
        let shot: Int
        let decisions: [String]
        let suspects: [String]
        let risks: [String]
        let splitFrame: Int?
        let audits: Int
    }
    static func issue(_ label: String) -> VisualIssue? {
        VisualIssue.allCases.first { $0.label == label }
    }
    static func inspection(_ audit: ShotAudit) -> Inspection {
        Inspection(secondOpinion:nil, strictReason:nil, strictIssues:nil, verdict:"fail",
                   reason:audit.reason, correction:"",
                   issues:audit.defects.compactMap { issue($0)?.rawValue },
                   identityScore:nil, rootCause:nil, strategy:nil, remedy:nil)
    }
    // 只读重放：不提交任务、不改工程；limit 取默认质检重做上限 3。
    static func replay(_ book: Drama, limit: Int = 3) -> String {
        var out = [String]()
        out.append("质检失败回放 · 作品《" + book.title + "》 · 只读（不提交任务、不改工程）")
        var decisions = 0, withNext = 0, changed = 0, same = 0
        var hardHits = 0, assetHits = 0, splitHits = 0, manualHits = 0, stopHits = 0, oldStopped = 0, simplifyHits = 0
        var allAudits = [ShotAudit]()
        var riskShots = 0, splitShots = 0, failedShots = 0
        var rows = [ReplayShot]()
        for (e, chapter) in book.parts.enumerated() {
            for (i, r) in chapter.shots.enumerated() where r.included {
                let audits = r.repairAudit ?? []
                allAudits.append(contentsOf: audits)
                let failed = audits.filter { !$0.passed }
                guard !failed.isEmpty else { continue }
                failedShots += 1
                let feasibility = ShotPlanning.review(book, e, i)
                if feasibility.needsReview { riskShots += 1 }
                if feasibility.splitFrame != nil { splitShots += 1 }
                var lines = [String]()
                var suspectNames = Set<String>()
                for (k, audit) in audits.enumerated() where !audit.passed {
                    let report = inspection(audit)
                    let prefix = Array(audits.prefix(k + 1))
                    let previous = LearningLoop.tacticKey(audit.method).map { Set([$0]) } ?? []
                    let suspects = RepairLadder.suspectAssets(book, e, i, defects:report.defects)
                    for a in suspects { suspectNames.insert(a.kind + " " + a.name) }
                    let board = audit.stage != "视频"
                    let splitAvailable = !board && book.smartDispatch && RepairLadder.splitAvailable(r)
                    // 回放假定本镜尚未精简过（历史记录发生时还没有精简分镜）。
                    var unrewritten = r; unrewritten.rewrite = nil; unrewritten.job = nil
                    let decision = RepairLadder.decide(report:report, stage:audit.stage, board:board,
                        audits:prefix, used:audit.round, limit:limit, previousTactics:previous,
                        suspectAssets:suspects.map(\.id), splitAvailable:splitAvailable,
                        failures:prefix.filter { !$0.passed }.count,
                        simplifyAvailable:ShotSimplify.available(unrewritten, enabled:true),
                        feasibility:feasibility,
                        bonus:LearningLoop.bonus(audits:prefix))
                    decisions += 1
                    // 旧流程在这轮失败后是否真的又提交了一轮（同阶段、轮次 +1）。
                    let next = audits[(k + 1)...].first { $0.stage == audit.stage && $0.round == audit.round + 1 && $0.job != audit.job }
                    let nextLabel = next.map { $0.method + (($0.defects.isEmpty) ? "" : "（" + $0.defects.joined(separator:"/") + "）") } ?? "未继续提交"
                    // 4.49.45 的 boardStalled 是唯一在提交前硬停的同类熔断（attempts>=2 且最近两次缺陷有交集）。
                    let hard = ShotAudit.boardStalled(prefix, stage:audit.stage, report:report, attempts:audit.round)
                    var verdict = "旧流程已停止"
                    if let next {
                        withNext += 1
                        if hard && board {
                            // 引导帧同一问题熔断：现在先精简分镜，再停。
                            simplifyHits += 1; verdict = "改为精简分镜"
                        } else if hard {
                            hardHits += 1; verdict = "硬拦截·同一问题连续2次"
                        } else {
                            switch decision.action {
                            case .remedy(let tactic):
                                let old = LearningLoop.tacticKey(next.method)
                                if old == tactic || next.method.contains(RepairLadder.tacticLabel(tactic)) { same += 1; verdict = "沿用" }
                                else { changed += 1; verdict = "换策略" }
                            case .checkAsset: assetHits += 1; verdict = "强制拦截·先查参考图"
                            case .split: splitHits += 1; verdict = "强制拦截·改拆镜"
                            case .simplify: simplifyHits += 1; verdict = "改为精简分镜"
                            case .manual: manualHits += 1; verdict = "强制拦截·转人工"
                            case .stop: stopHits += 1; verdict = "硬拦截·达到上限"
                            }
                        }
                    } else {
                        oldStopped += 1
                        if hard { verdict = "硬拦截·旧流程已停" }
                    }
                    let nextNote = next == nil ? "旧流程未再提交" : "旧流程下一轮：" + nextLabel
                    lines.append("第\(audit.round)轮 " + audit.stage + " · 缺陷 " + (audit.defects.isEmpty ? "无" : audit.defects.joined(separator:"/")) +
                                 " · 上轮方法 " + audit.method + " → 新判定 " + decision.label + " 【" + verdict + "】 · " + nextNote)
                }
                rows.append(ReplayShot(episode:e, shot:i, decisions:lines, suspects:suspectNames.sorted(),
                                       risks:feasibility.risks.map(\.message), splitFrame:feasibility.splitFrame, audits:audits.count))
            }
        }
        out.append("真实失败镜头 \(failedShots) 个 · 失败审计 \(decisions) 轮 · 审计总计 \(allAudits.count) 轮")
        let enforced = hardHits + assetHits + splitHits + manualHits + stopHits + simplifyHits
        out.append("旧流程继续提交 \(withNext) 轮：当前规则将沿用 \(same) · 换策略 \(changed) · 提交前改道 \(enforced)（同一问题2次 \(hardHits) / 先查参考图 \(assetHits) / 拆镜 \(splitHits) / 精简分镜 \(simplifyHits) / 转人工 \(manualHits) / 上限 \(stopHits)） · 旧流程自行停止 \(oldStopped)")
        out.append("拍前可拍性预检：\(failedShots) 个失败镜头中 \(riskShots) 个可提前提示风险，\(splitShots) 个可自动拆镜")
        out.append("本工程策略成功率：" + LearningLoop.summary(audits:allAudits))
        for row in rows {
            out.append("")
            var head = "【第" + String(row.episode + 1) + "集第" + String(row.shot + 1) + "镜】审计 " + String(row.audits) + " 轮"
            if !row.suspects.isEmpty {
                head += " · 待核查参考图 " + row.suspects.joined(separator:"、")
            }
            if !row.risks.isEmpty {
                head += " · 预检风险 " + row.risks.joined(separator:"；")
                if let frame = row.splitFrame { head += "（可拆于 " + String(frame) + " 帧）" }
            }
            out.append(head)
            for line in row.decisions { out.append("  " + line) }
        }
        return out.joined(separator:"\n")
    }
    @MainActor static func replayCommand(project: String? = nil) throws -> String {
        let book = try latestDraft(project)
        return replay(book)
    }
}
