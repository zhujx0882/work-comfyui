import SwiftUI

let iris=Color(red:176/255,green:152/255,blue:1)
let ink=Color(red:0.95,green:0.95,blue:0.98)
let soft=Color(red:0.17,green:0.17,blue:0.21)
let aqua=Color(red:0.44,green:0.99,blue:0.89)
let studioLight=LinearGradient(colors:[iris,Color(red:0.63,green:0.52,blue:1)],startPoint:.leading,endPoint:.trailing)
let studioNight=LinearGradient(colors:[surface,graphite],startPoint:.topLeading,endPoint:.bottomTrailing)
struct StudioAction:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        let down=configuration.isPressed
        return configuration.label.font(.system(size:14,weight:.semibold))
            .foregroundStyle(graphite).padding(.horizontal,18).padding(.vertical,10)
            .background(studioLight,in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(.white.opacity(0.32),lineWidth:1))
            .shadow(color:iris.opacity(down ? 0.05:0.26),radius:down ? 1:6,y:down ? 1:4)
            .offset(y:down ? 1:0).opacity(enabled ? 1:0.49)
    }
}
let imagePage=URL(string:"https://www.compshare.cn/images/Sl6kifuvS3Bz")!
let console=URL(string:"https://console.compshare.cn/light-gpu/console/resources")!
extension View{
    func panel()->some View {
        self.padding(20).frame(maxWidth:.infinity,alignment:.leading)
            .background(RoundedRectangle(cornerRadius:20).fill(surface)
                .shadow(color:Color.black.opacity(0.15),radius:7,y:4))
            .overlay(RoundedRectangle(cornerRadius:20).stroke(iris.opacity(0.075)).allowsHitTesting(false))
    }
    func solid()->some View{self.buttonStyle(StudioAction())}
}
struct StudioSections:View {
    @Binding var selection:Int
    let items:[(String,String,String)]
    var body:some View {
        HStack(spacing:10){
            ForEach(items.indices,id:\.self){i in
                let item=items[i],chosen=i==selection
                Button{selection=i}label:{
                    HStack(spacing:10){
                        Image(systemName:item.1).font(.title3).frame(width:30,height:30)
                            .foregroundStyle(chosen ? graphite:iris)
                            .background(chosen ? iris:iris.opacity(0.12),in:RoundedRectangle(cornerRadius:9))
                        VStack(alignment:.leading,spacing:4){
                            Text(item.0).font(.system(size:14,weight:.semibold)).foregroundStyle(chosen ? iris:ink)
                            Text(item.2).foregroundStyle(.secondary).font(.callout).lineLimit(1)
                        }
                        Spacer(minLength:0)
                    }.padding(13).background(chosen ? iris.opacity(0.14):surface,in:RoundedRectangle(cornerRadius:14))
                        .overlay(RoundedRectangle(cornerRadius:14).stroke(chosen ? iris.opacity(0.68):Color.clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected:[])
            }
        }
    }
}

// 同一 Bundle 只应由一个实例管理云机与工程库；只提示，不自动结束已有实例。
enum SingleInstance {
    static let bundle="studio.zhijia.yun"
    static func duplicates(current:Int32,others:[(pid:Int32,bundle:String?)])->[Int32] {
        others.filter{$0.bundle==bundle && $0.pid != current}.map(\.pid).sorted()
    }
    static func warning(duplicates:[Int32])->String? {
        guard !duplicates.isEmpty else{return nil}
        return "检测到另一个智驾实例正在运行（PID "+duplicates.map(String.init).joined(separator:"、")+"）。两个实例同时管理云机和工程库可能导致重复提交，请只保留一个。"
    }
    @MainActor static func liveDuplicates()->[Int32] {
        #if TESTING
        return []
        #else
        let running=NSWorkspace.shared.runningApplications.map{($0.processIdentifier,$0.bundleIdentifier)}
        return duplicates(current:ProcessInfo.processInfo.processIdentifier,others:running)
        #endif
    }
}

struct Root:View {
    @State private var settingsPage=0
    @State private var duplicateNotice=""
    static let logo:Image = {
        guard let url=Bundle.main.url(forResource:"StudioMark",withExtension:"png"),
              let icon=NSImage(contentsOf:url) else {return Image(systemName:"play.square.fill")}
        return Image(nsImage:icon).renderingMode(.original)
    }()
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var s:Studio
    var inspecting=false
    @StateObject private var director:Director
    init(s:Studio,inspecting:Bool=false){
        self.s=s
        self.inspecting=inspecting
        _director=StateObject(wrappedValue:Self.makeDirector(preview:inspecting && s.tab==5))
    }
    private static func makeDirector(preview:Bool)->Director {
        let d=Director()
        if preview {
            d.loading=true
            d.book=Drama(title:"长视频",long:true,parts:[Chapter(name:"第 1 章")],quick:false,dynamic:true,multi:true,sceneLock:true,lockCast:true,alignSpeech:true,smartCut:true)
            d.episode=0;d.step=0;d.saved=true
        }
        return d
    }
    @StateObject private var feed=FilmFeed()
    @StateObject private var posts=PublisherStore()
    @State var confirm=false
    @State var forget=false
    @State var showError=false
    @State var started=false
    @State var sshOpen=true
    @State var retry:Project?
    @State var editSource:ShotSource?
    let pages=["AI 工具","任务中心","系统设置","发布中心","作品库","影视创作","项目首页","拍摄经验库"]
    func note(_ str:String)->some View{Text(str).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
    func heading(_ str:String)->some View{Text(str).font(.system(size:16,weight:.semibold))}
    var body:some View {
        StudioViewport { workspace }
            .frame(minWidth:1100,minHeight:690)
    }
    private var workspace:some View {
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:10){
                HStack{
                    Self.logo.resizable().scaledToFit().frame(width:36,height:36)
                    if s.tab != 5 {Text("智驾 AI").font(.title2.bold())}
                }.padding(.bottom,18)
                ForEach(StudioPage.allCases){item in
                    let active=item.id==s.tab || (s.tab==5 && item == .home)
                    Button{s.tab=item.id}label:{
                        HStack(spacing:12){
                            Image(systemName:item.symbol).frame(width:20)
                            if s.tab != 5 {Text(item.label).font(.system(size:14,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8);Spacer()}
                        }.padding(12).foregroundStyle(active ? graphite:ink)
                        .background(active ? iris:Color.clear,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(item.label).accessibilityLabel(item.label)
                }
                Spacer()
                if s.tab != 5 {
                    if let note=s.repairPowerNote {Text(note).font(.caption).foregroundStyle(aqua)}else if let notice=s.guardNotice,notice.fresh(Date()),!s.busy,!s.directing {
                        Text(notice.detail).font(.caption).foregroundStyle(aqua).help(notice.detail)
                    }else if !s.idleNote.isEmpty {Text(s.idleNote).font(.caption).foregroundStyle(aqua)}
                    Link("优云控制台  ↗",destination:console).foregroundStyle(iris)
                    Text("STUDIO   /   "+(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "DEV")).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }.padding(12).frame(width:s.tab==5 ? 70:210).background(studioNight)
            VStack(alignment:.leading,spacing:12){
                ConsoleBar(s:s,feed:feed)
                BlockerBar(s:s,d:director,settingsPage:$settingsPage)
                if s.tab != 5 {
                    HStack{
                        Text(s.tab==6 ? "新建项目":pages[s.tab]).font(.title.bold())
                        Spacer()
                        if s.tab==6 && !director.library.isEmpty {
                            Button{ s.tab=5 }label:{
                                Label("继续创作 · "+director.book.title,systemImage:"arrow.right.circle.fill").lineLimit(1).frame(maxWidth:320,alignment:.trailing)
                            }.buttonStyle(.plain).foregroundStyle(iris)
                        }
                        if s.tab==1 {
                            if !director.resourceBooks.isEmpty {
                                Button{director.resources=ResourceLink(director.book,director.episode)}label:{
                                    Label("项目资源",systemImage:"film.stack")
                                }.buttonStyle(.plain).foregroundStyle(iris).padding(.trailing,10)
                            }
                            Button{NSWorkspace.shared.open(Project.library)}label:{Label("全部作品目录",systemImage:"folder")}
                                .buttonStyle(.plain).foregroundStyle(iris).padding(.trailing,6)
                        }
                        if !director.library.isEmpty {Button{ s.tab=5 }label:{Label("返回影视创作",systemImage:"arrow.turn.up.left")}.solid().help(director.book.title)}
                    }.padding(.horizontal,10)
                }
                if s.tab==1 {
                    TaskCenter(s:s,feed:feed,posts:posts,director:director,editSource:$editSource,retry:$retry,confirm:$confirm)
                }else if s.tab==2 {
                    StudioSections(selection:$settingsPage,items:[
                        ("优云实例","power","开关机与绑定"),
                        ("存储与关机","externaldrive","空间与空闲策略"),
                        ("连接环境","network","SSH 与烟火 AI"),
                        ("模型与创作","sparkles","DeepSeek 与工作流")
                    ]).padding(.horizontal,10)
                    ScrollView {
                        VStack(alignment:.leading,spacing:14){settings.disabled(s.busy && settingsPage != 1)}.padding(10)
                    }.id(settingsPage)
                }else if s.tab==5 {DirectorView(d:director,s:s,posts:posts).id(director.noticeJump)
                }else if s.tab==7 {EvolutionView(d:director,s:s)
                }else if s.tab==3 {
                    PostCenter(store:posts,studio:s,inspecting:inspecting).textFieldStyle(.roundedBorder).padding(.horizontal,10)
                }else{
                    ScrollView {
                        VStack(alignment:.leading,spacing:16){
                            if s.tab==6 {ProjectShelf(d:director,s:s)}
                            else if s.tab==0 {
                                StudioTools(s:s,confirm:$confirm,settingsPage:$settingsPage).environmentObject(director)
                            }

                            else if s.tab==4 {Gallery(studio:s,posts:posts,feed:feed,director:director)}

                        }.padding(.vertical,10).padding(.horizontal,10)
                    }.id(director.noticeJump)
                }
            }.padding(14).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).background(graphite)
        }.onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in guard !inspecting else{return};try? director.save();s.tunnel?.stop()}
        .frame(minWidth:1100,minHeight:690).tint(iris).preferredColorScheme(.dark)
        .task{
            if !inspecting {await feed.watch()}
            #if !TESTING
            if inspecting && s.tab==1 {feed.read()}
            #endif
        }
        .task {
            guard !inspecting else{return}
            while !Task.isCancelled {
                posts.tick()
                do {try await Task.sleep(for:.seconds(15))}catch{return}
            }
        }
        // Nightly research is dispatched only by the idle-validated lab agent.
        .onChange(of:s.jobs.filter{$0.completed && $0.autoPost==true}.map(\.id)){before,after in
            for id in after where !before.contains(id) {
                if let project=s.jobs.first(where:{$0.id==id}) {
                    Task {await posts.fromFinished(project,studio:s)}
                }
            }
        }
        .task(id:s.boundID){
            #if !TESTING
            guard !inspecting,!s.boundID.isEmpty else{return}
            while !Task.isCancelled {
                await s.sampleCosts()
                do{try await Task.sleep(for:.seconds(45))}catch{return}
            }
            #endif
        }
        .onChange(of:feed.now){_,_ in if !inspecting {s.syncIdleMinutes();s.readGuardNotice()}}
        #if !TESTING
        .onAppear{
            if !inspecting && !started {
                if CommandLine.arguments.count==1,let notice=SingleInstance.warning(duplicates:SingleInstance.liveDuplicates()) {duplicateNotice=notice}
                started=true;director.restorePosition();s.load()
                if CommandLine.arguments.dropFirst().elementsEqual(["--evaluate-blocking"]) {
                    Task {await s.evaluateBlocking()}
                }
                if CommandLine.arguments.count==3,CommandLine.arguments[1]=="--review-dialogue-only",
                   director.book.id.uuidString==CommandLine.arguments[2],
                   let e=director.book.parts.firstIndex(where:{$0.pendingWriting?.failure?.contains("对白或说话人不匹配")==true}) {
                    s.perform(stage:"对白复审"){try await director.reviewPendingDialogue(s,e)}
                }else{s.perform{try await director.reconcile(s,remote:false)}}
            }
        }
        .onChange(of:s.ready){_,ready in
            guard ready,!inspecting,!s.directing,!director.automated,s.preparingJob==nil else{return}
            let id=director.book.id
            Task { @MainActor in
                while s.busy && s.ready {try? await Task.sleep(for:.milliseconds(250))}
                guard s.ready,!s.busy,s.active==nil,s.pending==nil,id==director.book.id,
                      !s.pause,!director.stop else{return}
                s.perform{try await director.reconcile(s,remote:true)}
            }
        }
        .onChange(of:director.position){_,value in
            if !inspecting && s.tab==5 {value?.store()}
        }
        #endif
        .onChange(of:s.error){_,v in if !v.isEmpty {showError=true}}
        .alert("检测到另一个智驾实例",isPresented:Binding(get:{!duplicateNotice.isEmpty},set:{if !$0{duplicateNotice=""}})){
            Button("退出本实例",role:.destructive){NSApp.terminate(nil)}
            Button("继续使用",role:.cancel){duplicateNotice=""}
        }message:{Text(duplicateNotice)}
        .alert("清除本机保存的 SSH、优云和写作凭据？",isPresented:$forget){
            Button("取消",role:.cancel){}
            Button("清除",role:.destructive){do{try s.forget()}catch{s.error=error.localizedDescription}}
        }message:{Text("仅清除这台 Mac 上智驾桌面版当前使用的凭据，不影响插件、云端和生成记录。")}
        .sheet(item:$director.resources){link in ProjectResources(d:director,s:s,link:link)}
        .sheet(item:$editSource){source in ShotEditor(source:source,studio:s)}
        .sheet(item:$s.writing){preview in
            VStack(alignment:.leading,spacing:14) {
                heading(preview.target.isPicture ? "写作助手 · 绘图提示词":"写作助手 · 视频提示词")
                Text("原文").bold()
                ScrollView { Text(preview.original).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled) }.frame(height:92)
                Text("优化稿 · "+preview.model).bold().foregroundStyle(iris)
                ScrollView { Text(preview.result).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled) }
                    .padding(12).background(soft,in:RoundedRectangle(cornerRadius:12))
                HStack {
                    note("应用后可继续编辑，不会自动提交生成。")
                    Spacer()
                    Button("保留原文"){s.writing=nil;s.status="已保留原文"}.keyboardShortcut(.cancelAction)
                    Button("应用优化稿"){s.writing=nil;s.accept(preview)}.solid()
                }
            }.padding(24).frame(width:630,height:490).preferredColorScheme(.dark)
        }
        .sheet(isPresented:$showError,onDismiss:{s.error="";s.repairTarget=nil;s.noticeAsset=nil}){
            ProductionNotice(s:s,d:director,settingsPage:$settingsPage)
        }
        .alert("提交到烟火AI？",isPresented:$confirm){
            Button("取消",role:.cancel){s.pending=nil}
            Button("确认提交"){if let p=s.pending{s.perform(stage:"生成任务",production:true){try await s.launch(p)}};s.pending=nil}
        }message:{if let p=s.pending{Text(confirmation(p))}}
        .alert("重新提交未完成的镜头？",isPresented:Binding(get:{retry != nil},set:{if !$0{retry=nil}})){
            Button("取消",role:.cancel){}
            Button("确认云端已失败，重做"){
                guard var p=retry,s.ready,!s.busy,s.active==nil,p.receipt != nil,
                      s.jobs.contains(where:{$0.id==p.id && !$0.completed && $0.receipt==p.receipt && $0.cursor==p.cursor})
                else {s.error="任务或连接状态已变化，请重新核对。";return}
                p.receipt=nil
                s.perform(stage:"生成任务",production:true){try await s.launch(p)}
            }
        }message:{Text("仅在已确认原任务失败或未被受理时使用。旧任务若仍在运行，会造成重复计算和费用。")}
    }
    func confirmation(_ p:Project)->String {
        var message="目标 "+(p.cloudID ?? s.client?.root.host ?? "烟火AI")+" · "+p.mode+" · "+String(p.shots.count)+" 项。"
        message += p.formatLabel+"。\n计划工作流 · "+p.workflowPlan+"。\n"
        if p.api==nil && p.revision==nil {message += "成片 \(p.totalSeconds) 秒，按 \(p.shots.count) 镜生成。"}
        if let rev=p.revision {
            message += rev.summary+"。剪辑后 "+(p.cuts?.cutDuration ?? String(p.totalSeconds)+" 秒")+"。仅提交剩余 "+String(p.remainingShots)+" 段，沿用其他本地片段。"
        }else if p.usesBoards {
            message += "每镜先用 "+p.drawingName+" 生成一张分镜图，再用 H3 生成视频。"
        }else if let g=p.guideRecipe {
            message += "将发送所选的 "+String(g.files.count)+" 张图片及本次提示词，生成 1 张候选图。"
        }else if p.stillFormat != nil {
            message += "使用 "+p.drawingName+" 生成 1 张图片。种子 "+String(p.videoSeed ?? 0)+"。提示词："+String((p.shots.first ?? "").prefix(160))+"。"
        }else{message += p.api != nil ? ("将发送 "+(p.shots.first ?? "")+(p.picture==nil ? "。":"及参考图。")) : (p.picture==nil ? "将发送分镜文字。":"将发送分镜和所选图片。")}
        if p.autoPost==true {message += "完成后将提示词交给 DeepSeek 并在本机准备发布包。"}
        if p.cloudID != nil && !s.ready {
            message += "若需要开机，将按优云当前费率计费，不设置固定关机时间。"
        }
        if p.cloudID != nil && s.autoStop {
            message += "本应用启动的实例在下载完成、连续空闲 \(s.idleMinutes) 分钟后关机，等待期间仍计费。退出或断网可能持续计费。"
        }else{message += "请留意按量费用，完成后核对关机状态。"}
        return message
    }
    var settings:some View{
        Group{
            if settingsPage==0 {
                PowerPanel(s:s,film:feed.item,now:feed.now,compact:true)
                Label("退出智驾后，已开机的实例仍会计费。请核对关机状态。",systemImage:"info.circle").foregroundStyle(.secondary)
            }else if settingsPage==1 {
                if s.managed {
                    VStack(alignment:.leading,spacing:14){
                        StorageCard(s:s).disabled(s.busy)
                    }.panel()
                    VStack(alignment:.leading,spacing:12){
                        Label("空闲关机",systemImage:"moon").font(.headline).foregroundStyle(iris)
                        ShutdownOptions(s:s)
                    }.panel()
                }else {
                    ContentUnavailableView{
                        Label("请先绑定优云实例",systemImage:"externaldrive")
                    }actions:{Button("前往绑定"){settingsPage=0}.solid()}
                }
            }else if settingsPage==2 {
            VStack(alignment:.leading,spacing:12){
                HStack{heading("连接烟火AI");Spacer();Link("镜像部署页  ↗",destination:imagePage)}
                note("优云智算  ·  RTX 4090 24GB  /  94–96GB 内存  /  按量计费")
                note("智驾仅直连 · 优云、烟火 AI、DeepSeek 和内置发布页使用 Wi-Fi 或以太网，失败不切换 VPN。外部浏览器跟随系统设置。")
                DisclosureGroup("优云 SSH 安全连接（公网 HTTP 入口使用）", isExpanded:$sshOpen){
                    VStack(alignment:.leading,spacing:8){
                        TextField("ssh -p 端口 root@地址",text:$s.sshCommand)
                        if let host=try? PinnedHost(s.sshCommand,s.hostKey),host.transportPort() != host.port {
                            note("专用直连端口 "+host.transportPort()+" · 仅授权公网出口可用。换网络后请核对来源 IP。")
                        }
                        TextField("ssh-ed25519 主机公钥",text:$s.hostKey)
                        note("在优云网页终端用 cat /etc/ssh/ssh_host_ed25519_key.pub 查看主机公钥。只填写公钥。")
                        SecureField(s.hasSSH && s.verifiedHost ? "已记住密码 · 留空直接连接":"优云实例 SSH 密码",text:$s.loginSecret)
                        HStack{
                            Toggle("验证成功后记住 SSH 密码",isOn:$s.rememberSSH)
                            Spacer()
                            if s.hasSSH {Button("忘记密码"){do{try s.forgetLogin()}catch{s.error=error.localizedDescription}}}
                        }
                        note("只保存到本机受保护凭据文件（仅当前用户可读），地址和主机公钥必须同时匹配。已绑定优云时可直接使用「优云实例」里的「仅连接」。")
                        HStack{
                            Button("打开隧道并检查环境"){s.perform{try await s.openTunnel()}}.solid().disabled(!s.canConnect)
                            if s.tunnel != nil {Button("断开隧道"){s.disconnect()}}
                        }
                    }.padding(.vertical,8)
                }
                TextField("优云 HTTPS 应用地址或 http://127.0.0.1:18189",text:$s.address).disabled(s.tunnel != nil).onChange(of:s.address){_,_ in s.reset()}
                SecureField("烟火AI 网关密码 · 用户名 yanhuo",text:$s.gateway).onChange(of:s.gateway){_,_ in s.ready=false;s.report="";s.device="";s.status="等待连接烟火AI"}
                note("使用优云提供的 HTTPS 网关或本机安全隧道。不要填 SSH 密码、账号密码或 JupyterLab 地址。")
                HStack{
                    Button("连接并检查环境"){s.perform{try await s.connect()}}.solid().disabled(s.address.clean.isEmpty)
                    Text("仅检查节点、模型和队列").foregroundStyle(.secondary)
                }
                if !s.device.isEmpty {Text(s.device).font(.headline).foregroundStyle(iris)}
                if !s.report.isEmpty {Text(s.report).font(.system(.callout,design:.monospaced)).textSelection(.enabled)}
            }.panel()
            }else{
                WriterSettings(s:s){forget=true}
            HStack{
                heading("制作设置")
                Spacer()
                Button("优云工作流核对"){s.inspectingCloud=true;s.tab=0}
                VoiceLibraryButton(items:director.book.art)
                Button("角色与音色"){director.step=1;s.tab=5}
                    .disabled(director.book.parts.isEmpty)
            }
            }
        }.textFieldStyle(.roundedBorder).controlSize(.large)
    }
    @ViewBuilder var powerSettings:some View {
            if s.managed {
                VStack(alignment:.leading,spacing:8) {
                    HStack{Label(s.ready ? "工作台已连接":feed.item?.alive==true ? "工作台待命 · 后台独立运行":"确认提交后按需连接",systemImage:"bolt.fill").font(.system(size:16,weight:.semibold)).foregroundStyle(ink);Spacer();Button("实例管理"){settingsPage=0;s.tab=2}}
                    ShutdownOptions(s:s)
                    if feed.item?.alive==true {note("此处设置用于工作台任务。当前独立批次按启动时的设置执行。")}
                }.panel()
            }
    }
}

private struct StudioTools:View {
    @EnvironmentObject private var flowDirector:Director
    @AppStorage("toolAssetQuality") private var toolQuality=AssetQuality.two
    @ObservedObject var s:Studio
    @Binding var confirm:Bool
    @Binding var settingsPage:Int
    @Environment(\.studioLayout) private var toolLayout
    private var checking:Bool {s.inspectingCloud}
    let modes=[("文生视频","text.alignleft"),("文生图","photo.badge.plus"),("首帧视频","photo"),("参考图视频","photo.on.rectangle"),("视频模仿","film"),("API 工作流","point.3.connected.trianglepath.dotted")]
    func note(_ str:String)->some View{Text(str).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
    func heading(_ str:String)->some View{Text(str).font(.system(size:16,weight:.semibold))}
    func optimizeButton(_ target:WritingTarget)->some View {
        Button{s.perform{try await s.optimize(target)}} label:{
            Label("优化提示词",systemImage:"wand.and.stars")
                .font(.system(size:14,weight:.semibold)).foregroundStyle(iris)
                .padding(.horizontal,14).frame(height:37).background(iris.opacity(0.10),in:RoundedRectangle(cornerRadius:11))
        }.buttonStyle(.plain).disabled(s.source(target).clean.isEmpty)
        .help("写作助手 · 使用 "+s.model+" 优化文字，先预览再应用")
    }
    private var toolRail:some View {
        HStack(spacing:9){
            ForEach(modes,id:\.0){mode,symbol in
                let chosen=checking ? mode=="API 工作流":mode==s.mode
                let tint=mode=="文生图" ? aqua:mode=="视频模仿" ? Color.orange:iris
                Button{
                    s.inspectingCloud=mode=="API 工作流"
                    if !s.inspectingCloud && !s.busy && mode != s.mode {s.mode=mode;s.editing=false}
                }label:{
                    HStack(spacing:8){
                        Image(systemName:symbol).font(.system(size:16)).foregroundStyle(tint)
                        Text(mode=="API 工作流" ? "优云工作流核对":mode).font(.system(size:14,weight:.semibold)).lineLimit(1)
                            .foregroundStyle(chosen ? tint:ink)
                    }.frame(maxWidth:.infinity,minHeight:49)
                        .background(chosen ? tint.opacity(0.15):surface,in:RoundedRectangle(cornerRadius:12))
                        .overlay(RoundedRectangle(cornerRadius:12).stroke(chosen ? tint.opacity(0.75):.clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected:[])
                    .disabled(s.busy && mode != "API 工作流" && mode != s.mode)
            }
        }
    }
    private var toolOptions:some View {
        VStack(alignment:.leading,spacing:16){
            Label(s.drawing ? "图片设置":"视频设置",systemImage:"slider.horizontal.3")
                .font(.title3.bold()).foregroundStyle(s.drawing ? aqua:iris)
            if s.drawing {
                Picker("画幅",selection:$s.stillFormat) {
                    ForEach(StillFormat.allCases,id:\.self){f in Text(f.label).tag(f)}
                }.frame(width:249)
                Toggle("优化时转为英文提示词",isOn:$s.englishFlux)
                HStack {
                    Text("种子")
                    TextField("随机",text:$s.fluxSeedText).textFieldStyle(.roundedBorder).frame(width:108)
                    Button("随机"){s.fluxSeedText=""}.disabled(s.fluxSeedText.isEmpty)
                }
                if let seed=s.lastFluxSeed {
                    Button("复用上次种子 · \(String(seed))"){s.fluxSeedText=String(seed)}
                }
                note(QwenStill.label+" · 单张 PNG")
            }else{
                VideoFormatPicker(width:$s.width)
                HStack{
                    Text("时长")
                    TextField("1–600",text:$s.secondsText).textFieldStyle(.roundedBorder).frame(width:64).multilineTextAlignment(.center)
                    Text(s.seconds==nil ? "请输入 1–600 秒":"秒  ·  \(s.count) 镜").monospacedDigit().foregroundStyle(s.seconds==nil ? Color.red:iris)
                }
                note("每镜 5 秒，末镜按目标时长裁剪。最长 600 秒。")
                if s.mode=="文生视频" {
                    Toggle("每镜生成首帧",isOn:$s.drawBoards).onChange(of:s.drawBoards){_,_ in s.editing=false}
                }
                note(s.imitation || s.makeBoards ? "每镜先用 "+QwenStill.label+" 绘制首帧，再交给 H3 生成视频。":"H3 生成视频，Mac 本地合成。")
            }
            Divider()
            if s.drawing || s.imitation || s.makeBoards {
                DisclosureGroup("负面提示词 · CFG 2"){
                    note(QwenStill.defects)
                    TextField("额外排除，最多 160 字",text:Binding(get:{s.stillExclusions},set:{s.stillExclusions=String($0.prefix(160))}),axis:.vertical).lineLimit(2...6)
                }
            }
            Toggle("完成后准备发布草稿",isOn:$s.preparePosts)
            if s.preparePosts {
                note("仅本次打开期间生效。将分镜或提示词发给 DeepSeek 写文案。视频生成四份草稿，图片仅准备小红书图文，不会自动上传。")
            }
            if !s.ready && !s.managed {
                Divider()
                note("可以先编辑内容，生成前请连接烟火 AI 或绑定优云。")
                Button("绑定优云"){settingsPage=0;s.tab=2}
                Button("配置 SSH 与烟火 AI"){settingsPage=2;s.tab=2}
            }
        }.toggleStyle(.switch).controlSize(.small).frame(maxWidth:.infinity,alignment:.leading).panel()
    }
    private var promptEditor:some View {
        let drawing=s.drawing
        let input=drawing ? $s.stillPrompt:$s.draft
        let hint=drawing ? "描述主体、环境、光线和画面风格。\n\n例如，雨后港口的水果市场，暖黄灯光映在湿润的石板路上，电影质感。":"写下故事，或粘贴已有的分镜脚本。\n\n例如，两位朋友在海边追浪、拾贝。镜头从浪花拉远，她们并肩坐在礁石上看日落。"
        return VStack(alignment:.leading,spacing:14){
            HStack{
                Label(drawing ? "画面描述":"视频创意",systemImage:drawing ? "paintpalette":"text.quote")
                    .font(.title3.bold()).foregroundStyle(drawing ? aqua:iris)
                Spacer()
                Text("\(input.wrappedValue.count) 字").foregroundStyle(.secondary)
            }
            if !drawing && s.mode != "文生视频" {
                Button{s.choose(false)}label:{
                    HStack(spacing:12){
                        if let file=s.image,let image=NSImage(contentsOf:file){
                            Image(nsImage:image).resizable().scaledToFit().frame(width:78,height:52)
                        }else{Image(systemName:"photo.badge.plus").font(.title).foregroundStyle(iris)}
                        VStack(alignment:.leading,spacing:4){
                            Text(s.image?.lastPathComponent ?? (s.mode=="首帧视频" ? "选择起始画面":"选择参考图片")).lineLimit(1).truncationMode(.middle)
                            note(s.mode=="首帧视频" ? "每个镜头都从这张图片开始。":"各镜共用此图，需云端支持 ref2va。")
                        }
                        Spacer()
                        Text(s.image==nil ? "选择图片":"更换").foregroundStyle(iris)
                    }.padding(12).background(iris.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
                }.buttonStyle(.plain)
            }
            ZStack(alignment:.topLeading){
                TextEditor(text:input).scrollContentBackground(.hidden)
                    .onChange(of:s.draft){_,_ in s.editing=false}
                if input.wrappedValue.isEmpty {
                    Text(hint).foregroundStyle(.secondary).padding(5).allowsHitTesting(false)
                }
            }.font(.system(size:16)).lineSpacing(6).padding(12)
                .frame(height:max(150,min(390,toolLayout.size.height-494)-(drawing || s.mode=="文生视频" ? 0:80)))
                .background(graphite,in:RoundedRectangle(cornerRadius:12))
            HStack(spacing:12){
                if drawing {
                    optimizeButton(.drawing)
                    Spacer()
                    Button("预览并生成图片"){submit()}.solid().disabled(s.stillPrompt.clean.isEmpty || !s.previewable)
                }else{
                    optimizeButton(.film)
                    Button{s.perform{try await s.plan(true)}} label:{Label("智能分镜",systemImage:"sparkles")}
                        .disabled(s.draft.clean.isEmpty || s.seconds==nil).help("使用 DeepSeek 拆分镜头")
                    Button("手动分镜"){s.perform{try await s.plan(false)}}.disabled(s.draft.clean.isEmpty).help("每行一个镜头")
                    Spacer(minLength:0)
                    Button("一键成片…"){s.perform{try await s.plan(true);try await s.prepare();confirm=true}}.solid().disabled(!s.previewable || s.draft.clean.isEmpty || s.seconds==nil || (s.mode != "文生视频" && s.image==nil))
                }
            }
            note(drawing ? "优化提示词使用 DeepSeek，确认后提交绘图。":"智能分镜和一键成片会调用 DeepSeek。手动分镜按行拆分，确认后提交视频生成。")
            if !drawing {assetSettings}
        }.panel()
    }
    private var assetSettings:some View {

        DisclosureGroup(s.assets.context.isEmpty ? "角色、场景与道具":"资产设定 · 已添加"){
            VStack(alignment:.leading,spacing:9) {
                HStack {
                    Button("DeepSeek 从剧本提取资产"){s.perform{try await s.extractAssets()}}.disabled(s.draft.clean.isEmpty || s.busy)
                    note("只填空项。改动后请重新智能分镜。")
                    Spacer()
                    Button("清空三项"){s.assets=StoryAssets();s.editing=false}.disabled(s.assets.context.isEmpty || s.busy)
                }
                TextField("角色 · 外观和服装，制作单人标准图时只保留一位",text:$s.assets.roles,axis:.vertical).lineLimit(1...5).textFieldStyle(.roundedBorder)
                TextField("场景 · 地点、光线和空间关系",text:$s.assets.places,axis:.vertical).lineLimit(1...5).textFieldStyle(.roundedBorder)
                TextField("道具 · 颜色、位置和辨识细节",text:$s.assets.props,axis:.vertical).lineLimit(1...5).textFieldStyle(.roundedBorder)
                TextField("每镜共用 · 例如电影色调和画面风格",text:$s.visualGuide,axis:.vertical).lineLimit(2...4).textFieldStyle(.roundedBorder)
                HStack {
                    AssetQualityPicker(label:"人物",quality:$toolQuality)
                    Button("生成角色标准图…"){s.perform{try s.prepareCharacter(quality:toolQuality);confirm=true}}.disabled((s.visualGuide.clean.isEmpty && s.assets.roles.clean.isEmpty) || !s.previewable)
                    Button("选用本地参考图…"){s.choose(false);if s.image != nil{s.mode="参考图视频";s.editing=false}}
                    Spacer()
                }
                note(s.makeBoards ? "每镜增加一次千问标准版绘图，随后交给 H3。重做时可保留原首帧。":"共用设定会用于分镜和视频提示词。标准图单独生成，在生成记录中选择用作角色参考。")
            }.padding(.top,6)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            toolRail
            HStack(alignment:.top,spacing:16){
                if checking {
                    VStack(alignment:.leading){
                        FlowPanel(s:s,d:flowDirector)
                        CloudMirror(s:s)
                    }
                }else{
                    if s.imitation {
                        ImitationEditor(s:s,settingsPage:$settingsPage).panel()
                    }else{promptEditor}
                    toolOptions.frame(width:min(360,max(304,toolLayout.size.width*0.24)))
                }
            }.disabled(s.busy && !checking)
            if s.editing && !s.drawing && !checking {
                VStack(alignment:.leading,spacing:12){
                    heading("分镜预览  ·  \(s.shots.count) 镜  /  \(s.seconds ?? 0) 秒")
                    if s.imitation || s.makeBoards {note("每镜第一行用于千问首帧绘图，后续内容描述运动。完整文字和首帧一起交给 H3。")}
                    ForEach(s.shots.indices,id:\.self){i in
                        HStack(alignment:.top){Text(String(format:"%02d",i+1)).monospacedDigit().foregroundStyle(iris);TextField("分镜描述",text:$s.shots[i],axis:.vertical).textFieldStyle(.roundedBorder).lineLimit(2...10)}
                    }
                    Button("预览并确认生成"){submit()}.solid().disabled(!s.previewable)
                }.panel().disabled(s.busy)
            }
        }
    }
    func submit(){s.perform{try await s.prepare();confirm=true}}

}
// Scope the launch request to the studio window. Disarm it before the
// transition so returning from another Space never overrides a manual exit.
private struct StudioLaunchScreen:NSViewRepresentable {
    final class Anchor:NSView {
        private var pending=true
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard pending,let window else{return}
            NotificationCenter.default.addObserver(self,selector:#selector(activateStudio),
                name:NSWindow.didBecomeKeyNotification,object:window)
            if window.isKeyWindow {activateStudio()}
        }
        @objc private func activateStudio() {
            // AppKit can ignore a toggle during the initial window animation.
            DispatchQueue.main.asyncAfter(deadline:.now()+0.45) { [weak self] in
                guard let self,self.pending,let window=self.window,window.isKeyWindow,window.isVisible else{return}
                self.pending=false
                NotificationCenter.default.removeObserver(self)
                if !window.styleMask.contains(.fullScreen) {window.toggleFullScreen(nil)}
            }
        }
    }
    func makeNSView(context:Context)->Anchor {Anchor()}
    func updateNSView(_ view:Anchor,context:Context){}
}

struct ZJApp:App {
    @StateObject private var session=Studio()
    private var monitorOnly:Bool {CommandLine.arguments.contains("--monitor")}
    var body:some Scene {
        Window(monitorOnly ? "智驾 AI · 后台任务":"智驾 AI · 影视工作室",id:"studio"){
            if monitorOnly {FilmMonitorWindow(settings:session)} else {Root(s:session).background(StudioLaunchScreen().frame(width:0,height:0))}
        }.defaultSize(width:monitorOnly ? 780:1360,height:monitorOnly ? 630:860).windowResizability(.contentMinSize)
        Window("后台任务",id:"tasks"){
            FilmMonitorWindow(settings:session)
        }.defaultSize(width:780,height:630).windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

struct WriterScope: View {
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            Label("统一用于文字理解、文案优化和智能分镜",systemImage:"text.bubble")
                .font(.headline).foregroundStyle(iris)
            Text("智驾先生成文字，确认后再交给以下节点。切换写作模型不会更换绘图或视频模型。")
                .foregroundStyle(.secondary)
            Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:7) {
                GridRow {Text("文生图"); Text("#4 · 千问正向提示词    #18 · 负面提示词")}
                GridRow {Text("图像全能 / AI 影视分镜"); Text("#986 · 正向提示词")}
                GridRow {Text("视频模仿"); Text("替代 #1022 文案仿写、#1023 分镜设计")}
                GridRow {Text("内置视频"); Text("#8 · H3 逐镜提示词与运镜设计")}
            }.textSelection(.enabled)
            Divider()
            Label("适用范围",systemImage:"info.circle").font(.callout.bold())
            Text("视频模仿需要图文模型。语音识别单独计费，共用同一密钥。原 JSON 保留不变。")
            Text("原模板的写作助手 #2 和 AI 视频 #978 保留原设置。").foregroundStyle(.secondary)
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
         .padding(14).frame(maxWidth:.infinity,alignment:.leading)
         .background(soft,in:RoundedRectangle(cornerRadius:12))
    }
}

struct WriterSettings: View {
    @ObservedObject var s:Studio
    var selected:WriterModel? {s.selectedWriter}
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text("DeepSeek 写作助手").font(.system(size:16,weight:.semibold))
                Spacer()
                if s.loadingWriters {ProgressView().controlSize(.small)}
                Button { Task {await s.refreshWriters()} } label:{
                    Label("刷新模型",systemImage:"arrow.clockwise")
                }.disabled(s.key.clean.isEmpty || s.loadingWriters)
            }
            SecureField("DeepSeek API 密钥（可选）",text:$s.key)
            HStack(spacing:12) {
                Text("统一模型")
                Picker("选择统一写作模型",selection:Binding(get:{s.model},set:{s.selectWriter($0)})) {
                    if selected==nil {
                        Text(s.unavailableWriter ? "原模型不可用，请重新选择":"已保存型号 · 待核实").tag(s.model)
                    }
                    ForEach(s.availableWriters){item in
                        Text(item.id+" · "+item.kind.rawValue).tag(item.id)
                    }
                }.labelsHidden().pickerStyle(.menu).buttonStyle(.borderless).frame(maxWidth:380)
                if let entry=selected {
                    Label(entry.kind == .vision ? "可读图" : entry.kind == .text ? "仅文字":"待核实",systemImage:entry.kind == .vision ? "photo.on.rectangle":entry.kind == .text ? "text.alignleft":"questionmark.circle")
                        .font(.callout.bold()).foregroundStyle(entry.kind == .vision ? Color.teal:iris)
                        .padding(.horizontal,10).padding(.vertical,5)
                        .background(soft,in:Capsule()).fixedSize()
                }
            }
            if let entry=selected,!entry.name.isEmpty,entry.name != entry.id {
                Text(entry.name).font(.callout).textSelection(.enabled)
            }else if selected==nil && WriterModel.valid(s.model) {
                Text("已保存型号 · "+s.model).font(.callout).textSelection(.enabled)
            }
            if s.unavailableWriter {
                Text("原模型未出现在当前列表，请重新选择。").foregroundStyle(.orange)
            }
            if !s.writerNotice.isEmpty {Text(s.writerNotice).foregroundStyle(.orange).font(.callout)}
            HStack {
                if let date=s.writerUpdated {
                    Text("账号可用模型 · \(s.availableWriters.count) 个 · "+date.formatted(date:.omitted,time:.standard))
                }else{Text("内置参考列表 · 使用密钥刷新可用型号")}
                Spacer()
                Text("自动保存 · 下次调用生效")
            }.font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("模型适用范围与工作流节点"){WriterScope()}
            HStack {
                Button(s.checkingBlocking ? "校准测试中…":"测试智能调度"){Task {await s.evaluateBlocking()}}
                    .disabled(s.checkingBlocking || s.busy || s.key.clean.isEmpty)
                Text("8 个示例镜头 · 调用 2 次 DeepSeek · 不启动优云").font(.caption)
            }
            if !s.blockingReport.isEmpty {Text(s.blockingReport).font(.callout).textSelection(.enabled)}
            Text("智能调度发送分镜文字与角色名，Mac 本地组合视角。普通优化和分镜仅发送文字。视频模仿会发送关键帧、要求和可选音轨，不发送整段视频。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("保存设置"){
                    do {try s.save();if s.writerList==nil {Task {await s.refreshWriters()}}}
                    catch {s.error=error.localizedDescription}
                }
                Text(s.stateText).font(.callout).foregroundStyle(iris)
                Spacer()
                Button("清除本机凭据…"){forget()}
            }
        }.panel().task {
            if !s.key.clean.isEmpty && Date().timeIntervalSince(s.writerUpdated ?? .distantPast)>300 {await s.refreshWriters()}
        }
    }
    let forget:()->Void
}

