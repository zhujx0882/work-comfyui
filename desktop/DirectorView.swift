import SwiftUI
import UniformTypeIdentifiers

import ImageIO

struct AssetQualityPicker:View {
    let label:String
    @Binding var quality:AssetQuality
    var body:some View {
        HStack(spacing:8){
            Text(label).font(.callout.bold())
            Picker("资产图清晰度",selection:$quality){
                ForEach(AssetQuality.allCases,id:\.self){q in Text(q.rawValue).tag(q)}
            }.labelsHidden().pickerStyle(.segmented).frame(width:124)
        }.help(quality.summary+"。仅用于新生成的资产图，不改变视频尺寸。")
    }
}
private struct AssetPixels:View {
    let url:URL
    let quality:AssetQuality
    @State private var shortSide=0
    @State private var size=""
    var body:some View {
        Text(size+(shortSide>0 && shortSide<quality.shortSide ? " · 低于所选档位":""))
            .font(.caption.monospacedDigit()).foregroundStyle(shortSide<quality.shortSide ? Color.orange:Color.secondary)
            .task(id:url){
                let file=url
                let pixels=await Task.detached(priority:.utility){()->[Int] in
                    guard let source=CGImageSourceCreateWithURL(file as CFURL,nil),
                          let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                          let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int else{return []}
                    return [w,h]
                }.value
                guard !Task.isCancelled else{return}
                shortSide=pixels.min() ?? 0
                size=pixels.isEmpty ? "尺寸未知":pixels.map(String.init).joined(separator:" × ")
            }
    }
}

struct AssetSettings:View {
    @ObservedObject var d:Director
    var vertical=false
    var body:some View {
        let layout=vertical ? AnyLayout(VStackLayout(alignment:.leading,spacing:8)):AnyLayout(HStackLayout(spacing:20))
        layout {
            AssetQualityPicker(label:"人物与造型",quality:$d.book.portraitQuality)
            AssetQualityPicker(label:"场景与道具",quality:$d.book.imageQuality)
        }
    }
}

@MainActor extension Director {
    var shootingRows:[(Int,Int)] {shootingRows(inspect:options.inspect)}
    func shootingRows(inspect:Bool)->[(Int,Int)] {
        let repair=inspect && options.repairs>0 && Recovery.shared.enabled
        if let ids=book.sceneSelection {
            let pending=book.work(0..<book.parts.count,repairing:repair).filter{ids.contains(book.parts[$0.0].shots[$0.1].id)}
            return Array(pending.prefix(trial ? 1:max(0,min(1200,book.limit))))
        }
        guard sceneOnly else{return Array(book.work(range,repairing:repair).prefix(trial ? 1:max(0,min(1200,book.limit))))}
        let e=episode
        guard book.parts.indices.contains(e),book.parts[e].shots.indices.contains(focus),book.parts[e].shots[focus].included else{return []}
        let selected=Set(book.group(e,focus))
        let pending=book.work(e..<(e+1),repairing:repair).filter{selected.contains($0.1)}
        return Array(pending.prefix(trial ? 1:max(0,min(1200,book.limit))))
    }
}

