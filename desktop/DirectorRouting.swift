import Foundation
import CryptoKit

// DeepSeek can propose only view codes and an existing cue. File names,
// workflow nodes, model selection and sampling budgets never come from it.
struct BlockingPlan:Codable,Equatable {
    struct Role:Codable,Equatable {
        let actor:Int
        let views:[String]
        let evidence:String
    }
    struct Answer:Codable,Equatable {
        let shot:Int
        let roles:[Role]
        let guide:String
        let cue:Int
        let confidence:Int
    }
    let key:String
    let model:String
    let actors:[UUID]
    let answer:Answer
    static let angles:[String:PortraitView]=["left45":.left,"right45":.right,"profile":.profile,"back":.rear,"close":.close]
    func views(_ id:UUID)->[String]? {
        guard let i=actors.firstIndex(of:id) else{return nil}
        return answer.roles.first{$0.actor==i+1}?.views
    }
    static let instructions="""
    你是影视走位导演。只分析 shots 中每个本镜的可见角度和动作，不改剧本。按编号完整返回 JSON
    {"plans":[{"shot":1,"roles":[{"actor":1,"views":["front"],"evidence":"照抄本镜中的动作短语"}],"guide":"none","cue":0,"confidence":95}]}。
    plans 数组长度必须等于输入 shots 数量，shot 为输入给定的数字，禁止字符串编号。roles 为数组，views 为字符串数组。confidence 必须为百分制整数，不能用0到1小数。每镜每个 actor 恰好一次，按该镜 actors 的 1 起始编号。evidence 必须逐字复制 visual 中一段连续原文，保留标点、空格及英文，不翻译、不改写，最多80字，不写推测。confidence 为整数0到100。判断不清时低于80。entry 是上镜接点，exit 是收势，不提前加入下一镜事件。
    每人 views 按出现顺序列出1至3种不同的必需角度。front 正面，left45 左前，right45 右前，profile 左侧脸，back 背面，close 面部特写。右侧面用 right45 近似。只按相机实际看见的角度，不按画面位置、移动方向或动作主观视角。避免无根据的多视图。每个角色独立判断。
    示例：面朝镜头从画左平移至右，镜头平移跟随，仅 front；正面转身背对镜头，front,back；背影跟拍未转身，仅 back；人物不动但摄影机从正面绕至背面，front,back；A转身背对镜头而B保持正面，A用front,back，B只用front；只有脸部大特写用close；只有画面右方出现，不能据此选right45。
    guide 选 none（普通对白、平移）、opening（复杂初始构图或需要明确动作起势）、ending（有上镜接续且有明确终点）、middle（多人换位、交手、遮挡、道具易手等最关键动作有明确时间区间）。只有 middle 才能给 cue，取 cues 中对应的序号，至少有2段，禁止自创时间，其余填0。先核对角色名字、站位与相机变化，再输出。
    """
}

struct BlockingInput {
    let key:String,visual:String
    let actors:[UUID]
    let payload:Obj
    let cues:[ShotCues.Interval]
    let start:Int,end:Int
    func checked(_ a:BlockingPlan.Answer,model:String)throws->BlockingPlan {
        guard (80...100).contains(a.confidence) else{throw Issue("判断把握不足")}
        guard !actors.isEmpty,a.roles.count==actors.count,
              Set(a.roles.map(\.actor))==Set(1...actors.count) else{throw Issue("角色编号或数量错误")}
        for role in a.roles {
            let v=role.views
            guard (1...3).contains(v.count),Set(v).count==v.count,
                  v.allSatisfy({$0=="front" || BlockingPlan.angles[$0] != nil}) else{throw Issue("无效视角")}
            guard !role.evidence.clean.isEmpty,role.evidence.count<=80,visual.contains(role.evidence) else{throw Issue("动作原文不匹配")}
        }
        if a.guide=="middle" {
            guard actors.count>=2,cues.count>=2,a.cue>0,a.cue<=cues.count else{throw Issue("缺少有效的多人动作区间")}
            let span=cues[a.cue-1].span,mid=(span.lowerBound+span.upperBound)/2
            guard mid>start+12,mid<end-13 else{throw Issue("站位帧过于接近首尾")}
        } else if !["none","opening","ending"].contains(a.guide) || a.cue != 0 {throw Issue("引导类型或时间不合法")}
        return BlockingPlan(key:key,model:model,actors:actors,answer:a)
    }
}

