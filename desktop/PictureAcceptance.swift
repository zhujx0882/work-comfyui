import SwiftUI

/// A decision covers one file at one position, never the shot or its videos.
/// Preserve the critic's verdict. Do not teach the repair model a false pass.
struct FrameDecision: Codable, Equatable, Identifiable {
    enum Slot:String,Codable {case motion="AddGuide", first="首帧", middle="中间帧", last="尾帧"}
    let project:UUID, shot:UUID, slot:Slot, index:Int
    let file:URL, digest:String, reason:String
    var scope:String
    var accepted=false
    var alreadyBound=false
    // A requested replacement is an input to review, never a manual pass.
    var redrawn:Bool?
    var redrawNote:String?
    var id:String {shot.uuidString+slot.rawValue+String(index)+digest}
    var label:String {slot.rawValue+" · 第 \(index) 帧"}
    // prepareMotion has already matched project, shot and scope. Old extracted
    // stills and other candidate files must not inherit this particular edit.
    func reviewSupplement(for candidate:URL,index at:Int)throws->String {
        guard slot == .motion,redrawn==true,!accepted,index==at,file==candidate,
              let note=redrawNote,!note.clean.isEmpty else{return ""}
        guard try PictureReview.hash(candidate)==digest else{throw Issue.shot("重绘图片已变化，未沿用旧的补充要求。请重新核对本帧。")}
        return note
    }
    // A later attempt can be a replay of an already rejected drawing. In
    // that case show the current redraw and its own group-review evidence.
    // A correction that fails even the still check should not displace a
    // redraw which reached group review. Neither image gains approval here.
    func keepRedraw(after fallback:String,previousFailures:Set<String>,index at:Int,
                    passedStill:Bool=false,failedCorrection:Bool=false)throws->Bool {
        guard slot == .motion,redrawn==true,!accepted,index==at,digest != fallback,
              previousFailures.contains(fallback) || (passedStill && failedCorrection) else{return false}
        try verify()
        return true
    }
    // A saved pose rejection is evidence to inspect again, never an approval.
    // Only the historical contact itself can benefit from the magnified views.
    func recheckContact(project id:UUID,shot target:UUID,scope current:String,point:MotionPoint)->Bool {
        guard !accepted,redrawn != true,slot == .motion,point.phase == .contact,
              point.index==index,index>0,project==id,shot==target,scope==current,
              reason.contains("姿势核验 · ") || reason.contains("接触核验 · ") else{return false}
        return (try? PictureReview.hash(file))==digest
    }
    func verify()throws {
        guard try PictureReview.hash(file)==digest else{throw Issue("图片内容已更改，原验收失效，请重新复核。")}
        _=try GuideRecipe.pixels(file)
        _=try PictureReview.preview(file)
    }
}

extension Drama {
    func frameScope(_ e:Int,_ i:Int)->String {
        let shot=parts[e].shots[i]
        return Evo.hash([id.uuidString,shot.id.uuidString,fingerprint(e,i),reviewKey(e,i),look(shot)].joined(separator:"|"))
    }
    func frameDecision(_ e:Int,_ i:Int,slot:FrameDecision.Slot,index:Int,file:URL,digest:String,reason:String)->FrameDecision {
        let r=parts[e].shots[i]
        var entry=FrameDecision(project:id,shot:r.id,slot:slot,index:index,file:file,digest:digest,
                                reason:reason,scope:frameScope(e,i))
        entry.alreadyBound=r.boundImage(slot)==file
        return entry
    }
    mutating func storeFrame(_ decision:FrameDecision) {
        var list=frameDecisions ?? []
        list.removeAll{$0.shot==decision.shot && $0.slot==decision.slot && ($0.slot != .motion || $0.index==decision.index)}
        list.append(decision)
        frameDecisions=list
    }
    mutating func clearPendingFrame(_ shot:UUID,_ slot:FrameDecision.Slot,index:Int?=nil) {
        frameDecisions?.removeAll{$0.shot==shot && $0.slot==slot && !$0.accepted && (index==nil || $0.index==index)}
    }
    func approvedFrame(_ e:Int,_ i:Int,slot:FrameDecision.Slot,index:Int,file:URL?=nil)throws->FrameDecision? {
        let r=parts[e].shots[i]
        guard let entry=frameDecisions?.last(where:{$0.shot==r.id && $0.slot==slot && $0.index==index}),
              entry.accepted,entry.project==id,entry.scope==frameScope(e,i),
              file==nil || file==entry.file,slot == .motion || r.boundImage(slot)==entry.file else{return nil}
        do {try entry.verify()}catch{throw Issue.shot("第 \(index) 帧人工验收的原图已丢失或变化，需重新复核。")}
        return entry
    }