struct VideoFormatPicker:View {
    @Binding var width:Int
    var body:some View {
        VStack(alignment:.leading,spacing:4){
            Picker("画质",selection:$width) {
                ForEach(VideoFormat.allCases,id:\.rawValue){format in Text(format.label).tag(format.rawValue)}
            }.frame(width:249)
            if VideoFormat(rawValue:width)?.high==true {
                Text("高显存模式，建议先试 5 秒").font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

struct ImitationEditor:View {
    @ObservedObject var s:Studio
    @Binding var settingsPage:Int
    @State private var confirmAuto=false
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Label("参考视频",systemImage:"film").font(.title3.bold()).foregroundStyle(.orange)
            HStack {
                Button("选择参考视频…"){s.selectMovie()}
                Text(s.referenceMovie?.lastPathComponent ?? "本机视频 · 最长 10 分钟")
                    .lineLimit(2).truncationMode(.middle)
                Spacer()
                Toggle("分析配音",isOn:$s.includeSpeech).toggleStyle(.switch).controlSize(.small)
            }
            ZStack(alignment:.topLeading){
                TextEditor(text:$s.imitationRequest).scrollContentBackground(.hidden)
                if s.imitationRequest.isEmpty {Text("说明要保留和改变的部分。例如，保留运镜和节奏，改成城市滑板比赛。").padding(5).foregroundStyle(.secondary).allowsHitTesting(false)}
            }.font(.system(size:16)).padding(10).frame(height:144).background(graphite,in:RoundedRectangle(cornerRadius:12))
            Text("Mac 提取最多 24 张关键帧。\(s.model) 接收关键帧和要求，启用配音分析时还会将音轨发给 DeepSeek 转写。按用量计费，不上传整段视频。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if s.selectedWriter?.kind != .vision {
                Button("选择图文模型"){settingsPage=3;s.tab=2}
            }
            HStack {
                Button("仅分析并预览分镜"){s.perform{try await s.analyzeMovie(auto:false)}}
                Spacer()
                Button("分析并自动生成…"){confirmAuto=true}.solid().disabled(!s.previewable)
            }.disabled(s.referenceMovie==nil || s.seconds==nil || s.selectedWriter?.kind != .vision)
            if s.busy {Text(s.status).foregroundStyle(iris)}
            if !s.adaptation.isEmpty {
                DisclosureGroup("改编稿 · "+s.analysisSummary){
                    Text(s.adaptation).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }
        .onChange(of:s.imitationRequest){_,_ in s.editing=false;s.adaptation=""}
        .onChange(of:s.includeSpeech){_,_ in s.editing=false;s.adaptation=""}
        .onChange(of:s.width){_,_ in s.editing=false}
        .alert("自动完成视频模仿？",isPresented:$confirmAuto){
            Button("取消",role:.cancel){}
            Button("开始分析与生成"){s.perform{try await s.analyzeMovie(auto:true)}}
        } message:{
            Text("将调用 DeepSeek 分析素材，完成分镜后直接生成 \(s.count) 张千问标准版图片和 \(s.count) 段 H3 视频，合成 \(s.seconds ?? 0) 秒。必要时启动已绑定优云，按用量计费。"+(s.autoStop && s.managed ? "本应用启动的实例下载后连续空闲 \(s.idleMinutes) 分钟再关机。":"请自行核对关机状态。"))
        }
    }
}

#if !TESTING
@MainActor func verifyHome(page:Int=6,desk:String?=nil,voices:Bool=false,styles:Bool=false,automatic:Bool=false,dispatch:Bool=false,guides:Bool=false,wardrobe:Bool=false,mask:Bool=false,tool:String?=nil,tasks:Bool=false,resources:Bool=false,width:Int=1280,height:Int=800) {
    let app=NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let studio=Studio()
    if let tool {
        if tool=="API 工作流" {studio.inspectingCloud=true}
        else {studio.mode=tool}
    }
    studio.tab=tasks ? StudioPage.tasks.id:page
    let window=NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.titled],backing:.buffered,defer:false)
    window.appearance=NSAppearance(named:.darkAqua)
    let screen:AnyView
    if let desk {
        let d=Director()
        d.loading=true
        guard let e=d.book.parts.lastIndex(where:{$0.shots.count>1 && !$0.shots[1].refs.isEmpty}) else{exit(1)}
        d.episode=d.book.parts.indices.contains(2) && d.book.parts[2].shots.count>1 ? 2:e
        d.step=2;d.focus=1
        let pictures=d.book.pictures(d.book.parts[d.episode].shots[1])
        if desk=="notice" || desk=="compact" {
            guard let a=d.book.art.last(where:{$0.imageIssue != nil}) ?? d.book.art.first else{exit(1)}
            studio.noticeAsset=a.id;studio.error=a.imageIssue ?? "图片复核"
            screen=AnyView(ProductionNotice(s:studio,d:d,settingsPage:.constant(0),preview:CGSize(width:width,height:height)).environment(\.colorScheme,.dark))
        }else if desk=="grid" {
            screen=AnyView(ShotReferenceGrid(items:pictures).frame(width:350).padding().background(graphite).environment(\.colorScheme,.dark))
        }else{
            screen=AnyView(StudioViewport{EditDesk(d:d,s:studio,e:d.episode).padding(18)}.environment(\.colorScheme,.dark))
        }
    }else if voices {screen=AnyView(VoiceLibrary(items:[],choose:{_ in}))}
    else if styles {
        let d=Director()
        d.loading=true
        d.book=Drama(parts:[Chapter()])
        screen=AnyView(LookSheet(d:d,s:studio,e:0,i:0,level:.show,style:d.book.style).background(graphite))
    }else if mask {
        guard let icon=Bundle.main.url(forResource:"StudioPlay",withExtension:"icns"),let image=NSImage(contentsOf:icon) else{exit(1)}
        let stroke=MaskStroke(points:[CGPoint(x:0.16,y:0.26),CGPoint(x:0.72,y:0.26)],radius:0.08,erase:false)
        let hole=MaskStroke(points:[CGPoint(x:0.45,y:0.26)],radius:0.04,erase:true)
        screen=AnyView(MaskPainter(image:image,aspect:1,strokes:[stroke,hole],apply:{_ in}).environment(\.colorScheme,.dark))
    }else if guides {
        let d=Director()
        d.loading=true
        d.book=Drama(parts:[Chapter(shots:[Reel(prompt:"走过石桥")])])
        if wardrobe,let icon=Bundle.main.url(forResource:"StudioPlay",withExtension:"icns") {
            d.book.art=[ArtItem(name:"示例人物",image:icon)]
        }
        screen=AnyView(ReferencePanel(d:d,s:studio,e:0,i:0,mode:wardrobe ? .wardrobe:.angle).frame(width:900,height:620).background(graphite).tint(iris).environment(\.colorScheme,.dark))
    }else if dispatch {
        let d=Director()
        d.loading=true
        let a=ArtItem(name:"林舟",image:Bundle.main.url(forResource:"StudioMark",withExtension:"png"))
        let shots=[Reel(scene:"码头",prompt:"林舟，俯拍",refs:[a.id]),Reel(scene:"码头",prompt:"林舟转身",refs:[a.id]),Reel(scene:"海面",prompt:"无人出镜的空镜")]
        d.book=Drama(parts:[Chapter(shots:shots)],art:[a],multi:true,sceneLock:true)
        d.episode=0;d.step=2
        screen=AnyView(ScrollView{DirectorView(d:d,s:studio).generate}.padding(18).background(graphite).tint(iris).environment(\.colorScheme,.dark))
    }else if automatic {
        let d=Director()
        d.loading=true
        d.book=Drama(title:"一针春风",parts:[Chapter(name:"第 1 集",seconds:100)],quick:false,dynamic:true)
        d.episode=0
        screen=AnyView(ScrollView{AutomaticPanel(d:d,s:studio)}.padding(18).background(graphite).tint(iris).environment(\.colorScheme,.dark))
    }else if resources {
        let d=Director()
        guard let sample=d.library.max(by:{$0.parts.flatMap(\.shots).count<$1.parts.flatMap(\.shots).count}) else{exit(1)}
        screen=AnyView(ProjectResources(d:d,s:studio,link:ResourceLink(sample)).environment(\.colorScheme,.dark))
    }else{screen=AnyView(Root(s:studio,inspecting:true))}
    let host=NSHostingView(rootView:screen)
    window.contentView=host
    Task { @MainActor in
        try? await Task.sleep(for:.milliseconds(800))
        host.layoutSubtreeIfNeeded()
        guard studio.tab==(tasks ? StudioPage.tasks.id:page),studio.active==nil,!studio.busy,
              let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds),
              let version=Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              let projects=try? DramaDB.list() else {exit(1)}
        host.cacheDisplay(in:host.bounds,to:bitmap)
        guard let png=bitmap.representation(using:.png,properties:[:]) else{exit(1)}
        FileHandle.standardOutput.write(png)
        FileHandle.standardError.write(Data("PASS \(resources ? "resources":tasks ? "tasks":StudioPage(rawValue:page)?.label ?? "screen") v\(version) · projects \(projects.count) · no submission\n".utf8))
        exit(0)
    }
    app.run()
}
#endif

private struct BlockedRun {
    let stage:String, reason:String, target:Recovery.Target?, asset:UUID?
}

private struct BlockerBar:View {
    @ObservedObject var s:Studio
    @ObservedObject var d:Director
    @Binding var settingsPage:Int
    @State private var stops=[UUID:BlockedRun]()
    @State private var dismissed=[UUID:String]()
    @State private var detail:BlockedRun?
    private var current:BlockedRun? {
        let book=d.book
        if let a=book.activeImageBlocker {
            let label=book.parts.enumerated().compactMap{e,p -> String? in
                guard let i=p.shots.firstIndex(where:{$0.refs.contains(a.id)}) else{return nil}
                return "第 \(e+1) 集第 \(i+1) 镜"
            }.first ?? "全剧资产"
            return BlockedRun(stage:label+" · "+a.name,reason:a.imageIssue ?? "",target:nil,asset:a.id)
        }
        if let stop=stops[book.id] {
            if let id=stop.asset {
                guard let a=book.libraryStandards.first(where:{$0.id==id}) else{return nil}
                if !a.needsStandard && a.imageIssue==nil {return nil}
            }
            if let target=stop.target,stop.reason.contains("[100%]"),
               let shot=book.parts.first(where:{$0.id==target.part})?.shots.first(where:{$0.id==target.shot}),
               !shot.framePrompt.contains("[100%]"),(try? ShotCues.intervals(shot.framePrompt,end:shot.end)) != nil {return nil}
            return stop
        }
        for part in book.parts where part.shots.isEmpty {
            if let why=part.pendingWriting?.failure,!why.isEmpty {
                return BlockedRun(stage:part.name+" · 分镜草稿",reason:why,target:nil,asset:nil)
            }
        }
        // Old builds only stored a history line. Confirm the fault against the current shot.
        if let line=book.bindingHistory?.last,line.hasPrefix("待核对"),line.contains("动作分段") {
            for (e,part) in book.parts.enumerated() {
                for (i,shot) in part.shots.enumerated() where shot.included && shot.job==nil && shot.takes.isEmpty {
                    let label="第 \(e+1) 集第 \(i+1) 镜"
                    guard line.contains(label+" ·") else{continue}
                    do {_=try ShotCues.intervals(shot.framePrompt,end:shot.end)}
                    catch {return BlockedRun(stage:"拍摄前检查",reason:label+" · "+error.localizedDescription,target:.init(book:book.id,part:part.id,shot:shot.id),asset:nil)}
                }
            }
        }
        return nil
    }
    var body:some View {
        VStack(spacing:0){
            if d.queueing(s),let id=current?.asset {
                HStack {
                    Text("资产待处理 · "+String(d.book.blockedStandards.count)+" 项").font(.callout).foregroundStyle(.orange)
                    Button("定位资产"){s.tab=5;d.step=1;d.locateAsset=id}
                    Button("查看原因"){detail=current}
                }
            }else if let stop=current,dismissed[d.book.id]==stop.reason,let id=stop.asset {
                HStack {
                    Text("阻塞中 · "+stop.stage).lineLimit(1).foregroundStyle(.orange)
                    Spacer()
                    Button("定位资产"){s.tab=5;d.step=1;d.locateAsset=id}
                    Button("展开原因"){dismissed[d.book.id]=nil}
                }.padding(.horizontal,12)
            }else if let stop=current,dismissed[d.book.id] != stop.reason {
                HStack(spacing:12){
                    Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment:.leading,spacing:4){
                        Text((stop.asset==nil ? "上次阻塞 · ":"资产阻塞 · ")+d.book.title+" · "+stop.stage).bold().foregroundStyle(.orange)
                        Text(stop.reason.components(separatedBy:"已撤下本批").first?.clean ?? stop.reason).lineLimit(2).textSelection(.enabled)
                    }
                    Spacer()
                    if let a=d.book.art.first(where:{$0.id==stop.asset}) {
                        AssetRecoveryButtons(d:d,s:s,item:a){}
                    }else if let t=stop.target,let e=d.book.parts.firstIndex(where:{$0.id==t.part}),
                       let i=d.book.parts[e].shots.firstIndex(where:{$0.id==t.shot}) {
                        Button("定位第 \(e+1) 集第 \(i+1) 镜"){d.browse(e,i,whileWorking:d.queueing(s));d.step=2;s.tab=5}
                        let shot=d.book.parts[e].shots[i]
                        if stop.reason.contains("[100%]"),shot.framePrompt.contains("[100%]"),shot.included,shot.job==nil,shot.attempts==0,shot.takes.isEmpty,shot.choice==nil {
                            Button("本地修复本镜"){
                                s.perform(stage:"引用检查"){
                                    guard d.book.id==t.book,d.book.parts.indices.contains(e),d.book.parts[e].id==t.part,
                                          d.book.parts[e].shots.indices.contains(i),d.book.parts[e].shots[i]==shot else{throw Issue("镜头已变化，请重新核对。")}
                                    d.stop=false;s.pause=false
                                    try await d.inspectBindings(s,rows:[(e,i)],enabled:false,manual:true)
                                    stops[t.book]=nil
                                    s.status=d.message+" · 未提交拍摄"
                                    d.episode=e;d.focus=i;d.step=2;s.tab=5
                                }
                            }.disabled(s.busy).help("只检查并保存本镜的引用和时序，不开机、不提交视频")
                        }
                    }
                    Button(stop.asset==nil ? "原因与处理":d.book.blockedStandards.count>1 ? "集中处理 · "+String(d.book.blockedStandards.count)+" 项":"DeepSeek 修复…"){detail=stop}
                    Button("收起"){dismissed[d.book.id]=stop.reason}.help("仅收起提示，不会重启任务")
                }.padding(12).background(.orange.opacity(0.1),in:RoundedRectangle(cornerRadius:12))
            }
        }
        .onChange(of:s.error){_,text in
            guard !text.isEmpty,let stage=s.failedStage else{return}
            let id=s.repairTarget?.book ?? d.book.id
            stops[id]=BlockedRun(stage:stage,reason:text,target:s.repairTarget,asset:s.noticeAsset)
            dismissed[id]=nil
        }
        .sheet(isPresented:Binding(get:{detail != nil},set:{if !$0 {detail=nil}})){
            ProductionNotice(s:s,d:d,settingsPage:$settingsPage,saved:detail)
        }
    }
}

