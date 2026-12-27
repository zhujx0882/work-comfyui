import SwiftUI
import AVFoundation

// A session is the accounting unit, not a day and not an A/B pair. Side B
// can be completed after a restart. Never attribute an older A to that boot.
struct LabReport:Codable,Identifiable {
    struct Sample:Codable {
        let side:String,job:UUID,url:URL?
        var missing:Bool {url==nil}
        var metric:String?
        var stillSegments:Int?
        var measurementVersion:Int?
    }
    let id:UUID,start:Date,end:Date,extra:Double,rate:Double?
    let origin:String,exit:String,note:String,workflow:String
    let pairID:String,ruleID:String,scene:String,goal:String,action:String,seed:Int,held:Bool
    let hypothesis:String,metric:String
    var samples:[Sample]
    var otherA:URL?
    var score:Int?,severe=false,reason="",reviewer:String?,reviewTime:Date?
    var inspectionNote:String?
    var passedA:Bool?,passedB:Bool?
    var style:String {Looks.presets.first{!$0.1.isEmpty && goal.hasSuffix($0.1)}?.0 ?? "画风待核对"}
    var decodingIssue:Bool {samples.contains{$0.metric?.contains("异常")==true}}
    var technical:String {
        if decodingIssue {return "本地抽检未完成，请先检查对应样片。"}
        let a=samples.first{$0.side=="A"}?.stillSegments
        let b=samples.first{$0.side=="B"}?.stillSegments
        if let a,let b {
            let diff=b-a
            let text=diff==0 ? "两组相同":(diff>0 ? "B 多了 ":"B 少了 ")+String(abs(diff))+" 段"
            return "本地抽检 · 8 个抽帧间隔中画面变化较小的间隔，A 有 "+String(a)+" 段，B 有 "+String(b)+" 段，"+text+"。局部小动作可能漏检，需结合目标动作判断。"
        }
        if paired && samples.allSatisfy({$0.metric?.contains("黑或纯白")==true}) {
            return "两张图均可解码。请对照手部、面部与轮廓，检查是否有多余肢体或重影。"
        }
        if samples.contains(where:{$0.stillSegments==8}) {return "相邻抽帧变化均较小，请重点核对动作是否完成。"}
        return ""
    }
    var createdCount:Int {samples.filter{!$0.missing}.count}
    var a:URL? {samples.first{$0.side=="A"}?.url ?? otherA}
    var b:URL? {samples.first{$0.side=="B"}?.url}
    var paired:Bool {a != nil && b != nil && a != b}
    var outcome:String {
        if decodingIssue || samples.contains(where:\.missing) {return "样片待核对"}
        if samples.isEmpty {return "未产出样片"}
        guard paired else{return a==nil ? "缺少基线 A":"仅完成 A · 待补 B"}
        if severe {return "出现硬伤 · 停用候选"}
        switch score {
        case 1:return "B 改善"
        case -1:return "B 退步"
        case 0:return passedA.map{$0 ? "两侧均通过":"两侧均未通过"} ?? "两侧结果相同"
        default:return reason.isEmpty ? "对照已齐 · 待盲评":"证据不足"
        }
    }
    var next:String {
        if decodingIssue || samples.contains(where:\.missing) {return "请核对本次任务号、样片与下载记录，避免重复提交。"}
        if samples.isEmpty {
            if otherA != nil {return "基线 A 已有记录，本轮未产出 B。保留 A，待核对后再继续。"}
            return "本次无有效样本，未产生可推广结论。检查结束原因后再试。"
        }
        if !paired {return a==nil ? "先找回同种子基线 A。":"下次补齐同种子 B，暂不判断效果。"}
        if severe {return "停止使用该策略，优先排查 B 新增的质量缺陷。"}
        switch score {
        case 1:return "本组支持改进。仍需跨场景、保留组与整体统计验证。"
        case -1:return "本组出现退步，核对对照差异，不能据此升级。"
        case 0:return "本组未观察到通过率改善，不作为升级胜场。"
        default:return "需要对 A、B 分别做视觉质检。文件有效不代表拍摄质量改善。"
        }
    }
    var timing:String {
        let amount=rate.map{String(format:"约 ¥%.2f",$0*extra/3600)} ?? "单价未知"
        return "本轮 "+Self.duration(end.timeIntervalSince(start))+" · 额外开机 "+Self.duration(extra)+" · "+amount
    }
    static func duration(_ seconds:Double)->String {
        let t=Int(max(0,seconds))
        return "\(t/60) 分 \(t%60) 秒"
    }
    static func safeReason(_ error:Error)->String {
        error is Issue ? String(error.localizedDescription.prefix(180)):"连接、样片或数据异常，待核对"
    }
    var title:String {start.formatted(date:.abbreviated,time:.standard)+" · "+style+" · "+scene}
    var markdown:String {
        var text=["# 实验报告 · "+title,"**实验成果　"+outcome+"**","本轮产出 "+String(createdCount)+" 份样片。",
                  origin+" · "+exit+" · "+timing,"结束于 "+end.formatted(date:.abbreviated,time:.standard),note,
                  "## 实验设计",workflow+" · 种子 "+String(seed)+(held ? " · 保留组":" · 探索组"),hypothesis,
                  "A 基线　"+goal,"B 单项变化　"+action,metric,"## 样片与证据"]
        if let otherA {text.append(Self.link("查看之前的 A",otherA)+" · 不计入本轮产出。")}
        for s in samples {
            let side=s.url.map{Self.link("查看 "+s.side,$0)} ?? s.side
            text.append(side+" · "+(s.metric ?? (s.missing ? "回执待核验":"已归档"))+" · 任务 "+s.job.uuidString)
        }
        text.append(technical)
        if let reviewer {text.append("评审模型 "+reviewer+" · "+(reviewTime?.formatted() ?? ""))}
        text += [reason,inspectionNote ?? "","## 后续处理",next,"实验编号 "+id.uuidString]
        return text.filter{!$0.isEmpty}.joined(separator:"\n\n")+"\n"
    }

