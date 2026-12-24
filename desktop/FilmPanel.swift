import SwiftUI
import ImageIO

struct FilmSnapshot: Decodable {
    let title, phase, power: String
    let seconds, height, roles, total, actors, boards, videos, preview: Int
    let done, alive, warn: Bool
    let events: [String]
    let stamp, started, checked, last: Double

    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/studio.zhijia.yun/film.json")
    static func load(_ url:URL = file) -> FilmSnapshot? {
        guard let data=try? Data(contentsOf:url), data.count<65536,
              let s=try? JSONDecoder().decode(Self.self,from:data),
              !s.title.isEmpty, !s.title.contains("/"), ![".",".."].contains(s.title),
              (1...600).contains(s.total), (1...100).contains(s.roles),
              (0...s.roles).contains(s.actors), (0...s.total).contains(s.boards),
              (0...s.total).contains(s.videos), (0...s.total).contains(s.preview),
              !s.done || s.videos==s.total else{return nil}
        return s
    }
    var folder: URL {FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies").appendingPathComponent(title)}
    var movie:URL {folder.appendingPathComponent(title+"-720p.mp4")}
    var shot:Int? {
        guard !done, phase.hasPrefix("视频 ") || phase.hasPrefix("分镜 "),
              let n=Int(phase.split(separator:" ").dropFirst().first ?? ""), (1...total).contains(n) else{return nil}
        return n
    }
    var displayed:Int {phase.hasPrefix("视频 ") ? (shot ?? preview):preview}
    var still: URL {folder.appendingPathComponent(String(format:"分镜图/%02d.png",displayed))}
    func shotDescription()->String? {
        guard let n=shot,
              let lines=try? String(contentsOf:folder.appendingPathComponent("导演分镜.md"),encoding:.utf8) else{return nil}
        let table=lines.split(separator:"\n").map{$0.split(separator:"|")}.filter{row in
            row.count>=2 && row[0].first?.isNumber==true && (row[0].contains("–") || row[0].contains("-"))
        }
        guard table.count==total else{return nil}
        return String(table[n-1][0])+" 秒 · "+String(table[n-1][1])
    }
    func stale(_ now:Double)->Bool {alive && (now-stamp>45 || now<stamp-5)}
    func outdated(_ now:Double)->Bool {checked<=0 || now-checked>180 || now<checked-5}
    var estimate:String? {
        guard alive, !warn, started>0, stamp>=started, power.hasPrefix("运行中"), !outdated(stamp),
              let price=power.split(separator:"¥").last?.split(separator:"/").first,
              let rate=Double(price), rate>0 else{return nil}
        let duration=stamp-started
        return String(format:"本次开机请求后 %d 分钟 · 估算 ¥%.2f",Int(duration/60),rate*duration/3600)
    }
    func clock(_ t:Double)->String {
        Date(timeIntervalSince1970:t).formatted(date: .omitted,time:.standard)
    }
}

@MainActor final class FilmFeed: ObservableObject {
    @Published var item: FilmSnapshot?
    @Published var image: NSImage?
    @Published var detail:String?
    @Published var now=Date().timeIntervalSince1970
    func read() {
        now=Date().timeIntervalSince1970
        let fresh=FilmSnapshot.load()
        if fresh?.shot != item?.shot || fresh?.title != item?.title {detail=fresh?.shotDescription()}
        if fresh?.still != item?.still || image == nil {
            image=nil
            if let fresh, fresh.preview>0,
               let src=CGImageSourceCreateWithURL(fresh.still as CFURL,nil),
               let frame=CGImageSourceCreateThumbnailAtIndex(src,0,[
                 kCGImageSourceCreateThumbnailFromImageAlways:true,
                 kCGImageSourceThumbnailMaxPixelSize:640] as CFDictionary) {
                image=NSImage(cgImage:frame,size:.zero)
            }
        }
        item=fresh
    }
    func watch() async {
        while !Task.isCancelled {
            read()
            do {try await Task.sleep(for:.seconds(5))} catch {return}
        }
    }
}

struct FilmPanel:View {
    @ObservedObject var feed:FilmFeed
    let film:FilmSnapshot
    @State private var logs=false
    private func row(_ label:String,_ value:Int,_ total:Int)->some View {
        HStack(spacing:10) {
            Image(systemName:value==total ? "checkmark.circle.fill":"circle")
                .foregroundStyle(value==total ? Color.teal:iris.opacity(0.45))
            Text(label).frame(width:58,alignment:.leading)
            GeometryReader { box in
                Capsule().fill(iris.opacity(0.10))
                    .overlay(alignment:.leading) {
                        Capsule().fill(value==total ? Color.teal:iris)
                            .frame(width:box.size.width * CGFloat(value) / CGFloat(total))
                    }
            }.frame(height:7).accessibilityLabel(label).accessibilityValue("\(value) / \(total)")
            Text("\(value) / \(total)").monospacedDigit().frame(width:55,alignment:.trailing)
        }.font(.callout)
    }
    var body: some View {
        let stale=film.stale(feed.now)
        let old=film.outdated(feed.now)
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Label(film.title,systemImage:"film.stack").font(.title3.bold()).foregroundStyle(ink)
                Text("\(film.seconds) 秒 · \(film.height)p").foregroundStyle(.secondary)
                Spacer()
                Circle().fill(old ? Color.gray:film.power.hasPrefix("运行中") ? .teal:.orange).frame(width:8,height:8)
                Text("优云 "+(old ? "待核实":film.power)).font(.callout.bold())
                Button {feed.read()} label:{Image(systemName:"arrow.clockwise")}.help("重新读取本机进度")
            }
            if let kind=film.phase.split(separator:" ").first,["定妆","分镜","视频"].contains(String(kind)) {
                Text("独立批次 · "+String(kind)+"生成（未提供工作流文件名）").font(.callout).foregroundStyle(.secondary)
            }
            HStack(alignment:.center,spacing:22) {
                VStack(spacing:11) {
                    row("定妆图",film.actors,film.roles)
                    row("分镜图",film.boards,film.total)
                    row("视频片段",film.videos,film.total)
                    row("合成",film.done ? 1:0,1)
                }
                if let image=feed.image {
                    Button {NSWorkspace.shared.activateFileViewerSelecting([film.still])} label:{
                        Image(nsImage:image).resizable().scaledToFit().frame(width:190)
                        .clipShape(RoundedRectangle(cornerRadius:10))
                        .overlay(alignment:.bottomTrailing){
                            Text("第 \(film.displayed) 镜").font(.caption).foregroundStyle(.white)
                                .padding(5).background(.black.opacity(0.62),in:Capsule()).padding(5)
                        }
                    }.buttonStyle(.plain).help("在 Finder 中查看分镜原图")
                }
            }
            HStack {
                Text(stale ? "监控未更新 · 上次记录为 "+film.phase:film.phase)
                    .foregroundStyle(stale || film.warn ? Color.orange:iris).bold()
                Spacer()
                if film.shot != nil && !stale && film.alive && !film.warn {
                    Text("本镜").font(.caption).foregroundStyle(.secondary)
                    Text(Date(timeIntervalSince1970:film.last),style:.timer).monospacedDigit().frame(width:75,alignment:.leading)
                }
                Button("查看素材"){NSWorkspace.shared.open(film.folder)}
                if film.done {Button("定位成片"){NSWorkspace.shared.activateFileViewerSelecting([film.movie])}}
                Button(logs ? "收起日志":"查看日志"){logs.toggle()}
            }
            if let detail=feed.detail {Text(detail).font(.callout).fixedSize(horizontal:false,vertical:true)}
            if film.alive && !stale && !film.done && !film.warn {
                Text("每 5 秒读取本地进度 · 本镜计时含排队、生成和下载").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("后台记录 "+film.clock(film.stamp))
                if film.checked>0 {Text("·  优云上次查询 "+film.clock(film.checked))}
                Spacer()
                if film.alive && !stale {Text("后台独立运行 · 完成后空闲 30 分钟关机")}
            }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if !stale && !old, let estimate=film.estimate {
                Text(estimate+" · 按当前费率计算，以优云账单为准").font(.caption).foregroundStyle(.secondary)
            }
            if logs {
                Divider()
                Text(film.events.joined(separator:"\n")).font(.callout.monospacedDigit()).textSelection(.enabled)
            }
        }.panel()
    }
}
struct FilmMonitorWindow:View {
    @StateObject private var feed=FilmFeed()
    @ObservedObject var settings:Studio
    var body:some View {
        ScrollView {
            if let p=settings.active {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Label("工作台 · "+p.mode,systemImage:"desktopcomputer").bold()
                        Spacer()
                        Text("已保存 \(p.cursor) / \(p.shots.count)")
                    }
                    WorkflowInfo(project:p)
                    ProgressView(value:Double(p.cursor),total:Double(max(1,p.shots.count)))
                    HStack{
                        Text(settings.status).foregroundStyle(iris)
                        Spacer()
                        if let date=settings.phaseStart {Text(date,style:.timer).monospacedDigit()}
                    }
                    if p.shots.indices.contains(p.cursor) {Text(p.shots[p.cursor]).lineLimit(4).textSelection(.enabled)}
                    if p.cursor<p.shots.count {
                        Button(settings.pause ? "等待当前任务完成":"暂停后续提交"){settings.pause=true}.disabled(settings.pause)
                    }
                }.panel().padding(.horizontal,18).padding(.top,16)
            }else if settings.busy {Text(settings.status).padding()}
            if !settings.idleNote.isEmpty {Text(settings.idleNote).foregroundStyle(iris).padding(.top,10)}
            if let data=feed.item {FilmPanel(feed:feed,film:data).padding(18)}
            else if settings.active==nil && !settings.busy {Text("暂无后台任务").padding()}
            VStack(alignment:.leading,spacing:8){
                Text("工作台任务 · 空闲关机").font(.headline)
                DownloadIdleControl(s:settings)
                if feed.item?.alive==true {Text("当前独立批次按原定 30 分钟执行。").font(.caption).foregroundStyle(.secondary)}
            }.panel().padding(.horizontal,18).padding(.bottom,16)
        }.background(soft).frame(minWidth:650,minHeight:530).preferredColorScheme(.dark)
        .task{await feed.watch()}
        .onChange(of:feed.now){_,_ in settings.syncIdleMinutes()}
    }
}