private struct AssetRecoveryButtons:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let item:ArtItem
    var close:()->Void
    var body:some View {
        HStack {
            if d.book.wholeLibrary,item.needsStandard,!item.locked,item.manualPicture != true,
               item.pendingImage==nil,d.book.retry,Recovery.shared.enabled {
                Button("智能修复并续跑"){
                    close();s.tab=5;d.step=2;d.resumeBlockedAsset=item.id
                }.tint(iris).disabled(d.queueing(s)).help("先确认当前拍摄范围和费用。所有标准图通过后才会拍摄。")
            }
            AssetDecisionButton(d:d,s:s,target:item.id)
            Button("定位资产"){close();s.tab=5;d.step=1;d.locateAsset=item.id}
            Button("手动修改"){close();s.tab=5;d.step=1;d.editBlockedAsset=item.id}.disabled(item.locked || d.queueing(s))
        }
    }
}

private struct ProductionNotice:View {
    @ObservedObject var s:Studio
    @ObservedObject var d:Director
    @Environment(\.dismiss) private var dismiss
    @Binding var settingsPage:Int
    var saved:BlockedRun?=nil
    private var raw:String {saved?.reason ?? s.error}
    private var primary:String {raw.components(separatedBy:"已撤下本批").first ?? ""}
    private var receipt:Bool {primary.contains("回执") || primary.contains("任务号")}
    private var draftTarget:(Int,Int)? {
        for (e,part) in d.book.parts.enumerated() where part.shots.isEmpty {
            if let draft=part.pendingWriting,let failure=draft.failure,!failure.isEmpty,
               primary.contains(failure),let i=draft.blockedShot {return (e,i)}
        }
        return nil
    }
    @State private var selectedBlocker:UUID?
    private var item:ArtItem? {d.book.art.first{$0.id==(selectedBlocker ?? (saved == nil ? s.noticeAsset:saved?.asset))}}
    private var targets:[Recovery.Target] {
        if let a=item {return d.book.affectedShots(a.id)}
        if let t=(saved == nil ? s.repairTarget:saved?.target),t.book==d.book.id {return [t]}
        return []
    }
    private var tip:String {
        if let a=item {
            if let n=d.book.splitCount(a) {
                return "人数质检连续未通过。确认续跑后，分成 \(n/2) 人和 \(n-n/2) 人两组，分别质检，在 Mac 合成一张图再核对总人数。未通过不拍摄。续跑会使用当前拍摄范围，可能开机计费。"
            }
            if a.pendingImage != nil {return "先在资产制作中点「核对并继续」，确认原任务结果，避免重复扣费。"}
            if a.locked {return "检查锁定的参考图。需要修改时请另建版本，或确认后解锁。"}
            if a.manualPicture==true {return "手动绑定的原图受保护。请核对图片，必要时重新绑定正确的参考图。"}
            if a.requiresBuzzCut && (raw.contains("刘海") || raw.contains("寸头")) {
                return "先修正角色基准图。检查固定造型为寸头、露出前额。若自定义提示词中有刘海，请先改正。重新生成并通过质检后，再从「剧本与风格」续跑全自动成片。"
            }
            return "打开资产，核对固定造型和绘图提示词。已有图可点「复核当前图」，明确不合格再重绘。通过后续跑原任务。"
        }
        if let (_,i)=draftTarget {return "第 "+String(i+1)+" 镜仍在写作草稿中。可定位查看原提示词，按原设置续做全自动成片。此步骤无需核对视频回执。"}
        if receipt {return "请先到任务中心核对原任务状态和下载记录，避免重复提交。"}
        if raw.contains("余额") || raw.contains("密钥") {return "先在系统设置核对所用服务的账户、余额和密钥，再重试。"}
        if primary.contains("[100%]") || primary.contains("动作分段") {
            return "定位分镜，在「03 分镜与拍摄」打开「拍摄设置」，点「检查并修复引用」。若仍报错，请在视频提示词中将末段动作提前，保证时间递增，再检查并续跑全自动成片。"
        }
        if !targets.isEmpty {return "打开对应分镜，核对该镜头的提示词、引用资产和前后镜头接续，保存后再续跑。"}
        if raw.contains("网络") || raw.contains("连接") {return "先展开顶部连接状态，检查优云和烟火 AI 是否就绪。已提交的任务请先核对进度。"}
        return "请按下方原始提示检查对应设置。若已提交生成任务，先在任务中心确认状态，再决定是否重试。"
    }
    private func locate(_ e:Int,_ i:Int,_ asset:UUID?){
        d.episode=e;d.focus=i;d.step=asset==nil ? 2:1
        d.locateAsset=asset;s.tab=5;dismiss()
    }
    var preview:CGSize?=nil
    @FocusState private var closeFocus:Bool
    private var size:CGSize {
        if let preview {return preview}
        let screen=NSApp.keyWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x:0,y:0,width:1280,height:850)
        return CGSize(width:min(item==nil ? 880:1320,screen.width-84),height:min(920,screen.height-108))
    }
    @ViewBuilder private var details:some View {
                VStack(alignment:.leading,spacing:14) {
                    if let a=item {
                        let waiting=d.book.waitingStandards(for:a.id)
                        if !waiting.isEmpty {
                            Text("依赖此图 · "+waiting.map(\.name).joined(separator:"、")).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                        RepairReference(d:d,s:s,item:a).id(a.id)
                        Divider()
                    }
                    Text("建议处理").bold().foregroundStyle(iris)
                    Text(tip).fixedSize(horizontal:false,vertical:true)
                    if let (e,i)=draftTarget {
                        Button("定位第 \(e+1) "+(d.book.long ? "章":"集")+" · 第 \(i+1) 镜草稿"){
                            d.episode=e;d.step=0;s.tab=5;d.noticeJump=UUID();dismiss()
                        }.solid().disabled(s.busy)
                    }else if receipt || item?.pendingImage != nil {
                        Button("打开任务中心 · 核对状态和下载"){s.tab=1;dismiss()}.solid()
                    }else if primary.contains("密钥") || primary.contains("余额") || primary.contains("网络") || primary.contains("连接") {
                        Button("打开相关设置"){
                            settingsPage=primary.contains("DeepSeek") || primary.contains("密钥") ? 3:(primary.contains("余额") ? 0:2)
                            s.tab=2;dismiss()
                        }
                    }
                    if !targets.isEmpty {
                        Text("关联片段 · \(targets.count) 镜").bold().foregroundStyle(iris)
                        ForEach(targets,id:\.shot){t in
                            if let e=d.book.parts.firstIndex(where:{$0.id==t.part}),
                               let i=d.book.parts[e].shots.firstIndex(where:{$0.id==t.shot}) {
                                let shot=d.book.parts[e].shots[i]
                                HStack {
                                    Text("第 \(e+1) "+(d.book.long ? "章":"集")+" · 第 \(i+1) 镜").bold()
                                    Text(shot.scene.isEmpty ? shot.caption:shot.scene).fixedSize(horizontal:false,vertical:true).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("查看分镜"){locate(e,i,nil)}
                                    if let a=item {Button("定位资产"){locate(e,i,a.id)}}
                                }.disabled(s.busy)
                            }
                        }
                    }
                    Text("原始提示").bold().foregroundStyle(iris)
                    Text(raw).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(18)
    }
    @ViewBuilder private func blockerMenu(_ a:ArtItem)->some View {
        let list=d.book.blockedStandards
        if list.count>1 {
            HStack(spacing:12) {
                Label("集中处理 · \(list.count) 项",systemImage:"tray.full").bold().foregroundStyle(.orange)
                Menu {
                    ForEach(list){root in
                        let title="\(root.kind) · \(root.name) · v\(root.version)"
                        Button(root.id==a.id ? "✓ "+title:title){selectedBlocker=root.id}
                    }
                } label:{Text(a.kind+" · "+a.name)}
                .frame(maxWidth:340)
                if size.width>=980 {Text("先处理有依赖的底图。切换前请应用要保留的方案。").foregroundStyle(.secondary).font(.callout)}
                Spacer()
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            HStack(spacing:14) {
                Image(systemName:item==nil ? "exclamationmark.triangle":"photo.badge.exclamationmark")
                    .font(.title2).foregroundStyle(.orange).frame(width:46,height:46)
                    .background(.orange.opacity(0.12),in:RoundedRectangle(cornerRadius:13))
                VStack(alignment:.leading,spacing:4){
                    Text(item==nil ? "智驾提示":"智驾提示  /  资产修复").font(.headline).foregroundStyle(iris)
                    Text(item.map{$0.kind+" · "+$0.name} ?? d.book.title).font(.title2.bold()).textSelection(.enabled)
                }
                Spacer()
                if let a=item,size.width>=1060 {AssetRecoveryButtons(d:d,s:s,item:a){dismiss()}}
            }
            if let a=item,size.width<1060 {
                ScrollView(.horizontal){AssetRecoveryButtons(d:d,s:s,item:a){dismiss()}.padding(3)}
            }
            if let a=item {blockerMenu(a)}
            if let a=item,size.width>=980 {
                HStack(alignment:.top,spacing:16) {
                    ScrollView {details}.frame(width:size.width*0.43).background(soft.opacity(0.67),in:RoundedRectangle(cornerRadius:18))
                    ScrollView {AssetRepairBox(d:d,s:s,item:a,close:{dismiss()}).id(a.id)}
                        .background(iris.opacity(0.065),in:RoundedRectangle(cornerRadius:18))
                }
            }else{
                ScrollView {
                    if let a=item {
                        Text(a.imageIssue ?? primary).foregroundStyle(.orange).textSelection(.enabled).padding()
                        AssetRepairBox(d:d,s:s,item:a,close:{dismiss()}).id(a.id)
                    }
                    details
                }.background(soft.opacity(0.67),in:RoundedRectangle(cornerRadius:18))
            }
            HStack{
                Button("复制提示"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(raw+"\n"+tip,forType:.string)}
                if item != nil {Text(d.book.title).foregroundStyle(.secondary).lineLimit(1)}
                Spacer()
                Button("关闭"){dismiss()}.keyboardShortcut(.cancelAction).focused($closeFocus)
            }
        }.font(.system(size:16)).padding(22).frame(width:size.width,height:size.height)
        .background(graphite).preferredColorScheme(.dark)
        .defaultFocus($closeFocus,true)
    }
}

private struct FullDrawing:View {
    let title:String,text:String
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text(title).bold().foregroundStyle(iris)
                Spacer()
                Text("\(text.count) 字").font(.caption).foregroundStyle(.secondary)
                Button("复制全文"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string)}
                    .controlSize(.small).disabled(text.isEmpty)
            }
            Text(verbatim:text.isEmpty ? "没有可核实的原始送绘记录。":text)
                .font(.callout).lineSpacing(4).lineLimit(nil).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
        }.padding(13).background(graphite.opacity(0.7),in:RoundedRectangle(cornerRadius:12))
    }
}