extension Drama {
    func blockingInput(_ r:Reel)->BlockingInput? {
        guard smartDispatch,r.guideID==nil,r.firstFrame==nil,r.photo==nil,r.many != false,
              !r.tail || r.autoTail==true,r.qcRepair==nil else{return nil}
        let cast=identity(r)
        let visual=r.captureOnly.framePrompt.clean
        guard !cast.isEmpty,cast.count<=9,!visual.isEmpty else{return nil}
        let cues=(try? ShotCues.intervals(visual,end:r.end)) ?? []
        let actors=cast.map(\.id)
        let list:[Obj]=cast.enumerated().map{["actor":$0.offset+1,"name":$0.element.name]}
        let timing:[Obj]=cues.enumerated().map{["cue":$0.offset+1,"text":$0.element.text]}
        let payload:Obj=["actors":list,"visual":visual,"cues":timing,"scene":r.scene,"entry":r.link?.entry ?? "",
                         "exit":r.continuity?.line ?? "","camera":r.beat?.scale ?? "","axis":r.beat?.axis ?? "",
                         "priorFrame":r.tail,"start":r.start,"end":r.end]
        guard let data=try? json(payload) else{return nil}
        let key=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        return BlockingInput(key:key,visual:visual,actors:actors,payload:payload,cues:cues,start:r.start,end:r.end)
    }
    func decision(_ r:Reel)->BlockingPlan? {
        guard let plan=r.blocking,let input=blockingInput(r),plan.actors==input.actors,plan.key==input.key else{return nil}
        return try? input.checked(plan.answer,model:plan.model)
    }
    func station(_ r:Reel,edition:Int?=nil)->ShotCues.Interval? {
        if let repair=r.qcRepair,repair.rejectedStage == .middle,let index=repair.rejectedIndex {
            let source=r.captureOnly
            guard repair.rejectedTimeline==Evo.hash(source.framePrompt+String(source.end)),
                  let cues=try? ShotCues.intervals(source.framePrompt,end:source.end) else{return nil}
            return cues.first{$0.span.contains(index) && ($0.span.lowerBound+$0.span.upperBound)/2==index}
        }
        guard let a=decision(r)?.answer else{
            if (edition ?? flowEdition)>=5,let contact=r.transferCue {return contact}
            return r.crossingCue
        }
        guard a.guide=="middle",let input=blockingInput(r) else{return nil}
        return input.cues[a.cue-1]
    }
    func routeLabel(_ r:Reel)->String {
        guard let plan=decision(r) else{return smartDispatch ? "本地预案":"手动设置"}
        let choices=identity(r).map{actor in
            let views=plan.views(actor.id) ?? []
            let names=views.map{BlockingPlan.angles[$0]?.rawValue ?? "正面"}
            return actor.name+" "+names.joined(separator:"＋")
        }
        return "DeepSeek 建议 · "+choices.joined(separator:"，")
    }
}

