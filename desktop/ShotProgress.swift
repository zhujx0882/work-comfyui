import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct SamplingProgress {
    let receipt:String
    init(receipt:String){self.receipt=receipt}
    var value=0, total=0
    private var previous:Date?
    var stepSeconds:Double?
    mutating func consume(_ data:Data,now:Date)->Bool {
        guard let event=try? obj(data),event["type"] as? String=="progress",
              let fields=event["data"] as? Obj,fields["prompt_id"] as? String==receipt,
              fields["node"] as? String=="13" || fields["node"] as? Int==13,
              let n=fields["value"] as? Int,let count=fields["max"] as? Int,
              count>0,count<=10000,n>value,n<=count,total==0 || count==total else{return false}
        if let previous {
            let delta=now.timeIntervalSince(previous)/Double(n-value)
            if delta>0.1 {stepSeconds=stepSeconds.map{$0*0.7+delta*0.3} ?? delta}
        }
        total=count;value=n;previous=now
        return true
    }
    var percent:Int {value*100/max(1,total)}
    func remaining(_ now:Date)->Double? {
        guard let previous,let stepSeconds else{return nil}
        let elapsed=now.timeIntervalSince(previous)
        guard elapsed>=0,elapsed<max(30,stepSeconds*2.5) else{return nil}
        return max(0,Double(total-value)*stepSeconds-elapsed)
    }
}

extension Studio {
    func observeSampling(_ c:Client,_ id:String)->Task<Void,Never>? {
        guard let first=c.samplingSocket(id) else{return nil}
        return Task { @MainActor [weak self] in
            var sample=SamplingProgress(receipt:id)
            var socket=first
            while !Task.isCancelled {
                let current=socket
                current.resume()
                await withTaskCancellationHandler(operation:{
                    do {
                        while !Task.isCancelled {
                            let message=try await current.receive()
                            guard !Task.isCancelled,self?.active?.receipt==id else{break}
                            if case .string(let text)=message,sample.consume(Data(text.utf8),now:Date()){
                                self?.sampling=sample
                            }
                        }
                    }catch{} // Receipt polling remains authoritative.
                },onCancel:{current.cancel(with:.goingAway,reason:nil)})
                current.cancel(with:.goingAway,reason:nil)
                do{try await Task.sleep(for:.seconds(8))}catch{return}
                guard self?.active?.receipt==id,let next=c.samplingSocket(id) else{return}
                socket=next
            }
        }
    }
}

struct ShotBatch {
    let title:String
    let lengths:[Int]
    let started=Date()
    var index=0,done=0,failed=0
    var bookID:UUID?
    var problemIDs=Set<UUID>()
    var label="准备分镜"
    var ended:Date?
    var samples=[Double]()
    var fraction:Int {done*100/max(1,lengths.count)}
    mutating func finish(_ success:Bool,elapsed:Double) {
        guard done+failed<=index,lengths.indices.contains(index) else{return}
        if success {
            done+=1
            if elapsed>1 {samples.append(elapsed/Double(max(lengths[index],1)))}
        }else{failed+=1}
    }
    static func median(_ values:[Double])->Double? {
        let sorted=values.filter{$0.isFinite && $0>0}.sorted()
        guard !sorted.isEmpty else{return nil}
        return (sorted[(sorted.count-1)/2]+sorted[sorted.count/2])/2
    }
    static func time(_ seconds:Double)->String {
        guard seconds.isFinite,seconds>=1,seconds<1e9 else{return "不足 1 秒"}
        let t=Int(seconds.rounded(.up))
        if t>=3600 {return "\(t/3600) 小时 \(t%3600/60) 分"}
        return t>=60 ? "\(t/60) 分 \(t%60) 秒":"\(t) 秒"
    }
    var total:Int {lengths.count}
    var currentStart:Date?
    func estimate(now:Date,live:SamplingProgress?)->String {
        guard ended==nil else{return "已用 "+Self.time((ended ?? now).timeIntervalSince(started))}
        guard let currentStart,lengths.indices.contains(index) else{return "正在准备"}
        let seconds=Double(max(1,lengths[index]))
        let elapsed=max(0,now.timeIntervalSince(currentStart))
        let remaining=Double(lengths.dropFirst(index+1).reduce(0,+))
        let fromSteps=live?.stepSeconds.map{$0*Double(live?.total ?? 0)/seconds}
        guard let rate=Self.median(samples) ?? fromSteps else{return "等待采样数据"}
        let current=max(live?.remaining(now) ?? 0,seconds*rate-elapsed)
        let eta=current+remaining*rate
        guard eta>0 else{return "等待本镜完成"}
        return (samples.isEmpty ? "按采样粗估剩余 ":"预计剩余 ")+Self.time(eta)
    }
}