    // Older projects kept the motion failure on the shot and the primary
    // inspection on the file. Only pair them when the receipt proves lineage.
    func legacyFrame(_ e:Int,_ i:Int,jobs:[Project])->FrameDecision? {
        let r=parts[e].shots[i]
        guard r.status.contains("关键动作第 "),r.status.contains("帧未通过或重复"),
              !r.status.contains("已通过单帧检查"),let row=lastCheck(r.id),
              let jobID=UUID(uuidString:row.file.deletingLastPathComponent().lastPathComponent),
              let job=jobs.first(where:{$0.id==jobID}),(job.flowProject==nil || job.flowProject==id),
              job.completed,job.png==true,job.workflowCalls?.last?.delivery?.verified==true,
              let recipe=job.guideRecipe,recipe.motionEdit,recipe.target==r.id,
              recipe.shotText==r.framePrompt,recipe.style==look(r),
              let suffix=recipe.title.components(separatedBy:" · 第 ").last,
              let index=Int(suffix.components(separatedBy:" 帧").first ?? ""),
              index>=0,index<r.end,r.status.contains("关键动作第 \(index) 帧未通过或重复"),
              row.context.contains("关键帧 "+r.scene+" · 第 \(index) 帧 · "),
              job.receipt==nil,job.finalURL==row.file || job.clip(0)==row.file else{return nil}
        return frameDecision(e,i,slot:.motion,index:index,file:row.file,digest:row.digest,
                             reason:r.status+"\n\n图片初检 · "+row.result.label)
    }
    func frameChoices(_ e:Int,_ i:Int,jobs:[Project])->[FrameDecision] {
        guard parts.indices.contains(e),parts[e].shots.indices.contains(i) else{return []}
        let r=parts[e].shots[i]
        let rows=(frameDecisions ?? []).filter{$0.shot==r.id && $0.project==id}
        if rows.isEmpty {return legacyFrame(e,i,jobs:jobs).map{[$0]} ?? []}
        let scope=frameScope(e,i)
        return rows.filter{$0.scope==scope}.sorted{
            if $0.accepted != $1.accepted {return !$0.accepted}
            return $0.index<$1.index
        }
    }
    mutating func decideFrame(_ entry:FrameDecision,_ e:Int,_ i:Int,jobs:[Project])throws {
        guard entry.project==id,parts.indices.contains(e),parts[e].shots.indices.contains(i),
              frameChoices(e,i,jobs:jobs).contains(entry) else{throw Issue("分镜、图片版本或接续已变化，请重新打开验收。")}
        var r=parts[e].shots[i]
        guard r.id==entry.shot,r.job==nil,r.repairStart==nil,r.qcRepair?.splitAt==nil,
              entry.index>=0,entry.index<r.end else{throw Issue("请先核对在途任务或分镜时长。")}
        var next=entry
        next.accepted.toggle()
        if next.accepted {try entry.verify()}
        if entry.slot == .motion {
            guard !next.accepted || (!r.accepted && motionRepair(e,i,signature:fingerprint(e,i)) != nil) else{
                throw Issue("原动作修复方案已变化，请重新核对分镜。")
            }
            if !r.accepted {
                r.status="暂缓质检 · 引导图修复 · "+entry.label+(next.accepted ? " 已人工验收，待复核其余引导帧":" 已撤销验收，待重新复核 · "+entry.reason)
            }
        }else{
            let current=r.boundImage(entry.slot)
            guard current==nil || current==entry.file else{throw Issue("已有其他指定帧，请先核对，未覆盖当前图片。")}
            if next.accepted {
                guard !(entry.slot == .first && (r.tail || r.guideID != nil)) else{throw Issue("首帧与接镜或辅助图冲突，请先核对。")}
                r.assignImage(entry.slot,file:entry.file,index:entry.index)
            }else if !entry.alreadyBound {
                r.assignImage(entry.slot,file:nil,index:entry.index)
            }
            if !r.accepted {r.status="暂缓处理 · "+entry.label+(next.accepted ? " 已人工验收 · 待续拍":" 已撤销验收 · "+entry.reason)}
        }
        parts[e].shots[i]=r
        next.scope=frameScope(e,i)
        // Adding another explicitly confirmed slot must not silently invalidate
        // the other slots confirmed in this same, unchanged edit.
        if entry.slot != .motion,entry.scope != next.scope {
            for k in (frameDecisions ?? []).indices {
                if let row=frameDecisions?[k],row.shot==entry.shot,row.scope==entry.scope,
                   row.slot != .motion,row.slot != entry.slot {frameDecisions?[k].scope=next.scope}
            }
        }
        storeFrame(next)
    }
}

