import SwiftUI

// The task centre projects existing checkpoints and the independent film monitor.
// Never infer a live cloud job from a receipt or a status string saved on disk.
enum TaskPhase:Int,CaseIterable {
    case running,attention,finished
    var name:String {["进行中","待核对","已完成"][rawValue]}
    var symbol:String {["waveform.path","exclamationmark.circle","checkmark.circle"][rawValue]}
    var color:Color {[iris,Color(red:1,green:0.76,blue:0.44),Color(red:0.46,green:0.86,blue:0.73)][rawValue]}
}
enum TaskMedium:String,CaseIterable {
    case any="全部类型",video="视频",image="图片",batch="后台批次"
}
enum TaskEntry:Identifiable {
    case job(Project,live:Bool)
    case batch(FilmSnapshot,stale:Bool)

    var id:String {
        switch self {
        case .job(let p,_):return p.id.uuidString
        case .batch(let film,_):return "film/"+film.title
        }
    }
    var date:Date {
        switch self {
        case .job(let p,_):return p.created
        case .batch(let f,_):return Date(timeIntervalSince1970:f.started>0 ? f.started:f.stamp)
        }
    }
    var phase:TaskPhase {
        switch self {
        case .job(let p,let live):return p.completed ? .finished:(live ? .running:.attention)
        case .batch(let f,let stale):
            if stale || f.warn {return .attention}
            return f.done ? .finished:(f.alive ? .running:.attention)
        }
    }
    var confirmedFailure:Bool {
        if case .job(let p,_)=self {return !p.completed && p.receipt != nil && p.receipt==p.confirmedFailure}
        return false
    }
    var badge:String {
        if phase == .attention {
            switch self {
            case .job(let p,_):return confirmedFailure ? "明确失败":(p.receipt != nil ? "待核对":"未完成")
            case .batch(_,let stale):return stale ? "未更新":"待核对"
            }
        }
        return phase.name
    }
    var medium:TaskMedium {
        switch self {
        case .job(let p,_):return p.png==true ? .image:.video
        case .batch:return .batch
        }
    }
    var kind:String {
        switch self {
        case .job(let p,_):
            if let rev=p.revision {return rev.selected.isEmpty ? "剪辑版":"重做版"}
            return p.mode
        case .batch:return "后台批次"
        }
    }
    var title:String {
        switch self {
        case .job(let p,_):
            let goal=p.creationGoal?.clean ?? ""
            let fallback=p.api==nil ? p.shots.first?.clean ?? "":p.workflowStep
            let name=goal.isEmpty ? fallback:goal
            return name.isEmpty ? kind+" · "+p.prefix:name
        case .batch(let f,_):return f.title
        }
    }
    var count:(ready:Int,total:Int) {
        switch self {
        case .job(let p,_):return (p.cursor,p.shots.count)
        case .batch(let f,_):return (f.videos,f.total)
        }
    }
    var folder:URL {
        switch self {
        case .job(let p,_):return p.folder
        case .batch(let f,_):return f.folder
        }
    }
    var output:ExhibitAsset? {
        switch self {
        case .job(let p,_):return p.completed ? ExhibitAsset(url:p.finalURL,label:p.png==true ? "成图":"成片"):nil
        case .batch(let f,_):return f.done ? ExhibitAsset(url:f.movie,label:"成片"):nil
        }
    }
    var preview:ExhibitAsset? {
        if let output,output.available {return output}
        switch self {
        case .job(let p,_):
            if p.usesBoards && p.boardReady==true && p.cursor<p.shots.count {
                let board=ExhibitAsset(url:p.board(p.cursor),label:"第 \(p.cursor+1) 镜 · "+(p.drawsMiddle ? "中间站位帧":p.drawsEnd ? "目标尾帧":"分镜图"))
                if board.available {return board}
            }
            if p.cursor>0 {
                let last=ExhibitAsset(url:p.clip(p.cursor-1),label:"第 \(p.cursor) 镜")
                if last.available {return last}
            }
        case .batch(let f,_):
            let still=ExhibitAsset(url:f.still,label:"第 \(f.displayed) 镜 · 分镜图")
            if f.preview>0 && still.available {return still}
        }
        return nil
    }
    func matches(_ key:String)->Bool {
        if key.isEmpty || title.localizedCaseInsensitiveContains(key) || kind.localizedCaseInsensitiveContains(key)
            || id.localizedCaseInsensitiveContains(key) {return true}
        switch self {
        case .job(let p,_):
            return p.receipt?.localizedCaseInsensitiveContains(key)==true ||
                p.shots.contains{$0.localizedCaseInsensitiveContains(key)}
        case .batch:return false
        }
    }
}

extension TaskEntry {
    var recordKey:String {
        switch self {
        case .job:return id
        case .batch(let f,_):return id+"/"+String(f.started)
        }
    }
    var removable:Bool {
        switch self {
        case .job(_,let live):return !live
        case .batch(let f,_):return !f.alive
        }
    }
    var hasPendingReceipt:Bool {
        if case .job(let p,_)=self {return !p.completed && p.receipt != nil && p.receipt != p.confirmedFailure}
        return false
    }
}

struct TaskRemoval:Identifiable {
    let id=UUID()
    let keys:Set<String>
    let description:String
    init(_ items:[TaskEntry]){
        let rows=items.filter(\.removable)
        keys=Set(rows.map(\.recordKey))
        let receipts=rows.filter(\.hasPendingReceipt).count
        let name=rows.count==1 ? "「"+rows[0].title+"」":"所选的 "+String(rows.count)+" 条记录"
        description=name+"将移入任务回收站，可随时恢复。保留作品、工程和续跑记录，不取消云端任务或后续分镜。"+(receipts>0 ? "\n其中 "+String(receipts)+" 条有云端回执，可能仍在计费。":"")
    }
    func eligible(in current:[TaskEntry])->Set<String>{
        keys.intersection(current.filter(\.removable).map(\.recordKey))
    }
}

struct TaskBoard {
    let all:[TaskEntry]
    let removed:[TaskEntry]
    init(jobs:[Project],active:Project?,preparing:Project?,film:FilmSnapshot?,now:Double,hidden:Set<String>=[]) {
        var rows=jobs.map{TaskEntry.job($0,live:false)}
        for live in [active,preparing].compactMap({$0}) {
            rows.removeAll{$0.id==live.id.uuidString}
            rows.append(.job(live,live:true))
        }
        if let film {rows.append(.batch(film,stale:film.stale(now)))}
        removed=rows.filter{$0.removable && hidden.contains($0.recordKey)}.sorted{$0.date>$1.date}
        all=rows.filter{!$0.removable || !hidden.contains($0.recordKey)}.sorted{
            if $0.phase != $1.phase {return $0.phase.rawValue<$1.phase.rawValue}
            if $0.date != $1.date {return $0.date>$1.date}
            return $0.id<$1.id
        }
    }
    // Preserve the item being watched across completion. Only follow new jobs
    // automatically until the user explicitly inspects a different row.
    static func focus(_ rows:[TaskEntry],selected:String?,following:String?)->TaskEntry? {
        if let selected,let row=rows.first(where:{$0.id==selected}) {return row}
        if let live=rows.first,live.phase == .running {return live}
        if let following,let row=rows.first(where:{$0.id==following}) {return row}
        return rows.first
    }
    func results(medium:TaskMedium,query:String)->[TaskEntry] {
        let key=query.clean
        return all.filter{(medium == .any || $0.medium==medium) && $0.matches(key)}
    }
}

