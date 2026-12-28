import SwiftUI
import UniformTypeIdentifiers

// Use logical window points, independent of the display's Retina backing scale.
struct StudioLayout:Equatable {
    let scale:CGFloat
    let size:CGSize
    init(_ bounds:CGSize) {
        let w=max(1,bounds.width),h=max(1,bounds.height)
        let extra=min((w-1360)/1360,(h-860)/860)
        scale=1+max(0,min(0.55,extra*0.68))
        size=CGSize(width:w/scale,height:h/scale)
    }
    var deskHeight:CGFloat {465+min(460,max(0,size.height-860)*0.84)}
    var coverHeight:CGFloat {132+min(84,max(0,size.width-1360)*0.09)}
}
private struct StudioLayoutKey:EnvironmentKey {
    static let defaultValue=StudioLayout(CGSize(width:1360,height:860))
}
extension EnvironmentValues {
    var studioLayout:StudioLayout {
        get{self[StudioLayoutKey.self]}
        set{self[StudioLayoutKey.self]=newValue}
    }
}
struct StudioViewport<Content:View>:View {
    @ViewBuilder let content:()->Content
    var body:some View {
        GeometryReader { proxy in
            let metrics=StudioLayout(proxy.size)
            content()
                .environment(\.studioLayout,metrics)
                .frame(width:metrics.size.width,height:metrics.size.height)
                .scaleEffect(metrics.scale,anchor:.topLeading)
                .frame(width:proxy.size.width,height:proxy.size.height,alignment:.topLeading)
        }.background(graphite)
    }
}
extension Issue {
    // Only let the user's queued redraws run alongside an unchanged,
    // unrelated receipt. Never retire that receipt or change power guards.
    func canYield(_ book:Drama,receipts:[Project]?)->Bool {
        guard deferredBatch==book.id,let receipts else{return false}
        if receipts.isEmpty {return true}
        guard let priorReceipts,Set(receipts.map(\.receiptKey))==priorReceipts else{return false}
        let local=Set(book.parts.flatMap(\.shots).flatMap{$0.relatedJobs+($0.repairAudit ?? []).map(\.job)}
                      + book.art.compactMap(\.pendingImage))
        return receipts.allSatisfy{$0.flowProject != book.id && !local.contains($0.id) && $0.guideRecipe==nil}
    }
}
private struct SingleCaptureButton:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let e:Int,i:Int
    @State private var pending:SingleCapture?
    var body:some View {
        let r=d.book.parts[e].shots[i]
        let verb=r.takes.isEmpty ? "拍摄":"重拍"
        let name="第 \(e+1) "+(d.book.long ? "章":"集")+" · 第 \(i+1) 镜"
        Button {
            let request=SingleCapture(d.book,e,i)
            do {_=try request.rows(d.book);pending=request}
            catch {s.error=error.localizedDescription}
        }label:{Label("只"+verb+"第 \(i+1) 镜",systemImage:"video.badge.plus")}
        .buttonStyle(.borderedProminent).tint(iris).disabled(s.busy || d.automated)
        .alert("确认"+verb+name+"？",isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}}),presenting:pending){ request in
            Button("取消",role:.cancel){}
            Button("确认只拍这一镜"){
                guard !s.busy,!d.automated else{return}
                let limit=d.singleRepairLimit
                s.perform(stage:"分镜与拍摄",production:true){
                    guard d.episode==request.e,d.focus==request.i else{throw Issue("已切换镜头，请重新确认。")}
                    do {try await d.shootOne(s,request,limit:limit)}
                    catch let held as HeldCapture {
                        let line=d.productionLine
                        guard !line.pending.isEmpty,await line.deferFailure(held,request,d,s) else{throw held}
                    }
                }
            }
        }message:{ request in
            Text(request.shot.scene+"\n"+String(request.shot.caption.prefix(90))+"\n\n仅拍这一镜，保留历史候选。使用现有资产，预检和视觉质检通过后保留新片，不合成整集。可能启动优云并产生费用。"+d.singleRepairNotice)
        }
    }
}

struct EditDesk:View {
    @Environment(\.studioLayout) private var layout
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let e:Int
    @AppStorage("desk.left") var left=true
    @AppStorage("desk.right") var right=true
    @AppStorage("desk.track") var track=true
    @AppStorage("desk.leftSize") var lw=190.0
    @AppStorage("desk.rightSize") var rw=440.0
    @State private var anchor:Double?
    @State private var promptList=false
    @State private var previewTake:UUID?
    var part:Chapter {d.book.parts[e]}
    func handle(_ width:Binding<Double>,_ factor:Double,_ minW:Double,_ maxW:Double)->some View {
        RoundedRectangle(cornerRadius:3).fill(iris.opacity(0.35)).frame(width:4).padding(.horizontal,4)
            .contentShape(Rectangle()).help("拖动调整栏宽")
            .gesture(DragGesture(coordinateSpace:.global).onChanged{v in
                if anchor==nil {anchor=width.wrappedValue}
                width.wrappedValue=min(maxW,max(minW,(anchor ?? minW)+Double(v.translation.width/layout.scale)*factor))
            }.onEnded{_ in anchor=nil})
    }
    var body:some View {
        VStack(spacing:10){
            HStack{
                Button(promptList ? "返回逐镜视图":"全部镜头提示词 · \(part.shots.count) 镜"){promptList.toggle()}.tint(iris)
                Button(left ? "收起镜头":"展开镜头"){left.toggle()}
                Button(track ? "隐藏时间线":"显示时间线"){track.toggle()}
                Spacer()
                if d.step==2,part.shots.indices.contains(d.focus){
                    let i=d.focus
                    if d.queueing(s) || d.productionLine.contains(part.shots[i].id) {
                        InlineOrder(d:d,s:s,line:d.productionLine,orders:[ProductionOrder(d.book,.video(SingleCapture(d.book,e,i)))],label:"排队"+(part.shots[i].takes.isEmpty ? "拍摄":"重拍")+"第 \(i+1) 镜").id(part.shots[i].id)
                    }else{SingleCaptureButton(d:d,s:s,e:e,i:i).id(part.shots[i].id)}
                }
                Button("恢复布局"){left=true;right=true;track=true;lw=190;rw=440}
                Button(right ? "收起参数":"展开参数"){right.toggle()}
            }
            if promptList {
                EpisodePrompts(d:d,e:e,open:$promptList,readOnly:d.queueing(s)).frame(height:layout.deskHeight)
            }else{
            GeometryReader{geo in
                let lmax=max(160,min(320,geo.size.width*0.23))
                let rmax=max(380,min(760,geo.size.width*0.49))
                let leftWidth=min(max(150,lw),lmax)
                let rightWidth=min(max(380,rw),rmax)
                let middle=max(1,geo.size.width-(left ? leftWidth+12:0)-(right ? rightWidth+12:0))
                HStack(alignment:.top,spacing:0){
                    if left {
                        ScrollViewReader{proxy in
                        ScrollView {
                            LazyVStack(alignment:.leading,spacing:6){
                                ForEach(part.shots.indices,id:\.self){i in
                                    let r=part.shots[i]
                                    Button {d.focus=i} label:{
                                        VStack(alignment:.leading,spacing:6){
                                            Text("镜头 \(i+1) · "+(r.included ? (d.book.joinChanged(e,i) ? "接镜待检":r.stage(d.book.fresh(e,i))):"移出")).font(.caption.bold())
                                            if !r.scene.isEmpty {Text(r.scene).lineLimit(2).help(r.scene)}
                                            Text(r.framePrompt.clean.isEmpty ? "待填提示词":r.framePrompt)
                                                .font(.caption).lineLimit(3).opacity(0.85).help(r.prompt)
                                        }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                                        .foregroundStyle(d.focus==i ? graphite:ink)
                                        .background(d.focus==i ? iris:soft,in:RoundedRectangle(cornerRadius:10))
                                    }.buttonStyle(.plain).id(i)
                                }
                            }
                        }.frame(width:leftWidth,height:geo.size.height).clipped()
                         .onChange(of:d.focus,initial:true){_,index in proxy.scrollTo(index,anchor:.center)}
                        }
                        handle($lw,1,150,lmax)
                    }
                    if part.shots.indices.contains(d.focus) {
                        let i=d.focus,r=part.shots[i]
                        VStack(alignment:.leading,spacing:10){
                            Text("镜头 \(i+1)   /   "+r.scene).font(.headline).lineLimit(2).help(r.scene)
                            GeometryReader { canvas in
                            Group {
                            if let t=(d.queueing(s) ? r.takes.first(where:{$0.id==previewTake}):nil) ?? r.media {
                                DeskPreview(r:r,i:i,url:t.url,width:d.book.width).id(t.id)
                            }else if let url=r.firstFrame ?? d.book.pictures(r).first?.image {
                                AssetThumbnail(file:ExhibitAsset(url:url,label:"参考图"),pixels:1920)
                            }else{ContentUnavailableView("等待生成",systemImage:"film",description:Text(String(r.prompt.prefix(100))))}
                            }.frame(width:canvas.size.width,height:canvas.size.height).clipped()
                            }
                            if !r.takes.isEmpty {
                            ScrollView(.horizontal){
                                HStack{
                                    ForEach(r.takes.indices,id:\.self){j in
                                        let take=r.takes[j]
                                        if d.queueing(s) {
                                            Button((take.id==(previewTake ?? r.choice) ? "▶ ":"")+"预览版本 \(j+1)"){previewTake=take.id}
                                                .help("只切换预览，保留当前选片")
                                        }else{
                                            Button((take.id==r.choice ? "✓ ":"")+"版本 \(j+1)"){d.book.parts[e].shots[i].chooseTake(take.id)}
                                                .disabled(r.job != nil).help(take.styleUsed ?? "历史版本")
                                        }
                                    }
                                }
                            }
                            .frame(height:34)
                            }
                            LookButton(d:d,s:s,e:e,i:i,scope:.shot).id(r.id).disabled(s.busy || d.automated)
                        }.padding(10).frame(width:middle,height:geo.size.height,alignment:.top).clipped().background(graphite,in:RoundedRectangle(cornerRadius:12))
                        if right {
                            handle($rw,-1,380,rmax)
                            ScrollView(.vertical){
                                ReelPanel(d:d,s:s,r:$d.book.parts[e].shots[i],e:e,i:i).id(r.id).frame(width:rightWidth-30,alignment:.leading).padding(6)
                            }.frame(width:rightWidth,height:geo.size.height).clipped()
                        }
                    }
                }.frame(width:geo.size.width,height:geo.size.height,alignment:.topLeading).clipped()
            }.frame(height:layout.deskHeight).clipped()
            .onChange(of:d.focus){_,_ in previewTake=nil}
            .onChange(of:d.queueing(s)){_,_ in previewTake=nil}
            }
            if track {TrackStrip(director:d,chapter:part).fixedSize(horizontal:false,vertical:true).clipped().background(surface)}
        }
    }
}