extension Client {
    func analyzeBlocking(_ inputs:[BlockingInput],model:String,feedback:String="")async throws->([Int:BlockingPlan],[String]) {
        let rows=inputs.enumerated().map{n,row -> Obj in var data=row.payload;data["shot"]=n+1;return data}
        let reply=try await writingReply(model:model,rules:BlockingPlan.instructions,input:["shots":rows,"retry":feedback])
        guard let answers=reply["plans"] as? [Obj] else{throw InvalidWriting("缺少走位调度表")}
        let grouped=ShotReplyIDs.group(answers,field:"shot")
        var result=[Int:BlockingPlan](),diagnostics=[String]()
        for (n,input) in inputs.enumerated() {
            let matching=grouped[n+1] ?? []
            guard matching.count==1 else{diagnostics.append("镜号缺失或重复");continue}
            do {
                let a=try JSONDecoder().decode(BlockingPlan.Answer.self,from:json(matching[0]))
                result[n]=try input.checked(a,model:model)
                diagnostics.append("已核验")
            } catch let problem as Issue {diagnostics.append(problem.text)}
              catch {diagnostics.append("字段结构错误")}
        }
        return (result,diagnostics)
    }
    // Limit parallelism to two small read-only requests. Never send the project,
    // submit cloud work, mutate the book or advance a repair budget from here.
    typealias RouteResult = (plans:[Int:BlockingPlan],diagnostics:[String])
    func routeGroup(_ inputs:[BlockingInput],model:String,feedback:String)async -> RouteResult? {
        guard !inputs.isEmpty else{return ([:],[])}
        guard !Task.isCancelled else{return nil}
        do {return try await analyzeBlocking(inputs,model:model,feedback:feedback)}
        catch is InvalidWriting {return ([:],Array(repeating:"缺少有效走位表",count:inputs.count))}
        catch {return nil}
    }
    func proposeBlocking(_ inputs:[BlockingInput],model:String,feedback:String="")async throws->[Int:BlockingPlan] {
        try await analyzeBlocking(inputs,model:model,feedback:feedback).0
    }
}

@MainActor extension Director {
    func routeWithWriter(_ s:Studio,_ rows:[(Int,Int)])async throws {
        jointAttempts.removeAll()
        guard book.smartDispatch,let writer=try? s.unifiedWriter() else{return}
        #if TESTING
        guard let service=s.testWriter,s.testBlocking else{return}
        #else
        let service=writer.client
        #endif
        let id=book.id
        if book.retry && Recovery.shared.enabled {
            for (e,i) in rows {
                guard book.id==id,!stop,!s.pause,!Task.isCancelled else{return}
                guard JointRepairCase(book,e,i) != nil else{continue}
                do {message=try await jointRepair(s,e,i)}
                catch is CancellationError {throw CancellationError()}
                catch {message="联合修复未采用 · "+error.localizedDescription}
            }
        }
        var pending=[(Int,Int,UUID,BlockingInput)]()
        for (e,i) in rows {
            let r=book.parts[e].shots[i]
            guard r.job==nil,r.included,book.retryBinding(e,i)==nil,book.captureCheck(e,i).blockers.isEmpty,book.decision(r)?.model != writer.model,let input=book.blockingInput(r) else{continue}
            pending.append((e,i,r.id,input))
        }
        guard !pending.isEmpty else{return}
        var misses=[UUID:String]()
        func current()->Bool {
            !stop && !s.pause && !Task.isCancelled && book.id==id && book.smartDispatch && s.model==writer.model
        }
        typealias Row=(Int,Int,UUID,BlockingInput)
        func feedback(_ group:[Row])->String {
            guard let first=group.first else{return ""}
            let failures=group.enumerated().compactMap { n,row in
                misses[row.2].map{"本次编号 \(n+1) 上次未通过，\($0)"}
            }
            let retry=failures.isEmpty ? "":failures.joined(separator:"。")+"。逐人核对原文证据、视角和区间编号，不确定时保留低置信度。"
            return retry+Evo.instruction(.route,book,first.2.uuidString)
        }
        for round in 0...1 {
            let jobs=pending
            pending=[]
            for offset in stride(from:0,to:jobs.count,by:8) {
                guard current() else{return}
                let end=min(offset+8,jobs.count),mid=min(offset+4,end)
                let left=Array(jobs[offset..<mid]),right=Array(jobs[mid..<end])
                message="DeepSeek · "+(round==0 ? "分析走位与视角":"复核未通过镜头")+" \(offset+1)–\(end)/\(jobs.count)"
                let firstNote=feedback(left),secondNote=feedback(right)
                async let first=service.routeGroup(left.map{$0.3},model:writer.model,feedback:firstNote)
                async let second=service.routeGroup(right.map{$0.3},model:writer.model,feedback:secondNote)
                let replies=await (first,second)
                guard current() else{return}
                var saved=false,unavailable=false
                for (group,reply) in [(left,replies.0),(right,replies.1)] {
                    guard let reply else{unavailable=true;continue}
                    for (n,row) in group.enumerated() {
                        let (e,i,shotID,input)=row
                        guard book.parts.indices.contains(e),book.parts[e].shots.indices.contains(i) else{continue}
                        let r=book.parts[e].shots[i]
                        guard r.id==shotID,r.included,r.job==nil,book.retryBinding(e,i)==nil,book.blockingInput(r)?.key==input.key,
                              book.identity(r).map(\.id)==input.actors else{continue}
                        if let plan=reply.plans[n] {book.parts[e].shots[i].blocking=plan;saved=true}
                        else if round==0 {
                            // Only fixed, locally produced diagnostics. Never feed model output back as instructions.
                            misses[shotID]=reply.diagnostics[n]
                            pending.append(row)
                        }
                    }
                }
                if saved {try save()}
                if unavailable {message="DeepSeek 调度不可用 · 剩余镜头沿用本地预案";return}
            }
            if pending.isEmpty {break}
        }
    }
}