    static func link(_ label:String,_ url:URL)->String {
        let text=label.replacingOccurrences(of:"|",with:"·").replacingOccurrences(of:"\n",with:" ")
        return "["+text+"](<"+url.absoluteString+">)"
    }
    static var index:URL {directory.appendingPathComponent("实验成果总览.md")}
    static func overview(_ reports:[Self])->String {
        let ordered=reports.sorted{$0.end>$1.end}
        let pairs=ordered.filter{$0.paired && !$0.decodingIssue}
        let scored=pairs.filter{$0.score != nil}
        let count=ordered.reduce(0){$0+$1.createdCount}
        var rows=["# 拍摄经验库 · 实验成果总览","",
            "已结束 \(ordered.count) 次，产出 \(count) 份样片。完整对照 \(pairs.count) 组，已评 \(scored.count) 组。",
            "改善 \(scored.filter{$0.score==1}.count) 组，持平 \(scored.filter{$0.score==0}.count) 组，退步 \(scored.filter{$0.score == -1}.count) 组。未评组不参与统计。","",
            "点击实验名称查看报告，点击 A 或 B 查看原始样片。时长只计实验额外开机时间，估费按当次记录的单价计算。","",
            "| 实验报告 | 本轮产出 | 对照样片 | 实验成果 | 额外用时 | 估费 | 结束状态 |",
            "| --- | ---: | --- | --- | ---: | ---: | --- |"]
        for item in ordered {
            let a=item.a.map{link(item.otherA==nil ? "A":"已有 A",$0)} ?? ""
            let b=item.b.map{link("B",$0)} ?? ""
            let cost=item.rate.map{String(format:"¥%.2f",$0*item.extra/3600)} ?? "待核对"
            let cells=[link(item.title,item.file),String(item.createdCount),a+" "+b,item.outcome,duration(item.extra),cost,item.exit]
            rows.append("| "+cells.joined(separator:" | ")+" |")
        }
        return rows.joined(separator:"\n")+"\n"
    }
    static func record(_ db:EvoDB,_ run:EvoSession)throws {
        guard let end=run.end,try db.list("labReport",Self.self,run.id.uuidString).isEmpty else{return}
        let pair=try db.list("pair",EvoPair.self,run.pair).first
        let ruleID=pair?.rule ?? ""
        let rule=try db.list("candidate",EvoRule.self,ruleID).first
        let brief=try? db.list("state",ResearchBrief.self,"study:"+ruleID).first
        let video=rule?.stage == .movie
        let title=pair.map{row in
            let translated=["standing upright holding a closed umbrella":"站立持伞","standing with one palm open":"站立摊掌","turning slightly while standing":"站立侧转"]
            return row.story+" · "+(translated[row.scene] ?? row.scene)
        } ?? "原对照缺失"
        var files=[Sample]()
        func add(_ side:String,_ job:UUID) {
            let candidate=side=="A" ? pair?.a:pair?.b
            let verified=candidate.flatMap{u -> URL? in
                guard u.isFileURL,u.deletingLastPathComponent().lastPathComponent==job.uuidString,
                      u.resolvingSymlinksInPath().path.hasPrefix(EvoLab.folder.resolvingSymlinksInPath().path+"/"),
                      FileManager.default.fileExists(atPath:u.path) else{return nil}
                return u
            }
            files.append(Sample(side:side,job:job,url:verified))
        }
        if let first=run.firstJob {add("A",first)}
        if let job=run.job {
            if run.missingSample==true {files.append(Sample(side:run.side,job:job,url:nil))}
            else {add(run.side,job)}
        }
        let source=run.manualStart.map{$0 ? "手动研究":"夜间自动研究"} ?? "历史实验"
        let origin=source+(run.baseline != nil && run.epoch != nil ? " · 复用空闲实例":"")
        let exit=run.yielded==true ? "已让给正式任务":run.epoch==nil ? "启动未确认 · 已结束":"已确认关机"
        let extra=max(0,end.timeIntervalSince(max(run.start,run.baseline ?? run.start)))
        var report=Self(id:run.id,start:run.start,end:end,extra:extra,rate:run.rate,origin:origin,exit:exit,
            note:run.finishNote ?? "",workflow:run.workflow ?? (video ? "H3 视频实验":"角色图实验"),
            pairID:run.pair,ruleID:ruleID,scene:title,goal:pair?.goal ?? "待核对",action:rule?.action ?? "待核对",
            seed:pair?.seed ?? 0,held:pair?.held ?? false,
            hypothesis:brief?.hypothesis ?? (video ? "验证动作约束能否改善身份稳定和运动方向。":"验证单人约束能否减少重影与肢体错误。"),
            metric:brief?.metric ?? "核对同场景同种子的视觉质检结果。",samples:files)
        if run.side=="B",run.firstJob==nil,let a=pair?.a,a.isFileURL,
           a.resolvingSymlinksInPath().path.hasPrefix(EvoLab.folder.resolvingSymlinksInPath().path+"/"){report.otherA=a}
        if let pair,report.paired {report.update(pair)}
        try db.put("labReport",run.id.uuidString,report)
    }
    mutating func update(_ pair:EvoPair) {
        guard paired,pairID==pair.id,a==pair.a,b==pair.b else{return}
        score=pair.comparable ? pair.score:nil;severe=pair.severe;reason=pair.reason
    }
    // Local measurements describe the sample, never a visual win or release vote.
    static func measure(_ url:URL)async throws->(String,Int?) {
        let video=url.pathExtension=="mp4"
        try EvoLab.validate(url,video:video)
        let bytes=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        let size=String(format:"%.2f MB",Double(bytes)/1_000_000)
        if video {
            let asset=AVURLAsset(url:url),gen=AVAssetImageGenerator(asset:asset)
            gen.maximumSize=CGSize(width:320,height:180)
            gen.requestedTimeToleranceAfter = .zero;gen.requestedTimeToleranceBefore = .zero
            var last=[UInt8](),still=0,total=0
            var stamps=Set<Int>()
            for frame in [0,15,30,45,60,75,90,105,117] {
                let (img,actual)=try await gen.image(at:CMTime(value:Int64(frame),timescale:24))
                guard let s=MotionSample.sample(img,index:frame,target:frame) else{continue}
                stamps.insert(Int((actual.seconds*24).rounded()))
                if !last.isEmpty {total+=1;if s.matches(last){still+=1}}
                last=s.pixels
            }
            let seconds=String(format:"%.2f 秒",try await asset.load(.duration).seconds)
            return ("1280 × 720 · "+seconds+" · "+size+" · 有效抽帧 \(stamps.count)/9 · 相邻抽帧变化较小 \(still)/\(total) 段",total==8 && stamps.count==9 ? still:nil)
        }
        guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),
              let cg=CGImageSourceCreateImageAtIndex(src,0,nil),
              let sample=MotionSample.sample(cg,index:0,target:0) else{return ("2048 × 3072 · "+size+" · 画面明暗待复核",nil)}
        let clipped=sample.pixels.filter{$0<4 || $0>251}.count
        return ("2048 × 3072 · "+size+String(format:" · 近纯黑或纯白像素 %.1f%%",100*Double(clipped)/Double(sample.pixels.count)),nil)
    }
    static var directory:URL {Evo.root.appendingPathComponent("实验报告",isDirectory:true)}
    var file:URL {Self.directory.appendingPathComponent(id.uuidString+".md")}
    static func saveText(_ text:String,to file:URL)throws {
        let data=Data(text.utf8)
        guard (try? Data(contentsOf:file)) != data else{return}
        try data.write(to:file,options:.atomic)
    }
    func export()throws {
        try FileManager.default.createDirectory(at:Self.directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try Self.saveText(markdown,to:file)
    }
    // Repair interrupted exports without re-running an experiment or reviewer.
    static func refreshFiles(_ db:EvoDB)throws {
        let lock=try MaintenanceLock("lab-report-export.lock")
        defer{withExtendedLifetime(lock){}}
        let reports=try db.list("labReport",Self.self)
        guard !reports.isEmpty else{return}
        var failed=false
        for row in reports {do{try row.export()}catch{failed=true}}
        try saveText(overview(reports),to:index)
        if failed {throw Issue("部分报告导出失败，数据库已保留，下次巡检自动补写")}
    }
    static func backfill(_ db:EvoDB)async throws {
        let old=Set(try db.list("labReport",Self.self).map(\.id))
        for run in try db.list("session",EvoSession.self) where run.end != nil && !old.contains(run.id) {
            try db.write{try record(db,run)}
        }
        for report in try db.list("labReport",Self.self) {
            let pending=report.samples.indices.filter {
                let sample=report.samples[$0]
                return sample.metric==nil || (sample.url?.pathExtension=="mp4" && sample.measurementVersion != 2)
            }
            var metrics=[Int:(String,Int?)]()
            for i in pending {
                if let url=report.samples[i].url {metrics[i]=(try? await measure(url)) ?? ("样片缺失或解码异常，请核对",nil)}
                else{metrics[i]=("回执或文件待核对",nil)}
            }
            if !metrics.isEmpty {
                try db.write{
                    guard var latest=try db.list("labReport",Self.self,report.id.uuidString).first else{return}
                    for (i,value) in metrics where latest.samples.indices.contains(i) && latest.samples[i].job==report.samples[i].job {
                        latest.samples[i].metric=value.0
                        latest.samples[i].stillSegments=value.1
                        latest.samples[i].measurementVersion=2
                    }
                    try db.put("labReport",latest.id.uuidString,latest)
                }
            }
        }
        try refreshFiles(db)
    }
}

