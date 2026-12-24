import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import AVFoundation
import CryptoKit

struct ScienceBook:Codable,Equatable,Identifiable {
    var id=UUID()
    var title:String
    var pages:[String]
    var unit:String
    static func load(_ url:URL)throws->Self {
        guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=100_000_000 else{throw Issue("文件超过 100 MB，请按章导入")}
        var pages=[String](),unit="页"
        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let doc=PDFDocument(url:url),!doc.isLocked,doc.pageCount<=2000 else{throw Issue("请提供可读取、未加密且不超过 2000 页的 PDF")}
            var n=0
            for i in 0..<doc.pageCount {
                let row=doc.page(at:i)?.string ?? "";n+=row.count
                guard n<=2_000_000 else{throw Issue("请分册导入")}
                pages.append(row)
            }
        case "epub":
            unit="节"
            let task=Process(),pipe=Pipe()
            task.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
            let file=Bundle.main.url(forResource:"science_epub",withExtension:"py") ?? URL(fileURLWithPath:#filePath).deletingLastPathComponent().appendingPathComponent("science_epub.py")
            task.arguments=["-I",file.path,url.path];task.standardOutput=pipe;task.standardError=FileHandle.nullDevice
            try task.run();let bytes=pipe.fileHandleForReading.readDataToEndOfFile();task.waitUntilExit()
            guard task.terminationStatus==0 else{throw Issue("EPUB 无法读取，请用未加密、含正文的标准 EPUB 或导出 TXT")}
            pages=try JSONDecoder().decode([String].self,from:bytes)
        default:
            unit="段"
            let text=try String(contentsOf:url,encoding:.utf8)
            guard text.count<=2_000_000 else{throw Issue("请分册导入")}
            var rest=text[...]
            while !rest.isEmpty {let chunk=rest.prefix(2800);pages.append(String(chunk));rest=rest.dropFirst(chunk.count)}
        }
        guard pages.contains(where:{!$0.clean.isEmpty}) else{throw Issue("未找到可选中文字，扫描件请先做文字识别")}
        return Self(title:url.deletingPathExtension().lastPathComponent,pages:pages,unit:unit)
    }
}
struct ScienceDesk:Codable,Equatable {
    var topics=SciencePlay.topics+ScienceSeason.topics
    var speaker="Tingting"
    var plans=[UUID:ScienceTopic]()
    static func overlap(_ text:String,_ docs:[String])->Bool {
        func norm(_ x:String)->String {String(x.filter{$0.isLetter || $0.isNumber}).lowercased()}
        let v=Array(norm(text)),sources=docs.map(norm)
        guard v.count>=20 else{return false}
        return (0...(v.count-20)).contains{i in
            let sample=String(v[i..<(i+20)])
            return sources.contains{$0.contains(sample)}
        }
    }
    static func research(_ client:Client,_ model:String,_ inputs:[String],_ refs:[String],_ angle:String,_ experience:String,drama:Bool=false,ensemble:[ScienceActor]=[])async throws->[ScienceTopic] {
        guard inputs.count==2,refs.count==2,inputs.allSatisfy({(30...4500).contains($0.count)}),inputs[0].clean != inputs[1].clean else{throw Issue("请选两份独立材料，每份选取 30–4500 字的相关摘录")}
        let rules=drama ? SciencePlay.rules : """
        你是科普编辑。只依据两份资料提炼共同知识点，优选一个明确学科。给出两个不同切入点，分别评估趣味、可视化、传播潜力，各0到10整数，不预测真实流量。
        每题六段原创旁白，先抛问题，再解释机制、数字、反例、局限并收尾。每段26到40个汉字。区分事实、假设和推演。绝不复制原书的措辞、比喻、故事结构、人物和插图。
        JSON {"topics":[{"title":"标题","field":"学科","point":"核心知识","scores":[8,9,7],"scenes":[{"label":"短标题","note":"简要公式或结论","text":"中文旁白","path":"本机图解或FLUX配图或H3动态","visual":"英文独立画面提示词，不带字"}]}]}。
        数值、文字与图表交本机，静物用FLUX，复杂动作才用H3。不可将假设写成事实。
        """
        let design=ensemble.map{["name":$0.name,"species":$0.species,"design":$0.design]}
        let reply=try await client.writingReply(model:model,rules:rules,input:["sources":inputs,"angle":angle,"experience":experience,"ensemble":design])
        guard let values=reply["topics"] as? [Obj],!values.isEmpty else{throw Issue("选题格式无效，原资料已保留")}
        var result=[ScienceTopic]()
        for value in values.prefix(2) {
            try Task.checkCancellation()
            guard let title=value["title"] as? String,!title.clean.isEmpty,let point=value["point"] as? String,
                  let field=value["field"] as? String,let scores=value["scores"] as? [Int],scores.count==3,scores.allSatisfy({(0...10).contains($0)}),
                  let rows=value["scenes"] as? [Obj],rows.count==(drama ? 7:6) else{continue}
            let play=drama ? try? JSONDecoder().decode(SciencePlay.self,from:JSONSerialization.data(withJSONObject:value)) : nil
            if drama && play==nil {continue}
            let scenes=rows.compactMap{r -> ScienceScene? in
                if drama {
                    guard let label=r["label"] as? String,let note=r["note"] as? String,let words=r["text"] as? String,let visual=r["visual"] as? String else{return nil}
                    return ScienceScene(label:label,note:note,text:words,path:"H3动态",visual:visual,cast:r["cast"] as? [String],exit:r["exit"] as? String,usesProp:r["usesProp"] as? Bool)
                }
                guard let name=r["label"] as? String,let note=r["note"] as? String,let words=r["text"] as? String,(12...48).contains(words.count),
                      let path=r["path"] as? String,["本机图解","FLUX配图","H3动态"].contains(path),let visual=r["visual"] as? String,!visual.clean.isEmpty else{return nil}
                return ScienceScene(label:name,note:note,text:words,path:path,visual:visual)
            }
            guard scenes.count==rows.count else{continue}
            try play?.validate(scenes)
            if let play,play.cast.contains(where:{a in ensemble.contains(where:{$0.name==a.name && $0 != a})}) {continue}
            var topic=ScienceTopic(title:title,field:field,point:point,refs:refs,scenes:scenes,scores:scores,play:play)
            let check=try await client.writingReply(model:model,rules:"独立逐段审稿。检查科学事实、数值、单位、因果、假设、著作权表达和编排风险。两份摘录都须独立支持核心知识。若资料冲突、证据不足、复述独创表达或有未证实断言，pass 为 false。返回 JSON {\"pass\":true,\"reason\":\"逐项依据和局限\",\"quotes\":[\"资料一连续原文8到40字\",\"资料二连续原文8到40字\"]}，证据只供内部核对。",input:["sources":inputs,"proposal":value])
            let quotes=check["quotes"] as? [String] ?? []
            let cited=quotes.count==2 && zip(inputs,quotes).allSatisfy{(8...40).contains($1.count) && $0.contains($1)}
            let copied=overlap(([title,topic.script]+scenes.map(\.note)+(play?.cast.map(\.design) ?? [])).joined(),inputs)
            topic.evidence=cited ? quotes:[]
            topic.approved=cited && !copied && check["pass"] as? Bool==true && !(check["reason"] as? String ?? "").clean.isEmpty
            topic.audit=(copied ? "发现连续 20 字相同，请重写。":"")+(cited ? "":"证据无法定位。")+(check["reason"] as? String ?? "审稿结果不完整")
            result.append(topic)
        }
        guard !result.isEmpty else{throw Issue("未得到完整分镜方案，请缩小选题范围后重试")}
        return result.sorted{$0.total>$1.total}
    }
}

