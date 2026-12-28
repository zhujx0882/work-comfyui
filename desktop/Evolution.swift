import Foundation
import SQLite3
import CryptoKit

enum EvoStep:String,CaseIterable,Codable {
    case story="剧本创作",rewrite="智能优化",prompt="导演提示词",board="智能分镜",art="资产制作",route="智能调度",movie="视频生成",check="智能质检",repair="自动修复",sound="配音与音效",edit="剪辑合成",review="成片复盘"
}
struct EvoFact:Codable,Identifiable {
    let id:String,stage:EvoStep,title:String
    var group="",style="",genre="",result="未知",detail="",file:URL?,seconds:Double?,date=Date()
    var comparisonScene:String?,comparisonSource:String?
    var topics:[Craft]?,defects:[Craft]?,identity:Int?,joinVerified:Bool?,timing:CraftTiming?
}
struct EvoRating:Codable {
    var grade:String,note:String,star=false
}
struct EvoRule:Codable,Identifiable {
    let id:String,stage:EvoStep,layer:String,scope:String,action:String,risk:Int
    var scene="",source="",state="候选",reason="",creative=false
    static let layers=["通用","风格","题材","个人偏好"]
    // Only executable actions are local, reviewed templates. Model text is never code.
    static let templates:[EvoStep:String]=[
        .story:"围绕原有人物目标安排集尾悬念，不能提前使用下一集情节。",
        .rewrite:"保留说话人、数字、否定和原始台词顺序，用可见动作表达情绪。",
        .prompt:"每段只保留一个主体动作，写明起势、受力方向和收势。",
        .board:"相邻镜头保持持物手、视线和运动方向，核对前后接点。",
        .art:"Single subject, clear silhouette, natural hands, distinct facial features, no doubled contours.",
        .route:"检查参考图顺序与站位",
        .movie:"Maintain consistent anatomy and screen direction throughout the action.",
        .check:"逐段核对肢体数量、身份和运动轴线，明确指出异常时间。",
        .repair:"只修正失败动作，保留已通过的构图、人物和道具。",
        .sound:"核对画外声线与说话人",
        .edit:"检查重复选片和接镜",
        .review:"核对成片质量与用户评价"
    ]
    func matches(_ target:String,_ theme:String)->Bool {
        switch layer {
        case "通用","个人偏好":return scope.isEmpty
        case "风格":return !scope.isEmpty && scope==target
        case "题材":return !scope.isEmpty && scope==theme
        default:return false
        }
    }
    var permitted:Bool {
        if id==PreflightStudy.ruleID {return action==PreflightStudy.action && stage == .route && scene=="联合预检" && layer=="通用" && risk==0}
        if id.hasPrefix("outcome:"){return stage == .check && risk==1 && layer=="风格" && !scope.isEmpty && action==RecoveryStudy.reminders[scene] && id=="outcome:"+Evo.hash(scope+"|"+scene)}
        return action==Self.templates[stage]
    }
    var artistic:Bool {creative || ![EvoStep.route,.check,.sound,.edit,.review].contains(stage)}
}
struct EvoPair:Codable,Identifiable {
    let rule:String,goal:String,story:String,scene:String
    var a:URL?,b:URL?,score:Int?,severe=false,held=false,comparable=false
    var seed=0,extra=0.0,reason="",date=Date()
    var id:String {Evo.hash(rule+"|"+goal)}
}
struct EvoRelease:Codable,Identifiable {
    var number:Int,active:[EvoRule],note:String,when=Date()
    var id:Int {number}
    var version:String {"v1.0.\(number)"}
}
struct EvoConfig:Codable {
    var enabled=true,observe=false,experiment=true,minutes=120
    var reviewLabPairs:Bool?
    var versions=[EvoRelease(number:0,active:[],note:"基线 · 使用原有生产策略")]
    var pins=[String:Int](),themes=[String:String]()
    var current:EvoRelease {versions.last!}
    func rules(_ book:Drama)->[EvoRule] {
        guard book.experienceEnabled==true,enabled,!observe,let version=book.experienceVersion,
              let snapshot=versions.first(where:{$0.number==version}) else{return []}
        // Never silently promote a running project. A withdrawal is effective immediately.
        return snapshot.active.filter{r in
            r.permitted && r.matches(book.style,themes[book.id.uuidString] ?? "") &&
            current.active.contains{$0.id==r.id && $0.stage==r.stage && $0.action==r.action && $0.scope==r.scope && $0.scene==r.scene && $0.layer==r.layer}
        }
    }
    mutating func publish(_ rules:[EvoRule],_ note:String){
        versions.append(EvoRelease(number:current.number+1,active:rules,note:note))
    }
}
struct EvoGate {
    static func decision(_ rule:EvoRule,_ pairs:[EvoPair])->String? {
        guard (0...2).contains(rule.risk),rule.risk != 0 || (rule.id=="edit.repeat.v1" && rule.stage == .edit) || rule.id==PreflightStudy.ruleID,rule.permitted,EvoRule.layers.contains(rule.layer) else{return "规则不在许可范围"}
        let all=pairs.filter{$0.rule==rule.id}
        if all.contains(where:{$0.severe}) {return "严重质量退步"}
        if (rule.stage == .art || rule.stage == .movie) && (rule.risk != 2 || all.count != 12 || all.contains(where:{$0.a==nil || $0.b==nil})){return "需要 12 组完整的双侧样片"}
        let valid=all.filter{$0.comparable && $0.score != nil && !$0.goal.isEmpty}
        let rows=Dictionary(grouping:valid,by:\.goal).compactMap{$0.value.first}
        if rule.id==PreflightStudy.ruleID {
            let tests=PreflightStudy.checks()
            return tests.allSatisfy{ t in t.2 && rows.contains{$0.goal==t.0 && $0.held==t.1 && $0.score==1} } ? nil:"联合预检回放未通过"
        }
        let minimum=[5,6,12][rule.risk]
        guard rows.count>=minimum else{return "独立样本 \(rows.count)/\(minimum)"}
        if rule.risk==0 {return rows.filter{$0.held}.count>=2 && rows.filter{!$0.held}.count>=3 && rows.allSatisfy{$0.score==1} ? nil:"正反例验证不足"}
        guard Set(rows.map(\.scene)).count>=rule.risk+1 else{return "缺少不同场景或动作"}
        if rule.risk==2 && (Set(rows.map(\.story)).count<2 || !rows.contains(where:\.held)){return "缺少跨故事或保留样本"}
        let wins=rows.filter{$0.score==1}.count,n=wins+rows.filter{$0.score == -1}.count
        var term=pow(0.5,Double(n)),p=term
        for k in 0..<(n-wins) {term *= Double(n-k)/Double(k+1);p+=term}
        return p<=0.05 && wins>n/2 ? nil:"改善证据不足"
    }
}
final class EvoDB {
    private var db:OpaquePointer?
    init(_ url:URL=Evo.root.appendingPathComponent("experience.sqlite3"),readOnly:Bool=false)throws{
        if readOnly{
            guard sqlite3_open_v2(url.path,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_FULLMUTEX,nil)==SQLITE_OK else{throw Issue("经验库暂不可读")}
            sqlite3_busy_timeout(db,0)
            return
        }
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard sqlite3_open_v2(url.path,&db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|SQLITE_OPEN_FULLMUTEX,nil)==SQLITE_OK else{throw Issue("经验库打开失败")}
        sqlite3_busy_timeout(db,2500)
        try exec("PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS records(kind TEXT,key TEXT,body BLOB NOT NULL,PRIMARY KEY(kind,key)); PRAGMA user_version=1")
    }
    deinit{sqlite3_close(db)}
    func exec(_ sql:String)throws{guard sqlite3_exec(db,sql,nil,nil,nil)==SQLITE_OK else{throw Issue("经验库事务失败")}}
    func write<T>(_ f:()throws->T)throws->T{
        try exec("BEGIN IMMEDIATE")
        do {let v=try f();try exec("COMMIT");return v}catch{try? exec("ROLLBACK");throw error}
    }
    func put<T:Encodable>(_ kind:String,_ key:String,_ value:T)throws {
        let bytes=try JSONEncoder().encode(value)
        var st:OpaquePointer?
        defer{sqlite3_finalize(st)}
        let copy=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard sqlite3_prepare_v2(db,"INSERT OR REPLACE INTO records VALUES(?,?,?)",-1,&st,nil)==SQLITE_OK,
              sqlite3_bind_text(st,1,kind,-1,copy)==SQLITE_OK,sqlite3_bind_text(st,2,key,-1,copy)==SQLITE_OK,
              bytes.withUnsafeBytes({sqlite3_bind_blob(st,3,$0.baseAddress,Int32(bytes.count),copy)})==SQLITE_OK,
              sqlite3_step(st)==SQLITE_DONE else{throw Issue("经验写入失败")}
    }
    func list<T:Decodable>(_ kind:String,_ type:T.Type,_ key:String?=nil)throws->[T]{
        var st:OpaquePointer?
        defer{sqlite3_finalize(st)}
        let copy=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard sqlite3_prepare_v2(db,"SELECT body FROM records WHERE kind=?"+(key==nil ? "":" AND key=?")+" ORDER BY rowid DESC",-1,&st,nil)==SQLITE_OK,
              sqlite3_bind_text(st,1,kind,-1,copy)==SQLITE_OK else{throw Issue("经验查询失败")}
        if let key {sqlite3_bind_text(st,2,key,-1,copy)}
        var out=[T]()
        while true {
            let rc=sqlite3_step(st)
            if rc==SQLITE_DONE {return out}
            guard rc==SQLITE_ROW,let bytes=sqlite3_column_blob(st,0) else{throw Issue("经验数据损坏")}
            out.append(try JSONDecoder().decode(T.self,from:Data(bytes:bytes,count:Int(sqlite3_column_bytes(st,0)))))
        }
    }
    func config()throws->EvoConfig {
        var c=try list("state",EvoConfig.self,"settings").first ?? EvoConfig()
        if c.minutes<120 {c.experiment=false}
        c.minutes=min(300,max(120,c.minutes))
        guard !c.versions.isEmpty else{throw Issue("缺少经验基线")}
        return c
    }
    func update(_ body:(inout EvoConfig)throws->Void)throws {
        try write {var c=try config();try body(&c);try put("state","settings",c)}
    }
    func fact(_ f:EvoFact)throws {
        var next=f
        if let prior=try list("event",EvoFact.self,f.id).first {
            if next.timing==nil {next.timing=prior.timing}
            if prior.comparisonSource==f.comparisonSource && prior.comparisonScene==f.comparisonScene && prior.result==f.result && prior.detail==f.detail && prior.file==f.file && prior.topics==f.topics && prior.defects==f.defects && prior.identity==f.identity && prior.timing==next.timing && prior.joinVerified==f.joinVerified{return}
            if f.result=="未知" && prior.result != "未知" {return}
            next.date=prior.date
            next.group=prior.group
        }
        try put("event",f.id,next)
    }
}
enum Evo {
    static var root:URL {Project.library.appendingPathComponent("拍摄经验")}
    static func hash(_ text:String)->String {SHA256.hash(data:Data(text.utf8)).map{String(format:"%02x",$0)}.joined()}
    static func readConfig()->EvoConfig? {try? EvoDB(readOnly:true).config()}
    static func note(_ stage:EvoStep,_ key:String,_ title:String,_ detail:String="",_ result:String="已记录"){
        queue.async {
            guard let db=try? EvoDB(),(try? db.config().enabled)==true else{return}
            let f=EvoFact(id:hash(stage.rawValue+key+detail+result),stage:stage,title:title,group:key,result:result,detail:detail)
            try? db.fact(f)
        }
    }
    static func instruction(_ step:EvoStep,_ d:Drama,_ key:String,scene:String="")->String {
        instructions([step],d,key,scene:scene)
    }
    static func instructions(_ steps:[EvoStep],_ d:Drama,_ key:String,scene:String="",load:()->EvoConfig?=readConfig)->String{
        guard d.experienceEnabled==true,let v=d.experienceVersion,v>0,let c=load() else{return ""}
        let active=c.rules(d)
        var seen=Set<EvoStep>(),text=""
        for step in steps where seen.insert(step).inserted{
            guard let rule=active.first(where:{$0.stage==step && $0.scene==scene}) else{continue}
            text+="\n"+rule.action
            let scoped=d.id.uuidString+"."+key,title=d.title
            note(step,key,title,"v1.0.\(v) · "+rule.id+" · "+rule.action,"已匹配")
            if step == .art{queue.async{recordUse(step,rule,scoped,v)}}
        }
        return text
    }
    static func repairFact(_ review:PictureReview,title:String,name:String,style:String)->EvoFact? {
        guard review.verifiedRepair==true,review.result.approved,let plan=review.remedy else{return nil}
        return EvoFact(id:"art-repair:"+review.id.uuidString+review.digest,stage:.repair,title:title+" · "+name+" · 修复通过",group:review.id.uuidString,style:style,result:"通过",detail:plan.summary+" · 复核："+review.result.reason,file:review.file,topics:[.image,.recovery],defects:plan.defects.map(Craft.classify),identity:review.result.identityScore)
    }
    static func capture(_ d:Drama,db:EvoDB,times:[UUID:CraftTiming]=[:])throws {
        for line in d.bindingHistory ?? [] {
            let group=d.id.uuidString
            try db.fact(EvoFact(id:"binding:"+hash(group+line),stage:.route,title:d.title,group:group,result:line.hasPrefix("待核对") ? "待核对":"已记录",detail:String(line.prefix(300)),topics:[.reference,.recovery]))
        }
        for (e,chapter) in d.parts.enumerated(){
            let part=chapter.id.uuidString,name=d.title+" · 第 \(e+1) 集或章"
            if let reason=chapter.pendingWriting?.failure {
                try db.fact(EvoFact(id:hash(part+reason),stage:.board,title:name,group:part,result:"待核对",detail:String(reason.prefix(360))))
            }
            for (i,r) in chapter.shots.enumerated(){
                let group=r.id.uuidString,label=name+" · 第 \(i+1) 镜"
                for (index,t) in r.takes.enumerated() {
                    if let example=RecoveryStudy.example(r,index,d.style,label) {try db.fact(example)}
                    let id=t.job?.uuidString ?? t.id.uuidString
                    let report=t.inspection
                    let status=report.map{$0.approved ? "通过":$0.verdict=="fail" ? "失败":"待核对"} ?? "未知"
                    let file=t.url.isFileURL ? t.url:nil
                    let detail=(t.actualSteps.map{"\($0) 步 · "} ?? "")+(report?.reason ?? "没有质检结论")
                    let codes=report?.defects.map(\.rawValue) ?? []
                    let issues=Array(Set(codes.map(Craft.classify))).sorted{$0.rawValue<$1.rawValue}
                    var topics:[Craft]=[.speed]
                    if report?.identityScore != nil {topics.append(.identity)}
                    if r.qcRepair?.splitAt != nil || t.qcRepair?.splitAt != nil {topics.append(.motion)}
                    let checked=t.checkedJoin.map{!$0.isEmpty && $0 != "edited" && (t.id != r.choice || $0 == d.reviewKey(e,i))} ?? false
                    if checked{topics.append(.cut)}
                    for topic in issues where !topics.contains(topic){topics.append(topic)}
                    if let fix=t.qcRepair{
                        for code in fix.defects{
                            let topic=Craft.classify(code.rawValue)
                            if !topics.contains(topic){topics.append(topic)}
                        }
                    }
                    let metric=t.job.flatMap{times[$0]}
                    let fact=EvoFact(id:"take:"+id,stage:.movie,title:label,group:group,style:t.styleUsed ?? d.style,result:status,detail:detail,file:file,topics:topics,defects:issues,identity:report?.identityScore,joinVerified:checked,timing:metric)
                    try db.fact(fact)
                    if let fix=t.qcRepair {try db.fact(EvoFact(id:"repair:"+id,stage:.repair,title:label,group:group,result:status,detail:fix.heading+" · "+detail,file:file,topics:topics+[.recovery]))}
                }
            }
        }
        for a in d.checks ?? [] {
            let item=d.art.first{$0.id==a.id}
            let issues=Array(Set(a.result.issues.map(Craft.classify))).sorted{$0.rawValue<$1.rawValue}
            let topics:[Craft]=a.result.identityScore != nil || issues.contains(.identity) ? [.image,.identity]:[.image]
            if let fact=repairFact(a,title:d.title,name:item?.name ?? "视角",style:d.style){try db.fact(fact)}
            try db.fact(EvoFact(id:"asset:"+a.id.uuidString+a.digest,stage:.art,title:d.title+" · "+(item?.name ?? "视角"),group:a.id.uuidString,style:d.style,genre:item?.kind ?? "",result:a.result.approved ? "通过":a.result.verdict=="fail" ? "失败":"待核对",detail:a.result.reason,file:a.file,topics:topics,defects:issues,identity:a.result.identityScore))
        }
        for file in d.exports where file.isFileURL {
            try db.fact(EvoFact(id:"export:"+hash(file.path),stage:.review,title:d.title+" · "+file.lastPathComponent,group:d.id.uuidString,style:d.style,detail:"成片 · 待评价",file:file))
        }
    }
    static func scan(_ preview:Bool=false,reset:Bool=false)throws->String {
        let db=try EvoDB()
        let file=Project.library.appendingPathComponent("导演工程/工程.sqlite3")
        var source:OpaquePointer?,st:OpaquePointer?
        defer{sqlite3_finalize(st);sqlite3_close(source)}
        guard sqlite3_open_v2(file.path,&source,SQLITE_OPEN_READONLY,nil)==SQLITE_OK else{throw Issue("尚无可导入的历史工程")}
        let migrate=try db.list("state",Int.self,"craftSchema").first != 2
        let start=(reset || migrate) ? 0:try db.list("state",Int.self,"cursor").first ?? 0
        guard sqlite3_prepare_v2(source,"SELECT rev,data,(SELECT MAX(rev) FROM drafts) FROM drafts WHERE rev>? AND rev<=? ORDER BY rev LIMIT 1",-1,&st,nil)==SQLITE_OK else{throw Issue("工程历史读取失败")}
        var cursor=Int64(start),ceiling=Int64.max
        var times:[UUID:CraftTiming]?
        var seen=Set<UUID>(),revs=0,broken=0,last=start
        while cursor<ceiling{
            sqlite3_bind_int64(st,1,cursor)
            sqlite3_bind_int64(st,2,ceiling)
            let rc=sqlite3_step(st)
            if rc==SQLITE_DONE{break}
            guard rc==SQLITE_ROW,let ptr=sqlite3_column_blob(st,1) else{throw Issue("读取中断")}
            if ceiling==Int64.max{ceiling=sqlite3_column_int64(st,2)}
            cursor=sqlite3_column_int64(st,0)
            let rev=Int(sqlite3_column_int64(st,0))
            let data=Data(bytes:ptr,count:Int(sqlite3_column_bytes(st,1)))
            // Release the production database read lock before decoding, I/O or evidence writes.
            sqlite3_reset(st)
            guard let d=try? JSONDecoder().decode(Drama.self,from:data) else{broken+=1;continue}
            revs+=1;seen.insert(d.id)
            if !preview {
                if times==nil{times=CraftTiming.index()}
                try db.write{try capture(d,db:db,times:times ?? [:]);try db.put("state","cursor",rev)}}
            last=rev
        }
        if !preview && broken==0 && migrate {try db.put("state","craftSchema",2)}
        return "\(seen.count) 部 · \(revs) 份快照 · 无法解析 \(broken) · 位置 \(last)"
    }
    static func seed(_ events:[Recovery.Event])throws {
        let db=try EvoDB()
        try db.write {
            for event in events {
                let detail=String((event.action+" · "+event.result).prefix(280))
                guard !detail.contains("://"),!detail.contains("@"),!detail.contains("sk-") else{continue}
                try db.fact(EvoFact(id:event.id.uuidString,stage:.repair,title:event.stage,result:"线索",detail:detail,date:event.date))
            }
            let items:[(EvoStep,String,String)]=[
                (.board,"画外喊话与被呼叫者混淆","保留原句，核对画外声线，不在画面中新增人物。"),
                (.rewrite,"对白丢失否定词","比较原句和改写，拒绝反转原意的精简。"),
                (.story,"跨集串场","核对本集原文，避免将上一集场景带入开场。"),
                (.art,"重影、多脸与涂抹","单角度生成、逐张质检，再按站位组合参考图。"),
                (.route,"多角度占满参考位","先检查人物位置和出场顺序，核对九图限制。"),
                (.movie,"武打多肢体与动作断裂","比较起势、受力、收势和接点，排查多人遮挡。"),
                (.sound,"音色冲突","以角色身份绑定声线，跨集复用。"),
                (.edit,"重复镜头","按最终选片核对原版和修复版。"),
                (.repair,"旧任务号或网关超时","核对当前回执，禁止盲目重发。"),
                (.review,"空闲关机未生效","核对下载、外部任务及关机回执。")]
            for (stage,title,note) in items {try db.fact(EvoFact(id:"history:"+title,stage:stage,title:title,result:"线索",detail:note))}
        }
    }
}

