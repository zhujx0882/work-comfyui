import SwiftUI

enum LookLevel:Int,CaseIterable {
    case show,scene,shot
    var label:String {["全剧","场次","镜头"][rawValue]}
}
struct LookChange {
    var book:Drama
    var primary=Set<UUID>(),linked=Set<UUID>()
    var all:Set<UUID> {primary.union(linked)}
}
extension Drama {
    var inFlight:Bool {lookJob != nil || guides?.contains(where:\.pending)==true || art.contains{$0.pendingImage != nil} || parts.contains{$0.shots.contains{$0.job != nil}}}
    func look(_ r:Reel)->String {r.localLook ?? r.sceneLook ?? style}
    func styledArt(_ r:Reel)->[ArtItem] {
        art.map{a in
            var b=a
            if let variant=a.variants?[look(r)] {b.image=variant}
            return b
        }
    }
    func lookPlan(_ level:LookLevel,_ e:Int,_ i:Int,_ value:String?)->LookChange {
        var copy=self
        if level == .show {copy.style=value ?? ""}
        else if parts.indices.contains(e),parts[e].shots.indices.contains(i) {
            if level == .shot {copy.parts[e].shots[i].localLook=value}
            else {
                let key=parts[e].shots[i].sceneID ?? UUID()
                for j in group(e,i) {
                    copy.parts[e].shots[j].sceneID=key
                    copy.parts[e].shots[j].sceneLook=value
                }
            }
        }
        var plan=LookChange(book:copy),carry=false
        for part in parts.indices {
            for j in parts[part].shots.indices {
                let old=parts[part].shots[j],new=copy.parts[part].shots[j]
                guard old.included else{continue}
                if look(old) != copy.look(new) {plan.primary.insert(old.id);carry=true}
                else if old.tail && carry {plan.linked.insert(old.id)}
                else {carry=false}
            }
        }
        return plan
    }
    var hasFilmedMaterial:Bool {
        !exports.isEmpty || parts.contains{$0.shots.contains{!$0.takes.isEmpty || $0.choice != nil}}
    }

    func choosingLook(_ level:LookLevel,_ e:Int,_ i:Int,_ value:String?)throws->Drama {
        guard !inFlight else{throw Issue("有任务等待核对，请先在任务中心确认。")}
        guard parts.indices.contains(e),level == .show || parts[e].shots.indices.contains(i) else{throw Issue("请重新选择镜头。")}
        let plan=lookPlan(level,e,i,value)
        guard hasFilmedMaterial,!plan.primary.isEmpty else{return plan.book}
        var copy=try edition(plan,plan.all)
        // The default path never creates a selective re-shoot queue.
        copy.sceneSelection=nil
        return copy
    }

