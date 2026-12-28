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
    let showIssue:(UUID)->Void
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
                    let issues=ShotConcern.collect(director.book).filter{batch.problemIDs.contains($0.id)}
                    if let first=issues.first {
                        Button("本批待处理 · \(issues.count) 镜"){showIssue(first.id)}.tint(TaskPhase.attention.color)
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
    static let guideReady="引导帧复核通过 · 待拍摄 · "
    static let interruptedGuide="图片质检中断或素材已变化，未准入"
    // Explain this frame, not a stale video rejection. Restrict the hints
    // to the initial finding, before a second review may list correct details.
    static func guideAdvice(_ reason:String,prior:String?)->String? {
        guard reason.hasPrefix("暂缓质检 · 引导图修复 · ") ||
              reason.hasPrefix("暂缓质检 · 关键动作第 ") ||
              reason.hasPrefix("暂缓处理 · 引导图修复 · ") else{return nil}
        let cause=String(reason.prefix(while:{$0 != "\n"}))
        func has(_ pattern:String)->Bool {cause.range(of:pattern,options:.regularExpression) != nil}
        let frame=cause.range(of:#"第\s*\d+\s*帧"#,options:.regularExpression).map{String(cause[$0])} ?? "本帧"
        let header=frame+" · "
        if has("复核未收到完整回复") {
            return header+"上次复核没有完整结论。点「仅修本镜引导帧」复查现有图片，先核对回执，复查通过后再拍视频。"
        }
        if has("屏内|监视器|屏幕"),has("山水|回放|裁切线") {
            return header+"放大核对屏幕内的回放内容。屏内裁切后的主体应保持到下一次切换，不能把回放物件画到现场。"
        }
        var steps=[String]()
        if let prior,has(#"第\s*0\s*帧"#),has("上镜|上一镜|接续|接镜"),has("跳变|中断|凭空|不连贯|多出|突变|突然|未衔接|无法衔接") {
            steps.append("对照 "+prior+" 的片尾与本镜开场。若空手变持物、站姿或握点突变，先补取物或换姿动作，再核对首帧。")
        }
        if has("身份评分低于|身份评分 [0-9]+ 分|人物一致性不足|五官比例|白发|发际线|脸型偏") {
            steps.append("对照角色标准图检查脸型、发际线及特征归属，不把一人的发色带到另一人。")
        }
        if !steps.isEmpty {return header+steps.joined()}
        if has("多出|重复列队|多[一二两三]人|多余人物|人数不符|实际可数出|超过约定"),has("队列|左列|右列|通道") {
            return header+"分开核对前景、左右两列和尽头人物，逐列数人、握点和枪尖。移除多余人物时一并恢复后景。"
        }
        if has("多出手|多出一只手|第三只手|三只手|多余手臂|手臂连接异常|肢体错接") {
            return header+"逐人从肩追到腕，分开核对握持手和空手，检查移动前的位置是否还留着一只手。"
        }
        if has("红缨|缨穗|穗尾"),has("裁切|截断|出画|底边") {
            return header+"核对道具图中的尖端轮廓，为下垂的缨穗留出下沿空间，保留原握点与景别。"
        }
        if has("低握|错手|画框下方|手在画内") {
            return header+"沿肩肘确认持物手。近景的画外握点只写在动作说明里，核对是否误用了完整道具图。"
        }
        if has("服装偏|服饰偏|腰带|领型|盘扣|衣色") {
            return header+"在参考图工作台逐人核对本镜造型，分别检查领口、袖口、腰带、下装及配色。"
        }
        return header+"先对照本帧动作与参考图，再检查前后握点和人物站位。疑点未解决时保留原片。"
    }
    static func guideIDs(_ rows:[Self],_ book:Drama)->Set<UUID> {
        let candidates=Set(rows.filter{!$0.waiting && $0.group == .frame}.map(\.id))
        var ids=Set<UUID>()
        for (e,part) in book.parts.enumerated() {
            for (i,r) in part.shots.enumerated() where candidates.contains(r.id) && r.included && r.job==nil && !r.accepted && r.repairStart==nil {
                if book.waitingForShot(e,i,held:[])==nil,book.motionRepair(e,i,signature:book.fingerprint(e,i)) != nil {ids.insert(r.id)}
            }
        }
        return ids
    }
    static let pausedBeforeSubmit="分镜已变化或暂停，未提交视频。"
    // Releases up to 4.50.54 persisted the localized Swift cancellation as a
    // shot failure. Project the legacy state without rewriting the draft.
    static let pausedReview="本镜复检已暂停，续跑时会重新核对引导帧。"
    static func resumeStatus(_ status:String)->String {
        if status==CancellationError().localizedDescription ||
            (status.contains("Swift.CancellationError") && status.range(of:#"^\s*[^()（）\n]*[(（]Swift\.CancellationError(?:错误| error )\s*1[。.]*[)）][。.]*\s*$"#,options:.regularExpression) != nil) {
            return pausedReview
        }
        return status
    }
    enum Group:String,CaseIterable {
        case join="接镜待复核",resumable="已可续拍",paused="提交前暂停",blockedAsset="参考图待核查",blockedManual="需调整后重跑",frame="引导帧质检",video="视频质检",preflight="定格预检",repair="修复方案",cloud="云端失败",asset="资产",other="其他问题",waiting="等待上游"
        static let order:[Group]=[.join,.resumable,.paused,.blockedAsset,.blockedManual,.frame,.video,.preflight,.repair,.cloud,.asset,.other,.waiting]
    }
    let part:UUID,id:UUID,location:String,reason:String,action:String,waiting:Bool
    var assets:[UUID]=[]
    static func classify(_ reason:String,waiting:Bool)->Group {
        if waiting {return .waiting}
        if reason.hasPrefix("接镜待复核 · ") {return .join}
        if reason.hasPrefix(pausedBeforeSubmit) || reason.hasPrefix(pausedReview) || reason==SavedBoardReview.assignedPending {return .paused}
        if reason.hasPrefix("上游已通过，待续拍") || reason.hasPrefix(guideReady) {return .resumable}
        if reason.hasPrefix("暂缓质检 · 引导图修复 · ") || reason.hasPrefix(interruptedGuide) {return .frame}
        if reason.contains("需先核查参考图资产") {return .blockedAsset}
        if reason.contains("已暂停自动重绘") || reason.contains("停止重做") || reason.contains("建议按动作分段拆镜") {return .blockedManual}
        if reason.hasPrefix("标准图待处理") || reason.hasPrefix("等待对照图") || reason.contains("等待参考图修复") {return .asset}
        if reason.contains("定格预检") {return .preflight}
        if reason.contains("云端明确返回了失败") || reason.contains("显存不足") {return .cloud}
        if reason.contains("修复方案格式无效") || reason.contains("修复预检") {return .repair}
        if reason.contains("与上一镜尾帧无法衔接") {return .frame}
        if reason.contains("帧未通过") || reason.contains("帧已达质检重做上限") || reason.contains("帧同类问题") || reason.contains("引导图修复") {return .frame}
        if reason.contains("质检") {return .video}
        return .other
    }
    var group:Group {Self.classify(reason,waiting:waiting)}
    static func groupHint(_ group:Group)->String {
        switch group {
        case .blockedAsset:return "先核对下方参考图。图片有误可重绘或重新绑定，确认无误后复核并锁定，再试修本镜。也可定位到资产制作页。"
        case .blockedManual:return "自动重绘已暂停：在「03 分镜与拍摄」修改首帧描述、参考图或站位，必要时按动作拆镜后再续跑。"
        case .frame:return "先用参考图、站位或动作分段解决，再重新绘制；不要原地重复重做。"
        case .video:return "核对候选片、分镜动作和接续；可拆镜或改选片，不重复抽卡。"
        case .preflight:return "修改分镜文字的动作、帧号或参考图后重新预检，此项未提交绘图。"
        case .repair:return "先看修复预检或格式提示，调整后手动“按意见重做”一次。"
        case .cloud:return "到任务中心核对云端明确失败原因（节点或显存），确认后再重做。"
        case .asset:return "在资产制作复核对应标准图，通过后上游镜头才会续拍。"
        case .paused:return "视频尚未提交。定位后核对最新分镜、参考图和上一镜，再回任务中心试修。"
        case .join:return "只复核当前选片与相邻镜头，保留片源。通过后可合成，无需重新拍摄。"
        case .resumable:return "上游已通过，选「试修此镜」可接着拍。提交前仍会核对当前接镜。"
        case .waiting:return "等待上游镜头通过后再续拍，无需单独重绘。"
        case .other:return "在分镜与拍摄核对原因和候选片。"
        }
    }
    struct Grouped:Identifiable {
        let group:Group,rows:[ShotConcern]
        var id:String {group.rawValue}
    }
    static func grouped(_ rows:[ShotConcern])->[Grouped] {
        let byGroup=Dictionary(grouping:rows,by:\.group)
        return Group.order.compactMap{group in
            byGroup[group].map{Grouped(group:group,rows:$0)}
        }
    }
    static func collect(_ book:Drama,ids:Set<UUID>?=nil)->[Self] {
        var roots=[Self](),waiting=[Self]()
        for (e,chapter) in book.parts.enumerated(){
            for (i,r) in chapter.shots.enumerated() where r.included {
                if let ids,!ids.contains(r.id) {continue}
                // A reviewed picture can outlive its cut. Never queue it as a new render.
                if r.job==nil,r.accepted,book.joinChanged(e,i) {
                    let source=book.previousIndex(e,i).map{"第 \($0.0+1) 集第 \($0.1+1) 镜 → "} ?? ""
                    let location="第 \(e+1) 集第 \(i+1) 镜"
                    roots.append(Self(part:chapter.id,id:r.id,location:location+" · "+r.scene,
                        reason:"接镜待复核 · "+source+location+" 的选片、剪点或接续条件已变化，原复核记录不再适用。",
                        action:Self.groupHint(.join),waiting:false))
                    continue
                }
                // The saved message is a snapshot. Only release a waiting shot against
                // the exact predecessor, after its chosen take and join are verified.
                var ready=false
                if r.job==nil,r.status.hasPrefix("等待接镜"),let (n,j)=book.previousIndex(e,i),
                   r.status.hasPrefix("等待接镜 · 第 \(n+1) 集第 \(j+1) 镜通过后续拍") {
                    ready=book.pictureConfirmed(n,j)
                        && book.waitingForShot(e,i,held:[])==nil
                }
                let assigned=SavedBoardReview.pendingAssignedFrame(r)
                let status=r.job==nil ? resumeStatus(r.status):r.status
                let why=ready ? "上游已通过，待续拍 · "+r.scene:(assigned ? SavedBoardReview.assignedPending:status)
                let depends=why.hasPrefix("等待接镜") || why.hasPrefix("等待对照图")
                let asset=why.hasPrefix("标准图待处理") || why.hasPrefix("等待对照图")
                let paused=r.job==nil && (why==pausedBeforeSubmit || why==pausedReview)
                let heldStatus=assigned || why.hasPrefix(guideReady) || why.hasPrefix(interruptedGuide) || why.hasPrefix("暂缓质检") || why.hasPrefix("暂缓处理")
                if ids==nil {guard !r.accepted,(r.job==nil ? (ready || paused || depends || asset || heldStatus || r.media?.inspection?.approved==false):heldStatus) else{continue}}
                let report=r.media?.inspection
                var detail=[why]
                var action="请在分镜与拍摄核对候选片和提示词。"
                if why.hasPrefix(guideReady) {action="本次只复核了引导帧。点「生成或续跑」可继续拍摄，提交前仍会核对原片和参考图。"}
                else if ready {action=Self.groupHint(.resumable)}
                else if assigned {action=SavedBoardReview.assignedAdvice}
                else if paused {
                    action=why==pausedReview ? "点击「生成或续跑」继续核验，已有回执先核对。":Self.groupHint(.paused)
                    if let last=r.takes.last?.inspection,last.verdict=="fail",!last.reason.clean.isEmpty {
                        detail.append("上次候选片未通过 · "+last.reason)
                    }
                }
                else if depends {action=book.waitingFallback(e,i) ? "上游通过后自动续拍；若上游暂缓，本镜会改为参考图独立开拍。" : "先处理上游，复核通过后续跑本镜。"}
                else if asset {action="在资产制作复核对应标准图，通过后再续跑。"}
                else if why.contains("需先核查参考图资产"){action=Self.groupHint(.blockedAsset)}
                else if why.contains("已暂停自动重绘") || why.contains("停止重做"){action="自动重绘已暂停：在「03 分镜与拍摄」修改首帧描述、参考图或站位，必要时按动作拆镜后再续跑。"}
                else if SavedBoardReview.candidate(r) {action="质检未收到有效回复。点「试修此镜」，如显示「续检」可从已保存首帧继续，否则请核对原任务回执。"}
                else if r.job != nil {action="先核对原任务回执与下载状态，避免重复提交。"}
                else if let tip=Self.guideAdvice(why,prior:book.previousIndex(e,i).map{String($0.0+1)+"-"+String($0.1+1)}) {
                    action=tip
                }
                else if why.contains("屏幕合成失败") {
                    action="核对上镜选片后点「试修此镜」。系统先找回原底片，在本机跟踪屏幕、合成回放并重新质检。"
                }
                else if why.contains("暂缓处理"){action="本批其余可执行镜头已先跑完：核对本镜原因后修复或续跑，不要重复提交。"}
                else if why.contains("与上一镜尾帧无法衔接") {
                    action=MotionGoal.canReframe(r,reason:why) && book.qwen != nil ?
                        "点击「试修此镜」，参考上一镜尾帧重新构图并复核接点。上一镜已选版本不变。":
                        "核对上一镜尾帧与本镜开场的取景、人物位置和道具。手动指定的接点请先核对参考帧。"
                }
                else if why.contains("中间帧未通过"){action="核对中间帧的动作时刻、站位和道具归属，再修复本镜。"}
                else if why.contains("首帧未通过"){action="先核对首帧的参考图和站位，再修复首帧。"}
                else if let conflict=r.liveDisplayConflict {action=conflict}
                else if let report,!report.approved {
                    if !report.reason.clean.isEmpty && !why.contains(report.reason){detail.append("候选片质检 · "+report.reason)}
                    if let cause=report.rootCause,!cause.clean.isEmpty {detail.append("原因 · "+cause)}
                    if let advice=report.stagingAdvice {action=advice}
                    else if !report.correction.clean.isEmpty {action="建议修改 · "+report.correction}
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
        let qc:Set<Group>=[.resumable,.blockedManual,.frame,.video,.preflight,.repair]
        let needed=rows.contains{qc.contains($0.group)}
        let ids=Set(rows.filter{$0.group != .join}.map(\.id))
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
    func repairPendingConcerns(_ s:Studio,allowed:Set<UUID>?=nil) async throws -> String {
        // 调用方经 Studio.perform 进入时 busy 已置为 true，这里只检查停止/暂停，不能再用 busy 自拦。
        guard !stop,!s.pause else{throw Issue("已暂停或停止，请先恢复后再使用一键修复。")}
        func scope()->[ShotConcern] {ShotConcern.collect(book).filter{allowed?.contains($0.id) != false}}
        let initial=scope()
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
        // Freeze the review-only subset. A negative review must not expand this request into a retake.
        let joins=Set(initial.filter{$0.group == .join}.map(\.id))
        let nextPlan=ShotConcern.repairPlan(scope().filter{!joins.contains($0.id)},book)
        let next=nextPlan.shots
        for e in book.parts.indices {
            for i in book.parts[e].shots.indices where joins.contains(book.parts[e].shots[i].id) {
                guard !stop,!s.pause else{throw CancellationError()}
                let r=book.parts[e].shots[i]
                guard r.included,r.job==nil,r.accepted,book.joinChanged(e,i) else{continue}
                let position="第 \(e+1) 集第 \(i+1) 镜"
                message=position+" · 仅复核接镜"
                let report=try await check(s,e,i)
                lines.append(position+(report.approved ? " 接镜已通过":" 接镜需调整，保留选片"))
            }
        }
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
        let remaining=scope()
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
    @State private var scope=Set<UUID>()
    @State private var assets=Set<UUID>()
    @State private var error=""
    private var active:Bool {!rows.isEmpty}
    private var assetCount:Int {Set(rows.flatMap(\.assets)).count}
    private var qcCount:Int {ShotConcern.repairPlan(rows,d.book).needsInspect ? rows.filter{!$0.waiting}.count:0}
    var body:some View {
        Button((d.queueing(s) ? "排队 · ":"")+(label ?? "一键修复并续拍 · \(rows.count) 项")){
            scope=Set(rows.map(\.id));assets=Set(rows.flatMap(\.assets));confirm=true
        }
            .alert("未加入队列",isPresented:Binding(get:{!error.isEmpty},set:{if !$0{error=""}})){Button("知道了"){}}message:{Text(error)}
            .controlSize(.small).disabled(!active)
            .help("集中处理问题待处理：先自动复核并修复点名参考图，再按当前质检与修复上限续拍所有待处理镜头；同场连续性与自动接尾帧的等待镜头，上游暂缓时会改为参考图独立开拍，人工尾帧、硬接、屏幕回放与修复锚点仍需先处理上游。可能启动优云并计费。")
            .alert("集中修复这 \(rows.count) 项待处理问题？",isPresented:$confirm){
                Button("取消",role:.cancel){}
                Button("开始修复"){
                    do {try d.productionLine.submit(.repair(scope,assets),d,s)}
                    catch {self.error=error.localizedDescription}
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
    @State private var selection=[ArtItem]()
    @State private var issue=""
    private var active:Bool {enabled && !ids.isEmpty}
    var body:some View {
        Button((d.queueing(s) ? "排队 · ":"")+(label ?? "一键复核并锁定 · \(ids.count) 项")){
            selection=ShotConcern.lockableAssets(ids,d.book,jobs:s.jobs)
                .filter{!d.productionLine.contains($0.id)}
            if selection.isEmpty {issue="已在队列中，或当前没有可复核资产。"}else{confirm=true}
        }
            .alert("未加入队列",isPresented:Binding(get:{!issue.isEmpty},set:{if !$0{issue=""}})){Button("知道了"){}}message:{Text(issue)}
            .controlSize(.small).disabled(!active)
            .help("逐项复核点名参考图，通过后锁定；未通过会把质检原因写入提示词自动重绘并复核一次")
            .alert("复核并自动修复点名资产？",isPresented:$confirm){
                Button("取消",role:.cancel){}
                Button("开始复核"){
                    do {
                        let orders=selection.map{ProductionOrder(d.book,.work(.review($0)))}
                        try d.productionLine.enqueue(orders,d,s)
                    }catch {issue=error.localizedDescription}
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
    // Only use the task snapshot for display. Actions re-read receipts before changing jobs.
    private var unsubmitted:Bool {item.unsubmittedStandardJob(s.jobs) != nil}
    private var title:String {unsubmitted ? "标准图任务尚未提交":"标准图任务待核对"}
    private var detail:String {
        let why=unsubmitted ? "该任务未取得云端回执，未提交生成，提示词暂时锁定。解除后可修改提示词并重新生成。":"该任务可能已有云端回执或结果，提示词暂时锁定。请先到任务中心核对，避免重复扣费。"
        guard let id=item.pendingImage,let task=s.jobs.first(where:{$0.id==id}) else{return why}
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
            LazyVGrid(columns:[GridItem(.adaptive(minimum:114,maximum:156),alignment:.leading)],alignment:.leading,spacing:6) {
                if a.locked {
                    Button("解锁"){unlock(a)}.controlSize(.small).disabled(!active)
                        .help("解锁后才能重绘或重新绑定")
                }else{
                    if a.kind != "声线" {
                        Button("修改提示词"){editPrompt(a)}.controlSize(.small).disabled(!active)
                            .help("打开该资产的设定与绘图提示词；未提交的残留任务会先解除占用")
                        if a.pendingImage != nil && a.unsubmittedStandardJob(s.jobs) != nil {
                            Button("解除未提交任务"){discard(a)}.controlSize(.small).disabled(!active)
                                .help("该任务没有云端回执，解除后可修改提示词或重新生成")
                        }
                        if d.queueing(s) {
                            InlineOrder(d:d,s:s,line:d.productionLine,orders:[ProductionOrder(d.book,.image(a))],
                                        label:a.image==nil ? "排队生成":"排队重绘").controlSize(.small)
                        }else{
                            Button(d.book.regenerationLabel(a,jobs:s.jobs)){confirm=true}.controlSize(.small).disabled(!active)
                                .help("生成或重绘该资产的标准图，可能启动优云并计费；未提交任务会重新生成")
                        }
                        Button("重新绑定…"){rebind(a)}.controlSize(.small).disabled(!active)
                            .help("从本机选择图片并做绑定前质检")
                    }
                    if a.image != nil && a.kind != "声线" {
                        BulkAssetReviewButton(d:d,s:s,ids:[a.id],label:"复核并锁定",enabled:enabled)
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
        d.locateAsset=nil;d.openPromptAsset=a.id
        s.tab=5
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
    let canLocate:Bool
    let locateShot:()->Void
    let locateAsset:(UUID)->Void
    private var book:Drama {d.book}
    var body:some View {
        VStack(alignment:.leading,spacing:9){
            HStack(alignment:.firstTextBaseline){
                Text(row.location).font(.headline)
                Spacer()
                Button("定位分镜",action:locateShot).disabled(!canLocate)
                    .help("定位到本镜；拍摄期间可查看原因，批次结束或暂停后可定位")
            }
            Text(row.reason).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            if !row.assets.isEmpty {
                HStack(alignment:.firstTextBaseline,spacing:8){
                    Text("需核对的参考图").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength:8)
                    let pending=ShotConcern.lockableAssets(row.assets,book,jobs:s.jobs)
                    if !pending.isEmpty {
                        BulkAssetReviewButton(d:d,s:s,ids:pending.map(\.id),enabled:canLocate)
                    }
                }
                VStack(alignment:.leading,spacing:14){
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

// Advice only. No score, automatic selection, additional model call or change to queue order.
enum TrialRoute:String {
    case checkTiming="先排对白 · 有台词超过每秒 5.5 个汉字，建议用绑定音色核对时长，再安排停顿或拆镜。"
    case fixOpening="先修首帧 · 按首帧退回原因核对人物、道具与位置，合格后再试。"
    case prepareEnd="先补尾帧 · 原首帧可用，核对收势、手臂接触和视线后再试首尾帧。"
    case paired="优先验证 · 已有首尾帧，重点复核两帧之间接触是否中断。"
    case multiple="先拆分问题 · 逐项核对人物、道具及动作，避免原样重拍。"

    static func suggest(prompt:String,evidence:String,issues:[VisualIssue],opening:Bool,ending:Bool,lines:[H3Line],unchanged:Bool)->Self? {
        if lines.contains(where:{ line in
            let n=line.text.unicodeScalars.filter{(0x4e00...0x9fff).contains($0.value)}.count
            return n>=8 && line.end>line.start && Double(n)*24>5.5*Double(line.end-line.start)
        }) {return .checkTiming}
        if !opening && ["首帧未通过","首帧质检未通过","首帧不合格"].contains(where:evidence.contains) {return .fixOpening}
        if opening,H3Writing.holdsEmbrace(prompt),
           issues.contains(.action),issues.allSatisfy({$0 == .action || $0 == .continuity}),
           ["拥抱中断","未环抱","未保持拥抱","未持续相拥","分开站立"].contains(where:evidence.contains) {
            if !ending {return .prepareEnd}
            return unchanged ? nil:.paired
        }
        return issues.count>=2 ? .multiple:nil
    }
}

// Snapshot the exact shots before confirmation. A later edit invalidates the order.
struct TrialSelection:Identifiable {
    let id=UUID()
    struct Row:Identifiable {
        let order:ProductionOrder
        let position:String,reason:String
        let count:Int
        let unavailable:String?
        let unchangedFailure:Bool
        var route:TrialRoute?
        var id:UUID {order.key}
        var inspection:Inspection? {
            guard case .video(let v)=order.target,let report=v.shot.media?.inspection,report.verdict=="fail" else{return nil}
            return report
        }
        var guidance:String {
            if case .video(let v)=order.target,SavedBoardReview.pendingAssignedFrame(v.shot) {return SavedBoardReview.assignedAdvice}
            if case .video(let v)=order.target,let note=v.shot.liveDisplayConflict {return note}
            if case .video(let v)=order.target,v.resume != nil {return "原任务只生成了候选首帧。先续检已保存的图，通过后最多拍一版，无需重新绘图。"}
            guard let report=inspection else{return ""}
            if let advice=report.stagingAdvice {return advice}
            let issues=report.defects
            var steps=[String]()
            if issues.contains(.identity) {steps.append("核对本镜人物和服装参考，避免把旧造型带入接镜。")}
            if issues.contains(.cast) {steps.append("先核对最宽景别的人数和背景，在本镜排除项注明多余人物。")}
            if issues.contains(.prop) && issues.contains(.action) && !issues.contains(.cast) {
                steps.append("先用关键帧核对动作方向、道具两端和实际接触面，再检查收势。")
            }else if issues.contains(.prop) {steps.append("核对道具件数、持有人和原位置，防止切换景别时多出一件。")}
            let evidence=report.reason+(report.strictReason ?? "")
            if issues.contains(.action) && ["口型","张口","开口","闭唇"].contains(where:evidence.contains) {
                steps.append("到精剪核对本镜口型，对照计划开口和原声变化，先看能否逐句对齐。")
            }
            return steps.joined()
        }
    }
    var rows=[Row]()
    init(_ book:Drama,_ concerns:[ShotConcern]) {
        let requested=ShotConcern.repairPlan(concerns,book).shots
        let counts=ShotGraph.waitingCounts(book,rows:requested)
        let causes=Dictionary(uniqueKeysWithValues:concerns.filter{!$0.waiting}.map{($0.id,$0)})
        for (e,i) in ShotGraph.order(book,rows:requested).ordered {
            let shot=book.parts[e].shots[i]
            guard let issue=causes[shot.id] else{continue}
            let resume=SavedBoardReview.read(book,e,i)
            let capture=SingleCapture(book,e,i,resume:resume)
            var disabled:String?
            if shot.job != nil && resume==nil {disabled="先核对原任务或补检下载结果"}
            else if shot.repairStart != nil || (shot.qcRepair != nil && resume==nil) {disabled="已有修复计划，请先续做原任务"}
            else if shot.accepted {disabled="已验收"}
            else if let (p,j)=book.waitingForShot(e,i,held:[]) {disabled="先核对第 \(p+1) 集第 \(j+1) 镜"}
            else if SavedBoardReview.pendingAssignedFrame(shot),let frame=shot.firstFrame,
                    !frame.isFileURL || (try? GuideRecipe.pixels(frame))==nil {disabled="指定首帧已失效，请重新绑定后再检查"}
            let reason=(issue.reason.contains("重做上限") || issue.reason.contains("拆镜修复需")) ? shot.repairAudit?.last(where:{!$0.passed})?.reason ?? issue.reason:issue.reason
            let unchanged=shot.status.contains("单版试修未通过") && shot.media?.inspection?.verdict=="fail" && book.fresh(e,i)
            rows.append(Row(order:ProductionOrder(book,.video(capture)),position:"第 \(e+1) 集第 \(i+1) 镜",reason:reason,count:counts[shot.id] ?? 0,unavailable:disabled,unchangedFailure:unchanged))
            if disabled==nil,resume==nil,shot.liveDisplayConflict==nil,!SavedBoardReview.pendingAssignedFrame(shot) {
                let report=rows.last?.inspection
                func available(_ url:URL?)->Bool {
                    guard let url,url.isFileURL else{return false}
                    return FileManager.default.isReadableFile(atPath:url.path)
                }
                let route=TrialRoute.suggest(prompt:shot.prompt,evidence:reason+"\n"+(report?.reason ?? ""),
                    issues:report?.defects ?? [],opening:available(shot.firstFrame),ending:available(shot.lastFrame),
                    lines:book.h3Lines(shot),unchanged:unchanged)
                rows[rows.count-1].route=route
            }
        }
    }
}
struct TrialSheet:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let plan:TrialSelection
    @State private var chosen=Set<UUID>()
    private var repeating:Bool {plan.rows.contains{$0.unchangedFailure && chosen.contains($0.id)}}
    @State private var error=""
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text("试修一版").font(.title2.bold())
            Text("只拍勾选的镜头，每镜最多提交一次视频。保留原片，不自动重拍或续拍后续镜头。精准修复可按重试设置对必需引导帧各纠偏一次，仍需质检通过。会调用模型并可能启动优云计费。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            ScrollView {
                VStack(spacing:8){
                    ForEach(plan.rows){ row in
                        VStack(alignment:.leading,spacing:6){
                            HStack {
                                Toggle(row.position,isOn:Binding(get:{chosen.contains(row.id)},set:{on in
                                    if on {chosen.insert(row.id)} else {chosen.remove(row.id)}
                                })).toggleStyle(.checkbox).disabled(row.unavailable != nil || d.productionLine.contains(row.id))
                                if d.productionLine.contains(row.id) {Text("已在队列").foregroundStyle(iris)}
                                Spacer()
                                if row.count>0 {Text("后续 \(row.count) 镜等待").foregroundStyle(iris)}
                            }.font(.headline)
                            if let why=row.unavailable {Text(why).foregroundStyle(.orange)}
                            if let route=row.route {
                                Label(route.rawValue,systemImage:"scope").font(.callout.bold())
                                    .foregroundStyle(route == .paired ? Color.mint:Color.orange)
                                    .fixedSize(horizontal:false,vertical:true)
                            }
                            if case .video(let capture)=row.order.target,let retry=capture.retry {
                                Label(retry.notice,systemImage:"film.stack").font(.callout.bold()).foregroundStyle(iris).fixedSize(horizontal:false,vertical:true)
                            }
                            if row.unchangedFailure {
                                Label("上次试修未通过，分镜设置未变。直接再拍可能重复失败。",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                            }
                            if !row.guidance.isEmpty {Text(row.guidance).font(.callout).foregroundStyle(iris)}
                            DisclosureGroup {
                                VStack(alignment:.leading,spacing:8) {
                                    Text(row.reason)
                                    if let remedy=row.inspection?.remedy {
                                        Text("以下为质检建议，尚未应用").font(.caption.bold()).foregroundStyle(.secondary)
                                        if !remedy.still.isEmpty {Text("起始画面 · "+remedy.still)}
                                        if !remedy.motion.isEmpty {Text("动作与收势 · "+remedy.motion)}
                                    }
                                }.font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            } label:{Text(row.reason).lineLimit(2).font(.callout)}
                        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(soft,in:RoundedRectangle(cornerRadius:10))
                    }
                }
            }
            if !error.isEmpty {Text(error).foregroundStyle(.orange)}
            HStack {
                Text("已选 \(chosen.count) 镜 · 最多 \(chosen.count) 版视频").foregroundStyle(.secondary)
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button(repeating ? "含未改镜头，确认再拍":d.queueing(s) ? "确认排队试修":"确认试修所选镜头"){
                    do {
                        let batch=plan.rows.filter{chosen.contains($0.id) && $0.unavailable==nil}.map(\.order)
                        guard !batch.isEmpty,batch.count==chosen.count else{throw Issue("请重新选择试修范围。")}
                        try d.productionLine.enqueue(batch,d,s,oneVersion:true)
                        dismiss()
                    }catch {self.error=error.localizedDescription}
                }.buttonStyle(.borderedProminent).disabled(chosen.isEmpty)
            }
        }.padding(20).frame(width:min(810,(NSScreen.main?.visibleFrame.width ?? 1000)-80),height:min(710,(NSScreen.main?.visibleFrame.height ?? 840)-100))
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