extension EvoConfig {
    func match(_ stage:EvoStep,_ book:Drama,_ scene:String)->EvoRule? {
        rules(book).first{$0.stage==stage && $0.action==EvoRule.templates[stage] && $0.scene==scene}
    }
}
extension Evo {
    static let queue=DispatchQueue(label:"studio.evolution",qos:.utility)
    @MainActor static var focus=""
    @MainActor static var page=0
    @MainActor static func open(_ s:Studio,_ key:String,_ index:Int=1){focus=key;page=index;s.tab=7}
    static func saved(_ d:Drama){
        // The independent incremental scan still collects outcomes for offline review.
        guard d.experienceEnabled==true else{return}
        #if !TESTING
        queue.async {
            do {let db=try EvoDB();guard try db.config().enabled else{return}
                let times=CraftTiming.index(Set(d.parts.flatMap{$0.shots.flatMap{$0.takes.compactMap(\.job)}}))
                try db.write{try capture(d,db:db,times:times)}
            }catch{NSLog("经验记录不可用，已保留工程")}
        }
        #endif
    }
    static func record(_ ev:Recovery.Event){
        #if !TESTING
        queue.async {if (try? EvoDB().config().enabled)==true {try? seed([ev])}}
        #endif
    }
}
struct EvoStats {
    var known=0,pass=0,unknown=0,recovered=0,failed=0
    init(_ items:[EvoFact]) {
        for group in Dictionary(grouping:items.filter{$0.id.hasPrefix("take:")},by:\.group).values {
            guard let first=group.min(by:{$0.date<$1.date}),["通过","失败"].contains(first.result) else{unknown+=1;continue}
            known+=1
            if first.result=="通过"{pass+=1}
            else{failed+=1;if group.contains(where:{$0.result=="通过"}){recovered+=1}}
        }
    }
}
extension EvoDB {
    func drop(_ kind:String,_ id:String)throws {
        guard ["rating","pending","candidate"].contains(kind) || (kind=="event" && id.hasPrefix("preference:")) else{throw Issue("类型不允许")}
        var stmt:OpaquePointer?
        defer{sqlite3_finalize(stmt)}
        let copy=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard sqlite3_prepare_v2(db,"DELETE FROM records WHERE kind=? AND key=?",-1,&stmt,nil)==SQLITE_OK,
          sqlite3_bind_text(stmt,1,kind,-1,copy)==SQLITE_OK,sqlite3_bind_text(stmt,2,id,-1,copy)==SQLITE_OK,sqlite3_step(stmt)==SQLITE_DONE else{throw Issue("操作失败")}
    }
    func backup(to url:URL)throws {
        guard !FileManager.default.fileExists(atPath:url.path) else{throw Issue("备份文件已存在")}
        let to=try EvoDB(url)
        guard let b=sqlite3_backup_init(to.db,"main",db,"main") else{throw Issue("备份初始化失败")}
        let rc=sqlite3_backup_step(b,-1),end=sqlite3_backup_finish(b)
        guard rc==SQLITE_DONE,end==SQLITE_OK else{throw Issue("备份未完成")}
        _=try to.config()
    }
    func restore(_ url:URL)throws {
        guard FileManager.default.fileExists(atPath:url.path) else{throw Issue("找不到备份")}
        let source=try EvoDB(url)
        _=try source.config()
        try write{
            try exec("DELETE FROM records WHERE kind IN ('event','rating')")
            for f in try source.list("event",EvoFact.self){
                try fact(f)
                if let r=try source.list("rating",EvoRating.self,f.id).first {try put("rating",f.id,r)}
            }
        }
    }
    func release(_ id:String,confirmed:Bool=false)throws {
        try update{c in
            guard c.enabled,let r=try list("candidate",EvoRule.self,id).first,["候选","验证中"].contains(r.state),
              !c.current.active.contains(where:{$0.id==id}) else{return}
            let pairs=try list("pair",EvoPair.self)
            if let problem=EvoGate.decision(r,pairs){throw Issue(problem)}
            if r.stage == .art || r.stage == .movie {
                let plans=try EvoLab.plan(r)
                for plan in plans{
                    guard let item=pairs.first(where:{$0.id==plan.id && $0.seed==plan.seed && $0.held==plan.held && $0.story==plan.story && $0.scene==plan.scene}),let a=item.a,let b=item.b,a != b else{throw Issue("样片与预登记计划不符")}
                    try EvoLab.validate(a,video:r.stage == .movie);try EvoLab.validate(b,video:r.stage == .movie)
                }
            }
            guard confirmed || !c.observe else{return}
            if r.artistic && !confirmed{throw Issue("创作变更待确认")}
            var next=r;next.state="已生效"
            try put("candidate",id,next)
            c.publish(c.current.active+[next],"启用 "+next.stage.rawValue+" · "+next.action)
        }
    }
    func disable(_ id:String,reason:String)throws {
        try update{c in
            guard var rule=try list("candidate",EvoRule.self,id).first else{return}
            rule.state="已停用";rule.reason=reason
            try put("candidate",id,rule)
            if c.current.active.contains(where:{$0.id==id}) {c.publish(c.current.active.filter{$0.id != id},reason+" · "+rule.action)}
        }
    }
    func propose(_ f:EvoFact,layer:String,scope:String,scene:String)throws {
        let id=Evo.hash([f.stage.rawValue,layer,scope,scene].joined(separator:"|"))
        guard EvoRule.layers.contains(layer),let template=EvoRule.templates[f.stage],!["风格","题材"].contains(layer) || !scope.isEmpty else{throw Issue("请指定适用范围")}
        try write{
            if try !list("candidate",EvoRule.self,id).isEmpty{return}
            let r=EvoRule(id:id,stage:f.stage,layer:layer,scope:scope,action:template,risk:[EvoStep.movie,.art,.route,.repair].contains(f.stage) ? 2:1,scene:scene,source:f.id,creative:layer=="个人偏好")
            try put("candidate",id,r)
        }
    }
}
extension EvoDB {
    func favorites()throws->[String]{
        var stmt:OpaquePointer?
        defer{sqlite3_finalize(stmt)}
        guard sqlite3_prepare_v2(db,"SELECT key FROM records WHERE kind='rating' AND json_extract(CAST(body AS TEXT),'$.star')=1",-1,&stmt,nil)==SQLITE_OK else{throw Issue("收藏读取失败")}
        var ids=[String]()
        while sqlite3_step(stmt)==SQLITE_ROW{ids.append(String(cString:sqlite3_column_text(stmt,0)))}
        return ids
    }
    func rollback(_ n:Int)throws {
        try update{c in
            guard let prior=c.versions.first(where:{$0.number==n}),prior.number != c.current.number else{return}
            let active=prior.active.filter{r in c.current.active.contains{$0.id==r.id}}
            for var rule in c.current.active where !active.contains(where:{$0.id==rule.id}) {
                rule.state="已停用";rule.reason="版本回退";try put("candidate",rule.id,rule)
            }
            c.publish(active,"回退至 "+prior.version+" · 保留停用限制")
        }
    }
}