@MainActor extension Studio {
    // Fixed, fictitious scenes only. Do not include user projects or send expected answers.
    func evaluateBlocking()async {
        guard !checkingBlocking else{return}
        checkingBlocking=true
        defer {checkingBlocking=false}
        let selected=model
        do {
            let writer=try unifiedWriter()
            blockingReport=try await writer.client.blockingScore(writer.model)
        } catch {
            blockingReport=selected+" · 调度测试未完成，请核对模型、密钥与直连网络。"
        }
        UserDefaults.standard.set(blockingReport,forKey:"lastBlockingReport")
        UserDefaults.standard.set(Date(),forKey:"lastBlockingCheck")
    }
}
extension Client {
    func blockingScore(_ model:String)async throws->String {
        let a=ArtItem(name:"秋叶"),b=ArtItem(name:"李青")
        let d=Drama(art:[a,b])
        let cases:[(String,[[String]],Int)]=[
        ("秋叶站在画面右侧，正面看着镜头，一句话也没说。",[["front"]],0),
        ("Tracking from behind, 秋叶 walks away down a narrow street, never turns.",[["back"]],0),
        ("秋叶正对摄影机，摄影机从她的正面沿弧线绕行180度，停在她背后。",[["front","back"]],0),
        ("Tight close-up of 秋叶's face as her eyes fill with tears.",[["close"]],0),
        ("秋叶背对镜头，李青面对镜头，两人静止。",[["back"],["front"]],0),
        ("[0%] 秋叶和李青面对镜头 [30%] 秋叶转身背对镜头，从李青身后交叉换位，李青始终面朝镜头 [70%] 秋叶保持背影，李青停住。",[["front","back"],["front"]],2),
        ("秋叶保持左侧脸，平视窗外，侧面固定机位。",[["profile"]],0),
        ("[0%] 秋叶正对镜头，李青也正对镜头 [35%] 秋叶将剑鞘交给李青，两人朝向不变 [75%] 李青接稳剑鞘。",[["front"],["front"]],2)]
        let rows=cases.compactMap{test in d.blockingInput(Reel(prompt:test.0,end:288,many:true,refs:test.1.count==1 ? [a.id]:[a.id,b.id]))}
        guard rows.count==cases.count else{throw Issue("测试镜头不完整")}
    
        var failed=[String]()
        for offset in [0,4] {
            let (plans,notes)=try await analyzeBlocking(Array(rows[offset..<offset+4]),model:model)
            for n in 0..<4 {
                let test=cases[offset+n]
                let selected=[a,b].compactMap{plans[n]?.views($0.id)}
                if selected != test.1 || plans[n]?.answer.cue != test.2 {
                    let angles=selected.map{$0.joined(separator:"+")}.joined(separator:"/")
                    let mismatch=selected != test.1 ? "视角 "+angles:"区间 "+String(plans[n]?.answer.cue ?? 0)
                    failed.append(String(offset+n+1)+"（"+(plans[n]==nil ? notes[n]:mismatch)+"）")
                }
            }
        }
        let note=failed.isEmpty ? "":" · 需复核第 "+failed.joined(separator:"、")+" 例"
        return model+" · 角度与站位区间匹配 "+String(8-failed.count)+"/8"+note+" · 仅为样例结果"
    }
}