struct DirectorView:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    var posts:PublisherStore?=nil
    @Environment(\.studioLayout) private var layout
    @State private var jointOpen=false
    @State private var sciencePanel=false
    @State private var scienceConfirm=false
    @State private var automatic=false
    @State private var confirm=false
    @State private var reviewSelection:Bool?
    private var reviewBatch:Bool {
        reviewSelection ?? (d.options.inspect && s.selectedWriter?.kind == .vision)
    }
    private var selectedRows:[(Int,Int)] {d.shootingRows(inspect:reviewBatch)}
    @State private var burn=true
    @State private var separate=true
    @State private var versions=[Drama]()
    @State private var showVersions=false
    @State private var boundPreview:ExhibitAsset?
    @State private var afterPrompt:UUID?
    @State private var artID:UUID?
    @State private var editAsset:UUID?
    @State private var promptAsset:UUID?
    @State private var assetBatch=[ArtItem]()
    @State private var showLibrary=false
    @State private var todoOnly=false
    private var working:Bool {d.queueing(s)}
    private var e:Int {d.viewedEpisode}
    private func queueImages(_ items:[ArtItem],_ label:String)->some View {
        InlineOrder(d:d,s:s,line:d.productionLine,orders:items.map{ProductionOrder(d.book,.image($0))},label:label)
    }
    private var part:Chapter {d.book.parts[e]}
    private var group:String {d.book.long ? "章":"集"}
    private var assetDimensions:String {
        let a=d.book.portraitQuality.shortSide,b=d.book.imageQuality.shortSide
        return "人物与造型 \(a)×\(a*3/2)   场景 \(b*3/2)×\(b)   道具 \(b)×\(b)"
    }
    private var singleAssetNotice:String {
        guard let item=d.book.art.first(where:{$0.id==artID}) else{return ""}
        let label=d.book.quality(for:item.kind).format(item.kind).label
        let action=item.pendingImage==nil ? "将生成 1 张 "+d.book.drawingName+" 标准图 · \(label)。":"优先核对原任务。"
        let look=item.portraitAsset ? "\n"+d.book.portraitLabel(item):""
        return "「\(item.name)」由 \(uses(item)) 镜引用。\(action)可能启动优云并计费。新图更新共享绑定，原文件保留。"+look
    }
    private var batchAssetNotice:String {
        let names=assetBatch.map(\.name).joined(separator:"、")
        return "\(names)。共 \(assetBatch.count) 项，\(d.book.imageSummary)。优先核对已有任务。绑定后全剧共享，可能启动优云并计费。本次不生成视频。"
    }
    private var planned:Int {d.range.reduce(0){$0+d.book.parts[$1].shots.filter(\.included).count}}
    private var repairsIncluded:Bool {reviewBatch && d.options.repairs>0 && Recovery.shared.enabled}
    private var missing:Int {d.book.work(d.range,repairing:repairsIncluded).count}
    private var shotScope:String {
        let base=d.book.sceneSelection != nil ? "换风格选区":(d.sceneOnly ? "当前场次":"")
        if d.trial {return base+"试拍"}
        return base
    }
    private func note(_ text:String)->some View {Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)}
    private func checked(_ op:()throws->Void){
        do{try op()}catch{d.failure=error.localizedDescription}
    }
    private func pick(_ types:[UTType])->URL? {
        let panel=NSOpenPanel()
        panel.allowedContentTypes=types
        if types == [.plainText] {
            panel.title="导入剧本"
            panel.message="请选择 UTF-8 编码的 TXT 文件。导入后将新建项目，保留当前项目。"
            panel.prompt="导入剧本"
        }
        return panel.runModal() == .OK ? panel.url:nil
    }
    @State private var finderJump=UUID()
    @State private var finding=false
    @State private var scopeOpen=false
    @State private var tools=false
    @State private var kind="全部"
    @State private var artQuery=""
    @State private var artPending=false
    @State private var statusOpen=false
    private var scopeName:String {
        if !d.all {return "仅第 \(e+1) "+group}
        if d.range.count==d.book.parts.count {return "全部 \(d.range.count) "+group}
        return "第 \(d.range.lowerBound+1)–\(d.range.upperBound) "+group
    }
    private var scopePanel:some View {
        VStack(alignment:.leading,spacing:16){
            Text("批量制作范围").font(.title3.bold())
            Toggle("跨"+group+"处理",isOn:$d.all).toggleStyle(.switch)
            if d.all {
                Stepper("从第 \(d.range.lowerBound+1) "+group,value:$d.first,in:1...d.book.parts.count)
                    .onChange(of:d.first){_,v in if d.last>0 && d.last<v {d.last=v}}
                Picker("到",selection:$d.last){
                    Text("末"+group).tag(0)
                    ForEach(1...d.book.parts.count,id:\.self){n in Text("第 \(n) "+group).tag(n)}
                }.onChange(of:d.last){_,v in if v>0 && d.first>v {d.first=v}}
            }
            HStack{
                Button("选全部"){d.selectAllParts()}
                Spacer()
                Button("完成"){scopeOpen=false}.solid()
            }
        }.padding(20).frame(width:300)
    }
    private var header:some View {
        VStack(spacing:12){
            HStack(spacing:12){
            HStack(spacing:12){
                Menu {
                    Button("返回项目首页"){s.tab=6}
                    Button("快速成片"){checked{try d.newFilm("快速成片")}}
                    Button("新建短剧"){checked{try d.newFilm("连续短剧")}}
                    Button("新建科普"){checked{try d.newFilm("科普创作")}}
                    Button("新建长视频"){checked{try d.newFilm("长视频")}}
                    Divider()
                    ForEach(d.library){item in
                        Button(item.title+" · "+String(item.id.uuidString.prefix(5))){checked{try d.resumeProject(item)}}
                    }
                }label:{Label("项目",systemImage:"square.grid.2x2")}.frame(width:84).disabled(working)
                TextField("项目名称",text:$d.book.title).disabled(working).textFieldStyle(.plain).font(.title3.bold()).frame(minWidth:100,maxWidth:270)
                Image(systemName:d.saved ? "checkmark.circle":"pencil").foregroundStyle(d.saved ? aqua:iris).help(d.saved ? "已保存":"编辑中")
                Divider().frame(height:19)
                Menu {
                    ForEach(d.book.parts.indices,id:\.self){n in
                        Button("\(n+1) · "+d.book.parts[n].name){d.browse(n,0,whileWorking:working);tools=false}
                    }
                    Divider()
                    Button("添加"+group){
                        d.book.quick=false
                        d.book.parts.append(Chapter(name:"第 \(d.book.parts.count+1) "+group));d.focus=0;d.episode=d.book.parts.count-1
                    }.disabled(working)
                }label:{Text("\(e+1) / \(d.book.parts.count)  ·  "+part.name).lineLimit(1)}
                .frame(minWidth:145,maxWidth:270).help(part.name)
                Spacer(minLength:2)
                let pending=ShotConcern.collect(d.book).count
                if pending>0 {
                    Button{s.showTaskIssues(d.book.id)}label:{
                        Label("待处理 \(pending)",systemImage:"exclamationmark.circle.fill")
                            .font(.callout.bold()).lineLimit(1).fixedSize()
                            .foregroundStyle(TaskPhase.attention.color).padding(.horizontal,10).padding(.vertical,6)
                            .background(TaskPhase.attention.color.opacity(0.12),in:Capsule())
                    }.buttonStyle(.plain).help("在任务中心查看本项目的镜头问题、关联任务和修复操作")
                }
                Button{finding=true}label:{Label("快速定位   ⌘K",systemImage:"magnifyingglass").foregroundStyle(iris).padding(.horizontal,12).padding(.vertical,7).background(iris.opacity(0.12),in:Capsule())}.buttonStyle(.plain).keyboardShortcut("k")
                Button("项目资源"){d.resources=ResourceLink(d.book,e)}
                Button("历史版本"){checked{try d.save();versions=try DramaDB.list(d.book.id);showVersions=true}}.disabled(working)
            }
            OrderButton(d:d,s:s,line:d.productionLine)
            }
            let count=part.shots.filter(\.included).count
            let picture=d.book.pictureProgress(e..<(e+1))
            let writing=part.pendingWriting
            let story=writing?.failure != nil ? "草稿待处理":(part.script.clean.isEmpty ? "待导入剧本":"\(part.script.count) 字")
            let shots=count>0 ? "本"+group+" \(picture.count) / \(count) 镜"+(picture.reviewed ? "通过":"有素材"):(writing?.reels.isEmpty==false ? "分镜草稿":"待编排")
            if d.book.parts.count>1 {
                HStack(spacing:12){
                    Text("选"+group).font(.headline)
                    ScrollViewReader { reader in
                        ScrollView(.horizontal,showsIndicators:false){
                            HStack(spacing:8){
                                ForEach(d.book.parts.indices,id:\.self){n in
                                    let item=d.book.parts[n]
                                    Button {
                                        if n != e {
                                            d.browse(n,0,whileWorking:working);tools=false
                                        }
                                    }label:{
                                        HStack(spacing:8){
                                            Text("第 \(n+1) "+group).bold()
                                            Text("\(item.shots.count) 镜").font(.caption)
                                        }.padding(.horizontal,14).frame(height:31)
                                        .foregroundStyle(n==e ? Color.black:Color.primary)
                                        .background(n==e ? iris:Color.secondary.opacity(0.13),in:Capsule())
                                    }.buttonStyle(.plain).id(n).help(item.name)
                                }
                            }
                        }.onChange(of:e,initial:true){_,index in reader.scrollTo(index,anchor:.center)}
                    }
                }
            }
            CreationSteps(selection:$d.step,labels:[story,"全剧 \(d.book.art.count) 项",shots,"项目已导出 \(d.book.exports.count) 版"],blocked:writing?.failure != nil)
        }
    }
    private var heldShots:[(Int,Int,String)] {
        var list=[(Int,Int,String)]()
        for e in d.book.parts.indices {
            for (i,shot) in d.book.parts[e].shots.enumerated() where shot.included && shot.isHeldShot {
                list.append((e,i,ShotConcern.resumeStatus(shot.status)))
            }
        }
        return list
    }
    @ViewBuilder private var heldMenu:some View {
        let list=heldShots
        if !list.isEmpty {
            Menu("待处理 · \(list.count) 镜") {
                ForEach(list.indices,id:\.self){k in
                    let row=list[k]
                    Button("第 \(row.0+1) 集 · 第 \(row.1+1) 镜 · "+String(row.2.prefix(48))) {
                        d.browse(row.0,row.1,whileWorking:working);d.step=2
                    }
                }
            }.fixedSize().foregroundStyle(.orange)
            .help("点击定位。未通过的镜头不参与交付，依赖镜头等待续拍。")
        }
    }
    private var actionDock:some View {
        HStack(spacing:14){
            Button{scopeOpen.toggle()}label:{Label("范围 · "+scopeName,systemImage:"slider.horizontal.3")}
                .popover(isPresented:$scopeOpen){scopePanel}.disabled(working)
            if d.step==2 {
                Button("联合预检"){jointOpen=true}
                    .sheet(isPresented:$jointOpen){JointReviewPanel(s:s,d:d)}
                heldMenu
            }
            if d.step==2 && !shotScope.isEmpty {
                Text("本次拍摄 · "+shotScope).foregroundStyle(iris)
            }else if !d.all || d.range.contains(e) {
                if planned>0 {
                    let picture=d.book.pictureProgress(d.range)
                    Text((picture.reviewed ? "画面通过 ":"已有素材 ")+"\(picture.count)/\(planned) 镜").monospacedDigit().foregroundStyle(.secondary)
                        .help(picture.reviewed ? "统计当前选中、质检通过或人工验收的画面。未包含配音和剪辑验收。":"尚无画面质检记录，仅统计当前可用的候选片。")
                    ProgressView(value:Double(picture.count),total:Double(planned)).tint(aqua).frame(width:74)
                }
            }else {Text("当前"+group+"未选中").foregroundStyle(.orange)}
            Spacer(minLength:0)
            if working {
                Text(d.productionLine.paused ? "队列已暂停，可在顶部继续":s.status).lineLimit(1).help(s.status).foregroundStyle(iris)
                if d.step==2 && !part.shots.isEmpty {
                    let unshot=part.shots.indices.filter{part.shots[$0].included && part.shots[$0].takes.isEmpty && part.shots[$0].job==nil}
                    if !unshot.isEmpty {
                        InlineOrder(d:d,s:s,line:d.productionLine,orders:unshot.map{ProductionOrder(d.book,.video(SingleCapture(d.book,e,$0)))},label:"排队本"+group+"未拍镜头")
                    }
                }
                if s.directing || d.automated {Button("暂停后续"){d.stop=true;s.pause=true}}
                Button("任务中心"){s.tab=1}
            }else {
                if d.step==0 {
                    Button("DeepSeek 提取资产"){s.perform(stage:"资产提取"){try await d.extract(s)}}
                        .disabled(d.range.allSatisfy{d.book.parts[$0].script.clean.isEmpty})
                }else if d.step==1 {
                    Button("前往分镜"){d.step=2}
                }else if d.step==2 && !part.shots.isEmpty {
                    Button(tools ? "返回镜头":"拍摄设置"){tools.toggle()}
                }else if d.step==3 {
                    Button(tools ? "返回剪辑":"音轨与导出设置"){tools.toggle()}
                }
                if d.book.science != nil {
                    Button("科普工作台"){sciencePanel=true}
                    if d.book.science?.plans.values.first?.play != nil {Button("全自动成片…"){automatic=true}.solid()} else {Button("科普成片…"){scienceConfirm=true}.solid().disabled(d.book.science?.plans.isEmpty != false)}
                }else if d.step<2 {
                    Button("全自动成片…"){automatic=true}.solid()
                }else{
                    Button("全自动成片…"){automatic=true}
                    if d.step==2 {
                        let n=selectedRows.count
                        if repairsIncluded && n>0 && shotScope.isEmpty && missing>d.book.work(d.range).count {
                            Text("含质检返修").font(.callout).foregroundStyle(.orange)
                        }
                        Button("生成或续跑 · \(n) 镜…"){confirm=true}.solid().disabled(n==0 || (!d.trial && !(1...1200).contains(d.book.limit)))
                    }else{
                        Button("本机合成 · "+(d.all ? (separate ? "分开导出":"合集"):"当前"+group)){
                            let ranges=d.all && separate ? d.range.map{$0..<($0+1)}:[d.range]
                            s.perform(stage:"剪辑与导出"){try await d.deliver(ranges,burn:burn)}
                        }.solid().disabled(planned==0)
                    }
                }
            }
        }.padding(.horizontal,16).padding(.vertical,10).frame(minHeight:56)
         .background(surface,in:RoundedRectangle(cornerRadius:15))
    }
    private var content:some View {
        VStack(alignment:.leading,spacing:12){
            if !d.failure.isEmpty {Text(d.failure).foregroundStyle(.orange).textSelection(.enabled)}
            if !d.message.isEmpty || !d.cutProgress.isEmpty {
                let text=[d.message,d.cutProgress].filter{!$0.isEmpty}.joined(separator:" · ")
                Button{statusOpen.toggle()}label:{
                    HStack{Image(systemName:"info.circle");Text(text).lineLimit(statusOpen ? nil:1);Spacer();Image(systemName:statusOpen ? "chevron.up":"chevron.down")}
                }.buttonStyle(.plain).foregroundStyle(iris).help(text)
            }
            if d.step==0 && working {
                VStack(alignment:.leading,spacing:14) {
                    HStack {
                        Label(part.name,systemImage:"doc.text").font(.headline)
                        Spacer()
                        Text("制作中 · 仅浏览").foregroundStyle(.secondary)
                        Button("复制剧本"){copyPost(part.script)}.disabled(part.script.isEmpty)
                    }
                    Text(part.script.isEmpty ? "本集暂无剧本":part.script)
                        .textSelection(.enabled).lineSpacing(6).fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }.panel()
            }else if d.step==0 {info}
            else if d.step==1 {assets}
            else if d.step==2 {if part.shots.isEmpty || (tools && !working) {generate.disabled(working)}else{timeline}}
            else {delivery;if tools && !working {DisclosureGroup("原始镜头与精细调整"){timeline}}}
        }.padding(.vertical,5).padding(.horizontal,2)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            header
            if !s.busy,let receipt=d.boundNotice,receipt.current(d.book),let file=receipt.item.image {
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:4) {
                        Label(receipt.item.name+(d.book.lastCheck(receipt.item.id)?.adopted==true ? " · 已人工采用并绑定":" · 标准图质检通过，已绑定"),systemImage:"checkmark.circle.fill").bold().foregroundStyle(aqua)
                        Text(receipt.references(d.book)).lineLimit(2).help(receipt.references(d.book)).textSelection(.enabled)
                    }
                    Spacer()
                    Button("查看大图"){boundPreview=ExhibitAsset(url:file,label:receipt.item.name)}
                    Button("继续全自动成片…"){automatic=true}.solid().help("先核对范围与费用，确认后才提交")
                    Button{d.boundNotice=nil}label:{Image(systemName:"xmark")}.help("收起")
                }.padding(12).background(aqua.opacity(0.09),in:RoundedRectangle(cornerRadius:12))
            }
            ScrollView{content.frame(maxWidth:.infinity,alignment:.leading)}
                .id([finderJump.uuidString,d.book.id.uuidString,part.id.uuidString,String(d.step),String(tools),editAsset?.uuidString ?? "",String(showLibrary)])
            actionDock
        }.padding(.horizontal,10).padding(.vertical,5)
        .onChange(of:d.step){_,_ in tools=false}
        .onChange(of:working,initial:true){_,busy in
            if busy {tools=false}
            else if d.browsing != nil {d.settleBrowsing()}
        }
        .onChange(of:part.id){_,_ in tools=false;editAsset=nil;artQuery="";kind="全部";artPending=false}
        .sheet(isPresented:$finding){
            CreationFinder(d:d,s:s){e,i,id in
                tools=false
                if let id {showLibrary=true;editAsset=id;d.step=1}
                else {d.browse(e,i ?? 0,whileWorking:working);d.step=i==nil ? 0:2}
                finding=false;finderJump=UUID()
            }
        }.textFieldStyle(.roundedBorder)
        .onChange(of:d.editBlockedAsset,initial:true){_,id in
            guard let id,d.step==1 else{return}
            showLibrary=true;todoOnly=false;editAsset=id;promptAsset=id;d.editBlockedAsset=nil
        }
        .onChange(of:d.resumeBlockedAsset,initial:true){_,id in
            guard let id,d.step==2 else{return}
            d.resumeBlockedAsset=nil
            guard !s.busy,!selectedRows.isEmpty,d.book.wholeLibrary,d.book.libraryStandards.contains(where:{$0.id==id}),
                  d.trial || (1...1200).contains(d.book.limit) else {
                s.error="请先核对拍摄范围、待拍镜头与生成上限。";return
            }
            confirm=true
        }
        .onChange(of:d.locateAsset,initial:true){_,id in
            guard let id else{return}
            d.step=1
            showLibrary=true;todoOnly=false;artQuery="";kind="全部";artPending=false
            editAsset=id;finderJump=UUID();d.locateAsset=nil
        }
        .onChange(of:d.openPromptAsset,initial:true){_,id in
            guard let id else{return}
            d.step=1
            showLibrary=true;todoOnly=false;artQuery="";kind="全部";artPending=false
            editAsset=id;promptAsset=id;finderJump=UUID();d.openPromptAsset=nil
        }
        .sheet(isPresented:$sciencePanel){SciencePanel(d:d,s:s)}
        .alert("制作所选科普分集？",isPresented:$scienceConfirm){
            Button("取消",role:.cancel){}
            Button("确认制作"){
                let scope=d.range
                s.perform(stage:"科普成片",production:true){try await d.makeScience(s,scope:scope)}
            }
        }message:{
            Text("范围共 \(d.range.count) 集。内置首季使用本地图解和固定旁白。涉及绘图、H3、云配音或缺图时可能开机计费。已完成镜头按版本复用，逐集导出，不会自动发布。")
        }
        .sheet(item:$boundPreview){file in AssetImagePreview(file:file)}
        .sheet(isPresented:$automatic){
            VStack {
                HStack {
                    Text(d.book.title).font(.headline).lineLimit(1)
                    Spacer()
                    Button("返回编辑"){automatic=false}.keyboardShortcut(.cancelAction)
                }
                ScrollView {AutomaticPanel(d:d,s:s)}
            }.padding(18).frame(width:810,height:540).background(graphite).tint(iris)
             .onChange(of:s.busy){_,busy in if busy {automatic=false}}
        }
        .alert("确认生成这批镜头？",isPresented:$confirm){
            Button("取消",role:.cancel){}
            Button("确认生成"){
                let perEpisode=d.autoExport && separate && d.all && !d.trial && !d.sceneOnly && d.book.sceneSelection==nil
                let ranges=d.all && separate ? d.range.map{$0..<($0+1)}:[d.range]
                let rows=selectedRows,inspect=reviewBatch
                s.perform(stage:"分镜与拍摄",production:true){
                    do {
                        try await d.withViews(d.libraryViewLimit){try await d.shootBatch(s,rows:rows,inspect:inspect,episodeBurn:perEpisode ? burn:nil)}
                    } catch let summary as Issue {
                        guard d.productionLine.canContinueRedraws(after:summary,book:d.book),
                              !Task.isCancelled,!s.pause,!d.stop,s.active==nil,s.pending==nil,
                              s.preparingJob==nil,s.error.isEmpty,
                              summary.canYield(d.book,receipts:try? s.outstanding()) else{throw summary}
                        // No export. The queue validates each live frame again before
                        // any paid request. Held shots stay visible in the task center.
                        d.message=summary.text+"\n继续处理已排队的引导帧重绘与复核，未通过镜头保留在「问题待处理」。"
                        s.status=d.message
                        d.productionLine.pump(d,s)
                        return
                    }
                    if !perEpisode && d.autoExport && !d.stop && !s.pause && d.book.work(d.range).isEmpty && d.range.allSatisfy({d.book.parts[$0].frames>0}) {
                        try await d.deliver(ranges,burn:burn)
                    }
                }
            }
        }message:{if confirm {Text(quote+"\n"+Director.pictureNotice+"\n"+d.libraryViewsNotice)}}
        .alert("生成并绑定资产标准图？",isPresented:Binding(get:{artID != nil},set:{if !$0{artID=nil}})){
            Button("取消",role:.cancel){}
            Button("确认继续"){if let id=artID{s.perform(stage:"标准图生成",production:true){d.stop=false;d.boundNotice=nil;try await d.standard(s,id:id);d.boundNotice=BoundAssetNotice(d.book,id);try await d.withViews(10){try await d.completeViews(s,id)}}}}
        }message:{Text(singleAssetNotice+"\n"+Director.pictureNotice+"\n"+d.viewsNotice)}
        .alert("补齐本镜标准图？",isPresented:Binding(get:{!assetBatch.isEmpty},set:{if !$0{assetBatch=[]}})){
            Button("取消",role:.cancel){}
            Button("确认补齐"){
                let plan=assetBatch
                s.perform(stage:"补齐标准图",production:true){try await d.withViews(60){try await d.fillShotAssets(s,plan)}}
            }
        }message:{Text(batchAssetNotice+"\n"+Director.pictureNotice+"\n"+d.viewsNotice)}
        .sheet(isPresented:$showVersions){
            VStack(alignment:.leading){
                Text("选择快照另存副本").font(.headline)
                List(versions.indices,id:\.self){i in
                    let v=versions[i]
                    HStack{Text("#\(i+1) "+v.title+" · \(v.parts.count)"+group+" · \(v.parts.flatMap(\.shots).count) 镜");Spacer()
                        Button("另存"){checked{
                            var copy=v;copy.id=UUID();copy.title+=" · 恢复版";copy.exports=[]
                            try d.open(copy,new:true);showVersions=false
                        }}.disabled(v.inFlight)
                    }
                }
                Button("关闭"){showVersions=false}
            }.padding().frame(width:530,height:380)
        }
    }
    @ViewBuilder private var draftIssue:some View {
        if part.shots.isEmpty,let draft=part.pendingWriting,let i=draft.blockedShot {
            let reel=draft.reels[i]
            VStack(alignment:.leading,spacing:8){
                Label("第 \(e+1) "+(d.book.long ? "章":"集")+" · 第 \(i+1) 镜草稿  "+reel.scene,systemImage:"exclamationmark.circle").foregroundStyle(.orange).bold()
                Text(draft.failure ?? "").textSelection(.enabled)
                DisclosureGroup("查看本镜提示词和对白"){
                    Text(reel.prompt+"\n"+reel.caption).textSelection(.enabled)
                }
                HStack{
                    if draft.failure?.contains("优化 FLUX 与 H3 提示词")==true {
                        Button("仅重试第 \(i+1) 镜提示词"){s.perform(stage:"单镜提示词修复"){try await d.retryPolish(s,e,i)}}
                        Text("仅调用写作模型，不启动优云").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("继续全自动成片…"){automatic=true}.solid()
                }
            }.panel()
        }
    }
    var info:some View {
        VStack(spacing:14){
            if let desk=d.book.science {
                HStack {
                    Label("科普创作",systemImage:"atom").font(.headline).foregroundStyle(aqua)
                    Text("知识库  /  来源核验  /  选题与脚本   ·   \(desk.topics.count) 个选题")
                    Spacer()
                    Button("打开科普工作台"){sciencePanel=true}.solid().disabled(s.busy)
                }.padding(14).background(soft,in:RoundedRectangle(cornerRadius:12))
            }
            draftIssue
            HStack(alignment:.top,spacing:16){
                scriptEditor
                projectSettings.frame(width:min(390,max(310,layout.size.width*0.25)))
            }
        }.tint(iris)
    }
    private var scriptEditor:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                Label("剧本正文",systemImage:"doc.text").font(.title3.bold()).foregroundStyle(iris)
                Divider().frame(height:16)
                TextField("本"+group+"名称",text:$d.book.parts[e].name).font(.headline).textFieldStyle(.plain)
                Text("\(part.script.count) 字").foregroundStyle(.secondary)
            }
            HStack{
                Button("导入剧本"){
                    if let url=pick([.plainText]){checked{
                        let text=try String(contentsOf:url,encoding:.utf8)
                        let imported=d.book.scriptDraft(text,title:url.deletingPathExtension().lastPathComponent)
                        try d.open(imported,new:true)
                    }}
                }.help("导入 UTF-8 TXT 文件并新建项目")
                Button("按标题新建分段项目"){checked{
                    try d.open(d.book.scriptDraft(part.script,title:d.book.title+" · 分段",segmented:true),new:true)
                }}.disabled(part.script.clean.isEmpty)

                Menu("引入旧片段"){
                    ForEach(s.jobs.filter{$0.cursor>0 && $0.api==nil && $0.png != true}){p in
                        Button(p.prefix+" · \(p.cursor) 镜"){if let src=ShotSource(p){add(src)}}
                    }
                    Button("选择旧批次目录…"){
                        let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true
                        if panel.runModal() == .OK,let url=panel.url {
                            if let source=s.archivedSource(url){add(source)}else{d.failure="未找到兼容的镜头清单及片段"}
                        }
                    }
                }.frame(width:140)
            }
            ZStack(alignment:.topLeading){
                TextEditor(text:$d.book.parts[e].script).scrollContentBackground(.hidden)
                    .frame(height:max(172,layout.size.height-535))
                if part.script.isEmpty {
                    Text("在这里写下故事，或点击「导入剧本」选择 TXT 文件。\n\n"+(d.book.long ? "第一章  启程":"第1集  启程")+"\n清晨，站台的雾还没有散。她握着一张旧车票，听见身后有人叫她的名字。")
                        .foregroundStyle(.secondary).padding(5).allowsHitTesting(false)
                }
            }.font(.system(size:16)).lineSpacing(6).padding(12)
                .background(graphite,in:RoundedRectangle(cornerRadius:12))
            if let draft=part.pendingWriting,part.shots.isEmpty {
                Label(draft.progress,systemImage:"doc.badge.clock").foregroundStyle(iris)
                if let problem=draft.failure {Text(problem).foregroundStyle(.orange).textSelection(.enabled)}
                if draft.auditSteps?.isEmpty==false || draft.failure?.contains("对白或说话人不匹配")==true {
                    Button("只修复并复审当前镜 · 不启动优云"){
                        s.perform(stage:"对白复审"){try await d.reviewPendingDialogue(s,e)}
                    }.disabled(s.busy)
                }
                note("用相同设置再次全自动成片可续做。修改剧本、风格、资产或写作设置后会重新编排。")
            }
            if let report=part.writing {
                DisclosureGroup("上次自动编排 · "+report.summary){
                    VStack(alignment:.leading,spacing:8){
                        if let reason=report.originalReason {Text(reason+"，已沿用原文。").foregroundStyle(.orange)}
                        if let changes=report.changes,!changes.isEmpty {
                            DisclosureGroup("分镜优化前后对比 · "+String(changes.count)+" 镜"){
                                ForEach(changes.sorted{$0.number<$1.number},id:\.number){change in
                                    DisclosureGroup("第 "+String(change.number)+" 镜"){
                                        VStack(alignment:.leading,spacing:6){
                                            Text("编排初稿").foregroundStyle(.secondary)
                                            Text(change.before)
                                            Text("优化审核后").foregroundStyle(iris)
                                            Text(change.after)
                                        }.textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                                    }
                                }
                            }
                        }
                        if let text=report.script {
                            Text("分镜采用的精修稿").bold().foregroundStyle(iris)
                            Text(text).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        }
                        ForEach(report.fixes.indices,id:\.self){n in Text(report.fixes[n]).textSelection(.enabled)}
                        if report.script==nil && report.fixes.isEmpty {note("请前往「分镜与拍摄」查看每镜提示词。")}
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
                }
            }
            if e>0 {StoryEchoPanel(book:d.book,e:e)}
            DisclosureGroup("结尾与下一"+group+"的衔接"){
                TextField("位置、服装、持物、情绪，下一"+group+"自动继承",text:$d.book.parts[e].ending,axis:.vertical).padding(.top,6)
            }
        }.panel()
    }
    private var projectSettings:some View {
        VStack(alignment:.leading,spacing:max(15,min(28,(layout.size.height-590)/10))){
            Label("项目设置",systemImage:"slider.horizontal.3").font(.title3.bold()).foregroundStyle(iris)
            Group {if d.book.science != nil {Text("模式    科普创作").foregroundStyle(aqua)}else{Picker("模式",selection:Binding(get:{d.book.quick==true ? "快速成片":d.book.long ? "长视频":"连续短剧"},set:{v in d.book.long=v=="长视频";d.book.quick=v=="快速成片"})){
                Text("快速成片").disabled(d.book.parts.count>1).tag("快速成片");Text("连续短剧").tag("连续短剧");Text("长视频").tag("长视频")}}
            }.frame(width:249)
            VideoFormatPicker(width:$d.book.width)
            AssetSettings(d:d,vertical:true)
            note("资产图按短边设置，独立于视频画质。")
            HStack{
                Text("每"+group+"最低时长")
                TextField("最低秒数",value:Binding(get:{d.book.minimumSeconds ?? 60},set:{d.book.minimumSeconds=max(1,min(600,$0));d.book.dynamic=true}),format:.number).frame(width:64)
                Text("秒").foregroundStyle(.secondary)
                Text("1–600 秒").font(.caption).foregroundStyle(.secondary)
            }
            note(part.shots.isEmpty ? "按剧情自动延长 · 本"+group+"预计 "+String(d.book.plannedChapter(e).seconds)+" 秒":"最低时长仅用于新分镜，现有时间线不变。")
            LookButton(d:d,s:s,e:e,i:d.focus,scope:.show)
                .buttonStyle(.plain).foregroundStyle(iris).padding(10).frame(maxWidth:.infinity,alignment:.leading)
                .background(iris.opacity(0.1),in:RoundedRectangle(cornerRadius:9))
            Divider()
            VStack(alignment:.leading,spacing:10){
                Toggle("拍摄经验库",isOn:Binding(get:{d.book.experienceEnabled==true},set:{d.book.setExperience($0)}))
                    .tint(iris).disabled(s.busy || s.directing || d.automated)
                    .help("仅影响本项目后续制作。关闭后保留基础质检、自动修复及后台复盘。")
                if d.book.experienceEnabled==true{
                    note("锁定 v1.0."+String(d.book.experienceVersion ?? 0)+" · 仅应用已发布且匹配的规则，全局仅观察时不应用。")
                }
                DisclosureGroup("全局负面提示词 · 自动生效") {
                    VStack(alignment:.leading,spacing:6) {
                        if d.book.qwen != nil {
                            note(QwenStill.label+" · CFG 2 · 独立负面节点 #18")
                            Text(QwenStill.defects).font(.callout).textSelection(.enabled)
                        }else{note("旧版绘图沿用主提示词约束。")}
                        TextField("本项目额外排除，如霓虹灯、过度曝光",text:Binding(get:{d.book.excludedVisuals ?? ""},set:{d.book.excludedVisuals=$0.isEmpty ? nil:String($0.prefix(160))}),axis:.vertical)
                            .lineLimit(1...4).disabled(s.busy || s.directing || d.automated)
                        note("最多 160 字，作用于本项目后续生成。仅填写不希望出现的内容，避免与剧情冲突。")
                    }
                }
                Toggle("同场连续性",isOn:Binding(get:{d.book.sceneLock==true},set:{d.book.sceneLock=$0})).help("按场号沿用环境，限制本镜人物并分离台词。切换会影响待生成清单。")
                Toggle("锁定角色标准图",isOn:Binding(get:{d.book.lockCast==true},set:{d.book.lockCast=$0})).help("相同角色复用资产图。指定首帧时角色图用于视觉复核。切换会更新角色镜头的生成清单。")
            }.toggleStyle(.switch).controlSize(.small)
            if d.book.lockCast==true {note("生成前自动补齐并绑定缺少的角色标准图，同一角色跨集复用。")}
        }.frame(maxWidth:.infinity,alignment:.leading).panel()
    }
    func add(_ source:ShotSource){
        let empty=d.book.parts.count==1 && part.script.clean.isEmpty && part.shots.isEmpty
        d.book.importSource(source)
        if empty {d.book.parts.removeFirst()}
        d.episode=d.book.parts.count-1;d.focus=0;d.step=3
    }
    private func uses(_ item:ArtItem)->Int {
        d.book.parts.reduce(0){$0+$1.shots.filter{$0.refs.contains(item.id)}.count}
    }
    private func assetCard(_ item:ArtItem)->some View {
        let missing=item.needsStandard
        let pending=item.pendingImage != nil
        let running=item.pendingImage != nil && item.pendingImage==s.active?.id
        let inactive=item.kind=="道具" && d.book.inactiveBookAssets.contains(item.id)
        let state=inactive ? "未引用 · 自动跳过":running ? "处理中":pending ? "待核对":missing ? (item.image==nil ? "未生成":"文件缺失"):"已绑定"
        return VStack(alignment:.leading,spacing:10){
            HStack{
                Text(item.kind).font(.caption.bold()).foregroundStyle(iris)
                Button("拍摄经验库"){Evo.open(s,item.id.uuidString)}
                Spacer()
                if item.locked {Image(systemName:"lock.fill")}
                Text(state).font(.callout).foregroundStyle(inactive ? Color.secondary:(pending || missing ? Color.orange:Color.mint))
            }
            ZStack{
                RoundedRectangle(cornerRadius:9).fill(.black.opacity(0.28))
                if let url=item.image,!missing {
                    AssetThumbnail(file:ExhibitAsset(url:url,label:item.kind+" · "+item.name))
                }else{
                    Image(systemName:pending ? "clock":"photo").font(.largeTitle).foregroundStyle(.secondary)
                }
            }.frame(height:142).clipShape(RoundedRectangle(cornerRadius:9))
            let lastReview=d.book.lastCheck(item.id)
            let staleLook = !item.appearance.temporary.isEmpty && lastReview.map{!$0.context.contains(item.reviewLine)} == true
            if !inactive,let issue=item.imageIssue,(missing || pending) && !staleLook {
                Text(issue).foregroundStyle(.orange).font(.caption).lineLimit(2).help(issue)
            }
            if let image=item.image,!missing {AssetPixels(url:image,quality:d.book.quality(for:item.kind))}
            Text(item.name+" · v\(item.version)").font(.headline).lineLimit(1)
            if inactive {
                Text("已按书页分配参考图。本项保留历史，重新引用时恢复质检。").font(.caption).foregroundStyle(.secondary)
            }else if staleLook {
                Text(missing ? "造型已拆分 · 等待生成基础图":"造型已拆分 · 原图待复核").font(.caption).foregroundStyle(.secondary)
            }else if let review=lastReview {
                let outdated=d.book.needsStyleReview(item,review)
                Text(outdated ? "画风待复核 · 旧质检未核对当前画风":"上次检查 · "+review.statusText).lineLimit(2).font(.caption)
                    .foregroundStyle(review.admitted && !outdated ? Color.green:Color.orange).help(outdated ? d.book.portraitLabel(item):review.result.label)
            }else if !missing {Text("待图片质检").font(.caption).foregroundStyle(.orange)}
            Text(item.appearance.base.clean.isEmpty ? "暂无镜头共用提示词":item.appearance.base).lineLimit(3).font(.callout)
                .foregroundStyle(.secondary).help(item.detail)
            if !item.appearance.temporary.isEmpty {Text("已分离剧情临时状态").font(.caption).foregroundStyle(iris)}
            AssetDecisionButton(d:d,s:s,target:item.id)
            Button(working ? "查看提示词":"查看与编辑提示词"){promptAsset=item.id}.tint(iris)
            Text("\(uses(item)) 镜引用 · "+(item.locked ? "已锁定": "全剧共享")).font(.caption).foregroundStyle(.secondary)
            HStack{
                if working || d.productionLine.contains(item.id) {
                    queueImages([item],item.image==nil ? "排队生成":"排队重绘")
                }else{
                    Button(d.book.regenerationLabel(item,jobs:s.jobs)){artID=item.id}.disabled(item.locked).tint(iris)
                }
                Spacer()
                Button(working ? "详情":"编辑"){editAsset=editAsset==item.id ? nil:item.id}
            }
        }.padding(13).background(soft,in:RoundedRectangle(cornerRadius:14))
    }
    private func referenceMenu(_ i:Int)->some View {
        Menu("关联资产"){
            ForEach(["角色","造型","场景","道具"],id:\.self){kind in
                Menu(kind){
                    ForEach(d.book.art.filter{$0.kind==kind}){a in
                        Toggle(a.name+" · v"+String(a.version),isOn:Binding(get:{
                            part.shots.indices.contains(i) && part.shots[i].refs.contains(a.id)
                        },set:{v in
                            guard part.shots.indices.contains(i),part.shots[i].job==nil else{return}
                            var shot=part.shots[i]
                            shot.refs.removeAll{$0==a.id}
                            if v {shot.refs.append(a.id)}
                            else if shot.photo==a.id {shot.photo=nil}
                            d.book.parts[e].shots[i]=shot
                            checked{try d.save()}
                        }))
                    }
                }
            }
        }.frame(width:110).disabled(part.shots[i].job != nil)
    }
    private func shotAssets(_ i:Int)->some View {
        let shot=part.shots[i]
        let items=d.book.visualAssets(shot)
        let todo=items.filter{$0.needsStandard || $0.pendingImage != nil}
        let available=todo.filter{!$0.locked}
        let visible=todoOnly ? todo:items
        return VStack(alignment:.leading,spacing:14){
            Button("本镜拍摄经验库"){Evo.open(s,shot.id.uuidString)}
            ScrollView(.horizontal,showsIndicators:true){
                HStack(spacing:9){
                    ForEach(part.shots.indices,id:\.self){j in
                        let row=part.shots[j]
                        let list=d.book.visualAssets(row)
                        let count=list.filter{$0.needsStandard || $0.pendingImage != nil}.count
                        Button{d.focus=j;editAsset=nil}label:{
                            VStack(alignment:.leading,spacing:6){
                                Text("镜头 \(j+1)"+(row.included ? "":" · 停用")).bold()
                                Text(list.isEmpty ? "未关联":count==0 ? "已齐备 · \(list.count)":"待处理 \(count) / \(list.count)")
                                    .foregroundStyle(count>0 ? Color.orange:Color.secondary).font(.caption)
                            }.frame(width:106,alignment:.leading).padding(12)
                            .background(i==j ? iris.opacity(0.18):soft,in:RoundedRectangle(cornerRadius:10))
                            .overlay(RoundedRectangle(cornerRadius:10).stroke(i==j ? iris:Color.clear))
                        }.buttonStyle(.plain)
                    }
                }.padding(.vertical,4)
            }.environment(\.isEnabled,true) // Browsing never changes the queued rows.
            HStack{
                Text("镜头 \(i+1)").font(.title3.bold())
                Text(shot.scene).foregroundStyle(iris).lineLimit(1)
                Spacer()
                Toggle("只看待处理",isOn:$todoOnly).toggleStyle(.switch).controlSize(.small)
                    .environment(\.isEnabled,true)
                if working {
                    queueImages(available.filter{$0.pendingImage==nil},"排队补齐本镜")
                }else{
                    referenceMenu(i)
                    Button("补齐本镜 · \(available.count) 项"){assetBatch=available}.disabled(available.isEmpty)
                }
                Button("查看分镜"){d.focus=i;d.step=2}
            }
            if shot.job==nil {CaptureNotes(check:d.book.captureCheck(e,i))}
            DisclosureGroup("本镜提示词"){
                ShotPromptEditor(r:$d.book.parts[e].shots[i],index:i,readOnly:working)
            }
            if items.isEmpty {note("本镜尚未关联视觉资产。点击「关联资产」选择角色、造型、场景和道具。")}
            else if visible.isEmpty {note("本镜标准图已全部绑定。")}
            if !items.isEmpty {
                HStack{
                    ForEach(["角色","造型","场景","道具"],id:\.self){kind in
                        Text(kind+" "+String(items.filter{$0.kind==kind}.count)).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(d.book.wholeLibrary ? "开拍前统一补齐全剧资产。":"拍摄自动补齐锁定身份所需的角色图，其他缺图按需补齐。").font(.caption).foregroundStyle(.secondary)
                }
            }
            if available.count<todo.count {note("已锁定的缺图资产将跳过，请在编辑中解锁或检查文件。")}
            if items.contains(where:{$0.variants?[d.book.look(shot)] != nil}) {note("卡片展示通用标准图。本镜有独立风格参考图，可在编辑中查看。")}
            LazyVGrid(columns:[GridItem(.adaptive(minimum:220,maximum:320),spacing:14)],spacing:14){
                ForEach(visible){item in assetCard(item)}
            }
        }
    }
    private var assetGallery:some View {
        let items=d.book.art.filter{item in
            (kind=="全部" || item.kind==kind) &&
            (artQuery.clean.isEmpty || item.line.localizedCaseInsensitiveContains(artQuery.clean)) &&
            (!artPending || d.book.deskAttention(item))
        }
        return VStack(alignment:.leading,spacing:14){
            HStack{
                Picker("",selection:$kind){
                    ForEach(["全部","角色","造型","场景","道具","声线"],id:\.self){Text($0).tag($0)}
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth:415)
                Toggle("只看待处理",isOn:$artPending).toggleStyle(.switch).controlSize(.small)
                Spacer()
                TextField("搜索名称或描述",text:$artQuery).frame(width:175)
                Text("\(items.count) 项").foregroundStyle(.secondary)
            }
            if items.isEmpty {
                Text(d.book.art.isEmpty ? "暂无资产，可从剧本提取或新增资产。":"没有符合条件的资产").foregroundStyle(.secondary)
                Button("清除筛选"){kind="全部";artQuery="";artPending=false}
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:250,maximum:400),spacing:12,alignment:.top)],spacing:12){
                ForEach(items){item in
                    if item.kind=="声线" {
                        Button{editAsset=item.id}label:{
                            Label("声线 · "+item.name+"    编辑",systemImage:"waveform").padding(18).frame(maxWidth:.infinity).background(soft,in:RoundedRectangle(cornerRadius:12))
                        }.buttonStyle(.plain)
                    }else{assetCard(item)}
                }
            }
        }
    }
    private var reviewIDs:[UUID] {
        var seen=Set<UUID>()
        let ids=ShotConcern.collect(d.book).flatMap(\.assets).filter{seen.insert($0).inserted}
        return ShotConcern.lockableAssets(ids,d.book,jobs:s.jobs).map(\.id)
    }
    var assets:some View {
        let library=showLibrary || part.shots.isEmpty
        let index=part.shots.indices.contains(d.focus) ? d.focus:0
        return VStack(alignment:.leading,spacing:12){
            HStack{
                Picker("范围",selection:Binding(get:{library},set:{showLibrary=$0;editAsset=nil})){
                    Text("按镜头").tag(false)
                    Text("全剧资产 · \(d.book.art.count)").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:240).disabled(part.shots.isEmpty)
                Spacer()
                GuideButton(d:d,s:s,e:e,i:index)
                VoiceLibraryButton(items:d.book.art)
                if working {
                    Text("可继续选镜和排队").foregroundStyle(iris)
                }else{
                Button("智能匹配音色"){checked{
                    d.message=try d.book.castEnsemble(replaceAutomatic:true)
                    try d.save()
                }}.help("按全剧角色重新分配自动音色，保留手动指定和已锁定音色。只改设置，需更新配音后重新合成。")
                let ids=reviewIDs
                if !ids.isEmpty {
                    BulkAssetReviewButton(d:d,s:s,ids:ids,label:"一键复核并锁定点名资产 · \(ids.count) 项",enabled:!working)
                }
                Button("新增资产"){let item=ArtItem();showLibrary=true;d.book.art.insert(item,at:0);editAsset=item.id}
                Button("DeepSeek 提取"){s.perform(stage:"资产提取"){try await d.extract(s)}}
                }
            }
            if d.book.wholeLibrary {
                Text(d.book.librarySummary).foregroundStyle(iris).bold()
                note("全剧角色、造型、场景和道具统一备图。全部过检后才拍摄，同一资产跨集复用。")
            }
            AssetAuditControls(d:d,s:s)
            if !working {
            DisclosureGroup("画质、多视图与生成规则"){
            AssetSettings(d:d)
            Toggle("自动补齐角色六视图",isOn:Binding(get:{d.book.sixViews},set:{d.book.multiView=$0})).toggleStyle(.switch)
            note(d.libraryViewsNotice)
            note(Director.pictureNotice)
            Text(assetDimensions).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            note("仅应用于新图和重新生成的标准图。已绑定的图和已提交的任务沿用原尺寸。2K 会增加显存用量和生成时间。")
            }
            }
            if !library {shotAssets(index)}
            if let id=editAsset,let k=d.book.art.firstIndex(where:{$0.id==id}),library || (part.shots.indices.contains(index) && part.shots[index].refs.contains(id)) {
                HStack{
                    Button{editAsset=nil}label:{Label(library ? "返回资产库":"收起编辑",systemImage:"chevron.left")}
                    Text(d.book.art[k].kind+" · "+d.book.art[k].name).font(.headline).foregroundStyle(iris)
                }
                if working && d.book.art[k].kind != "声线" {
                    let asset=d.book.art[k]
                    HStack {
                        if let pic=asset.image {
                            AssetThumbnail(file:ExhibitAsset(url:pic,label:asset.name),pixels:540).frame(width:148,height:138)
                        }
                        VStack(alignment:.leading,spacing:10) {
                            queueImages([asset],asset.image==nil ? "排队生成标准图":"排队重绘标准图")
                            if asset.image != nil {
                                GuideButton(d:d,s:s,e:e,i:index,primary:asset.id)
                                if !asset.locked {BulkAssetReviewButton(d:d,s:s,ids:[asset.id],enabled:true)}
                            }
                            AssetDecisionButton(d:d,s:s,target:asset.id)
                        }
                    }
                    if asset.kind=="角色" && !asset.groupRole {PortraitSetRow(d:d,s:s,item:asset)}
                    AssetPrompts(item:$d.book.art[k],book:d.book,jobs:s.jobs,readOnly:true)
                }else{assetEditor($d.book.art[k]).disabled(working)}
            }else if library {assetGallery}
        }.panel()
        .sheet(isPresented:Binding(get:{promptAsset != nil},set:{if !$0 {promptAsset=nil}}),onDismiss:{
            guard let id=afterPrompt else{return}
            afterPrompt=nil
            if !s.busy,d.book.art.contains(where:{$0.id==id && !$0.locked}) {artID=id}
        }){
            if let k=d.book.art.firstIndex(where:{$0.id==promptAsset}){
                let a=d.book.art[k]
                VStack(alignment:.leading,spacing:14){
                    HStack {
                        Text(a.kind+" · "+a.name).font(.title2.bold())
                        Spacer()
                        if a.kind != "声线" {
                            if working {queueImages([a],"排队生成标准图")}
                            else{Button(d.book.regenerationLabel(a,jobs:s.jobs)+"…"){afterPrompt=a.id;promptAsset=nil}.solid().disabled(a.locked)}
                        }
                        Button("完成"){promptAsset=nil}.keyboardShortcut(.cancelAction)
                    }
                    PendingStandardBanner(d:d,s:s,item:a)
                    Text("全剧共用 · "+String(uses(a))+" 镜引用。修改资产设定会影响引用镜头的待拍状态。").font(.callout)
                    ScrollView {
                        AssetPrompts(item:$d.book.art[k],book:d.book,jobs:s.jobs,readOnly:working)
                    }
                }.padding(24).frame(width:720,height:570)
            }
        }
    }
    private func assetEditor(_ binding:Binding<ArtItem>)->some View {
        @Binding var item:ArtItem
        _item=binding
        return VStack(alignment:.leading){
                    HStack{
                        Picker("",selection:$item.kind){ForEach(["角色","造型","场景","道具","声线"],id:\.self){Text($0)}}.labelsHidden().frame(width:88).disabled(item.locked)
                        TextField("名称",text:$item.name).disabled(item.locked)
                        Text("v\(item.version) · \(d.book.parts.flatMap(\.shots).filter{$0.refs.contains(item.id)}.count) 镜").font(.caption)
                        Toggle("锁定",isOn:$item.locked)
                        Button("另建版本"){
                            var next=item;next.id=UUID();next.version+=1;next.locked=false;next.pendingImage=nil;next.groupJobs=nil;next.imageIssue=nil;next.image=nil;next.variants=nil;next.standardJob=nil
                            d.book.art.append(next);showLibrary=true;editAsset=next.id
                        }
                    }
                    PendingStandardBanner(d:d,s:s,item:item)
                    if ["角色","声线"].contains(item.kind) {
                        VoiceSelector(item:$item,d:d,s:s)
                    }
                    if item.kind != "声线" {
                        VariantPicker(d:d,s:s,item:$item,book:d.book)
                    }
                    AssetPrompts(item:$item,book:d.book,jobs:s.jobs)
                    if item.kind=="角色" && !item.groupRole {PortraitSetRow(d:d,s:s,item:item)}
                    AssetDecisionButton(d:d,s:s,target:item.id)
                    if item.kind != "声线" {PictureReviewRow(d:d,s:s,item:item)}
                    HStack{
                        if let pic=item.image {
                            VStack {AssetThumbnail(file:ExhibitAsset(url:pic,label:item.kind+" · "+item.name),pixels:220).frame(width:70,height:54)
                                AssetPixels(url:pic,quality:d.book.quality(for:item.kind))}
                        }
                        if item.image != nil {GuideButton(d:d,s:s,e:e,i:d.focus,primary:item.id)}
                        Button("绑定参考图…"){if let u=pick([.png,.jpeg]){let id=item.id;s.perform(stage:"绑定前质检"){d.stop=false;try await d.bindChecked(s,id:id,url:u)}}}.disabled(item.locked)
                        Button(d.book.regenerationLabel(item,jobs:s.jobs)+(item.pendingImage==nil ? "…":"")){artID=item.id}.disabled(item.locked || item.kind=="声线")
                        Menu("从作品库选择"){
                            ForEach(s.jobs.filter{$0.png==true && $0.completed}){p in
                                Button(p.prefix+" · "+String((p.shots.first ?? "").prefix(22))){let id=item.id;s.perform(stage:"作品库图片质检"){d.stop=false;try await d.bindChecked(s,id:id,url:p.finalURL,job:p.id)}}
                            }
                        }.frame(width:135).disabled(item.locked)
                    }
                }.padding(10).background(soft,in:RoundedRectangle(cornerRadius:12))
    }
    var quote:String {
        let rows=selectedRows
        let list=rows.map{"\($0.0+1)"+group+"·\($0.1+1)镜"}.joined(separator:"、")
        let scheduled=d.book.previewSchedule(rows)
        let extra=rows.filter{e,i in scheduled.parts[e].shots[i].job==nil && scheduled.dispatch(e,i).draw != nil}.count
        let cast=scheduled.missingCast(rows)
        let pending=cast.filter{$0.pendingImage != nil}.count
        let support=scheduled.batchStandards(rows,settings:d.options).filter{$0.kind != "角色"}
        let plates=support.isEmpty ? "":"接镜参考图 · "+d.book.imageQuality.rawValue+" · 最多新增 "+String(support.filter{$0.pendingImage==nil}.count)+" 张 · "+support.map(\.name).joined(separator:"、")+"。\n"
        let notice=cast.isEmpty ? "":"人物图 \(d.book.portraitQuality.rawValue) · 角色标准图待核对 \(pending) 张，最多新增 \(cast.count-pending) 张。绑定后自动续拍。\n"
        let linked=rows.filter{scheduled.parts[$0.0].shots[$0.1].tail}.count
        let pendingRepairs=rows.filter{d.book.parts[$0.0].shots[$0.1].needsRepair}.count
        let review=reviewBatch ? "视觉质检向所选图文模型发送参考图、上一镜或上集出点及本镜抽帧。含 \(pendingRepairs) 镜待修复，每镜最多质检重做 \(d.options.repairs) 次。按动作拆为两段占两次，前段单独质检，合成后复核。\n":""
        let plan=scheduled.samplingSummary(rows,review:reviewBatch)
        let images=d.book.wholeLibrary ? d.book.librarySummary+"。含未引用的最新版本及可修复的已绑定失败图，最多新绘 \(d.options.proposed(for:d.book,scope:d.range).pictures) 张标准图，全剧过检后开拍。\n":notice+plates
        return images+review+"预计 "+plan+"，以云端可用模型为准。\n尾帧接续 "+String(linked)+" 镜。共处理 \(rows.count) 个镜头，每镜最多 15 秒，含已有任务核对。本轮预计新绘 \(extra) 张引导帧，绘图模型为 "+d.book.drawingName+"。补图后重新判断，F2.2 可为同一帧生成多张候选。发送对应提示词与所选图片，可能启动优云并计费。"+(d.book.retry ? "云端明确失败时，标准图每项最多额外重试 1 次，视频每镜最多额外重试 3 次。":"不自动重试。")+"\n"+String(list.prefix(220))
    }
    var generate:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Button("检查并修复引用"){
                    s.perform(stage:"引用检查"){
                        d.stop=false;s.pause=false
                        try await d.inspectBindings(s,rows:d.book.work(d.range),enabled:d.options.repairBindings,manual:true)
                        s.status=d.message
                    }
                }.help("检查所选分集未拍镜头。道具别名和时序核对可能发送本镜画面提示词和候选道具给 DeepSeek，最多 4 次。不会开机或拍摄。")
                Button("DeepSeek 编排空白分集"){s.perform(stage:"分镜编排"){try await d.plan(s)}}.solid()
                Toggle(d.book.smartDispatch ? "允许辅助绘图":"绘制首帧",isOn:$d.book.boards)
                Spacer();Button("添加镜头"){d.book.parts[e].shots.append(Reel(end:288));d.focus=d.book.parts[e].shots.count-1}
            }
            HStack{
                Button("智能接续待拍镜头"){
                    let count=d.book.bridgePending(selectedRows)
                    do {try d.save();d.message="已调整 "+String(count)+" 镜接续，保留手动选择、已有任务和候选片。"}
                    catch {d.failure=error.localizedDescription}
                }.disabled(d.book.sceneLock != true).help("新编排时自动应用。旧分镜仅调整选中范围内未拍摄的镜头。")
                Toggle("先试一镜",isOn:$d.trial)
                TextField("上限",value:$d.book.limit,format:.number).frame(width:60).disabled(d.trial)
                Text("镜上限").font(.caption)
                Toggle("明确失败重试",isOn:$d.book.retry)
            }
            HStack {
                Toggle("智能采样",isOn:Binding(get:{d.book.intelligentSampling != false},set:{d.book.intelligentSampling=$0}))
                Toggle("视觉质检与修复",isOn:Binding(get:{reviewBatch},set:{reviewSelection=$0}))
                    .help("向所选图文模型发送参考图和抽帧。明确失败按质检重做上限修复，存疑留待确认。")
                if reviewBatch {
                    Stepper("每镜最多重做 \(d.options.repairs) 次",value:$d.options.repairs,in:0...4)
                        .help("动作接续仍失败时，按已有时间点拆成两段，占两次重做。设为 0 只质检。")
                }
            }
            if reviewBatch {
                Toggle("双质检 · 首检失败后复核",isOn:Binding(get:{d.book.secondReview != false},set:{d.book.secondReview=$0}))
                note("首检失败时，同一视觉模型按问题类别独立复核原图，可能增加费用。仅轻微偏差且综合分 ≥ \(SecondReview.passingScore) 分可通过。单项至少 15 分，身份与被点名的动作、道具至少 17 分。明确硬伤或证据不足仍拦截。")
            }
            H3Controls(book:$d.book,catalog:s.catalog,reviewing:reviewBatch)
            Toggle("DeepSeek 检查与修复道具别名和动作时序",isOn:$d.options.repairBindings)
            if let records=d.book.bindingHistory,!records.isEmpty {
                DisclosureGroup("引用修复记录 · 最近 "+String(records.count)+" 条"){
                    Text(records.reversed().joined(separator:"\n")).textSelection(.enabled).font(.callout)
                }
            }
            let rows=selectedRows
            let scheduled=d.book.previewSchedule(rows)
            DispatchSwitch(book:$d.book).disabled(s.busy)
            if !rows.isEmpty {
                DispatchBreakdown(book:scheduled,rows:rows)
                if scheduled.smartDispatch && scheduled.sceneLock==true {
                    Toggle("补齐共用场景与关键道具",isOn:$d.options.assets)
                        .help("沿用全自动成片的标准图设置。自动上限时每批在角色之外最多新建 4 张，提交前显示清单。")
                }
            }
            let forecast=scheduled.samplingSummary(rows,review:reviewBatch)
            if !forecast.isEmpty {note("预计 "+forecast+" · 以提交时可用模型为准")}
            let quality=QualityTotals(d.book.parts[d.range])
            if quality.reviewed>0 {
                Text(quality.summary).font(.callout).foregroundStyle(iris)
                    .help("统计所选范围首个候选片有质检记录的入选镜头。未检镜头和人工认可不计为质检通过，一镜可有多个问题。")
            }
            if reviewBatch {
                note("拍摄前在本机检查出场资产与接续。视觉质检会发送参考图及相邻镜头与跨集接点抽帧，按问题定向修复，可能产生费用。")
                if d.book.smartDispatch && d.book.motionRecovery != false && d.book.boards {
                    note("精准引导 · 每轮从未通过的视频选取首尾及关键动作共 3–5 帧。首轮 8 步，仍未通过再用 20 步。保留手动指定帧。")
                    if !Recovery.shared.enabled || d.options.repairs==0 {
                        note("当前未启用自动重做。")
                    }else if d.options.repairs==1 {
                        note("每镜只允许重做 1 次。要连续执行两轮，请将上限设为至少 2 次。")
                    }
                }
            }
            else if d.book.intelligentSampling != false {note("未开启质检，高风险镜头保留 20 步。")}
            DisclosureGroup("额度 · 已预留 \(d.book.parts.reduce(0){$0+$1.spent}) 次视频尝试"){
                HStack{
                    Text("全剧");TextField("不限",value:$d.book.cap,format:.number)
                    Text("每"+group);TextField("不限",value:$d.book.perChapter,format:.number)
                }
                note("0 表示不限制。新视频任务和明确失败补发各预留 1 次，不含首尾帧绘图和文字费用。失败不自动退回额度。")
            }
            if d.book.sceneSelection != nil {
                HStack{
                    Text("仅处理已勾选的换风格镜头，跨集按顺序生成。遵守试拍和镜数上限。").foregroundStyle(iris)
                    Button("退出换风格范围"){d.book.sceneSelection=nil}
                }
            }else{Toggle("只生成当前场次的待办镜头",isOn:$d.sceneOnly)}
            if d.sceneOnly {note("按当前集和所选镜头的连续场号筛选，仍遵守试拍和镜数上限。自动合成范围保持不变。")}
            note("优先按 10–15 秒编排，单镜最多 15 秒。已编排的分镜保持原时长。")
            note("分镜调用 DeepSeek，生成调用烟火 AI。手动选图优先。待核对任务优先使用原回执。")
            Toggle(d.all && separate && !d.trial && !d.sceneOnly && d.book.sceneSelection==nil ? "每"+group+"就绪即自动合成":"本范围就绪后自动按剪辑设置合成",isOn:$d.autoExport)

        }.panel()
    }

    var timeline:some View {
        VStack(alignment:.leading,spacing:10){
            if part.shots.isEmpty {note("本"+group+"暂无镜头，请先生成分镜或从基础信息引入旧片段。")}
            else {
                SceneStrip(d:d,e:e)
                EditDesk(d:d,s:s,e:e).id(part.id)
            }
        }.panel()
    }
    var delivery:some View {
        VStack(alignment:.leading,spacing:12){
            if !tools || working {EditingRoom(d:d,s:s,e:e).id(part.id)}
            if tools && !working {
            CinemaSwitches(book:$d.book)
            Text("原始"+group+"时间线 · "+String(format:"%.2f 秒",Double(part.frames)/24)).bold()
            HStack{
                Button("添加配乐…"){if let u=pick([.audio]){checked{d.book.parts[e].music=try d.book.copyIn(u);d.book.parts[e].musicKey=nil}}}
                if part.music != nil {Button("移除配乐"){d.book.parts[e].music=nil}}
                Toggle("结尾淡出",isOn:$d.book.parts[e].fade)
                Toggle("压制字幕",isOn:$burn)
            }
            HStack{
                Slider(value:$d.book.parts[e].original,in:0...1){Text("原声")}
                Slider(value:$d.book.parts[e].voiceLevel,in:0...1){Text("配音")}
                Slider(value:$d.book.parts[e].musicLevel,in:0...1){Text("配乐")}
            }
            HStack {
                VoiceLibraryButton(items:d.book.art,title:"旁白 · "+(d.book.narration?.bridge?.id ?? d.book.narrator ?? "Tingting"),selected:d.book.narrationToken){v in
                    var a=ArtItem(name:"旁白")
                    v.apply(&a)
                    d.book.narration=a
                    d.book.narrator=a.speaker
                }
                Toggle("另存独立音轨",isOn:Binding(get:{d.book.exportStems ?? false},set:{d.book.exportStems=$0}))
                Button("仅更新配音"){s.perform(stage:"角色配音"){
                    d.stop=false
                    var o=d.options;o.music=false;o.dub=true
                    try await d.soundtrack(o,socket:s.tunnel?.socket)
                }}
            }
            Button("按字幕生成配音与配乐"){s.perform(stage:"配音与配乐"){d.stop=false;try await d.soundtrack(FilmOptions(),socket:s.tunnel?.socket)}}
            Toggle("同场色调匹配 · 保留不同风格",isOn:Binding(get:{d.book.matchTone==true},set:{d.book.matchTone=$0}))
            if d.book.matchTone==true {note("按每镜中间帧小幅匹配同场首镜，单通道最多调整 6%。有变化时额外编码一次并保留原母版。")}
            if d.all {Toggle("逐"+group+"分别导出",isOn:$separate)}
            note("按当前选片导出，保留已选旧版本。每"+group+"配乐不足会循环。成片、封面、SRT 和时间线保存到剪辑作品。")
            }
            HStack {
                if let file=d.book.exports.last {
                    Button("评价成片"){Evo.openFile(s,file)}
                    Button("质检报告"){
                        let report=file.deletingLastPathComponent().appendingPathComponent("成片质检.txt")
                        if FileManager.default.fileExists(atPath:report.path){NSWorkspace.shared.open(report)}
                        else{d.failure="旧版导出没有质检报告，请重新合成。"}
                    }
                    Button("定位最新版"){NSWorkspace.shared.activateFileViewerSelecting([file])}
                    Button("作品库"){s.tab=4}
                    if let posts {Button("准备发布"){posts.use([file],movie:true,description:d.book.title);s.tab=3}.disabled(posts.busy)}
                }
            }
        }.panel()
    }
}