extension Reel {
    func boundImage(_ slot:FrameDecision.Slot)->URL? {
        switch slot {case .first:return firstFrame;case .middle:return middleGuide?.file;case .last:return lastFrame;case .motion:return nil}
    }
    mutating func assignImage(_ slot:FrameDecision.Slot,file:URL?,index:Int){
        switch slot {
        case .first:firstFrame=file
        case .middle:middleGuide=file.map{EndGuide(file:$0,index:index)}
        case .last:lastFrame=file
        case .motion:break
        }
    }
}

struct AssetDecision:Identifiable, Equatable {
    let project:UUID, owner:UUID, label:String, review:PictureReview
    let current:URL?
    var id:UUID {review.id}
    var approved:Bool {review.manuallyAdmitted || review.adopted}
    var angle:Bool {owner != id}
}

extension Drama {
    func assetChoice(_ target:UUID)->AssetDecision? {
        guard let check=lastCheck(target),check.result.verdict=="fail",check.file.isFileURL,
              check.checkedVariant==nil,check.model != "本地复核" else{return nil}
        let row=guides?.first{$0.id==target && $0.recipe.view != nil}
        let owner=row?.recipe.sources.first?.id ?? target
        guard let a=art.first(where:{$0.id==owner}),["角色","造型","场景","道具"].contains(a.kind) else{return nil}
        let visual=portraitTarget(a).map{"目标画风（独立核对） "+$0.text} ?? style
        guard check.context.hasSuffix("\n"+[a.reviewLine,visual,String(a.version)].joined(separator:"\n")) else{return nil}
        if let row {
            guard let view=row.recipe.view,viewRecord(a,view)?.id==target,row.image==check.file,
                  let base=row.recipe.baseDigest,check.anchors==[base],base != check.digest else{return nil}
        }else if check.admitted && check.file != a.image {return nil}
        let title=a.name+" · "+(row?.recipe.view?.rawValue ?? a.kind+"标准图")
        return AssetDecision(project:id,owner:owner,label:title,review:check,current:a.image)
    }

    mutating func decideAsset(_ entry:AssetDecision)throws {
        guard entry.project==id,assetChoice(entry.id)==entry,
              let n=art.firstIndex(where:{$0.id==entry.owner}),
              art[n].pendingImage==nil,art[n].groupJobs?.isEmpty != false,
              !parts.contains(where:{$0.shots.contains(where:{$0.job != nil && $0.refs.contains(entry.owner)})}) else{
            throw Issue("资产版本或任务已变化，请核对当前图片。")
        }
        var a=art[n],record=entry.review
        guard !a.locked || entry.angle || (a.image==record.file && (!entry.approved || record.previousImage==record.file || record.adopted)) else{throw Issue("请先解锁资产，再更换标准图。")}
        if !entry.approved {
            guard try PictureReview.hash(record.file)==record.digest else{throw Issue("图片已变化，请重新复核。")}
            _=try PictureReview.preview(record.file)
            if entry.angle {
                guard let front=a.image,try PictureReview.hash(front)==record.anchors.first else{throw Issue("正面基准图已变化，请重新复核。")}
            }else{
                record.previousBlocked=a.batchBlocked
                record.previousImage=a.image;record.previousJob=a.standardJob
                record.previousManual=a.manualPicture;record.previousIssue=a.imageIssue
                if a.image != record.file {a.standardJob=nil}
                a.image=record.file;a.manualPicture=true;a.imageIssue=nil;a.batchBlocked=nil
            }
            record.humanImage=true
        }else{
            if !entry.angle {
                if record.manuallyAdmitted {
                    a.batchBlocked=record.previousBlocked
                    a.image=record.previousImage;a.standardJob=record.previousJob
                    a.manualPicture=record.previousManual;a.imageIssue=record.previousIssue
                }else{a.manualPicture=nil}
                if a.image==record.file || a.image==nil {a.imageIssue=record.result.label;a.batchBlocked=true}
            }
            record.humanImage=false;record.humanStyle=false
        }
        art[n]=a
        checks=Array(((checks ?? [])+[record]).suffix(1500))
    }
}