struct ShotBatchPanel:View {
    let batch:ShotBatch
    let live:SamplingProgress?
    let director:Director
    let studio:Studio
    let close:()->Void
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)){context in
            VStack(alignment:.leading,spacing:7){
                HStack {
                    Text(batch.ended==nil ? "本批分镜":"上批分镜").fontWeight(.semibold)
                    Text("\(batch.done)/\(batch.total) 镜 · \(batch.fraction)%").foregroundStyle(iris).bold()
                    if batch.failed>0 && batch.bookID != director.book.id {Text("\(batch.failed) 镜需检查 · 返回原工程查看").foregroundStyle(.orange)}
                    Spacer()
                    Text(batch.estimate(now:context.date,live:live)).monospacedDigit()
                    if batch.ended != nil {Button(action:close){Image(systemName:"xmark")}.buttonStyle(.plain).help("收起本批结果")}
                }
                if batch.failed>0,batch.bookID==director.book.id {
                    let issues=ShotConcern.collect(director.book,ids:batch.problemIDs)
                    if let first=issues.first {
                        ShotConcernButton(director:director,studio:studio,rows:issues)
                        Text(first.location+" · "+first.reason).font(.callout).lineLimit(2).help(first.reason)
                    }
                }
                ProgressView(value:Double(batch.done),total:Double(max(batch.total,1))).tint(iris)
                HStack{
                    Text(batch.title+" · "+batch.label).lineLimit(1)
                    Spacer()
                    if batch.ended==nil {Text("已用 "+ShotBatch.time(context.date.timeIntervalSince(batch.started))).monospacedDigit()}
                }.foregroundStyle(.secondary).font(.callout)
            }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:12))
            .help("按完成的镜头计数。先用本镜采样速度粗估，之后按本批已完成镜头每秒视频耗时的中位数估算。未计后续重试、配音和剪辑。")
        }
    }
}

struct ShotGauge {
    let percent:Int
    var sample:SamplingProgress?
    var label:String { (percent>0 && percent<100 ? "约 ":"")+String(percent)+"%" }
    init?(_ p:Project,sample:SamplingProgress?) {
        guard p.shots.count==1,p.api==nil,p.png != true else{return nil}
        if p.completed {percent=100}
        else if p.cursor>0 {percent=99}
        else if p.drawingFrame {percent=p.receipt==nil ? 0:5}
        else if p.status.hasPrefix("正在下载") {percent=97}
        else if let id=p.receipt {
            let base=p.usesBoards ? 15:5
            if let sample,sample.receipt==id,sample.total>0 {
                self.sample=sample
                percent=base+(94-base)*sample.value/sample.total
            }else{percent=base}
        }else{percent=p.usesBoards ? 10:0}
    }
}

struct ShotGaugePanel:View {
    let gauge:ShotGauge
    let batch:ShotBatch?
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)){ctx in
            VStack(alignment:.leading,spacing:6){
                HStack {
                    Text("本镜进度  "+gauge.label).bold().foregroundStyle(iris)
                    Spacer()
                    if gauge.percent<94,let b=batch,b.ended==nil,let start=b.currentStart,
                       b.lengths.indices.contains(b.index),let rate=ShotBatch.median(b.samples) {
                        let left=rate*Double(b.lengths[b.index])-ctx.date.timeIntervalSince(start)
                        if left>0 {Text("本镜预计还需 "+ShotBatch.time(max(left,gauge.sample?.remaining(ctx.date) ?? 0)))}
                    }
                }
                ProgressView(value:Double(gauge.percent),total:100).tint(iris)
                if let sample=gauge.sample {
                    HStack{
                        Text("采样 "+String(sample.value)+"/"+String(sample.total)+" 步 · "+String(sample.percent)+"%")
                        Spacer()
                        if sample.value==sample.total {Text("等待视频输出")}
                        else if let t=sample.remaining(ctx.date),t>0 {Text("采样剩余约 "+ShotBatch.time(t))}
                        else {Text("等待下一步")}
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }.monospacedDigit()
        }.help("本镜进度按制作阶段和云端采样步数估算，保存成功后为 100%。本镜剩余时间参考本批已完成镜头的耗时。")
    }
}