// A take may appear in several versions of a production. Use its original
// chapter only when the job link identifies it unambiguously.
struct TaskSection:Identifiable {
    let id:String
    let title:String
    let link:ResourceLink?
    var items:[TaskEntry]
    static func list(_ rows:[TaskEntry],library:[Drama])->[TaskSection] {
        struct ChapterLink {
            let id:String
            let title:String
            let resource:ResourceLink
        }
        var owners=[UUID:[ChapterLink]]()
        for book in library {
            for (e,part) in book.parts.enumerated() {
                let link=ChapterLink(id:book.id.uuidString+"/"+part.id.uuidString,title:book.title+" · "+part.name,resource:ResourceLink(book,e))
                let ids=Set(part.shots.flatMap(\.relatedJobs))
                for id in ids {owners[id,default:[]].append(link)}
            }
        }
        var result=[TaskSection](),positions=[String:Int]()
        for row in rows {
            var key=row.id,name=row.title
            var resource:ResourceLink?
            if case .job(let p,_)=row,p.directorKey != nil,let links=owners[p.id] {
                let matching=links.count==1 ? links:links.filter{row.title.hasPrefix($0.title+" · 镜头 ")}
                if matching.count==1,let link=matching.first {
                    resource=link.resource
                    if p.completed {key=link.id;name=link.title}
                }
            }
            if let position=positions[key] {result[position].items.append(row)}
            else {
                positions[key]=result.count
                result.append(TaskSection(id:key,title:name,link:resource,items:[row]))
            }
        }
        return result
    }
}

private struct TaskMeter:View {
    let value:Int
    let total:Int
    let tint:Color
    var height:CGFloat=6
    var body:some View {
        GeometryReader {geo in
            Capsule().fill(ink.opacity(0.11)).overlay(alignment:.leading){
                Capsule().fill(tint).frame(width:geo.size.width*CGFloat(value)/CGFloat(max(total,1)))
            }
        }.frame(height:height).accessibilityElement().accessibilityLabel("进度").accessibilityValue("\(value) / \(total)")
    }
}