extension Evo {
    // The edit rule only flags exact reuse. A second crop from the same file is legal.
    static func duplicate(_ a:URL,_ x:Range<Int>,_ b:URL,_ y:Range<Int>)->Bool{
        x==y && a.standardizedFileURL==b.standardizedFileURL
    }
    static func editorial(_ book:Drama,_ range:Range<Int>)->[String]{
        let instruction=instruction(.edit,book,book.id.uuidString)
        guard !instruction.isEmpty else{return []}
        var notes=[String]()
        for e in range {
            var previous:Reel?
            for (i,r) in book.parts[e].shots.enumerated() where r.included {
                defer{previous=r}
                if let prev=previous,let a=prev.media?.url,let b=r.media?.url,prev.end>prev.start,r.end>r.start,duplicate(a,prev.start..<prev.end,b,r.start..<r.end){
                    let msg="第 \(e+1) 集第 \(i+1) 镜与上一镜使用同一片段和裁切范围，请复核。"
                    notes.append(msg);note(.edit,r.id.uuidString,book.title,msg,"待核对")
                }
            }
        }
        return notes
    }
    static func learn(_ db:EvoDB)throws {
        let c=try db.config()
        guard c.enabled else{return}
        if try db.list("state",Int.self,"releaseStudies").first != 2 {
            try db.write {
                for study in FilmStudy.cases where study.id.hasPrefix("publish-"){try db.fact(study.fact)}
                try db.put("state","releaseStudies",2)
            }
        }
        try PreflightStudy.run(db)
        if try db.list("state",Int.self,"craftSeeds").first != 1{try db.write{try Craft.seed(db);try db.put("state","craftSeeds",1)}}
        let events=try db.list("event",EvoFact.self)
        let rows=events.filter{$0.id.hasPrefix("take:") && $0.file?.isFileURL==true}.sorted{$0.id<$1.id}
        let id="edit.repeat.v1"
        if let source=events.first(where:{$0.id=="history:重复镜头"}),try db.list("candidate",EvoRule.self,id).isEmpty {
            let r=EvoRule(id:id,stage:.edit,layer:"通用",scope:"",action:EvoRule.templates[.edit]!,risk:0,source:source.id,reason:"仅追加重复选片提示，保留原裁切和选片。")
            try db.put("candidate",id,r)
        }
        if let r=try db.list("candidate",EvoRule.self,id).first,r.state=="候选"{
            var seen=Set<String>(),seenFiles=Set<URL>()
            for f in rows{
                guard let u=f.file,FileManager.default.fileExists(atPath:u.path),!seen.contains(f.group),!seenFiles.contains(u) else{continue}
                let i=seen.count
                seen.insert(f.group);seenFiles.insert(u)
                let control=i>=3
                let result=duplicate(u,0..<12,u,control ? 12..<24:0..<12)
                let pair=EvoPair(rule:id,goal:f.group,story:f.title,scene:"离线裁切边界",a:u,b:u,score:result != control ? 1:-1,held:control,comparable:true,reason:control ? "不同区间应放行":"同一源片相同区间应提醒")
                try db.put("pair",pair.id,pair)
                if seen.count==5{break}
            }
            let samples=try db.list("pair",EvoPair.self)
            if EvoGate.decision(r,samples)==nil && !c.observe{try db.release(id)}
        }
        for stage in EvoStep.allCases {
            let failures=events.filter{$0.stage==stage && $0.result=="失败" && !$0.group.isEmpty && (stage != .art || $0.genre=="角色")}
            for (style,subset) in Dictionary(grouping:failures,by:\.style) where !style.isEmpty && Set(subset.map(\.group)).count>=2 {
                if let f=subset.first{try db.propose(f,layer:"风格",scope:style,scene:stage == .art ? "角色":"")}
            }
        }
        for topic in Craft.allCases where topic != .speed{
            let rows=events.filter{$0.result=="失败" && $0.defects?.contains(topic)==true && !$0.style.isEmpty}
            for (style,group) in Dictionary(grouping:rows,by:\.style) where Set(group.map(\.group)).count>=2 {
                guard let example=group.first,topic != .image || example.genre=="角色" else{continue}
                let context=EvoFact(id:example.id,stage:topic.stage,title:example.title,style:style)
                try db.propose(context,layer:"风格",scope:style,scene:topic == .image ? "角色":"")
            }
        }
        try RecoveryStudy.refresh(db,events)
        for rule in try db.list("candidate",EvoRule.self) where !rule.id.hasPrefix("outcome:") && rule.state=="验证中" && !rule.artistic && !c.observe {
            let samples=try db.list("pair",EvoPair.self)
            if EvoGate.decision(rule,samples)==nil{try db.release(rule.id)}
        }
    }
}