enum ImageDecision:Identifiable {
    case asset(AssetDecision)
    case frame(FrameDecision,Int,Int)
    var id:String {
        switch self {case .asset(let a):return a.id.uuidString;case .frame(let row,_,_):return row.id}
    }
    var title:String {
        switch self {
        case .asset(let a):return a.label
        case .frame(let row,let e,let i):return "第 \(e+1) 集第 \(i+1) 镜 · "+row.label
        }
    }
    var file:URL {switch self {case .asset(let a):return a.review.file;case .frame(let row,_,_):return row.file}}
    var reason:String {switch self {case .asset(let a):return a.review.result.label;case .frame(let row,_,_):return row.reason}}
    var accepted:Bool {switch self {case .asset(let a):return a.approved;case .frame(let row,_,_):return row.accepted}}
    var action:String {accepted ? "撤销验收":"人工验收"}
    var detail:String {
        switch self {
        case .asset(let a):
            if a.angle {return "只影响这个角度和当前图片。其他角度仍需各自复核。"}
            if accepted {return "撤销后恢复原质检要求。已生成的视频保留。"}
            let replacement=a.current != nil && a.current != a.review.file ? "将替换当前绑定。":""
            return replacement+"这张图将成为全剧共享标准图，所有引用镜头后续均可使用。"
        case .frame(let row,_,_):
            if accepted {return "撤销后这张图不再享有人工放行，后续制作需重新核验。已生成的视频保留。"}
            return row.slot == .motion ? "仅放行本镜这一帧。其余引导帧、重复画面和最终视频仍需质检。":"仅把这一版图片指定到本镜对应位置。视频仍需独立质检。"
        }
    }
}

@MainActor extension Director {
    func confirmImage(_ s:Studio,_ choice:ImageDecision,order:UUID?=nil)throws {
        guard !automated,!reviewing,(!s.busy || order != nil),!s.directing,productionLine.admits(order) else{
            throw Issue("任务正在执行，请等队列空闲后再验收。")
        }
        let before=book
        var draft=before
        switch choice {
        case .asset(let a):try draft.decideAsset(a)
        case .frame(let row,let e,let i):try draft.decideFrame(row,e,i,jobs:s.jobs)
        }
        book=draft
        do {try save()}catch{book=before;throw error}
        if case .asset(let a)=choice,!a.approved,!a.angle {assetFailures.removeValue(forKey:a.owner)}
        message=choice.title+" · 已"+choice.action+" · 保留原质检记录"
    }
}

struct AssetDecisionButton:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let target:UUID
    @State private var choice:ImageDecision?
    var body:some View {
        if let a=d.book.assetChoice(target) {
            Button(a.approved ? "已人工验收 · 撤销…":"人工验收…"){choice = .asset(a)}
                .tint(a.approved ? aqua:iris).controlSize(.small)
                .sheet(item:$choice){ImageDecisionSheet(d:d,s:s,choice:$0)}
        }
    }
}

struct FrameDecisionButtons:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let e:Int,i:Int
    @State private var choice:ImageDecision?
    var body:some View {
        let rows=d.book.frameChoices(e,i,jobs:s.jobs)
        if !rows.isEmpty {
            VStack(alignment:.leading,spacing:8) {
                ForEach(rows){row in
                    HStack(spacing:10) {
                        Button{choice = .frame(row,e,i)}label:{
                            Label(row.label,systemImage:row.accepted ? "checkmark.seal.fill":"photo.badge.exclamationmark")
                                .foregroundStyle(row.accepted ? aqua:Color.orange)
                        }.buttonStyle(.plain)
                        Spacer()
                        if row.slot == .motion && !row.accepted {
                            RedrawMotionButton(d:d,s:s,row:row,e:e,i:i).controlSize(.small)
                        }
                        Button(row.accepted ? "已人工验收 · 撤销…":"人工验收…"){choice = .frame(row,e,i)}
                            .controlSize(.small).tint(iris)
                    }
                }
            }.padding(10).background(soft,in:RoundedRectangle(cornerRadius:10))
            .sheet(item:$choice){ImageDecisionSheet(d:d,s:s,choice:$0)}
        }
    }
}

