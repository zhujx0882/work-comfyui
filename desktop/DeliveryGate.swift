import Foundation

// 阶段 4 交付门：在剪辑导出前统一验收镜头、回执和需检查项，并列出例外队列。
// 只读判断，不修改镜头、任务或工程；任何硬门槛未通过都不放行。
enum DeliveryGate {
    struct Item: Identifiable, Equatable {
        let id: String
        let label: String
        let passed: Bool
        let detail: String
    }
    struct Exception: Identifiable, Equatable {
        let id: UUID
        let location: String
        let group: ShotConcern.Group
        let action: String
    }
    struct Report {
        let title: String
        let scope: [Int]
        let items: [Item]
        let exceptions: [Exception]
        let pendingReceipts: Int
        let confirmedFailures: Int
        var passed: Bool { items.allSatisfy(\.passed) && exceptions.isEmpty }
        var failedItems: [Item] { items.filter { !$0.passed } }
        var summary: String {
            passed ? "交付验收通过 · \(items.count) 项全部满足" :
                "交付验收未通过 · \(failedItems.count) 项不满足 · \(exceptions.count) 个例外"
        }
        var text: String {
            var lines = ["交付体检 · 作品《" + title + "》", summary]
            for item in items { lines.append((item.passed ? "✓ " : "✗ ") + item.label + " · " + item.detail) }
            for row in exceptions { lines.append("例外 · " + row.location + " · " + row.group.rawValue + " · " + row.action) }
            return lines.joined(separator:"\n")
        }
    }

    static func belongs(_ job: Project, _ book: Drama) -> Bool {
        if book.parts.contains(where:{$0.shots.contains(where:{$0.job==job.id})}) ||
            book.art.contains(where:{$0.pendingImage==job.id}) || book.guides?.contains(where:{$0.id==job.id})==true {return true}
        if let project=job.flowProject {return project==book.id}
        return job.creationGoal?.hasPrefix(book.title + " · ")==true
    }

    static func report(_ book: Drama, scope: Range<Int>, jobs: [Project]) -> Report {
        let chapters = scope.filter { book.parts.indices.contains($0) }
        var included = 0, accepted = 0, missing = 0, failedQC = 0
        var scopeIDs = Set<UUID>()
        for e in chapters {
            for (i,r) in book.parts[e].shots.enumerated() where r.included {
                included += 1
                scopeIDs.insert(r.id)
                if book.pictureConfirmed(e,i) { accepted += 1 }
                if r.prompt.clean.isEmpty { missing += 1 }
                if let report = r.media?.inspection, report.verdict == "fail", !r.accepted { failedQC += 1 }
            }
        }
        let concerns = ShotConcern.collect(book).filter { scopeIDs.contains($0.id) }
        let related = jobs.filter { belongs($0, book) && !$0.completed }
        let pending = related.filter { $0.receipt != nil && $0.receipt != $0.confirmedFailure }
        let failed = related.filter { $0.receipt != nil && $0.receipt == $0.confirmedFailure }
        let items: [Item] = [
            .init(id:"shots", label:"分镜完整", passed:included > 0 && missing == 0,
                  detail: included == 0 ? "所选范围没有入片镜头" : missing == 0 ? "入片 \(included) 镜" : "\(missing) 镜缺少提示词"),
            .init(id:"accepted", label:"镜头全部验收", passed:accepted == included && included > 0,
                  detail:"\(accepted)/\(included) 镜通过验收或人工确认"),
            .init(id:"qc", label:"质检失败不放行", passed:failedQC == 0,
                  detail: failedQC == 0 ? "无未处理的质检失败" : "\(failedQC) 镜质检失败待处理"),
            .init(id:"receipts", label:"无待核回执", passed:pending.isEmpty,
                  detail: pending.isEmpty ? "没有回执不明的任务" : "\(pending.count) 个任务回执待核对"),
            .init(id:"concerns", label:"无需检查镜头", passed:concerns.isEmpty,
                  detail: concerns.isEmpty ? "所选范围无待检查项" : "\(concerns.count) 镜需检查")
        ]
        var exceptions = concerns.map { row in
            Exception(id:row.id, location:row.location, group:row.group, action:row.action)
        }
        for job in pending {
            exceptions.append(.init(id:job.id, location:"任务 " + String(job.id.uuidString.prefix(8)),
                                    group:.cloud, action:"先核对云端回执与下载状态，避免重复提交"))
        }
        for job in failed {
            exceptions.append(.init(id:job.id, location:"任务 " + String(job.id.uuidString.prefix(8)),
                                    group:.cloud, action:"云端明确失败，确认原因后再重做"))
        }
        return Report(title:book.title, scope:chapters, items:items, exceptions:exceptions,
                      pendingReceipts:pending.count, confirmedFailures:failed.count)
    }

    static func check(_ book: Drama, scope: Range<Int>, jobs: [Project]) throws {
        let result = report(book, scope:scope, jobs:jobs)
        guard result.passed else {
            let first = result.failedItems.first.map { $0.label + " · " + $0.detail } ?? result.summary
            throw Issue("交付验收未通过 · " + first + (result.exceptions.isEmpty ? "" : " · 例外 " + String(result.exceptions.count) + " 项"))
        }
    }
}
