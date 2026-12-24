import SwiftUI
import AVKit

struct EvoMedia:View {
    let files:[URL]
    @State private var players=[AVPlayer]()
    var body:some View {
        VStack {
            HStack{
                ForEach(Array(files.enumerated()),id:\.offset){i,url in
                    VStack{
                        if !FileManager.default.fileExists(atPath:url.path){Text("原文件已移走")}
                        else if ["mp4","mov","m4v"].contains(url.pathExtension.lowercased()){
                            if players.indices.contains(i){VideoPlayer(player:players[i]).frame(minHeight:220)}
                        }else if let img=NSImage(contentsOf:url){Image(nsImage:img).resizable().scaledToFit().frame(maxHeight:310)}
                        Button(i==0 ? "查看 A":"查看 B"){NSWorkspace.shared.activateFileViewerSelecting([url])}
                    }
                }
            }
            if files.contains(where:{$0.pathExtension=="mp4"}) {
                HStack{
                    Button("同步重播"){
                        let start=CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()),CMTime(seconds:0.35,preferredTimescale:600))
                        for p in players{p.setRate(1,time:.zero,atHostTime:start)}
                    }
                    Button("暂停"){players.forEach{$0.pause()}}
                }
            }
        }.onAppear{players=files.map{AVPlayer(url:$0)}}.onDisappear{players.forEach{$0.pause()}}
    }
}