// The model chooses a bounded action. Neither prose nor a historical failure
// can override the current shot, manual bindings, or the latest verdict.
struct JointRepairCase {
    let e:Int,i:Int,row:Reel
    let missing:[ArtItem],merge:[String],latest:Inspection?
    let key:String
    let input:Obj
    init?(_ book:Drama,_ e:Int,_ i:Int) {
        let r=book.parts[e].shots[i]
        guard r.included,r.job==nil,!r.accepted,r.firstFrame==nil,r.guideID==nil,book.smartDispatch else{return nil}
        let absent=book.missingCostumeCast(r.captureOnly)
        let check=book.captureCheck(e,i)
        let folded=check.decisions.filter{!$0.kept}.compactMap{d in book.art.first{$0.id==d.asset}?.name}
        let last=r.media ?? (r.qcRepair != nil ? r.takes.last:nil)
        let current=last.flatMap{$0.signature==book.fingerprint(e,i) ? $0.inspection:nil}
        let prop=current?.verdict=="fail" && current?.defects.contains(.prop)==true && check.decisions.contains{d in
            book.art.contains{$0.id==d.asset && $0.kind=="道具" && !d.kept}
        }
        guard !absent.isEmpty || prop else{return nil}
        guard Set(absent.map(\.name)).count==absent.count else{return nil}
        self.e=e;self.i=i;row=r;missing=absent;merge=folded;latest=current
        let history=r.takes.reversed().filter{$0.id != last?.id && $0.signature==last?.signature}.prefix(2).compactMap{$0.inspection?.reason}
        let assets=book.visualAssets(r).map{["名称":$0.name,"类型":$0.kind,"设定":r.forThisShot($0).detail]}
        let names=book.art.filter{$0.kind=="角色"}.map(\.name)
        input=["本镜":r.framePrompt,"收势":r.captureOnly.exitText,"绑定":assets,"角色库":names,
               "最新结论":current?.reason ?? "无当前质检","通用修复要求":current.map{RepairNote.instruction($0.reason)} ?? "","本轮缺陷":current?.defects.map(\.rawValue) ?? [],
               "上次实施":last?.qcRepair?.advice ?? "","更早记录仅用于排除旧问题":history,
               "候选参考":book.pictures(r).map(\.name),"预检":check.summary]
        key=Evo.hash(book.fingerprint(e,i)+(last?.id.uuidString ?? "")+check.summary+(current?.reason ?? "")+names.joined(separator:"|"))
    }
    static let rules="""
    你是拍摄前联合预检修复员。优先看当前镜头动作、角色和物件绑定，最新质检只修本轮缺陷。更早失败仅用于避免重复，已通过的构图、景别、身份和动作禁止改写。角色常服与身份分离，同一件佩饰和独立道具不能生成两份，交接、多件和指定图不能强并。画外音、书页画像不新增人物。补绑名单仅含明确出镜且只有造型的同名角色，群演别称不重复建组。只返回 JSON，strategy 为 ownership、identity 或 manual，bind 是补绑角色名数组，merge 是本镜可安全合并的冗余参考名称数组，cause 为简短中文依据。若无把握返回 manual。禁止重写提示词或请求生成。
    """
    func mismatch(_ reply:Obj)->String? {
        guard let action=reply["strategy"] as? String else{return "缺少修复策略，请按协议返回"}
        if action=="manual" {return "需人工确认"}
        guard action==(missing.isEmpty ? "ownership":"identity") else{return "策略与当前缺陷不符，勿沿用旧片问题"}
        guard let names=reply["bind"] as? [String],names.count==missing.count,Set(names)==Set(missing.map(\.name)) else{return "补绑名单与出镜动作不符"}
        // Binding is independent of the proposed merges. For a missing
        // actor only the exact allowlisted bind list is applied.
        if !missing.isEmpty {return nil}
        guard let folds=reply["merge"] as? [String],Set(folds)==Set(merge),folds.count==merge.count else{return "合并项不符，仅允许预检已确认的同一佩饰和同款常服"}
        return nil
    }
    func revised(_ book:Drama,_ reply:Obj)throws->Drama {
        guard mismatch(reply)==nil,let current=JointRepairCase(book,e,i),current.key==key,current.row==row else{throw Issue.shot("修复依据已变，保留原镜")}
        var copy=book
        if !missing.isEmpty {
            guard row.takes.isEmpty,row.photo==nil,row.many != false else{throw Issue.shot("已有候选或指定参考，需确认补绑")}
            copy.parts[e].shots[i].refs.append(contentsOf:missing.map(\.id))
        }else if row.qcRepair != nil {
            copy.parts[e].shots[i].qcRepair?.policy="ownership"
        }
        let check=copy.captureCheck(e,i)
        guard check.blockers.isEmpty else{throw Issue.shot(check.blockers.joined(separator:"、"))}
        // Rebuild the exact reference order without creating a shot or downloading anything.
        let result=copy.jointResult(e,i,held:[])
        guard !result.blocked || (result.status=="待复核" && missing.isEmpty) else{throw Issue.shot(result.detail)}
        return copy
    }
}