struct CaptureNotes:View {
    let check:CaptureCheck
    var body:some View {
        if !check.summary.isEmpty {
            Text("拍摄前联合预检 · "+check.summary).font(.callout)
                .foregroundStyle(check.blockers.isEmpty && check.risks.isEmpty ? iris:Color.orange)
                .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }
    }
}

// 人工验收：选一个已下载的候选版本，预览确认后验收；验收后该镜不再进入拍摄、修复与一键续拍。
struct ManualAcceptance:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @Binding var r:Reel
    @State private var pick:UUID?
    @State private var preview:ExhibitAsset?
    @State private var confirm=false
    private var idle:Bool {r.job==nil && !s.busy && !d.automated && !s.directing}
    private var playable:[(Int,Take)] {
        r.takes.enumerated().map{($0.offset+1,$0.element)}.filter{FileManager.default.fileExists(atPath:$0.1.url.path)}
    }
    private var target:(Int,Take)? {
        let id=pick ?? r.choice ?? playable.last?.1.id
        return playable.first{$0.1.id==id}
    }
    var body:some View {
        if r.manuallyAccepted,let m=r.media {
            HStack(alignment:.firstTextBaseline){
                Label("人工验收 · 版本 \((r.takes.firstIndex{$0.id==m.id} ?? 0)+1) · 不再复拍",systemImage:"checkmark.seal.fill").foregroundStyle(.green)
                Spacer()
                Button("预览"){preview=ExhibitAsset(url:m.url,label:"人工验收版本")}
                Button("撤销验收"){r.revokeManualAcceptance()}.disabled(!idle)
                    .help("撤销后按当前质检与修复设置处理本镜，可能重新拍摄。")
            }
            .sheet(item:$preview){item in player(item)}
        }else if !playable.isEmpty {
            HStack(alignment:.firstTextBaseline){
                Picker("候选",selection:Binding(get:{target?.1.id},set:{pick=$0})){
                    ForEach(playable,id:\.1.id){n,t in
                        Text("版本 \(n)"+(t.inspection.map{$0.approved ? " · 质检通过":" · 质检未通过"} ?? "")).tag(Optional(t.id))
                    }
                }.frame(maxWidth:240)
                Button("预览"){if let t=target {preview=ExhibitAsset(url:t.1.url,label:"版本 \(t.0)")}}.disabled(target==nil)
                Button("人工验收"){confirm=true}.disabled(!idle || target==nil)
                    .help("确认该版本可用：选为本镜成片，之后批次、一键修复和设定变化都不再复拍。换选其他版本或撤销即可解除。")
            }
            .sheet(item:$preview){item in player(item)}
            .alert("人工验收版本 \(target?.0 ?? 0)？",isPresented:$confirm){
                Button("取消",role:.cancel){}
                Button("验收，不再复拍"){
                    guard let (n,t)=target else{return}
                    if r.choice != t.id {r.chooseTake(t.id)}
                    r.acceptManually(n)
                }
            }message:{
                Text("该版本将作为本镜成片，跳过视觉质检结论，之后不会再自动复拍或修复。依赖本镜尾帧的下游镜头会按这个版本续拍。")
            }
        }
    }
    private func player(_ item:ExhibitAsset)->some View {
        VStack(alignment:.leading,spacing:12){
            HStack{Text(item.label).bold();Spacer();Button("关闭"){preview=nil}.keyboardShortcut(.cancelAction)}
            if item.video {GalleryPlayer(url:item.url,playOnOpen:true)}else{GalleryImage(file:item,pixels:1440)}
        }.padding(16).frame(width:860,height:560).background(graphite).preferredColorScheme(.dark)
    }
}

