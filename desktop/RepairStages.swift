import Foundation

extension Reel {
    var relatedJobs:[UUID] {
        let old=takes.compactMap(\.job)+takes.compactMap(\.repairStartJob)
        return old+[job,repairStart?.job].compactMap{$0}+(failedParts ?? [])
    }
    mutating func stopSplit() {
        let ids=[repairStart?.job,job].compactMap{$0}
        failedParts=(failedParts ?? [])+ids
        choice=qcRepair?.originalChoice ?? takes.last?.id
        blockedRepairChoice=choice
        job=nil;qcRepair=nil;repairStart=nil;attempts=0
    }

    var needsRecoveredReview:Bool {
        guard included,job==nil,!accepted,let media,media.inspection==nil,media.job != nil else{return false}
        guard qcRepair==nil,repairStart==nil else{return false}
        return media.recovered==true || status=="已恢复下载" || status=="已下载" || FilmReport.incomplete(status)
    }
    var needsSplitReview:Bool {
        included && job==nil && !accepted && media?.qcRepair?.secondPart==true && media?.inspection==nil
    }
    var needsRepair:Bool {
        guard included,job==nil,!accepted,let report=media?.inspection else{return false}
        return report.verdict=="fail" && !report.defects.isEmpty
    }

    // Divide only at an existing cue. Keep each event in exactly one half.
    func repairCut() -> Int? {
        guard start==0,end>=192,end<=H3Timing.maxFrames,middleGuide==nil,guideID==nil,
              photo==nil,many != false,
              let cues=try? ShotCues.intervals(captureOnly.framePrompt,end:end),cues.count>=2 else{return nil}
        let candidates=cues.dropFirst().map{$0.span.lowerBound}.filter{$0>=96 && end-$0>=96}
        // Prefer the end of the dialogue over cutting mid-reply.
        let speaking=cues.last{cue in
            cue.text.range(of:#"(?i)\b(speaks?|speaking|says?|answers?|replies|lip movement)\b|说话|回答|开口|口型"#,options:.regularExpression) != nil
        }?.span.upperBound
        if let speaking,candidates.contains(speaking) {return speaking}
        if !hasSpeech,let end=ActionEvent.boundary(self,candidates) {return end}
        return candidates.min{abs($0*2-end)<abs($1*2-end)}
    }

    func segment(_ cut:Int,second:Bool)throws->Reel {
        let frame=captureOnly.framePrompt
        let cues=try ShotCues.intervals(frame,end:end)
        guard let initial=cues.first,cues.contains(where:{$0.span.lowerBound==cut}),cut>0,cut<end else{
            throw Issue("分时标记已改变，保留原片，请重新核对拆镜点。")
        }
        let prefix=(frame as NSString).substring(to:initial.marker.location).clean
        let range=second ? cut..<end : 0..<cut
        let motion=cues.filter{range.contains($0.span.lowerBound)}.map { cue -> String in
            let mark=Int((100*Double(cue.span.lowerBound-range.lowerBound)/Double(range.count)).rounded())
            return "[\(mark)%] "+cue.text
        }.joined(separator:" ")
        _=try ShotCues.intervals(motion,end:range.count)
        var part=self
        part.prompt=([second ? "Continue directly from the supplied boundary frame. Preserve the exact people, positions, props and lighting.":prefix,motion]).filter{!$0.isEmpty}.joined(separator:"\n")
        part.start=0;part.end=range.count
        part.takes=[];part.choice=nil;part.repairStart=nil;part.manualOK=nil
        part.camera=nil;part.keepTail=nil;part.beat=nil;part.repair=nil
        part.voice=nil;part.lines=nil;part.caption="";part.speakerID=nil
        part.qcRepair?.secondPart=second
        if second {
            part.firstFrame=nil;part.tail=true;part.autoTail=true
            part.link?.transition="continue"
            part.link?.entry="从参考首帧继续，保持手位和物件归属，不重演前一段。"
        }else{
            part.lastFrame=nil;part.handoff="";part.continuity=nil;part.link?.hook=""
        }
        return part
    }
}

extension Drama {
    // Never edit the shared asset or an explicit per-shot override. Remove whole
    // foreign action clauses, not matching substrings inside a legitimate name.
    func scopedDetail(_ detail:String,for shot:Reel)->String {
        let active=visualAssets(shot).map{$0.name.clean}
        let protected=active+[shot.framePrompt,shot.captureOnly.handoff,shot.link?.entry ?? ""]
        let foreign=art.filter { a in
            guard (a.kind=="道具" || a.kind=="场景"),!shot.refs.contains(a.id) else{return false}
            let name=a.name.clean
            guard name.count>=2,detail.contains(name),!protected.contains(where:{$0.contains(name)}) else{return false}
            let noun=name.replacingOccurrences(of:#"^[一二两三四五六七八九十0-9]+[枚个件张把支只]"#,with:"",options:.regularExpression)
            return noun==name || noun.count<2 || !active.contains(where:{$0.contains(noun)})
        }.map{$0.name.clean}
        guard !foreign.isEmpty else{return detail}
        return detail.components(separatedBy:CharacterSet(charactersIn:"，,；;。\n")).filter{line in
            !foreign.contains(where:line.contains)
        }.filter{!$0.clean.isEmpty}.joined(separator:"，")
    }

    func repairPlan(_ e:Int,_ i:Int,report:Inspection,previous:QualityRepair?,steps:Int?,
                    used:Int,limit:Int,redirected:Bool=false)throws->QualityRepair? {
        guard var plan=QualityRepair(namedRepair(report,e,i),attempt:used+1,steps:steps) else{return nil}
        let shot=parts[e].shots[i]
        if report.defects == [.prop],report.repairPolicy != "manual",
           captureCheck(e,i).decisions.contains(where:{d in !d.kept && art.contains{$0.id==d.asset && $0.kind=="道具"}}) {
            plan.policy="ownership"
        }
        if redirected {plan.withdrewAcceleration=true}
        if previous?.splitAt==nil,used<limit,report.repairPolicy != "manual",report.strategy != "manual",
           report.remedy?.tactic != "manual",let round=nextMotionRound(e,i) {
            plan.motionRound=round
            plan.originalChoice=shot.choice
            return plan
        }
        if smartDispatch,motionRecovery != false,shot.media?.qcRepair?.motionRound==1 {
            guard used<limit else{throw Issue.shot("已达本镜重做上限，未提交 20 步。已保留原片和引导帧。")}
            throw Issue.shot("无法核实上一版的 8 步精准引导、帧号或来源，请复核候选片及参考图。未降级重拍。")
        }
        if previous?.motionRound==2 || shot.media?.qcRepair?.motionRound==2 {
            guard smartDispatch,!shot.hasSpeech,!shot.tail,shot.firstFrame==nil,shot.lastFrame==nil,
                  plan.useTarget,limit-used>=2,let cut=shot.repairCut() else{
                throw Issue.shot("8 步和 20 步精准引导均未通过，请复核关键帧或拆镜。已保留候选片，不再重复生成。")
            }
            plan.splitAt=cut;plan.secondPart=false
            return plan
        }
        let stop=plan.stopReason(after:previous)
        let motion=plan.useTarget
        let recurringMotion=motion && previous?.useTarget==true && previous?.board==false
        let ladderSplit=report.splitRequested==true
        guard previous?.splitAt==nil else{throw Issue.shot("拆镜合成仍未通过质检，已保留全部片段，请核对接点。")}
        if (recurringMotion || ladderSplit) && smartDispatch,let cut=shot.repairCut() {
            guard limit-used>=2 else{throw Issue.shot("拆镜修复需 2 次视频尝试，超出本镜质检重做上限。已保留原片。")}
            plan.splitAt=cut;plan.secondPart=false
        }else if let stop,!(smartDispatch && motion && previous?.useTarget==false && shot.repairCut() != nil) {
            throw Issue.shot("需复核 · "+stop)
        }
        guard used<limit else{throw Issue.shot("已达质检重做上限 · "+plan.label+"，请核对候选片。")}
        if smartDispatch && sceneLock==true && motion && shot.firstFrame==nil && !shot.tail &&
           shot.guideID==nil && shot.photo==nil && shot.many != false,
           let (n,j)=previousIndex(e,i),n==e,continuitySource(e,i) != nil,shot.link?.transition != "match",
           parts[e].shots[j].job==nil,acceptedShot(e,j),fresh(e,j),
           Set(identity(parts[e].shots[j]).map(\.id))==Set(identity(shot).map(\.id)),
           pictures(shot).count<=8 {
            plan.anchorEntry=true
        }
        return plan
    }

    // A temporary working copy lets the two paid submissions share the parent's
    // ID, edit, audio and budget. The actual chapter is never renumbered.
    func renderStage(_ e:Int,_ i:Int)throws->(Drama,Int) {
        let source=parts[e].shots[i]
        guard let fix=source.qcRepair,fix.splitAt != nil || fix.anchorEntry==true else{
            guard let plan=rehearsed(e,i) else{return (self,i)}
            var copy=self
            copy.parts[e].shots[i]=plan.shot
            return (copy,i)
        }
        var view=self,first=source
        if fix.anchorEntry==true {
            guard sceneLock==true,smartDispatch,source.firstFrame==nil,let (n,j)=previousIndex(e,i),n==e,continuitySource(e,i) != nil,
                  Set(identity(parts[n].shots[j]).map(\.id))==Set(identity(source).map(\.id)),
                  source.link?.transition != "match",parts[n].shots[j].job==nil,fresh(n,j),acceptedShot(n,j) else{
                throw Issue("修复首帧依赖的上镜已变化，请重新核对接续。")
            }
            first.tail=true;first.autoTail=true
        }
        guard let cut=fix.splitAt else {
            view.parts[e].shots[i]=first
            return (view,i)
        }
        guard smartDispatch else{throw Issue("请开启智能调度后继续拆镜修复。")}
        let second=fix.secondPart==true
        first=try first.segment(cut,second:false)
        if second {
            guard let take=source.repairStart,take.inspection?.approved==true,
                  take.checkedJoin==reviewKey(e,i),take.signature==fingerprint(e,i),
                  FileManager.default.fileExists(atPath:take.url.path) else{
                throw Issue("拆镜前段缺失或镜头设置已变，已暂停，待核对原任务。")
            }
            first.id=take.id;first.job=nil
            view.parts[e].shots[i]=try source.segment(cut,second:true)
            view.parts[e].shots.insert(first,at:i)
            first.takes=[take];first.choice=take.id
            view.parts[e].shots[i]=first
            view.parts[e].shots[i].takes[0].signature=view.fingerprint(e,i)
        }else{
            view.parts[e].shots[i]=first
        }
        return (view,second ? i+1:i)
    }
}

@MainActor extension Director {
    func checkRepairBudget(_ e:Int,_ count:Int)throws {
        guard (remaining ?? count)>=count,
              book.cap==0 || book.parts.reduce(0,{$0+$1.spent})+count<=book.cap,
              book.perChapter==0 || book.parts[e].spent+count<=book.perChapter else{
            throw Issue("修复需要 \(count) 次视频尝试，剩余额度不足。已保留候选片和回执。")
        }
    }