extension Evo{
    @MainActor static func openFile(_ s:Studio,_ url:URL){
        let db=try? EvoDB()
        if let f=(try? db?.list("event",EvoFact.self))?.first(where:{$0.file==url}){
            open(s,f.id,2);return
        }
        let id="export:"+hash(url.path)
        if url.isFileURL,(try? db?.config().enabled)==true{
            try? db?.fact(EvoFact(id:id,stage:.review,title:url.lastPathComponent,group:id,detail:"作品库 · 待复盘",file:url))
        }
        open(s,id,2)
    }
    static func recordUse(_ step:EvoStep,_ rule:EvoRule,_ key:String,_ version:Int){
        try? EvoDB().put("use",key+"."+step.rawValue,EvoUse(id:rule.id,version:version,date:Date()))
    }
    static func watch(_ stage:EvoStep,_ book:Drama,_ item:String,_ severe:Bool){
        guard book.experienceEnabled==true,let v=book.experienceVersion else{return}
        let key=book.id.uuidString+"."+item
        queue.async{
        guard severe,let db=try? EvoDB(),let use=try? db.list("use",EvoUse.self,key+"."+stage.rawValue).first,
              use.version==v,use.date.timeIntervalSinceNow > -3600,let c=try? db.config(),!c.observe,c.enabled,
              c.current.active.contains(where:{$0.id==use.id}) else{return}
        try? db.disable(use.id,reason:"应用后出现严重缺陷，预防性停用，因果关系待复核")
        }
    }
}
struct EvoUse:Codable{let id:String,version:Int,date:Date}
extension EvoDB {
    func preference(_ f:EvoFact,_ rating:EvoRating?)throws{
        try write{
            if let rating{try put("rating",f.id,rating)}else{try drop("rating",f.id)}
            let id="preference:"+f.id
            if let rating,!rating.grade.isEmpty {
                let pref=EvoFact(id:id,stage:f.stage,title:f.title,group:f.group,style:f.style,result:"个人偏好",detail:rating.grade+" · "+rating.note,file:f.file,topics:f.craft)
                try fact(pref)
            }else{try drop("event",id)}
        }
    }
    func removeOldExperiments()throws->Int{
        let lock=try MaintenanceLock("evolution.lock")
        defer{withExtendedLifetime(lock){}}
        guard try list("session",EvoSession.self).allSatisfy({$0.end != nil}) else{throw Issue("实验未结清")}
        let c=try config()
        let protected=Set(c.versions.flatMap{$0.active.map(\.id)})
        let stopped=Set(try list("candidate",EvoRule.self).filter{$0.state=="已停用"}.map(\.id))
        let saved=Set(try list("event",EvoFact.self).compactMap(\.file))
        let jobs=Project.read(at:EvoLab.folder).filter{$0.completed && $0.evoLab==true}
        var count=0
        for var p in try list("pair",EvoPair.self) where p.date.timeIntervalSinceNow < -2592000 && stopped.contains(p.rule) && !protected.contains(p.rule) {
            for file in [p.a,p.b].compactMap({$0}) where !saved.contains(file){
                guard let job=jobs.first(where:{$0.finalURL==file}),job.folder.resolvingSymlinksInPath().deletingLastPathComponent().path==EvoLab.folder.resolvingSymlinksInPath().path else{continue}
                for u in [file,job.clip(0)] where FileManager.default.fileExists(atPath:u.path) && !saved.contains(u){
                    try FileManager.default.removeItem(at:u)
                    count+=1
                }
            }
            p.reason+=" · 已核对过期缓存"
            try put("pair",p.id,p)
        }
        return count
    }
}