struct ReelPanel:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @Binding var r:Reel
    let e:Int,i:Int
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack {
                Toggle("入选",isOn:$r.included)
                Button("前移"){move(-1)}.disabled(i==0)
                Button("后移"){move(1)}.disabled(i+1==d.book.parts[e].shots.count)
                Spacer()
                Button("新增候选"){r.chooseTake(nil)}.disabled(r.choice==nil || r.job != nil)
            }.disabled(r.job != nil || d.queueing(s))
            if d.step==2 {
                ShotPromptInspector(d:d,s:s,r:$r,e:e,i:i)
            }else{
                DisclosureGroup("镜头提示词与原版本"){
                    ShotPromptInspector(d:d,s:s,r:$r,e:e,i:i)
                }
            }
            if let saved=r.rewrite {
                HStack(alignment:.firstTextBaseline){
                    Text("已自动精简分镜 · "+saved.reason).font(.callout).foregroundStyle(iris).lineLimit(2).help(saved.original)
                    Spacer()
                    Button("恢复原分镜"){r.restoreRewrite()}.disabled(r.job != nil || s.busy || d.automated)
                        .help("换回精简前的提示词与历史质检记录；不会删除已拍候选片。")
                }
            }
            ManualAcceptance(d:d,s:s,r:$r)
            if r.voice==nil,let hint=r.screenCue(in:d.book.parts[e].script) {Text(hint).font(.callout).foregroundStyle(.orange)}
            if let risk=r.speechRisk,r.voice==nil {Text(risk).font(.callout).foregroundStyle(.orange)}
            if r.keepTail != nil {
                Button("已保留旧片 · 恢复尾帧联动"){r.keepTail=nil}.disabled(r.job != nil || d.queueing(s))
            }
            if let id=r.job ?? r.media?.job,let p=s.jobs.first(where:{$0.id==id}) {
                Text(p.workflowPlan).font(.callout).foregroundStyle(iris).textSelection(.enabled)
                if let note=p.captureNotes {Text("拍摄前联合预检 · "+note).font(.caption).textSelection(.enabled)}
                if let plan=p.qcRepair {
                    Text(plan.heading+(p.renderedSteps.map{" · 实际 "+String($0)+" 步"} ?? p.shotRoute.map{" · 预计 "+String($0.steps)+" 步"} ?? "")).foregroundStyle(iris)
                }
            }else if r.included && r.job==nil {
                let batch=d.shootingRows
                let scope=batch.contains(where:{$0.0==e && $0.1==i}) ? batch:[(e,i)]
                let preview=d.book.previewSchedule(scope).dispatch(e,i)
                Text("预计 · "+preview.detail).font(.callout).foregroundStyle(iris)
                CaptureNotes(check:d.book.captureCheck(e,i))
                if let fix=r.qcRepair {Text("待"+fix.heading).foregroundStyle(iris)}
            }
            if r.job==nil {
                let candidates=d.book.missingCostumeCast(r.captureOnly)
                if !candidates.isEmpty && Set(candidates.map(\.name)).count==candidates.count {
                    Button("补绑角色并复检 · "+candidates.map(\.name).joined(separator:"、")){
                        r.refs.append(contentsOf:candidates.map(\.id))
                    }.disabled(s.busy)
                    .help("保留造型与现有参考图，补绑同名角色。只更新本镜，不提交生成。")
                }
            }
            if let job=r.job {
                Text("关联任务 "+job.uuidString).font(.caption).textSelection(.enabled)
                if let p=s.jobs.first(where:{$0.id==job}) {Text(p.status+" "+(p.receipt ?? "")).font(.caption)}
            }
            if let id=r.repairStart?.job ?? r.media?.repairStartJob {
                PromptHistory(title:"拆镜前段 · 提示词与工作流",id:id,jobs:s.jobs)
            }
            if let id=r.failedParts?.last {
                PromptHistory(title:"历史任务 · 提示词与工作流",id:id,jobs:s.jobs)
            }
            JoinNotes(book:d.book,e:e,i:i)
            if r.media != nil && r.job==nil {
                JoinPanel(pair:d.book.reviewBoundary(e,i),r:$r,protectsEnd:d.book.protectsOutPoint(e,i)).disabled(d.queueing(s))
                Button(d.queueing(s) ? "排队复核 · 发送参考图与接镜抽帧":"用图文模型复核 · 发送参考图与接镜抽帧"){
                    do {try d.productionLine.submit(.inspect(SingleCapture(d.book,e,i)),d,s)}
                    catch {d.failure=error.localizedDescription}
                }.disabled(d.productionLine.contains(r.id))
                    .help("包括可用的相邻镜头或上集末镜，检查实际出点与入点。")
            }
            if let report=r.media?.inspection {
                if let score=report.identityScore {Text("人物一致性 · \(score)/100").foregroundStyle(score>=85 ? Color.green:Color.orange)}
                let passed=d.book.acceptedShot(e,i)
                Text((passed ? "已通过 · ":d.book.joinChanged(e,i) ? "接镜待复核 · 上次记录 · ":"需复核 · ")+report.reason).foregroundStyle(passed ? Color.green:Color.orange)
                if !r.accepted && r.job==nil {
                    if let why=report.rootCause,!why.clean.isEmpty {
                        Text("修复员分析 · "+why).font(.callout).textSelection(.enabled)
                    }
                    if !report.correction.clean.isEmpty {
                        Text("建议调整 · "+report.correction).font(.callout).textSelection(.enabled)
                    }
                    let actual=r.media?.actualSteps ?? s.jobs.first(where:{$0.id==r.media?.job})?.renderedSteps
                    let fix=QualityRepair(report,attempt:1,steps:actual)
                    if let fix {
                        Text("修复建议 · "+fix.label+" · "+fix.suggestion).font(.callout).foregroundStyle(iris)
                    }else {Text("证据不足或原因不明确，建议手动复核。").font(.callout)}
                    HStack{
                        if fix != nil {
                            Button("按意见重做"){
                                do {
                                    let next=try d.book.repairPlan(e,i,report:report,previous:r.media?.qcRepair,steps:actual,used:0,limit:d.options.repairs)
                                    if let next {r.queueRepair(next)}
                                }catch{d.failure=error.localizedDescription}
                            }
                                .disabled(d.queueing(s)).help("保留原片，加入待拍列表。确认生成时才提交。")
                        }
                    }
                }
            }
            if !r.status.isEmpty {Text(r.job==nil ? ShotConcern.resumeStatus(r.status):r.status).font(.caption).foregroundStyle(iris)}
            if d.step==2 {details}else{cut.disabled(d.queueing(s))}
        }
    }
    func move(_ by:Int){
        d.book.parts[e].shots.swapAt(i,i+by);d.focus=i+by
    }
    var details:some View {
        VStack(alignment:.leading,spacing:10){
            let locked=d.queueing(s) || r.job != nil
            Group {
            Stepper("镜头时长 "+String(format:"%.2f 秒",Double(r.frames)/24),value:Binding(get:{max(1,(r.frames+23)/24)},set:{value in
                r.start=0;r.end=value*24
            }),in:1...15)
            Text("新镜头优先 10–15 秒。调整时长会从第 0 帧起算，超出原片长度需重新生成。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            BeatEditor(r:$r)
            ContinuityPanel(r:$r,art:d.book.art)
            }.disabled(locked)
            HStack {
                GuideButton(d:d,s:s,e:e,i:i)
                if r.guideID != nil {
                    Text(d.book.activeGuide(r)?.recipe.title ?? "辅助图已失效，请重新选择").font(.caption)
                    Button("取消辅助图"){
                        do{try d.book.selectGuide(nil,e,i)}catch{d.failure=error.localizedDescription}
                    }.disabled(locked)
                }
            }
            ShotReferenceGrid(items:d.book.pictures(r)).id(r.id)
            FrameDecisionButtons(d:d,s:s,e:e,i:i)
            ShotGuideStrip(s:s,r:r).id(r.id)
            Group {
            if d.book.sceneLock==true {
                let group=d.book.group(e,i)
                Text("同场镜头 "+group.map{String($0+1)}.joined(separator:"、")).font(.headline)
                Text(d.book.sceneGuide(e,i)).font(.caption).foregroundStyle(.secondary)
                TextField("本镜排除项，如路人、彩色风筝",text:Binding(get:{r.exclude ?? ""},set:{r.exclude=$0}))
            }
            HStack {
                Button("指定首帧…") {
                    let panel=NSOpenPanel();panel.allowedContentTypes=[.png,.jpeg]
                    if panel.runModal() == .OK,let url=panel.url {
                        s.perform(stage:"首帧质检"){d.stop=false;try await d.bindFrame(s,url,e,i,.first)}
                    }
                }.disabled(r.job != nil)
                if let url=r.firstFrame {
                    AssetThumbnail(file:ExhibitAsset(url:url,label:"指定首帧"),pixels:240).frame(width:120,height:68).clipped()
                    Text(r.lastFrame==nil ? "资产图供质检":"按首尾图引导").font(.caption)
                    Button("清除首帧"){r.firstFrame=nil}.disabled(r.job != nil)
                }
            }
            EndGuidePicker(d:d,s:s,r:$r,e:e,i:i)
            TextField("场次与空间关系",text:$r.scene)
            TextField("交给下一镜 · 焦点、位置、持物、朝向、情绪",text:$r.handoff,axis:.vertical)
            if !d.book.art.isEmpty {
                Text("出场资产 · 勾选后写入该镜提示词").font(.caption)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:145),alignment:.leading)]){
                    ForEach(d.book.art){art in
                        Toggle(art.name+" v\(art.version)",isOn:Binding(get:{r.refs.contains(art.id)},set:{v in
                            if v {r.refs.append(art.id)}else{r.refs.removeAll{$0==art.id};if r.photo==art.id{r.photo=nil}}
                        }))
                    }
                }
            }
            HStack{
                Toggle("智能多参考",isOn:Binding(get:{r.many ?? d.book.multi ?? false},set:{r.many=$0}))
                Toggle(r.autoTail==true ? "自动接上一镜尾帧":"接上一镜尾帧",isOn:Binding(get:{r.tail},set:{r.tail=$0;r.autoTail=false})).disabled(r.firstFrame != nil || (d.book.previous(e,i)==nil && !r.tail))
                Picker("参考",selection:$r.photo){
                    Text("无").tag(UUID?.none)
                    ForEach(d.book.art.filter{$0.image != nil && r.refs.contains($0.id)}){item in
                        Text(item.name+" v\(item.version)").tag(Optional(item.id))
                    }
                }.disabled(r.tail || (r.many ?? d.book.multi ?? false))
            }
            }.disabled(locked)
        }
    }
    var cut:some View{
        VStack(alignment:.leading){
            Picker("画面转场",selection:$r.cutEffect){
                Text("硬切").tag(String?.none)
                Text("淡入").tag(Optional("淡入"))
                Text("淡出").tag(Optional("淡出"))
            }
            Stepper("入点 \(r.start) 帧",value:$r.start,in:0...(r.end-1))
            Stepper("出点 \(r.end) 帧 · 24 fps",value:$r.end,in:(r.start+1)...max(r.end,r.usableFrames))
            ShotPolish(r:$r,book:d.book)
            DubEditor(d:d,s:s,r:$r,e:e,i:i)
            TextField("字幕 · 按当前镜头时长自动分行",text:$r.caption,axis:.vertical)
            HStack{
                Button("导入本镜配音…"){
                    let panel=NSOpenPanel();panel.allowedContentTypes=[.audio]
                    if panel.runModal() == .OK,let u=panel.url {
                        do{r.voice=try d.book.copyIn(u);r.voiceKey=nil;r.lines=nil}catch{d.failure=error.localizedDescription}
                    }
                }
                if r.voice != nil {Button("移除配音"){r.voice=nil;r.voiceKey=nil;r.lines=nil}}
            }
        }
    }
}

