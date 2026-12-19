import SwiftUI

let iris=Color(red:0.31,green:0.22,blue:0.82)
let ink=Color(red:0.105,green:0.10,blue:0.25)
let soft=Color(red:0.955,green:0.96,blue:1)
let aqua=Color(red:0.44,green:0.99,blue:0.89)
let studioLight=LinearGradient(colors:[Color(red:0.24,green:0.35,blue:0.96),Color(red:0.43,green:0.20,blue:0.88)],startPoint:.leading,endPoint:.trailing)
let studioNight=LinearGradient(colors:[Color(red:0.18,green:0.14,blue:0.44),ink,Color(red:0.075,green:0.13,blue:0.31)],startPoint:.topLeading,endPoint:.bottomTrailing)
struct StudioAction:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        let down=configuration.isPressed
        return configuration.label.font(.system(size:14,weight:.semibold))
            .foregroundStyle(.white).padding(.horizontal,18).padding(.vertical,10)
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
            .background(RoundedRectangle(cornerRadius:20).fill(.white)
                .shadow(color:ink.opacity(0.06),radius:7,y:4))
            .overlay(RoundedRectangle(cornerRadius:20).stroke(iris.opacity(0.075)).allowsHitTesting(false))
    }
    func solid()->some View{self.buttonStyle(StudioAction())}
}
struct Root:View {
    static let logo:Image = {
        guard let url=Bundle.main.url(forResource:"StudioMark",withExtension:"png"),
              let icon=NSImage(contentsOf:url) else {return Image(systemName:"play.square.fill")}
        return Image(nsImage:icon).renderingMode(.original)
    }()
    @StateObject var s=Studio()
    @State var confirm=false
    @State var forget=false
    @State var showError=false
    @State var started=false
    @State var sshOpen=true
    @State var retry:Project?
    let pages=["创作工作台","生成记录","云端连接"]
    let modes=[("文生视频","text.alignleft"),("首帧视频","photo"),("参考图视频","photo.on.rectangle"),("API 工作流","point.3.connected.trianglepath.dotted")]
    let icons=["wand.and.stars","play.rectangle.on.rectangle.fill","cloud.fill"]
    func note(_ str:String)->some View{Text(str).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
    func heading(_ str:String)->some View{Text(str).font(.system(size:16,weight:.semibold))}
    var body:some View {
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:10){
                HStack(spacing:10){
                    Self.logo.resizable().interpolation(.high).scaledToFit().frame(width:54,height:54).shadow(color:iris.opacity(0.6),radius:9,y:4)
                    Text("智驾 AI").font(.system(size:23,weight:.bold,design:.rounded))
                }.padding(.bottom,24)
                ForEach(0..<3,id:\.self){i in
                    Button{ s.tab=i } label:{
                        HStack(spacing:12){Image(systemName:icons[i]).frame(width:20).foregroundStyle(s.tab==i ? aqua:.white.opacity(0.75));Text(pages[i]).font(.system(size:14,weight:.medium));Spacer()}
                            .padding(12).background(studioLight.opacity(s.tab==i ? 1:0),in:RoundedRectangle(cornerRadius:13))
                            .overlay(RoundedRectangle(cornerRadius:13).stroke(Color.white.opacity(s.tab==i ? 0.26:0))).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                VStack(alignment:.leading,spacing:10){
                    HStack{Circle().fill(s.ready ? aqua:Color.orange).frame(width:7,height:7);Text(s.ready ? "已连接":"未连接").font(.headline)}
                    Text("优云智算  /  烟火AI").font(.subheadline)
                    Text(s.status).font(.callout).foregroundStyle(.white.opacity(0.76)).fixedSize(horizontal:false,vertical:true)
                    if s.busy {
                        HStack {
                            ProgressView().controlSize(.small)
                            if let start=s.phaseStart {
                                Text(start,style:.timer).font(.caption.monospacedDigit())
                            }
                        }
                    }
                    if !s.idleNote.isEmpty {Text(s.idleNote).font(.caption.monospacedDigit()).fixedSize(horizontal:false,vertical:true)}
                    if s.lease != nil && s.active != nil {
                        Label("正在处理 · 保持开机",systemImage:"shield.fill").font(.caption).foregroundStyle(aqua)
                    }
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
                Link("优云控制台  ↗",destination:console).foregroundStyle(aqua).padding(.leading,8).padding(.top,8)
            }.foregroundStyle(.white).padding(18).padding(.vertical,12).frame(width:214).background(studioNight)
            VStack(alignment:.leading,spacing:18){
                HStack{
                    Text(pages[s.tab]).font(.system(size:25,weight:.bold)).foregroundStyle(ink)
                    Spacer()
                    if s.tab==1 {
                        Button("打开作品目录"){try? FileManager.default.createDirectory(at:Project.library,withIntermediateDirectories:true);NSWorkspace.shared.open(Project.library)}
                    }else{Label("MiniMax H3",systemImage:"sparkles").font(.callout.bold()).foregroundStyle(iris).padding(.horizontal,12).padding(.vertical,6).background(iris.opacity(0.08),in:Capsule())}
                }.padding(.horizontal,10)
                ScrollView {
                    VStack(alignment:.leading,spacing:16){
                        if s.tab==0 {creator.disabled(s.busy)}
                        else if s.tab==1 {history}
                        else {settings.disabled(s.busy)}
                    }.padding(.vertical,10).padding(.horizontal,10)
                }
            }.padding(.horizontal,20).padding(.vertical,26).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).background(LinearGradient(colors:[soft,Color(red:0.93,green:0.96,blue:1)],startPoint:.topLeading,endPoint:.bottomTrailing))
        }.onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in s.tunnel?.stop()}
        .frame(minWidth:925,minHeight:690).tint(iris).preferredColorScheme(.light)
        .onAppear{if !started{started=true;s.load()}}
        .onChange(of:s.error){_,v in if !v.isEmpty {showError=true}}
        .alert("清除本机保存的 SSH、优云和写作凭据？",isPresented:$forget){
            Button("取消",role:.cancel){}
            Button("清除",role:.destructive){do{try s.forget()}catch{s.error=error.localizedDescription}}
        }message:{Text("仅清除这台 Mac 上智驾桌面版当前使用的凭据，不影响插件、云端和生成记录。")}
        .alert("智驾提示",isPresented:$showError){Button("知道了"){s.error=""}}message:{Text(s.error)}
        .alert("提交到烟火AI？",isPresented:$confirm){
            Button("取消",role:.cancel){s.pending=nil}
            Button("确认提交"){if let p=s.pending{s.perform{try await s.launch(p)}};s.pending=nil}
        }message:{if let p=s.pending{Text(confirmation(p))}}
        .alert("重新提交未完成的镜头？",isPresented:Binding(get:{retry != nil},set:{if !$0{retry=nil}})){
            Button("取消",role:.cancel){}
            Button("确认云端已失败，重做"){if var p=retry{p.receipt=nil;s.perform{try await s.launch(p)}}}
        }message:{Text("仅在已确认原任务失败或未被受理时使用。旧任务若仍在运行，会造成重复计算和费用。")}
    }
    func confirmation(_ p:Project)->String {
        var message="目标 "+(p.cloudID ?? s.client?.root.host ?? "烟火AI")+" · "+p.mode+" · "+String(p.shots.count)+" 项。"
        message += p.formatLabel+"。"
        if p.api==nil {message += "成片 \(p.totalSeconds) 秒，按 \(p.shots.count) 镜生成。"}
        message += p.api != nil ? ("将发送 "+(p.shots.first ?? "")+(p.picture==nil ? "。":"及参考图。")) : (p.picture==nil ? "将发送分镜文字。":"将发送分镜和所选图片。")
        if p.cloudID != nil && !s.ready {
            message += "若需要开机，将按优云当前费率计费，不设置固定关机时间。"
        }
        if p.cloudID != nil && s.autoStop {
            message += "本应用启动的实例在下载完成、连续空闲 30 分钟后关机，等待期间仍计费。退出或断网可能持续计费。"
        }else{message += "请留意按量费用，完成后核对关机状态。"}
        return message
    }
    var settings:some View{
        Group{
            PowerPanel(s:s)
            VStack(alignment:.leading,spacing:12){
                HStack{heading("连接烟火AI");Spacer();Link("镜像部署页  ↗",destination:imagePage)}
                note("优云智算  ·  RTX 4090 24GB  /  94–96GB 内存  /  按量计费")
                DisclosureGroup("优云 SSH 安全连接（公网 HTTP 入口使用）", isExpanded:$sshOpen){
                    VStack(alignment:.leading,spacing:8){
                        TextField("ssh -p 端口 root@地址",text:$s.sshCommand)
                        TextField("ssh-ed25519 主机公钥",text:$s.hostKey)
                        note("在优云网页终端用 cat /etc/ssh/ssh_host_ed25519_key.pub 查看主机公钥。只填写公钥。")
                        SecureField(s.hasSSH && s.verifiedHost ? "已记住密码 · 留空直接连接":"优云实例 SSH 密码",text:$s.loginSecret)
                        HStack{
                            Toggle("验证成功后记住 SSH 密码",isOn:$s.rememberSSH)
                            Spacer()
                            if s.hasSSH {Button("忘记密码"){do{try s.forgetLogin()}catch{s.error=error.localizedDescription}}}
                        }
                        note("只保存到本机钥匙串，地址和主机公钥必须同时匹配。已绑定优云时可直接使用上方的「仅连接」。")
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
            VStack(alignment:.leading,spacing:12){
                heading("DeepSeek 写作助手")
                HStack{SecureField("独立应用的 API 密钥（可选）",text:$s.key);TextField("模型名称",text:$s.model).frame(width:180)}
                note("密钥保存在此 Mac 的钥匙串。仅点「智能分镜」时发送创作要求，图片不会发给 DeepSeek。手写分镜可离线编辑。")
                HStack{Button("保存设置"){do{try s.save()}catch{s.error=error.localizedDescription}};Text(s.stateText).foregroundStyle(iris);Spacer();Button("清除本机凭据…"){forget=true}}
            }.panel()
            note("关闭智驾不会关闭优云实例。临时不用时请在优云控制台关机，另购存储可能继续计费。")
        }.textFieldStyle(.roundedBorder).controlSize(.large)
    }
    var creator:some View {
        Group{
            if s.managed {
                VStack(alignment:.leading,spacing:8) {
                    HStack{Label(s.ready ? "云端已就绪":"确认后自动开机并连接",systemImage:"bolt.fill").font(.system(size:16,weight:.semibold)).foregroundStyle(ink);Spacer();Button("实例管理"){s.tab=2}}
                    ShutdownOptions(s:s)
                }.panel()
            }
            VStack(alignment:.leading,spacing:14){
                HStack(spacing:4) {
                    ForEach(modes,id:\.0) { mode,symbol in
                        let selected=s.mode==mode
                        Button {
                            if !selected {s.mode=mode;s.editing=false}
                        }label:{
                            HStack(spacing:7) {
                                Image(systemName:symbol)
                                Text(mode)
                            }.font(.system(size:14,weight:.semibold))
                            .foregroundStyle(selected ? Color.white:ink.opacity(0.8))
                            .frame(maxWidth:.infinity,minHeight:36)
                            .background(studioLight.opacity(selected ? 1:0),in:RoundedRectangle(cornerRadius:11))
                            .shadow(color:iris.opacity(selected ? 0.12:0),radius:3,y:2)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
                    }
                }.padding(4).background(soft,in:RoundedRectangle(cornerRadius:15))
                if s.mode=="API 工作流" {
                    apiLibrary
                }else{
                    if s.mode != "文生视频" {
                        HStack{
                            if let file=s.image,let img=NSImage(contentsOf:file){Image(nsImage:img).resizable().scaledToFit().frame(width:92,height:60)}
                            Button(s.image?.lastPathComponent ?? "选择图片…"){s.choose(false)}
                            note(s.mode=="首帧视频" ? "所有镜头都从这张图起始。":"各镜共用此图，需云端 ref2va。")
                        }
                    }
                    heading("想拍什么？")
                    ZStack(alignment:.topLeading){
                        if s.draft.isEmpty {Text("例如，拍两位朋友在海边散步、追浪和拾贝，最后坐在礁石上看日落。").foregroundStyle(.secondary).padding(10)}
                        TextEditor(text:$s.draft).font(.system(size:15)).scrollContentBackground(.hidden).padding(6).onChange(of:s.draft){_,_ in s.editing=false}
                    }.frame(height:148).background(soft,in:RoundedRectangle(cornerRadius:13)).overlay(RoundedRectangle(cornerRadius:13).stroke(iris.opacity(0.13)).allowsHitTesting(false))
                    HStack{
                        Picker("画质",selection:$s.width){Text("480p 试片").tag(864);Text("720p 横屏 · 16:9").tag(1280);Text("720p 竖屏 · 9:16").tag(720)}.frame(width:222)
                        Spacer()
                        Text("智能分镜")
                        TextField("1–240",text:$s.secondsText).textFieldStyle(.roundedBorder).frame(width:65).multilineTextAlignment(.center)
                        Text(s.seconds==nil ? "请输入 1–240 秒":"秒 · \(s.count) 镜").monospacedDigit().foregroundStyle(s.seconds==nil ? Color.red:ink)

                    }
                    HStack{
                        Button("手动分镜 · 每行一镜"){s.perform{try await s.plan(false)}}.disabled(s.draft.clean.isEmpty)
                        Spacer()
                        Button{s.perform{try await s.plan(true)}} label:{Label("DeepSeek 智能分镜",systemImage:"sparkles")}.solid().disabled(s.draft.clean.isEmpty || s.seconds==nil)
                    }
                }
            }.panel()
            if s.editing && s.mode != "API 工作流" {
                VStack(alignment:.leading,spacing:12){
                    heading("分镜预览  ·  \(s.shots.count) 镜  /  \(s.seconds ?? 0) 秒")
                    ForEach(s.shots.indices,id:\.self){i in
                        HStack(alignment:.top){Text(String(format:"%02d",i+1)).monospacedDigit().foregroundStyle(iris);TextField("分镜描述",text:$s.shots[i],axis:.vertical).textFieldStyle(.roundedBorder).lineLimit(2...10)}
                    }
                    Button("预览并确认生成"){submit()}.solid().disabled(!s.previewable)
                }.panel()
            }
            if !s.ready && !s.managed {HStack{note("可先准备分镜，绑定优云后可按需开机。");Spacer();Button("去连接"){s.tab=2}}.panel()}
            if s.mode != "API 工作流" {
                note("每镜生成 5 秒，末镜按目标秒数裁剪。"+(s.width==720 ? "竖屏 720 × 1280，建议使用 9:16 素材。":(s.width==1280 ? "横屏 1280 × 720。":"试片 864 × 480。")))
            }
        }
    }
    @ViewBuilder var apiLibrary:some View {
        HStack {
            heading("本机工作流")
            Spacer()
            Button("打开目录"){NSWorkspace.shared.open(Studio.templates)}
            Button("导入其他 JSON…"){s.choose(true)}
        }
        ForEach(s.templatesList(),id:\.self){ file in
            Button {s.custom=file} label:{
                HStack {
                    Image(systemName:s.custom==file ? "checkmark.circle.fill":"circle")
                    Text(file.deletingPathExtension().deletingPathExtension().lastPathComponent)
                    Spacer()
                    Text("API JSON").font(.caption)
                }.foregroundStyle(s.custom==file ? iris:ink).padding(9)
                .background(s.custom==file ? soft:Color.clear,in:RoundedRectangle(cornerRadius:9))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        if let file=s.custom {
            Divider()
            Text(file.lastPathComponent).font(.headline)
            switch s.templateName {
            case "写作助手":
                note("原图没有文本输出。切换到内置 DeepSeek 智能分镜，输入文案和秒数后生成提示词。")
                Button("转到智能分镜"){s.mode="文生视频";s.editing=false}.solid()
            case "自媒体视频一键模仿":
                note("原图调用 Gemini 分析视频并输出分镜图片。需先配置远端视频、Gemini 和专用节点，当前仅供导出。")
                Button("定位模板"){NSWorkspace.shared.activateFileViewerSelecting([file])}
            default:
                if s.pictureTemplate {
                    TextField("输入本次图像提示词",text:$s.apiPrompt,axis:.vertical).lineLimit(2...8).textFieldStyle(.roundedBorder)
                    if s.templateName=="AI影视分镜出图" {
                        Button(s.image?.lastPathComponent ?? "选择分镜参考图…"){s.choose(false)}
                    }
                    note("使用迁移版单图模板，需云端安装对应 checkpoint。结果保存为 PNG。")
                }else if s.templateName=="AI视频生成工作流" {
                    note("迁移版依赖 H3 Easy 节点及远端参考素材。使用烟火AI 内置模式可选本机图片和时长。")
                    Button("使用内置参考图视频"){s.mode="参考图视频";s.editing=false}
                }else{
                    note("按 JSON 参数运行一次，保存第一份 MP4 或 PNG 输出。")
                }
                Button("检查并预览提交"){submit()}.solid().disabled(!s.previewable)
            }
        }
    }
    func submit(){s.perform{try await s.prepare();confirm=true}}
    var history:some View {
        Group{
            if s.jobs.isEmpty {VStack(alignment:.leading,spacing:12){heading("还没有生成记录");note("点击创作工作台准备第一个镜头。提交后，每一镜的进度与作品都会保存在这台 Mac。");Button("开始创作"){s.tab=0}.solid()}.panel()}
            ForEach(s.jobs){p in
                VStack(alignment:.leading,spacing:10){
                    HStack{heading(p.mode+"  ·  "+p.formatLabel+"  ·  "+p.prefix);Spacer();Text(p.created.formatted()).font(.caption)}
                    Text(p.shots.first ?? "").lineLimit(2)
                    ProgressView(value:Double(p.cursor),total:Double(p.shots.count))
                    Text("已下载 \(p.cursor) / \(p.shots.count)  ·  "+(s.active?.id==p.id ? s.status:p.status)).foregroundStyle(iris)
                    if let stages=p.stages {DisclosureGroup("查看分阶段耗时"){note(stages)}}
                    if let id=p.receipt{Text("任务号  "+id).textSelection(.enabled).font(.caption)}
                    HStack{
                        Button("作品目录"){NSWorkspace.shared.open(p.folder)}
                        if p.completed {Button("定位成片"){NSWorkspace.shared.activateFileViewerSelecting([p.finalURL])}}
                        if p.api==nil {Button("用这组分镜再创作"){s.mode=p.mode;s.draft=p.shots.joined(separator:"\n");s.width=p.width;s.secondsText=String(p.totalSeconds);s.image=p.picture.map{URL(fileURLWithPath:$0)};s.tab=0}.disabled(s.busy)}
                        Spacer()
                        if s.active?.id==p.id {Button(s.pause ? "暂停中":"暂停后续提交"){s.pause=true}.disabled(s.pause)}
                        else if !p.completed {
                            if p.receipt != nil{Button("失败重做…"){retry=p}.disabled(s.busy || !s.ready)}
                            if s.ready {
                                Button("核对并继续"){s.perform{try await s.launch(p)}}.disabled(s.busy)
                            }else if s.managed && p.cloudID==s.boundID {
                                Button("连接并继续…"){s.pending=p;confirm=true}.disabled(s.busy)
                            }else{Button("去连接"){s.tab=2}.disabled(s.busy)}
                        }
                    }
                }.panel()
            }
        }
    }
}
struct ZJApp:App {
    var body:some Scene {Window("智驾 AI · 创作工作台",id:"studio"){Root()}.defaultSize(width:1050,height:760).windowResizability(.contentMinSize)}
}
