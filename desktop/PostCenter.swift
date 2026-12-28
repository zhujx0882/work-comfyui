import SwiftUI
import WebKit
import UniformTypeIdentifiers

@MainActor final class PublisherStore:ObservableObject {
    var browseMovies=false
    static let root=Project.library.appendingPathComponent("发布中心")
    @Published var book=PostBook(file:root.appendingPathComponent("任务.json"))
    @Published var urls=[URL]()
    @Published var cover:URL?
    @Published var movie=true
    @Published var ai=true
    @Published var adapt=false
    @Published var animationCategory=false
    @Published var suggestedCover=true
    @Published var covers=[Destination:URL]()
    @Published var track=EditTrack.short
    @Published var intent="自然讨论"
    @Published var brief=""
    @Published var targets:Set<Destination>=[.bili,.douyin,.red]
    @Published var drafts=[Destination:PostText]()
    @Published var scheduled=false
    @Published var due=Date().addingTimeInterval(3600)
    @Published var status=""
    @Published var busy=false
    @Published var error=""
    @Published var blocked=false
    @Published var selected=Destination.bili
    @Published var logins=[Destination:LoginIndicator]()
    private var checks=[Destination:Task<Void,Never>]()
    static let platforms:[Destination]=[.bili,.douyin,.red]
    @Published var refreshing=false
    @Published var legacy=[String:URL]()
    private var managers=[Destination:PostBrowser]()
    func openManager(_ target:Destination){
        let browser=managers[target] ?? PostBrowser(target)
        managers[target]=browser
        browser.panel.makeKeyAndOrderFront(nil)
        browser.web.load(URLRequest(url:target.manager))
    }
    private var refreshQueued=false
    func refreshStatus()async {
        if refreshing {refreshQueued=true;return}
        let snapshot=book.jobs.filter{$0.canCheck}
        guard !refreshing,!blocked,!snapshot.isEmpty else{return}
        refreshing=true
        defer{
            refreshing=false
            if refreshQueued {
                refreshQueued=false
                Task {await self.refreshStatus()}
            }
        }
        let results=await PostReader.probe(snapshot)
        guard !Task.isCancelled,!blocked else{return}
        var next=book.jobs
        for i in next.indices where next[i].canCheck {
            guard let result=results[next[i].id] else{continue}
            if result.outcome.matched {next[i].lastMatch=result}
            next[i].observation=result
        }
        do{try book.commit(next)}catch{self.error=error.localizedDescription}
    }
    func refreshAccounts(){
        for t in Self.platforms {watch(t)}
    }
    func stopChecks(){
        for check in checks.values {check.cancel()}
        checks.removeAll()
    }
    func watch(_ destination:Destination){
        let t:Destination=destination == .album ? .red:destination
        checks[t]?.cancel()
        logins[t] = .checking
        checks[t]=Task { [weak self] in
            guard let self else{return}
            var probe:WKWebView?
            var previous:WKWebView?
            var started=Date()
            defer{probe?.stopLoading()}
            while !Task.isCancelled {
                let live=[destination,t,.album].compactMap{self.browsers[$0]}.first{
                    $0.target.url.host==t.url.host && $0.panel.isVisible
                }?.web
                if live==nil && (probe==nil || previous !== probe || Date().timeIntervalSince(started)>90) {
                    let web=PublishingProfile.makeView()
                    probe=web
                    web.load(URLRequest(url:t.url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:25))
                }
                guard let web=live ?? probe else{return}
                if web !== previous {started=Date();previous=web}
                let result=await LoginIndicator.inspect(web,for:t)
                guard !Task.isCancelled else{return}
                let elapsed=Date().timeIntervalSince(started)
                let state:LoginIndicator=result == .unknown && elapsed<10 ? .checking:result
                if logins[t] != state {logins[t]=state}
                do {try await Task.sleep(for:.seconds(live != nil || elapsed<12 ? 2:8))} catch{return}
            }
        }
    }
    private var browsers=[Destination:PostBrowser]()
    var ordered:[Destination] {Destination.allCases.filter{targets.contains($0)}}
    var ready:[PostJob] {book.jobs.filter{$0.stage == .ready}}
    init(){
        do{try book.load()}catch{self.error="无法读取任务文件，已暂停写入。"+error.localizedDescription;blocked=true}
    }
    func use(_ files:[URL],movie:Bool,description:String=""){
        guard !busy,!files.isEmpty else{return}
        urls=files;self.movie=movie;covers.removeAll();cover=nil;brief=description
        targets=movie ? [.bili,.douyin,.red]:[.album]
        animationCategory=false
        selected=movie ? .bili:.album
        status="";scheduled=false;drafts=[:];ai=true
    }
    func pick(movie:Bool,poster:Bool=false){
        let p=NSOpenPanel();p.allowedContentTypes=movie ? [.mpeg4Movie,.quickTimeMovie]:[.jpeg,.png]
        p.allowsMultipleSelection = !movie && !poster
        guard p.runModal() == .OK else{return}
        if poster {cover=p.url;return}
        guard p.urls.count<=9 else{error="每次最多选择 9 张图片。";return}
        use(p.urls,movie:movie)
    }
    func write(_ studio:Studio)async {
        guard !busy else{return}
        busy=true;defer{busy=false}
        do {
            let writer=try studio.unifiedWriter()
            status="正在撰写平台文案…"
            let entries=try await writer.client.postCopy(brief,for:ordered,model:writer.model,intent:intent,track:track)
            drafts.merge(entries){_,new in new}
            status=writer.model+" · 已生成，请检查文案和话题"
        }catch{self.error=error.localizedDescription;status="未替换原文"}
    }
    func stage()async {
        guard !busy,!blocked else{return}
        let source=PostSource(urls:urls,movie:movie,adapt:adapt,cover:cover,ai:ai,targets:ordered,drafts:drafts,date:scheduled ? due:Date(),customCovers:covers)
        if scheduled && due<=Date(){error="请选择未来的提醒时间。";return}
        busy=true;defer{busy=false}
        let dir=Self.root.appendingPathComponent(UUID().uuidString)
        do {
            status="检查重复任务…"
            let key=try await source.key()
            try book.validate(key,source.targets)
            status="正在本机准备画幅、封面和发布文件…"
            var jobs=try await source.package(in:dir,key:key)
            for i in jobs.indices {
                let target=jobs[i].target
                jobs[i].animationCategory=target == .bili && animationCategory
                jobs[i].suggestedCover=suggestedCover && (target == .bili || target == .douyin) &&
                    source.cover == nil && source.customCovers[target] == nil
            }
            try book.commit(jobs+book.jobs)
            status="已保存 "+String(jobs.count)+" 份发布包，请在发布队列核对。"
        }catch{
            try? FileManager.default.removeItem(at:dir)
            status="准备中断";self.error=error.localizedDescription
        }
    }
    func fromFinished(_ project:Project,studio:Studio)async {
        guard !blocked,project.autoPost==true,project.completed else{return}
        while busy {
            do{try await Task.sleep(for:.milliseconds(500))}catch{return}
        }
        busy=true;defer{busy=false}
        let dir=Self.root.appendingPathComponent(UUID().uuidString)
        do{
            let writer=try studio.unifiedWriter()
            let movie=project.png != true
            let channels:[Destination]=movie ? Destination.allCases:[.album]
            let brief=project.adaptation ?? project.shots.joined(separator:"\n")
            let source=PostSource(urls:[project.finalURL],movie:movie,adapt:false,cover:nil,ai:true,targets:channels,drafts:[:],date:Date())
            let key=try await source.key()
            try book.validate(key,channels)
            status="正在为 "+project.prefix+" 准备发布文案…"
            #if TESTING
            guard let service=studio.testWriter else{throw Issue("请配置测试服务")}
            #else
            let service=writer.client
            #endif
            let text=try await service.postCopy(brief,for:channels,model:writer.model)
            let package=PostSource(urls:source.urls,movie:movie,adapt:false,cover:nil,ai:true,targets:channels,drafts:text,date:Date())
            let jobs=try await package.package(in:dir,key:key)
            try book.commit(jobs+book.jobs)
            status=project.prefix+" 发布包已就绪，请核对各平台文案"
        }catch{
            try? FileManager.default.removeItem(at:dir)
            status="自动准备中断，成片已保留，可从生成记录重新准备。"+error.localizedDescription
        }
    }
    func revise(_ job:PostJob,_ copy:PostText)throws {
        var list=book.jobs
        guard let index=list.firstIndex(where:{$0.id==job.id}),list[index].stage == .waiting || list[index].stage == .ready,
              !copy.title.clean.isEmpty,!copy.body.clean.isEmpty else{throw Issue("请填写标题和正文，并核对任务是否仍待分发。")}
        list[index].copy=copy
        list[index].automatic=false
        let revised=list[index]
        try book.commit(list)
        try (copy.title+"\n\n"+revised.caption).write(to:job.folder.appendingPathComponent("发布文案.txt"),atomically:true,encoding:.utf8)
    }
    func enableTimer(_ job:PostJob){
        guard let i=book.jobs.firstIndex(where:{$0.id==job.id && $0.stage == .waiting}),job.due>Date() else{return}
        var next=book.jobs
        next[i].automatic = !(job.automatic ?? false)
        do {try book.commit(next)}catch{self.error=error.localizedDescription}
    }
    func tick(){
        guard !blocked else{return}
        do {
            let now=Date()
            let ids=try book.activate(now)
            if !ids.isEmpty {
                status="定时任务已到点，请核对后分发"
                NSApp.requestUserAttention(.informationalRequest)
                NSApp.dockTile.badgeLabel=String(ready.count)
                let triggered=ready.filter{ids.contains($0.id) && $0.shouldAssist(at:now)}
                distribute(triggered)
            }
        }catch{self.error=error.localizedDescription}
    }
    func activeForm(for job:PostJob)->PostBrowser? {
        guard let browser=browsers[job.target],browser.job?.id==job.id,browser.panel.isVisible else{return nil}
        return browser
    }
    func canTransfer(_ id:UUID)->Bool {
        !blocked && book.jobs.contains{$0.id==id && $0.stage == .review && !$0.confirmedByPage}
    }
    func reserveSubmission(_ job:PostJob)->Bool {
        guard canTransfer(job.id),let i=book.jobs.firstIndex(where:{$0.id==job.id}),
              book.jobs[i].target == job.target,book.jobs[i].submissionAttempt==nil,
              book.jobs[i].submitted==nil,book.jobs[i].transfer?.step == .ready,
              book.jobs[i].copy.title==job.copy.title,book.jobs[i].caption==job.caption,
              book.jobs[i].files==job.files else{return false}
        var next=book.jobs
        next[i].submissionAttempt=Date()
        next[i].transfer=PostTransfer(step:.submitting,percent:nil,detail:"已记录本次发布尝试，若未收到回执，请先核对作品管理。")
        do{try book.commit(next);return true}catch{self.error=error.localizedDescription;return false}
    }
    func recordTransfer(_ id:UUID,_ state:PostTransfer){
        guard canTransfer(id),let i=book.jobs.firstIndex(where:{$0.id==id}) else{return}
        var next=book.jobs
        if next[i].submissionAttempt != nil && ![.submitting,.receipt,.rejected,.needsInput].contains(state.step){return}
        next[i].transfer=state
        if state.step == .receipt {next[i].submitted=state.at}
        do{try book.commit(next)}catch{self.error=error.localizedDescription}
    }
    func browse(_ target:Destination,job:PostJob?=nil,auto:Bool=false,autoSubmit:Bool=false){
        let browser=browsers[target] ?? PostBrowser(target)
        browsers[target]=browser
        if let old=browser.job,old.id != job?.id, browser.panel.isVisible {
            error="请先核对并关闭 "+target.rawValue+" 正在使用的投稿窗口。";browser.panel.makeKeyAndOrderFront(nil);return
        }
        browser.allowed={ [weak self] in self?.canTransfer($0)==true }
        browser.onTransfer={ [weak self] in self?.recordTransfer($0,$1) }
        browser.onClose={ [weak self] in
            if job != nil {Task {await self?.refreshStatus()}}
        }
        browser.reserve={ [weak self] in self?.reserveSubmission($0)==true }
        browser.show(job,automatic:auto,autoSubmit:autoSubmit)
        if !checks.isEmpty {watch(target)}
    }
    func set(_ job:PostJob,_ stage:PostStage,note:String="")throws {
        var next=book.jobs
        guard let i=next.firstIndex(where:{$0.id==job.id}),next[i].stage==job.stage,
              next[i].submissionAttempt==nil,!next[i].confirmedByPage,job.stage != .sent,job.stage != .cancelled else{throw Issue("任务状态已变化，请重新核对。")}
        next[i].observation=nil;next[i].stage=stage;next[i].note=note
        if stage == .sent {next[i].submitted=Date()}
        try book.commit(next)
        if let browser=browsers[job.target],browser.job?.id==job.id,stage != .review {
            browser.stop();browser.panel.close();browser.job=nil
        }
        if ready.isEmpty {NSApp.dockTile.badgeLabel=nil}
    }
    func change(_ job:PostJob,_ stage:PostStage){
        do{try set(job,stage)}catch{self.error=error.localizedDescription}
    }
    func distribute(_ jobs:[PostJob],autoSubmit:Bool=false){
        var seen=Set<Destination>()
        var loggedOut=[String]()
        if status.contains("已保留待分发任务") {status=""}
        for job in jobs where job.actionable {
            if autoSubmit && logins[job.target == .album ? .red:job.target] == .no {
                loggedOut.append(job.target.rawValue)
                continue
            }
            guard seen.insert(job.target).inserted else{continue}
            if let old=browsers[job.target],old.panel.isVisible,let prior=old.job,prior.id != job.id {
                error="请先完成已打开的投稿。";continue
            }
            do {
                try job.checkFiles()
                try set(job,.review)
                browse(job.target,job:job,auto:job.stage == .ready,autoSubmit:autoSubmit && job.stage == .ready)
            }catch{
                try? set(job,.failed,note:error.localizedDescription)
                self.error=error.localizedDescription
            }
        }
        if !loggedOut.isEmpty {
            status=loggedOut.joined(separator:"、")+" 需登录，已保留待分发任务。请点上方账号登录，再分发对应任务。"
        }
    }
}