struct ShotConcern:Identifiable {
    enum Group:String,CaseIterable {
        case blockedAsset="参考图待核查",blockedManual="需调整后重跑",frame="引导帧质检",video="视频质检",preflight="FLUX 定格预检",repair="修复方案",cloud="云端失败",asset="资产",other="其他问题",waiting="等待上游"
        static let order:[Group]=[.blockedAsset,.blockedManual,.frame,.video,.preflight,.repair,.cloud,.asset,.other,.waiting]
    }
    let part:UUID,id:UUID,location:String,reason:String,action:String,waiting:Bool
    var assets:[UUID]=[]
    static func classify(_ reason:String,waiting:Bool)->Group {
        if waiting {return .waiting}
        if reason.contains("需先核查参考图资产") {return .blockedAsset}
        if reason.contains("已暂停自动重绘") || reason.contains("停止重做") || reason.contains("建议按动作分段拆镜") {return .blockedManual}
        if reason.hasPrefix("标准图待处理") || reason.hasPrefix("等待对照图") || reason.contains("等待参考图修复") {return .asset}
        if reason.contains("FLUX 定格预检") {return .preflight}
        if reason.contains("云端明确返回了失败") || reason.contains("显存不足") {return .cloud}
        if reason.contains("修复方案格式无效") || reason.contains("修复预检") {return .repair}
        if reason.contains("帧未通过") || reason.contains("帧已达质检重做上限") || reason.contains("帧同类问题") || reason.contains("引导图修复") {return .frame}
        if reason.contains("质检") {return .video}
        return .other
    }
    var group:Group {Self.classify(reason,waiting:waiting)}
    static func groupHint(_ group:Group)->String {
        switch group {
        case .blockedAsset:return "先到「02 资产制作」核对点名的参考图：图不对就重绘或重新绑定，图没问题就复核并锁定；处理后再回本镜调整并续跑。"
        case .blockedManual:return "自动重绘已暂停：在「03 分镜与拍摄」修改首帧描述、参考图或站位，必要时按动作拆镜后再续跑。"
        case .frame:return "先用参考图、站位或动作分段解决，再重新绘制；不要原地重复重做。"
        case .video:return "核对候选片、分镜动作和接续；可拆镜或改选片，不重复抽卡。"
        case .preflight:return "修改分镜文字的动作、帧号或参考图后重新预检，此项未提交绘图。"
        case .repair:return "先看修复预检或格式提示，调整后手动“按意见重做”一次。"
        case .cloud:return "到任务中心核对云端明确失败原因（节点或显存），确认后再重做。"
        case .asset:return "在资产制作复核对应标准图，通过后上游镜头才会续拍。"
        case .waiting:return "等待上游镜头通过后自动续拍，无需单独重绘。"
        case .other:return "在分镜与拍摄核对原因和候选片。"
        }
    }
    struct Grouped:Identifiable {
        let group:Group,rows:[ShotConcern]
        var id:String {group.rawValue}
    }
    static func grouped(_ rows:[ShotConcern])->[Grouped] {
        Group.order.compactMap{group in
            let list=rows.filter{$0.group==group}
            return list.isEmpty ? nil:Grouped(group:group,rows:list)
        }
    }
    static func collect(_ book:Drama,ids:Set<UUID>?=nil)->[Self] {
        var roots=[Self](),waiting=[Self]()
        for (e,chapter) in book.parts.enumerated(){
            for (i,r) in chapter.shots.enumerated() where r.included {
                let why=r.status
                let depends=why.hasPrefix("等待接镜") || why.hasPrefix("等待对照图")
                let asset=why.hasPrefix("标准图待处理") || why.hasPrefix("等待对照图")
                let heldStatus=why.hasPrefix("暂缓质检") || why.hasPrefix("暂缓处理")
                if let ids {guard ids.contains(r.id) else{continue}}
                else {guard !r.accepted,(r.job==nil ? (depends || asset || heldStatus || r.media?.inspection?.approved==false):heldStatus) else{continue}}
                let report=r.media?.inspection
                var detail=[why]
                var action="请在分镜与拍摄核对候选片和提示词。"
                if depends {action=book.waitingFallback(e,i) ? "上游通过后自动续拍；若上游暂缓，本镜会改为参考图独立开拍。" : "先处理上游，复核通过后续跑本镜。"}
                else if asset {action="在资产制作复核对应标准图，通过后再续跑。"}
                else if why.contains("需先核查参考图资产"){action="先到「02 资产制作」核对点名的参考图：图不对就重绘或重新绑定，图没问题就复核并锁定；处理后再回本镜调整续跑。"}
                else if why.contains("已暂停自动重绘") || why.contains("停止重做"){action="自动重绘已暂停：在「03 分镜与拍摄」修改首帧描述、参考图或站位，必要时按动作拆镜后再续跑。"}
                else if r.job != nil {action="先核对原任务回执与下载状态，避免重复提交。"}
                else if why.contains("暂缓处理"){action="本批其余可执行镜头已先跑完：核对本镜原因后修复或续跑，不要重复提交。"}
                else if why.contains("中间帧未通过"){action="核对中间帧的动作时刻、站位和道具归属，再修复本镜。"}
                else if why.contains("首帧未通过"){action="先核对首帧的参考图和站位，再修复首帧。"}
                else if let report,!report.approved {
                    if !report.reason.clean.isEmpty && !why.contains(report.reason){detail.append("候选片质检 · "+report.reason)}
                    if let cause=report.rootCause,!cause.clean.isEmpty {detail.append("原因 · "+cause)}
                    if !report.correction.clean.isEmpty {action="建议修改 · "+report.correction}
                }
                let row=Self(part:chapter.id,id:r.id,location:"第 \(e+1) 集第 \(i+1) 镜 · "+r.scene,reason:detail.filter{!$0.isEmpty}.joined(separator:"\n"),action:action,waiting:depends,assets:namedAssets(why,book))
                if depends {waiting.append(row)}else{roots.append(row)}
            }
        }
        return roots+waiting
    }
    // 解析硬闸门文案里点名的参考图：“需先核查参考图资产（甲、乙）”，以及“标准图待处理 · 类别 · 名称 · 原因”。
    static func namedAssets(_ reason:String,_ book:Drama)->[UUID] {
        var names=[String]()
        if let start=reason.range(of:"需先核查参考图资产（"),let end=reason[start.upperBound...].firstIndex(of:"）") {
            names=reason[start.upperBound..<end].split(separator:"、").map{String($0).trimmingCharacters(in:.whitespaces)}
        }else if reason.hasPrefix("标准图待处理 · ") {
            let parts=reason.components(separatedBy:" · ")
            if parts.count>=3 {names=[parts[2].clean]}
        }
        var ids=[UUID]()
        for name in names {
            if let a=book.art.first(where:{$0.name==name}),!ids.contains(a.id){ids.append(a.id)}
        }
        return ids
    }
    struct RepairPlan {
        var assetIDs:[UUID]
        var shots:[(Int,Int)]
        var needsInspect:Bool
        var isEmpty:Bool {assetIDs.isEmpty && shots.isEmpty}
    }
    // 集中处理计划：先点名参考图，再按依赖顺序续拍所有待处理镜头（含等待接镜的依赖镜头）。
    static func repairPlan(_ rows:[Self],_ book:Drama)->RepairPlan {
        var assets=[UUID](),seen=Set<UUID>(),hits=[UUID:Int]()
        for row in rows {
            for id in row.assets {
                hits[id,default:0]+=1
                if seen.insert(id).inserted {assets.append(id)}
            }
        }
        // 4.50.12：被多个镜头点名的共用资产先修，一次可放行多镜；同票数保持原顺序。
        assets=assets.enumerated().sorted{(hits[$0.element] ?? 0,-$0.offset)>(hits[$1.element] ?? 0,-$1.offset)}.map(\.element)
        let qc:Set<Group>=[.blockedManual,.frame,.video,.preflight,.repair]
        let needed=rows.contains{qc.contains($0.group)}
        let ids=Set(rows.map(\.id))
        var shots=[(Int,Int)]()
        for (e,part) in book.parts.enumerated() {
            for (i,shot) in part.shots.enumerated() where shot.included && ids.contains(shot.id) {shots.append((e,i))}
        }
        return RepairPlan(assetIDs:assets,shots:shots,needsInspect:needed)
    }
    // 一键复核处理有图、未锁定且没有有效待核对任务的点名资产；未提交的残留任务可一并解除后复核。
    static func lockableAssets(_ ids:[UUID],_ book:Drama,jobs:[Project]=Project.read())->[ArtItem] {
        ids.compactMap{id in book.art.first{$0.id==id}}.filter{!$0.locked && $0.kind != "声线" && $0.image != nil && ($0.pendingImage == nil || $0.unsubmittedStandardJob(jobs) != nil)}
    }
    static func summary(_ rows:[Self])->String {
        let wait=rows.filter(\.waiting).count
        return "\(rows.count) 镜需检查 · 直接问题 \(rows.count-wait) · 等待前置 \(wait)"
    }
}