    func queueQualityRepair(_ e:Int,_ i:Int,_ report:Inspection,previous:QualityRepair?,
                            steps:Int?,used:Int,limit:Int,redirected:Bool=false)throws->Bool {
        guard !stop,!Task.isCancelled,Recovery.shared.enabled else{return false}
        if report.repairPolicy=="manual" {throw Issue.shot("无法安全自动修改，请核对候选片 · "+report.reason)}
        guard let fix=try book.repairPlan(e,i,report:report,previous:previous,steps:steps,
                                         used:used,limit:limit,redirected:redirected) else{return false}
        try book.validateRemedy(fix,e,i)
        let cost=fix.splitAt==nil ? 1:2
        try checkRepairBudget(e,cost)
        var draft=book
        draft.parts[e].shots[i].queueRepair(fix)
        let (view,index)=try draft.renderStage(e,i)
        let check=view.captureCheck(e,index)
        if let reason=check.blockers.first {throw Issue.shot("修复预检 · "+reason)}
        try view.checkIdentity(view.parts[e].shots[index])
        if let cut=fix.splitAt {
            let second=try draft.parts[e].shots[i].segment(cut,second:true)
            try draft.checkIdentity(second)
            _=try ShotCues.render(second.framePrompt,assets:draft.visualAssets(second),refs:[],offset:1,end:second.end)
        }
        book=draft
        try save()
        let next=fix.splitAt.map{"按动作拆为两段 · 分界第 \($0) 帧"} ?? view.dispatch(e,index).reason
        Recovery.shared.note("第 \(e+1) 集第 \(i+1) 镜",fix.heading,next,fix.attempt)
        return true
    }