// A production observation can support several craft questions. It never counts as an A/B trial.
enum Craft:String,Codable,CaseIterable {
    case image="图像处理",identity="拍摄一致性",motion="动作连续性",cut="镜头连贯性",speed="视频有效提速",reference="道具与参考图",audio="声音与口型",story="叙事与情绪",recovery="修复与交付"
    var stage:EvoStep{
        switch self{
        case .image:return .art
        case .identity:return .check
        case .motion:return .prompt
        case .cut:return .board
        case .speed:return .route
        case .reference:return .route
        case .audio:return .sound
        case .story:return .story
        case .recovery:return .repair
        }
    }
    var lessons:[String]{
        switch self{
        case .image:return ["单角度逐张检查重影、双脸、涂抹和异常肢体。缺陷先重绘，通过后再拼多视图。","角色默认 2K，场景和道具默认 1K。放大前先检查原图，避免放大错误轮廓。"]
        case .identity:return ["按同一角色的标准图核对脸型、发际线、年龄、服装及惯用手。换装保留身份特征。","重绘时沿用原画风和镜头覆盖设置。身份分缺失时不据此判断一致。"]
        case .motion:return ["武打按起势、受力、反应、收势分配节奏。双人交叉时逐人核对持械手和肢体归属。","高速遮挡或转身优先补中间姿态，必要时拆镜。后段接续前段收势，避免重复出招。"]
        case .cut:return ["对照前镜末帧与后镜首帧，检查运动方向、视线、站位、光线和道具状态。","跨集先核对本集原文及上集结尾，保留情绪钩子。相同源片同一裁切区间需排查重复。"]
        case .speed:return ["禁用 4 步，优先 8 步。先处理参考图、动作与构图问题，避免无效升至 20 步。","比较实际工作流、模型、种子、时长与加速路径。身份或动作退步时不采纳提速方案。","计入重做耗时。把生成总耗时与 GPU 用时分开，对比每秒合格视频的耗时。"]
        case .reference:return ["按出场时间与站位合并视角，保留关键角色及道具，核对九图上限、图片顺序和云端实际内容。","核对道具说明中的完整归属或转交方向，沿用唯一资产编号。同名或归属矛盾时禁止猜测。"]
        case .audio:return ["同一角色跨集复用音色，不同人物避免撞声。画外音与可见角色分开处理。","设备播报须有原剧本和台词依据。独立配置声音，核对嘴部动作、对白起止及字幕。"]
        case .story:return ["核对人物目标、对白否定词、说话顺序和剧情时间线。按情绪转折留停顿，不提前透露下一集。","从成片评价中优先保留创作者认可的节奏和表现方式，技术缺陷单独处理。"]
        case .recovery:return ["以本次任务号、实际回执和下载结果核对进度。网关超时先查证，避免重复提交。","修复前后保留版本。多项同时调整只记录结果，不归功于某一项。"]
        }
    }
    static func classify(_ issue:String)->Craft {
        switch issue {
        case "cast","identity","costume","style":return .identity
        case "continuity":return .cut
        case "action":return .motion
        case "prop":return .reference
        default:return .image
        }
    }
    static func seed(_ db:EvoDB)throws{
        for topic in allCases {
            for line in topic.lessons{
                let id="craft:"+Evo.hash(topic.rawValue+line)
                try db.fact(EvoFact(id:id,stage:topic.stage,title:topic.rawValue,group:id,result:"经验要点",detail:line,topics:[topic]))
            }
        }
    }
}
struct CraftTiming:Codable,Equatable {
    let elapsed:Double,frames:Int,steps:Int,model:String,path:String,format:Int
    var gpu:Double?,seed:Int?,control:String?
    var perSecond:Double {elapsed*24/Double(frames)}
    var summary:String{
        let gpuText=gpu.map{String(format:" · GPU %.1f 秒",$0)} ?? ""
        return "\(steps) 步 · \(path) · \(model) · \(format) · \(frames) 帧 · "+String(format:"任务 %.1f 秒，每秒素材 %.1f 秒",elapsed,perSecond)+gpuText
    }
    static func index(_ ids:Set<UUID>?=nil)->[UUID:CraftTiming]{
        var out=[UUID:CraftTiming]()
        for id in ids ?? Set(Project.read().map(\.id)){
            let file=Project.library.appendingPathComponent(id.uuidString).appendingPathComponent("project.json")
            if let bytes=try? Data(contentsOf:file),let job=try? JSONDecoder().decode(Project.self,from:bytes),job.id==id{out[id]=read(job)}
        }
        return out
    }
    static func read(_ job:Project)->CraftTiming? {
        guard job.completed,job.evoLab != true,job.png != true,job.shots.count==1,
              let elapsed=job.elapsedSeconds,elapsed>0,elapsed.isFinite,
              let calls=job.workflowCalls?.filter({$0.frames != nil}),calls.count==1,
              let call=calls.first,let frames=call.frames,frames>0,let steps=call.samplingSteps,steps>0 else{return nil}
        let model=call.models.joined(separator:",")
        let path=call.acceleration?.rawValue ?? "路径未知"
        var t=CraftTiming(elapsed:elapsed,frames:frames,steps:steps,model:model.isEmpty ? "模型未知":model,path:path,format:job.width,gpu:call.gpuSeconds,seed:call.seed)
        if let key=job.directorKey,!key.isEmpty,!model.isEmpty,let seed=call.seed,call.acceleration != nil,steps>=8 {
            t.control=Evo.hash([key,model,job.mode,String(job.width),String(frames),String(steps),String(seed),job.shots[0],call.adapters.joined(separator:",")].joined(separator:"|"))
        }
        return t
    }
}
extension EvoFact {
    var craft:[Craft]{
        if let topics{return topics}
        switch stage{
        case .story,.rewrite:return [.story]
        case .art:return [.image]
        case .prompt:return [.motion]
        case .board,.edit:return [.cut]
        case .route:return [.reference]
        case .sound:return [.audio]
        case .repair:return [.recovery]
        default:return []
        }
    }
}
struct CraftReport{
    let topic:Craft
    var observations:[EvoFact]
    // One open incident per target. Notes, repair mirrors and ties cannot prove recovery.
    var incidents:(total:Int,open:Set<String>){
        let evidence=observations.filter{!$0.group.isEmpty && ($0.id.hasPrefix("take:") || $0.id.hasPrefix("asset:"))}
        var total=0,open=Set<String>()
        for group in Dictionary(grouping:evidence,by:\.group).values{
            guard let last=group.filter({$0.result=="失败" && $0.defects?.contains(topic)==true}).max(by:{($0.date,$0.id)<($1.date,$1.id)}) else{continue}
            total+=1
            if !group.contains(where:{$0.result=="通过" && $0.date>last.date}){open.insert(last.id)}
        }
        return (total,open)
    }
    var advice:String{
        if topic == .speed{return speed}
        let counts=incidents
        return "出现缺陷 "+String(counts.total)+" 项   ·   后续通过 "+String(counts.total-counts.open.count)+"   ·   待复核 "+String(counts.open.count)
    }
    var speed:String{
        let timed=observations.filter{$0.id.hasPrefix("take:") && $0.timing != nil}
        let groups=Dictionary(grouping:observations.filter{$0.id.hasPrefix("take:")},by:\.group)
        var cost=0.0,duration=0.0
        for group in groups.values{
            let attempts=group.sorted{$0.date<$1.date}
            guard let ok=attempts.firstIndex(where:{$0.result=="通过"}),let metric=attempts[ok].timing,attempts[...ok].allSatisfy({$0.timing != nil && ["失败","通过"].contains($0.result)}) else{continue}
            cost+=attempts[...ok].compactMap{$0.timing?.elapsed}.reduce(0,+)
            duration+=Double(metric.frames)/24
        }
        let valid=timed.filter{$0.result=="通过" && $0.timing?.control != nil && $0.identity != nil && $0.joinVerified==true}
        let matched=Dictionary(grouping:valid,by:{$0.group+"|"+($0.timing?.control ?? "")}).values.filter{Set($0.compactMap{$0.timing?.path}).count>1}
        let value=duration>0 ? String(format:"含已记录重做，每秒合格素材耗时 %.1f 秒",cost/duration):"合格耗时数据不足"
        return "任务计时 \(timed.count) 条 · "+value+" · 可比路径 \(matched.count) 组"+(matched.isEmpty ? "，暂无已验证提速":"，需复核画质后再验证提速")
    }
}
extension CraftReport {
    var routes:[String] {
        let measured=observations.filter{$0.id.hasPrefix("take:") && $0.timing != nil}
        let groups=Dictionary(grouping:measured){item in
            guard let m=item.timing else{return ""}
            return "\(m.path) · \(m.steps) 步"
        }
        return groups.keys.sorted().map{key in
            let group=groups[key] ?? []
            let failures=group.filter{$0.result=="失败"}.count
            let ok=group.filter{$0.result=="通过"}.compactMap{$0.timing?.perSecond}.sorted()
            var label="合格耗时未知"
            if !ok.isEmpty{
                let m=(ok[(ok.count-1)/2]+ok[ok.count/2])/2
                label=String(format:"合格单次中位 %.1f 秒 / 秒素材",m)
            }
            let unknown=group.count-failures-ok.count
            return "\(key)　通过 \(ok.count) · 失败 \(failures) · 未知 \(unknown)　\(label)"
        }
    }
    var feedback:String{
        let user=observations.filter{$0.result=="个人偏好"}
        guard !user.isEmpty else{return ""}
        let likes=user.filter{$0.detail.hasPrefix("优秀")}.count
        let dislikes=user.filter{$0.detail.hasPrefix("不满意")}.count
        return "个人评价 · 优秀 \(likes) · 一般 \(user.count-likes-dislikes) · 不满意 \(dislikes)"
    }
}