private struct PictureReviewRow:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let item:ArtItem
    var body:some View {
        HStack {
            if let check=d.book.lastCheck(item.id) {
                if d.book.needsStyleReview(item,check) {
                    Text("画风待复核 · 旧记录未核对当前画风").foregroundStyle(.orange)
                }else{
                    Text("上次检查 · "+check.statusText).foregroundStyle(check.admitted ? Color.green:Color.orange)
                }
                if check.file != item.image {
                    AssetThumbnail(file:ExhibitAsset(url:check.file,label:item.name+" · 上次送检"),pixels:160).frame(width:84,height:68)
                    Button("查看原图"){OriginalWindow.show(ExhibitAsset(url:check.file,label:item.name+" · 上次送检"))}.environment(\.isEnabled,true)
                }
            }else if item.image != nil {Text("待图片质检").foregroundStyle(.orange)}
            if item.image != nil {
                Button("复核当前图"){
                    s.perform(stage:"图片质检"){
                        d.stop=false
                        let report=try await d.inspectPicture(s,item,style:d.book.style,force:true)
                        d.message=report.label
                    }
                }
                if !item.locked && item.kind != "声线" {
                    Button("复核并锁定"){
                        let id=item.id
                        s.perform(stage:"图片复核并锁定"){
                            d.stop=false
                            let report=try await d.inspectPicture(s,item,style:d.book.style,force:true)
                            guard let k=d.book.art.firstIndex(where:{$0.id==id}) else{throw Issue("资产已变更")}
                            d.book.art[k].locked=true
                            try d.save()
                            d.message="\(item.name) · \(report.label) · 已锁定"
                        }
                    }.help("复核当前图，通过后锁定该资产")
                }
            }
        }.font(.callout)
    }
}

