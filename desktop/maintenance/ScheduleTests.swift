import Foundation

@main enum ScheduleTests {
    static func main() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:base) }
        let record = base.appendingPathComponent("maintenance.json")
        func bind(_ pending: Bool) throws {
            var row: [String:Any] = ["id":"demo","project":"demo","host":"demo","region":"demo","zone":"demo","image":"demo"]
            if pending { row["start"] = ["accepted":true] }
            try JSONSerialization.data(withJSONObject:row).write(to:record,options:.atomic)
        }
        var now = 1_800_000_000, actions = [String](), alerts = [String]()
        var work: (String)throws->Bool = { _ in true }
        func newRunner() -> MaintenanceRunner {
            MaintenanceRunner(root:base,clock:{now},invoke:{ action in
                actions.append(action)
                return (try work(action),"simulated")
            },notify:{alerts.append($0)})
        }
        func tick(_ ok:Bool=true) throws {
            let success = try newRunner().tick()
            precondition(success == ok)
        }
        try bind(false)
        try tick()
        try tick()
        now += 72*3600-1
        try tick()
        precondition(actions==["run"])
        now += 1
        work = { action in
            // A second process must not submit an overlapping check.
            try tick()
            precondition(actions.count==2)
            now += 310
            return true
        }
        try tick()
        let next = try newRunner().load().next
        precondition(actions==["run","run"] && next==now+72*3600)
        print("PASS restart, no overlapping check, exact 72h and time anchored after completion")
        work = { _ in false }
        now = next+4*3600
        try tick(false)
        now += 899
        try tick()
        precondition(actions.count==3 && alerts.count==1)
        now += 1
        try tick(false)
        precondition(actions.count==4 && alerts.count==1)
        now += 1800
        work = { _ in true }
        try tick()
        precondition(actions.count==5)
        print("PASS missed schedule after sleep, failure backoff, alerts rate limited")
        try bind(true)
        now += 300
        try tick(false)
        precondition(actions.last=="resume" && alerts.count==2)
        let count=actions.count
        now += 299
        try tick()
        precondition(actions.count==count)
        now += 1
        work = { action in
            precondition(action=="resume")
            try bind(false)
            return true
        }
        try tick()
        try tick()
        precondition(actions.count==count+1 && actions.last=="resume")
        print("PASS interrupted maintenance only resumes, no second start, no success until cleared")
        now += 72*3600
        try FileManager.default.removeItem(at:record)
        try tick(false)
        precondition(actions.count==count+1 && alerts.count==3)
        now += 900
        try Data("{}".utf8).write(to:record)
        try tick(false)
        precondition(actions.count==count+1 && alerts.count==3)
        print("PASS absent or invalid binding blocks all calls")
    }
}