// These are executable *input* checks. They never count as film wins.
enum PreflightStudy {
    static let ruleID="route.joint.v1"
    static let action="联合预检时把最新缺陷与既往问题分栏核对，列全佩饰和同款常服合并项，只有造型且明确出镜才补绑角色。"
    static let lessons:[(EvoStep,Craft,String,String)]=[
        (.route,.reference,"佩饰与道具重复","首镜沈青禾腰间铜铃同时来自人物图和道具图。唯一归属且不交接时合并参考，保留一枚与系点。8 张候选降为 5 张，仅输入复检通过，试拍已撤销。"),
        (.repair,.recovery,"历史质检与本轮缺陷冲突","首镜旧版有构图问题，最后一次身份分 94，失败项只有道具。拒绝把全程广角写回原运镜。模型给出方案，本地核对绑定后复检。"),
        (.board,.identity,"造型不能代替角色","第三集第八镜只绑青白衣衫和黑甲，沈绫、唐小满有明确动作。副本补绑两人后 9 张。群演不同称谓另核，未验证视频。"),
        (.sound,.audio,"画外音和书页画像","赵凯画外未入画、小姑娘画像不自动增加演员。另有真人动作时保留出镜检查。"),
        (.art,.image,"基础造型与临时状态","把满头假桃花、受损等剧情状态留在对应镜头版本，避免污染全剧基础标准图。"),
        (.art,.image,"多视图和重影","人物独立角度先过多脸、重影、涂抹和肢体检查，合成后再核对人物顺序及图位。"),
        (.art,.reference,"屏幕与实物文字","手机屏幕优先无字头像、图标和通话布局。实物必需文字单独校对，乱码不应直接放行。"),
        (.art,.reference,"道具数量与结构","明确长枪与手枪、数量单位、材质、方向和持有人。数量冲突保留原稿，需核对资产版本。"),
        (.route,.cut,"阻塞与镜头依赖","依赖尾帧、同场动作或接续关系的镜头等待，独立转场继续。未通过的候选不得导出。"),
        (.check,.reference,"请求送达复核","合并参考图后检查图序、路径、角色标签、九图上限和最终 H3 约束。请求正确不代表画面合格。"),
        (.movie,.speed,"采样与失败分类","身份、数量、构图先修输入，不能靠增加采样步数代替。禁止 4 步，区分采样时长与整机开机时长。"),
        (.repair,.recovery,"回执与空闲关机","已提交的任务核对原回执，避免重复扣费。撤回后等云端结束并核对关机结果。输入焦点本身不能无限续期。"),
        (.edit,.cut,"多版本与交付","同镜候选按质检及人工选择交付，相同来源同一裁切才提示重复，不把不同裁切误判为重复。"),
        (.prompt,.motion,"动作落点与剧情隔离","保留起势、接触点、持物手和末帧距离，下一镜转场与剧情不提前写入当前画面。")
    ]
    static func seed(_ db:EvoDB)throws {
        guard try db.list("state",Int.self,"jointLessons").first != 1 else{return}
        try db.write {
            for (stage,topic,title,body) in lessons {
                let id="practice:"+Evo.hash(title)
                try db.fact(EvoFact(id:id,stage:stage,title:title,group:"联合预检复盘",result:"经验要点",detail:body,topics:[topic]))
            }
            try db.put("state","jointLessons",1)
        }
    }
    static func checks()->[(String,Bool,Bool)] {
        let actor=ArtItem(name:"甲",detail:"【常服】青白短打；【配饰】腰间系铜铃一枚",image:URL(fileURLWithPath:"/actor.png"))
        let bell=ArtItem(kind:"道具",name:"铜铃",detail:"【数量】1",image:URL(fileURLWithPath:"/bell.png"))
        let dress=ArtItem(kind:"造型",name:"甲·青白短打",image:URL(fileURLWithPath:"/dress.png"))
        let items=[actor,bell,dress]
        var shot=Reel(prompt:"甲腰间的铜铃",refs:items.map(\.id))
        var book=Drama(parts:[Chapter(shots:[shot])],art:items,multi:true)
        let compact=book.captureCheck(0,0)
        shot.prompt="甲把铜铃递给乙";book.parts[0].shots=[shot]
        let transfer=book.captureCheck(0,0)
        book.parts[0].shots[0].prompt="腰间两枚铜铃"
        let count=book.captureCheck(0,0)
        let absent=Reel(prompt:"@[甲·青白短打] 起身",continuity:Continuity(pose:"甲起身"),refs:[dress.id])
        return [
            ("佩饰同物",false,compact.refs.map(\.id)==[actor.id] && compact.guide.contains("全镜仅一件")),
            ("服装归属",false,compact.guide.contains("仅约束服装")),
            ("漏绑人物",false,book.missingCostumeCast(absent).map(\.id)==[actor.id]),
            ("数量冲突",false,count.blockers.contains{$0.contains("资产数量")}),
            ("交接保留",true,transfer.refs.contains{$0.id==bell.id}),
            ("否定句放行",true,bell.conflictingQuantity("禁止两枚铜铃",expected:1)==nil),
            ("画外不出镜",true,!Reel(prompt:"甲画外音").mentionsOnScreen("甲")),
            ("另有出镜动作",true,Reel(prompt:"甲画外音，甲随后入画").mentionsOnScreen("甲"))
        ]
    }
    static func run(_ db:EvoDB)throws {
        try seed(db)
        let cfg=try db.config()
        guard cfg.enabled else{return}
        let results=checks()
        let prior=try db.list("candidate",EvoRule.self,ruleID).first
        if prior?.state=="已停用" {return}
        let rule=prior ?? EvoRule(id:ruleID,stage:.route,layer:"通用",scope:"",action:action,risk:0,scene:"联合预检",source:"practice:"+Evo.hash(lessons[0].2),reason:"本地确定性检查，非画质评分")
        if prior==nil {try db.put("candidate",ruleID,rule)}
        for (name,control,pass) in results {
            let p=EvoPair(rule:ruleID,goal:name,story:"离线规则回放",scene:name,score:pass ? 1:-1,severe:!pass,held:control,comparable:true,reason:"仅验证输入约束")
            if let old=try db.list("pair",EvoPair.self,p.id).first,old.score==p.score && old.severe==p.severe {continue}
            try db.put("pair",p.id,p)
        }
        if results.contains(where:{!$0.2}) {
            if cfg.current.active.contains(where:{$0.id==ruleID}) {try db.disable(ruleID,reason:"离线回放退步，自动停用")}
        }else if !cfg.observe && rule.state=="候选" {try db.release(ruleID)}
    }
}