let graphite=Color(red:16/255,green:17/255,blue:21/255)
let surface=Color(red:32/255,green:33/255,blue:39/255)
enum StudioPage:Int,CaseIterable,Identifiable {
    case home=6,tools=0,tasks=1,gallery=4,publishing=3,settings=2,evolution=7
    var id:Int {rawValue}
    var label:String {["AI 工具","任务中心","系统设置","发布中心","作品库","影视创作","项目首页","拍摄经验库"][id]}
    var symbol:String {["sparkles","list.bullet.rectangle","gearshape","paperplane","photo.stack","film","square.grid.2x2","brain.head.profile"][id]}
}
enum ShelfMode:String,CaseIterable {
    case quick="快速成片",long="长视频",series="连续短剧",science="科普创作"
    init(_ book:Drama){self=book.science != nil ? .science:book.quick==true ? .quick:book.long ? .long:.series}
    var tint:Color {switch self {case .science:return Color(red:0.39,green:0.87,blue:0.75);case .quick:return iris;case .long:return aqua;case .series:return Color(red:1,green:0.72,blue:0.52)}}
    var hint:String {switch self {case .science:return "角色动画剧与原理图解";case .quick:return "从一句创意开始";case .long:return "分章编排，独立导出";case .series:return "跨集复用角色与音色"}}
    var icon:String {switch self {case .science:return "atom";case .quick:return "bolt.fill";case .long:return "film.stack";case .series:return "rectangle.stack.fill"}}
    static func prioritized(_ items:[Drama])->[Drama] {
        var active=[Drama](),drafts=[Drama]()
        for book in items {
            if !book.art.isEmpty || !book.exports.isEmpty || book.inFlight ||
                book.parts.contains(where:{!$0.shots.isEmpty || !$0.script.clean.isEmpty || $0.music != nil}) {
                active.append(book)
            } else {drafts.append(book)}
        }
        return active+drafts
    }
    static func results(_ items:[Drama],_ mode:ShelfMode?,_ query:String)->[Drama]{
        let key=query.clean
        return items.filter{book in
            guard mode==nil || ShelfMode(book)==mode else{return false}
            return key.isEmpty || book.title.localizedCaseInsensitiveContains(key) ||
                book.id.uuidString.lowercased().hasPrefix(key.lowercased()) ||
                book.parts.contains{$0.name.localizedCaseInsensitiveContains(key)}
        }
    }
}