struct AssetRepairOutcome {
    var locked=[String](),repaired=[String](),failed=[String]()
}

@MainActor extension Director {
    // 仅解除从未取得回执、也未开始的标准图任务；已有回执的任务必须先去任务中心核对。
    func discardUnsubmittedPending(_ id:UUID) throws -> String {
        guard let k=book.art.firstIndex(where:{$0.id==id}),let pending=book.art[k].pendingImage,
              let job=book.art[k].unsubmittedStandardJob(Project.read()) else {
            throw Issue("该任务已有云端回执或结果，请先在任务中心核对，不能直接解除。")
        }
        var task=job
        task.status="未提交 · 已解除资产占用"
        try? task.save()
        book.art[k].pendingImage=nil
        try save()
        return "已解除未提交任务 · "+book.art[k].name
    }
    // 复核点名资产：通过即锁定；未通过把质检原因写入提示词自动重绘并复核，仍失败则保留待处理。
    func autoRepairAndLock(_ s:Studio,ids:[UUID]) async throws -> AssetRepairOutcome {
        var out=AssetRepairOutcome()
        for id in ids {
            guard let initial=book.art.first(where:{$0.id==id}),!initial.locked,initial.kind != "声线",initial.image != nil else{continue}
            if initial.pendingImage != nil {
                if initial.unsubmittedStandardJob(Project.read()) != nil {
                    do { message=try discardUnsubmittedPending(id) }
                    catch { out.failed.append(initial.name+"："+error.localizedDescription);continue }
                } else {
                    out.failed.append(initial.name+"：存在待核对标准图任务，请先到任务中心核对回执")
                    continue
                }
            }
            guard let a=book.art.first(where:{$0.id==id}),!a.locked,a.kind != "声线",a.image != nil,a.pendingImage == nil else{continue}
            do {
                _=try await inspectPicture(s,a,style:book.style,force:true)
                guard let k=book.art.firstIndex(where:{$0.id==id}) else{continue}
                book.art[k].locked=true
                try save()
                out.locked.append(a.name)
            }catch let blocked as PictureBlocked {
                guard blocked.result.verdict=="fail" else{out.failed.append(a.name+"："+blocked.result.label);continue}
                message="自动修复 · "+a.name+" · "+blocked.result.reason
                do {
                    try await standard(s,id:id,fix:blocked.result.repairInstruction)
                    guard let k=book.art.firstIndex(where:{$0.id==id}),let check=book.lastCheck(id),check.file==book.art[k].image,check.admitted else{
                        out.failed.append(a.name+"：重绘后仍未通过");continue
                    }
                    book.art[k].locked=true
                    try save()
                    out.repaired.append(a.name)
                }catch {
                    out.failed.append(a.name+"："+error.localizedDescription)
                }
            }catch {
                out.failed.append(a.name+"："+error.localizedDescription)
            }
        }
        return out
    }
    // 问题待处理集中处理：先自动复核/修复点名参考图，再按当前视觉质检与修复次数上限续拍所有待处理镜头。
    // 已有任务号的镜头只核对原任务，不重复提交；等待接镜的依赖镜头在上游通过后自动续拍。
    private func needInspect(_ plan:ShotConcern.RepairPlan)->Bool {plan.needsInspect || !plan.shots.isEmpty}
    func repairPendingConcerns(_ s:Studio) async throws -> String {
        // 调用方经 Studio.perform 进入时 busy 已置为 true，这里只检查停止/暂停，不能再用 busy 自拦。
        guard !stop,!s.pause else{throw Issue("已暂停或停止，请先恢复后再使用一键修复。")}
        let initial=ShotConcern.collect(book)
        guard !initial.isEmpty else{return "当前没有待处理问题。"}
        let plan=ShotConcern.repairPlan(initial,book)
        let vision=s.selectedWriter?.kind == .vision
        if needInspect(plan) {
            guard options.inspect else{throw Issue("一键修复需要在拍摄设置中开启视觉质检。")}
            guard vision else{throw Issue("一键修复需要先在云端连接选择图文模型。")}
            if plan.needsInspect {guard Recovery.shared.enabled else{throw Issue("请先开启「自动修复与续做」，再使用一键修复。")}}
        }
        var lines=[String]()
        if !plan.assetIDs.isEmpty {
            message="集中修复 · 复核并修复参考图 \(plan.assetIDs.count) 项"
            let result=try await autoRepairAndLock(s,ids:plan.assetIDs)
            let done=result.locked+result.repaired
            if !done.isEmpty {lines.append("已复核并锁定 \(done.count) 项参考图"+(result.repaired.isEmpty ? "":"（自动修复 \(result.repaired.count) 项）"))}
            if !result.failed.isEmpty {lines.append("参考图仍待处理："+result.failed.joined(separator:"；"))}
        }
        guard !stop,!s.pause else {
            lines.append("已暂停，保留已完成的修复。")
            let text=lines.joined(separator:"\n");message=text;return text
        }
        let nextPlan=ShotConcern.repairPlan(ShotConcern.collect(book),book)
        let next=nextPlan.shots
        if !next.isEmpty {
            if needInspect(nextPlan) {
                guard options.inspect else{throw Issue("一键修复需要在拍摄设置中开启视觉质检。")}
                guard vision else{throw Issue("一键修复需要先在云端连接选择图文模型。")}
            }
            do {
                try await withViews(libraryViewLimit) {
                    try await shootBatch(s,rows:next,inspect:options.inspect && vision)
                }
            }catch is CancellationError {throw CancellationError()}
            catch {
                let why=error.localizedDescription
                if !lines.contains(where:{$0.contains(String(why.prefix(60)))}) {lines.append(why)}
            }
        }
        let remaining=ShotConcern.collect(book)
        if remaining.isEmpty {lines.append("待处理项已清空。")}
        else {
            let preview=remaining.prefix(4).map{$0.location+" · "+String($0.reason.replacingOccurrences(of:"\n",with:" ").prefix(70))}.joined(separator:"；")
            lines.append("仍有 \(remaining.count) 镜待处理："+preview)
        }
        let text=lines.joined(separator:"\n")
        message=text
        // 部分完成或仍有需人工处理的镜头属于正常结果，汇总提示即可，不再按异常弹错并撤下后续任务。
        return text
    }
}