// Observational follow-up is only allowed to add a technical review reminder.
// A correlated retake is not a controlled experiment or an artistic preference.
enum RecoveryStudy {
    static let reminders:[String:String]=[
        "prop":"核对道具数量、持有人与交接前后位置，单件配饰不得在特写多出副本。",
        "identity":"按固定角色图核对发色、面部辨识点与换装前后的身份。",
        "action":"逐段核对手指、关节、接触点和收势是否连续。",
        "continuity":"核对前镜落点、视线与当前开场的方向和持物手。"
    ]
    static func example(_ shot:Reel,_ index:Int,_ style:String,_ label:String)->EvoFact? {
        guard index>0,!shot.scene.clean.isEmpty else{return nil}
        let t=shot.takes[index],old=shot.takes[index-1]
        guard let plan=t.qcRepair,plan.defects.count==1,let code=plan.defects.first?.rawValue,reminders[code] != nil,
              !t.signature.isEmpty,t.signature==old.signature,old.url != t.url,
              old.inspection?.verdict=="fail",old.inspection?.defects==plan.defects,
              let report=t.inspection,report.approved || report.verdict=="fail",
              t.styleUsed==old.styleUsed,let job=t.job,let prior=old.job,prior != job else{return nil}
        let scene=Evo.hash(shot.scene.clean)
        return EvoFact(id:"outcome:"+job.uuidString,stage:.check,title:label,group:shot.id.uuidString,style:t.styleUsed ?? style,genre:code,result:report.approved ? "通过":"失败",detail:"同镜修复对照 · "+plan.heading+" · "+report.reason,file:t.url,comparisonScene:scene,comparisonSource:prior.uuidString,topics:[.recovery],identity:report.identityScore,joinVerified:report.approved)
    }
    static func refresh(_ db:EvoDB,_ events:[EvoFact])throws {
        let takes=Dictionary(uniqueKeysWithValues:events.filter{$0.id.hasPrefix("take:")}.map{($0.id,$0)})
        let cases=events.filter{$0.id.hasPrefix("outcome:") && !$0.style.isEmpty && reminders[$0.genre] != nil}
        let config=try db.config()
        for (key,rows) in Dictionary(grouping:cases,by:{"outcome:"+Evo.hash($0.style+"|"+$0.genre)}) {
            guard let first=rows.sorted(by:{$0.id<$1.id}).first,let action=reminders[first.genre] else{continue}
            let old=try db.list("candidate",EvoRule.self,key).first
            if old?.state=="已停用"{continue}
            var samples=[EvoPair]()
            for (group,values) in Dictionary(grouping:rows,by:{$0.group}) {
                // One vote per shot. Repeated failures cannot be erased by a later success.
                var controls=[EvoPair]()
                for f in values {
                    let id="take:"+String(f.id.dropFirst(8))
                    guard let original=f.comparisonSource,let a=takes["take:"+original],a.result=="失败",
                          let b=takes[id],a.group==group,b.group==group,b.result==f.result,
                          let scene=f.comparisonScene,let x=a.file,let y=b.file,x != y,
                          x.isFileURL,y.isFileURL,FileManager.default.fileExists(atPath:x.path),
                          FileManager.default.fileExists(atPath:y.path) else{continue}
                    let dislike=try db.list("rating",EvoRating.self,id).first?.grade=="不满意"
                    let good=f.result=="通过" && !dislike
                    controls.append(EvoPair(rule:key,goal:group,story:f.title,scene:scene,a:x,b:y,score:good ? 1:-1,severe:dislike,comparable:true,reason:"同镜前后复核，仅用于检查提醒",date:f.date))
                }
                if let vote=controls.sorted(by:{($0.severe ? -2:($0.score ?? 0)) < ($1.severe ? -2:($1.score ?? 0))}).first {samples.append(vote)}
            }
            var files=Set<URL>()
            samples=samples.sorted{$0.goal<$1.goal}.filter { p in
                guard let a=p.a?.standardizedFileURL,let b=p.b?.standardizedFileURL,!files.contains(a),!files.contains(b) else{return false}
                files.insert(a);files.insert(b);return true
            }
            guard samples.count>=2 || old != nil else{continue}
            let rule=old ?? EvoRule(id:key,stage:.check,layer:"风格",scope:first.style,action:action,risk:1,scene:first.genre,source:first.id,state:"验证中",reason:"同镜复核，至少六镜两个场景。仅增加技术检查，不改画面。")
            if old==nil {try db.put("candidate",key,rule)}
            try db.write {
                let ids=Set(samples.map(\.id))
                for p in try db.list("pair",EvoPair.self) where p.rule==key && !ids.contains(p.id) {
                    var stale=p;stale.comparable=false;try db.put("pair",p.id,stale)
                }
                for p in samples {try db.put("pair",p.id,p)}
            }
            if EvoGate.decision(rule,samples)==nil {
                if !config.observe && rule.state=="验证中" {try db.release(key)}
            }else if rule.state=="已生效" {
                try db.disable(key,reason:"复核退步或对照证据失效，自动撤回")
            }
        }
    }
    static func guidance(_ book:Drama,_ shot:Reel)->String {
        guard book.experienceEnabled==true,let cfg=Evo.readConfig() else{return ""}
        let rules=cfg.rules(book).filter{$0.id.hasPrefix("outcome:") && $0.stage == .check}
        return rules.filter{rule in
            switch rule.scene {
            case "prop":return book.visualAssets(shot).contains{$0.kind=="道具"}
            case "identity":return !book.identity(shot).isEmpty
            case "action":return shot.actionBeat
            case "continuity":return shot.tail
            default:return false
            }
        }.map{"\n技术复核 · "+$0.action}.joined()
    }
}

