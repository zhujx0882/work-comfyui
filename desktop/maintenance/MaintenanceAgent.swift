import Foundation
import Darwin

// Separate from the signed desktop app. All provider access and all power
// decisions remain in Zhijia's existing, instance-pinned maintenance commands.
struct MaintenanceSchedule: Codable {
    static let period = 72 * 3600
    var lastSuccess = 0
    var next = 0
    var failedAttempts = 0
    var awaitingResume = false
    var lastAlert = 0
    var message = ""

    func action(now: Int, pending: Bool) -> String? {
        // A crashed maintenance process must be followed up even if the
        // regular check isn't due. Resume is incapable of starting a VM.
        if pending && !awaitingResume { return "resume" }
        guard now >= next || next - now > Self.period else { return nil }
        return pending ? "resume" : "run"
    }

    mutating func record(at now: Int, ok: Bool, pending: Bool, summary: String) -> Bool {
        message = summary
        if ok && !pending {
            lastSuccess = now
            next = now + Self.period
            failedAttempts = 0
            awaitingResume = false
            lastAlert = 0
            return false
        }
        let newlyPending = pending && !awaitingResume
        awaitingResume = pending
        failedAttempts = min(10, max(0, failedAttempts) + 1)
        next = now + (pending ? 300 : [900,1800,3600][min(2, failedAttempts - 1)])
        let notify = newlyPending || lastAlert == 0 || now - lastAlert >= 6 * 3600
        if notify { lastAlert = now }
        return notify
    }
}

struct AgentError: Error { let description: String }

struct MaintenanceRunner {
    let root: URL
    var schedule: URL { root.appendingPathComponent("maintenance-schedule.json") }
    var record: URL { root.appendingPathComponent("maintenance.json") }
    var log: URL { root.appendingPathComponent("maintenance.log") }
    let clock: () -> Int
    let invoke: (String) throws -> (ok: Bool, message: String)
    let notify: (String) -> Void

    static func date(_ seconds: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return seconds == 0 ? "尚未执行" : formatter.string(from: Date(timeIntervalSince1970: Double(seconds)))
    }

    func pending() throws -> Bool {
        // Never recreate a missing binding or make a paid request on corrupt data.
        guard let data = try? Data(contentsOf: record), data.count < 65536,
              let row = (try? JSONSerialization.jsonObject(with: data)) as? [String:Any],
              ["id","project","host","region","zone","image"].allSatisfy({ (row[$0] as? String)?.isEmpty == false })
        else { throw AgentError(description:"未找到有效的智驾巡检绑定，未操作电源。") }
        if let start = row["start"] {
            guard start is [String:Any] else { throw AgentError(description:"维护记录异常，请核实优云是否计费。") }
            return true
        }
        return false
    }

    func load() throws -> MaintenanceSchedule {
        if !FileManager.default.fileExists(atPath: schedule.path) { return MaintenanceSchedule() }
        return try JSONDecoder().decode(MaintenanceSchedule.self, from: Data(contentsOf: schedule))
    }

    func append(_ message: String) throws {
        let fm = FileManager.default
        if ((try? fm.attributesOfItem(atPath: log.path)[.size] as? NSNumber)?.intValue ?? 0) >= 131072 {
            let previous = log.appendingPathExtension("1")
            if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
            try fm.moveItem(at: log, to: previous)
        }
        let line = Data((Self.date(clock()) + "  " + message + "\n").utf8)
        if !fm.fileExists(atPath: log.path) { try line.write(to: log, options: .atomic); return }
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }

    func tick() throws -> Bool {
        // launchd also serialises executions. Guard manual invocations as well.
        let lock = open(root.appendingPathComponent("maintenance-schedule.lock").path,
                        O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
        guard lock >= 0 else {
            if errno == EWOULDBLOCK { return true }
            throw AgentError(description: "巡检锁不可用。")
        }
        defer { close(lock) }
        var state = try load()
        let now = clock()
        let before = try? pending()
        guard let action = state.action(now: now, pending: before ?? state.awaitingResume) else { return true }
        let result: (ok: Bool, message: String)
        do {
            guard before != nil else { throw AgentError(description:"巡检绑定缺失或异常，已停止电源操作。") }
            try append(action == "resume" ? "跟进上次维护，仅核查及收尾" : "开始检查优云状态")
            result = try invoke(action)
        } catch let issue as AgentError {
            result = (false, issue.description)
        } catch {
            result = (false, "无法执行智驾巡检，请检查应用及权限。")
        }
        let after = try? pending()
        let unresolved = after ?? before ?? state.awaitingResume
        let ok = result.ok && after == false
        let fallback = unresolved ? "维护未收尾，请核实优云是否仍在计费。" : "检查未完成，请核对智驾授权和网络。"
        let summary = (ok ? "检查完成  " : fallback + "  ") + String(result.message.prefix(512))
            .replacingOccurrences(of:"\n",with:" ")
        let alert = state.record(at: clock(), ok: ok, pending: unresolved, summary: summary)
        try JSONEncoder().encode(state).write(to: schedule, options: .atomic)
        try append(summary + "  下次" + (ok ? "检查 " : "重试 ") + Self.date(state.next))
        if alert { notify(fallback) }
        return ok
    }
}

#if !TESTING
@main enum MaintenanceAgent {
    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/studio.zhijia.yun")

    static func alert(_ text: String) {
        // Static messages only. No API output, IDs or secrets in notifications.
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/osascript")
        process.arguments = ["-e","on run argv","-e","display notification (item 1 of argv) with title \"智驾 AI · 优云巡检\"","-e","end run",text]
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
    static func call(_ command: String) throws -> (Bool,String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = root.appendingPathComponent("maintenance.sh")
        process.arguments = [command]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        // Never kill a power transition. Alert if e.g. Keychain access is waiting.
        let delayed = DispatchWorkItem {
            if process.isRunning { alert("巡检已等待超过 30 分钟，请检查钥匙串授权、网络和优云计费状态。") }
        }
        DispatchQueue.global().asyncAfter(deadline:.now() + 1800, execute:delayed)
        defer { delayed.cancel() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus == 0, String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines))
    }

    static func main() {
        umask(0o077)
        let runner = MaintenanceRunner(root: root, clock: { Int(Date().timeIntervalSince1970) }, invoke:call, notify:alert)
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case ["status"]:
                let state = try runner.load()
                print("最近成功检查 " + MaintenanceRunner.date(state.lastSuccess))
                print(state.message)
                print("下一次检查或重试 " + MaintenanceRunner.date(state.next))
                print(try runner.pending() ? "有维护等待收尾" : "无维护等待收尾")
            case ["tick"]: exit(try runner.tick() ? 0 : 1)
            default: exit(64)
            }
        } catch {
            let message = "本地巡检状态不可读写，请核对优云状态和本机巡检记录。"
            try? runner.append(message)
            alert(message)
            exit(1)
        }
    }
}
#endif