    // Keep the first receipt on the parent until its own QC succeeds. Pausing
    // during either download or review therefore cannot submit the first half twice.
    func receiveStart(_ s:Studio,_ e:Int,_ i:Int,_ input:Take)async throws {
        var take=input
        let (snapshot,index)=try book.renderStage(e,i)
        var working=snapshot
        take.signature=working.fingerprint(e,index)
        working.parts[e].shots[index].takes=[take]
        working.parts[e].shots[index].choice=take.id
        let (report,_)=try await assess(s,working,e,index,board:nil,parent:i)
        take.signature=input.signature;take.inspection=report
        guard !s.pause,!stop,!Task.isCancelled else{throw CancellationError()}
        var shot=book.parts[e].shots[i]
        guard shot.job==take.job,var fix=shot.qcRepair,fix.splitAt != nil,
              fix.secondPart != true else{throw Issue("拆镜记录已变化，请核对原任务")}
        guard report.approved else{
            if report.verdict=="fail" {
                shot.stopSplit()
                book.parts[e].shots[i]=shot
            }
            throw Issue.shot("拆镜前段未通过，已保留文件和任务号，未提交后段。"+report.reason)
        }
        take.checkedJoin=book.reviewKey(e,i)
        fix.attempt+=1;fix.secondPart=true
        shot.repairStart=take;shot.job=nil;shot.qcRepair=fix;shot.attempts=0
        shot.status="拆镜前段已验收 · 后段将使用前段最后一帧"
        book.parts[e].shots[i]=shot
        try save()
        Recovery.shared.note("第 \(e+1) 集第 \(i+1) 镜","拆镜前段已通过","接续后段",fix.attempt)
    }
    func joinedRepair(_ e:Int,_ i:Int,_ last:Take)async throws->Take {
        let shot=book.parts[e].shots[i]
        guard let start=shot.repairStart,let cut=last.qcRepair?.splitAt,
              start.signature==last.signature,start.inspection?.approved==true,start.checkedJoin==book.reviewKey(e,i),
              last.signature==book.fingerprint(e,i) else{throw Issue("拆镜接点已变化，保留两个片段，未合成。")}
        var combined=last
        let folder=book.directory
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        combined.url=folder.appendingPathComponent("接镜-"+combined.id.uuidString+".mp4")
        combined.repairStartJob=start.job;combined.availableFrames=shot.end
        try await Film.joinRepair(start.url,last.url,cut:cut,end:shot.end,width:book.width,destination:combined.url)
        guard book.parts[e].shots[i]==shot else{throw Issue("分镜已变化，拆镜素材已保留。")}
        return combined
    }
}


// A failed local verdict can hold an entire chain, but never an unrelated cut.
// This is deliberately independent of the optional tail-frame optimizer.
extension Drama {
    mutating func prepareOneVersion(_ e:Int,_ i:Int) {
        let r=parts[e].shots[i]
        guard smartDispatch,boards,r.qcRepair==nil,r.firstFrame==nil,r.lastFrame==nil,r.middleGuide==nil,
              r.guideID==nil,r.photo==nil,r.many != false,!r.tail,!ScreenReplay.requested(r.framePrompt),
              dispatch(e,i).mode=="参考图视频",dispatch(e,i).target==nil else{return}
        if motionRepair(e,i,signature:fingerprint(e,i)) != nil {return}
        let images=pictures(r).filter{$0.image != nil}
        guard images.count>=2,identity(r).allSatisfy({actor in images.contains{$0.id==actor.id}}) else{return}
        boards=false
    }