struct TaskCenter:View {
    @State private var expanded=Set<String>()
    @ObservedObject var s:Studio
    @ObservedObject var feed:FilmFeed
    @ObservedObject var posts:PublisherStore
    @ObservedObject var director:Director
    @Binding var editSource:ShotSource?
    @Binding var retry:Project?
    @Binding var confirm:Bool
    @State private var phase:TaskPhase?
    @State private var medium=TaskMedium.any
    @State private var query=""
    @State private var selection:String?
    @State private var following:String?
    @State private var removal:TaskRemoval?
    @State private var showTrash=false
    @State private var showHistory=false
    @State private var issueFilter=TaskConcerns.Filter()
    private var showingIssues:Bool {s.taskIssueBook==director.book.id}
    private func openIssue(_ id:UUID) {
        issueFilter=TaskConcerns.Filter();s.taskIssueSelection=id
        s.showTaskIssues(director.book.id)
    }
    private func openJob(_ id:String) {
        phase=nil;medium = .any;query="";selection=id
        s.taskIssueBook=nil
    }
    private func tabButton(_ title:String,_ icon:String,_ count:Int,_ problems:Bool)->some View {
        let selected=showingIssues==problems
        let tint=problems && count>0 ? TaskPhase.attention.color:iris
        return Button{
            if problems {s.showTaskIssues(director.book.id)}else{s.taskIssueBook=nil}
        }label:{
            HStack(spacing:7) {
                Label(title,systemImage:icon).fontWeight(.semibold)
                Text(String(count)).font(.callout.bold().monospacedDigit()).padding(.horizontal,7).padding(.vertical,2)
                    .foregroundStyle(tint).background(tint.opacity(0.15),in:Capsule())
            }.lineLimit(1).fixedSize().padding(.horizontal,12).frame(height:36)
                .foregroundStyle(selected ? tint:ink)
                .background(selected ? tint.opacity(0.12):Color.clear,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(selected ? tint.opacity(0.46):Color.clear))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }
    private func navigation(_ board:TaskBoard,_ issues:TaskConcerns)->some View {
        HStack(spacing:10) {
            tabButton("任务记录","list.bullet.rectangle",board.all.count,false).help("全部项目的图片、视频和后台任务")
            tabButton("问题待处理","exclamationmark.circle",issues.items.count,true).help(director.book.title+" · 当前项目全部集，按镜头计数")
            Spacer(minLength:4)
            if showingIssues,let live=board.all.first(where:{$0.phase == .running}) {
                Button{openJob(live.id)}label:{
                    if case .job(let job,_)=live,let sample=s.sampling,sample.total>0,job.receipt==sample.receipt {
                        Label("采样 \(sample.percent)%",systemImage:"waveform.path").monospacedDigit()
                    }else{Label("查看进行中",systemImage:"waveform.path")}
                }.help(live.title)
            }
            OrderButton(d:director,s:s,line:director.productionLine)
            RepairStatsButton(book:director.book,jobs:s.jobs)
            Button("修复记录"){showHistory=true}.popover(isPresented:$showHistory) {
                RepairHistory(expanded:true).frame(width:650).padding(16)
            }
            Button{Evo.open(s,"",3)}label:{Label("实验室",systemImage:"flask")}.help(EvoLab.status)
        }
    }
    private var board:TaskBoard {
        TaskBoard(jobs:s.jobs,active:s.active,preparing:s.preparingJob,film:feed.item,now:feed.now,hidden:s.removedTasks)
    }
    private func remove(_ request:TaskRemoval){
        let keys=request.eligible(in:board.all)
        s.removedTasks.formUnion(keys)
        if let selection,keys.contains(selection){self.selection=nil}
    }

    var body:some View {
        let board=self.board
        let matching=board.results(medium:medium,query:query)
        let visible=matching.filter{phase==nil || $0.phase==phase}
        let groups=showingIssues ? []:TaskSection.list(visible,library:director.resourceBooks)
        let current=TaskBoard.focus(visible,selected:selection,following:following)
        let issues=TaskConcerns(director.book)
        VStack(spacing:10){
            navigation(board,issues)
            if showingIssues {
                IssueDesk(d:director,s:s,issues:issues,tasks:board.all,filter:$issueFilter,selected:$s.taskIssueSelection,
                          showJob:openJob,showTasks:{s.taskIssueBook=nil})
            }else{
                toolbar(matching,visible,board.removed.count)
                if let batch=s.shotBatch {
                    ShotBatchPanel(batch:batch,live:s.sampling,director:director,showIssue:openIssue){s.shotBatch=nil}
                }
                records(board,groups,current,issues)
            }
        }.padding(.horizontal,10).padding(.bottom,6)
        .onChange(of:director.book.id){_,_ in
            s.taskIssueSelection=nil;issueFilter=TaskConcerns.Filter();s.taskIssueBook=nil
        }
        .alert(item:$removal){ request in
            Alert(title:Text("删除任务记录？"),message:Text(request.description),
                  primaryButton:.destructive(Text("移入回收站")){remove(request)},secondaryButton:.cancel(Text("取消")))
        }
        .sheet(isPresented:$showTrash){trashPanel}
        .onChange(of:current?.phase == .running ? current?.id:nil,initial:true){_,id in
            if let id {following=id}
        }
    }
    @ViewBuilder private func records(_ board:TaskBoard,_ groups:[TaskSection],_ current:TaskEntry?,_ issues:TaskConcerns)->some View {
            if let current {
                GeometryReader { box in
                    HStack(alignment:.top,spacing:16) {
                        taskList(groups,current.id)
                            .frame(width:max(328,min(490,box.size.width*0.355)))
                        VStack(alignment:.leading,spacing:8) {
                            let links=issues.items.filter{$0.linked(current)}
                            if let first=links.first {
                                if links.count==1 {
                                    Button{openIssue(first.id)}label:{
                                        Label("查看本镜问题 · "+first.concern.location,systemImage:"exclamationmark.circle.fill")
                                            .lineLimit(1).foregroundStyle(TaskPhase.attention.color)
                                    }.buttonStyle(.plain)
                                }else{
                                    Menu("关联问题 · "+String(links.count)+" 镜"){
                                        ForEach(links){item in Button(item.concern.location){openIssue(item.id)}}
                                    }.fixedSize()
                                }
                            }
                            TaskInspector(entry:current,link:groups.first(where:{$0.items.contains{$0.id==current.id}})?.link,
                                      director:director,s:s,feed:feed,posts:posts,
                                      editSource:$editSource,retry:$retry,confirm:$confirm,removal:$removal)
                            .id(current.id)
                        }
                    }
                }
            } else {
                VStack(spacing:16){
                    let empty=board.all.isEmpty
                    Image(systemName:empty ? "film.stack":"magnifyingglass").font(.system(size:32)).foregroundStyle(iris)
                    Text(empty ? "还没有生成记录":"没有符合条件的任务").font(.title3.bold())
                    if empty {
                        Button("开始创作"){s.tab=0}.solid()
                    }else{
                        Button("清除筛选"){phase=nil;medium = .any;query=""}.solid()
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).background(surface,in:RoundedRectangle(cornerRadius:16))
            }
    }
    private var trashPanel:some View {
        let rows=board.removed
        return VStack(alignment:.leading,spacing:14){
            HStack{
                Label("任务回收站 · "+String(rows.count),systemImage:"trash").font(.title2.bold())
                Spacer()
                Button("全部恢复"){s.removedTasks.removeAll()}.disabled(rows.isEmpty)
                Button("完成"){showTrash=false}.keyboardShortcut(.cancelAction)
            }
            Text("恢复只将记录放回任务中心，不会提交生成或产生费用。").foregroundStyle(.secondary)
            if rows.isEmpty {Text("回收站为空").frame(maxWidth:.infinity,maxHeight:.infinity)}
            else {
                ScrollView{
                    LazyVStack(spacing:8){
                        ForEach(rows){ row in trashRow(row) }
                    }
                }
            }
        }.padding(22).frame(width:640,height:460)
    }
    private func trashRow(_ row:TaskEntry)->some View {
        let subtitle="\(row.badge) · \(row.date.formatted()) · \(row.id.prefix(8))"
        return HStack{
            VStack(alignment:.leading,spacing:4){
                Text(row.title).lineLimit(2)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("恢复"){_ = s.removedTasks.remove(row.recordKey)}
        }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:10))
    }
    private func cleanup(_ visible:[TaskEntry],_ count:Int)->some View {
        let targets=visible.filter(\.removable)
        let unfinished=targets.filter{$0.phase == .attention}
        return Menu {
            Button("清理筛选内未完成记录（"+String(unfinished.count)+"）…"){removal=TaskRemoval(unfinished)}.disabled(unfinished.isEmpty)
            Button("删除筛选内所有非运行记录（"+String(targets.count)+"）…"){removal=TaskRemoval(targets)}.disabled(targets.isEmpty)
            Divider()
            Button("任务回收站（"+String(count)+"）"){showTrash=true}
        } label:{Label("清理",systemImage:"trash")}.menuStyle(.borderlessButton).fixedSize().foregroundStyle(iris)
    }
    private func toolbar(_ rows:[TaskEntry],_ visible:[TaskEntry],_ removedCount:Int)->some View {
        HStack(spacing:6) {
            filter(nil,rows.count)
            ForEach(TaskPhase.allCases,id:\.self){p in
                filter(p,rows.filter{$0.phase==p}.count)
            }
            Spacer(minLength:4)
            cleanup(visible,removedCount)
            Picker("任务类型",selection:$medium) {
                ForEach(TaskMedium.allCases,id:\.self){choice in Text(choice.rawValue).tag(choice)}
            }.labelsHidden().frame(width:108).controlSize(.large)
            HStack(spacing:7) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索任务、提示词或编号",text:$query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button{query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).accessibilityLabel("清除搜索")
                }
            }.padding(.horizontal,12).frame(minWidth:192,maxWidth:310).frame(height:34)
                .background(surface,in:RoundedRectangle(cornerRadius:10))
        }.onChange(of:medium){selection=nil}.onChange(of:query){selection=nil}
    }
    private func filter(_ value:TaskPhase?,_ count:Int)->some View {
        let selected=phase==value
        let tint=value?.color ?? iris
        return Button{
            if phase != value {selection=nil;phase=value}
        }label:{
            HStack(spacing:7){
                if let value {Image(systemName:value.symbol).foregroundStyle(tint)}
                Text(value?.name ?? "全部").fontWeight(.medium)
                Text("\(count)").monospacedDigit().foregroundStyle(selected ? tint:ink.opacity(0.65))
            }.lineLimit(1).fixedSize().padding(.horizontal,12).frame(height:34)
                .background(selected ? tint.opacity(0.15):Color.clear,in:RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).stroke(selected ? tint.opacity(0.42):Color.clear))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected:[])
    }
    private func taskList(_ groups:[TaskSection],_ current:String)->some View {
        return ScrollViewReader {proxy in
            ScrollView {
                LazyVStack(spacing:8) {
                    ForEach(groups){section in
                        let single=section.items.count==1
                        let open=expanded.contains(section.id)
                        if !single {
                            groupButton(section,current,open)
                        }
                        if single || open {
                            ForEach(section.items){item in
                                Button{selection=item.id}label:{
                                    TaskRow(item:item,selected:current==item.id,sample:s.sampling)
                                }.buttonStyle(.plain).padding(.leading,single ? 0:16).id(item.id)
                                .accessibilityAddTraits(current==item.id ? .isSelected:[])
                                .contextMenu {
                                    Button("删除任务记录…",role:.destructive){removal=TaskRemoval([item])}.disabled(!item.removable)
                                }
                            }
                        }
                    }
                }.padding(.trailing,4).padding(1)
            }.onChange(of:current,initial:true){old,id in
                guard old==id || selection != id,let group=groups.first(where:{$0.items.contains{$0.id==id}}) else{return}
                if group.items.count>1,selection==id {
                    expanded.insert(group.id)
                    DispatchQueue.main.async {proxy.scrollTo(id,anchor:.center)}
                }else{
                    proxy.scrollTo(group.items.count>1 && !expanded.contains(group.id) ? group.id:id,anchor:.top)
                }
            }
        }
    }
    private func groupButton(_ group:TaskSection,_ current:String,_ open:Bool)->some View {
        let selected=group.items.contains{$0.id==current}
        return Button {
            if open {expanded.remove(group.id)}
            else {
                expanded.insert(group.id)
                if !selected {selection=group.items.first?.id}
            }
        }label:{
            HStack(spacing:12){
                Image(systemName:"rectangle.stack.fill").font(.title2).foregroundStyle(iris)
                    .frame(width:50,height:46).background(iris.opacity(0.12),in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:6){
                    Text(group.title).font(.system(size:14,weight:.semibold)).lineLimit(2)
                    Text("\(group.items.count) 条已完成任务").font(.caption).foregroundStyle(TaskPhase.finished.color)
                }
                Spacer(minLength:0)
                Image(systemName:open ? "chevron.down":"chevron.right").foregroundStyle(iris)
            }.padding(13).background(surface,in:RoundedRectangle(cornerRadius:14))
                .overlay(RoundedRectangle(cornerRadius:14).stroke(selected && !open ? iris:Color.clear,lineWidth:1.5))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(open ? "折叠本集任务":"展开本集任务")
    }

}