struct EvolutionView:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @State private var page=0; @State private var c=EvoConfig(); @State private var events=[EvoFact](); @State private var rules=[EvoRule](); @State private var pairs=[EvoPair](); @State private var sessions=[EvoSession]()
    @State private var message=""; @State private var filter=""; @State private var stage="全部"; @State private var layer="风格"; @State private var selection=""; @State private var note=""; @State private var theme=""; @State private var status=""; @State private var fav=false; @State private var stars=Set<String>()
    @State private var busy=false; @State private var confirm=""; @State private var limit=40
    @State private var topic:Craft?
    @State private var pendingOnly=false
    @State private var memo=""
    @State private var memoTopic:Craft?
    @State private var result="全部结果"
    @State private var chart:DramaChart?
    @State private var chartNote=""
    @State private var loadingChart=false
    @State private var studyTrack=EditTrack.series
    @State private var studyPlatform:Destination?
    @State private var editHistory:(Int,String?)=(0,nil)
    @State private var studyFilter=""
    let tabs=["总览","经验库","作品复盘","验证实验","版本历史","管理","作品研究"]
    let icons=["square.grid.2x2","books.vertical","play.rectangle","flask","clock.arrow.circlepath","slider.horizontal.3","film.stack"]
    let gold=Color(red:1,green:0.75,blue:0.42)
    var key:String{d.book.id.uuidString}
    func report(_ t:Craft)->CraftReport {
        CraftReport(topic:t,observations:events.filter{$0.craft.contains(t)})
    }
    var rows:[EvoFact]{
        let ids=pendingOnly ? topic.map{report($0).incidents.open}:nil
        return events.filter{f in
            if let ids,!ids.contains(f.id){return false}
            if let topic,!f.craft.contains(topic){return false}
            if result != "全部结果" && f.result != result{return false}
            return (page != 2 || f.file != nil) && (!fav || stars.contains(f.id)) && (stage=="全部" || f.stage.rawValue==stage) && (filter.clean.isEmpty || [f.title,f.group,f.detail,f.result,f.id,f.style].joined(separator:" ").localizedCaseInsensitiveContains(filter.clean))
        }
    }
    func browse(_ t:Craft?=nil,pending:Bool=false,source:String="",target:Int=1){
        topic=t;pendingOnly=pending;result="全部结果";filter=source;fav=false;stage="全部";limit=40
        selection=source;note="";page=target
        if !source.isEmpty{note=(try? EvoDB().list("rating",EvoRating.self,source).first?.note) ?? ""}
    }
    func badge(_ text:String,_ color:Color)->some View{
        Text(text).font(.callout.weight(.medium)).foregroundStyle(color).padding(.horizontal,9).padding(.vertical,4).background(color.opacity(0.12),in:Capsule())
    }
    var top:some View{
        VStack(spacing:12){
            HStack{
                Label("拍摄经验库 · 自进化 "+c.current.version,systemImage:"brain.head.profile").font(.headline)
                Button{page=5}label:{badge(!c.enabled ? "已停用":c.observe ? "仅观察":"匹配已验证策略",iris)}.buttonStyle(.plain)
                Spacer()
                Button{page=3}label:{
                    Label((c.experiment ? "今日实验 ":"实验已暂停 ")+String(Int(EvoLab.time(sessions)/60))+" / \(c.minutes) 分钟",systemImage:"timer")
                }.buttonStyle(.plain).foregroundStyle(.secondary).help(status)
                Button{run()}label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.plain).help("刷新拍摄经验库")
            }
            HStack(spacing:4){
                ForEach(tabs.indices,id:\.self){i in
                    Button{
                        if i != page {if i==1 || i==2{browse(target:i)}else{page=i;selection=""};confirm=""}
                    }label:{
                        Label(tabs[i],systemImage:icons[i]).font(.body.weight(.medium)).lineLimit(1)
                            .frame(maxWidth:.infinity).padding(.vertical,9).foregroundStyle(i==page ? iris:Color.secondary)
                            .background(i==page ? iris.opacity(0.16):Color.clear,in:RoundedRectangle(cornerRadius:9)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(4).background(surface,in:RoundedRectangle(cornerRadius:12))
        }
    }
    func priority(_ f:EvoFact)->Int{
        if f.id.hasPrefix("take:") || f.id.hasPrefix("asset:") || f.id.hasPrefix("export:"){return 0}
        if f.result=="观察"{return 3}
        return f.result=="线索" ? 2:1
    }
    func run(_ work:(EvoDB)throws->Void={_ in}){
        do {
            let db=try EvoDB();try work(db)
            c=try db.config()
            events=try db.list("event",EvoFact.self).sorted{a,b in
                let x=priority(a),y=priority(b)
                return x==y ? a.date>b.date:x<y
            }
            rules=try db.list("candidate",EvoRule.self);pairs=try db.list("pair",EvoPair.self);sessions=try db.list("session",EvoSession.self)
            briefs=try db.list("research",ResearchBrief.self)
            planNote=try db.list("state",String.self,"researchNote").first ?? ""
            frozenPlan=try db.list("state",ResearchBrief.self,"study:"+EvoLab.defaultStudy().id).first
            days=try db.list("labDay",LabDay.self).sorted{$0.date>$1.date}
            status=EvoLab.status
            stars=Set(try db.favorites())
        }catch{message="经验库 · "+error.localizedDescription}
    }
    func change(_ work:(inout EvoConfig)->Void){run{try $0.update(work)}}
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            top
            if !message.isEmpty {HStack{Text(message).foregroundStyle(iris).textSelection(.enabled);Spacer();Button("关闭"){message=""}}}
            ScrollView{
                VStack(alignment:.leading,spacing:16){
                    switch page{
                    case 0:overview
                    case 1,2:library
                    case 3:lab
                    case 4:history
                    case 6:study
                    default:data
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(6)
            }.id(page)
        }.padding(16).textFieldStyle(.roundedBorder).onAppear{
            page=Evo.page;filter=Evo.focus;Evo.page=0;Evo.focus="";run();if page==2 && !filter.isEmpty{selection=filter;note=(try? EvoDB().list("rating",EvoRating.self,selection).first?.note) ?? ""};theme=c.themes[key] ?? ""
        }.task{while !Task.isCancelled{try? await Task.sleep(nanoseconds:10_000_000_000);if !Task.isCancelled{status=EvoLab.status;if (page==3 || page==0 || page==6) && !busy {run()}}}}
    }
    func metric(_ title:String,_ value:String,_ tint:Color)->some View{
        VStack(alignment:.leading,spacing:8){Text(title).foregroundStyle(.secondary);Text(value).font(.title.bold().monospacedDigit()).foregroundStyle(tint)}.frame(maxWidth:.infinity,alignment:.leading).padding(18).background(surface,in:RoundedRectangle(cornerRadius:16))
    }
    @State private var briefs=[ResearchBrief]()
    @State private var planNote=""
    @State private var frozenPlan:ResearchBrief?
    @AppStorage("researchBriefAuto") private var autoResearch=true
    @State private var days=[LabDay]()
    func suggest(_ id:String?=nil){
        guard !busy else{return}
        busy=true;message="DeepSeek 正在设计单变量对照…"
        Task{
            defer{busy=false}
            do {
                let result=try await ResearchLead.request(s,only:id)
                message=result==nil ? "暂无新方案":"新方案已保存 · 尚未验证"
                run()
            }catch{message="研究未完成 · "+error.localizedDescription}
        }
    }
    func briefCard(_ b:ResearchBrief)->some View {
        VStack(alignment:.leading,spacing:9){
            HStack{
                badge(b.topic.rawValue,iris)
                Text(b.work?.name ?? (b.lab ? "日系角色图":b.topic.stage.rawValue)).bold()
                Spacer()
                Text(b.date.formatted(date:.numeric,time:.shortened)).foregroundStyle(.secondary)
                Text(b.model).font(.caption)
            }
            Text(b.evidence).font(.callout).foregroundStyle(.secondary)
            Text(b.hypothesis).font(.headline)
            Text(b.why).textSelection(.enabled)
            if b.lab {
                let index=EvoLab.poses.firstIndex(of:b.selection) ?? 0
                let started=pairs.contains{$0.rule==EvoLab.defaultStudy().id}
                Text("优先探索 · "+["持伞站立","单手摊掌","站姿侧转"][index]).foregroundStyle(aqua)
                Text("实际执行 A 保留原提示词，B 仅追加固定角色模板。相同种子，9 组探索后再测 3 组留出样本。")
                Text(started ? (frozenPlan?.id==b.id ? "已绑定本轮对照":"本轮方案已锁定，不覆盖已有实验"):(briefs.first(where:{$0.lab})?.id==b.id ? "下次新建角色对照时采用，尚未开机":"历史方案")).foregroundStyle(gold)
                Text(ResearchBrief.summarize(pairs)).font(.callout)
            }else if b.caseID=="motion"{
                Text("独立 H3 对照 · "+b.selection+"，同种子比较肢体与运动方向，必须盲评后确认。").foregroundStyle(aqua)
            }else{
                Text("待试拍 · 该专题尚无自动云端对照，未应用到制作").foregroundStyle(gold)
            }
            DisclosureGroup("对照设计、判定指标与停止条件"){
                Text(b.lines).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,6)
                if let work=b.work {Text(work.source).textSelection(.enabled)}
            }
            HStack{
                Button("查看同类记录"){browse(b.topic)}
                Button("收录为研究线索"){
                    run{db in try db.fact(EvoFact(id:"research:"+b.id,stage:b.topic.stage,title:b.hypothesis,group:b.id,result:"线索",detail:b.evidence+"\n"+b.lines,topics:[b.topic]))}
                }.disabled(events.contains{$0.id=="research:"+b.id})
                if b.work != nil {Button("前往验证实验"){page=3}}
            }
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(soft,in:RoundedRectangle(cornerRadius:12))
    }
    func researchPanel(_ film:Bool)->some View{
        let rows=film ? briefs.filter{$0.work != nil}:briefs
        return VStack(alignment:.leading,spacing:12){
            HStack{
                Label("DeepSeek 研究方案",systemImage:"scope").font(.title3.bold()).foregroundStyle(iris)
                Spacer()
                if busy {ProgressView().controlSize(.small)}
                if !film {
                    Button("综合选题"){suggest()}.disabled(busy || s.busy)
                    Button("设计视频实验"){suggest("motion")}.disabled(busy || s.busy)
                    Button("设计角色图实验"){suggest("portrait")}.disabled(busy || s.busy)
                }
            }
            if !film {
                Toggle("空闲自动选题",isOn:$autoResearch).toggleStyle(.switch)
                Text("实验启用后，夜间空闲时按近两天的问题和历史统计选题。自动请求每 24 小时最多一次。关闭选题仍可按本地模板做实验。").foregroundStyle(.secondary)
                if !planNote.isEmpty {Text(planNote).foregroundStyle(iris)}
            }
            Text("使用 "+s.model+" · 每次设计调用一次 API，可能计费。只发送分类统计、公开案例和技术线索，不发送剧本、原片或个人评语。").font(.callout).foregroundStyle(.secondary)
            if let first=rows.first {
                briefCard(first)
                if rows.count>1 {
                    DisclosureGroup("历史方案 · "+String(rows.count-1)){
                        LazyVStack{ForEach(rows.dropFirst()){b in briefCard(b)}}
                    }
                }
            }else{Text(film ? "在下方作品卡点击「设计试拍」生成专属方案。":"尚无方案。综合选题会比较各类问题与已有研究。").foregroundStyle(.secondary)}
        }.padding(15).background(surface,in:RoundedRectangle(cornerRadius:14))
    }
    func tile(_ t:Craft)->some View{
        let info=report(t)
        let count=info.incidents.open.count
        let total=info.observations.count
        let timed=info.observations.filter{$0.timing != nil && $0.id.hasPrefix("take:")}.count
        let icon:[Craft:String]=[.image:"photo",.identity:"person.crop.square",.motion:"figure.run",.cut:"film",.speed:"speedometer",.reference:"square.stack.3d.up",.audio:"waveform",.story:"text.book.closed",.recovery:"wrench.and.screwdriver"]
        return Button{browse(t,pending:count>0)}label:{
            HStack(spacing:12){
                Image(systemName:icon[t] ?? "bookmark").font(.title3).foregroundStyle(iris).frame(width:36,height:36).background(iris.opacity(0.12),in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:6){
                    Text(t.rawValue).font(.headline)
                    Text("\(total) 条记录"+(count>0 ? " · \(count) 项待复核":t == .speed ? " · \(timed) 条计时":"")).font(.callout).foregroundStyle(count>0 ? gold:Color.secondary)
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:14)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(count>0 ? "查看尚无后续通过记录的目标":"浏览专题")
    }
    var recent:some View{
        var seen=Set<String>()
        let items=events.filter{priority($0)==0 && !$0.group.isEmpty && seen.insert($0.group).inserted}.prefix(3)
        return VStack(alignment:.leading,spacing:8){
            HStack{
                Text("近期复盘").font(.title3.bold())
                Spacer()
                Button("查看全部  ›"){browse()}.buttonStyle(.plain).foregroundStyle(iris)
            }
            if items.isEmpty{Text("有拍摄或质检记录后，这里会显示每个目标的最新记录。").foregroundStyle(.secondary)}
            ForEach(items){f in
                Button{browse(source:f.id)}label:{
                    HStack(spacing:12){
                        badge(f.result,f.result=="通过" ? .mint:["失败","待核对"].contains(f.result) ? gold:Color.secondary)
                        Text(f.title).lineLimit(1).layoutPriority(1)
                        Text(f.detail).lineLimit(1).foregroundStyle(.secondary)
                        Spacer(minLength:0)
                        Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:10))
                }.buttonStyle(.plain)
            }
        }
    }
    var overview:some View{
        let stats=EvoStats(events)
        let candidates=rules.filter{["候选","验证中"].contains($0.state)}.count
        return VStack(alignment:.leading,spacing:14){
            HStack{
                Text("全库概览").font(.title3.bold())
                Spacer()
                Button{page=3}label:{badge("\(candidates) 条策略待验证  ›",iris)}.buttonStyle(.plain)
            }
            HStack(spacing:10){
                metric("首拍通过 / 已评估","\(stats.pass) / \(stats.known)",.mint)
                metric("重做通过 / 首拍失败","\(stats.recovered) / \(stats.failed)",iris)
                metric("首拍结果未知","\(stats.unknown) 镜",gold)
                metric("云端可比样本","\(cloudPairs.filter{$0.comparable}.count) 组",.primary)
            }
            HStack {
                Text("本地验证 "+String(pairs.filter{$0.rule==PreflightStudy.ruleID && $0.score==1}.count)+"/8 · 联合预检").foregroundStyle(iris)
                Spacer()
                Button("查看问题复盘"){browse();filter="联合预检复盘"}
                Button("立即学习并验证"){
                    run{db in _=try Evo.scan();try Evo.learn(db)}
                }.disabled(s.busy || !c.enabled).help("本地更新经验、重放检查并发布达标的低风险策略，不开机")
            }
            Text(c.current.version+" · "+c.current.note+(c.observe ? " · 仅观察，不自动发布":" · 低风险验证通过后自动发布，旧项目保持原版本")).font(.callout).foregroundStyle(.secondary)
            Text("拍摄专题").font(.title3.bold()).padding(.top,4)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:3),spacing:10){
                ForEach(Craft.allCases,id:\.rawValue){t in tile(t)}
            }
            Text("记录可跨专题。待复核按目标去重，表示最近一次此类缺陷之后尚无通过记录。").font(.callout).foregroundStyle(.secondary)
            recent
            HStack{
                Label("当前工程",systemImage:"folder").foregroundStyle(iris)
                Text(d.book.title).lineLimit(1)
                Spacer()
                Button(projectPolicy+"  ›"){page=4}.buttonStyle(.plain)
                Button("设置题材"){page=5}
            }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:12))
        }
    }
    var library:some View{
        let list=rows
        return VStack(alignment:.leading,spacing:12){
            HStack{
                TextField("搜索项目、镜头、缺陷或编号",text:$filter)
                Picker("环节",selection:$stage){Text("全部环节").tag("全部");ForEach(EvoStep.allCases,id:\.rawValue){Text($0.rawValue).tag($0.rawValue)}}.labelsHidden().frame(width:145)
                Picker("结果",selection:$result){
                    Text("全部结果").tag("全部结果")
                    ForEach(Set(events.map(\.result)).union([result]).subtracting(["全部结果"]).sorted(),id:\.self){Text($0).tag($0)}
                }.labelsHidden().frame(width:125)
                Toggle("收藏",isOn:$fav)
                Button("重置"){browse(target:page)}
            }
            HStack{
                Picker("专题",selection:Binding(get:{topic},set:{topic=$0;pendingOnly=false;selection=""})){
                    Text("全部专题").tag(Optional<Craft>.none)
                    ForEach(Craft.allCases,id:\.rawValue){t in Text(t.rawValue).tag(Optional(t))}
                }.labelsHidden().frame(width:170)
                if topic != nil{Toggle("仅待复核",isOn:$pendingOnly)}
                Spacer()
                Text("实拍与质检优先 · \(list.count) 条记录").foregroundStyle(.secondary)
            }
            if let topic{
                let info=report(topic)
                VStack(alignment:.leading,spacing:9){
                    Text("全库专题统计  ·  "+info.advice).foregroundStyle(iris)
                    if topic == .speed {
                        ForEach(info.routes,id:\.self){line in Text(line).font(.callout.monospacedDigit())}
                        Text("模型和动作难度可能不同，耗时仅供复盘。").foregroundStyle(.secondary)
                    }
                    if !info.feedback.isEmpty {Text(info.feedback)}
                    DisclosureGroup("拍摄建议"){ForEach(topic.lessons,id:\.self){line in Text("· "+line).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)}}
                }.padding(14).background(iris.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
            }
            if list.isEmpty{
                ContentUnavailableView("没有匹配记录",systemImage:"magnifyingglass",description:Text("可重置筛选条件，或在管理中导入历史工程。"))
            }
            LazyVStack(spacing:8){
                ForEach(list.prefix(limit)){f in
                    Button{
                        selection=selection==f.id ? "":f.id
                        note=(try? EvoDB().list("rating",EvoRating.self,f.id).first?.note) ?? ""
                    }label:{
                        HStack{
                            VStack(alignment:.leading){Text(f.stage.rawValue).foregroundStyle(iris);Text(String(f.group.prefix(8))).font(.caption.monospaced()).foregroundStyle(.secondary)}.frame(width:100,alignment:.leading)
                            VStack(alignment:.leading){Text(f.title).bold().lineLimit(1);Text(topic == .speed ? (f.timing?.summary ?? f.detail):f.detail).foregroundStyle(.secondary).lineLimit(2)}
                            Spacer()
                            if stars.contains(f.id){Image(systemName:"star.fill").foregroundStyle(gold)}
                            badge(f.result,f.result=="通过" ? .mint:["失败","待核对"].contains(f.result) ? gold:Color.secondary)
                            Image(systemName:selection==f.id ? "chevron.up":"chevron.down").font(.caption)
                        }.padding(14).background(selection==f.id ? iris.opacity(0.16):surface,in:RoundedRectangle(cornerRadius:12))
                    }.buttonStyle(.plain)
                    if f.id==selection{detail(f)}
                }
                if limit<list.count{Button("加载更多"){limit+=40}}
            }
        }
    }
    func detail(_ f:EvoFact)->some View{
        let other=events.last{!f.group.isEmpty && $0.group==f.group && $0.file != nil && $0.file != f.file}
        let files=[f.file,other?.file].compactMap{$0}.filter{$0.isFileURL}
        let prior:EvoRating?=try? EvoDB().list("rating",EvoRating.self,f.id).first
        let description:String=[f.date.formatted(),f.result,prior?.grade ?? "未评价"].joined(separator:" · ")
        return VStack(alignment:.leading,spacing:10){
            HStack{Text(f.title).font(.headline);Spacer();Button("收起"){selection=""}}
            Text(f.stage.rawValue+" · 目标 "+String(f.group.prefix(8))).foregroundStyle(.secondary).textSelection(.enabled)
            Text(f.detail).textSelection(.enabled)
            if let score=f.identity{Text("身份一致性 · "+String(score)+"/100")}
            if let metric=f.timing{Text(metric.summary).textSelection(.enabled)}
            Text(description)
            if !files.isEmpty{EvoMedia(files:files).id(files)}
            TextField("节奏、表演、动作或画风意见",text:$note)
            if !f.id.hasPrefix("preference:"){
                Picker("提炼范围",selection:$layer){ForEach(EvoRule.layers,id:\.self){Text($0).tag($0)}}.pickerStyle(.segmented)
                ratingBar(f,prior)
            }else{Button("查看原始评价"){showSource(f)}}
        }.padding(16).background(surface,in:RoundedRectangle(cornerRadius:14))
    }
    func showSource(_ f:EvoFact){
        browse(source:String(f.id.dropFirst("preference:".count)))
    }
    func rate(_ f:EvoFact,_ grade:String,_ star:Bool){
        let value=EvoRating(grade:grade,note:note,star:star)
        run{db in try db.preference(f,value)}
    }
    func ratingBar(_ f:EvoFact,_ prior:EvoRating?)->some View{
        let star=prior?.star ?? false
        let scope=layer=="风格" ? (f.style.isEmpty ? d.book.style:f.style):(layer=="题材" ? theme:"")
        return HStack{
            ForEach(["优秀","一般","不满意"],id:\.self){grade in Button(grade){rate(f,grade,star)}}
            Button(star ? "取消收藏":"收藏"){rate(f,prior?.grade ?? "",!star)}
            Button("撤销评价"){run{try $0.preference(f,nil)};note=""}
            Button("关联记录"){browse(source:f.group);selection=""}.disabled(f.group.isEmpty)
            Button("提炼候选"){
                run{db in try db.propose(f,layer:layer,scope:scope,scene:f.stage == .art ? "角色":"")}
                page=3
            }
        }
    }
    func card(_ r:EvoRule)->some View{
        VStack(alignment:.leading,spacing:8){
            Text([r.stage.rawValue,r.layer,r.scene,r.state].filter{!$0.isEmpty}.joined(separator:" · ")).foregroundStyle(iris)
            Text(r.action).textSelection(.enabled)
            if r.id=="edit.repeat.v1"{Text("离线边界检查 · 3 个应提醒，2 个不应提醒。与视频画质对照分开统计。").foregroundStyle(.secondary)}
            Text((Looks.presets.first{$0.1==r.scope}?.0 ?? r.scope)+"  "+r.reason).foregroundStyle(.secondary)
            HStack{
                Button("查看依据"){browse(source:r.source)}.disabled(r.source.isEmpty)
                if r.state=="候选" && (try? EvoLab.plan(r)) != nil{Button("安排 12 组对照"){run{try EvoLab.schedule($0,r)};page=3}}
                if ["候选","验证中"].contains(r.state){
                    if let why=EvoGate.decision(r,pairs){Text(why)}
                    else{Button("确认启用"){run{try $0.release(r.id,confirmed:true)}}}
                }
                if r.state != "已停用"{Button("停用"){run{try $0.disable(r.id,reason:"手动停用")}}}
            }
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(surface,in:RoundedRectangle(cornerRadius:12))
    }
    var cloudPairs:[EvoPair]{pairs.filter{$0.rule != "edit.repeat.v1" && $0.rule != PreflightStudy.ruleID && !$0.rule.hasPrefix("outcome:")}}
    @State private var upstream=[String:H3Source.Snapshot]()
    @State private var checking=false
    @State private var checkText=""
    @State private var expanded=false
    func updateSources(_ force:Bool)async{
        guard !checking else{return}
        checking=true;defer{checking=false}
        upstream=H3Source.cached()
        do{
            let n=try await H3Source.refresh(force:force)
            upstream=H3Source.cached()
            if n>=0{checkText="本次更新 \(n)/\(H3Source.all.count) 个来源"+(n==H3Source.all.count ? "":"，未更新项保留旧资料")}
        }catch{checkText="更新中断，保留原资料"}
    }
    func saveSource(_ src:H3Source){
        let revision=upstream[src.id]?.revisions.first
        let id="source:"+src.id+":"+(revision?.id ?? "base")
        let link=revision.map{"https://github.com/"+src.repo+"/commit/"+$0.id} ?? src.web
        let info=revision.map{$0.day+" · "+$0.title+"\n"} ?? ""
        message=""
        run{db in
            try db.fact(EvoFact(id:id,stage:.review,title:src.name,group:id,result:"线索",detail:info+src.plan+"\n"+link,topics:[src.topic]))
        }
        if message.isEmpty{browse(source:id)}
    }
    func sourceRow(_ src:H3Source)->some View{
        let snapshot=upstream[src.id]
        return VStack(alignment:.leading,spacing:8){
            HStack{
                Text(src.name).bold()
                badge(src.topic.rawValue,iris)
                Spacer()
                Button("查看专题"){browse(src.topic)}
                Button("存为线索"){saveSource(src)}
            }
            Text(src.plan).foregroundStyle(.secondary)
            Text(src.web).textSelection(.enabled).foregroundStyle(iris).font(.callout)
            if let snap=snapshot{
                DisclosureGroup("最近提交 · 核查于 "+snap.checked.formatted()){
                    ForEach(snap.revisions){item in
                        VStack(alignment:.leading){
                            Text(item.day+"  "+item.title).textSelection(.enabled)
                            Text("https://github.com/"+src.repo+"/commit/"+item.id).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4)
                    }
                }
            }else{Text("内置资料 · 暂无在线记录").foregroundStyle(.secondary)}
        }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:10))
    }
    var sourcesPanel:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Button{expanded.toggle()}label:{
                    Label("H3 官方与社区进展",systemImage:expanded ? "chevron.down":"chevron.right").font(.headline)
                }.buttonStyle(.plain)
                badge("已缓存 \(upstream.count) / \(H3Source.all.count)",iris)
                Spacer()
                if checking{ProgressView().controlSize(.small)}
                Button("检查更新"){Task{await updateSources(true)}}.disabled(checking)
            }
            if !checkText.isEmpty{Text(checkText).font(.callout)}
            if expanded{
                Text("进入实验页时每日直连检查一次，保留各来源最近三次提交。线索需本地验证，不自动安装或改变拍摄。").foregroundStyle(.secondary)
                ForEach(H3Source.all){src in sourceRow(src)}
            }
        }.padding(14).background(iris.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
        .task{if !CommandLine.arguments.contains("--verify-evo"){await updateSources(false)}else{upstream=H3Source.cached()}}
    }
    @State private var startingLab=false
    func startLab(){
        guard !startingLab,!s.busy,!s.directing else{return}
        guard let bin=Bundle.main.executableURL else{message="未找到实验服务";return}
        let process=Process()
        process.executableURL=bin;process.arguments=["--evo-now"]
        process.standardInput=FileHandle.nullDevice
        process.standardOutput=FileHandle.nullDevice
        process.standardError=FileHandle.nullDevice
        process.terminationHandler={_ in
            Task{@MainActor in startingLab=false;run()}
        }
        do{
            startingLab=true;try process.run()
            status="已请求研究 · 核对生产任务和优云预算"
        }catch{startingLab=false;message="启动实验服务失败 · "+error.localizedDescription}
    }
    var dailyLabReport:some View {
        let trials=cloudPairs
        let finished=trials.filter{$0.a != nil && $0.b != nil}.count
        let scored=trials.filter{$0.score != nil}.count
        let rows=Array(days.prefix(7))
        return VStack(alignment:.leading,spacing:8) {
            Text("每日研究报告").font(.headline)
            Text("图片与视频 · 已配对 \(finished) / \(trials.count) 组 · 已评 \(scored) 组")
            if let day=rows.first {
                dayReport(day)
            } else {Text("等待后台首次巡检").foregroundStyle(.secondary)}
            if rows.count>1 {
                DisclosureGroup("往期巡检记录"){
                    ForEach(Array(rows.dropFirst()),id:\.date){row in
                        dayReport(row)
                    }
                }
            }
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(surface,in:RoundedRectangle(cornerRadius:12))
    }
    private func dayReport(_ day:LabDay)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(day.report(sessions,briefs,c.versions)).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            if let entries=day.history,!entries.isEmpty {
                DisclosureGroup("查看当日运行记录 · "+String(entries.count)) {
                    ForEach(entries.indices,id:\.self){ i in
                        let entry=entries[i]
                        Text(entry.time.formatted(date:.omitted,time:.standard)+"  "+entry.text)
                            .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                            .frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
            }
        }
    }
    var lab:some View{
        VStack(alignment:.leading,spacing:16){
            RefLabPanel(s:s,d:d)
            HStack{
                Label(status,systemImage:"timer").foregroundStyle(iris)
                Spacer()
                Button(startingLab ? "研究中":"立即开机研究"){startLab()}
                    .buttonStyle(.borderedProminent).tint(iris)
                    .disabled(startingLab || s.busy || s.directing || !EvoLab.canRun(c,sessions))
                Button(c.experiment ? "暂停实验":"恢复实验"){change{$0.experiment.toggle()}}
            }
            VStack(alignment:.leading,spacing:10){
                HStack{
                    Stepper("每日额外开机上限 · "+EvoLab.budget(c.minutes),value:Binding(get:{c.minutes},set:{v in change{$0.minutes=v}}),in:120...300,step:15)
                    Spacer()
                    Text("剩余 "+String(max(0,c.minutes-Int(EvoLab.time(sessions)/60)))+" 分钟").monospacedDigit()
                }
                ProgressView(value:min(1,EvoLab.time(sessions)/Double(c.minutes*60))).tint(iris)
                Text("本机时间 00:00–07:00 连续空闲满 15 分钟后自动启动，有正式任务则重新计时。图片预留 20 分钟，视频预留 30 分钟。手动启动无需等待。")
                Text("独立 H3 视频实验 · 720p / 5 秒 / 8 步。与角色图实验共用每日额度。正式任务优先，下载当前样片后交接。").foregroundStyle(.secondary)
                if !c.enabled{Text("请先在管理中启用经验记录与匹配").foregroundStyle(gold)}
                else if s.busy || s.directing{Text("正式任务进行中，暂不启动实验").foregroundStyle(gold)}
                else if sessions.contains(where:{$0.end==nil}){Text("有在途实验，等待后台完成核对").foregroundStyle(gold)}
            }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:12))
            dailyLabReport
            researchPanel(false)
            sourcesPanel
            ForEach(sessions.prefix(8),id:\.id){session in
                Text(session.summary)
            }
            HStack{
                Text("策略验证").font(.title3.bold())
                Spacer()
                Text("仅通过验证的策略可启用").foregroundStyle(.secondary)
            }
            if rules.isEmpty{Text("还没有候选策略，可从经验库提炼。").foregroundStyle(.secondary)}
            ForEach(rules.sorted{$0.id<$1.id}){r in card(r)}
            Text("云端对照").font(.title3.bold())
            if cloudPairs.isEmpty{Text("暂无云端对照样片").foregroundStyle(.secondary)}
            ForEach(cloudPairs){pair in
                VStack(alignment:.leading){
                    Text(pair.story+" · "+pair.scene+" · 种子 \(pair.seed)").bold()
                    Text(pair.reason.isEmpty ? (pair.b==nil ? "等待样片":"等待盲评"):pair.reason)
                    if let a=pair.a{
                        let files=[a,pair.b].compactMap{$0}
                        EvoMedia(files:pair.seed%2==0 ? files:Array(files.reversed())).id(files)
                        if pair.b != nil{Button("视觉质检 · 调用 2 次 API"){judge(pair)}.disabled(busy)}
                    }
                }
            }
        }
    }
    func judge(_ pair:EvoPair){
        guard let a=pair.a,let b=pair.b else{return}
        busy=true
        Task{
            defer{busy=false}
            do{
                let video=rules.contains{$0.id==pair.rule && LabVideo.accepts($0)}
                try EvoLab.validate(a,video:video);try EvoLab.validate(b,video:video)
                let (client,model)=try d.critic(s)
                func assess(_ url:URL)async throws->(reason:String,approved:Bool,verdict:String) {
                    if video {
                        let v=try await client.inspectFilm(url,images:[],goal:pair.goal,model:model,cut:nil)
                        return (v.reason,v.approved,v.verdict)
                    }
                    let x=try await client.judgePicture(url,context:pair.goal,anchors:[],model:model)
                    return (x.reason,x.approved,x.verdict)
                }
                let x=try await assess(a),y=try await assess(b)
                var p=pair;p.reason=x.reason+" / "+y.reason
                p.comparable=[x,y].allSatisfy{["pass","fail"].contains($0.verdict)}
                p.severe=x.approved && !y.approved && p.comparable
                p.score=p.comparable ? (x.approved==y.approved ? 0:y.approved ? 1:-1):nil
                run{db in try db.put("pair",p.id,p);if p.severe{try db.disable(p.rule,reason:"新增画面缺陷")}}
            }catch{message=error.localizedDescription}
        }
    }
    var projectPolicy:String {
        guard d.book.experienceEnabled==true else{return "本项目未启用经验"}
        let version="v1.0."+String(d.book.experienceVersion ?? 0)
        if !c.enabled || c.observe{return version+" · 未应用"}
        return version+" · "+String(c.rules(d.book).count)+" 条范围匹配"
    }
    var history:some View{
        VStack(alignment:.leading,spacing:14){
            Text("当前工程 · "+d.book.title+" · "+projectPolicy)
            ForEach(c.versions.reversed()){v in
                VStack(alignment:.leading,spacing:8){
                    Text(v.version+" · "+v.note).font(.headline)
                    Text(v.when.formatted()).foregroundStyle(.secondary)
                    ForEach(v.active){r in Button(r.action){browse(source:r.source)}}
                    if v.number==c.current.number{
                        if d.book.experienceEnabled==true && d.book.experienceVersion != v.number {
                            let token="pin."+key+"."+String(v.number)
                            Button(confirm==token ? "确认升级后续制作":"预览工程升级"){
                                if confirm==token{
                                    d.book.experienceVersion=v.number
                                    do{try d.save();message="已更新项目版本，保留原有片段"}catch{message=error.localizedDescription}
                                    confirm=""
                                }else{
                                    var preview=d.book;preview.experienceVersion=v.number
                                    let list=c.rules(preview).map(\.action)
                                    message=list.isEmpty ? "当前无可应用规则，升级仅更新版本。":"保留已有片段。匹配范围 · "+list.joined(separator:"、")
                                    confirm=token
                                }
                            }.disabled(s.busy || s.directing || d.automated)
                        }
                    }else{
                        Button(confirm==v.version ? "确认回退":"回退到此版本"){
                            if confirm==v.version{run{try $0.rollback(v.number)};confirm=""}else{confirm=v.version}
                        }
                    }
                }.padding().frame(maxWidth:.infinity,alignment:.leading).background(surface,in:RoundedRectangle(cornerRadius:12))
            }
        }
    }
    var data:some View{
        VStack(alignment:.leading,spacing:16){
            Text("学习设置").font(.title3.bold())
            HStack{Text(d.book.title).lineLimit(1);TextField("当前工程题材，例如武侠",text:$theme);Button("保存题材"){change{$0.themes[key]=theme.clean}}}
            Toggle("启用经验记录与匹配",isOn:Binding(get:{c.enabled},set:{v in change{$0.enabled=v}}))
            Toggle("仅观察，不应用策略",isOn:Binding(get:{c.observe},set:{v in change{$0.observe=v}}))
            Divider()
            Text("本地数据与备份").font(.title3.bold())
            HStack{
                Button("只读预览"){scan(true,true)}
                Button("增量导入"){scan(false,false)}
                Button("完整重扫"){scan(false,true)}
                Button("打开本地经验库"){NSWorkspace.shared.open(Evo.root)}
                if busy{ProgressView().controlSize(.small)}
            }.disabled(busy)
            Text("缺失原文件 \(events.filter{$0.file.map{!FileManager.default.fileExists(atPath:$0.path)} ?? false}.count) 条 · 失效素材保留记录")
            HStack{
                Button("备份"){run{let url=Evo.root.appendingPathComponent(UUID().uuidString+".sqlite3");try $0.backup(to:url);message=url.lastPathComponent}}
                Button("从备份恢复经验与评价"){let p=NSOpenPanel();if p.runModal() == .OK,let u=p.url{run{try $0.backup(to:Evo.root.appendingPathComponent(UUID().uuidString+".sqlite3"));try $0.restore(u)}}}
            }
            Button("清理已停用且未发布的 30 天前实验缓存"){run{db in let n=try db.removeOldExperiments();message="已清理 "+String(n)+" 个实验文件"}}
            Divider()
            Text("手记").font(.title3.bold())
            Picker("笔记专题",selection:$memoTopic){
                Text("通用").tag(Optional<Craft>.none)
                ForEach(Craft.allCases,id:\.rawValue){Text($0.rawValue).tag(Optional($0))}
            }.frame(maxWidth:320)
            TextField("新增拍摄笔记",text:$memo)
            Button("保存经验线索"){message="";run{try $0.fact(EvoFact(id:UUID().uuidString,stage:.review,title:d.book.title,group:key,result:"线索",detail:memo,topics:memoTopic.map{[$0]}))};if message.isEmpty{memo="";message="已保存到经验库"}}.disabled(memo.clean.isEmpty)
        }
    }
    func scan(_ preview:Bool,_ reset:Bool){
        busy=true
        let history=Recovery.shared.events
        Task{
            defer{busy=false}
            do{message=try await Task.detached{if !preview{try Evo.seed(history)};return try Evo.scan(preview,reset:reset)}.value;run()}
            catch{message=error.localizedDescription}
        }
    }
}

