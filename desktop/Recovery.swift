import SwiftUI
import AVFoundation

// Only retry the operation which failed. No submit, publication, billing or power API here.
@MainActor final class Recovery:ObservableObject {
    struct Event:Codable,Identifiable {
        var id=UUID(),date=Date()
        let stage:String,action:String,result:String
        let attempt:Int
    }
    static let shared=Recovery()
    @Published var enabled=true {
        didSet {
            #if !TESTING
            UserDefaults.standard.set(!enabled,forKey:"disableStageRecovery")
            #endif
        }
    }
    @Published private(set) var events=[Event]()
    init(){
        #if !TESTING
        enabled = !UserDefaults.standard.bool(forKey:"disableStageRecovery")
        if let bytes=UserDefaults.standard.data(forKey:"stageRecoveryHistory"),
           let rows=try? JSONDecoder().decode([Event].self,from:bytes){events=Array(rows.prefix(100))}
        #endif
    }
    func note(_ stage:String,_ action:String,_ result:String,_ attempt:Int=0){
        events.insert(Event(stage:stage,action:action,result:result,attempt:attempt),at:0)
        Evo.record(events[0])
        events=Array(events.prefix(100))
        #if !TESTING
        if let bytes=try? JSONEncoder().encode(events){UserDefaults.standard.set(bytes,forKey:"stageRecoveryHistory")}
        #endif
    }
    // The UI is the final stop, not a place to replay whole operations. Record categories only.
    struct Target {
        let book:UUID,part:UUID,shot:UUID
    }
    func recordStop(_ error:Error,stage:String) {
        let message=(error as? Issue)?.text ?? ""
        let reason:String
        switch error {
        case is CancellationError:return
        case is WriterUnavailable,is URLError:reason="服务或网络暂不可用"
        case is InvalidWriting,is BoardMismatch:reason="写作或剧情一致性待核对"
        default:
            if message.contains("优化 FLUX 与 H3 提示词") {reason="单镜提示词未完成，已保留草稿"}
            else if message.contains("拍摄前分镜审核") {reason="拍前审核待核对，保留已通过镜头"}
            else if message.contains("编排分镜") || message.contains("镜号") {reason="分镜编排待续，保留已完成部分"}
            else if message.contains("回执") || message.contains("任务号") {reason="核对已有任务，避免重复提交"}
            else if message.contains("拆镜") || message.contains("接续仍有冲突") {reason="核对拆镜接点、原片和剩余重做次数"}
            else if ["密钥","鉴权","权限","余额"].contains(where:message.contains) {reason="账户或授权待确认"}
            else if ["上限","额度","预算"].contains(where:message.contains) {reason="核对已确认的制作上限"}
            else if ["质检","候选","剧情","分镜"].contains(where:message.contains) {reason="核对剧情或候选片"}
            else if ["绑定","标准图","参考图","资产"].contains(where:message.contains) {reason="核对素材和绑定"}
            else if ["音色","配音","台词"].contains(where:message.contains) {reason="核对角色配音"}
            else if ["磁盘","文件","空间"].contains(where:message.contains) {reason="核对文件和可用空间"}
            else {reason="未能安全自动修复，请查看原始提示"}
        }
        note(stage,reason,"需确认")
    }
    enum Step {
        case speech,export,download,catalog,writing,review,queue,assets,reference,preflight,inputRead
        var label:String {
            switch self {
            case .assets:return "重新提取本集资产"
            case .reference:return "重新核对本镜引用或时序"
            case .preflight:return "重新读取服务状态"
            case .inputRead:return "重读同一张参考图"
            case .speech:return "原音色重试"
            case .export:return "原时间线重新合成"
            case .download:return "按原回执重新下载"
            case .catalog:return "重新读取节点"
            case .writing:return "重新请求精修"
            case .review:return "重新请求质检"
            case .queue:return "等待队列空闲"
            }
        }
        func reason(_ error:Error)->String? {
            let msg=(error as? Issue)?.text ?? ""
            switch self {
            case .speech:
                if msg.hasPrefix("优云队列忙或剩余显存不足"){return "配音显存不足或队列忙"}
                if msg.hasPrefix("本机配音超过 30 秒"){return "Mac 配音超时"}
                return nil
            case .queue:
                if error is BusyQueue {return "已有任务"}
            case .preflight,.inputRead:
                if msg=="返回的数据格式不正确。" || msg=="未收到服务响应。" {return "状态响应不完整"}
                if self == .inputRead && msg.hasPrefix("服务返回 HTTP 404，"){return "上传后图片暂未就绪"}
            case .export:
                let ns=error as NSError
                // AVError.h: media services reset, temporarily unavailable encoder, interrupted operation.
                if ns.domain==AVFoundationErrorDomain && [-11819,-11840,-11847].contains(ns.code){return "媒体服务中断"}
                return nil
            case .writing,.review,.reference,.assets:
                if self == .review,[
                    "图片质检返回格式异常，保留原图待复核",
                    "图片质检缺少服装、画风或视角结论，未准入",
                    "图片质检 · 未能判断成图的实际画风，未准入，请重新核验。",
                    "图片质检结论冲突，请重新复核",
                    "质检结论与缺陷记录冲突，请复核。",
                    "镜头身份评分异常"
                ].contains(msg) {return "质检报告缺项或冲突"}
                if error is WriterUnavailable{return "写作服务暂不可用"}
                if error is InvalidWriting || msg=="精修稿为空或篇幅异常。" || (self == .review && FilmReport.incomplete(msg)){return "模型输出不完整"}
            case .download,.catalog:
                if self == .catalog && msg=="返回的数据格式不正确。" {return "节点清单响应不完整"}
                if self == .download && (msg.hasPrefix("无法读取 PNG") || msg.hasPrefix("下载结果不是 MP4")) {return "文件头异常"}
            }
            if self == .download && msg.hasPrefix("服务返回 HTTP 404，"){return "原回执文件尚未就绪"}
            if [.download,.catalog,.preflight,.inputRead].contains(self),
               let e=error as? URLError,[.badServerResponse,.cannotDecodeContentData,.cannotParseResponse].contains(e.code){return "读取响应中断"}
            if Recovery.temporaryHTTP(error){return "网关暂不可用"}
            if let e=error as? URLError,[.timedOut,.cannotConnectToHost,.networkConnectionLost,.notConnectedToInternet,.cannotFindHost,.dnsLookupFailed].contains(e.code){return "网络中断"}
            return nil
        }
    }
    struct BusyQueue:LocalizedError {var errorDescription:String?{"已有其他队列任务，已保留项目。队列空闲后可核对并继续。"}}
    nonisolated static func temporaryHTTP(_ error:Error)->Bool {
        guard let text=(error as? Issue)?.text else{return false}
        return [408,429,500,502,503,504].contains{text.hasPrefix("服务返回 HTTP \($0)，")}
    }
    struct GatewayRecovery {
        private var failures=0
        private(set) var refreshed=false
        mutating func shouldRefresh(_ error:Error,eligible:Bool)->Bool {
            guard eligible,!refreshed,let e=error as? URLError,
                  [.timedOut,.cannotConnectToHost,.networkConnectionLost].contains(e.code) else{failures=0;return false}
            failures+=1
            guard failures>=2 else{return false}
            refreshed=true
            return true
        }
    }
    nonisolated static func validateQueue(_ value:Obj)throws->Obj {
        guard value["queue_running"] is [Any],value["queue_pending"] is [Any] else{throw Issue("返回的数据格式不正确。")}
        return value
    }
    func retry<T>(_ step:Step,_ stage:String,stop:()->Bool={false},run:()async throws->T)async throws->T {
        var n=0,emptyReviews=0
        let limit:Int
        switch step {
        case .queue:limit=12
        case .download,.catalog,.speech,.preflight,.inputRead:limit=2
        default:limit=1
        }
        do {
            while true {
                try Task.checkCancellation()
                if n>0 && (stop() || !enabled){throw CancellationError()}
                do {
                    let value=try await run()
                    if n>0 && (Task.isCancelled || stop()) {throw CancellationError()}
                    if n>0 {note(stage,step.label,"已恢复",n)}
                    return value
                }catch{
                    guard enabled,!Task.isCancelled,!stop(),let why=step.reason(error) else{throw error}
                    // Grant one extra review only after two empty replies. Never resubmit a render.
                    if step == .review,let bad=error as? InvalidWriting,Client.transientWriting(bad.reason) {
                        emptyReviews+=1
                    }
                    let emptyRetry=emptyReviews==2 && n==1
                    guard n<limit || emptyRetry,step != .queue || error is BusyQueue || n<2 else{throw error}
                    n+=1
                    note(stage,(emptyReviews==n ? "质检服务空回复":why)+" · "+step.label,"等待重试",n)
                    #if !TESTING
                    let delay=step == .queue ? 10:step == .speech ? 12*n:3*n
                    for _ in 0..<delay {
                        if stop() || !enabled {throw CancellationError()}
                        try await Task.sleep(for:.seconds(1))
                    }
                    #endif
                }
            }
        } catch {
            if n>0 {note(stage,step.label,error is CancellationError || stop() ? "已暂停":"未恢复",n)}
            throw error
        }
    }
}