// A small landscape drawn in a fixed coordinate space, with the text kept outside the artwork.
private struct ShelfScene:View {
    let mode:ShelfMode
    var body:some View {
        Canvas { ctx,size in
            let k=size.height/140
            ctx.translateBy(x:size.width-198*k,y:0)
            ctx.scaleBy(x:k,y:k)
            let c=mode.tint
            func disc(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:Color){
                ctx.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(color))
            }
            let sun:CGFloat=mode == .series ? 126:112
            for r in [80,62,46] {disc(sun,70,CGFloat(r),c.opacity(0.09))}
            disc(sun,70,32,c)
            for i in 0..<19 {disc(CGFloat((i*47)%185),CGFloat((i*i*7)%68),i%4==0 ? 1.2:0.6,.white.opacity(0.64))}
            if mode == .quick {
                for i in 0..<5 {
                    let x=CGFloat(i*42-28),y=CGFloat(95-i*10)
                    var line=Path()
                    line.move(to:CGPoint(x:x,y:y))
                    line.addLine(to:CGPoint(x:x+94,y:y-54))
                    ctx.stroke(line,with:.color(.white.opacity(0.55)),lineWidth:1)
                    disc(x,y,1.9,.white)
                }
            }
            if mode == .series {
                for i in 0..<17 {
                    let x=CGFloat(i*13),y=CGFloat(54+(i*31)%56)
                    ctx.fill(Path(CGRect(x:x,y:y,width:12,height:110)),with:.color(graphite.opacity(0.68)))
                    for j in 0..<4 {disc(x+4,y+6+CGFloat(j*6),1,c.opacity(0.8))}
                }
            }
            for layer in 0..<3 {
                var path=Path()
                path.move(to:CGPoint(x:-10,y:144))
                for i in 0...11 {
                    let h=CGFloat((i*37+layer*17)%47)
                    let y=CGFloat(109+layer*12)-h*(mode == .long ? 1:0.48)
                    path.addLine(to:CGPoint(x:CGFloat(i*20-10),y:y))
                }
                path.addLine(to:CGPoint(x:210,y:144))
                ctx.fill(path,with:.color(graphite.opacity(0.43+Double(layer)*0.2)))
            }
        }.accessibilityHidden(true)
    }
}
private struct ShelfStart:View {
    let mode:ShelfMode
    @State private var hover=false
    @Environment(\.studioLayout) private var layout
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            Image(systemName:mode.icon).font(.title2).foregroundStyle(mode.tint)
            Spacer()
            HStack(spacing:8){
                Text(mode.rawValue).font(.system(size:19,weight:.bold))
                Image(systemName:"plus.circle.fill").foregroundStyle(mode.tint)
            }
            Text(mode.hint).font(.callout).foregroundStyle(ink.opacity(0.8))
        }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
            .frame(height:min(168,max(122,layout.size.height*0.17)))
            .background{
                ZStack{
                    mode.tint.opacity(0.25)
                    ShelfScene(mode:mode)
                    LinearGradient(colors:[surface,surface.opacity(0.94),surface.opacity(0)],startPoint:.leading,endPoint:UnitPoint(x:0.80,y:0.5))
                }
            }.clipShape(RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).stroke(mode.tint.opacity(hover ? 0.92:0.26)))
            .contentShape(Rectangle()).onHover{hover=$0}
    }
}
struct ProjectShelf:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @State private var query=""
    @State private var withExperience=Drama.defaultExperience
    @State private var filter:ShelfMode?
    @AppStorage("studio.home.contentFirst") private var contentFirst=true
    func enter(_ op:()throws->Void){do{try op();s.tab=5}catch{s.error=error.localizedDescription}}
    private func tab(_ mode:ShelfMode?)->some View {
        let selected=mode==filter
        return Button{filter=mode}label:{
            Text(mode?.rawValue ?? "全部").font(.system(size:13,weight:.medium))
                .padding(.horizontal,12).padding(.vertical,7)
                .foregroundStyle(selected ? graphite:ink.opacity(0.8))
                .background(selected ? iris:surface,in:Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }
    var body:some View {
        let matches=ShelfMode.results(d.library,filter,query)
        let books=contentFirst ? ShelfMode.prioritized(matches):matches
        VStack(alignment:.leading,spacing:15){
            HStack(spacing:12){
                Toggle("拍摄经验库",isOn:$withExperience).toggleStyle(.switch).tint(iris)
                Text(withExperience ? "新项目默认开启 · 固定当前经验版本，遵循全局观察设置":"仅下一个新项目关闭 · 保留基础质检与修复")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
            }.disabled(s.busy || d.automated)
            HStack(spacing:14){
                ForEach(ShelfMode.allCases,id:\.self){mode in
                    Button{enter{try d.newFilm(mode.rawValue,width:s.width,experience:withExperience);withExperience=Drama.defaultExperience}}label:{
                        ShelfStart(mode:mode)
                    }.buttonStyle(.plain).accessibilityLabel("新建"+mode.rawValue)
                }
            }.disabled(s.busy)
            HStack(spacing:8){
                Text("我的项目").font(.title2.bold())
                Text("\(books.count)").monospacedDigit().foregroundStyle(.secondary).padding(.trailing,10)
                tab(nil)
                ForEach(ShelfMode.allCases,id:\.self){mode in tab(mode)}
                Spacer()
                Picker("项目排序",selection:$contentFirst){
                    Text("有内容优先").tag(true)
                    Text("最近保存").tag(false)
                }.labelsHidden().frame(width:116)
                HStack{
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索项目、章节、集名或编号",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button{query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).accessibilityLabel("清空搜索")
                    }
                }.padding(9).frame(minWidth:110,maxWidth:220).background(surface,in:RoundedRectangle(cornerRadius:10))
            }.padding(.top,8)
            if !d.failure.isEmpty {Text(d.failure).foregroundStyle(.orange)}
            if books.isEmpty {
                VStack(spacing:14){
                    Image(systemName:d.library.isEmpty ? "film.stack":"magnifyingglass").font(.largeTitle).foregroundStyle(iris)
                    Text(d.library.isEmpty ? "选择上方的创作模式，开始第一个项目":"没有符合条件的项目").font(.headline)
                    if d.library.isEmpty {Text("项目会自动保存在这台 Mac 上").foregroundStyle(.secondary)}
                    else {Button("查看全部项目"){filter=nil;query=""}}
                }.padding(36).frame(maxWidth:.infinity).background(surface,in:RoundedRectangle(cornerRadius:16))
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:408),spacing:14)],spacing:14){
                ForEach(books){item in
                    ProjectTile(book:item,current:item.id==d.book.id,busy:s.busy,
                        resume:{enter{try d.resumeProject(item)}},resources:{d.resources=ResourceLink(item)})
                }
            }
        }
    }
}
private struct ProjectTile:View {
    let book:Drama
    let current:Bool
    let busy:Bool
    let resume:()->Void
    let resources:()->Void
    @State private var hover=false
    var body:some View {
        let mode=ShelfMode(book)
        let reels=book.parts.flatMap(\.shots).filter(\.included)
        let files=reels.compactMap(\.media).filter{!FileManager.default.fileExists(atPath:$0.url.path)}
        let ready=reels.filter{$0.media != nil && $0.job==nil}.count
        let cover=(Array(book.exports.reversed())+reels.compactMap{$0.media?.url}+book.art.compactMap(\.image)).first{FileManager.default.fileExists(atPath:$0.path)}
        let code=String(book.id.uuidString.prefix(5))
        let stage=book.inFlight ? "待核对任务":!files.isEmpty ? "缺少 \(files.count) 个片段":!reels.isEmpty ? "已选片 \(ready)/\(reels.count) 镜":!book.art.isEmpty ? "已建资产":book.parts.contains{!$0.script.clean.isEmpty} ? "已有剧本":"待写剧本"
        return HStack(spacing:10){
            Button(action:resume){
                HStack(spacing:14){
                    ZStack{
                        if let url=cover {GalleryImage(file:ExhibitAsset(url:url,label:book.title),pixels:280)}
                        else {
                            mode.tint.opacity(0.09)
                            Image(systemName:mode.icon).font(.title).foregroundStyle(mode.tint)
                        }
                    }.frame(width:92,height:72).clipShape(RoundedRectangle(cornerRadius:10))
                    VStack(alignment:.leading,spacing:6){
                        Text(book.title.clean.isEmpty ? "未命名项目":book.title).font(.system(size:15,weight:.semibold)).lineLimit(1).help(book.title)
                        HStack(spacing:7){
                            Text(mode.rawValue).foregroundStyle(mode.tint)
                            if mode != .quick {Text("\(book.parts.count) "+(book.long ? "章":"集"))}
                            Text("·  "+code).monospacedDigit()
                        }.foregroundStyle(.secondary).font(.caption)
                        Text(stage).font(.callout).foregroundStyle(book.inFlight || !files.isEmpty ? Color.orange:ink.opacity(0.72))
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(busy && !current)
            VStack(spacing:12){
                Button(action:resume){Text(current ? "继续创作":"打开项目").foregroundStyle(iris)}
                    .disabled(busy && !current)
                Button("项目资源",action:resources).foregroundStyle(.secondary)
            }.buttonStyle(.plain).fixedSize()
        }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(iris.opacity(hover ? 0.65:current ? 0.38:0.06)).allowsHitTesting(false))
            .onHover{hover=$0}
    }
}

struct ConsoleBar:View {
    @ObservedObject var s:Studio
    @ObservedObject var feed:FilmFeed
    @State var expanded=false; @State var start=false; @State var stop=false
    @Environment(\.studioLayout) private var layout
    var powerTitle:String {
        if let note=s.repairPowerNote {return "优云 · "+note}
        if s.managed {
            let now=Date(timeIntervalSince1970:feed.now)
            if s.cloudInfo.hasPrefix("已关机"),!s.ready,!s.busy,
               let changed=s.cloudChanged,changed >= (s.guardNotice?.stamp ?? .distantPast),
               now.timeIntervalSince(changed)<90 {return "优云 · 已关机"}
            if let info=s.guardNotice,info.id==s.boundID {
                if !s.autoStop && info.phase != .stopped {return "优云 · 自动关机已关"}
                if info.phase == .stopped && (s.busy || s.ready) && (s.cloudChanged ?? .distantPast)>info.stamp {return "优云 · 核对中"}
                let label=info.title(at:now)
                if s.busy && info.phase == .countdown {return "优云 · 已接管"}
                if s.ready && label=="已接管" {return "优云已连接 · 已接管"}
                return "优云 · "+label
            }
            if GuardStore.installed {return "优云 · 监控待核实"}
            if let local=s.countdown(at:now){return "优云 · "+local.title(at:now)}
        }
        if s.ready {return "优云已连接"}
        guard s.managed else {return "优云未连接"}
        let state=s.cloudInfo.components(separatedBy:" · ").first ?? s.cloudInfo
        let manual=s.cloudInfo.contains("未接管") || s.cloudInfo.contains("外部开机")
        return "优云 · "+state+(manual ? " · 未接管":"")
    }
    @State private var extensionError=""
    private func extendButton(_ info:GuardNotice)->some View {
        Button("延长 10 分钟"){
            do {try s.extendIdle(info)}
            catch {extensionError=error.localizedDescription}
        }.tint(iris).buttonStyle(.bordered).fixedSize()
        .help("每次增加 10 分钟，可连续点击。仅本轮有效，延长期间仍按优云费率计费。")
    }
    var phase:String {
        if let job=s.active,let gauge=ShotGauge(job,sample:s.sampling){return "本镜 "+gauge.label+" · "+s.status}
        if let job=s.active{return "\(job.cursor)/\(job.shots.count) · "+s.status}
        if let f=feed.item,f.alive{return f.stale(feed.now) ? "后台状态待核实":"\(f.videos)/\(f.total) · "+f.phase}
        return s.status
    }
    var body:some View{
        HStack(spacing:12){
            Button{expanded.toggle()}label:{
                Label(powerTitle,systemImage:"chevron.down.circle").lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth:225)
            }.foregroundStyle(powerTitle.contains("待") || powerTitle.contains("未接管") ? Color.orange:s.ready ? aqua:iris)
            .buttonStyle(.plain).fixedSize().help(s.repairPowerNote ?? s.guardNotice?.detail ?? s.cloudInfo)
            .popover(isPresented:$expanded){
                ScrollView{
                    VStack(alignment:.leading,spacing:14){
                        if s.managed {CostStrip(s:s,now:feed.now,detail:true)}
                        if !s.receiptNote.isEmpty {Text(s.receiptNote).foregroundStyle(.orange)}
                        ResourceBar(s:s)
                        if let timer=s.countdown(at:Date()),let due=timer.due {
                            HStack {
                                extendButton(timer)
                                Text("本轮已延长 \(timer.extended ?? 0) 分钟 · 预计 "+due.formatted(date:.abbreviated,time:.standard)+" 关机").foregroundStyle(aqua)
                            }
                            Text("仅本轮有效，开始新任务后重新计时。延长期间优云正常计费。").font(.caption)
                        }
                        Text(phase)
                        if let p=s.active {Text(p.workflowLine)}
                        if let note=s.repairPowerNote {
                            Label(note,systemImage:"pause.circle").foregroundStyle(iris)
                        }else if let info=s.guardNotice {
                            Label(info.phase == .countdown ? info.title(at:Date()):info.fresh(Date()) ? info.detail:"后台监控未更新，请核对优云状态",systemImage:"clock.badge.checkmark")
                                .foregroundStyle(info.fresh(Date()) ? iris:Color.orange)
                        }else{
                            Text(s.idleNote.isEmpty ? "空闲关机设定 · \(s.idleMinutes) 分钟":s.idleNote)
                        }
                        if let stamp=s.cloudChanged {
                            Text("电源信息更新于 "+stamp.formatted(date:.abbreviated,time:.standard)+" · "+s.cloudInfo)
                        }
                        Text(s.cloudInfo.contains("/小时") ? "费率来自优云实例查询，实际扣费以账单为准":"暂未取得实时费率，请查阅优云账单").foregroundStyle(.secondary)
                        Link("查看优云控制台",destination:console)
                        PowerPanel(s:s,film:feed.item,now:feed.now).disabled(s.busy)
                    }.padding(18)
                }.frame(width:720,height:490).background(graphite)
            }
            .alert("未能延长关机时间",isPresented:Binding(get:{!extensionError.isEmpty},set:{if !$0{extensionError=""}})){Button("知道了"){extensionError=""}}message:{Text(extensionError)}
            if let timer=s.countdown(at:Date()),let due=timer.due {
                extendButton(timer)
                if (timer.extended ?? 0)>0 {
                    Text("预计 "+due.formatted(date:.omitted,time:.shortened)+" 关机").foregroundStyle(aqua).fixedSize()
                }
            }
            if s.managed {
                Button("开机"){start=true}.tint(.green).buttonStyle(.borderedProminent).disabled(s.ready || s.busy)
                Button("关机"){stop=true}.tint(.red).buttonStyle(.borderedProminent).disabled(s.busy || feed.item?.alive==true)
            }
            if s.managed {
                Button {expanded=true} label:{
                    CostStrip(s:s,now:feed.now,detail:false)
                        .frame(maxWidth:layout.size.width<1260 ? 202:nil,alignment:.leading)
                }.buttonStyle(.plain).layoutPriority(1)
            }
            NetworkMeter(s:s).layoutPriority(1)
            Spacer(minLength:2)
            if s.busy {ProgressView().controlSize(.small)}
            Text(phase).font(.callout).lineLimit(1).help(phase)
            if s.tab != 1 {Button("任务中心"){s.tab=1}.fixedSize().keyboardShortcut("j",modifiers:[.command,.shift])}
        }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:12))
        .alert("开机并连接优云？",isPresented:$start){
            Button("取消",role:.cancel){}
            Button("开始计费并连接"){s.perform{try await s.startForEditing()}}
        }
        .alert("确认关闭优云实例？",isPresented:$stop){
            Button("取消",role:.cancel){}
            Button("关机",role:.destructive){s.perform{try await s.stopCloud()}}
        }
    }
}
struct VariantPicker:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @Binding var item:ArtItem
    let book:Drama
    var styles:[String] {Array(Set(book.parts.flatMap(\.shots).filter{$0.refs.contains(item.id)}.map{book.look($0)}+[book.style])).sorted()}
    var body:some View{
        DisclosureGroup("各风格参考图 · \(item.variants?.count ?? 0)") {
            ForEach(styles,id:\.self){key in
                HStack{
                    Text(Looks.presets.first{$0.1==key}?.0 ?? (key.isEmpty ? "默认":key)).lineLimit(2).help(key)
                    Spacer()
                    if let file=item.variants?[key] {
                        AssetThumbnail(file:ExhibitAsset(url:file,label:item.name+" · 风格参考图"),pixels:200).frame(width:72,height:44)
                        Button("恢复通用图"){item.variants?[key]=nil}
                    }
                    Button("绑定风格图…"){
                        let panel=NSOpenPanel();panel.allowedContentTypes=[.png,.jpeg]
                        if panel.runModal() == .OK,let url=panel.url {
                            let id=item.id
                            s.perform(stage:"风格图质检"){
                                d.stop=false
                                try await d.bindChecked(s,id:id,url:url,variant:key)
                            }
                        }
                    }
                }.disabled(item.locked)
            }
        }
    }
}