extension EvolutionView {
    func updateChart(_ force:Bool)async{
        guard !loadingChart else{return}
        loadingChart=true;defer{loadingChart=false}
        do{chart=try await DramaChart.update(force);chartNote=""}
        catch{chartNote="本次未更新，以下以标注日期为准"}
    }
    var editStudy:some View {
        let lane=EditLane(track:studyTrack,platform:studyPlatform)
        return VStack(alignment:.leading,spacing:9){
            HStack{
                Text("剪辑研究").font(.headline)
                Picker("作品",selection:$studyTrack){ForEach(EditTrack.allCases,id:\.self){Text($0.rawValue)}}.pickerStyle(.segmented)
                Picker("版本",selection:$studyPlatform){
                    Text("原片").tag(nil as Destination?)
                    ForEach(Destination.allCases){Text($0.rawValue).tag(Optional($0))}
                }.frame(width:200)
            }
            Text(lane.track.craft+" "+lane.focus)
            Text("已评价 \(editHistory.0) 部 · "+(editHistory.1.map{"偏好开场「"+$0+"」"} ?? "待积累")+" · 最近 30 部同类素材，至少 3 部优秀且优秀率达 75% 才建议，平票保留原策略。").font(.caption).foregroundStyle(iris)
            Text("在发布前剪辑中标记实际剪法，另存后评价。可在作品复盘撤销或更改。个人偏好与平台流量分开。").font(.caption).foregroundStyle(.secondary)
        }.padding(16).background(surface,in:RoundedRectangle(cornerRadius:14))
        .task(id:lane){editHistory=lane.history()}
    }
    var study:some View {
        VStack(alignment:.leading,spacing:14){
            editStudy
            researchPanel(true)
            HStack{
                Label("短剧风向",systemImage:"chart.line.uptrend.xyaxis").font(.title3.bold())
                Spacer()
                if loadingChart{ProgressView().controlSize(.small)}
                Button("更新热搜"){Task{await updateChart(true)}}.disabled(loadingChart)
            }
            VStack(alignment:.leading,spacing:9){
                if !chartNote.isEmpty{Text(chartNote).foregroundStyle(gold)}
                if let chart{
                    Text("红果短剧热搜前三 · "+chart.day+" · 我爱剧本整理").bold()
                    ForEach(chart.titles.indices,id:\.self){i in Text("\(i+1)   "+chart.titles[i])}
                    Text(DramaChart.link).textSelection(.enabled).foregroundStyle(iris)
                }
                DisclosureGroup("历史样本 · 2026-12-20 · DataEye 剧查查日榜转述"){
                    VStack(alignment:.leading,spacing:8){
                        Text("红果漫剧热播第一《万妖图录传第十六季》 · 热度 1.1 亿")
                        Text("红果 AI 短剧热播第一《持械入宋：第十二季》 · 热度 1.1 亿")
                        Text("抖音漫剧热播第二《八零姐妹：生恩养恩都是恩》 · 当日播放 1.4 亿")
                        Text("https://duan.cn/daily/2026-12-21").foregroundStyle(iris)
                    }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                }
                Text("热搜、热度与播放分开看。长系列已有观众，不能仅凭排名认定题材或镜头有效。").foregroundStyle(.secondary)
            }.padding(16).background(surface,in:RoundedRectangle(cornerRadius:14))
            HStack{
                Text("作品与技法").font(.title3.bold())
                Spacer()
                Picker("分类",selection:$studyFilter){
                    Text("全部").tag("")
                    ForEach([Craft.image,.motion,.cut,.story,.audio],id:\.rawValue){t in Text(t.rawValue).tag(t.rawValue)}
                }.labelsHidden().frame(width:155)
            }
            ForEach(FilmStudy.cases.filter{studyFilter.isEmpty || $0.topic.rawValue==studyFilter}){item in
                VStack(alignment:.leading,spacing:10){
                    HStack{
                        badge(item.topic.rawValue,iris)
                        Text(item.name).font(.headline)
                        Spacer()
                        Button("设计试拍"){suggest(item.id)}.disabled(busy || s.busy)
                        Button("查看同类记录"){browse(item.topic)}
                        Button(events.contains{$0.id==item.fact.id} ? "查看线索":"存为线索"){
                            message="";run{try $0.fact(item.fact)}
                            if message.isEmpty{browse(source:item.fact.id)}
                        }
                    }
                    Text(item.observation).foregroundStyle(.secondary)
                    Text("试拍  "+item.trial)
                    Text("对照  "+item.measure).foregroundStyle(iris)
                    DisclosureGroup("资料出处"){Text(item.source).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
                }.padding(16).background(surface,in:RoundedRectangle(cornerRadius:14))
            }
        }.task{chart=DramaChart.cached();if !CommandLine.arguments.contains("--verify-evo"){await updateChart(false)}}
    }
}

struct RefLabPanel:View {
    @ObservedObject var s:Studio
    @ObservedObject var d:Director
    @State private var selected:UUID?
    @State private var output=""
    @State private var show=false
    var body:some View {
        let jobs=s.jobs.filter{($0.flowProject.map{$0==d.book.id} ?? ($0.creationGoal?.hasPrefix(d.book.title+" · ")==true)) && $0.mode=="参考图视频" && $0.shotRoute?.steps==8 && $0.h3Writing != nil}
        VStack(alignment:.leading,spacing:10){
            Label("H3 多参考 · 离线对照",systemImage:"rectangle.split.2x1").font(.headline)
            Text("沿用同镜图序、帧位和种子，对比独立造型与人物绑定。仅检查工作流结构，使用占位文件，不上传或开机。").foregroundStyle(.secondary)
            if jobs.isEmpty {Text("当前项目暂无 8 步多参考任务")}
            else {
                HStack {
                    Picker("历史任务",selection:$selected){
                        Text("选择镜头").tag(nil as UUID?)
                        ForEach(jobs){job in Text((job.creationGoal ?? "")+" · "+String(job.id.uuidString.prefix(6))).tag(Optional(job.id))}
                    }
                    Button("对照预检"){
                        guard let job=jobs.first(where:{$0.id==selected}) else{return}
                        do {
                            let rows=try RefLabReplay.pair(job)
                            output=rows[0].0==rows[1].0 ? "图序通过 · 本镜两版提示词相同":"图序通过 · 提示词存在差异"
                            output+="\n\nA · 原版\n"+rows[0].0+"\n\nB · 造型绑定\n"+rows[1].0
                        }catch{output=(error as? Issue)?.text ?? error.localizedDescription}
                        show=true
                    }.disabled(selected==nil)
                }
            }
        }.panel().sheet(isPresented:$show){
            VStack{ScrollView{Text(output).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)};Button("完成"){show=false}}.padding().frame(width:880,height:590)
        }
    }
}