struct RecoverySwitch:View {
    @ObservedObject private var center=Recovery.shared
    var body:some View {
        Toggle("自动修复与续做 · 模型重试可能增加用量",isOn:$center.enabled)
    }
}

struct RepairHistory:View {
    @ObservedObject private var center=Recovery.shared
    @State private var expanded:Bool
    init(expanded:Bool=false){_expanded=State(initialValue:expanded)}
    var body:some View {
        DisclosureGroup(isExpanded:$expanded){
            ScrollView {
                LazyVStack(alignment:.leading,spacing:9){
                    Text("先校正镜号、引用和时序，保留通过的镜头。可选精修异常时沿用合格原稿送审。连接持续中断时尝试重建一次直连，下载只用原回执。遇到歧义、额度或回执不明时保留进度，等待确认。").font(.caption).foregroundStyle(.secondary)
                    ForEach(center.events){ event in
                        HStack {
                            Text(event.date,format:.dateTime.month().day().hour().minute().second()).font(.caption.monospacedDigit())
                            Text(event.stage).bold()
                            Text(event.action).lineLimit(3).help(event.action)
                            Spacer()
                            if event.attempt>0 {Text("第 \(event.attempt) 次").font(.caption)}
                            Text(event.result).foregroundStyle(event.result=="已恢复" ? Color.green:iris)
                        }
                    }
                }
            }.frame(maxHeight:176)
        }label:{
            HStack {
                Label("智能修复记录",systemImage:"wrench.and.screwdriver").bold()
                if let first=center.events.first {Text(first.stage+" · "+first.result).lineLimit(1).foregroundStyle(.secondary)}
                Spacer()
                Toggle("自动恢复",isOn:$center.enabled).toggleStyle(.switch).controlSize(.small)
            }
        }.padding(10).background(surface,in:RoundedRectangle(cornerRadius:12)).tint(iris)
    }
}

extension Studio {
    // Release cached models only on the managed instance after a confirmed OOM.
    func releaseAfterOOM(_ job:Project)async throws {
        guard managed,let cloud=job.cloudID,cloud==boundID,let session=lease,ready,
              let c=client,c.root.absoluteString==job.address,let id=job.receipt,job.confirmedFailure==id,
              connectedHost != nil,connectedHost==(try cloudAPI()).account.binding else{
            throw Issue("显存不足，无法确认原实例和失败回执，已暂停。")
        }
        let machine=try await cloudAPI().describe()
        guard session.matches(machine),machine.state=="Running",try await c.idle(),!pause,
              lease==session,ready,Recovery.shared.enabled else{throw Issue("显存不足，实例忙或已变化，未释放模型。")}
        try Task.checkCancellation()
        _=try await c.data("free",body:json(["free_memory":true,"unload_models":true]))
        Recovery.shared.note("云端 · "+String(id.prefix(8)),"显存不足 · 空闲时请求卸载缓存模型","等待重试",1)
    }
}