private struct ImageDecisionSheet:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let choice:ImageDecision
    @Environment(\.dismiss) private var dismiss
    @Environment(\.studioLayout) private var layout
    @State private var confirm=false
    @State private var resume=false
    @State private var failure=""
    @State private var ready=false
    private var blocked:Bool {!ready}
    var canResume:Bool {
        guard case .frame(let row,_,_)=choice,row.slot == .motion,!row.accepted else{return false}
        return ShotConcern.guideIDs(ShotConcern.collect(d.book),d.book).contains(row.shot)
    }
    private func commit(){
        do {
            if d.queueing(s) {
                try d.productionLine.submit(.accept(choice,resume),d,s)
                dismiss()
                return
            }
            try d.confirmImage(s,choice)
            dismiss()
            if resume,case .frame(let row,_,_)=choice {
                s.perform(stage:"人工验收后复核引导帧",production:true){
                    try await d.reviewGuideBatch(s,project:row.project,ids:[row.shot])
                }
            }
        }catch{failure=error.localizedDescription}
    }
    var body:some View {
        HStack(spacing:0) {
            AssetImagePreview(file:ExhibitAsset(url:choice.file,label:choice.title),closeWindow:{dismiss()})
            Divider()
            VStack(alignment:.leading,spacing:14) {
                Label(choice.accepted ? "已人工验收":"图片人工验收",systemImage:"checkmark.seal").font(.title2.bold()).foregroundStyle(iris)
                Text(choice.title).font(.headline)
                ScrollView {
                    VStack(alignment:.leading,spacing:10){
                        Text("原始质检记录").font(.callout.bold()).foregroundStyle(Color.orange)
                        Text(choice.reason).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                Divider()
                Text(choice.detail).font(.callout).fixedSize(horizontal:false,vertical:true)
                if d.queueing(s) {
                    Text("确认后排队验收。轮到时重新核对原图与镜头，版本变化会跳过。").font(.callout).foregroundStyle(iris)
                }
                if !failure.isEmpty {Text(failure).foregroundStyle(Color.orange).textSelection(.enabled)}
                if canResume {
                    Button("验收并继续复核本镜…"){resume=true;confirm=true}.solid().disabled(blocked)
                        .help("仅复核剩余引导帧，可能启动优云并产生图片与复核费用。本次不拍视频。")
                }
                HStack {
                    Button("返回"){dismiss()}
                    Spacer()
                    Button(choice.accepted ? "撤销验收…":canResume ? "仅验收此帧…":"确认人工验收…"){
                        resume=false;confirm=true
                    }.tint(iris).disabled(blocked)
                }
            }.padding(20).frame(width:min(390,layout.size.width*layout.scale*0.36))
        }.frame(width:min(1480,layout.size.width*layout.scale*0.91),height:min(960,layout.size.height*layout.scale*0.85))
        .background(graphite).foregroundStyle(ink).preferredColorScheme(.dark)
        .task(id:choice.id){
            ready=choice.accepted || (try? PictureReview.preview(choice.file)) != nil
            if !ready {failure="原图无法读取，请先恢复图片。"}
        }
        .alert(resume ? "验收此帧并复核其余引导帧？":choice.action+"这张图片？",isPresented:$confirm){
            Button("取消",role:.cancel){}
            Button(resume ? "验收并继续复核":choice.action){commit()}
        }message:{
            Text(choice.detail+(resume ? " 可能启动优云并产生重绘及复核费用，不提交 H3 视频。":" 保留原质检记录，本次不开机、不提交生成任务。"))
        }
    }
}


// Historical images have no decision attached. The same file can have
// separate costume, pose and overall reviews, so only list it once.
struct ShotImageHistory {
    let rows:[PictureReview]
    init(_ shot:UUID,checks:[PictureReview],excluding:Set<String>) {
        var seen=excluding
        rows=checks.reversed().filter{
            $0.id==shot && $0.file.isFileURL && !$0.digest.isEmpty && seen.insert($0.digest).inserted
        }
    }
    static func label(_ row:PictureReview)->String {
        let range=row.context.range(of:#"第\s*[0-9]+\s*帧"#,options:.regularExpression)
        let tag=range.map{String(row.context[$0])} ?? "分镜图"
        return tag+" · "+(row.result.verdict=="fail" ? "图片初检未过":row.result.verdict=="pass" ? "图片初检通过":"待复核")
    }
}

private struct PastShotImages:View {
    let history:ShotImageHistory
    @State private var expanded=false
    var body:some View {
        if !history.rows.isEmpty {
            DisclosureGroup("本镜历次质检图 · \(history.rows.count) 张",isExpanded:$expanded) {
                if expanded {
                    Text("按最近复核时间排列。历史图仅供对照，图片初检结论不代表整镜通过。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:188,maximum:360),spacing:10)],alignment:.leading,spacing:12) {
                        ForEach(history.rows,id:\.digest){row in
                            let label=ShotImageHistory.label(row)
                            let file=ExhibitAsset(url:row.file,label:"历史对照 · "+label)
                            VStack(alignment:.leading,spacing:5) {
                                if file.available {
                                    AssetThumbnail(file:file,pixels:620).frame(height:134)
                                        .clipShape(RoundedRectangle(cornerRadius:7))
                                }else{
                                    Text("历史原图已不在本机").foregroundStyle(.secondary).frame(height:134)
                                }
                                Text(label).font(.callout.bold())
                                Text(row.result.reason).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(3).help(row.result.reason).textSelection(.enabled)
                            }.frame(maxWidth:.infinity,alignment:.topLeading)
                        }
                    }
                }
            }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:12))
        }
    }
}