extension LabReport {
    @MainActor static func reviewNew(_ db:EvoDB,since:Date)async throws {
        let config=try db.config()
        guard config.enabled,config.experiment,config.reviewLabPairs==true,!EvoLab.productionWaiting else{return}
        let reports=try db.list("labReport",Self.self)
        for row in reports where row.end>=since && row.paired && !row.decodingIssue && row.score==nil && row.reviewTime==nil {
            guard let run=try db.list("session",EvoSession.self,row.id.uuidString).first,
                  run.manualStart != nil,run.yielded != true,run.manualStart==true || EvoLab.withinWindow(),
                  let pair=try db.list("pair",EvoPair.self,row.pairID).first,pair.score==nil else{continue}
            do {
                let studio=Studio()
                studio.key=Vault.get("writer")
                guard studio.selectedWriter?.kind == .vision else{throw Issue("需选择支持图片的质检模型")}
                let writer=try studio.unifiedWriter()
                try await judge(db,pair,client:writer.client,model:writer.model,automatic:true)
            }catch{
                try db.write {
                    guard var latest=try db.list("labReport",Self.self,row.id.uuidString).first,latest.reviewTime==nil else{return}
                    latest.inspectionNote="自动盲评未完成 · "+safeReason(error)+"。保留本次产出，可在报告中手动复核。"
                    try db.put("labReport",latest.id.uuidString,latest)
                }
                try? refreshFiles(db)
            }
        }
    }
    @MainActor static func judge(_ db:EvoDB,_ pair:EvoPair,client:Client,model:String,automatic:Bool=false)async throws {
        let lock=try MaintenanceLock("lab-review.lock")
        defer{withExtendedLifetime(lock){}}
        guard let a=pair.a,let b=pair.b,a != b,
              let rule=try db.list("candidate",EvoRule.self,pair.rule).first,
              let prior=try db.list("pair",EvoPair.self,pair.id).first,prior.a==a,prior.b==b,
              prior.score==pair.score,!automatic || (prior.score==nil && rule.state=="验证中") else{
            throw Issue("实验样本或评审状态已变化，请刷新")
        }
        let video=rule.stage == .movie
        try EvoLab.validate(a,video:video);try EvoLab.validate(b,video:video)
        let hashes=try [a,b].map(PictureReview.hash)
        func assess(_ url:URL)async throws->(reason:String,approved:Bool,verdict:String) {
            try Task.checkCancellation()
            if automatic {
                let settings=try db.config()
                guard settings.enabled,settings.experiment,settings.reviewLabPairs==true,!EvoLab.productionWaiting else{throw CancellationError()}
            }
            if video {
                let v=try await client.inspectFilm(url,images:[],goal:pair.goal,model:model,cut:0..<120)
                return (v.reason,v.approved,v.verdict)
            }
            let x=try await client.judgePicture(url,context:pair.goal,anchors:[],model:model)
            return (x.reason,x.approved,x.verdict)
        }
        let reversed=Bool.random()
        let left=try await assess(reversed ? b:a)
        let right=try await assess(reversed ? a:b)
        let (x,y)=reversed ? (right,left):(left,right)
        guard try [a,b].map(PictureReview.hash)==hashes else{throw Issue("评审期间样片已变化")}
        var p=pair
        p.reason="A · "+x.reason+"\nB · "+y.reason
        p.comparable=[x,y].allSatisfy{["pass","fail"].contains($0.verdict)}
        p.severe=x.approved && !y.approved && p.comparable
        p.score=p.comparable ? (x.approved==y.approved ? 0:y.approved ? 1:-1):nil
        try db.update{ config in
            guard let live=try db.list("pair",EvoPair.self,p.id).first,live.a==a,live.b==b,live.score==prior.score else{
                throw Issue("评审期间实验记录已变化")
            }
            try db.put("pair",p.id,p)
            if p.severe,var current=try db.list("candidate",EvoRule.self,p.rule).first {
                current.state="已停用";current.reason="新增画面缺陷"
                try db.put("candidate",p.rule,current)
                if config.current.active.contains(where:{$0.id==p.rule}) {
                    config.publish(config.current.active.filter{$0.id != p.rule},current.reason+" · "+current.action)
                }
            }
            for var row in try db.list("labReport",Self.self) where row.pairID==p.id && row.a==a && row.b==b {
                row.update(p);row.passedA=x.approved;row.passedB=y.approved;row.reviewer=model;row.reviewTime=Date();row.inspectionNote=nil
                try db.put("labReport",row.id.uuidString,row)
            }
        }
        try refreshFiles(db)
    }
    static func tests()throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:dir)}
        let db=try EvoDB(dir.appendingPathComponent("test.sqlite3"))
        let now=Date(),start=now.addingTimeInterval(-180)
        let open=EvoSession(start:start)
        try record(db,open)
        let empty=try db.list("labReport",Self.self)
        precondition(empty.isEmpty)
        let run=EvoSession(start:start,baseline:start.addingTimeInterval(120),end:now,epoch:1,rate:3.0,yielded:true)
        try record(db,run);try record(db,run)
        let first=try db.list("labReport",Self.self)
        precondition(first.count==1 && first[0].createdCount==0 && first[0].extra==60 && first[0].exit.contains("让给"))
        var lost=EvoSession(start:start,end:now,job:UUID(),side:"B",firstJob:UUID(),missingSample:true)
        try record(db,lost)
        let row=try db.list("labReport",Self.self,lost.id.uuidString).first!
        precondition(row.createdCount==0 && row.samples.count==2 && row.outcome.contains("待核对"))
        lost.end=nil
        try record(db,lost)
        var demo=row
        let a=dir.appendingPathComponent("a"),b=dir.appendingPathComponent("b")
        demo.samples=[Sample(side:"B",job:UUID(),url:b)]
        demo.otherA=a
        precondition(demo.paired && demo.createdCount==1 && demo.outcome.contains("盲评"))
        demo.score=1
        precondition(demo.outcome=="B 改善")
        demo.severe=true
        precondition(demo.outcome.contains("停用"))
        let index=overview([first[0],demo])
        precondition(index.contains("已结束 2 次") && index.contains("产出 1 份") && index.contains("已有 A") && index.contains("¥0.05"))
        demo.samples[0].metric="解码异常"
        precondition(demo.outcome=="样片待核对")
        print("PASS report index, borrowed sample, metered cost, undecodable sample")
        print("PASS per-session reports, open/closed, yielded, missing side, borrowed time, prior A and regression")
    }
}