private struct AssetAuditControls:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @State private var plan:AssetAuditPlan?
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            HStack{
                Button(d.queueing(s) ? "排队批量复核全部资产":"批量复核全部资产"){plan=AssetAuditPlan(d.book)}
                    .disabled(!d.book.art.contains{$0.image != nil && $0.kind != "声线"})
                Text("全剧标准图 · 不受当前镜头筛选影响").font(.caption).foregroundStyle(.secondary)
            }
            if let report=d.auditReport,report.project==d.book.id {
                Text("本次复核 · "+report.summary).font(.callout)
                if !report.issues.isEmpty {
                    DisclosureGroup("查看待处理项"){
                        ForEach(report.issues.indices,id:\.self){i in Text(report.issues[i]).textSelection(.enabled)}
                    }.font(.caption)
                }
            }
        }.alert("批量复核全部资产？",isPresented:Binding(get:{plan != nil},set:{if !$0{plan=nil}}),presenting:plan){p in
            Button("取消",role:.cancel){}
            Button("仅复核"){start(p,false)}
            if !p.eligible.isEmpty {Button("复核并自动修复"){start(p,true)}}
        }message:{p in
            Text("检查 \(p.count) 张角色、造型、场景和道具标准图。跳过 \(p.items.count-p.count) 项缺图，不含衍生视角与风格变体。缩图将发送给图文模型，可能计费。\n只有明确不合格的自动生成图才重绘，每项一次，最多 \(p.eligible.count) 张，可能启动优云并计费。锁定、手动绑定、已拍摄或有任务的图片只检查。新图通过才替换，不拍视频。")
        }
    }
    private func start(_ p:AssetAuditPlan,_ repair:Bool){
        do {try d.productionLine.submit(.audit(p,repair),d,s)}catch {d.failure=error.localizedDescription}
    }
}