struct BulkConcernRepairButton:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let rows:[ShotConcern]
    var label:String? = nil
    @State private var confirm=false
    private var active:Bool {!rows.isEmpty && !s.busy && !d.automated && !s.directing}
    private var assetCount:Int {Set(rows.flatMap(\.assets)).count}
    private var qcCount:Int {ShotConcern.repairPlan(rows,d.book).needsInspect ? rows.filter{!$0.waiting}.count:0}
    var body:some View {
        Button(label ?? "一键修复并续拍 · \(rows.count) 项"){confirm=true}
            .controlSize(.small).disabled(!active)
            .help("集中处理问题待处理：先自动复核并修复点名参考图，再按当前质检与修复上限续拍所有待处理镜头；同场连续性与自动接尾帧的等待镜头，上游暂缓时会改为参考图独立开拍，人工尾帧、硬接、屏幕回放与修复锚点仍需先处理上游。可能启动优云并计费。")
            .alert("集中修复这 \(rows.count) 项待处理问题？",isPresented:$confirm){
                Button("取消",role:.cancel){}
                Button("开始修复"){
                    s.perform(stage:"集中修复",production:true){
                        d.stop=false
                        d.message=try await d.repairPendingConcerns(s)
                    }
                }
            }message:{
                let names=assetCount>0 ? "① 自动复核并修复 \(assetCount) 项点名参考图，通过后锁定；" : ""
                let shots=qcCount>0 ? "② 按当前视觉质检与修复设置集中续拍待处理镜头；" : "① 按当前拍摄设置集中续拍待处理镜头；"
                Text(names+shots+"同场连续性与自动接尾帧的等待镜头在上游通过后自动续拍；若上游暂缓，会改为参考图独立开拍。人工尾帧、硬接、屏幕回放与修复锚点仍需先处理上游。已有任务号的镜头只核对原任务，不会重复提交。可能启动优云并产生费用。")
            }
    }
}

struct BulkAssetReviewButton:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let ids:[UUID]
    var label:String? = nil
    let enabled:Bool
    @State private var confirm=false
    private var active:Bool {enabled && !s.busy && !d.automated && !s.directing && !ids.isEmpty}
    var body:some View {
        Button(label ?? "一键复核并锁定 · \(ids.count) 项"){confirm=true}
            .controlSize(.small).disabled(!active)
            .help("逐项复核点名参考图，通过后锁定；未通过会把质检原因写入提示词自动重绘并复核一次")
            .alert("复核并自动修复点名资产？",isPresented:$confirm){
                Button("取消",role:.cancel){}
                Button("开始复核"){
                    let list=ids
                    s.perform(stage:"一键复核并锁定"){
                        d.stop=false
                        let out=try await d.autoRepairAndLock(s,ids:list)
                        let locked=out.locked+out.repaired
                        if !locked.isEmpty {
                            d.message="已复核并锁定 \(locked.count) 项："+locked.joined(separator:"、")+(out.repaired.isEmpty ? "":"（自动修复 \(out.repaired.count) 项）")
                        }
                        if !out.failed.isEmpty {
                            let done=locked.isEmpty ? "":"已锁定 "+locked.joined(separator:"、")+"；"
                            throw Issue(String(done.prefix(180))+"未通过 "+out.failed.joined(separator:"；"))
                        }
                    }
                }
            }message:{
                Text("逐项复核 \(ids.count) 项点名参考图：通过的立即锁定；未通过的将把质检原因自动写入提示词重新生成并复核，仍不通过则保留待处理。可能启动优云并产生费用。")
            }
    }
}