private struct RedrawMotionButton:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let row:FrameDecision
    let e:Int,i:Int
    @State private var pending:FrameDecision?
    var body:some View {
        let queued=d.productionLine.containsFrame(row)
        Button(queued ? "该帧已在队列":d.queueing(s) ? "排队重新生成此帧…":"重新生成此帧…"){pending=row}
            .tint(iris)
            .disabled(queued || row.accepted)
            .help(row.accepted ? "请先撤销这张图的人工验收":"打开原图，补充本帧提示词后重绘，不拍视频")
            .sheet(item:$pending){target in
                MotionRedrawSheet(d:d,s:s,row:target,e:e,i:i)
            }
    }
}

struct MotionRedrawSheet:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let row:FrameDecision
    let e:Int,i:Int
    @Environment(\.dismiss) private var dismiss
    @State private var note=""
    @State private var input:RedrawInput?
    @State private var local=false
    @State private var failure=""
    @State private var refresh=0
    @State private var negative=false

    private func submit(){
        guard var request=input else{return}
        do {
            request.note=note.trimmingCharacters(in:.whitespacesAndNewlines)
            request.local=local
            try d.productionLine.submit(.redraw(row,e,i,request),d,s)
            dismiss()
        }catch {failure=error.localizedDescription}
    }
    private var prompt:String {
        guard let input else{return ""}
        return negative ? input.base.qwen?.negative ?? "":input.base.redrawPrompt(note,local:local)
    }
    private var original:some View {
        VStack(alignment:.leading,spacing:12) {
            Label("当前引导帧",systemImage:"photo").font(.headline)
            AssetThumbnail(file:ExhibitAsset(url:row.file,label:row.label),pixels:1300)
                .frame(maxWidth:.infinity).frame(height:195).background(graphite,in:RoundedRectangle(cornerRadius:10))
            Label("本图质检记录",systemImage:"exclamationmark.circle").foregroundStyle(.orange).font(.headline)
            ScrollView {
                Text(row.reason).textSelection(.enabled).lineSpacing(4)
                    .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(18).background(surface,in:RoundedRectangle(cornerRadius:16))
    }
    private var editor:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label(local ? "局部修改要求":"补充提示词（选填）",systemImage:"pencil.line").font(.headline).foregroundStyle(iris)
                Spacer()
                if let previous=row.redrawNote,!previous.isEmpty {
                    Button("沿用上次"){note=previous}.disabled(note==previous)
                }
                Text("\(note.count) 字").monospacedDigit().foregroundStyle(.secondary)
                Button("清空"){note=""}.disabled(note.isEmpty)
            }
            ZStack(alignment:.topLeading){
                TextEditor(text:$note).scrollContentBackground(.hidden).font(.body)
                    .accessibilityLabel("本帧补充提示词")
                if note.isEmpty {
                    Text("写下希望修正的细节，例如人物数量、左右站位、持物方向或手部动作。留空沿用自动提示词。")
                        .foregroundStyle(.secondary).padding(.horizontal,6).allowsHitTesting(false)
                }
            }.padding(10).frame(height:144).background(soft,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(iris.opacity(0.42)))
            HStack {
                Toggle("仅修改当前图",isOn:$local).toggleStyle(.checkbox)
                    .help("只发当前引导图和局部修改要求给千问。适合微调衣色、发丝、物件位置。仍按完整分镜质检。")
                Text(local ? "仅用左图，必填修改要求":"按分镜和参考图重新构图").font(.callout).foregroundStyle(.secondary)
                Spacer()
            }
            HStack {
                Text("千问实发预览").font(.headline)
                Spacer()
                Picker("提示词",selection:$negative){
                    Text("正向").tag(false)
                    Text("负面").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:134)
                Button("复制全文"){copyPost(prompt)}.disabled(prompt.isEmpty)
            }
            ScrollView {
                if input != nil {
                    Text(prompt).textSelection(.enabled).lineSpacing(4)
                        .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
                }else if failure.isEmpty {ProgressView("本地核对动作与参考图")}
            }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity).background(graphite,in:RoundedRectangle(cornerRadius:10))
        }.padding(18).background(surface,in:RoundedRectangle(cornerRadius:16))
    }
    var body:some View {
        let bounds=NSScreen.main?.visibleFrame.size ?? CGSize(width:1200,height:850)
        VStack(alignment:.leading,spacing:16){
            HStack {
                Label("重新生成此帧",systemImage:"arrow.triangle.2.circlepath").font(.title2.bold())
                Text("第 \(e+1) 集第 \(i+1) 镜 · "+row.label).foregroundStyle(iris)
                Spacer()
                Text(QwenStill.label).font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment:.top,spacing:16){
                original.frame(width:min(405,bounds.width*0.33))
                editor
            }
            if !failure.isEmpty {
                HStack {
                    Text(failure).foregroundStyle(.orange).textSelection(.enabled)
                    Button("重新核对"){refresh+=1}
                }
            }
            HStack(spacing:14){
                Text("仅重绘 1 张并初检，保留原图。补充内容只用于本帧，不提交视频。\n确认后按队列顺序执行，可能启动优云并产生费用。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button(d.queueing(s) ? "确认排队重绘":"确认重新生成此帧",action:submit)
                    .buttonStyle(.borderedProminent).tint(iris)
                    .disabled(input==nil || d.productionLine.containsFrame(row) || (local && note.clean.isEmpty))
            }
        }.padding(22).frame(width:min(1110,bounds.width-80),height:min(750,bounds.height-80))
            .background(graphite).foregroundStyle(ink).preferredColorScheme(.dark)
            .task(id:refresh){
                input=nil;failure=""
                do {
                    let result=try await d.book.redrawInput(row,e,i,jobs:s.jobs)
                    try Task.checkCancellation()
                    input=result.0
                }catch is CancellationError {}catch{failure=error.localizedDescription}
            }
    }
}