extension Drama {
    func requireJointPass(_ e:Int,_ i:Int)throws {
        // Ignore the previous attempt's display status only. A job with a
        // receipt never enters this path. Unsubmitted drafts must be audited.
        var copy=self
        copy.parts[e].shots[i].job=nil
        let review=copy.jointResult(e,i,held:[],submitting:true)
        if review.blocked {throw Issue.shot("联合预检 · "+review.status+" · "+review.detail)}
    }
}

extension JointRepairCase {
    @MainActor func resolve(_ snapshot:Drama,send:(Int,Obj)async throws->Obj)async throws->(Drama,Int) {
        var feedback=""
        for round in 1...2 {
            try Task.checkCancellation()
            var data=input
            data["轮次"]=round
            data["复检反馈"]=feedback
            let reply:Obj
            do {reply=try await send(round,data)}
            catch let bad as InvalidWriting {feedback=bad.reason;continue}
            try Task.checkCancellation()
            if let why=mismatch(reply) {
                feedback=why
                if why=="需人工确认" {break}
                // Audit only the safe subset on a disposable copy. An incomplete
                // proposal never becomes the next production input.
                var probe=snapshot
                let names=Set(reply["bind"] as? [String] ?? [])
                probe.parts[e].shots[i].refs.append(contentsOf:missing.filter{names.contains($0.name)}.map(\.id))
                let review=probe.captureCheck(e,i)
                feedback += "。联合预检意见："+review.blockers.joined(separator:"、")+"。"+review.summary
                continue
            }
            // The exact allowed action is unique. A file, dependency or
            // protected-reference failure cannot be fixed by guessing again.
            let draft=try revised(snapshot,reply)
            return (draft,round)
        }
        throw Issue.shot(feedback+"，未通过联合复检，保留原镜。请在参考图工作台核对角色及道具绑定。")
    }
}