struct PendingStandardBanner:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let item:ArtItem
    private var unsubmitted:Bool {item.unsubmittedStandardJob(Project.read()) != nil}
    private var title:String {unsubmitted ? "标准图任务尚未提交":"标准图任务待核对"}
    private var detail:String {
        let why=unsubmitted ? "该任务未取得云端回执，未提交生成，提示词暂时锁定。解除后可修改提示词并重新生成。":"该任务可能已有云端回执或结果，提示词暂时锁定。请先到任务中心核对，避免重复扣费。"
        guard let id=item.pendingImage,let task=Project.read().first(where:{$0.id==id}) else{return why}
        return why+" 当前状态："+task.status
    }
    var body:some View {
        if item.pendingImage != nil {
            VStack(alignment:.leading,spacing:6){
                HStack{
                    Label(title,systemImage:"clock.badge.exclamationmark")
                        .font(.callout.bold()).foregroundStyle(.orange)
                    Spacer()
                    if unsubmitted {
                        Button("解除未提交任务"){discard()}.controlSize(.small).disabled(s.busy || d.automated)
                            .help("该任务没有云端回执。解除后资产可继续修改提示词和重新生成，原任务记录保留。")
                    }else{
                        Button("任务中心"){s.tab=1}.controlSize(.small)
                    }
                }
                Text(detail)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            }.padding(10).background(.orange.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
        }
    }
    private func discard(){
        do { d.message=try d.discardUnsubmittedPending(item.id) }
        catch { d.failure=error.localizedDescription }
    }
}

struct AssetQuickActions:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let assetID:UUID
    let enabled:Bool
    @State private var confirm=false
    private var item:ArtItem? {d.book.art.first{$0.id==assetID}}
    private var active:Bool {enabled && !s.busy && !d.automated && !s.directing}
    var body:some View {
        if let a=item {
            HStack(spacing:6){
                if a.locked {
                    Button("解锁"){unlock(a)}.controlSize(.small).disabled(!active)
                        .help("解锁后才能重绘或重新绑定")
                }else{
                    if a.kind != "声线" {
                        Button("修改提示词"){editPrompt(a)}.controlSize(.small).disabled(!active)
                            .help("打开该资产的设定与绘图提示词；未提交的残留任务会先解除占用")
                        if a.pendingImage != nil && a.unsubmittedStandardJob(Project.read()) != nil {
                            Button("解除未提交任务"){discard(a)}.controlSize(.small).disabled(!active)
                                .help("该任务没有云端回执，解除后可修改提示词或重新生成")
                        }
                        Button(d.book.regenerationLabel(a)){confirm=true}.controlSize(.small).disabled(!active)
                            .help("生成或重绘该资产的标准图，可能启动优云并计费；未提交任务会重新生成")
                        Button("重新绑定…"){rebind(a)}.controlSize(.small).disabled(!active)
                            .help("从本机选择图片并做绑定前质检")
                    }
                    if a.image != nil && a.kind != "声线" {
                        Button("复核并锁定"){review(a)}.controlSize(.small).disabled(!active)
                            .help("复核当前图，通过后锁定该资产；未通过会把质检原因写入提示词自动重绘并复核一次")
                    }
                }
            }
            .alert("生成并绑定资产标准图？",isPresented:$confirm){
                Button("取消",role:.cancel){}
                Button("确认继续"){generate(a)}
            }message:{
                Text("「\(a.name)」将生成或核对 1 张标准图，可能启动优云并计费。新图更新共享绑定，原文件保留。")
            }
        }
    }
    private func editPrompt(_ a:ArtItem){
        if a.unsubmittedStandardJob(Project.read()) != nil {
            do { d.message=try d.discardUnsubmittedPending(a.id) }
            catch { d.failure=error.localizedDescription;return }
        }
        d.openPromptAsset=a.id
    }
    private func discard(_ a:ArtItem){
        do { d.message=try d.discardUnsubmittedPending(a.id) }
        catch { d.failure=error.localizedDescription }
    }
    private func generate(_ a:ArtItem){
        let id=a.id
        s.perform(stage:"标准图生成",production:true){
            d.stop=false;d.boundNotice=nil
            try await d.standard(s,id:id)
            d.boundNotice=BoundAssetNotice(d.book,id)
            try await d.withViews(10){try await d.completeViews(s,id)}
        }
    }
    private func rebind(_ a:ArtItem){
        let panel=NSOpenPanel();panel.allowedContentTypes=[.png,.jpeg]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        let id=a.id
        s.perform(stage:"绑定前质检"){
            d.stop=false
            try await d.bindChecked(s,id:id,url:url)
        }
    }
    private func review(_ a:ArtItem){
        let id=a.id
        s.perform(stage:"复核并自动修复"){
            d.stop=false
            let out=try await d.autoRepairAndLock(s,ids:[id])
            let done=out.locked+out.repaired
            d.message=done.isEmpty ? "":("已复核并锁定 "+done.joined(separator:"、")+(out.repaired.isEmpty ? "":"（自动修复 "+out.repaired.joined(separator:"、")+"）"))
            if let why=out.failed.first {throw Issue(why)}
        }
    }
    private func unlock(_ a:ArtItem){
        guard let k=d.book.art.firstIndex(where:{$0.id==a.id}) else{return}
        d.book.art[k].locked=false
        do{try d.save()}catch{d.failure=error.localizedDescription}
    }
}