struct DeskPreview:View {
    let r:Reel
    let i:Int
    let url:URL
    let width:Int
    @State private var compare=false
    @State private var player=false
    var body:some View {
        Group {
        if player {
            LocationPlayer(url:url,cut:ShotCut(index:i,start:r.start,end:r.end),
                           guarded:r.media.map{$0.url==url && r.guardLocationSound($0)} ?? false,allowAudience:r.scriptedAudience)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .overlay(alignment:.topTrailing){Button("返回缩略图"){player=false}.padding(8)}
        }else{
            Button{player=true}label:{
                ZStack{
                    GalleryImage(file:ExhibitAsset(url:url,label:"当前选片"),pixels:960)
                    Label("播放生成原片 · 未合成配音",systemImage:"play.fill").font(.callout.bold()).padding(10).background(.black.opacity(0.72),in:Capsule())
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }.buttonStyle(.plain)
        }
        }.overlay(alignment:.topLeading){
            Button(r.moves.isEmpty ? "取景对比":"检查取景 · "+String(r.moves.count)+" 个关键帧"){compare=true}
                .buttonStyle(.borderedProminent).tint(r.moves.isEmpty ? Color.black.opacity(0.7):iris)
                .foregroundStyle(r.moves.isEmpty ? Color.white:graphite).padding(6)
        }.sheet(isPresented:$compare){FramingReview(r:r,url:url,width:width)}
    }
}

struct LookCard:View {
    let name:String,code:Int
    let image:URL?
    private var symbol:String {
        switch name {
        case "电影写实":return "movieclapper.fill"
        case "复古胶片":return "film"
        case "水彩插画":return "paintpalette.fill"
        case "国风水墨":return "mountain.2.fill"
        case "日系动画":return "cloud.sun.fill"
        case "三维动画":return "cube.transparent.fill"
        case "赛博朋克":return "bolt.horizontal.fill"
        default:return "building.2.fill"
        }
    }
    var body:some View {
        let tint=Color(red:Double(code>>16)/255,green:Double(code>>8&255)/255,blue:Double(code&255)/255)
        ZStack(alignment:.bottomLeading){
            if let image {
                GalleryImage(file:ExhibitAsset(url:image,label:name),pixels:240)
                    .saturation(name=="国风水墨" ? 0.1:name=="赛博朋克" ? 1.55:0.9)
                    .overlay(tint.opacity(0.34).blendMode(.color))
            }else{
                LinearGradient(colors:[tint,tint.opacity(0.24)],startPoint:.topLeading,endPoint:.bottomTrailing)
                HStack{
                    Spacer()
                    Image(systemName:symbol).font(.system(size:42)).foregroundStyle(.white.opacity(0.43))
                }.padding(.trailing,26).padding(.bottom,28)
            }
            LinearGradient(colors:[.clear,.black.opacity(0.86)],startPoint:.center,endPoint:.bottom)
            Text(name).bold().foregroundStyle(.white).padding(9)
        }.frame(height:94).clipped().clipShape(RoundedRectangle(cornerRadius:10))
    }
}


struct DeskPosition:Codable,Equatable {
    let project:UUID,chapter:UUID,shot:UUID?,stage:Int
    static func key(_ id:UUID)->String {"studio.position."+id.uuidString}
    func store(_ prefs:UserDefaults = .standard){
        if let value=try? JSONEncoder().encode(self){prefs.set(value,forKey:Self.key(project))}
    }
}
extension Director {
    var position:DeskPosition? {
        guard book.parts.indices.contains(episode) else{return nil}
        let part=book.parts[episode]
        return DeskPosition(project:book.id,chapter:part.id,shot:part.shots.indices.contains(focus) ? part.shots[focus].id:nil,stage:step)
    }
    func restorePosition(_ prefs:UserDefaults = .standard) {
        guard let data=prefs.data(forKey:DeskPosition.key(book.id)),
              let pos=try? JSONDecoder().decode(DeskPosition.self,from:data),
              pos.project==book.id,(0...3).contains(pos.stage),
              let n=book.parts.firstIndex(where:{$0.id==pos.chapter}) else{return}
        episode=n;step=pos.stage
        focus=book.parts[n].shots.firstIndex(where:{$0.id==pos.shot}) ?? 0
    }
    func resumeProject(_ item:Drama)throws {
        guard book.id != item.id else{
            if !automated {resetShootingRange()}
            return
        }
        try open(item)
        restorePosition()
    }
}

private struct CostStrip:View {
    @ObservedObject var s:Studio
    let now:Double,detail:Bool
    func money(_ value:Double?)->String {value.map{String(format:"¥%.2f",$0)} ?? "—"}
    var body:some View {
        let meter=s.costs
        let valid=meter.id==s.boundID && meter.day==CloudCosts.midnight(now)
        let amount=meter.amounts(now)
        let observed=valid && (!meter.runs.isEmpty || meter.bill?.day==meter.day)
        let current="本次 "+money(valid ? amount.session:nil)
        let day="今日 "+money(observed ? amount.today:nil)
        let idle="空转 "+money(valid && !meter.runs.isEmpty ? amount.idle:nil)
        let all="估算 · "+current+"  "+day+"  "+idle
        let wallet=s.balance
        let outdated=wallet.stale(now)
        let warning=outdated || wallet.failure != nil || (wallet.value?.amount ?? 1)<=0
        let label=Text(wallet.title(now)).font(.callout.monospacedDigit().weight(.semibold))
            .foregroundStyle(warning ? Color.orange:aqua).fixedSize()
        let estimate=Text(all).font(.callout.monospacedDigit()).foregroundStyle(iris).fixedSize()
        VStack(alignment:.leading,spacing:5){
            if !detail {
                ViewThatFits(in:.horizontal){
                    HStack(spacing:12){label;estimate}.fixedSize()
                    VStack(alignment:.leading,spacing:2){label;estimate}.fixedSize()
                    VStack(alignment:.leading,spacing:2){
                        label
                        Text("估算 · "+current+"  "+day).foregroundStyle(iris).monospacedDigit()
                    }.fixedSize()
                    label
                }.help("优云"+wallet.title(now)+" · "+all+"\n点击查看更新时间和刷新余额")
            }else{
                HStack(spacing:10){
                    label
                    if let stamp=wallet.stamp {
                        Text("更新于 "+stamp.formatted(date:.abbreviated,time:.standard))
                    }
                    Spacer()
                    Button {Task {await s.refreshBalance()}} label:{
                        Label(wallet.refreshing ? "查询中":"刷新余额",systemImage:"arrow.clockwise")
                    }.disabled(wallet.refreshing).accessibilityLabel("刷新优云余额")
                    Link("财务中心",destination:URL(string:"https://console.compshare.cn/uaccount/costcenter")!)
                }
                if let reason=wallet.failure {
                    Text(reason).foregroundStyle(.orange)
                }else if outdated {
                    Text("余额尚未更新，显示上次查询结果。").foregroundStyle(.orange)
                }
                Text("余额由优云返回，可能尚未扣除未出账费用。下方估算仅针对本实例。")
                Divider().padding(.vertical,3)
                estimate
                Text(valid && now-meter.stamp<=90 ? meter.source:"等待优云状态更新")
                if valid,s.lease==nil,meter.running != nil,s.guardNotice?.phase != .stopped,
                   s.guardNotice?.phase != .owned,s.guardNotice?.phase != .countdown {
                    Text("本次开机未由智驾接管，请自行确认关机。").foregroundStyle(.orange)
                }
                if valid,let paid=meter.bill,paid.day==meter.day {
                    Text("已核对订单至 "+Date(timeIntervalSince1970:paid.through).formatted(date:.omitted,time:.shortened)+" · "+money(paid.amount)+"，之后按开机时长估算。")
                }
                Text("今日按北京时间，仅含已核对订单与已观测开机时段。空转是其中本机连续观察到队列空闲、GPU 为 0 且无本地任务的估算费用，不额外加收。断网或退出时可能漏记，以优云账单为准。")
                Link("查看优云订单",destination:URL(string:"https://console.compshare.cn/uaccount/order_list")!)
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

// Every command owns the original user selection. Never read the focused
// episode, current sheet or the next visible issue when its turn arrives.
enum ProductionWork {
    case redraw(FrameDecision,Int,Int,RedrawInput)
    case accept(ImageDecision,Bool)
    case guides(SingleCapture,String)
    case reference([GuideRecipe],[String])
    case views(ArtItem,PortraitView?,String,UUID?)
    case audit(AssetAuditPlan,Bool)
    case review(ArtItem)
    case inspect(SingleCapture)
    case repair(Set<UUID>,Set<UUID>)
    var title:String {
        switch self {
        case .redraw(let row,let e,let i,_):return "第 \(e+1) 集第 \(i+1) 镜 · 重绘 "+row.label
        case .accept(let choice,let resume):return choice.action+" · "+choice.title+(resume ? " · 复核本镜":"")
        case .guides(let v,_):return "第 \(v.e+1) 集第 \(v.i+1) 镜 · 仅复核引导帧"
        case .reference(let recipes,_):return (recipes.first?.title ?? "候选参考图")+" · \(recipes.count) 张"
        case .audit(let plan,let repair):return (repair ? "复核并修复":"复核")+" · \(plan.count) 张标准图"
        case .views(let a,let v,_,_):return a.name+" · "+(v?.rawValue ?? "补齐缺失视角")
        case .review(let a):return "复核并锁定 · "+a.name
        case .repair(let ids,_):return "集中修复并续拍 · \(ids.count) 镜"
        case .inspect(let v):return "第 \(v.e+1) 集第 \(v.i+1) 镜 · 视频复核"
        }
    }
    var frame:FrameDecision? {
        switch self {
        case .redraw(let r,_,_,_),.accept(.frame(let r,_,_),_):return r
        default:return nil
        }
    }
    var resource:UUID? {
        switch self {
        case .guides(let v,_),.inspect(let v):return v.shot.id
        case .review(let a):return a.id
        case .accept(.asset(let a),_):return a.id
        default:return nil
        }
    }
    func validate(_ b:Drama,jobs:[Project])throws {
        switch self {
        case .redraw(let row,let e,let i,let input):
            try b.checkRedraw(row,e,i,jobs:jobs)
            guard input.base.target==row.shot,try input.base.files.map(PictureReview.hash)==input.hashes else{
                throw Issue("参考图已更新，请重新预览本帧。")
            }
        case .accept(let choice,_):
            var copy=b
            switch choice {
            case .frame(let row,let e,let i):try copy.decideFrame(row,e,i,jobs:jobs)
            case .asset(let a):try copy.decideAsset(a)
            }
        case .guides(let v,let scope):
            guard b.parts.indices.contains(v.e),b.parts[v.e].id==v.chapter,
                  b.parts[v.e].shots.indices.contains(v.i),b.parts[v.e].shots[v.i].id==v.shot.id,
                  b.frameScope(v.e,v.i)==scope,
                  ShotConcern.guideIDs(ShotConcern.collect(b),b).contains(v.shot.id)
            else{throw Issue("引导帧已处理或镜头依赖已变化，请重新核对。")}
        case .reference(let recipes,let hashes):
            guard (1...5).contains(recipes.count),
                  try recipes.flatMap(\.files).map(PictureReview.hash)==hashes else{throw Issue("候选图输入已变更，请重新选择。")}
            for recipe in recipes {
                if let id=recipe.target,let text=recipe.shotText {
                    guard b.parts.contains(where:{$0.shots.contains(where:{$0.id==id && b.boardScene($0)==text && b.look($0)==recipe.style})})
                    else{throw Issue("分镜提示词已更新，请重新选择参考图。")}
                }
                for input in recipe.sources {
                    guard var actor=b.art.first(where:{$0.id==input.id}) else{throw Issue("参考资产已移除。")}
                    if let variant=actor.variants?[recipe.style] {actor.image=variant}
                    guard input.matches(actor) else{throw Issue("参考资产版本已更新，请重新选择。")}
                }
            }
        case .audit(let plan,_):
            guard plan.id==b.id,plan.style==b.style,plan.count>0 else{throw Issue("复核范围已变化。")}
        case .views(let a,let view,let digest,let previous):
            guard let current=b.art.first(where:{$0.id==a.id}),current.canMakeViews,!current.needsStandard,
                  current.pendingImage==nil,let file=current.image,try PictureReview.hash(file)==digest,
                  view.flatMap({b.viewRecord(current,$0)?.id})==previous else{
                throw Issue("角色正面图或该视角已经更新，请重新核对。")
            }
            var expected=a
            // An earlier angle can establish the shared style of this same base.
            if expected.portraitStyle==nil {expected.portraitStyle=current.portraitStyle}
            guard current==expected else{throw Issue("角色设定已变化，请重新选择。")}
        case .review(let a):
            guard !a.locked,a.image != nil,b.art.first(where:{$0.id==a.id})==a else{throw Issue("待复核标准图已更换或锁定。")}
        case .repair(let ids,let assets):
            let current=ShotConcern.collect(b).filter{ids.contains($0.id)}
            guard !current.isEmpty,Set(current.flatMap(\.assets)).isSubset(of:assets) else{
                throw Issue("待处理范围已变化，请重新核对。")
            }
        case .inspect(let v):
            guard v.shot.media != nil else{throw Issue("没有可复核的选片。")}
            _=try v.rows(b,checkDependencies:false)
        }
    }
    @MainActor func perform(_ d:Director,_ s:Studio,order:UUID)async throws->String? {
        switch self {
        case .redraw(let row,let e,let i,let input):
            return try await d.redrawMotionFrame(s,row,e,i,order:order,input:input)
        case .accept(let choice,let resume):
            try d.confirmImage(s,choice,order:order)
            if resume,case .frame(let row,_,_)=choice {
                try await d.reviewGuideBatch(s,project:row.project,ids:[row.shot],order:order)
            }
        case .guides(let v,_):
            try await d.reviewGuideBatch(s,project:v.project,ids:[v.shot.id],order:order)
            if !d.book.parts[v.e].shots[v.i].status.hasPrefix(ShotConcern.guideReady) {return d.message}
        case .reference(let recipes,_):
            try await d.createGuides(s,recipes)
            if d.book.guides?.contains(where:\.pending)==true {throw Issue("候选图回执待核对，队列已暂停。")}
        case .audit(let plan,let repair):
            try await d.auditAssets(s,plan,repair:repair)
            if let r=d.auditReport,!r.issues.isEmpty {return r.summary}
        case .views(let a,let view,_,_):
            let budget=d.viewBudget
            defer {d.viewBudget=budget;s.monitorAfterInterruption()}
            d.viewBudget=view==nil ? 10:2
            try await d.completeViews(s,a.id,only:view)
            if d.book.guides?.contains(where:\.pending)==true {throw Issue("角色视角回执待核对，请先核对原任务。")}
            guard let actor=d.book.art.first(where:{$0.id==a.id}) else{return "角色已移除"}
            let angles=view.map{[$0]} ?? PortraitView.allCases
            if !angles.allSatisfy({angle in
                guard let row=d.book.viewRecord(actor,angle) else{return false}
                return d.book.viewReady(row,actor,angle)
            }) {return d.message}
        case .review(let a):
            let out=try await d.autoRepairAndLock(s,ids:[a.id])
            if let why=out.failed.first {return why}
            d.message="已复核并锁定 · "+a.name
        case .repair(let ids,_):
            d.message=try await d.repairPendingConcerns(s,allowed:ids)
            if ShotConcern.collect(d.book).contains(where:{ids.contains($0.id)}) {return d.message}
        case .inspect(let v):
            let result=try await d.check(s,v.e,v.i)
            if !result.approved {return result.reason}
        }
        return nil
    }
}

struct ProductionOrder:Identifiable {
    enum Target {case image(ArtItem),video(SingleCapture),work(ProductionWork)}
    let id=UUID()
    let project:UUID,style:String,title:String,target:Target
    let width:Int
    let imageFormat:String?
    var repairLimit=0
    var oneVersion=false
    var key:UUID {
        switch target {case .image(let a):return a.id;case .video(let v):return v.shot.id;case .work(let work):return work.resource ?? id}
    }
    func overlaps(_ other:Self)->Bool {
        guard project==other.project else{return false}
        if key==other.key {return true}
        guard case .work(let a)=target,case .work(let b)=other.target else{return false}
        if let l=a.frame,let r=b.frame {return l.shot==r.shot && l.slot==r.slot && l.index==r.index}
        switch (a,b) {
        case (.views(let x,let u,_,_),.views(let y,let v,_,_)):
            return x.id==y.id && (u==nil || v==nil || u==v)
        case (.audit,.audit),(.repair,.repair):return true
        case (.reference(let x,let u),.reference(let y,let v)):return x==y && u==v
        default:return false
        }
    }
    init(_ b:Drama,_ target:Target){
        self.target=target;project=b.id;style=b.style;width=b.width
        switch target {
        case .work(let work):imageFormat=nil;title=work.title
        case .image(let a):imageFormat=b.quality(for:a.kind).format(a.kind).label;title=a.kind+" · "+a.name+(a.image==nil ? " · 新建":" · 重绘")
        case .video(let v):imageFormat=nil;title="第 \(v.e+1) "+(b.long ? "章":"集")+" · 第 \(v.i+1) 镜"+(v.resume != nil ? " · 续检首帧":v.shot.takes.isEmpty ? " · 拍摄":" · 重拍")
        }
    }
    func validate(_ b:Drama,waiting:Bool=false,jobs:[Project]=[])throws {
        guard b.id==project,b.style==style,b.width==width else{throw Issue("项目、画风或画质已改变，请重新排队")}
        switch target {
        case .work(let work):try work.validate(b,jobs:jobs)
        case .image(let a):
            guard imageFormat==b.quality(for:a.kind).format(a.kind).label,!a.locked,a.pendingImage==nil,b.art.first(where:{$0.id==a.id})==a else{throw Issue("资产已更新、锁定或有待核对的任务")}
        case .video(let v):
            _=try v.rows(b,checkDependencies:!waiting)
        }
    }
}

// Display-only ledger. A retry changes the same asset/shot, never schedules a second job.
struct QueueActivity:Identifiable {
    enum Phase {case waiting,active,done,blocked}
    let id:UUID,title:String
    var phase:Phase = .waiting
    var detail=""
}
struct QueueSnapshot {
    var rows=[QueueActivity]()
    func count(_ phase:QueueActivity.Phase)->Int {rows.filter{$0.phase==phase}.count}
    var summary:String {
        "生成中 "+String(count(.active))+" · 等待 "+String(count(.waiting))+" · 完成 "+String(count(.done))+" · 阻塞 "+String(count(.blocked))
    }
}
@MainActor final class ProductionLine:ObservableObject {
    @Published private var ledger=[UUID:QueueActivity]()
    private var project:UUID?
    private var order=[UUID]()
    private var depth=0
    func begin(_ id:UUID) {
        if project != id || (depth==0 && running==nil) {
            project=id;order=[];ledger=[:]
        }
        depth+=1
    }
    func end(){
        depth-=1
        if depth==0 {
            for key in order where ledger[key]?.phase == .waiting || ledger[key]?.phase == .active {
                ledger[key]=nil
            }
            order.removeAll{ledger[$0]==nil}
        }
    }
    func plan(_ id:UUID,_ name:String) {
        if ledger[id]==nil {order.append(id)}
        ledger[id]=QueueActivity(id:id,title:name)
    }
    func shots(_ b:Drama,_ rows:[(Int,Int)]) {
        for (e,i) in rows {
            let r=b.parts[e].shots[i]
            plan(r.id,"第 "+String(e+1)+(b.long ? " 章":" 集")+" · 第 "+String(i+1)+" 镜 · "+r.scene)
        }
    }
    func mark(_ id:UUID,_ phase:QueueActivity.Phase,_ text:String="") {
        guard var row=ledger[id] else{return}
        row.phase=phase;row.detail=text;ledger[id]=row
    }
    func snapshot(_ id:UUID)->QueueSnapshot {
        var result=QueueSnapshot(),seen=Set<UUID>()
        func add(_ row:QueueActivity){
            if seen.insert(row.id).inserted {result.rows.append(row)}
        }
        if project==id {
            for key in order where ledger[key]?.phase == .active {if let r=ledger[key]{add(r)}}
        }
        if let item=running,item.project==id,result.rows.isEmpty {
            add(QueueActivity(id:item.key,title:item.title,phase:.active))
        }
        if project==id {
            for key in order where ledger[key]?.phase == .waiting {if let r=ledger[key]{add(r)}}
        }
        for item in pending where item.project==id {add(QueueActivity(id:item.key,title:item.title))}
        if project==id {for key in order {if let row=ledger[key]{add(row)}}}
        return result
    }
    private weak var director:Director?
    @Published private(set) var pending=[ProductionOrder]() {willSet {director?.objectWillChange.send()}}
    @Published private(set) var running:ProductionOrder? {willSet {director?.objectWillChange.send()}}
    @Published private(set) var records=[String]()
    @Published var paused=false {willSet {director?.objectWillChange.send()}}
    #if TESTING
    var simulate:((ProductionOrder) async throws ->Void)?
    #endif
    private var pumping=false
    private var held=Set<UUID>()
    func deferFailure(_ error:HeldCapture,_ v:SingleCapture,_ d:Director,_ s:Studio)async ->Bool {
        func current()->Reel? {
            guard !s.pause,!d.stop,!Task.isCancelled,s.active==nil,s.pending==nil,s.preparingJob==nil,
                  d.book.id==v.project,d.book.parts.indices.contains(v.e),d.book.parts[v.e].id==v.chapter,
                  d.book.parts[v.e].shots.indices.contains(v.i) else{return nil}
            return d.book.parts[v.e].shots[v.i]
        }
        guard let shot=current(),shot.id==v.shot.id,shot.job==nil,shot.repairStart==nil else{return false}
        let related=Set(shot.relatedJobs + (shot.repairAudit ?? []).map(\.job))
        if let before=error.preflightReceipts {
            // No launch happened here. A different shot's unchanged receipt
            // stays pending and still goes through recovery on its own turn.
            guard let rows=try? s.outstanding(),Set(rows.map(\.receiptKey))==before,
                  rows.allSatisfy({!related.contains($0.id)}) else{return false}
        }else{
            guard await s.canAdvanceAfterHold(project:v.project,related:related) else{return false}
        }
        guard current()==shot else{return false}
        held.insert(shot.id)
        mark(shot.id,.blocked,error.reason)
        record("暂缓 · "+error.reason)
        s.status=error.reason
        return true
    }
    var hasOrders:Bool {running != nil || !pending.isEmpty}
    func contains(_ key:UUID)->Bool {
        if running?.key==key || pending.contains(where:{$0.key==key}) {return true}
        guard depth>0,let phase=ledger[key]?.phase else{return false}
        return phase == .active || phase == .waiting
    }
    func containsFrame(_ row:FrameDecision)->Bool {
        func matches(_ item:ProductionOrder)->Bool {
            guard case .work(let work)=item.target,let target=work.frame else{return false}
            return row.project==target.project && row.shot==target.shot && row.slot==target.slot && row.index==target.index
        }
        return running.map(matches)==true || pending.contains(where:matches)
    }
    func contains(_ item:ProductionOrder)->Bool {
        contains(item.key) || running?.overlaps(item)==true || pending.contains(where:{$0.overlaps(item)})
    }
    // Only the order actually dispatched by the pump can pass the busy gate.
    func admits(_ id:UUID?)->Bool {
        if let id {return running?.id==id}
        return !hasOrders
    }
    func submit(_ work:ProductionWork,_ d:Director,_ s:Studio)throws {
        try enqueue([ProductionOrder(d.book,.work(work))],d,s)
    }
    func append(_ item:ProductionOrder)throws {
        guard running?.overlaps(item) != true,!pending.contains(where:{$0.overlaps(item)}) else{throw Issue("已经在队列中")}
        pending.append(item)
    }
    func cancel(_ id:UUID){pending.removeAll{$0.id==id}}
    func record(_ text:String){records=Array(([text]+records).prefix(30))}
    func canContinueRedraws(after summary:Issue,book:Drama)->Bool {
        guard summary.deferredBatch==book.id,!paused,running==nil,!pending.isEmpty else{return false}
        return pending.allSatisfy{order in
            guard order.project==book.id,case .work(let action)=order.target else{return false}
            // Same-project frame work only. pump validates the live scope, file,
            // dependencies and receipts again at execution, including after a redraw.
            switch action {
            case .redraw(let frame,_,_,_):return frame.project==book.id && !frame.accepted
            case .guides(let capture,_):return capture.project==book.id
            default:return false
            }
        }
    }
    func pump(_ d:Director,_ s:Studio){
        guard !pumping else{return}
        pumping=true
        Task { @MainActor in
            defer {pumping=false;if pending.isEmpty {held.removeAll()}}
            while !pending.isEmpty && !paused {
                if s.busy || d.automated || d.reviewing || s.directing {
                    try? await Task.sleep(for:.milliseconds(400));continue
                }
                guard !s.pause,!d.stop,s.error.isEmpty,s.active==nil,s.pending==nil,s.preparingJob==nil else{
                    paused=true;record("队列暂停，请先核对上个任务的状态");break
                }
                let item=pending.removeFirst()
                if project != item.project {begin(item.project);end()}
                plan(item.key,item.title)
                do {
                    try item.validate(d.book,waiting:true,jobs:s.jobs)
                    if case .video(let v)=item.target,let (e,i)=d.book.waitingForShot(v.e,v.i,held:held){
                        held.insert(item.key)
                        mark(item.key,.blocked,"等待第 "+String(e+1)+" 集第 "+String(i+1)+" 镜")
                        record("等待接镜 · "+item.title+" · 依赖第 \(e+1) 集第 \(i+1) 镜")
                        continue
                    }
                }catch {mark(item.key,.blocked,error.localizedDescription);record("跳过 · "+item.title+" · "+error.localizedDescription);continue}
                running=item
                var completed=false,skipped=false
                s.perform(stage:"排队生成 · "+item.title,production:true){
                    do {try item.validate(d.book,jobs:s.jobs)}
                    catch {
                        self.mark(item.key,.blocked,error.localizedDescription)
                        self.record("跳过 · "+item.title+" · "+error.localizedDescription)
                        skipped=true;return
                    }
                    do {
                    #if TESTING
                    if let simulate=self.simulate {try await simulate(item);completed=true;return}
                    #endif
                    switch item.target {
                    case .work(let work):
                        if let why=try await work.perform(d,s,order:item.id) {
                            guard s.active?.receipt==nil,s.preparingJob==nil,!s.pause,!d.stop else{throw Issue(why)}
                            self.mark(item.key,.blocked,why)
                            self.record("待核对 · "+item.title+" · "+why)
                            skipped=true
                        }else{completed=true}
                    case .image(let a):
                        d.boundNotice=nil
                        try await d.standard(s,id:a.id)
                        d.boundNotice=BoundAssetNotice(d.book,a.id)
                        try await d.withViews(10){try await d.completeViews(s,a.id)}
                        completed=d.book.art.first(where:{$0.id==a.id})?.image != nil
                    case .video(let v):
                        s.status=item.title+" · 核对资产、接镜与送拍条件"
                        try await d.shootOne(s,v,limit:item.repairLimit,oneVersion:item.oneVersion)
                        completed=d.book.parts[v.e].shots[v.i].takes.count>v.shot.takes.count && d.book.acceptedShot(v.e,v.i)
                    }
                    }catch let failure as HeldCapture {
                        guard case .video(let v)=item.target,await self.deferFailure(failure,v,d,s) else{throw failure}
                        skipped=true
                    }
                }
                while s.busy {try? await Task.sleep(for:.milliseconds(300))}
                running=nil
                if completed && s.error.isEmpty {mark(item.key,.done)}
                else if ledger[item.key]?.phase != .blocked {mark(item.key,.blocked,s.error.isEmpty ? s.status:s.error)}
                if skipped && !s.pause && !d.stop && s.error.isEmpty {continue}
                if completed && !s.pause && !d.stop && s.error.isEmpty {
                    held.remove(item.key)
                    record("完成 · "+item.title)
                }else{
                    record("需核对 · "+item.title+" · "+(s.error.isEmpty ? s.status:s.error))
                    // Stop any existing batch. Do not leave an empty queue
                    // paused for the user's next, separately confirmed trial.
                    if !pending.isEmpty || s.pause || d.stop {paused=true}
                    break
                }
            }
        }
    }
}

private struct OrderPanel:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @ObservedObject var line:ProductionLine
    @State private var video=false
    @State private var chapter=0
    @State private var filter=""
    @State private var confirm:ProductionOrder?
    @State private var issue=""
    private var items:[ProductionOrder] {
        let b=d.book
        if video {
            guard b.parts.indices.contains(chapter) else{return []}
            return b.parts[chapter].shots.indices.map{ProductionOrder(b,.video(SingleCapture(b,chapter,$0)))}
        }
        return b.art.map{ProductionOrder(b,.image($0))}
    }
    @ViewBuilder private func section(_ snapshot:QueueSnapshot,_ phase:QueueActivity.Phase,_ title:String,_ color:Color)->some View {
        let rows=snapshot.rows.filter{$0.phase==phase}
        if !rows.isEmpty {
            Text(title+" · "+String(rows.count)).bold().foregroundStyle(color)
            ForEach(rows){ row in
                VStack(alignment:.leading,spacing:5){
                    HStack{
                        Text(row.title).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        if phase == .waiting,let item=line.pending.first(where:{$0.project==d.book.id && $0.key==row.id}) {
                            Button("移除手动项"){line.cancel(item.id)}
                        }
                    }
                    if !row.detail.isEmpty {Text(row.detail).font(.caption).foregroundStyle(color).textSelection(.enabled)}
                }.padding(8).background(color.opacity(0.08),in:RoundedRectangle(cornerRadius:8))
            }
        }
    }
    private func row(_ item:ProductionOrder)->some View {
        let duplicate=line.contains(item.key)
        return HStack {
            VStack(alignment:.leading){
                Text(item.title).bold()
                Text(item.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button(duplicate ? "已排队":item.unavailable(d) ?? "加入队列"){
                do {try item.validate(d.book,waiting:true);issue="";confirm=item}
                catch {issue=error.localizedDescription}
            }.disabled(duplicate || item.unavailable(d) != nil)
        }.padding(9).background(Color.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text("生成队列").font(.title2.bold())
                Text(line.snapshot(d.book.id).summary).foregroundStyle(iris).monospacedDigit()
                Spacer()
                Button(line.paused ? "继续队列":"暂停后续"){
                    if line.paused {
                        guard !s.busy,s.error.isEmpty,s.active==nil,s.pending==nil,s.preparingJob==nil else{issue="请先核对任务中心并关闭错误提示";return}
                        d.stop=false;s.pause=false;line.paused=false;issue="";line.pump(d,s)
                    }else{line.paused=true}
                }
            }
            if line.paused {Text("手动队列已暂停").foregroundStyle(.orange)}
            if s.busy || line.running != nil {
                Text([d.message,s.status].filter{!$0.isEmpty}.joined(separator:" · ")).lineLimit(3).foregroundStyle(aqua)
                TimelineView(.periodic(from:.now,by:1)){ tick in
                    HStack {
                        if let job=s.active,let gauge=ShotGauge(job,sample:s.sampling) {
                            ProgressView(value:Double(gauge.percent),total:100).frame(width:120)
                            Text("当前片段 "+gauge.label)
                            if let left=gauge.sample?.remaining(tick.date) {Text("采样剩余约 "+ShotBatch.time(left))}
                        }
                        if let batch=s.shotBatch,batch.bookID==d.book.id,batch.ended==nil {
                            Text("视频批次 · "+batch.estimate(now:tick.date,live:s.sampling))
                        }
                    }.font(.caption).monospacedDigit()
                }
            }
            HStack(alignment:.top,spacing:16){
                VStack {
                    Picker("",selection:$video){
                        Text("图片资产").tag(false);Text("视频镜头").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    if video {
                        Picker("选集",selection:$chapter){
                            ForEach(d.book.parts.indices,id:\.self){n in Text(d.book.parts[n].name).tag(n)}
                        }
                    }
                    TextField("搜索名称、场景或台词",text:$filter)
                    ScrollView {
                        LazyVStack {
                            ForEach(items.filter{filter.isEmpty || ($0.title+$0.summary).localizedCaseInsensitiveContains(filter)},id:\.key){item in row(item)}
                        }
                    }
                }.frame(width:365)
                Divider()
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12){
                        let q=line.snapshot(d.book.id)
                        if q.rows.isEmpty {Text("暂无生成任务，可从左侧添加").foregroundStyle(.secondary)}
                        section(q,.active,"生成中",aqua)
                        section(q,.blocked,"阻塞 · 需核对",.orange)
                        section(q,.waiting,"等待中",iris)
                        section(q,.done,"已完成",.green)
                        Divider()
                        Text("最近记录").bold()
                        ForEach(line.records.indices,id:\.self){i in Text(line.records[i]).font(.caption).textSelection(.enabled)}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }
            if !issue.isEmpty {Text(issue).foregroundStyle(.orange)}
            Text("统计本批镜头、资产和手动排队项，同一项修复只计一次。退出应用会清空手动等待项。质检未通过、需修复或单个镜头异常时先跑完本批其余独立镜头，再到任务中心的「问题待处理」集中处理；依赖镜头暂缓，回执不明只核对不重发，手动暂停或停止立即生效。").font(.caption).foregroundStyle(.secondary)
        }.padding(20).frame(width:840,height:570)
        .onAppear{chapter=d.viewedEpisode;video=d.step==2}
        .alert("加入生成队列？",isPresented:Binding(get:{confirm != nil},set:{if !$0{confirm=nil}}),presenting:confirm){item in
            Button("取消",role:.cancel){}
            Button("确认排队"){
                do {try line.enqueue([item],d,s)}
                catch {issue=error.localizedDescription}
            }
        }message:{item in
            Text(item.title+"\n"+item.summary+"\n\n轮到时自动执行，可能启动优云并产生生成及质检费用。图片会更新共享绑定，角色可能补拍多视图。视频仅拍指定镜头，保留历史，不自动合成。"+(item.imageFormat==nil ? d.singleRepairNotice:""))
        }
    }
}

struct OrderButton:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @ObservedObject var line:ProductionLine
    @State private var show=false
    var body:some View {
        let q=line.snapshot(d.book.id)
        let full=line.paused ? "队列暂停 · 等待 "+String(q.count(.waiting)):(q.rows.isEmpty ? (s.busy ? "生成队列 · 处理中":"生成队列 · 空闲"):q.summary)
        let compact="生成 \(q.count(.active)) · 等 \(q.count(.waiting)) · 阻 \(q.count(.blocked))"
        let tint:Color=(line.paused || q.count(.blocked)>0) ? .orange:iris
        return Button(action:{show.toggle()}){
            ViewThatFits(in:.horizontal) {
                Label(full,systemImage:line.paused ? "pause.circle":"list.number").fixedSize()
                Text(compact).fixedSize()
                Image(systemName:"list.number")
            }.foregroundStyle(tint)
        }.help("生成队列 · "+full).popover(isPresented:$show){OrderPanel(d:d,s:s,line:line)}
    }
}

struct InlineOrder:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @ObservedObject var line:ProductionLine
    let orders:[ProductionOrder]
    let label:String
    @State private var requests=[ProductionOrder]()
    @State private var issue=""
    private var available:[ProductionOrder] {
        orders.filter{!line.contains($0.key) && $0.unavailable(d)==nil}
    }
    private var title:String {
        if orders.count==1,let first=orders.first {
            if line.running?.key==first.key {return "生成中"}
            if line.contains(first.key){return "已排队"}
            if let reason=first.unavailable(d){return reason}
            return label
        }
        return label+" · "+String(available.count)+" 项"
    }
    @State private var confirming=false
    private var notice:String {
        var message=requests.map{$0.title}.joined(separator:"、")
        if requests.count==1 {message+="\n"+requests[0].summary}
        message+="\n轮到时自动执行，可能启动优云并产生费用。图片会更新共享绑定，角色可能补齐多视图。视频只拍指定镜头，保留旧版本。"
        if requests.contains(where:{$0.imageFormat==nil}) {message+="\n"+d.singleRepairNotice}
        if line.paused {message+="\n队列已暂停，请在顶部生成队列中继续。"}
        return message
    }
    var body:some View {
        Button {requests=available;confirming=true}label:{Label(title,systemImage:"text.badge.plus")}
            .buttonStyle(.borderedProminent).tint(iris).disabled(available.isEmpty)
            .alert("加入生成队列？",isPresented:$confirming){
                Button("取消",role:.cancel){}
                Button("确认排队"){
                    do {try line.enqueue(requests,d,s)}
                    catch {issue=error.localizedDescription}
                }
            }message:{Text(notice)}
            .alert("未加入队列",isPresented:Binding(get:{!issue.isEmpty},set:{if !$0{issue=""}})){Button("知道了"){issue=""}}message:{Text(issue)}
    }
}

extension ProductionOrder {
    var summary:String {
        switch target {
        case .work(let work):return work.title
        case .image(let a):return (imageFormat ?? "")+" · "+String(a.detail.prefix(65))
        case .video(let v):return v.shot.scene+" · "+String(v.shot.caption.prefix(80))
        }
    }
    @MainActor func unavailable(_ d:Director)->String? {
        switch target {
        case .work:return nil
        case .image(let a):
            if a.locked {return "已锁定"}
            if a.kind=="声线" {return "仅音色"}
            if a.pendingImage != nil {return "已有任务"}
        case .video(let v):
            if let (e,i)=d.currentRow,e==v.e,i==v.i {return "正在拍摄"}
            if v.shot.job != nil && v.resume==nil {return "已有任务"}
            if !v.shot.included {return "已移出"}
            if v.shot.repairStart != nil || v.shot.qcRepair?.splitAt != nil {return "拆镜待续"}
        }
        return nil
    }
}

extension ProductionLine {
    func enqueue(_ batch:[ProductionOrder],_ d:Director,_ s:Studio,oneVersion:Bool=false)throws {
        guard !batch.isEmpty else{throw Issue("没有可排队的任务。")}
        director=d
        var checked=[ProductionOrder]()
        for item in batch {
            if oneVersion {
                guard case .video(let v)=item.target,v.shot.qcRepair==nil || v.resume != nil,!v.shot.accepted else{throw Issue("试修仅适用于未验收且没有在途修复的镜头。")}
            }
            guard !contains(item),!checked.contains(where:{$0.overlaps(item)}) else{throw Issue(item.title+"已在队列中")}
            if let reason=item.unavailable(d){throw Issue(item.title+" · "+reason)}
            try item.validate(d.book,waiting:true,jobs:s.jobs)
            checked.append(item)
        }
        pending.append(contentsOf:batch.map{var order=$0;order.oneVersion=oneVersion;order.repairLimit=oneVersion ? 0:d.singleRepairLimit;return order})
        pump(d,s)
    }
}