    func waitingForShot(_ e:Int,_ i:Int,held:Set<UUID>)->(Int,Int)? {
        let shot=parts[e].shots[i]
        guard shot.job==nil,let (n,j)=previousIndex(e,i) else{return nil}
        let prev=parts[n].shots[j]
        let link=shot.link?.transition ?? ""
        let depends=ScreenReplay.requested(shot.framePrompt) || shot.tail || shot.qcRepair?.anchorEntry==true || ["match","continue"].contains(link) ||
            (n==e && sameSet(e,j,i)) || continuitySource(e,i) != nil
        guard depends else{return nil}
        if held.contains(prev.id) {return (n,j)}
        if prev.job != nil || prev.isHeldShot || (prev.media?.inspection != nil && !acceptedShot(n,j)) {
            return (n,j)
        }
        return nil
    }

    // 上游暂缓或回执未确认时的降级开拍：同一场景连续性与系统自动接尾帧可改为参考图/首帧独立开拍，
    // 不再让整条同场链等待上游修复；人工尾帧、match/continue 硬接、屏幕回放和修复锚点仍必须等上游。
    func waitingFallback(_ e:Int,_ i:Int)->Bool {
        guard parts.indices.contains(e),parts[e].shots.indices.contains(i) else{return false}
        let shot=parts[e].shots[i]
        guard shot.job==nil else{return false}
        let link=shot.link?.transition ?? ""
        guard !ScreenReplay.requested(shot.framePrompt),shot.qcRepair?.anchorEntry != true,
              !["match","continue"].contains(link) else{return false}
        if shot.tail {return shot.autoTail == true}
        guard let (n,j)=previousIndex(e,i) else{return false}
        return (n==e && sameSet(e,j,i)) || continuitySource(e,i) != nil
    }
}
extension Reel {
    // A rejected frame clears qcRepair so it cannot be submitted as an
    // active plan. The last failed job still records the actual input and
    // spent attempts. Preserve that budget when the same batch is resumed.
    func exhaustedGuide(_ jobs:[Project],limit:Int,key:@autoclosure ()->String)->Bool {
        guard job==nil,qcRepair==nil,repairStart==nil,!accepted,
              let last=repairAudit?.last,!last.passed,last.round>=limit,
              ["首帧","中间帧","尾帧"].contains(last.stage),
              status.hasPrefix("暂缓质检 · "+last.stage+"已达质检重做上限"),
              let failed=jobs.first(where:{$0.id==last.job}),
              failed.receipt==nil,!failed.completed,
              (failed.qcRepair?.attempt ?? 0)==last.round,
              failed.directorKey==key() else{return false}
        return true
    }