struct ConcernRow:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let row:ShotConcern
    let compact:Bool
    let canLocate:Bool
    let locateShot:()->Void
    let locateAsset:(UUID)->Void
    private var book:Drama {d.book}
    private var canAct:Bool {canLocate && !s.busy && !d.automated && !s.directing}
    var body:some View {
        VStack(alignment:.leading,spacing:9){
            HStack(alignment:.firstTextBaseline){
                Text(row.location).font(.headline)
                Spacer()
                Button("定位分镜",action:locateShot).disabled(!canLocate)
                    .help("定位到本镜；拍摄期间可查看原因，批次结束或暂停后可定位")
            }
            if compact {
                Text(row.reason).lineLimit(3).textSelection(.enabled).help(row.reason)
            }else{
                Text(row.reason).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
            Text(row.action).foregroundStyle(iris).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            if canLocate,let e=book.parts.firstIndex(where:{$0.id==row.part}),
               let i=book.parts[e].shots.firstIndex(where:{$0.id==row.id}),!book.parts[e].shots[i].takes.isEmpty {
                ManualAcceptance(d:d,s:s,r:$d.book.parts[e].shots[i])
            }
            if !row.assets.isEmpty {
                HStack(alignment:.firstTextBaseline,spacing:8){
                    Text("点名参考图").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength:8)
                    let pending=ShotConcern.lockableAssets(row.assets,book)
                    if !pending.isEmpty {
                        BulkAssetReviewButton(d:d,s:s,ids:pending.map(\.id),enabled:canLocate)
                    }
                }
                LazyVGrid(columns:[GridItem(.adaptive(minimum:210,maximum:330),alignment:.leading)],alignment:.leading,spacing:8){
                    ForEach(row.assets,id:\.self){id in
                        if let a=book.art.first(where:{$0.id==id}) {
                            VStack(alignment:.leading,spacing:4){
                                Button{locateAsset(id)}label:{
                                    Label("定位资产 · "+a.name+(a.locked ? " · 已锁定":""),systemImage:a.locked ? "lock.fill":"photo").lineLimit(1)
                                }.disabled(!canLocate)
                                .help("打开「02 资产制作」并编辑该资产：可复核当前图、锁定、重绘或重新绑定。")
                                AssetQuickActions(d:d,s:s,assetID:id,enabled:canLocate)
                            }
                        }
                    }
                }
            }
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(surface,in:RoundedRectangle(cornerRadius:12))
    }
}