// The inspector is read-only during production. Acceptance still travels
// through the original file/digest and per-version confirmation paths.
struct ConcernEvidence:View {
    private let gold=TaskPhase.attention.color
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let item:TaskConcerns.Item
    @State private var choice:ImageDecision?
    @State private var picked:UUID?
    @State private var play:ExhibitAsset?

    private func picture(_ image:ImageDecision)->some View {
        let file=ExhibitAsset(url:image.file,label:image.title)
        return VStack(alignment:.leading,spacing:8) {
            Label(image.title,systemImage:"photo").font(.headline).fixedSize(horizontal:false,vertical:true)
            if file.available || image.accepted {
                HStack(spacing:10) {
                    if case .frame(let row,let e,let i)=image,row.slot == .motion,file.available {
                        RedrawMotionButton(d:d,s:s,row:row,e:e,i:i)
                            .disabled(item.concern.waiting)
                    }
                    Button(image.action+"…"){choice=image}.tint(image.accepted ? aqua:iris)
                }
            }
            if case .frame(let row,_,_)=image,row.redrawn==true,!row.accepted {
                Text(row.reason.components(separatedBy:"\n").first ?? "已重绘")
                    .font(.callout).foregroundStyle(gold).fixedSize(horizontal:false,vertical:true)
            }
            if file.available {
                AssetThumbnail(file:file,pixels:1080).frame(maxWidth:.infinity).frame(height:238)
                    .clipShape(RoundedRectangle(cornerRadius:9))
                Text("点击图片放大查看").font(.caption).foregroundStyle(.secondary)
            }else{
                Label("找不到本次复核的原图，需重新定位或复核。",systemImage:"photo.badge.exclamationmark").foregroundStyle(gold)
            }
            if case .frame(let row,_,_)=image,let note=row.redrawNote,!note.isEmpty {
                DisclosureGroup("本次重绘补充提示词"){Text(note).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
            }
            if !image.reason.isEmpty {
                DisclosureGroup("本图质检记录"){Text(image.reason).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
            }
        }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:12))
    }