    var isHeldShot:Bool {
        job==nil && !accepted && (status.hasPrefix("暂缓质检") || status.hasPrefix("暂缓处理") || status.hasPrefix("等待接镜") || ShotConcern.resumeStatus(status)==ShotConcern.pausedReview || media?.inspection != nil || needsRepair || blockedRepairChoice != nil && blockedRepairChoice==choice)
    }
}

extension Drama {
    // Normalize only the classifier in free prose. A tagged asset, number,
    // outfit or second group must never be silently rebound to another ID.
    func namedRepair(_ report:Inspection,_ e:Int,_ i:Int)->Inspection {
        guard let fix=report.remedy else{return report}
        let shot=parts[e].shots[i]
        let groups=visualAssets(shot).filter(\.groupRole)
        guard groups.count==1,let name=groups.first?.name,
              let mark=name.range(of:#"^[二两三四五六七八九十百零一0-9]+[名位](?=.{2,}$)"#,options:.regularExpression)
        else{return report}
        let classifier=name.index(before:mark.upperBound)
        let other=String(name[..<classifier])+(name[classifier]=="名" ? "位":"名")+String(name[mark.upperBound...])
        let text=[fix.still,fix.motion,report.correction].joined(separator:"\n")
        guard text.contains(other),!shot.framePrompt.contains(other),
              !["另","新增","增加","第二组","两组","另一队","两队","额外","@["+other,"｜"+other,other+"·"].contains(where:text.contains),
              !art.contains(where:{$0.name != other && $0.name.contains(other) && text.contains($0.name)}) else{return report}
        let pattern="(?<![一二两三四五六七八九十百零0-9])"+NSRegularExpression.escapedPattern(for:other)
        func normalized(_ input:String)->String {
            input.replacingOccurrences(of:pattern,with:NSRegularExpression.escapedTemplate(for:name),options:.regularExpression)
        }
        var result=report
        result.correction=normalized(report.correction)
        result.remedy=ShotRemedy(tactic:fix.tactic,still:normalized(fix.still),motion:normalized(fix.motion),region:fix.region)
        return result
    }
    func validateRemedy(_ plan:QualityRepair,_ e:Int,_ i:Int)throws {
        guard let fix=plan.remedy else{return}
        let shot=parts[e].shots[i]
        let text=fix.still+" "+fix.motion
        for asset in visualAssets(shot) where asset.kind=="道具" {
            if let count=asset.objectCount,let conflict=asset.conflictingQuantity(text,expected:count) {
                throw Issue.shot("修复预检 · "+asset.name+" 数量应为 \(count)，修复方案出现「"+conflict+"」，已暂停本镜")
            }
        }
        let names=Set(visualAssets(shot).map(\.name))
        for a in art where a.kind=="角色" && a.name.count>=2 && !names.contains(a.name) && text.contains(a.name) && !shot.framePrompt.contains(a.name) {
            throw Issue.shot("修复预检 · 方案引入未绑定角色 "+a.name)
        }
        let next=plan.board ? fix.still:fix.motion
        if plan.motionRound==nil,plan.attempt>1,!next.isEmpty,shot.repairAudit?.suffix(6).contains(where:{
            !$0.passed && (($0.stage != "视频")==plan.board) && $0.change.clean==next.clean
        })==true {
            throw Issue.shot("修复预检 · 与上次失败的指令相同，已保留素材并停止重复提交")
        }
    }
}

extension Director {
    var singleRepairLimit:Int {Recovery.shared.enabled ? min(4,max(0,options.repairs)):0}
    var singleRepairNotice:String {
        singleRepairLimit==0 ? "只质检，不自动重做。":"首帧、中间帧、尾帧与视频共用最多 \(singleRepairLimit) 次质检重做，拆镜占两次。修复会增加模型和优云费用。"
    }
    func shootOne(_ s:Studio,_ request:SingleCapture,limit:Int,oneVersion:Bool=false)async throws {
        let rows=try request.rows(book)
        let saved=confirmedRepairs,prior=remaining
        if oneVersion {
            guard oneVersionShot==nil,remaining==nil,resumingBoard==nil,request.shot.qcRepair==nil || request.resume != nil,!request.shot.accepted else{
                throw Issue("镜头已有修复计划或已验收，请核对后再试修。")
            }
            if let retry=request.retry {
                try retry.require(book.motionRepair(request.e,request.i,signature:book.fingerprint(request.e,request.i)))
            }
            oneVersionRetry=request.retry
            remaining=1
            oneVersionShot=request.shot.id
            resumingBoard=request.resume
        }else if request.resume != nil {throw Issue("首帧续检只允许单版试修。") }
        confirmedRepairs=oneVersion ? 0:min(singleRepairLimit,limit)
        defer{
            confirmedRepairs=saved
            if oneVersion {oneVersionShot=nil;oneVersionRetry=nil;resumingBoard=nil;remaining=prior}
        }
        try await shootBatch(s,rows:rows,inspect:true,single:true)
    }