private struct RepairReference:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let item:ArtItem
    @State private var prompts:RepairPrompts?
    @State private var valid=false
    private var review:PictureReview? {d.book.checks?.last{$0.id==item.id && $0.result.verdict=="fail"}}
    var body:some View {
        Label("阻塞原因",systemImage:"exclamationmark.circle").bold().foregroundStyle(.orange)
        Text(item.imageIssue ?? review?.result.reason ?? "请核对原始提示").fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        HStack(alignment:.top,spacing:14){
            if let r=review,valid {
                AssetThumbnail(file:ExhibitAsset(url:r.file,label:item.name+" · 最近送检"),pixels:520)
                    .frame(width:146,height:174).clipped().clipShape(RoundedRectangle(cornerRadius:10))
            }
            VStack(alignment:.leading,spacing:8) {
                Text("资产设定").bold().foregroundStyle(iris)
                Text(item.line).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                if let brief=item.repairBrief {Text("已补充 · "+brief).foregroundStyle(aqua).textSelection(.enabled)}
            }
        }
        Text("画风 · "+(item.standardLook ?? d.book.style)).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        FullDrawing(title:"出错时的完整提示词",text:prompts?.failed ?? "")
        DisclosureGroup("对照最初提示词") {
            FullDrawing(title:"首次送绘",text:prompts?.first ?? "")
        }
        DisclosureGroup("当前绘图提示词") {
            FullDrawing(title:"当前送绘全文",text:d.book.finalArtText(item))
        }
        Divider().task(id:review) {
            prompts=RepairPrompts(book:d.book,item:item,jobs:s.jobs)
            valid=false
            if let r=review {valid=(try? PictureReview.hash(r.file))==r.digest}
        }
    }
}