    func edition(_ plan:LookChange,_ selected:Set<UUID>)throws->Drama {
        guard !inFlight,plan.book.id==id,selected.isSubset(of:plan.all) else{throw Issue("请先核对待处理任务和选择范围")}
        var result=plan.book
        result.id=UUID();result.title=title+" · 调色版";result.exports=[]
        var carry=false
        for e in parts.indices {
            for i in parts[e].shots.indices {
                let r=parts[e].shots[i]
                guard r.included else{continue}
                if selected.contains(r.id) {
                    if plan.linked.contains(r.id) && !carry {throw Issue("请先选择接续链上游镜头")}
                    result.parts[e].shots[i].keepTail=nil
                    carry=true
                }else{
                    if plan.primary.contains(r.id){result.parts[e].shots[i].localLook=look(r)}
                    if carry && r.tail && fresh(e,i) {result.parts[e].shots[i].keepTail=r.choice
                        result.parts[e].shots[i].keptPrior=previous(e,i)?.choice
                        result.parts[e].shots[i].keptEdge=previous(e,i)?.end}
                    carry=false
                }
            }
        }
        return result
    }
}
enum Looks {
    static let defaultPreset=("日系动画","Hand-drawn cel animation, crisp outlines, luminous painted backgrounds",0x7365b6)
    static let presets=[
        ("电影写实","Cinematic realism, natural skin, soft directional light, fine film grain",0x475970),
        ("复古胶片","Vintage 35mm film, warm amber highlights, muted colors, gentle halation",0xb67c48),
        ("水彩插画","Watercolor illustration, translucent pigments, textured paper, soft edges",0x609fa7),
        ("国风水墨","Chinese ink wash, expressive strokes, rice paper, negative space",0x44564e),
        defaultPreset,
        ("三维动画","Stylized 3D animation, tactile materials, soft global illumination",0x3876a0),
        ("赛博朋克","Cyberpunk neon, magenta and teal reflections, atmospheric haze",0x98266e),
        ("现代写实","Contemporary live-action realism, lifelike skin texture, believable fabrics, natural daylight, restrained true-to-life colors, grounded locations",0x427c85)]
}
@MainActor extension Director {
    func selectLook(_ level:LookLevel,_ e:Int,_ i:Int,_ value:String?)throws {
        let updated=try book.choosingLook(level,e,i,value)
        guard updated != book else{try save();return}
        if updated.id==book.id {
            book=updated
            try save()
            message=level.label+"风格已保存。"
        }else{
            let state=(episode,focus,step,all,first,last,trial)
            try open(updated,new:true)
            (episode,focus,step,all,first,last,trial)=state
            message="已另存调色版，原项目和成片已保留。未提交生成。"
        }
    }
    func previewLook(_ s:Studio,_ style:String,_ e:Int,_ i:Int)async throws->URL {
        guard s.ready || s.managed else{throw Issue("请先在系统设置连接优云")}
        let r=book.parts[e].shots.indices.contains(i) ? book.parts[e].shots[i]:nil
        let subject=r?.prompt.components(separatedBy:"\n").first ?? String(book.parts[e].script.prefix(350))
        let prompt=style+"\n"+subject+"\nNo typography. Single frame."
        let f:StillFormat=(VideoFormat(rawValue:book.width)?.size.height ?? 0) > (VideoFormat(rawValue:book.width)?.size.width ?? 0) ? .tall1:.wide1
        var p=Project(address:s.client?.root.absoluteString ?? Studio.loop,shots:[prompt],width:book.width,mode:"文生图")
        if !s.ready || (s.managed && s.connectedHost != nil && s.connectedHost==(try? s.cloudAPI().account.binding)){p.cloudID=s.boundID}
        p.png=true;p.stillFormat=f;p.stillQwen=book.qwen;p.api=try json(f.graph(prompt,seed:681402,qwen:p.qwen))
        p.creationGoal="风格小样 · "+book.title
        let requested=p.shots
        if let pending=book.lookJob {
            guard let saved=Project.read().first(where:{$0.id==pending}),saved.png==true else{throw Issue("未找到原小样记录，请先在任务中心核对")}
            p=saved
        }else{try p.save();book.lookJob=p.id;try save()}
        let old=s.directing;s.directing=true
        defer{s.directing=old}
        if !p.completed {try await s.launch(p)}
        guard FileManager.default.fileExists(atPath:p.finalURL.path) else{throw Issue("小样待下载，请核对任务")}
        book.lookJob=nil;try save()
        if let actual=Project.read().first(where:{$0.id==p.id}) {s.status=await s.finishPower(actual)}
        guard p.shots==requested else{throw Issue("上次小样已恢复到作品库，当前风格尚未提交。请核对后重新生成。")}
        return p.finalURL
    }
}