    // A different wording cannot release a dependency or buy two renders
    // with a single attempt. Don't send these issues to the writing service.
    func checkRepairScope(_ e:Int,_ i:Int,_ report:Inspection,board:Bool,
                          previous:QualityRepair?,remaining:Int)throws {
        var snapshot=book
        snapshot.parts[e].shots[i].job=nil
        let row=snapshot.parts[e].shots[i]
        if let (a,b)=snapshot.waitingForShot(e,i,held:[]),row.tail || !snapshot.waitingFallback(e,i) {
            throw Issue.shot("等待接镜 · 第 \(a+1) 集第 \(b+1) 镜通过后续拍，保留本镜修复机会")
        }
        guard !board else{return}
        if previous?.splitAt != nil {throw Issue.shot("拆镜合成仍未通过质检，已保留全部片段，请核对接点。")}
        let motion=report.defects.contains(.action) || report.defects.contains(.continuity)
        let repeated=motion && previous?.board==false && previous?.useTarget==true
        if remaining<2,snapshot.nextMotionRound(e,i)==nil,snapshot.smartDispatch,(repeated || report.splitRequested==true),row.repairCut() != nil {
            throw Issue.shot("拆镜修复需要两段视频，本次只剩一次机会。已保留原片，未提交生成。")
        }
    }

    // Never charge a render to test a repair that already fails local gates.
    // Mirror queueRepair on a copy, including original frame and split timing.
    func screenAdvice(_ report:Inspection,_ e:Int,_ i:Int,job:Project,board:Bool,
                      previous:QualityRepair?,used:Int,limit:Int)throws->Inspection {
        let checked=book.namedRepair(report,e,i)
        let plan:QualityRepair?
        if board {
            var fix=QualityRepair(checked,attempt:used+1,steps:nil,board:true)
            if let why=fix?.stopReason(after:previous) {throw Issue.shot(why)}
            fix?.rejectedStage=job.dispatchInfo?.draw
            if job.drawsMiddle {
                let row=book.parts[e].shots[i]
                try job.validateMiddleBinding()
                _=try GuideInstant(row,.middle,index:job.middleGuide?.index)
                fix?.rejectedIndex=job.middleGuide?.index
                fix?.rejectedTimeline=Evo.hash(row.captureOnly.framePrompt+String(row.end))
            }
            plan=fix
        }else{
            plan=try book.repairPlan(e,i,report:checked,previous:previous,steps:job.renderedSteps,used:used,limit:limit)
        }
        guard let plan else{throw Issue.shot("没有可执行的修复方案")}
        try book.validateRemedy(plan,e,i)
        var draft=book
        draft.parts[e].shots[i].queueRepair(plan)
        let (view,index)=try draft.renderStage(e,i)
        if let why=view.captureCheck(e,index).blockers.first {throw Issue.shot(why)}
        try view.checkIdentity(view.parts[e].shots[index])
        try draft.requireJointPass(e,i)
        return checked
    }