    private func video(_ r:Reel,_ t:Take,_ n:Int)->some View {
        let file=ExhibitAsset(url:t.url,label:item.code+" · 候选视频 · 版本 \(n+1)")
        let version=GalleryDecision(d.book,d.book.parts[item.episode],item.shot,r,n,t)
        return VStack(alignment:.leading,spacing:9) {
            HStack {
                Label("候选视频",systemImage:"film").font(.headline)
                Spacer()
                Picker("版本",selection:Binding(get:{t.id},set:{picked=$0})){
                    ForEach(Array(r.takes.indices.reversed()),id:\.self){idx in
                        Text("版本 \(idx+1)"+(r.takes[idx].id==r.choice ? " · 当前选片":"")).tag(r.takes[idx].id)
                    }
                }.labelsHidden().fixedSize().accessibilityLabel("候选视频版本")
            }
            if file.available && file.video {
                Button{play=file}label:{
                    GalleryImage(file:file,pixels:1080,fit:true)
                        .frame(maxWidth:.infinity).frame(height:212)
                        .overlay{
                            Image(systemName:"play.fill").font(.title).foregroundStyle(.white)
                                .padding(15).background(.black.opacity(0.62),in:Circle())
                        }.contentShape(Rectangle()).clipShape(RoundedRectangle(cornerRadius:9))
                }.buttonStyle(.plain).accessibilityLabel("播放 "+file.label)
                HStack {
                    Button("播放视频"){play=file}
                    Spacer()
                    GalleryAcceptButton(director:d,studio:s,item:version).id(t.id)
                }
            }else{
                Label("这版视频在本机不可用，请核对下载记录或切换版本。",systemImage:"film").foregroundStyle(gold)
            }
            if let report=t.inspection {
                DisclosureGroup(report.approved ? "本版质检通过":"本版质检记录"){
                    Text(report.reason).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }
            }
        }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:12))
    }

    @ViewBuilder private func evidence(_ shot:Reel) ->some View {
        let frames=d.book.frameChoices(item.episode,item.shot,jobs:s.jobs)
        let history=ShotImageHistory(shot.id,checks:d.book.checks ?? [],excluding:Set(frames.map(\.digest)))
        ForEach(frames){row in picture(.frame(row,item.episode,item.shot))}
        if frames.isEmpty && !item.concern.waiting &&
            (item.concern.group == .frame || shot.status.contains("写作服务返回空内容") || shot.status.contains("写作服务未返回有效选项")) {
            if let latest=history.rows.first {
                let label="最近复核图 · "+ShotImageHistory.label(latest)
                let file=ExhibitAsset(url:latest.file,label:label)
                if file.available {
                    VStack(alignment:.leading,spacing:6) {
                        Label(label,systemImage:"clock").font(.headline)
                        AssetThumbnail(file:file,pixels:1080).frame(height:220)
                            .clipShape(RoundedRectangle(cornerRadius:9))
                        Text("仅作对照。当前没有可直接验收的匹配帧，请先复核。").font(.callout).foregroundStyle(gold)
                    }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:12))
                }else{
                    Text("最近复核图不在本机。请核对下载记录或展开历次质检图。").foregroundStyle(gold)
                }
            }else{
                Text("没有与当前分镜匹配的待验收帧。下方参考图仅用于对照。").font(.callout).foregroundStyle(gold)
            }
        }
        let all=item.concern.assets+shot.refs.filter{!item.concern.assets.contains($0)}
        ForEach(all,id:\.self){id in
            if let row=d.book.assetChoice(id),item.concern.assets.contains(id) || !row.approved && row.current==row.review.file {
                picture(.asset(row))
            }
        }
        if let n=shot.takes.firstIndex(where:{$0.id==picked}) ?? shot.takes.indices.last {
            video(shot,shot.takes[n],n)
        }else if !item.concern.waiting {
            Text("本镜还没有候选视频。").font(.callout).foregroundStyle(.secondary)
        }
        PastShotImages(history:history)
        let refs=all.compactMap{id in d.book.art.first{$0.id==id && $0.kind != "声线"}}
        if !refs.isEmpty {
            VStack(alignment:.leading,spacing:8){
                Label("分镜参考图 · \(refs.count)",systemImage:"rectangle.stack").font(.headline)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:122,maximum:208),spacing:10)],alignment:.leading,spacing:10) {
                    ForEach(refs){a in
                        VStack(alignment:.leading,spacing:4) {
                            if let url=a.image,ExhibitAsset(url:url,label:a.name).available {
                                AssetThumbnail(file:ExhibitAsset(url:url,label:a.name)).frame(height:108)
                                    .clipShape(RoundedRectangle(cornerRadius:7))
                            }else{
                                Text(a.image==nil ? "未绑定":"原图缺失").foregroundStyle(.secondary)
                                    .frame(maxWidth:.infinity).frame(height:108).background(soft,in:RoundedRectangle(cornerRadius:7))
                            }
                            Text(a.kind+" · "+a.name).font(.caption).fixedSize(horizontal:false,vertical:true)
                                .foregroundStyle(item.concern.assets.contains(a.id) ? gold:ink)
                        }
                    }
                }
            }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:12))
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:10){
            if d.book.id==item.bookID,d.book.parts.indices.contains(item.episode),
               d.book.parts[item.episode].shots.indices.contains(item.shot),
               d.book.parts[item.episode].shots[item.shot].id==item.id {
                evidence(d.book.parts[item.episode].shots[item.shot])
            }
        }
        .sheet(item:$choice){ImageDecisionSheet(d:d,s:s,choice:$0)}
        .sheet(item:$play){file in
            VStack(spacing:12) {
                HStack {
                    Text(file.label).font(.headline)
                    Spacer()
                    Button("关闭"){play=nil}.keyboardShortcut(.cancelAction)
                }
                GalleryPlayer(url:file.url,playOnOpen:true).id(file.url)
            }.padding(16)
            .frame(width:min(1080,(NSScreen.main?.visibleFrame.width ?? 1120)-100),
                   height:min(740,(NSScreen.main?.visibleFrame.height ?? 820)-100))
            .background(graphite).preferredColorScheme(.dark)
        }
    }
}