private struct TaskRow:View {
    let item:TaskEntry
    let selected:Bool
    let sample:SamplingProgress?
    @State private var hover=false
    var body:some View {
        let tint=item.phase.color
        HStack(spacing:12){
            Group {
                if let asset=item.preview {
                    GeometryReader {geo in
                        GalleryImage(file:asset,pixels:240).frame(width:geo.size.width,height:geo.size.height)
                    }
                }else{
                    Image(systemName:item.medium == .image ? "photo":"film")
                        .font(.title2).foregroundStyle(iris).frame(maxWidth:.infinity,maxHeight:.infinity).background(soft)
                }
            }.frame(width:78,height:58).clipShape(RoundedRectangle(cornerRadius:8))
            VStack(alignment:.leading,spacing:6){
                HStack(spacing:6){
                    Text(item.kind).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    Label(item.badge,systemImage:item.phase.symbol).font(.caption.weight(.medium)).foregroundStyle(tint)
                }
                Text(item.title).font(.system(size:14,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing:6) {
                    Text(item.date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    if case .job(let p,let live)=item,(live || p.completed),let gauge=ShotGauge(p,sample:sample) {
                        TaskMeter(value:gauge.percent,total:100,tint:tint,height:4).frame(maxWidth:68)
                        Text(gauge.label).foregroundStyle(tint)
                    }else if item.phase != .finished {
                        TaskMeter(value:item.count.ready,total:item.count.total,tint:tint,height:4).frame(maxWidth:68)
                        Text("\(item.count.ready)/\(item.count.total)").foregroundStyle(tint)
                    }else{
                        Text(item.medium == .image ? "图片":"\(item.count.total) 镜").foregroundStyle(.secondary)
                    }
                }.font(.caption.monospacedDigit()).lineLimit(1)
            }
        }.padding(13).background(selected ? iris.opacity(0.15):(hover ? soft:surface),in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(selected ? iris.opacity(0.84):Color.clear,lineWidth:1.5))
            .contentShape(Rectangle()).help(item.title).onHover{hover=$0}
    }
}

private struct TaskInspector:View {
    let entry:TaskEntry
    let link:ResourceLink?
    @ObservedObject var director:Director
    @ObservedObject var s:Studio
    @ObservedObject var feed:FilmFeed
    @ObservedObject var posts:PublisherStore
    @Binding var editSource:ShotSource?
    @Binding var retry:Project?
    @Binding var confirm:Bool
    @Binding var removal:TaskRemoval?
    @State private var playing:URL?
    private var tint:Color {entry.phase.color}
    private var sending:Bool {s.busy || s.active != nil || s.preparingJob != nil}
    private var source:ShotSource? {
        switch entry {
        case .job(let p,_):return ShotSource(p)
        case .batch(let film,_):return film.done ? s.archivedSource(film.folder):nil
        }
    }
    var body:some View {
        GeometryReader { box in
            let media=entry.preview
            let result=entry.output
            VStack(spacing:0){
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        header
                        switch entry {
                        case .job(let p,let live):progress(p,live:live)
                        case .batch(let f,let stale):batchProgress(f,stale:stale)
                        }
                        if let result,!result.available {
                            Label("原文件已移动或缺失，请在作品目录核对。",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        if let media {
                            preview(media)
                                .frame(height:max(154,min((box.size.width-40)*9/16,(box.size.height-70)*0.45)))
                                .clipShape(RoundedRectangle(cornerRadius:12))
                        }
                        switch entry {
                        case .job(let p,_):jobInfo(p)
                        case .batch(let film,let stale):batchInfo(film,stale:stale)
                        }
                    }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
                }
                Divider()
                actions(result?.available==true ? result:nil)
                    .padding(.horizontal,18).padding(.vertical,14)
            }.background(surface,in:RoundedRectangle(cornerRadius:16)).clipShape(RoundedRectangle(cornerRadius:16))
        }
    }
    private var header:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:10){
                Label(entry.badge,systemImage:entry.phase.symbol).font(.callout.bold())
                    .foregroundStyle(tint).padding(.horizontal,9).padding(.vertical,5)
                    .background(tint.opacity(0.11),in:Capsule())
                Text(entry.kind).foregroundStyle(.secondary)
                if let link {
                    Button{director.resources=link}label:{Label("项目资源",systemImage:"film.stack")}
                        .foregroundStyle(iris).buttonStyle(.plain).help("打开该镜头所属的集或章节")
                }
                Spacer()
                Text(entry.date.formatted(date:.abbreviated,time:.shortened)).monospacedDigit().foregroundStyle(.secondary)
            }.font(.callout)
            Text(entry.title).font(.system(size:19,weight:.semibold))
                .lineLimit(2).fixedSize(horizontal:false,vertical:true).help(entry.title).textSelection(.enabled)
            Group {
                switch entry {
                case .job(let p,_):
                    Text(p.formatLabel+"   ·   "+(p.png==true ? "\(p.shots.count) 张":"\(p.shots.count) 镜")+(p.api==nil && p.png != true ? " · \(p.totalSeconds) 秒":"")+"   ·   "+p.prefix)
                case .batch(let f,_):
                    Text("\(f.height)p   ·   \(f.seconds) 秒   ·   \(f.total) 镜")
                }
            }.font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
    private func preview(_ asset:ExhibitAsset)->some View {
        ZStack(alignment:.topLeading) {
            if asset.video && playing==asset.url {
                GalleryPlayer(url:asset.url,playOnOpen:true).id(asset.url)
            }else{
                Button {
                    if asset.video {playing=asset.url}
                    else {NSWorkspace.shared.activateFileViewerSelecting([asset.url])}
                }label:{
                    GalleryImage(file:asset,pixels:1440).overlay{
                        if asset.video {
                            Image(systemName:"play.fill").font(.system(size:22)).foregroundStyle(.white)
                                .padding(16).background(Color.black.opacity(0.56),in:Circle())
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(asset.video ? "静音播放":"在访达中定位图片")
                Text(asset.label).font(.caption.bold()).foregroundStyle(.white)
                    .padding(.horizontal,9).padding(.vertical,5).background(.black.opacity(0.58),in:Capsule()).padding(10)
                    .allowsHitTesting(false)
            }
        }
    }
    @ViewBuilder private func progress(_ p:Project,live:Bool)->some View {
        let gauge=ShotGauge(p,sample:s.sampling)
        if p.completed,let gauge {ShotGaugePanel(gauge:gauge,batch:nil)}
        if !p.completed {
            VStack(alignment:.leading,spacing:9) {
                HStack(alignment:.firstTextBaseline){
                    Text(live ? s.status:resumeNote(p)).font(.callout.weight(.medium))
                        .foregroundStyle(tint).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:10)
                    if !live || gauge == nil {
                        Text((p.revision == nil ? "已下载 ":"已就绪 ")+"\(p.cursor) / \(p.shots.count)")
                        .font(.callout.monospacedDigit()).fixedSize()
                    }
                }
                if live,let gauge {
                    ShotGaugePanel(gauge:gauge,batch:s.shotBatch)
                }else if live,let sample=s.sampling,sample.receipt==p.receipt {
                    ProgressView("本镜采样 "+String(sample.percent)+"%",value:Double(sample.value),total:Double(sample.total)).tint(iris)
                }else if live && p.shots.count==1 && p.cursor==0 {
                    ProgressView().progressViewStyle(.linear).tint(iris)
                }else{
                    TaskMeter(value:p.cursor,total:p.shots.count,tint:tint)
                }
                if live {
                    HStack {
                        Text(p.workflowLine).lineLimit(2).help(p.workflowLine)
                        if let plan=p.dispatchInfo {Text(plan.reason).lineLimit(1).help(plan.detail)}
                        Spacer()
                        if let start=s.phaseStart {
                            Text("本阶段")
                            Text(start,style:.timer).monospacedDigit().frame(width:72,alignment:.leading)
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        if let repair=p.qcRepair {
            Text(repair.heading+" · "+repair.suggestion).font(.callout).foregroundStyle(iris)
        }
        if let rev=p.revision {Text(rev.summary+" · "+(p.cuts?.cutDuration ?? "")).font(.callout).foregroundStyle(iris)}
    }
    private func resumeNote(_ p:Project)->String {
        if p.receipt != nil {
            let name=p.png==true ? "图片":(p.cursor<p.shots.count ? "第 \(p.cursor+1) 镜":"本任务")
            return name+"已有任务号，请先核对云端结果。"
        }
        if p.cursor==p.shots.count {return "素材已就绪，等待本机完成处理。"}
        return "上次记录 · "+p.status
    }
    private func section<Content:View>(_ title:String,_ symbol:String,@ViewBuilder content:@escaping ()->Content)->some View {
        VStack(spacing:13){
            Divider()
            DisclosureGroup {
                content().frame(maxWidth:.infinity,alignment:.leading).padding(.top,9)
            }label:{
                Label(title,systemImage:symbol).font(.system(size:13,weight:.medium))
            }.tint(ink.opacity(0.7))
        }
    }
    @ViewBuilder private func jobInfo(_ p:Project)->some View {
        section("工作流与任务记录","point.3.connected.trianglepath.dotted") {
            VStack(alignment:.leading,spacing:10) {
                WorkflowInfo(project:p)
                Text("保存状态　"+p.status).foregroundStyle(.secondary)
                Text("本机编号　"+p.id.uuidString)
                if let id=p.receipt {
                    Text("云端任务号　"+id)
                    if entry.phase == .attention {
                        Text("确认云端失败或未受理后，才使用“更多”里的重做。")
                            .foregroundStyle(tint)
                    }
                }
            }.textSelection(.enabled).font(.callout).fixedSize(horizontal:false,vertical:true)
        }
        section("创作需求与提示词","text.alignleft") {
            LazyVStack(alignment:.leading,spacing:10){
                if let goal=p.creationGoal,!goal.clean.isEmpty {Text(goal).fontWeight(.medium)}
                TaskPrompts(p:p)
            }.font(.callout).textSelection(.enabled)
        }
        if let assets=p.storyAssets,!assets.context.isEmpty {
            section("角色、场景与道具","person.2"){Text(assets.context).textSelection(.enabled)}
        }
        if let stages=p.stages,!stages.isEmpty {
            section("分阶段耗时","clock"){Text(stages).font(.callout.monospacedDigit()).textSelection(.enabled)}
        }
    }
    private func batchProgress(_ f:FilmSnapshot,stale:Bool)->some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text(stale ? "监控未更新 · 上次记录为 "+f.phase:f.phase).foregroundStyle(tint)
                Spacer()
                if f.shot != nil && !stale && f.alive && !f.warn {
                    Text("本镜")
                    Text(Date(timeIntervalSince1970:f.last),style:.timer).monospacedDigit().frame(width:76,alignment:.leading)
                }
                Button{feed.read()}label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.plain).help("重新读取本机进度")
            }
            HStack(spacing:12){
                stage("定妆图",f.actors,f.roles)
                stage("分镜图",f.boards,f.total)
                stage("片段",f.videos,f.total)
                stage("合成",f.done ? 1:0,1)
            }
            if let detail=feed.detail {Text(detail).fixedSize(horizontal:false,vertical:true)}
            if f.alive && !stale && !f.done {
                Text("每 5 秒读取后台记录，计时含排队、生成和下载。").font(.caption).foregroundStyle(.secondary)
            }
        }.font(.callout)
    }
    private func stage(_ title:String,_ value:Int,_ total:Int)->some View {
        VStack(alignment:.leading,spacing:6){
            Text("\(title)  \(value)/\(total)").font(.caption.monospacedDigit())
            TaskMeter(value:value,total:total,tint:value==total ? TaskPhase.finished.color:iris)
        }.frame(maxWidth:.infinity)
    }
    private func batchInfo(_ f:FilmSnapshot,stale:Bool)->some View {
        section("优云状态与后台日志","terminal"){
            VStack(alignment:.leading,spacing:9){
                Text("后台记录  "+Date(timeIntervalSince1970:f.stamp).formatted())
                Text("优云  "+(f.outdated(feed.now) ? "待核实":f.power))
                if f.checked>0 {Text("上次查询  "+Date(timeIntervalSince1970:f.checked).formatted())}
                if !stale && !f.outdated(feed.now),let estimate=f.estimate {
                    Text(estimate+" · 以优云账单为准")
                }
                if f.alive && !stale {Text("独立批次 · 完成后空闲 30 分钟关机")}
                Text(f.events.joined(separator:"\n")).textSelection(.enabled)
            }.font(.callout.monospacedDigit())
        }
    }

    private func actions(_ file:ExhibitAsset?)->some View {
        HStack(spacing:12) {
            Button{NSWorkspace.shared.open(entry.folder)}label:{Label("作品目录",systemImage:"folder")}
                .buttonStyle(.plain).foregroundStyle(ink)
            if entry.removable {
                Button(role:.destructive){removal=TaskRemoval([entry])}label:{Image(systemName:"trash")}
                    .buttonStyle(.plain).foregroundStyle(.red).help("删除任务记录").accessibilityLabel("删除任务记录")
            }
            Menu("更多"){
                if let file {
                    Button(file.video ? "定位成片":"定位图片"){NSWorkspace.shared.activateFileViewerSelecting([file.url])}
                }
                if case .job(let p,_)=entry {
                    if let format=p.stillFormat {
                        Button("用提示词再画"){s.mode="文生图";s.editing=false;s.stillFormat=format;s.stillPrompt=p.shots.first ?? "";s.tab=0}.disabled(sending)
                        if let file {
                            Button("用作角色参考"){useImage(file,"参考图视频")}.disabled(sending)
                        }
                    }
                    if p.api==nil {Button("用这组分镜再创作"){s.reuseShots(p)}.disabled(sending)}
                    if let id=p.receipt {
                        Button("复制云端任务号"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(id,forType:.string)}
                        if entry.phase == .attention {
                            Divider()
                            Button("已确认失败，重做…"){retry=p}.disabled(sending || !s.ready)
                        }
                    }
                }else if case .batch(let f,_)=entry,f.preview>0 {
                    Button("定位分镜图"){NSWorkspace.shared.activateFileViewerSelecting([f.still])}
                }
                Button("复制任务名称"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(entry.title,forType:.string)}
            }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.secondary)
            Spacer(minLength:4)
            if let file {
                Button("去发布"){
                    let description:String
                    if case .job(let p,_)=entry {description=p.adaptation ?? p.shots.joined(separator:"\n")}
                    else {description=entry.title}
                    posts.use([file.url],movie:file.video,description:description);s.tab=3
                }.controlSize(.large).disabled(posts.busy)
            }
            if let source {
                if entry.phase == .finished {
                    Button("编辑分镜与合成"){editSource=source}.solid().disabled(sending)
                }else if entry.phase == .attention {
                    Button("编辑已有片段"){editSource=source}.controlSize(.large).disabled(sending)
                }
            }
            if case .job(let p,let live)=entry {
                if p.completed {
                    if let file,p.stillFormat != nil {
                        Button("用作视频首帧"){useImage(file,"首帧视频")}.solid().disabled(sending)
                    }
                }else if live {
                    if s.active?.id==p.id {
                        Button(s.pause ? "暂停中":"暂停后续提交"){s.pause=true}.solid().disabled(s.pause)
                    }
                }else{
                    resume(p).solid().disabled(sending)
                }
            }
        }.lineLimit(1)
    }
    private func useImage(_ file:ExhibitAsset,_ mode:String) {
        s.mode=mode;s.image=file.url;s.editing=false;s.tab=0
    }
    @ViewBuilder private func resume(_ p:Project)->some View {
        if s.ready {
            Button("核对并继续"){s.perform(stage:"恢复任务",production:true){try await s.launch(p)}}
        }else if s.managed && p.cloudID==s.boundID {
            Button("连接并继续…"){s.pending=p;confirm=true}
        }else{
            Button("去连接"){s.tab=2}
        }
    }
}

// A task is a receipt. A concern belongs to a shot and can span many attempts.
// Keep both identities even when a job finishes, is hidden, or has several takes.
struct TaskConcerns {
    struct Item:Identifiable {
        let concern:ShotConcern,bookID:UUID
        let episode:Int,shot:Int,scene:String,assetNames:[String],jobs:Set<UUID>
        var id:UUID {concern.id}
        var code:String {"\(episode+1)-\(shot+1)"}
        func matches(_ query:String)->Bool {
            let key=query.clean
            if key.isEmpty {return true}
            if key.range(of:"^[0-9]+[-－][0-9]+$",options:.regularExpression) != nil {
                return code==key.replacingOccurrences(of:"－",with:"-")
            }
            let text=[code,concern.location,concern.reason,concern.action,concern.group.rawValue]+assetNames
            return text.contains{$0.localizedCaseInsensitiveContains(key)}
                || jobs.contains{$0.uuidString.localizedCaseInsensitiveContains(key)}
        }
        func linked(_ entry:TaskEntry)->Bool {
            guard case .job(let job,_)=entry else{return false}
            return jobs.contains(job.id) || (job.flowProject==bookID && job.guideRecipe?.target==id)
        }
    }
    let items:[Item]
    var rows:[ShotConcern]{items.map(\.concern)}
    var waiting:Int {items.filter{$0.concern.waiting}.count}
    init(_ book:Drama) {
        let rows=ShotConcern.collect(book)
        let assets=Dictionary(book.art.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        items=rows.compactMap { row in
            guard let e=book.parts.firstIndex(where:{$0.id==row.part}),
                  let i=book.parts[e].shots.firstIndex(where:{$0.id==row.id}) else{return nil}
            let reel=book.parts[e].shots[i]
            let refs=row.assets.compactMap{assets[$0]}
            let jobs=Set(reel.relatedJobs+refs.compactMap(\.pendingImage))
            return Item(concern:row,bookID:book.id,episode:e,shot:i,scene:reel.scene,assetNames:refs.map(\.name),jobs:jobs)
        }
    }
    struct Filter {
        var chapter:UUID?
        var group:ShotConcern.Group?
        var query=""
        var active:Bool {chapter != nil || group != nil || !query.clean.isEmpty}
        func results(_ list:[Item])->[Item] {
            list.filter{ item in
                (chapter==nil || item.concern.part==chapter)
                    && (group==nil || item.concern.group==group)
                    && item.matches(query)
            }
        }
    }
}

private struct IssueDesk:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let issues:TaskConcerns
    let tasks:[TaskEntry]
    @Binding var filter:TaskConcerns.Filter
    @Binding var selected:UUID?
    let showJob:(String)->Void
    let showTasks:()->Void
    @State private var trial:TrialSelection?
    private var canLocate:Bool {s.taskIssueBook==d.book.id}
    private let gold=TaskPhase.attention.color
    private func locate(_ item:TaskConcerns.Item,asset:UUID?=nil,previous:Bool=false) {
        let row=item.concern
        guard canLocate,s.taskIssueBook==d.book.id,
              let e=d.book.parts.firstIndex(where:{$0.id==row.part}),
              let i=d.book.parts[e].shots.firstIndex(where:{$0.id==row.id}),
              asset.map({id in d.book.art.contains{$0.id==id}}) ?? true else{return}
        let target:(Int,Int)
        if previous {
            guard asset==nil,let prior=d.book.previousIndex(e,i) else{return}
            target=prior
        }else{target=(e,i)}
        d.browse(target.0,target.1,whileWorking:d.queueing(s));d.locateAsset=asset;d.step=asset==nil ? 2:1
        s.tab=5
    }
    private func reset(){filter=TaskConcerns.Filter();selected=nil}
    var body:some View {
        let visible=filter.results(issues.items)
        let current=visible.first{$0.id==selected} ?? visible.first
        VStack(alignment:.leading,spacing:10) {
            if !issues.items.isEmpty {
                controls(visible)
                if let current {
                    GeometryReader{box in
                        HStack(alignment:.top,spacing:14) {
                            issueList(visible,current.id).frame(width:min(420,max(270,box.size.width*0.35)))
                            inspector(current).id(current.id)
                        }
                    }
                }else {
                    empty("没有符合筛选条件的镜头",button:"清除筛选",action:reset)
                }
            }else {
                empty("当前项目没有待处理的分镜问题",button:"查看任务记录",action:showTasks)
            }
        }.sheet(item:$trial){TrialSheet(d:d,s:s,plan:$0)}
    }
    private func empty(_ text:String,button:String,action:@escaping ()->Void)->some View {
        VStack(spacing:14) {
            Image(systemName:issues.items.isEmpty ? "checkmark.circle":"magnifyingglass")
                .font(.system(size:32)).foregroundStyle(aqua)
            Text(text).font(.title3.bold())
            Button(button,action:action)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(surface,in:RoundedRectangle(cornerRadius:14))
    }
    private func controls(_ visible:[TaskConcerns.Item])->some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:10) {
                Text(d.book.title).lineLimit(1).font(.headline).help(d.book.title)
                Text("需处理 \(issues.items.count-issues.waiting) · 等待上游 \(issues.waiting)").foregroundStyle(.secondary)
                Spacer(minLength:4)
                GuideReviewButton(d:d,s:s,rows:visible.map(\.concern))
                Button("选择试修…"){trial=TrialSelection(d.book,visible.map(\.concern).filter{$0.group != .join})}
                    .disabled(!visible.contains{!$0.concern.waiting && $0.concern.group != .join})
                    .help("只从当前筛选结果选择，每镜最多一版，确认后才提交")
                BulkConcernRepairButton(d:d,s:s,rows:issues.rows,label:"全项目修复并续拍 · \(issues.items.count) 镜…")
                    .disabled(filter.active)
                    .help(filter.active ? "清除筛选后可处理全项目。仅修复筛选中的镜头，请用选择试修。":"先核对范围和费用，再开始修复")
            }.monospacedDigit()
            HStack(spacing:8) {
                Picker("集数",selection:$filter.chapter) {
                    Text("全部集").tag(UUID?.none)
                    ForEach(d.book.parts.indices,id:\.self){e in
                        let id=d.book.parts[e].id
                        let n=issues.items.filter{$0.concern.part==id}.count
                        if n>0 || id==filter.chapter {Text("第 \(e+1) 集 · \(n)").tag(Optional(id))}
                    }
                }.labelsHidden().frame(width:122)
                Picker("原因",selection:$filter.group) {
                    Text("全部原因").tag(ShotConcern.Group?.none)
                    ForEach(ShotConcern.Group.order,id:\.self){g in
                        let count=issues.items.filter{$0.concern.group==g && (filter.chapter==nil || filter.chapter==$0.concern.part)}.count
                        if count>0 || filter.group==g {Text(g.rawValue+" · "+String(count)).tag(Optional(g))}
                    }
                }.labelsHidden().frame(width:162)
                HStack {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜镜号、场景、资产或原因，如 2-5",text:$filter.query).textFieldStyle(.plain)
                }.padding(.horizontal,10).frame(height:30).background(soft,in:RoundedRectangle(cornerRadius:8))
                Text("\(visible.count) 镜").foregroundStyle(.secondary).monospacedDigit()
                Button("清除筛选",action:reset).disabled(!filter.active)
            }
        }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:14))
    }
    private func issueList(_ items:[TaskConcerns.Item],_ current:UUID)->some View {
        ScrollViewReader {proxy in
            ScrollView {
                LazyVStack(spacing:8) {
                    ForEach(items){item in
                        issueCard(item,item.id==current).id(item.id)
                    }
                }.padding(2)
            }.onChange(of:current,initial:true){old,id in
                if old==id || id != selected {proxy.scrollTo(id,anchor:.center)}
            }
        }
    }
    private func issueCard(_ item:TaskConcerns.Item,_ active:Bool)->some View {
        let row=item.concern
        let color:Color=row.waiting ? .secondary:(row.group == .resumable ? aqua:gold)
        return Button{selected=item.id}label:{
            VStack(alignment:.leading,spacing:7) {
                HStack {
                    Text(item.code).font(.headline.monospacedDigit()).foregroundStyle(active ? iris:ink)
                    Text(row.group.rawValue).font(.caption.bold()).foregroundStyle(color)
                    Spacer()
                    if !item.assetNames.isEmpty {Label(String(item.assetNames.count),systemImage:"photo").font(.caption)}
                }
                Text(item.scene).fontWeight(.medium).lineLimit(1)
                Text(row.reason).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }.padding(13).frame(maxWidth:.infinity,alignment:.leading)
                .background(active ? iris.opacity(0.14):surface,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).stroke(active ? iris:ink.opacity(0.06),lineWidth:active ? 1.5:1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(row.reason).accessibilityLabel(row.location+" · "+row.group.rawValue)
            .accessibilityAddTraits(active ? .isSelected:[])
    }
    private func inspector(_ item:TaskConcerns.Item)->some View {
        let row=item.concern
        let related=tasks.filter(item.linked)
        return ScrollView {
            VStack(alignment:.leading,spacing:12) {
                VStack(alignment:.leading,spacing:8) {
                    HStack(spacing:8){
                        Label(row.group.rawValue,systemImage:row.waiting ? "clock":"wrench.and.screwdriver").foregroundStyle(row.waiting ? ink:gold).bold()
                        Spacer()
                        if row.waiting {
                            if let previous=d.book.previousIndex(item.episode,item.shot),
                               let parent=issues.items.first(where:{$0.episode==previous.0 && $0.shot==previous.1}),
                               row.reason.hasPrefix("等待接镜") {
                                Button("查看上游 · "+parent.code){reset();selected=parent.id}
                            }
                        }else if row.group == .join {
                            Button(d.queueing(s) ? "排队复核接镜":"仅复核接镜"){
                                guard d.book.id==item.bookID,d.book.parts.indices.contains(item.episode),
                                      d.book.parts[item.episode].shots.indices.contains(item.shot),
                                      d.book.parts[item.episode].shots[item.shot].id==row.id,
                                      d.book.joinChanged(item.episode,item.shot) else{return}
                                do {try d.productionLine.submit(.inspect(SingleCapture(d.book,item.episode,item.shot)),d,s)}
                                catch {d.failure=error.localizedDescription}
                            }.solid().disabled(d.productionLine.contains(row.id))
                                .help("只发送参考图和接镜抽帧复核，不生成视频。")
                        }else{
                            Button(d.queueing(s) ? "排队试修此镜…":"试修此镜…"){trial=TrialSelection(d.book,[row])}.solid().disabled(d.productionLine.contains(row.id))
                        }
                    }
                    if let plan=d.book.rehearsed(item.episode,item.shot) {
                        Label("动作预演 · "+plan.summary,systemImage:"figure.walk")
                            .font(.callout).foregroundStyle(aqua).fixedSize(horizontal:false,vertical:true)
                    }
                    if row.group == .frame && !row.waiting {
                        HStack {
                            GuideReviewButton(d:d,s:s,rows:[row],single:true)
                            if let prior=d.book.previousIndex(item.episode,item.shot) {
                                Button("定位前镜 · \(prior.0+1)-\(prior.1+1)") {
                                    locate(item,previous:true)
                                }.disabled(!canLocate)
                            }
                        }
                    }
                    Text(row.action.clean.isEmpty ? ShotConcern.groupHint(row.group):row.action)
                        .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        .help(ShotConcern.groupHint(row.group))
                    if d.queueing(s) {Text("可继续定位、查看和排队。轮到时重新核对版本，已变化的任务会跳过。").font(.caption).foregroundStyle(gold)}
                }.padding(14).background(soft,in:RoundedRectangle(cornerRadius:12))
                ConcernEvidence(d:d,s:s,item:item).id(item.id)
                ConcernRow(d:d,s:s,row:row,canLocate:canLocate,locateShot:{locate(item)},locateAsset:{locate(item,asset:$0)})
                if !related.isEmpty {
                    VStack(alignment:.leading,spacing:8) {
                        Text("关联任务 · \(related.count)").font(.headline)
                        ForEach(related){entry in
                            Button{showJob(entry.id)}label:{
                                HStack(spacing:8) {
                                    Text(entry.badge).foregroundStyle(entry.phase.color)
                                    Text(entry.title).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(entry.date,format:.dateTime.month().day().hour().minute()).font(.caption.monospacedDigit())
                                    Image(systemName:"chevron.right")
                                }.padding(.vertical,5).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(entry.title)
                        }
                    }.padding(14).background(surface,in:RoundedRectangle(cornerRadius:12))
                }
                DisclosureGroup("查看全剧质检通过率") {
                    let rates=LearningLoop.acceptance(d.book)
                    ForEach([false,true],id:\.self){video in
                        let m=video ? rates.video:rates.guides
                        Label(m.label(video ? "视频":"引导帧"),systemImage:m.meetsTarget ? "checkmark.circle":"chart.bar")
                    }
                    Text("按每镜各阶段最近一次明确结果统计，含历史版本，复用复检不重复计数。").font(.caption).foregroundStyle(.secondary)
                }.padding(12)
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
}

private struct GuideReviewButton:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let rows:[ShotConcern]
    var single=false
    @State private var selection=[ProductionOrder]()
    @State private var issue=""
    @State private var confirm=false
    var body:some View {
        let ids=ShotConcern.guideIDs(rows,d.book)
        let free=ids.filter{!d.productionLine.contains($0)}
        if !ids.isEmpty {
            Button(free.isEmpty ? "引导帧已在队列":(d.queueing(s) ? "排队 · ":"")+(single ? "仅修本镜引导帧…":"仅修引导帧 · \(free.count) 镜…")){
                selection=d.book.parts.enumerated().flatMap{e,part in
                    part.shots.indices.compactMap{i -> ProductionOrder? in
                        guard free.contains(part.shots[i].id) else{return nil}
                        let shot=SingleCapture(d.book,e,i)
                        return ProductionOrder(d.book,.work(.guides(shot,d.book.frameScope(e,i))))
                    }
                }
                confirm=true
            }.controlSize(.small).disabled(free.isEmpty)
            .alert("未加入队列",isPresented:Binding(get:{!issue.isEmpty},set:{if !$0{issue=""}})){Button("知道了"){}}message:{Text(issue)}
            .help("逐镜修复和复核引导帧，保留原片，不提交视频")
            .alert("仅处理 \(selection.count) 镜的引导帧？",isPresented:$confirm){
                Button("取消",role:.cancel){}
                Button("开始引导帧复核"){
                    do {try d.productionLine.enqueue(selection,d,s)}
                    catch {issue=error.localizedDescription}
                }
            }message:{
                Text("按筛选范围逐镜复核。先复用已有结果，必要时调用千问重绘，每镜额外纠偏最多 \(d.singleRepairLimit) 次。独立镜头可继续。可能启动优云并产生费用，本次不拍视频。")
            }
        }
    }
}