extension ScienceBook {
    static var library:URL {FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("studio.zhijia.yun/ScienceBooks")}
    func save()throws{
        try FileManager.default.createDirectory(at:Self.library,withIntermediateDirectories:true)
        try JSONEncoder().encode(self).write(to:Self.library.appendingPathComponent(id.uuidString+".json"),options:.atomic)
    }
    static func all()->[Self]{
        let urls=(try? FileManager.default.contentsOfDirectory(at:library,includingPropertiesForKeys:nil)) ?? []
        return urls.filter{$0.pathExtension=="json"}.compactMap{try? JSONDecoder().decode(Self.self,from:Data(contentsOf:$0))}.sorted{$0.title<$1.title}
    }
}

extension Director {
    func stageScience(_ topics:[ScienceTopic])throws {
        if topics.contains(where:{$0.play != nil}) {try stagePlay(topics);return}
        guard book.science?.plans.values.contains(where:{$0.play != nil}) != true else{throw Issue("请为图解另建科普项目")}
        guard let desk=book.science,!topics.isEmpty,topics.allSatisfy({$0.approved && $0.scenes.count==6}) else{throw Issue("请先解决科学与来源核验问题")}
        let fresh=book.parts.count==1 && book.parts[0].script.clean.isEmpty && book.parts[0].shots.isEmpty
        var next=book
        if fresh {next.parts=[]}
        let begin=next.parts.count
        for topic in topics {
            guard !next.science!.plans.values.contains(where:{$0.id==topic.id}) else{throw Issue(topic.title+" 已加入制作，请直接续跑")}
            var part=Chapter(name:"第 \(next.parts.count+1) 集 "+topic.title,script:topic.script,seconds:60)
            for scene in topic.scenes {
                let route=scene.path
                var r=Reel(scene:scene.label,prompt:scene.visual.isEmpty ? scene.label+" · "+scene.note:scene.visual,caption:scene.text,end:240,tightDub:true)
                if route=="FLUX配图" {
                    var a=ArtItem(kind:"场景",name:topic.title+" · "+scene.label,detail:scene.note)
                    a.drawingPrompt=next.style+"\n"+scene.visual+" No typography, no lettering, no charts or labels."
                    next.art.append(a);r.refs=[a.id]
                }
                r.status="科普 · "+route;part.shots.append(r)
            }
            next.science?.plans[part.id]=topic;next.parts.append(part)
        }
        next.narrator=desk.speaker
        if fresh && topics.count==6 {next.title=ScienceSeason.name}
        book=next;episode=begin;focus=0;step=0;resetShootingRange()
        try save()
    }
    func makeScience(_ s:Studio,scope:Range<Int>)async throws {
        guard let desk=book.science,!scope.isEmpty,let size=VideoFormat(rawValue:book.width)?.size else{throw Issue("请选择科普分集")}
        let id=book.id
        for e in scope {
            let p=book.parts[e]
            guard let plan=desk.plans[p.id],plan.approved,plan.scenes.count==p.shots.count,p.script==plan.script,
                  zip(plan.scenes,p.shots).allSatisfy({$0.text==$1.caption && $0.label==$1.scene}) else{throw Issue(p.name+" · 请从科普工作台加入已核验选题。改稿后需重新审稿，手动分镜可使用原拍摄流程。")}
        }
        stop=false;s.pause=false;s.directing=true
        defer{s.directing=false;s.active=nil;s.monitorAfterInterruption()}
        func checkpoint()throws {
            if stop || s.pause || Task.isCancelled {throw CancellationError()}
            guard book.id==id else{throw Issue("工程已切换，停止科普制作")}
        }
        let folder=book.directory.appendingPathComponent("科普图解")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        if !book.libraryStandards.isEmpty {
            try await prepareLibrary(s,budget:options.proposed(for:book,scope:scope).pictures)
        }
        for e in scope {
            try checkpoint()
            let plan=desk.plans[book.parts[e].id]!
            var dynamic=[(Int,Int)]()
            for (i,scene) in plan.scenes.enumerated(){
                try checkpoint()
                let r=book.parts[e].shots[i]
                guard r.included else{continue}
                if scene.path=="H3动态" {if !book.fresh(e,i) || r.job != nil {dynamic.append((e,i))};continue}
                guard r.job==nil else{throw Issue("第 \(e+1) 集第 \(i+1) 镜有任务号，请先核对回执")}
                if book.fresh(e,i) {continue}
                let image=book.pictures(r).first?.image
                if scene.path=="FLUX配图",image==nil {throw Issue("请先补齐配图")}
                let url=folder.appendingPathComponent(UUID().uuidString+".mp4")
                s.status="第 \(e+1) 集 · \(scene.path) · \(i+1)/6"
                let key=book.fingerprint(e,i)
                try await ScienceMotion.render(scene,index:i,frames:r.end,size:size,output:url,image:scene.path=="FLUX配图" ? image:nil)
                try checkpoint()
                guard book.parts[e].shots[i]==r,book.fingerprint(e,i)==key else{throw Issue("图解生成期间镜头已变更，未覆盖原片")}
                let take=Take(url:url,availableFrames:r.end,signature:key)
                book.parts[e].shots[i].takes.append(take);book.parts[e].shots[i].chooseTake(take.id)
                book.parts[e].shots[i].status="已生成 · "+scene.path
                try save()
            }
            if !dynamic.isEmpty {
                try await shootBatch(s,rows:dynamic,inspect:true)
                try checkpoint()
            }
            guard book.parts[e].shots.indices.allSatisfy({i in
                let r=book.parts[e].shots[i]
                return !r.included || (book.fresh(e,i) && (plan.scenes[i].path != "H3动态" || book.acceptedShot(e,i)))
            }) else{throw Issue("第 \(e+1) 集有未完成或待质检镜头，保留进度。")}
            s.status="第 \(e+1) 集 · 旁白、配乐与字幕"
            try await soundtrack(FilmOptions(),socket:s.tunnel?.socket,only:e..<(e+1),studio:s)
            try checkpoint()
            s.status="第 \(e+1) 集 · 合成与成片质检"
            try await deliver([e..<(e+1)],burn:true)
            if let url=book.exports.last {
                try plan.refs.joined(separator:"\n").write(to:url.deletingLastPathComponent().appendingPathComponent("科普来源.txt"),atomically:true,encoding:.utf8)
            }
        }
        s.status="科普成片已导出 · 到作品库查看与发布"
    }
}