enum EditTrack:String,CaseIterable,Codable {
    case short="短视频",long="长视频",series="短剧"
    var craft:String {
        switch self {
        case .short:return "先呈现动作或结果，删重复铺垫，结尾兑现开场。对照开头留存与完播。"
        case .long:return "先交代观看收益，分章推进，转场保留环境声，章末回扣主线。观察章节流失与平均观看时长。"
        case .series:return "承接上集动作与视线，留足人物反应，本集解决一个矛盾再留新选择。观察完播与下集追看。"
        }
    }
}
struct EditLane:Hashable {
    var track:EditTrack
    var platform:Destination?
    var label:String {track.rawValue+" · "+(platform?.rawValue ?? "原片")}
    var focus:String {
        switch platform {
        case nil:return "先核对动作、声画与字幕，再做平台版。"
        case .bili:return "横版优先，保留前因和细节，标题前置检索词。"
        case .douyin:return "动作先行，竖屏主体避开右侧操作栏，字幕避开底部。"
        case .red:return "竖屏突出人物情绪或实物细节，封面写具体体验。"
        case .album:return "首图明确主题，后续图按过程展开，每页只放一个重点。"
        }
    }
    static let variants=["动作先行","对白设问","细节铺陈"]
    var defaultVariant:String {
        if platform == .album || track == .long {return "细节铺陈"}
        if platform == .douyin {return "动作先行"}
        return track == .series ? "对白设问":"动作先行"
    }
    func sample(source:URL,output:URL,variant:String,font:String)->EvoFact {
        EvoFact(id:"release:"+Evo.hash(label+output.path),stage:.edit,title:label+" · "+variant,group:Evo.hash(source.standardizedFileURL.path),style:label,genre:variant,result:"待复盘",detail:font+" · "+track.craft+" "+focus,file:output,topics:[.cut])
    }
    func tally(_ events:[EvoFact],ratings:[String:EvoRating])->(Int,String?) {
        var seen=Set<String>(),votes=[String:Int](),good=[String:Int]()
        for f in events.filter({$0.id.hasPrefix("release:") && $0.style==label && Self.variants.contains($0.genre)}).sorted(by:{$0.date>$1.date}) {
            guard let grade=ratings[f.id]?.grade,["优秀","一般","不满意"].contains(grade),seen.insert(f.group).inserted else{continue}
            votes[f.genre,default:0]+=1
            if grade=="优秀"{good[f.genre,default:0]+=1}
            if seen.count==30 {break}
        }
        let ranked=Self.variants.filter{good[$0,default:0]>=3 && good[$0,default:0]*4>=votes[$0,default:0]*3}
        let maxGood=ranked.compactMap{good[$0]}.max()
        let winners=ranked.filter{good[$0]==maxGood}
        return (seen.count,winners.count==1 ? winners.first:nil)
    }
    func history()->(Int,String?) {
        guard let db=try? EvoDB(readOnly:true),let c=try? db.config(),c.enabled,!c.observe,
              let events=try? db.list("event",EvoFact.self) else{return (0,nil)}
        var ratings=[String:EvoRating]()
        for f in events where f.style==label && f.id.hasPrefix("release:") {
            ratings[f.id]=try? db.list("rating",EvoRating.self,f.id).first
        }
        return tally(events,ratings:ratings)
    }
    func coverPrompt(_ subject:String)->String {
        label+"，"+(platform == .bili ? "横版":"竖版")+"单幅影视海报。一个明确主体，关键动作与道具清晰，主体放中间偏下，上方三分之一为简洁低对比背景，右侧留白。无文字、无符号、无水印、无拼贴。画面内容："+String(subject.clean.prefix(600))
    }
}


extension Evo {
    static func recordShot(_ a:ShotAudit,shot:UUID,style:String,name:String,
                           pins:[Int]=[],steps:Int?=nil,seconds:Double?=nil,evidence:[ActionEvidence]=[]){
        queue.async {
            guard let db=try? EvoDB(),(try? db.config().enabled)==true else{return}
            let key="shotQC:"+a.job.uuidString+":"+a.stage
            let route=pins.isEmpty ? a.method:"AddGuide · \(pins.count) 帧 · "+(steps.map{"\($0) 步"} ?? "待核实")
            let timing=pins.isEmpty ? "":"\n"+route+" · "+pins.map{"#\($0)"}.joined(separator:" / ")
            let detail="第 \(a.round) 轮 · "+a.method+" · "+a.change+timing+"\n"+a.reason
                + evidence.map{"\n"+$0.summary}.joined()
            let fact=EvoFact(id:key,stage:a.round==0 ? .check:.repair,title:name+" · "+a.stage,
                             group:shot.uuidString,style:style,genre:route,result:a.passed ? "通过":"失败",
                             detail:detail,seconds:seconds,comparisonScene:a.stage,topics:[.recovery])
            try? db.fact(fact)
        }
    }
    // Only feed aggregate outcomes from other shots. Raw text and unreviewed changes are never shared.
    static func repairEvidence(_ book:Drama,_ shot:Reel,stage:String)->String {
        guard book.experienceEnabled==true,let db=try? EvoDB(readOnly:true),
              let c=try? db.config(),c.enabled,!c.observe,
              let rows=try? db.list("event",EvoFact.self) else{return ""}
        let style=book.look(shot)
        let eligible=rows.filter{$0.id.hasPrefix("shotQC:") && $0.stage == .repair && $0.comparisonScene==stage && $0.style==style && $0.group != shot.id.uuidString}
        var lines=[String]()
        for (method,samples) in Dictionary(grouping:eligible,by:\.genre) {
            let unique=Dictionary(grouping:samples,by:\.group).values.compactMap{$0.max(by:{$0.date<$1.date})}
            if unique.count>=3 {lines.append(method+" 复检通过 \(unique.filter{$0.result=="通过"}.count)/\(unique.count)")}
        }
        return lines.isEmpty ? "":"\n其他同风格镜头的同阶段结果，仅供选策略，禁止据此改变判定。"+lines.sorted().joined(separator:"、")
    }
}