struct PostCenter:View {
    @ObservedObject var store:PublisherStore
    @ObservedObject var studio:Studio
    @State private var batch=[PostJob]()
    @State private var action:PostStage?
    @State private var replaceCopy=false
    @State private var editClip:ExhibitAsset?
    @State private var detail:PostJob?
    @State private var timerJob:PostJob?
    private var available:[PostJob] {
        var seen=Set<Destination>()
        return store.ready.reversed().filter{seen.insert($0.target).inserted}
    }
    var inspecting=false
    @State private var page=0
    @State private var scope=0
    @State private var query=""
    @State private var expanded:UUID?
    private var filtered:[PostJob] {
        store.book.jobs.filter{job in
            let group=job.stage == .ready || job.stage == .waiting ? 1:
                job.stage == .cancelled || job.observation?.outcome == .live || job.observation?.outcome == .privateOnly ? 3:2
            return (scope==0 || scope==group) && (query.clean.isEmpty || (job.copy.title+job.target.rawValue+job.visibleStatus).localizedCaseInsensitiveContains(query.clean))
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            StudioSections(selection:$page,items:[
                ("准备发布","square.and.pencil",store.urls.isEmpty ? "素材与文案":"已选 \(store.urls.count) 份素材"),
                ("发布队列","tray.full","待分发 \(store.ready.count) · 共 \(store.book.jobs.count) 条"),
                ("平台账号","person.crop.circle","登录与验证")
            ])
            if !store.status.isEmpty {HStack{if store.busy {ProgressView().controlSize(.small)};Text(store.status).foregroundStyle(iris)}}
            ScrollView {
                VStack(alignment:.leading,spacing:14){
                    if page==0 {composer}
                    else if page==1 {queue}
                    else {accounts}
                }.padding(.vertical,6).padding(.horizontal,2)
            }.id(page)
        }
        .onAppear{if !inspecting {store.refreshAccounts()}}
        .onDisappear{if !inspecting {store.stopChecks()}}
        .task {if !inspecting {await store.refreshStatus()}}
        .alert("核对发布任务",isPresented:Binding(get:{action != nil},set:{if !$0{action=nil}})){
            Button("返回",role:.cancel){}
            if action == .review {
                if !batch.isEmpty && batch.allSatisfy({$0.stage == .ready}) {
                    Button("上传并自动发布（每条一次）"){store.distribute(batch,autoSubmit:true)}
                }
                Button("仅辅助上传"){store.distribute(batch)}
            }else if let job=batch.first,let next=action {
                Button(next == .sent ? "我已在平台提交":"确认取消本机任务"){store.change(job,next)}
            }
        }message:{
            Text(batch.map{$0.target.rawValue+" · "+$0.copy.title}.joined(separator:"\n")+"\n"+(action == .review ? "请先核对以上账号、作品和文案。自动发布会核对视频 AI 声明，按发布包设置处理推荐封面和动画分区，并清理未选用的生活记录、记录、剪辑旧标签。图文标识请在网页核对。逐条点击「发布」或「立即投稿」，可能公开发布。同时选中小红书视频和图文时会发布两篇笔记。选择仅辅助上传则不会提交。":action == .sent ? "仅登记提交，审核状态以平台为准。":"只取消本机待办，不会撤销网页上传或投稿。"))
        }
        .alert("授权到点上传这份素材？",isPresented:Binding(get:{timerJob != nil},set:{if !$0{timerJob=nil}})){
            Button("返回",role:.cancel){}
            if let timerJob {Button("启用定时辅助"){store.enableTimer(timerJob)}}
        }message:{
            if let j=timerJob {Text(j.target.rawValue+" · "+j.copy.title+" · "+j.due.formatted()+"。到点将尝试向当时登录的账号上传和填写文案，请保持智驾打开并核对账号。逾期两分钟不再自动上传。最终提交仍由你确认。")}
        }
        .alert("替换已选平台的文案？",isPresented:$replaceCopy){
            Button("取消",role:.cancel){}
            Button("生成并替换"){Task{await store.write(studio)}}
        }
        .alert("发布中心",isPresented:Binding(get:{!store.error.isEmpty},set:{if !$0{store.error=""}})){
            Button("知道了"){store.error=""}
        }message:{Text(store.error)}
        .sheet(item:$editClip){clip in
            let entry=Exhibit(id:clip.url.path,title:store.drafts[store.selected]?.title ?? "",date:Date(),source:"发布中心",goal:store.brief,caption:"作品简介",assets:[clip])
            GalleryEditor(asset:clip,entry:entry,studio:studio,track:store.track,target:store.selected){url in
                store.urls=[url];store.cover=url.deletingLastPathComponent().appendingPathComponent("封面.jpg")
                store.status="已选剪辑版和封面，原稿保留，请核对看点再准备发布包"
            }
        }
        .sheet(item:$detail){job in PostPreview(job:job,store:store)}
    }
    private var accounts:some View {
            VStack(alignment:.leading,spacing:10){
                HStack{
                    Text("平台账号").font(.headline)
                    Spacer()
                    Button {store.refreshAccounts()} label:{Label("刷新状态",systemImage:"arrow.clockwise")}
                }
                HStack(spacing:10){
                    ForEach(PublisherStore.platforms){t in
                        let state=store.logins[t] ?? .checking
                        Button {store.browse(t)} label:{
                            VStack(alignment:.leading,spacing:7){
                                Text(t == .red ? "小红书":t.rawValue).font(.headline)
                                HStack(spacing:6){
                                    Circle().fill(state.tint).frame(width:8,height:8)
                                    Text(state.rawValue).foregroundStyle(state.tint).font(.callout.bold())
                                    Spacer()
                                    Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                }
                            }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                             .background(soft,in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                Text("自动保留本机登录 · 重启后进入此页自动核对。小红书图文与视频共用登录。平台要求验证时，请点击卡片重新登录。").font(.callout).foregroundStyle(.secondary)
            }.panel()
    }
    private var composer:some View {
            VStack(alignment:.leading,spacing:12){
                HStack{
                    Text("发布素材").font(.headline)
                    Spacer()
                    Button("选择成片"){store.browseMovies=true;studio.tab=4}
                    Menu("最近生成"){
                        ForEach(studio.jobs.filter{$0.completed}.prefix(12)) {job in
                            Button(String((job.creationGoal ?? job.mode).prefix(28))+" · "+job.prefix){
                                store.use([job.finalURL],movie:job.png != true,description:job.adaptation ?? job.shots.joined(separator:"\n"))
                            }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(iris).disabled(!studio.jobs.contains{$0.completed})
                    Button("导入视频"){store.pick(movie:true)}
                    Button("导入图片"){store.pick(movie:false)}
                }
                if store.urls.isEmpty {
                    VStack(spacing:14){
                        Image(systemName:"photo.on.rectangle.angled").font(.system(size:34)).foregroundStyle(iris)
                        Text("选择要发布的作品").font(.title3.bold())
                        Text("可从作品库按剧集挑选，也可导入本机视频或图片。").foregroundStyle(.secondary)
                        Button("打开作品库"){studio.tab=4}.solid()
                    }.frame(maxWidth:.infinity).padding(.vertical,50).background(graphite,in:RoundedRectangle(cornerRadius:14))
                }else{
                    Divider()
                    editor
                }
            }.panel().disabled(store.busy || store.blocked)
    }
    @ViewBuilder private var queue:some View {
            HStack{
                Text("分发与记录").font(.headline)
                if store.refreshing {ProgressView().controlSize(.small)}
                Button(store.refreshing ? "核对中…" : "刷新发布状态"){Task{await store.refreshStatus()}}
                    .disabled(store.refreshing || !store.book.jobs.contains{$0.canCheck})
                Spacer()
                Button("一键分发 · "+String(available.count)+" 个平台"){batch=available;action = .review}.solid().disabled(available.isEmpty || scope>1 || !query.clean.isEmpty)
            }
            ForEach(available.filter{store.logins[$0.target == .album ? .red:$0.target] == .no}) { job in
                HStack {
                    Label(job.target.rawValue+" 需要登录 · 已保留待分发任务",systemImage:"person.crop.circle.badge.exclamationmark")
                    Spacer()
                    Button("登录"+job.target.rawValue){store.browse(job.target)}
                }.foregroundStyle(.orange)
            }
            DisclosureGroup("分发规则与定时说明") {
            Text("每个平台优先处理最早入队的一份。分发时可选自动发布，每条任务只提交一次。定时默认提醒，可单独开启上传辅助。定时公开请在平台内设置。").font(.callout).foregroundStyle(.secondary)
            Text("刷新只读取平台作品管理页。当前页未见时，请先核对账号和分页，避免重复投稿。").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Picker("状态",selection:$scope){
                    Text("全部").tag(0);Text("待分发与定时").tag(1);Text("跟进中").tag(2);Text("已发布与取消").tag(3)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth:490)
                TextField("搜索标题、平台或状态",text:$query).controlSize(.large)
            }
            let jobs=filtered
            if jobs.isEmpty {ContentUnavailableView("没有符合条件的发布任务",systemImage:"tray")}
            LazyVStack(spacing:9){ForEach(jobs){job in row(job)}}
    }
    @ViewBuilder var editor:some View {
        Text(store.urls.map(\.lastPathComponent).joined(separator:"、")).font(.callout.bold()).lineLimit(3)
        if store.movie {
            HStack{
                Button("发布前剪辑…"){if let url=store.urls.first{editClip=ExhibitAsset(url:url,label:"原片")}}
                Button(store.cover?.lastPathComponent ?? "自动封面 · 更换…"){store.pick(movie:false,poster:true)}
                if store.cover != nil {Button("恢复自动"){store.cover=nil}}
            }
            Picker("剪辑类型",selection:$store.track){
                ForEach(EditTrack.allCases,id:\.self){Text($0.rawValue)}
            }.pickerStyle(.segmented)
            if store.targets.contains(store.selected),store.selected != .album{
                ReleaseCoverPanel(store:store,studio:studio,platform:store.selected).id(store.selected.rawValue+(store.urls.first?.path ?? ""))
            }
            Toggle("适配横竖屏 · B 站横版，抖音和小红书竖版，保留原比例并补黑边，最高 2K",isOn:$store.adapt)
            HStack {
                ForEach(Destination.allCases){t in
                    Toggle(t.rawValue,isOn:Binding(get:{store.targets.contains(t)},set:{on in
                        if on {store.targets.insert(t);store.selected=t}
                        else{store.targets.remove(t);store.selected=store.ordered.first ?? .bili}
                    }))
                }
            }
        }
        if !store.targets.isEmpty {
            Picker("结尾引导",selection:$store.intent){
                ForEach(["自然讨论","追看下集","实用收藏","不引导"],id:\.self){Text($0)}
            }.pickerStyle(.segmented)
            TextField("作品简介、看点和受众",text:$store.brief,axis:.vertical).lineLimit(2...5)
            HStack{
                Button("DeepSeek 生成各平台文案"){
                    if store.ordered.contains(where:{store.drafts[$0] != nil}) {replaceCopy=true}
                    else{Task{await store.write(studio)}}
                }.disabled(store.brief.clean.isEmpty)
                Text("发送简介、目标和平台名").font(.caption).foregroundStyle(.secondary)
            }
            Picker("编辑文案",selection:$store.selected){
                ForEach(store.ordered){t in Text(t.rawValue).tag(t)}
            }.pickerStyle(.segmented)
            TextField("标题",text:draft(\.title))
            TextField("正文",text:draft(\.body),axis:.vertical).lineLimit(3...10)
            TextField("#话题",text:draft(\.topics))
            if let copy=store.drafts[store.selected], !copy.checks.isEmpty {
                Text(copy.checks.joined(separator:" · ")).font(.caption).foregroundStyle(.orange)
            }
            Toggle("正文附 AI 说明，自动发布视频时核对平台 AI 声明",isOn:$store.ai)
            if store.targets.contains(.bili) {
                Toggle("B 站投至动画分区，清理未选用的生活记录、记录、剪辑旧标签",isOn:$store.animationCategory)
            }
            if store.movie && !store.targets.isDisjoint(with:[.bili,.douyin]) {
                Toggle("B 站和抖音缺封面时选用首张视频推荐帧",isOn:$store.suggestedCover)
                Text("已指定封面时请在网页核对并选取发布包中的封面。").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Toggle("定时提醒",isOn:$store.scheduled)
                if store.scheduled {DatePicker("",selection:$store.due,in:Date()...,displayedComponents:[.date,.hourAndMinute]).labelsHidden()}
                Spacer()
                Button("准备发布包"){Task{
                    let previous=store.book.jobs.first?.id
                    await store.stage()
                    if previous != store.book.jobs.first?.id {query="";scope=1;page=1}
                }}.solid()
            }
        }
    }
    func draft(_ key:WritableKeyPath<PostText,String>)->Binding<String>{
        let t=store.selected
        return Binding(get:{store.drafts[t]?[keyPath:key] ?? ""},set:{store.drafts[t,default:PostText()][keyPath:key]=$0})
    }
    func row(_ job:PostJob)->some View{
        VStack(alignment:.leading,spacing:9) {
            Button{expanded=expanded==job.id ? nil:job.id}label:{
                HStack(spacing:12){
                    Text(job.target.rawValue).font(.callout.bold()).foregroundStyle(iris).frame(width:106,alignment:.leading)
                    Text(job.copy.title).bold().lineLimit(1).help(job.copy.title)
                    Spacer()
                    Text(job.visibleStatus).font(.callout.weight(.medium))
                        .foregroundStyle(job.observation?.outcome.color ?? (job.stage == .failed ? .orange:iris))
                    Text((job.submitted ?? job.due).formatted()).font(.caption).foregroundStyle(.secondary)
                    Image(systemName:expanded==job.id ? "chevron.up":"chevron.down")
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if job.stage == .review,!job.confirmedByPage,let info=job.transfer,info.step == .needsInput {
                HStack {
                    Text(info.detail).foregroundStyle(.orange).textSelection(.enabled)
                    Spacer()
                    if let browser=store.activeForm(for:job) {
                        Button("返回原投稿页"){browser.panel.makeKeyAndOrderFront(nil)}
                    } else {
                        Button("核对作品管理"){store.openManager(job.target)}
                    }
                }
            }
            if expanded != job.id,job.stage == .review,!job.confirmedByPage,let info=job.transfer,info.step == .uploading,let percent=info.percent {
                ProgressView(value:Double(percent),total:100)
            }
            if expanded==job.id {
                Divider()
                Text(job.copy.title).textSelection(.enabled)
            if job.stage == .review,!job.confirmedByPage,let info=job.transfer {
                if info.step == .uploading,let percent=info.percent {ProgressView(value:Double(percent),total:100)}
                Text(info.at.formatted()+" · "+info.detail).font(.caption).foregroundStyle(.secondary)
            }
            if job.canCheck,let check=job.observation {
                Text(check.at.formatted()+" · "+check.outcome.rawValue+" · "+check.detail).font(.caption).foregroundStyle(.secondary)
                if !check.outcome.matched,let last=job.lastMatch {
                    Text("上次匹配 · "+last.at.formatted()+" · "+last.outcome.rawValue).font(.caption)
                }
            }
            if job.transfer?.step == .receipt {
                Text("平台已返回投稿回执，公开状态以作品管理为准。").font(.caption).foregroundStyle(.secondary)
            }
            if !job.note.isEmpty {Text(job.note).foregroundStyle(.orange)}
            HStack {
                Button("预览"){detail=job}
                Button("素材目录"){NSWorkspace.shared.open(job.folder)}
                if job.stage == .waiting {
                    if job.automatic==true {Button("关闭定时上传辅助"){store.enableTimer(job)}}
                    else{Button("启用定时上传辅助…"){timerJob=job}}
                }
                if job.stage == .ready {Button("分发…"){batch=[job];action = .review}}
                if job.canCheck {Button("作品管理"){store.openManager(job.target)}}
                if job.actionable && job.canCheck {
                    Button(job.transfer?.step == .failed ? "查看并重试" : "核对 / 继续"){store.distribute([job])}
                    Button("登记已提交"){batch=[job];action = .sent}
                }
                Spacer()
                if job.actionable || job.stage == .waiting {Button("取消任务"){batch=[job];action = .cancelled}}
            }
            }
        }.padding(15).background(surface,in:RoundedRectangle(cornerRadius:12))
    }
}
struct PostPreview:View {
    let job:PostJob
    @ObservedObject var store:PublisherStore
    @State private var draft:PostText
    @State private var warning=""
    init(job:PostJob,store:PublisherStore){
        self.job=job;self.store=store;_draft=State(initialValue:job.copy)
    }
    @Environment(\.dismiss) var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text(job.target.rawValue+" · "+job.copy.title).font(.headline)
            ScrollView(.horizontal){
                HStack{
                    ForEach(job.cover.map{[$0]} ?? job.files,id:\.self){url in
                        if let img=NSImage(contentsOf:url){
                            Image(nsImage:img).resizable().scaledToFit().frame(height:155)
                        }
                    }
                }
            }
            if job.stage == .ready || job.stage == .waiting {
                TextField("标题",text:$draft.title)
                TextField("正文",text:$draft.body,axis:.vertical).lineLimit(2...5)
                TextField("话题",text:$draft.topics)
                if job.ai {Text("正文将附上 AI 生成说明").font(.caption)}
                if job.automatic==true {Text("保存更改会关闭定时上传辅助。").foregroundStyle(.orange)}
                if !warning.isEmpty {Text(warning).foregroundStyle(.red)}
            }else{ScrollView{Text(job.caption).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}}
            HStack{
                Button("查看素材"){NSWorkspace.shared.open(job.files[0])}
                Button("复制标题"){copyPost(draft.title)}
                Button("复制正文"){copyPost(draft.caption(ai:job.ai))}
                Spacer()
                if draft != job.copy {
                    Button("保存更改"){
                        do {try store.revise(job,draft);dismiss()}catch{warning=error.localizedDescription}
                    }.solid()
                }
                Button(draft==job.copy ? "完成":"放弃修改"){dismiss()}
            }
        }.padding(24).frame(width:620,height:520)
    }
}

struct ReleaseCoverPanel:View {
    @ObservedObject var store:PublisherStore
    @ObservedObject var studio:Studio
    let platform:Destination
    @State private var subject=""
    @State private var headline=""
    @State private var font="醒目黑体"
    @State private var confirm=false
    @State private var background:URL?
    var lane:EditLane {EditLane(track:store.track,platform:platform)}
    var prompt:String {lane.coverPrompt(subject)}
    var available:Bool {!studio.busy && !studio.directing && studio.pending==nil && studio.active==nil && studio.preparingJob==nil}
    var body:some View {
        DisclosureGroup("工作流封面 · "+platform.rawValue+(store.covers[platform]==nil ? "":" · 已单独设置")){
            VStack(alignment:.leading,spacing:10){
                Text("FLUX 生成无字底图，再用本机叠加中文。仅应用到当前平台。").font(.caption)
                TextField("填写画风、人物外观、动作与环境",text:$subject,axis:.vertical).lineLimit(2...4)
                HStack{
                    Button("生成 1K 底图…"){confirm=true}.disabled(!available || subject.clean.isEmpty)
                    Menu("选择已生成底图"){
                        ForEach(studio.jobs.filter{$0.completed && $0.png==true && $0.creationGoal?.hasPrefix("发布封面 · ")==true},id:\.id){job in
                            Button((job.creationGoal ?? "")+" · "+job.created.formatted()){background=job.finalURL}
                        }
                    }
                    Button("本地底图…"){
                        let p=NSOpenPanel();p.allowedContentTypes=[.jpeg,.png]
                        if p.runModal() == .OK {background=p.url}
                    }
                }
                if let background {Text(background.lastPathComponent).font(.caption)}
                TextField("封面短标题（1–18 字）",text:$headline)
                Picker("字体",selection:$font){
                    ForEach(["醒目黑体","典雅宋体","简洁白字"],id:\.self){Text($0)}
                }.pickerStyle(.segmented)
                HStack{
                    Button("合成并使用"){compose()}.disabled(background==nil || !(1...18).contains(headline.clean.count))
                    if let url=store.covers[platform] {
                        Button("查看大图"){NSWorkspace.shared.open(url)}
                        Button("恢复通用封面"){store.covers[platform]=nil}
                    }
                }
                if let url=store.covers[platform] ?? background,let image=NSImage(contentsOf:url){
                    Image(nsImage:image).resizable().scaledToFit().frame(maxHeight:170)
                }
            }.padding(.vertical,8)
        }
        .onAppear{headline=ReleaseStyle.hook(store.drafts[platform]?.title ?? "")}
        .alert("提交一张 FLUX 底图？",isPresented:$confirm){
            Button("取消",role:.cancel){}
            Button("确认生成"){draw()}
        }message:{Text("可能启动优云并计费。完成后从「选择已生成底图」取图，核对人物和画面再合成。\n"+prompt)}
    }
    func draw(){
        guard available,studio.ready || studio.managed else{store.error="请核对云端连接和进行中的任务";return}
        do{
            let format:StillFormat=platform == .bili ? .wide1:.tall1
            var p=Project(address:studio.client?.root.absoluteString ?? Studio.loop,shots:[prompt],width:studio.width,mode:"文生图")
            if !studio.ready || (studio.managed && studio.connectedHost != nil && studio.connectedHost==(try? studio.cloudAPI().account.binding)){p.cloudID=studio.boundID}
            p.png=true;p.stillFormat=format;p.creationGoal="发布封面 · "+lane.label+" · "+String(subject.prefix(16))
            p.api=try json(format.graph(prompt,seed:Int.random(in:1...2147483647)))
            let project=p
            studio.perform(stage:"封面底图",production:true){try await studio.launch(project)}
        }catch{store.error=error.localizedDescription}
    }
    func compose(){
        guard let background else{return}
        do{
            let file=try ReleaseStyle(font:font).cover(background,title:headline,wide:platform == .bili,root:PublisherStore.root.appendingPathComponent("封面草稿"))
            store.covers[platform]=file
            store.status=platform.rawValue+"封面已合成，请核对后再准备发布包"
        }catch{store.error=error.localizedDescription}
    }
}