struct WorkflowInfo:View {
    let project:Project
    var body:some View {
        VStack(alignment:.leading,spacing:5){
            Label(project.workflowLine,systemImage:"point.3.connected.trianglepath.dotted")
                .font(.callout.bold()).foregroundStyle(iris).fixedSize(horizontal:false,vertical:true)
            if let call=project.currentCall,!call.models.isEmpty {
                Text("底模 · "+call.models.joined(separator:"、")).font(.caption).textSelection(.enabled)
            }
            if let calls=project.workflowCalls,!calls.isEmpty {
                DisclosureGroup("工作流提交明细 · "+String(calls.count)+" 次"){
                    LazyVStack(alignment:.leading,spacing:8){
                        ForEach(calls.indices,id:\.self){i in
                            let step=calls[i]
                            VStack(alignment:.leading,spacing:3) {
                                Text("第 \(step.shot) 镜 · \(step.name) · \(step.nodes) 个节点").bold()
                                if let n=step.samplingSteps,let f=step.frames {Text("H3 · "+String(n)+" 步 · "+String(f)+" 帧 · 24 fps")}
                                if let sec=step.gpuSeconds {Text(String(format:"排队与生成 %.1f 秒",sec)).font(.caption)}
                                if let note=step.routingNote {Text("调度 · "+note).foregroundStyle(iris)}
                                if !step.models.isEmpty {Text("底模 · "+step.models.joined(separator:"、"))}
                                if !step.adapters.isEmpty {Text("LoRA · "+step.adapters.joined(separator:"、"))}
                            }.font(.callout).textSelection(.enabled)
                        }
                    }.padding(.leading,12)
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