@MainActor extension Director {
    func jointRepair(_ s:Studio,_ e:Int,_ i:Int,manual:Bool=false)async throws->String {
        guard book.parts.indices.contains(e),book.parts[e].shots.indices.contains(i),let issue=JointRepairCase(book,e,i) else{return "没有可自动处理的绑定冲突"}
        guard manual || (book.retry && Recovery.shared.enabled) else{return "自动修复已关闭"}
        let writer=try s.unifiedWriter()
        #if TESTING
        guard let service=s.testWriter,s.testBlocking else{return "本地验证"}
        #else
        let service=writer.client
        #endif
        let stamp=issue.row.id.uuidString+issue.key+writer.model
        if !manual,let result=jointAttempts[stamp]{return try result.get()}
        jointAttempts[stamp] = .failure(.shot("本轮已有修复请求，等待复检"))
        let snapshot=book
        let extra=Evo.instruction(.route,snapshot,issue.row.id.uuidString,scene:"联合预检")
        let title=snapshot.title+" · 联合预检"
        do {
            let (draft,round)=try await issue.resolve(snapshot) { attempt,data in
                guard self.book==snapshot,!self.stop,!s.pause,s.model==writer.model else{throw CancellationError()}
                self.message="第 \(e+1) 集第 \(i+1) 镜 · DeepSeek 联合修复 \(attempt)/2"
                s.shotBatch?.label=self.message
                let reply=try await s.duringAssetRepair {
                    try await service.writingReply(model:writer.model,rules:JointRepairCase.rules+extra,input:data)
                }
                self.message="第 \(e+1) 集第 \(i+1) 镜 · 第 \(attempt) 次联合复检"
                return reply
            }
            guard snapshot==book,!Task.isCancelled,!stop,!s.pause,s.model==writer.model else{throw CancellationError()}
            if draft != book {
                book=draft
                do {try save()}catch{book=snapshot;throw error}
            }
            let note="第 \(round) 次输入复检通过 · "+(issue.missing.isEmpty ? "核对道具归属，保留原运镜":"补绑 "+issue.missing.map(\.name).joined(separator:"、"))
            jointAttempts[stamp] = .success(note)
            Evo.note(.repair,issue.row.id.uuidString,title,note+" · 待成片质检","已记录")
            return note
        }catch {
            guard snapshot==book,!Task.isCancelled,!stop,!s.pause,s.model==writer.model,!(error is CancellationError) else{throw CancellationError()}
            let reason=error.localizedDescription
            jointAttempts[stamp] = .failure(.shot(reason))
            Evo.note(.repair,issue.row.id.uuidString,title,reason,"待核对")
            throw error
        }
    }
}

extension Reel {
    // Prefer actual contact over approach or release. Never infer a time from untimed prose.
    var transferCue:ShotCues.Interval? {
        guard start==0,end>=72,let cues=try? ShotCues.intervals(captureOnly.framePrompt,end:end),cues.count>=2 else{return nil}
        let contacts=["接过","递给","交到","交接","握住","抓住","接住","相抵","格挡","相撞","hands over","passes to","takes from","catches ","grabs ","parries","clash","blocks the"]
        let candidates=cues.filter { cue in
            let text=cue.text.lowercased(),mid=cue.span.lowerBound+cue.span.count/2
            return cue.span.count>=6 && mid>=13 && mid<end-13 && contacts.contains(where:text.contains)
                && !["尚未","还没","准备","about to","does not","before handing"].contains(where:text.contains)
        }
        return candidates.min {abs($0.span.lowerBound+$0.span.upperBound-end)<abs($1.span.lowerBound+$1.span.upperBound-end)}
    }
}
