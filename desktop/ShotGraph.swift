import Foundation

// 阶段 3 镜头依赖图：把硬依赖（尾帧、同场接续、回放、接续锁定）显式成边，
// 执行时先排独立镜头，再排依赖链，单镜失败不再拖停整集。
enum ShotGraph {
    struct Plan {
        let ordered: [(Int, Int)]
        let blocked: [String]
        let cycleCount: Int
    }
    // 与 waitingForShot 使用同一口径：只有必须等待前镜的镜头才算硬依赖。
    static func hardDependency(_ book: Drama, _ e: Int, _ i: Int) -> (Int, Int)? {
        guard book.parts.indices.contains(e), book.parts[e].shots.indices.contains(i) else { return nil }
        let shot = book.parts[e].shots[i]
        guard shot.job == nil, let (n, j) = book.previousIndex(e, i) else { return nil }
        let link = shot.link?.transition ?? ""
        let depends = ScreenReplay.requested(shot.framePrompt) || shot.tail || shot.qcRepair?.anchorEntry == true ||
            ["match","continue"].contains(link) || (n == e && book.sameSet(e, j, i)) || book.continuitySource(e, i) != nil
        return depends ? (n, j) : nil
    }

    // Count only real, currently waiting edges inside the requested scope.
    // A stopped shot in the middle of a chain starts its own group.
    static func waitingCounts(_ book:Drama,rows:[(Int,Int)])->[UUID:Int] {
        let ids=Set(rows.map{book.parts[$0.0].shots[$0.1].id})
        var result=[UUID:Int]()
        for (e,i) in rows.sorted(by:{$0 > $1}) {
            let r=book.parts[e].shots[i]
            guard r.status.hasPrefix("等待接镜"),let (a,b)=hardDependency(book,e,i) else {continue}
            let parent=book.parts[a].shots[b].id
            guard ids.contains(parent) else{continue}
            result[parent,default:0]+=1+(result[r.id] ?? 0)
        }
        return result
    }

    static func order(_ book: Drama, rows: [(Int, Int)]) -> Plan {
        guard rows.count > 1 else { return Plan(ordered:rows, blocked:[], cycleCount:0) }
        let index = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ("\($0.element.0)-\($0.element.1)", $0.offset) })
        var deps = [[Int]](repeating:[Int](), count:rows.count)
        for (n, row) in rows.enumerated() {
            guard let (e, i) = hardDependency(book, row.0, row.1), let prior = index["\(e)-\(i)"] else { continue }
            deps[n].append(prior)
        }
        var done = [Bool](repeating:false, count:rows.count)
        let counts=waitingCounts(book,rows:rows)
        let impact=rows.map{counts[book.parts[$0.0].shots[$0.1].id] ?? 0}
        var ordered = [(Int, Int)]()
        var blocked = [String]()
        while ordered.count < rows.count {
            let ready = rows.indices.filter { !done[$0] && deps[$0].allSatisfy({ done[$0] }) }
            guard !ready.isEmpty else { break }
            // 同一轮内只放入开始时就绪的独立镜头，依赖它们的镜头下一轮再排。
            // Resolve outstanding work before new renders, within the same dependency wave.
            let resume=Set(ready.filter { n in
                let (e,i)=rows[n], shot=book.parts[e].shots[i]
                return shot.job != nil || shot.needsRecoveredReview
            })
            let newWork=ready.filter{!resume.contains($0)}.sorted{impact[$0]>impact[$1]}
            for n in ready.filter(resume.contains) + newWork { done[n] = true; ordered.append(rows[n]) }
        }
        let cycles = rows.indices.filter { !done[$0] }
        for n in cycles {
            let row = rows[n]
            blocked.append("第 " + String(row.0 + 1) + " 集第 " + String(row.1 + 1) + " 镜 · 依赖成环，保留原顺序")
            ordered.append(row)
        }
        return Plan(ordered:ordered, blocked:blocked, cycleCount:cycles.count)
    }

    // 当前可直接开拍的镜头（不在本批内的前置已完成验收且新鲜）。
    static func ready(_ book: Drama, rows: [(Int, Int)]) -> [(Int, Int)] {
        let batch = Set(rows.map { "\($0.0)-\($0.1)" })
        return rows.filter { row in
            guard let (e, i) = hardDependency(book, row.0, row.1) else { return true }
            if batch.contains("\(e)-\(i)") { return false }
            return book.acceptedShot(e, i) && book.fresh(e, i) && book.parts[e].shots[i].job == nil
        }
    }

    static func blockedReasons(_ book: Drama, rows: [(Int, Int)]) -> [String: String] {
        var out = [String: String]()
        for row in rows {
            let key = "第 " + String(row.0 + 1) + " 集第 " + String(row.1 + 1) + " 镜"
            guard let (e, i) = hardDependency(book, row.0, row.1) else { continue }
            let dep = book.parts[e].shots[i]
            if dep.job != nil { out[key] = "等待第 " + String(e + 1) + " 集第 " + String(i + 1) + " 镜回执" }
            else if !book.acceptedShot(e, i) || (!book.fresh(e, i) && !dep.manuallyAccepted) { out[key] = "等待第 " + String(e + 1) + " 集第 " + String(i + 1) + " 镜通过" }
        }
        return out
    }

    // 预算预估：每镜 1 次基础尝试，修复轮数按经验上限追加；仅用于提示与熔断，不占用额度。
    static func projectedAttempts(rows: [(Int, Int)], repairs: Int) -> Int {
        rows.count * (1 + max(0, repairs))
    }
}