    // Prefer the structured remedy from the visual reviewer. A text-only
    // follow-up may refine the plan, never the verdict or the attempt budget.
    func repairAdvice(_ s:Studio,_ e:Int,_ i:Int,_ report:Inspection,job:Project?,stage:String,
                      previous:QualityRepair?,used:Int,limit:Int)async throws->Inspection {
        let board=stage != "视频"
        guard used<limit,Recovery.shared.enabled,report.verdict=="fail",!report.defects.isEmpty,
              report.repairPolicy != "manual",report.remedy?.tactic != "manual",
              report.strategy != "manual",let job,job.screenReplay==nil else{return report}
        try checkRepairScope(e,i,report,board:board,previous:previous,remaining:limit-used)
        var initialProblem=""
        let displayConflict=board ? nil:book.parts[e].shots[i].liveDisplayConflict
        if displayConflict==nil,let remedy=report.remedy,!(previous?.board==board && previous?.remedy?.tactic==remedy.tactic) {
            do {return try screenAdvice(report,e,i,job:job,board:board,previous:previous,used:used,limit:limit)}
            catch {initialProblem=error.localizedDescription}
        }
        #if TESTING
        guard s.testBlocking else{return report}
        #endif
        let (service,model)=try critic(s)
        let snapshot=book,r=book.parts[e].shots[i]
        let delivered=job.workflowCalls?.compactMap(\.delivery).last(where:{$0.isVideo != board})
        let text=delivered?.text ?? (board ? job.dispatchInfo?.text:nil) ?? r.framePrompt
        var input=book.repairBrief(e,i,report:report,stage:stage,sent:text)
        if let negative=delivered?.negative ?? (board ? job.stillQwen?.negative:nil) {input["实际负面提示词"]=negative}
        if let draw=job.dispatchInfo?.draw,board {
            let point=try GuideInstant(r,draw,index:job.middleGuide?.index)
            input["实际绘制时刻"]=point.review(draw,shot:r,assets:book.visualAssets(r))
            if let layout=job.dispatchInfo?.layout {
                input["站位与服饰"]=layout.people.map{["姓名":$0.name,"服饰":$0.outfit]}
            }
        }
        if !initialProblem.isEmpty {
            input["前案预检失败原因"]=initialProblem
            input["前案待纠正指令"]=[report.remedy?.still ?? "",report.remedy?.motion ?? ""]
        }
        let audits=r.repairAudit ?? []
        let sameStage=audits.filter{$0.stage==stage}
        let suspects=RepairLadder.suspectAssets(book,e,i,defects:report.defects,evidence:report.reason)
        // 拆镜只在视频修复里执行；引导帧阶段传入可拆会被硬闸门拦成人工，改走精简分镜。
        let splitApplies = !board && book.smartDispatch && RepairLadder.splitAvailable(r)
        let ladder=RepairLadder.decide(report:report,stage:stage,board:board,audits:audits,used:used,limit:limit,
            previousTactics:Set([previous?.remedy?.tactic].compactMap{$0}),suspectAssets:suspects.map(\.id),
            splitAvailable:splitApplies,
            failures:audits.filter{!$0.passed}.count,
            simplifyAvailable:ShotSimplify.available(r,enabled:book.retry),
            feasibility:ShotPlanning.review(book,e,i),
            bonus:LearningLoop.bonus(audits:sameStage))
        input["修复阶梯"]=ladder.label
        input["建议策略顺序"]=LearningLoop.guidance(audits:sameStage,defects:report.defects,board:board)
        if !suspects.isEmpty {
            input["待核查参考图"]=suspects.map(\.name)
            input["资产处理约束"]="先核查这些参考图是否与设定一致；系统生成且未锁定的参考图可列入调整，锁定或手工图不得改动。"
        }
        // 4.50.1：阶梯结论先过硬闸门；只有明确可执行的策略或拆镜才继续提交。
        switch RepairLadder.enforce(ladder,suspectNames:suspects.map(\.name),splitApplies:splitApplies) {
        case .remedy(let tactic):
            input["本轮优先策略"]=RepairLadder.tacticLabel(tactic)
        case .split:
            var updated=report
            updated.splitRequested=true
            return updated
        case .simplify(let why):
            throw ShotSimplifyRequested(reason:why,feasibility:ShotPlanning.review(book,e,i))
        case .block(let why):
            throw Issue.shot(why)
        }
        let rules="你是分镜修复员。只返回 JSON 对象，根字段为 remedy。质检结论不可改动。以当前送绘时刻为准，保护已正确的动作、角色和道具。对照送达的正负提示、指定时刻、参考图和失败记录，找出具体冲突。只改冲突项，检查画外肢体、发饰位置、数量及归属。预检失败要针对反馈更换办法。没有图像坐标依据，不能选择 patch。"+ShotRemedy.contract
        message="第 \(e+1) 集第 \(i+1) 镜 · DeepSeek 分析"+stage+" · 修复 \(used+1)/\(limit)"
        s.shotBatch?.label=message
        var comparisons=[Obj]()
        if book.smartDispatch {
            let history=ShotEvidence.repairOnly(book,e,i,job:job,jobs:s.jobs,stage:stage)
            input["仅供选择修复策略的对照"]=history.notes
            comparisons=try await history.comparisons()
            guard !Task.isCancelled,!stop,!s.pause,book==snapshot,s.model==model,Recovery.shared.enabled else{throw CancellationError()}
        }
        input["本轮允许的 tactic"]=RemedyRetry.choices(report,board:board)
        input["本轮字段要求"]=board ? "still 只写当前静帧，motion 填空字符串。":"still 写起始构图，motion 写后续的动作与收势。"
        var payload=input
        var rejected=""
        let samples=comparisons
        for pass in 0..<2 {
            let result=try await s.duringAssetRepair {
                try await service.writingReply(model:model,rules:rules,input:payload,comparisons:samples)
            }
            guard !Task.isCancelled,!stop,!s.pause,book==snapshot,s.model==model,Recovery.shared.enabled else{throw CancellationError()}
            if let parsed=RemedyRetry.usable(result,report:report,board:board) {
                var proposed=report
                proposed.remedy=parsed
                if parsed.tactic=="manual" {return proposed}
                do {return try screenAdvice(proposed,e,i,job:job,board:board,previous:previous,used:used,limit:limit)}
                catch {
                    rejected=error.localizedDescription
                    input["前案待纠正指令"]=[parsed.still,parsed.motion]
                    input["前案预检失败原因"]=rejected
                }
            }else{rejected=RemedyRetry.diagnosis(result,report:report,board:board)}
            if pass==0 {
                payload=RemedyRetry.correctionInput(input)
                payload["上次未通过字段"]=rejected
            }
        }
        throw Issue.shot(stage+"修复方案预检未通过 · "+rejected+"。已复检两轮，未重复提交生成。"+report.reason)
    }
}
extension Drama {
    func repairBrief(_ e:Int,_ i:Int,report:Inspection,stage:String,sent:String)->Obj {
        let r=parts[e].shots[i]
        let assets=visualAssets(r).map{a -> Obj in
            ["名称":a.name,"类型":a.kind,"设定":r.forThisShot(a).detail,"数量":a.objectCount.map(String.init) ?? "依分镜"]
        }
        let past=(r.repairAudit ?? []).suffix(5).map{["阶段":$0.stage,"方法":$0.method,"上次改动":$0.change,"结果":String($0.reason.prefix(500))]}
        var brief:Obj=["阶段":stage,"本镜":r.framePrompt,"实际送绘或本地计划":sent,"绑定资产":assets,"质检":report.reason,
                "通用修复要求":RepairNote.instruction(report.reason,extra:report.correction),
                "缺陷":report.defects.map(\.rawValue),"修正建议":report.correction,"历史":past,"画风":look(r)]
        if let advice=report.stagingAdvice {brief["走位与道具核对"]=advice}
        if stage=="视频",let note=r.liveDisplayConflict {
            brief["实时屏幕专项"]=note+" 保留原有对白、说话人和必要的动作顺序。区分现场与屏内裁切特写，禁止把现场也推成特写。无法用现有分镜修复时明确说明，不重复上次方案。"
        }
        return brief
    }
}

// 修复阶梯判定需要精简分镜：由拍摄循环捕获，改写成功后本镜从头重拍。
struct ShotSimplifyRequested:LocalizedError {
    let reason:String
    let feasibility:ShotFeasibility
    var errorDescription:String? {"建议精简分镜 · "+reason}
}