struct LabReportPanel:View {
    let reports:[LabReport],pairs:[EvoPair],rules:[EvoRule],busy:Bool,judge:(EvoPair)->Void
    @Binding var autoReview:Bool
    @State private var selection:UUID?
    @State private var notice=""
    @State private var showMedia=false
    private var chosen:LabReport? {reports.first{$0.id==selection} ?? reports.first}
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("每次实验报告",systemImage:"doc.text.magnifyingglass").font(.title3.bold())
                Spacer()
                Text("\(reports.count) 次结束 · \(reports.reduce(0){$0+$1.createdCount}) 份样片").foregroundStyle(.secondary)
                if !reports.isEmpty {
                    Button("实验成果总览"){
                        do {
                            try LabReport.refreshFiles(EvoDB())
                            if !NSWorkspace.shared.open(LabReport.index){NSWorkspace.shared.activateFileViewerSelecting([LabReport.index])}
                        }catch{notice="总览导出失败，请检查存储或稍后重试。"}
                    }
                }
            }
            if let row=chosen {
                Picker("选择实验",selection:Binding(get:{row.id},set:{selection=$0;notice="";showMedia=false})) {
                    ForEach(reports){item in Text(item.title+" · "+item.outcome).tag(item.id)}
                }
                details(row).id(row.id)
                if !notice.isEmpty {Text(notice).font(.caption).foregroundStyle(.orange)}
            }else{
                Text("实验结束或让出优云后自动归档。未产出样片时也会记录原因。").foregroundStyle(.secondary)
            }
            Divider()
            Toggle("新完成的 A/B 对照自动盲评",isOn:$autoReview).toggleStyle(.switch)
            Text("每组分别发起两次视觉评审，使用已配置的图文服务，可能产生 API 费用。仅评新完成的对照，不会为评审启动优云。关闭后仍自动出报告。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(surface,in:RoundedRectangle(cornerRadius:14))
    }
    @ViewBuilder private func details(_ row:LabReport)->some View {
        let target=pairs.first{$0.id==row.pairID}
        let rule=rules.first{$0.id==row.ruleID}
        let tint=row.severe || row.samples.contains(where:\.missing) ? Color.orange:(row.score==1 ? Color.mint:iris)
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text(row.outcome).font(.headline).foregroundStyle(tint)
                Text("本轮 \(row.createdCount) 份").font(.callout)
                Spacer()
                Button("复制报告"){copyPost(row.markdown)}
                Button("打开报告"){
                    do {
                        try row.export()
                        if !NSWorkspace.shared.open(row.file){NSWorkspace.shared.activateFileViewerSelecting([row.file])}
                    }catch{notice="保存报告失败，请检查本机存储。"}
                }
            }
            Text(row.origin+" · "+row.exit+" · "+row.workflow)
            Text("结束于 "+row.end.formatted(date:.abbreviated,time:.standard)+" · "+row.timing).monospacedDigit().foregroundStyle(.secondary)
            if !row.note.isEmpty {Text(row.note).foregroundStyle(.orange)}
            Text(row.hypothesis).fixedSize(horizontal:false,vertical:true)
            Text(row.next).foregroundStyle(tint)
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(tint.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
        ForEach(row.samples,id:\.job){item in
            HStack {
                Text(item.side).font(.headline).foregroundStyle(iris)
                Text(item.metric ?? (item.missing ? "回执待核对":"已归档")).textSelection(.enabled)
                Spacer()
                if let url=item.url,FileManager.default.fileExists(atPath:url.path) {
                    Button("定位文件"){NSWorkspace.shared.activateFileViewerSelecting([url])}
                }else{Text("任务 "+item.job.uuidString.prefix(8)).foregroundStyle(.orange).textSelection(.enabled)}
            }
        }
        if !row.technical.isEmpty {Text(row.technical).foregroundStyle(.secondary)}
        if !row.reason.isEmpty {Text(row.reason).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
        if let note=row.inspectionNote {Text(note).foregroundStyle(.orange)}
        if let rule {
            let series=pairs.filter{$0.rule==rule.id}
            let rated=series.filter{$0.comparable && $0.score != nil}
            let reason=EvoGate.decision(rule,series) ?? (rule.state=="已生效" ? "已通过":"满足验证门槛，等待发布核对")
            Text("课题当前进度 · "+rule.state+" · 已评 \(rated.count)/\(series.count) 组 · 改善 \(rated.filter{$0.score==1}.count) · 持平 \(rated.filter{$0.score==0}.count) · 退步 \(rated.filter{$0.score == -1}.count)")
            Text(reason).font(.caption).foregroundStyle(.secondary)
        }
        DisclosureGroup("实验方案与评审依据") {
            VStack(alignment:.leading,spacing:6) {
                Text("种子 \(row.seed) · "+(row.held ? "保留组":"探索组"))
                Text("基线 A　"+row.goal)
                Text("变量 B　"+row.action)
                Text(row.metric)
                Text("画面变化和明暗比例仅用于定位异常，无法据此判断动作是否正确。")
                if let model=row.reviewer {Text(model+" · "+(row.reviewTime?.formatted() ?? ""))}
            }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
        }
        if let a=row.a {
            HStack {
                Button(showMedia ? "收起样片":"查看样片"){showMedia.toggle()}
                if row.otherA != nil {Text("A 来自之前的实验").font(.caption)}
                Spacer()
                if row.paired,!row.decodingIssue,let target,target.a==row.a,target.b==row.b {
                    Button("视觉盲评 · 2 次 API"){judge(target)}.disabled(busy)
                }
            }
            if showMedia {EvoMedia(files:[a,row.b].compactMap{$0}).id(row.id)}
        }
    }
}