struct PendingConcernsPanel:View {
    @ObservedObject var director:Director
    @ObservedObject var studio:Studio
    let rows:[ShotConcern]
    @State private var open=true
    private var canLocate:Bool {!(studio.directing || director.automated)}
    private var groupSummary:String {
        ShotConcern.grouped(rows).map{$0.group.rawValue+" "+String($0.rows.count)}.joined(separator:" · ")
    }
    private func shotIndex(_ row:ShotConcern)->(Int,Int)? {
        guard let e=director.book.parts.firstIndex(where:{$0.id==row.part}),
              let i=director.book.parts[e].shots.firstIndex(where:{$0.id==row.id}) else{return nil}
        return (e,i)
    }
    private func locateShot(_ row:ShotConcern){
        guard let (e,i)=shotIndex(row) else{return}
        director.episode=e;director.focus=i;director.step=2;director.locateAsset=nil
        studio.tab=5
    }
    private func locateAsset(_ id:UUID,row:ShotConcern){
        guard let (e,i)=shotIndex(row) else{return}
        director.episode=e;director.focus=i;director.locateAsset=id;director.step=1
        studio.tab=5
    }
    var body:some View {
        if !rows.isEmpty {
            VStack(alignment:.leading,spacing:0){
                HStack(spacing:10){
                    Button{withAnimation(.easeInOut(duration:0.15)){open.toggle()}}label:{
                        HStack(spacing:10){
                            Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text("问题待处理").font(.headline)
                            Text("· \(rows.count) 镜").foregroundStyle(.orange).bold()
                            Text(groupSummary).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(groupSummary)
                            Spacer(minLength:8)
                            Text(open ? "收起":"展开处理").font(.callout).foregroundStyle(iris)
                            Image(systemName:open ? "chevron.up":"chevron.down").font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    BulkConcernRepairButton(d:director,s:studio,rows:rows,label:"一键修复并续拍")
                }
                if open {
                    Divider().padding(.vertical,8)
                    ScrollView{
                        LazyVStack(alignment:.leading,spacing:14){
                            ForEach(ShotConcern.grouped(rows)){section in
                                VStack(alignment:.leading,spacing:8){
                                    Text(section.group.rawValue+" · "+String(section.rows.count)).font(.headline)
                                    Text(ShotConcern.groupHint(section.group)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                                    ForEach(section.rows){row in
                                        ConcernRow(d:director,s:studio,row:row,compact:true,canLocate:canLocate,
                                                   locateShot:{locateShot(row)},
                                                   locateAsset:{id in locateAsset(id,row:row)})
                                    }
                                }
                            }
                        }
                    }.frame(maxHeight:320)
                }
            }.padding(12).background(soft,in:RoundedRectangle(cornerRadius:12))
        }
    }
}

struct ShotConcernButton:View {
    @ObservedObject var director:Director
    @ObservedObject var studio:Studio
    let rows:[ShotConcern]
    @State private var open=false
    private var canLocate:Bool {!(studio.directing || director.automated)}
    private func locate(_ row:ShotConcern,asset:UUID?=nil){
        guard let e=director.book.parts.firstIndex(where:{$0.id==row.part}),
              let i=director.book.parts[e].shots.firstIndex(where:{$0.id==row.id}) else{return}
        director.episode=e;director.focus=i
        if let asset {director.locateAsset=asset;director.step=1}else{director.locateAsset=nil;director.step=2}
        open=false;studio.tab=5
    }
    var body:some View {
        Button{open=true}label:{
            Label(ShotConcern.summary(rows)+" · 查看原因",systemImage:"exclamationmark.triangle.fill")
        }.foregroundStyle(.orange)
        .sheet(isPresented:$open){
            VStack(alignment:.leading,spacing:14){
                HStack(spacing:12){
                    Text(ShotConcern.summary(rows)).font(.title2.bold())
                    Spacer()
                    BulkConcernRepairButton(d:director,s:studio,rows:rows,label:"一键修复并续拍")
                    Button("关闭"){open=false}.keyboardShortcut(.cancelAction)
                }
                Text("先处理直接问题。等待接镜的片段无需单独重绘。").foregroundStyle(.secondary)
                ScrollView{
                    LazyVStack(alignment:.leading,spacing:14){
                        ForEach(ShotConcern.grouped(rows)){section in
                            VStack(alignment:.leading,spacing:8){
                                HStack(alignment:.firstTextBaseline){
                                    Text(section.group.rawValue+" · "+String(section.rows.count)).font(.headline)
                                    Spacer()
                                }
                                Text(ShotConcern.groupHint(section.group)).font(.callout).foregroundStyle(.secondary)
                                ForEach(section.rows){row in
                                    ConcernRow(d:director,s:studio,row:row,compact:false,canLocate:canLocate,
                                               locateShot:{locate(row)},
                                               locateAsset:{id in locate(row,asset:id)})
                                }
                            }
                        }
                    }
                }
            }.padding(22).frame(width:min(940,(NSScreen.main?.visibleFrame.width ?? 1100)-100),height:min(720,(NSScreen.main?.visibleFrame.height ?? 850)-100))
        }
    }
}

struct RepairNumbers {
    var first=0,initial=0,success=0,closed=0,waiting=0,pending=0
    var rounds=[Int:[Bool]](),failures=[String:Int]()
    static func rate(_ n:Int,_ total:Int)->String {
        total==0 ? "暂无样本":String(format:"%.2f%%（%d/%d）",100*Double(n)/Double(total),n,total)
    }
    init(_ book:Drama,jobs:[Project]) {
        let known=Dictionary(grouping:jobs.filter{$0.directorKey != nil && $0.qcRepair != nil},by:{$0.creationGoal ?? ""})
        for part in book.parts {
            for (i,r) in part.shots.enumerated() where r.included {
                if r.status.hasPrefix("等待接镜") || r.status.hasPrefix("等待对照图"){waiting+=1;continue}
                let name=book.title+" · "+part.name+" · 镜头 \(i+1)"
                let audit=r.repairAudit ?? []
                let inspections=r.takes.compactMap{$0.inspection}.filter{$0.verdict != "uncertain"}
                let fixes=r.takes.compactMap(\.qcRepair)
                let older=known[name] ?? []
                let repaired = !fixes.isEmpty || audit.contains{$0.round>0} || r.qcRepair != nil || (!older.isEmpty && r.status.hasPrefix("暂缓质检"))
                if r.job != nil || r.qcRepair != nil {if repaired {pending+=1};continue}
                guard r.manualOK==nil || r.choice != r.manualOK else{continue}
                let passed=r.media?.inspection?.approved==true
                let failed=r.status.hasPrefix("暂缓质检") || r.media?.inspection?.verdict=="fail"
                guard passed || failed else{continue}
                if repaired || !inspections.isEmpty || !audit.isEmpty {
                    initial+=1
                    if !repaired && inspections.first?.approved==true {first+=1}
                }
                if repaired {
                    closed+=1
                    if passed {success+=1}
                    if !passed {
                        let current=audit.last(where:{!$0.passed})?.defects
                        let issues=current ?? (r.status.contains("帧未通过") ? ["引导帧未通过（旧记录）"]:r.media?.inspection?.defects.map(\.label) ?? [])
                        for label in Set(issues) {failures[label,default:0]+=1}
                    }
                }
                // Only count inspected, full candidate videos in each round.
                for t in r.takes {
                    guard let n=t.qcRepair?.attempt,let qc=t.inspection,qc.verdict != "uncertain" else{continue}
                    rounds[n,default:[]].append(qc.approved)
                }
            }
        }
    }
}

struct RepairStatsButton:View {
    let book:Drama,jobs:[Project]
    @State private var show=false
    var body:some View {
        Button("修复成效"){show=true}.popover(isPresented:$show){
            let n=RepairNumbers(book,jobs:jobs)
            VStack(alignment:.leading,spacing:10){
                Text(book.title+" · 修复成效").font(.headline)
                Text("首轮通过　"+RepairNumbers.rate(n.first,n.initial))
                Text("修复后通过　"+RepairNumbers.rate(n.success,n.closed)).bold().foregroundStyle(iris)
                Text("修复中 \(n.pending) 镜　等待前置 \(n.waiting) 镜")
                Divider()
                ForEach(n.rounds.keys.sorted(),id:\.self){i in
                    let list=n.rounds[i] ?? []
                    Text("第 \(i) 轮视频复检　"+RepairNumbers.rate(list.filter{$0}.count,list.count))
                }
                ForEach(n.failures.keys.sorted(by:{n.failures[$0,default:0]>n.failures[$1,default:0]}),id:\.self){label in
                    Text(label+"　\(n.failures[label,default:0]) 镜")
                }
                Text("按工程已出结论的镜头统计，含首帧拦截。人工认可、等待、处理中不计。各轮仅统计有复检的候选视频，一镜可有多项缺陷。旧首帧修复按同名任务估算。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.padding(18).frame(width:410)
        }
    }
}