private struct StoryEchoPanel:View {
    let book:Drama,e:Int
    @State private var expanded=false
    var body:some View {
        DisclosureGroup("跨集呼应 · 拍摄建议",isExpanded:$expanded){
            if expanded {
                let rows=book.storyEchoes(e)
                VStack(alignment:.leading,spacing:9){
                    Text(rows.isEmpty ? "未发现可直接对照的重复线索。":"根据剧本重复线索建议构图，仅用于新分镜，不写入固定造型。").foregroundStyle(.secondary)
                    ForEach(rows,id:\.cue){r in
                        Text("第 \(r.first+1) "+(book.long ? "章":"集")+" → 当前 · "+r.cue).foregroundStyle(iris).bold()
                        Text("首次 · "+r.origin).foregroundStyle(.secondary).textSelection(.enabled)
                        Text("本次 · "+r.excerpt).textSelection(.enabled)
                        Text(r.technique).foregroundStyle(.secondary)
                    }
                }.font(.callout).frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }
}

private extension Drama {
    func deskAttention(_ item:ArtItem)->Bool {
        if item.kind=="道具",inactiveBookAssets.contains(item.id){return false}
        if item.pendingImage != nil || item.imageIssue?.clean.isEmpty==false {return true}
        if item.kind=="声线" {return false}
        guard !item.needsStandard,let check=lastCheck(item.id) else{return true}
        return !check.admitted || needsStyleReview(item,check)
    }
}
private struct CreationSteps:View {
    @Binding var selection:Int
    let labels:[String]
    let blocked:Bool
    private let names=["剧本与风格","资产制作","分镜与拍摄","剪辑与导出"]
    private let icons=["doc.text","person.2","film","scissors"]
    var body:some View{
        HStack(spacing:8){
            ForEach(0..<4,id:\.self){i in
                let active=selection==i
                Button{selection=i}label:{
                    HStack(spacing:11){
                        Image(systemName:icons[i]).font(.system(size:17,weight:.medium))
                            .frame(width:34,height:34).foregroundStyle(active ? graphite:iris)
                            .background(active ? iris:soft,in:RoundedRectangle(cornerRadius:10))
                        VStack(alignment:.leading,spacing:3){
                            Text("0\(i+1)   "+names[i]).font(.system(size:14,weight:.semibold)).foregroundStyle(active ? iris:ink)
                            Text(labels[i]).font(.callout).foregroundStyle(i==0 && blocked ? Color.orange:ink.opacity(0.68))
                        }.lineLimit(1)
                        Spacer(minLength:0)
                        if active {Circle().fill(iris).frame(width:6,height:6)}
                    }.padding(.horizontal,14).padding(.vertical,9)
                     .background(active ? iris.opacity(0.14):surface,in:RoundedRectangle(cornerRadius:13))
                     .overlay(RoundedRectangle(cornerRadius:13).stroke(active ? iris.opacity(0.7):Color.clear))
                     .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
            }
        }
    }
}

private struct CreationFinder:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let open:(Int,Int?,UUID?)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var category=0
    @FocusState private var typing:Bool
    private struct Hit:Identifiable {
        let episode:Int,shot:Int?,asset:UUID?,title:String,detail:String,kind:Int,pending:Bool
        var id:String {asset?.uuidString ?? "\(episode).\(shot ?? -1)"}
    }
    private var matches:[Hit] {
        var hits=[Hit]()
        let needle=query.clean.replacingOccurrences(of:" ",with:"")
        func add(_ hit:Hit,_ extra:String){
            guard category==0 || category==hit.kind || (category==4 && hit.pending) else{return}
            if needle.isEmpty || (hit.title+" "+hit.detail+" "+extra).replacingOccurrences(of:" ",with:"").localizedCaseInsensitiveContains(needle){hits.append(hit)}
        }
        for (e,p) in d.book.parts.enumerated(){
            let label="第 \(e+1) "+(d.book.long ? "章":"集")
            let failure=p.pendingWriting?.failure
            add(Hit(episode:e,shot:nil,asset:nil,title:label+"   "+p.name,detail:failure ?? "\(p.shots.count) 镜 · \(p.script.count) 字",kind:1,pending:failure != nil || p.shots.isEmpty),p.script)
            let todo=Set(d.book.work(e..<(e+1)).map{$0.1})
            for (i,r) in p.shots.enumerated(){
                let state=r.included ? (todo.contains(i) ? "待制作":r.stage(d.book.fresh(e,i))):"未选用"
                add(Hit(episode:e,shot:i,asset:nil,title:label+"   第 \(i+1) 镜    "+r.scene,detail:state+" · "+(r.caption.isEmpty ? r.framePrompt:r.caption),kind:2,pending:todo.contains(i) || r.needsRepair || r.needsSplitReview),r.prompt+" "+r.handoff+" "+p.name+" 第\(i+1)镜")
            }
        }
        for item in d.book.art {
            let pending=d.book.deskAttention(item)
            add(Hit(episode:d.episode,shot:nil,asset:item.id,title:item.kind+"   "+item.name,detail:item.imageIssue ?? (item.pendingImage != nil ? "待核对":item.detail),kind:3,pending:pending),item.drawingPrompt ?? "")
        }
        return hits
    }
    var body:some View {
        let results=matches
        VStack(alignment:.leading,spacing:16){
            HStack{Text("快速定位").font(.title2.bold());Spacer();Button("关闭"){dismiss()}.keyboardShortcut(.cancelAction)}
            TextField("搜索集名、镜号、对白、提示词或资产名称",text:$query).focused($typing).font(.title3).textFieldStyle(.roundedBorder)
            HStack{
                Picker("",selection:$category){
                    Text("全部").tag(0);Text(d.book.long ? "章节":"分集").tag(1);Text("镜头").tag(2);Text("资产").tag(3);Text("待处理").tag(4)
                }.pickerStyle(.segmented).labelsHidden()
                Text("\(results.count) 项").foregroundStyle(.secondary)
            }
            ScrollView{
                LazyVStack(spacing:6){
                    if results.isEmpty {Text("没有匹配项，试试其他关键词或切换分类").foregroundStyle(.secondary).padding(30)}
                    ForEach(results){hit in
                        Button{open(hit.episode,hit.shot,hit.asset)}label:{
                            HStack(spacing:12){
                                Image(systemName:hit.kind==1 ? "doc.text":hit.kind==2 ? "film":"photo").foregroundStyle(iris).frame(width:24)
                                VStack(alignment:.leading,spacing:5){
                                    Text(hit.title).bold()
                                    Text(hit.detail).font(.callout).foregroundStyle(.secondary)
                                }.lineLimit(1)
                                Spacer()
                                if hit.pending {Text("待处理").font(.caption).foregroundStyle(.orange)}
                                Image(systemName:"chevron.right").foregroundStyle(.secondary)
                            }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(22).frame(width:710,height:510).background(graphite).onAppear{typing=true}
    }
}

struct ShotReferenceGrid:View {
    let items:[ArtItem]
    var body:some View {
        let images=items.filter{$0.image != nil}
        if !images.isEmpty {
            VStack(alignment:.leading,spacing:8) {
                Text("本镜参考图 · "+String(images.count)+" 张").font(.callout.bold())
                LazyVGrid(columns:[GridItem(.adaptive(minimum:94,maximum:140),spacing:8)],alignment:.leading,spacing:10){
                    ForEach(images.indices,id:\.self){i in
                        let item=images[i]
                        if let image=item.image {
                            VStack(spacing:4){
                                AssetThumbnail(file:ExhibitAsset(url:image,label:item.name),pixels:340)
                                    .frame(maxWidth:.infinity).frame(height:82).clipShape(RoundedRectangle(cornerRadius:7))
                                Text(item.name).font(.caption).lineLimit(1).truncationMode(.middle).help(item.name)
                            }.frame(maxWidth:.infinity)
                        }
                    }
                }
            }
        }
    }
}

private struct JointReviewPanel:View {
    @ObservedObject var s:Studio
    @State private var refresh=0
    @State private var note=""
    @State private var fixing=false
    @ObservedObject var d:Director
    @Environment(\.dismiss) private var dismiss
    @State private var rows=[JointResult]()
    @State private var busy=true
    @State private var pending=false
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("拍摄前联合预检").font(.title2.bold())
                if busy {ProgressView().controlSize(.small)}
                Spacer()
                Button("重新预检"){refresh+=1}.disabled(busy || fixing)
                Button("关闭"){dismiss()}.keyboardShortcut(.cancelAction).disabled(fixing)
            }
            if !note.isEmpty {Text(note).foregroundStyle(iris).textSelection(.enabled)}
            Text("按所选集数检查启用镜头。预检只读。开启智能调度和自动修复后，可修复的绑定冲突每轮最多两次文本请求，逐次复检。阻塞未解除的镜头暂缓拍摄。手动修复仅发送文字，不开优云。")
                .foregroundStyle(.secondary)
            HStack {
                Text("已查 \(rows.count) 镜  ·  待处理或等待 \(rows.filter{$0.blocked}.count) 镜").monospacedDigit()
                Spacer()
                Toggle("只看待处理和建议",isOn:$pending)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    ForEach(rows.filter{!pending || $0.blocked || $0.status=="建议核对"}) { row in
                        VStack(alignment:.leading,spacing:8) {
                            HStack {
                                Text("第 \(row.episode+1) 集 · 第 \(row.index+1) 镜").bold()
                                Text(row.status).foregroundStyle(row.blocked || row.status=="建议核对" ? Color.orange:aqua)
                                Spacer()
                                if row.status != "等待接镜",d.book.parts.indices.contains(row.episode),
                                   d.book.parts[row.episode].shots.indices.contains(row.index),
                                   JointRepairCase(d.book,row.episode,row.index) != nil {
                                    Button("DeepSeek 修复并复检"){
                                        fixing=true;note="正在核对当前问题与历史记录…"
                                        Task { @MainActor in
                                            defer {fixing=false;refresh+=1}
                                            do {note=try await d.jointRepair(s,row.episode,row.index,manual:true)}
                                            catch {note="未完成 · "+error.localizedDescription}
                                        }
                                    }.disabled(busy || fixing || s.busy)
                                }
                                Button("定位镜头"){
                                    guard d.book.parts.indices.contains(row.episode),
                                        let i=d.book.parts[row.episode].shots.firstIndex(where:{$0.id==row.id}) else{return}
                                    d.browse(row.episode,i,whileWorking:d.queueing(s));dismiss()
                                }.disabled(fixing)
                            }
                            Text(row.detail).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        }.padding(14).background(iris.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
                    }
                    if !busy && !rows.contains(where:{!pending || $0.blocked || $0.status=="建议核对"}) {
                        Text(pending ? "没有待处理项或建议":"所选范围暂无启用镜头")
                    }
                }
            }
        }.padding(24).frame(minWidth:650,idealWidth:820,minHeight:400,idealHeight:610)
        .interactiveDismissDisabled(fixing)
        .task(id:refresh) {
            busy=true;rows=[]
            let book=d.book
            var held=Set<UUID>()
            for e in d.range where book.parts.indices.contains(e) {
                for (i,shot) in book.parts[e].shots.enumerated() where shot.included {
                    if Task.isCancelled {return}
                    let row=book.jointResult(e,i,held:held)
                    if row.blocked {held.insert(row.id)}
                    rows.append(row)
                    await Task.yield()
                }
            }
            busy=false
        }
    }
}
