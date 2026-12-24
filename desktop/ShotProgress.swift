import Foundation
import SwiftUI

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
    let part:UUID,id:UUID,location:String,reason:String,action:String,waiting:Bool
    static func collect(_ book:Drama,ids:Set<UUID>?=nil)->[Self] {
        var roots=[Self](),waiting=[Self]()
        for (e,chapter) in book.parts.enumerated(){
            for (i,r) in chapter.shots.enumerated() where r.included {
                let why=r.status
                let depends=why.hasPrefix("等待接镜") || why.hasPrefix("等待对照图")
                let asset=why.hasPrefix("标准图待处理") || why.hasPrefix("等待对照图")
                if let ids {guard ids.contains(r.id) else{continue}}
                else {guard r.job==nil,!r.accepted,(depends || asset || why.hasPrefix("暂缓质检") || r.media?.inspection?.approved==false) else{continue}}
                let report=r.media?.inspection
                var detail=[why]
                var action="请在分镜与拍摄核对候选片和提示词。"
                if depends {action="先处理上游，复核通过后续跑本镜。"}
                else if asset {action="在资产制作复核对应标准图，通过后再续跑。"}
                else if r.job != nil {action="先核对原任务回执与下载状态，避免重复提交。"}
                else if why.contains("中间帧未通过"){action="核对中间帧的动作时刻、站位和道具归属，再修复本镜。"}
                else if why.contains("首帧未通过"){action="先核对首帧的参考图和站位，再修复首帧。"}
                else if let report,!report.approved {
                    if !report.reason.clean.isEmpty && !why.contains(report.reason){detail.append("候选片质检 · "+report.reason)}
                    if let cause=report.rootCause,!cause.clean.isEmpty {detail.append("原因 · "+cause)}
                    if !report.correction.clean.isEmpty {action="建议修改 · "+report.correction}
                }
                let row=Self(part:chapter.id,id:r.id,location:"第 \(e+1) 集第 \(i+1) 镜 · "+r.scene,reason:detail.filter{!$0.isEmpty}.joined(separator:"\n"),action:action,waiting:depends)
                if depends {waiting.append(row)}else{roots.append(row)}
            }
        }
        return roots+waiting
    }
    static func summary(_ rows:[Self])->String {
        let wait=rows.filter(\.waiting).count
        return "\(rows.count) 镜需检查 · 直接问题 \(rows.count-wait) · 等待前置 \(wait)"
    }
}

struct ShotConcernButton:View {
    @ObservedObject var director:Director
    @ObservedObject var studio:Studio
    let rows:[ShotConcern]
    @State private var open=false
    var body:some View {
        Button{open=true}label:{
            Label(ShotConcern.summary(rows)+" · 查看原因",systemImage:"exclamationmark.triangle.fill")
        }.foregroundStyle(.orange)
        .sheet(isPresented:$open){
            VStack(alignment:.leading,spacing:14){
                HStack{
                    Text(ShotConcern.summary(rows)).font(.title2.bold())
                    Spacer()
                    Button("关闭"){open=false}.keyboardShortcut(.cancelAction)
                }
                Text("先处理直接问题。等待接镜的片段无需单独重绘。").foregroundStyle(.secondary)
                ScrollView{
                    LazyVStack(alignment:.leading,spacing:12){
                        ForEach(rows){row in
                            VStack(alignment:.leading,spacing:9){
                                HStack{
                                    Text(row.location).font(.headline)
                                    Spacer()
                                    Button("定位分镜"){
                                        guard let e=director.book.parts.firstIndex(where:{$0.id==row.part}),
                                              let i=director.book.parts[e].shots.firstIndex(where:{$0.id==row.id}) else{return}
                                        director.episode=e;director.focus=i;director.step=2;director.locateAsset=nil
                                        open=false;studio.tab=5
                                    }.disabled(studio.directing || director.automated)
                                    .help("拍摄期间可查看原因，批次结束或暂停后可定位")
                                }
                                Text(row.reason).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                                Text(row.action).foregroundStyle(iris).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(surface,in:RoundedRectangle(cornerRadius:12))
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