struct LookButton:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let e:Int,i:Int,scope:LookLevel
    @State private var open=false
    var body:some View {
        let r=d.book.parts[e].shots.indices.contains(i) ? d.book.parts[e].shots[i]:nil
        let value=scope == .show ? d.book.style:r.map{d.book.look($0)} ?? d.book.style
        let label=scope == .show ? "全剧":r?.localLook != nil ? "镜头":r?.sceneLook != nil ? "场次":"全剧"
        let name=Looks.presets.first{$0.1==value}?.0 ?? value
        Button{open=true}label:{
            Label(label+"风格 · "+(name.isEmpty ? "选择画面风格":name),systemImage:"paintpalette").lineLimit(2)
        }.help(value).sheet(isPresented:$open){
            LookSheet(d:d,s:s,e:e,i:i,level:scope,style:value)
        }
    }
}
struct LookSheet:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let e:Int,i:Int
    @State var level:LookLevel
    @State var style:String
    @Environment(\.dismiss) var dismiss
    @State private var advanced=false
    @State private var inherit=false
    @State private var selected=Set<UUID>()
    @State private var snapshot:Drama?
    @State private var sample:URL?
    @State private var working=false
    @State private var failure=""

    var shot:Reel? {d.book.parts[e].shots.indices.contains(i) ? d.book.parts[e].shots[i]:nil}
    var value:String {inherit ? (level == .shot ? shot?.sceneLook ?? d.book.style:d.book.style):style.clean}
    var plan:LookChange {d.book.lookPlan(level,e,i,inherit ? nil:value)}
    func reset(){snapshot=nil;sample=nil;failure="";selected=[]}
    func review(){snapshot=d.book;selected=plan.primary}
    func choose(_ choice:String?) {
        do {
            guard !s.busy else{throw Issue("请等待当前操作完成。")}
            try d.selectLook(level,e,i,choice)
            dismiss()
        }catch{failure=error.localizedDescription}
    }
    func apply() {
        do {
            guard snapshot==d.book,!d.book.inFlight,d.book.lookJob==nil else{throw Issue("项目或任务已变化，请重新预览")}
            let p=plan
            if d.book.parts.allSatisfy({$0.shots.isEmpty}) {
                d.book=p.book;try d.save()
            }else{
                let copy=try d.book.edition(p,selected)
                try d.save()
                let step=d.step
                try d.open(copy,new:true)
                d.episode=e;d.focus=i;d.step=step;d.book.sceneSelection=selected.isEmpty ? nil:selected;try d.save()
                d.message="原项目已保留。请在视频生成前核对待办镜头。"
            }
            dismiss()
        }catch{failure=error.localizedDescription}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text("画面风格").font(.title2.bold())
                Text(level.label).font(.callout).foregroundStyle(iris)
                Spacer()
                Button(advanced ? "返回快速选择":"高级选项"){
                    advanced.toggle()
                    reset()
                }.disabled(working)
                Button("取消"){dismiss()}.disabled(working).keyboardShortcut(.cancelAction)
            }
            if shot != nil {
                Picker("应用范围",selection:$level){
                    Text("全剧").tag(LookLevel.show)
                    Text("本场").tag(LookLevel.scene)
                    Text("本镜").tag(LookLevel.shot)
                }.pickerStyle(.segmented).disabled(working)
            }
            if advanced {
                ScrollView{
                    VStack(alignment:.leading,spacing:14){
                        if level != .show {Toggle("恢复继承",isOn:$inherit)}
                        cards
                        TextField("自定义风格描述",text:$style,axis:.vertical).lineLimit(2...4).disabled(inherit || working)
                        Text("云端小样只使用文字，不使用角色或道具参考图。").font(.callout).foregroundStyle(.secondary)
                        previewArea
                        if snapshot != nil && !plan.all.isEmpty {impact}
                    }.padding(5)
                }
                HStack{
                    Text("保存设置不会提交生成。").foregroundStyle(.secondary)
                    Spacer()
                    if !d.book.hasFilmedMaterial || plan.all.isEmpty {
                        Button("保存风格"){choose(inherit ? nil:value)}.solid().disabled(working)
                    }else{
                        Button(snapshot==nil ? "请先选择重做范围":selected.isEmpty ? "请选择镜头":"确认范围 · \(selected.count) 镜"){apply()}.solid().disabled(snapshot==nil || working || selected.isEmpty)
                    }
                }
            }else{
                Text(d.book.hasFilmedMaterial
                     ? "点选即保存。涉及已拍项目时另存调色版，原片保留，不会自动重拍。"
                     : "点选即保存，后续分镜和拍摄自动使用。选择风格不消耗算力。")
                    .foregroundStyle(.secondary)
                cards
                if level != .show {
                    Button(level == .shot ? "恢复跟随场次或全剧":"恢复跟随全剧"){choose(nil)}
                }
            }
            if d.book.lookJob != nil {Text("请在高级选项中继续核对原小样。").foregroundStyle(.orange)}
            if !failure.isEmpty {Text(failure).foregroundStyle(.orange)}
        }.padding(22).frame(width:775).frame(height:advanced ? 600:nil).background(graphite)
        .interactiveDismissDisabled(working)
        .onAppear {if d.book.lookJob != nil {advanced=true}}
        .onChange(of:style){_,_ in reset()}
        .onChange(of:inherit){_,_ in reset()}
        .onChange(of:level){_,next in
            inherit=false
            switch next {
            case .show:style=d.book.style
            case .scene:style=shot?.sceneLook ?? d.book.style
            case .shot:style=shot.map{d.book.look($0)} ?? d.book.style
            }
            reset()
        }
    }
    var cards:some View {
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:4),spacing:12){
            ForEach(Looks.presets.indices,id:\.self){n in
                let p=Looks.presets[n],chosen=value==p.1
                Button{
                    if advanced {style=p.1;inherit=false}
                    else {choose(p.1)}
                }label:{
                    LookCard(name:p.0,code:p.2,image:shot?.media?.url ?? d.book.exports.last)
                        .overlay(RoundedRectangle(cornerRadius:10).stroke(chosen ? iris:.clear,lineWidth:3))
                        .overlay(alignment:.topTrailing){
                            if chosen {Image(systemName:"checkmark.circle.fill").foregroundStyle(.white,iris).padding(8)}
                        }
                }.buttonStyle(.plain).accessibilityLabel(p.0).accessibilityAddTraits(chosen ? .isSelected:[])
            }
        }.disabled(working)
    }
    @ViewBuilder var previewArea:some View {
                    HStack{
                        if d.book.hasFilmedMaterial && !plan.all.isEmpty {
                            Button("选择重做范围"){review()}.disabled(working)
                        }
                        Button(d.book.lookJob==nil ? "云端生成小样 · 消耗算力":"继续核对原小样"){
                            working=true;s.busy=true;failure=""
                            Task{@MainActor in
                                defer{working=false;s.busy=false}
                                do{
                                    sample=try await d.previewLook(s,value,e,i)
                                    review()
                                }catch{
                                    failure=error.localizedDescription
                                    if !(error is CancellationError) && !s.pause && !Task.isCancelled {
                                        failure+="\n"+s.withdrawProduction("云端风格小样")
                                    }
                                }
                            }
                        }.disabled(working || (d.book.inFlight && d.book.lookJob==nil))
                        if working {ProgressView().controlSize(.small);Text(s.status)}
                    }
                    if let sample {
                        HStack{
                            if let url=shot?.media?.url {GalleryImage(file:ExhibitAsset(url:url,label:"原片"))}
                            GalleryImage(file:ExhibitAsset(url:sample,label:"新风格小样"))
                        }.frame(height:178)
                    }
    }
    func label(_ r:Reel,_ current:LookChange)->String {
        for part in d.book.parts {
            if let j=part.shots.firstIndex(where:{$0.id==r.id}) {
                let suffix=current.linked.contains(r.id) ? " · 接续":""
                return part.name+" · 镜头 \(j+1) "+r.scene+suffix
            }
        }
        return r.scene
    }
    var impact:some View {
        let current=plan
        let rows=d.book.parts.flatMap{$0.shots}.filter{current.all.contains($0.id)}
        let ids=Set(rows.flatMap(\.refs))
        return VStack(alignment:.leading,spacing:9){
            Text("直接变化 \(current.primary.count) 镜 · 尾帧接续 \(current.linked.count) 镜").bold()
            Text("涉及资产  "+d.book.art.filter{ids.contains($0.id)}.map(\.name).joined(separator:"、")).foregroundStyle(.secondary)
            Text("未选镜头保留原片，接续处可能出现差异。原工程保留，已锁定的图片不会被替换。").font(.caption)
            ForEach(rows){r in
                let name=label(r,current)
                Toggle(name,isOn:Binding<Bool>(get:{selected.contains(r.id)},set:{on in
                    if on {selected.insert(r.id)} else {selected.remove(r.id)}
                }))
            }
        }
    }
}