private struct AssetRepairBox:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let item:ArtItem
    let close:()->Void
    private enum RepairField:Hashable {case request,change}
    @FocusState private var field:RepairField?
    @State private var inputID=UUID()
    @State private var releaseTask:Task<Void,Never>?
    @State private var inputWarning=""
    @State private var request=""
    @State private var working=false
    @State private var diagnosis=""
    @State private var change=""
    @State private var error=""
    @State private var snapshot:Drama?
    @State private var task:Task<Void,Never>?
    @State private var matched=false
    @State private var undoItem:ArtItem?
    @State private var restoredItem:ArtItem?
    @State private var first=""
    private var proposed:String? {
        guard var next=snapshot,next==d.book,!change.clean.isEmpty,change.count<=260,
              let k=next.art.firstIndex(where:{$0.id==item.id}) else{return nil}
        next.art[k].repairBrief=change.clean
        return next.finalArtText(next.art[k])
    }
    private var frozen:Bool {s.busy || s.directing || d.automated || item.pendingImage != nil || item.locked || item.groupJobs != nil}
    private func editor(_ target:RepairField,_ value:Binding<String>,limit:Int,height:CGFloat)->some View {
        let binding=Binding<String>(get:{value.wrappedValue},set:{text in
            let old=value.wrappedValue
            guard old != text else{return}
            value.wrappedValue=text
            if target == .request {snapshot=nil;diagnosis="";change="";error=""}
            guard !working else{return}
            releaseTask?.cancel()
            do {
                try s.repairEdited(inputID,from:old,to:text,active:NSApp.isActive)
                inputWarning=""
            }catch{inputWarning="未能暂停空闲关机，请检查优云状态。"}
        })
        return VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(target == .request ? "你的要求（可选）":"补充绘图要求").bold()
                Spacer()
                Text("\(value.wrappedValue.count) / \(limit)").font(.callout.monospacedDigit())
                    .foregroundStyle(value.wrappedValue.count>limit ? Color.orange:Color.secondary)
            }
            TextEditor(text:binding).font(.system(size:17)).lineSpacing(5)
                .scrollContentBackground(.hidden).focused($field,equals:target)
                .padding(12).frame(height:height).disabled(working)
                .background(graphite.opacity(0.85),in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).stroke(field==target ? iris:Color.white.opacity(0.14)))
                .accessibilityLabel(target == .request ? "修复要求":"补充绘图要求")
            if value.wrappedValue.count>limit {Text("超过上限，请精简 "+String(value.wrappedValue.count-limit)+" 字。").foregroundStyle(.orange)}
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("让 DeepSeek 修复",systemImage:"wand.and.stars").font(.title2.bold()).foregroundStyle(iris)
            Text("自动附上资产设定、画风、质检原因、关联镜头和可查到的绘图提示词。此处只发送文字，生成方案不会开启优云。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("一键还原最初提示词"){restore(false)}.disabled(frozen || working || first.isEmpty || restoredItem==item)
                if restoredItem==item {Button("撤销还原"){restore(true)}.disabled(frozen || working)}
                Text(first.isEmpty ? "未找到可核实的首次送绘记录":"只修改提示词，不启动重绘").font(.caption).foregroundStyle(.secondary)
            }
            .task(id:item.id){first=RepairPrompts(book:d.book,item:item,jobs:s.jobs).first}
            if restoredItem==item {
                Text("已还原并保存，原图和质检记录保留。").foregroundStyle(aqua)
                FullDrawing(title:"还原后的完整提示词",text:d.book.finalArtText(item))
            }
            editor(.request,$request,limit:2000,height:210)
            HStack {
                Button(working ? "正在分析…":"生成修复方案"){analyze()}.buttonStyle(.borderedProminent).tint(iris).controlSize(.large)
                    .disabled(working || s.busy || request.count>2000)
                if working {ProgressView().controlSize(.small)}
                Spacer()
                if s.repairInputs[inputID] != nil && !working {
                    Button("结束输入"){field=nil;releaseInput()}
                }else if !working && request.isEmpty {Text("留空也可以分析").font(.callout).foregroundStyle(.secondary)}
            }
            if let note=s.repairPowerNote,working || s.repairInputs[inputID] != nil {
                Label(note,systemImage:"pause.circle").foregroundStyle(aqua)
            }
            Text("仅打开窗口不会暂停关机。停止编辑 90 秒后恢复空闲计时，分析期间继续保护。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if !inputWarning.isEmpty {Text(inputWarning).foregroundStyle(.orange)}
            if !error.isEmpty {Text(error).foregroundStyle(.orange).textSelection(.enabled)}
            Divider()
            if diagnosis.isEmpty {
                Label(working ? "正在核对设定与失败记录…":"修复方案将在这里显示",systemImage:"text.bubble").foregroundStyle(.secondary)
            }else{
                Text("原因分析").bold().foregroundStyle(aqua)
                Text(diagnosis).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                Text(matched ? "已附上原任务送绘文本":"原任务未匹配，依据质检记录与当前设定分析").font(.callout).foregroundStyle(.secondary)
                if snapshot != nil {
                    editor(.change,$change,limit:260,height:184)
                    if let text=proposed {
                        FullDrawing(title:"修复后的完整提示词",text:text)
                        Text("设定不变时，下一次标准图重绘使用这份全文。若仍未通过质检，后续修复会另行调整。").font(.caption).foregroundStyle(.secondary)
                    }else if snapshot != d.book {Text("工程已变化，请重新分析。").foregroundStyle(.orange)}
                    Text("仅更换本资产的修复补充，保留原提示词。续跑前仍需确认范围和费用。").font(.caption)
                    HStack {
                        Button("应用并定位"){apply(false)}
                        if d.book.wholeLibrary && item.needsStandard && item.manualPicture != true {
                            Button("应用并确认续跑…"){apply(true)}
                        }
                    }.disabled(frozen || proposed==nil)
                    if frozen {Text("制作中、已锁定或回执待核对时，只能查看建议。").font(.caption)}
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(20)
        .onChange(of:field){_,value in
            guard value==nil else{return}
            releaseTask?.cancel()
            releaseTask=Task { @MainActor in
                do {try await Task.sleep(for:.milliseconds(350))}catch{return}
                if field==nil {s.endRepairInput(inputID)}
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)){_ in
            releaseInput()
        }
        .onDisappear{releaseInput();task?.cancel()}
    }
    private func releaseInput(){
        releaseTask?.cancel()
        s.endRepairInput(inputID)
        inputWarning=""
    }
    private func restore(_ undo:Bool) {
        do {
            let base=d.book
            guard !working,!frozen,let k=base.art.firstIndex(where:{$0==item}) else{throw Issue("资产已变化，请重新打开修复窗口。")}
            var next=base
            if undo {
                guard let old=undoItem,restoredItem==item else{throw Issue("资产已变化，未覆盖修改。")}
                next.art[k]=old
            }else{
                guard first==RepairPrompts(book:base,item:item,jobs:s.jobs).first else{throw Issue("原始记录已变化，请重新核对。")}
                try next.restoreDrawing(item,first:first)
            }
            d.book=next
            do {try d.save()}catch{d.book=base;throw error}
            undoItem=undo ? nil:base.art[k]
            restoredItem=undo ? nil:next.art[k]
            snapshot=nil;diagnosis="";change="";error=""
            field=nil;releaseInput()
        }catch{self.error=error.localizedDescription}
    }
    private func analyze(){
        let book=d.book,asset=item,hint=request,jobs=s.jobs
        working=true;diagnosis="";change="";error="";snapshot=nil
        field=nil
        task=Task { @MainActor in
            defer {working=false;releaseInput()}
            do {
                try await s.duringAssetRepair {
                releaseInput()
                let writer=try s.unifiedWriter()
                let records=RepairPrompts(book:book,item:asset,jobs:jobs)
                let last=records.failed
                var input=book.repairInput(asset,request:hint,last:last)
                input["最初送绘"]=records.first
                input["完整阻塞提示"]=asset.imageIssue ?? ""
                if let bad=records.check {
                    input["质检原因"]=bad.result.reason
                    input["质检类别"]=bad.result.issues
                    input["当时验收要求"]=bad.context
                }
                let reply=try await writer.client.writingReply(model:writer.model,rules:AssetRepairAdvice.rules,input:input)
                try Task.checkCancellation()
                let suggestion=try AssetRepairAdvice(reply)
                matched = !last.isEmpty
                diagnosis=suggestion.diagnosis;change=suggestion.change
                if !change.isEmpty {snapshot=book}
                }
            } catch {if !Task.isCancelled {self.error=error.localizedDescription}}
        }
    }
    private func apply(_ resume:Bool){
        do {
            guard !frozen,let base=snapshot,base==d.book else{throw Issue("工程已变化，请重新生成方案。")}
            var next=base
            guard let expected=proposed else{throw Issue("请先核对修复全文。")}
            try next.applyAdvice(change,original:item,project:base.id)
            guard let updated=next.art.first(where:{$0.id==item.id}),next.confirmedText(updated)==expected else{throw Issue("绘图要求已变化，请重新分析。")}
            d.book=next
            do {try d.save()} catch {d.book=base;throw error}
            close();s.tab=5
            if resume {d.step=2;d.resumeBlockedAsset=item.id}
            else {d.step=1;d.locateAsset=item.id}
        }catch {self.error=error.localizedDescription}
    }
}