struct SciencePanel:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @Environment(\.dismiss) private var dismiss
    @State private var books=[ScienceBook]()
    @State private var selected=[0,0];@State private var pages=[0,0];@State private var texts=["",""];@State private var refs=["",""]
    @State private var query="";@State private var angle="";@State private var status="";@State private var running=false
    @State private var chosen:UUID?
    @State private var tab=0
    @State private var dramatic=true
    private var topics:[ScienceTopic] {d.book.science?.topics ?? []}
    private var shown:[ScienceTopic]{topics.filter{($0.play != nil)==dramatic && (query.clean.isEmpty || ($0.title+$0.field+$0.point).localizedCaseInsensitiveContains(query))}}
    private func fill(_ i:Int){
        guard books.indices.contains(selected[i]) else{return}
        let b=books[selected[i]]
        guard b.pages.indices.contains(pages[i]) else{return}
        texts[i]=String(b.pages[pages[i]].prefix(4500));refs[i]=b.title+" · 第 \(pages[i]+1) "+b.unit
    }
    private func source(_ i:Int)->some View {
        VStack(alignment:.leading,spacing:10){
            Text(i==0 ? "主资料":"独立核对资料").font(.headline).foregroundStyle(iris)
            if !books.isEmpty {
                HStack{
                    Picker("书籍",selection:$selected[i]){
                        ForEach(books.indices,id:\.self){j in Text(books[j].title).tag(j)}
                    }.labelsHidden().onChange(of:selected[i]){_,_ in pages[i]=0;fill(i)}
                    let b=books[selected[i]]
                    Stepper("\(pages[i]+1) / \(b.pages.count) "+b.unit,value:$pages[i],in:0...max(0,b.pages.count-1)).onChange(of:pages[i]){_,_ in fill(i)}
                    Button("取文"){fill(i)}
                }
            }
            TextField("作者、书名与页码或独立来源网址",text:$refs[i])
            TextEditor(text:$texts[i]).font(.body).padding(6).frame(minHeight:160).background(soft,in:RoundedRectangle(cornerRadius:10))
            Text("选段 \(texts[i].count) 字 · 取文最多 4500 字，可编辑").foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity)
    }
    private func loadBook(){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.pdf,.plainText,UTType(filenameExtension:"epub") ?? .data]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        running=true;status="正在本地提取文字…"
        Task {
            defer{running=false}
            do {
                let book=try await Task.detached{let b=try ScienceBook.load(url);try b.save();return b}.value
                let slot=refs[0].isEmpty ? 0:1
                books.append(book);selected[slot]=books.count-1;pages[slot]=0;fill(slot)
                status="已保存本机文本 · "+book.title
            }catch{status=error.localizedDescription}
        }
    }
    private func research(){
        guard refs.allSatisfy({!$0.clean.isEmpty}),refs[0].clean != refs[1].clean else{status="请分别填写两个不同来源。";return}
        let project=d.book.id
        running=true;status="提取知识点、编写原创分镜、核验引文与科学结论…"
        Task {
            defer{running=false}
            do {
                let w=try s.unifiedWriter()
                let list=try await ScienceDesk.research(w.client,w.model,texts,refs,angle,Evo.instruction(.story,d.book,project.uuidString),drama:dramatic,ensemble:dramatic ? d.book.art.filter{$0.kind=="角色"}.map{ScienceActor(name:$0.name,design:$0.detail,species:$0.fauna ?? "人类")}:[])
                guard d.book.id==project else{throw Issue("项目已改变，未写入")}
                d.book.science?.topics.insert(contentsOf:list,at:0)
                try d.save();chosen=list.first?.id;query="";tab=1;status="已生成 \(list.count) 个选题 · 请复核原文与单位"
            }catch{status=error.localizedDescription}
        }
    }
    private func add(_ list:[ScienceTopic]){
        do{try d.stageScience(list);dismiss()}catch{status=error.localizedDescription}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16){
            HStack{
                Picker("",selection:$dramatic){Text("角色动画剧").tag(true);Text("原理图解").tag(false)}.pickerStyle(.segmented).frame(width:240)
                Label("科普创作",systemImage:"atom").font(.title.bold()).foregroundStyle(iris)
                Spacer()
                Picker("",selection:$tab){Text("知识库").tag(0);Text("选题与审稿").tag(1)}.pickerStyle(.segmented).frame(width:260)
                Button("完成"){dismiss()}
            }
            if tab==0 {
                HStack {
                    Button("导入 PDF / TXT / EPUB"){loadBook()}.solid()
                    Text("仅保存本机文本，不提取书中图片。也可直接粘贴两份资料。").foregroundStyle(.secondary)
                }
                HStack(spacing:24){source(0);source(1)}
                TextField("想讲给谁听？输入学科、受众、叙事角度或想要核实的问题",text:$angle)
                Text("研究会将两栏摘录、动画角色设定、选题要求及已启用的经验提示发送给统一写作模型，可能计费。请仅使用有权处理的内容。").font(.callout)
                Button("DeepSeek 提炼知识点并交叉审稿"){research()}.solid()
            }else{
                HStack{
                    TextField("搜索学科、选题、知识点",text:$query)
                    if dramatic {Text("首季 · 万一事务所").foregroundStyle(iris)} else {Picker("固定旁白",selection:Binding(get:{d.book.science?.speaker ?? "Tingting"},set:{v in d.book.science?.speaker=v;d.book.narrator=v})){
                        ForEach(SoundStage.voices,id:\.self){Text($0).tag($0)}
                    }.frame(width:250)}
                    Button("加入首季未导入集"){add(topics.filter{topic in (topic.play != nil)==dramatic && topic.scenes.first?.kind != 6 && d.book.science?.plans.values.contains(where:{$0.id==topic.id}) != true})}
                }
                HStack(alignment:.top,spacing:18){
                    ScrollView{
                        VStack(alignment:.leading,spacing:10){
                            ForEach(shown){topic in
                                Button{chosen=topic.id}label:{
                                    VStack(alignment:.leading,spacing:6){
                                        Text(topic.title).bold().lineLimit(2)
                                        Text(topic.field+" · "+(topic.approved ? "可制作":"需重审")).foregroundStyle(topic.approved ? aqua:.orange)
                                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(chosen==topic.id ? iris.opacity(0.23):soft,in:RoundedRectangle(cornerRadius:12))
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(width:238)
                    if let t=shown.first(where:{$0.id==chosen}) ?? shown.first {
                        ScrollView {
                            VStack(alignment:.leading,spacing:12){
                                Text(t.point).font(.title2.bold())
                                if let p=t.play {
                                    Text(p.place+"  ·  "+p.prop).foregroundStyle(iris)
                                    ForEach(p.cast,id:\.name){a in Text(a.name+"  /  "+a.design)}
                                }
                                if t.total>0 {Text("趣味 / 可视化 / 传播潜力（满分 10）  "+t.scores.map{String($0)}.joined(separator:" / "))}
                                Text(t.audit).foregroundStyle(t.approved ? aqua:.orange)
                                ForEach(t.refs.indices,id:\.self){i in
                                    Text(t.refs[i]).textSelection(.enabled)
                                    if t.evidence.indices.contains(i){Text("原文核对  "+t.evidence[i]).foregroundStyle(.secondary)}
                                }
                                ForEach(t.scenes){r in
                                    Divider();Text(r.label+"   ·   "+r.path+"   ·   "+r.note).bold().foregroundStyle(iris)
                                    Text(r.text)
                                    if let exit=r.exit {Text("镜尾 · "+exit).foregroundStyle(aqua)}
                                    if r.visual != r.note && !r.visual.isEmpty {Text(r.visual).font(.callout).foregroundStyle(.secondary)}
                                }
                            }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                        }.frame(maxWidth:.infinity)
                    }else{Text("没有匹配的选题")}
                }
                HStack{
                    Text("来源核验和文字重合检查仅辅助审稿，发布前请人工复核。").foregroundStyle(.secondary)
                    Spacer()
                    if let t=shown.first(where:{$0.id==chosen}) ?? shown.first {
                        if !t.approved {Button("返回资料重写"){angle=t.title+" · "+t.audit;tab=0}}
                        Button("加入制作 · \(t.scenes.count) 镜"){add([t])}.solid().disabled(!t.approved)
                    }
                }
            }
            if !status.isEmpty {Text(status).foregroundStyle(.orange).lineLimit(3).textSelection(.enabled)}
        }.padding(24).frame(width:960,height:610).background(graphite).preferredColorScheme(.dark)
        .disabled(running).interactiveDismissDisabled(running)
        .onAppear{books=ScienceBook.all();tab=1;chosen=topics.first?.id}
    }
}
