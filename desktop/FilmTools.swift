import SwiftUI
import AVFoundation

enum SoundStage {
    static let voices=["Tingting","Sandy (中文（中国大陆）)","Eddy (中文（中国大陆）)","Reed (中文（中国大陆）)"]
    static func speech(_ text:String,voice:String,frames:Int,folder:URL,rate:Int=180)async throws->URL {
        let url=folder.appendingPathComponent(UUID().uuidString+".aiff")
        let limit=Double(frames)/24
        guard mandarin.contains(voice) else{throw Issue("本机缺少可用的标准普通话音色，请重新匹配。")}
        for rate in [rate,rate+45,rate+90] {
            let task=Process()
            task.executableURL=URL(fileURLWithPath:"/usr/bin/say")
            task.arguments=["-v",voice,"-r",String(rate),"-o",url.path,"--",text.replacingOccurrences(of:"[[",with:"")]
            task.standardError=FileHandle.nullDevice
            task.standardOutput=FileHandle.nullDevice
            try Task.checkCancellation()
            try task.run()
            let deadline=ContinuousClock.now.advanced(by:.seconds(30))
            do {
                while task.isRunning {
                    guard ContinuousClock.now < deadline else{throw Issue("本机配音超过 30 秒，已停止等待。请重试或切换音色 "+voice+"。")}
                    try await Task.sleep(for:.milliseconds(60))
                }
                try Task.checkCancellation()
                guard task.terminationStatus==0 else{throw Issue("系统音色不可用，请检查 Mac 的朗读声音设置。")}
            } catch {
                if task.isRunning {task.terminate()}
                try? FileManager.default.removeItem(at:url)
                throw error
            }
            let seconds=try await AVURLAsset(url:url).load(.duration).seconds
            if seconds>0 && seconds<=limit {return url}
            try FileManager.default.removeItem(at:url)
        }
        throw Issue("对白过长，请缩短本镜字幕或延长镜头。")
    }
    static func score(_ chapter:Chapter,folder:URL)async throws->URL {
        let url=folder.appendingPathComponent(UUID().uuidString+".wav")
        var samples=[Int16]()
        let count=chapter.frames*16000/24
        guard count>0,count<=16000*3600 else{throw Issue("请检查音乐时长")}
        samples.reserveCapacity(count)
        let chords=[[48,55,64,67],[45,52,60,64],[41,48,57,60],[43,50,59,62]]
        var cursor=0
        let notes=(0...95).map{2*Double.pi*440*pow(2,(Double($0)-69)/12)}
        for shot in chapter.shots where shot.included {
            let mode=shot.editPiece?.music ?? "跟随剧情"
            let mood=mode=="跟随剧情" ? EditPiece.mood(shot):mode
            let tense=mood=="紧张" || mood=="燃点"
            let beat=60.0/(mood=="燃点" ? 132:(tense ? 112:(mood=="悲伤" ? 62:76)))
            let n=shot.frames*16000/24
            for j in 0..<n {
                if j%16000==0 {try Task.checkCancellation()}
                let t=Double(cursor+j)/16000
                let step=t/beat
                let chord=chords[Int(step/4)%4]
                let arp=chord[[0,1,2,3,2,1,3,1][Int(step*2)%8]]
                let note=notes[arp+(tense ? 0:12)-(mood=="悲伤" ? 3:0)]
                let dt=t.truncatingRemainder(dividingBy:beat*0.5)
                let bell=(sin(note*dt)+0.24*sin(2*note*dt))*exp(-9*dt)*min(1,dt*100)
                let sustain=sin(notes[chord[0]]*t)+0.45*sin(notes[chord[2]]*t)
                let envelope=min(1,Double(min(j,n-1-j))/1100,Double(count-cursor-j)/16000)
                let gain=mood=="留白" ? 0.0:(shot.caption.clean.isEmpty || chapter.mixAssist != false ? 1.0:0.44)
                let phase=t.truncatingRemainder(dividingBy:beat)
                let kick=tense ? 5200*sin(350*phase)*exp(-18*phase):0
                samples.append(Int16(clamping:Int((bell*8400+sustain*3200+kick)*gain*envelope)))
            }
            cursor+=n
        }
        try ReferenceMedia.wav(samples.withUnsafeBytes{Data($0)}).write(to:url,options:.atomic)
        return url
    }
}
@MainActor extension Director {
    func soundtrack(_ settings:FilmOptions,socket:String?=nil,only:Range<Int>?=nil,studio:Studio?=nil)async throws {
        if settings.dub && (only==nil || book.hasUnsupportedVoice) {try book.castEnsemble();try save()}
        let folder=book.directory.appendingPathComponent("声音")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        for e in only ?? range {
            message=book.parts[e].name+" · 制作声音"
            for i in book.parts[e].shots.indices {
                if stop || studio?.pause==true{return}
                let r=book.parts[e].shots[i]
                guard settings.dub,r.included,r.voice==nil || r.voiceKey != nil else{continue}
                do{try await voiceShot(e,i,socket:socket,castReady:true,studio:studio)}catch{throw Issue(book.parts[e].name+" 第 \(i+1) 镜 · "+error.localizedDescription)}
            }
            let chapter=book.parts[e]
            if settings.music && (chapter.music==nil || chapter.musicKey != nil) {
                let key=chapter.shots.filter(\.included).map{String($0.frames)+$0.caption+$0.exitText+$0.prompt}.joined(separator:"|")
                if chapter.musicKey != key || chapter.music.map({!FileManager.default.fileExists(atPath:$0.path)}) != false {
                    let file=try await SoundStage.score(chapter,folder:folder)
                    book.parts[e].music=file;book.parts[e].musicKey=key
                }
            }
            try save()
        }
    }
}

struct AutomaticPanel:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @State private var confirm=false
    @State private var workers=1
    @State private var confirmed=FilmOptions()
    var body:some View{
        let proposed=d.options.proposed(for:d.book,scope:d.range,recovery:Recovery.shared.enabled)
        VStack(alignment:.leading,spacing:10){
            HStack{
                Label("全自动成片",systemImage:"sparkles").bold().foregroundStyle(iris)
                Spacer()
                Button("开始制作…"){confirmed=proposed;confirm=true}.solid()
            }
            Picker("本次做到",selection:$d.options.stopAfter){
                ForEach(FilmStop.allCases,id:\.self){stage in Text(stage.rawValue).tag(stage)}
            }.pickerStyle(.segmented)
            RecoverySwitch()
            Toggle("自动补齐角色六视图",isOn:Binding(get:{d.book.sixViews},set:{d.book.multiView=$0}))
            Toggle("DeepSeek 检查与修复道具别名和动作时序",isOn:$d.options.repairBindings)
            if d.book.wholeLibrary {
                Text(d.book.librarySummary).foregroundStyle(iris)
                Text("先做完整资产库，再拍所选镜头。"+d.libraryViewsNotice).font(.caption).foregroundStyle(.secondary)
            }
            Text(d.options.stopAfter.detail).foregroundStyle(iris).font(.callout)
            let rows=d.book.work(d.range,repairing:d.options.inspect && d.options.repairs>0 && Recovery.shared.enabled)
            let scheduled=d.book.previewSchedule(rows,assets:d.options.assets)
            HStack(spacing:18) {
                DispatchSwitch(book:$d.book)
                if d.book.smartDispatch {Toggle("允许辅助绘图",isOn:$d.book.boards).toggleStyle(.switch).controlSize(.small)}
            }
            if d.book.smartDispatch {
                Text("对白保留角色参考，连续动作优先接续，复杂构图可先绘图，纯环境空镜直接拍摄。手动指定图片优先。").font(.callout).foregroundStyle(.secondary)
            }
            if !rows.isEmpty {DispatchBreakdown(book:scheduled,rows:rows)}
            VStack(alignment:.leading,spacing:8){
                HStack(spacing:18){
                    Toggle("剧本智能优化",isOn:$d.options.polish)
                    Toggle("导演级提示词优化",isOn:$d.options.refine)
                    Toggle("拍摄前分镜审核",isOn:$d.options.audit)
                }.toggleStyle(.switch).controlSize(.small)
                Text("剧本优化核对上集悬念与本集回应。导演优化核对相邻镜头的动作、持物、光线和视线，分镜审核检查重复和抢拍。保留已有分镜，自动续做未完成的草稿。优化和审核按内容分批，格式异常每镜最多重试 3 次，剧情冲突重编复审一次。重试会增加 DeepSeek 用量。").font(.callout).foregroundStyle(.secondary)
            }.padding(10).background(iris.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
            HStack{
                if d.book.wholeLibrary {Label("全剧资产先行",systemImage:"checkmark.seal.fill").foregroundStyle(iris)}else{Toggle("标准图与多参考",isOn:$d.options.assets)}
                Toggle("视觉质检",isOn:$d.options.inspect)
                Toggle("自动配音",isOn:$d.options.dub)
                Toggle("自动配乐",isOn:$d.options.music)
            }
            Toggle("DeepSeek 剪辑导演 · 每集一次，保留已编辑时间线，失败时使用本机剪辑",isOn:Binding(get:{d.book.editAdvisor==true},set:{d.book.editAdvisor=$0})).help("开启后增加写作 API 用量，发送分镜文字及前后集衔接，不上传视频")
            if proposed.assets {
                AssetSettings(d:d)
            }
            if d.options.dub {
                Text("按角色特点匹配独立音色，同一角色跨集固定。选择和试听无需开机，千问正式配音时才向优云发送对应台词。").font(.caption).foregroundStyle(.secondary)
            }
            Picker("制作档位",selection:Binding(get:{d.book.grade},set:{d.book.productionGrade=$0})){
                ForEach(FilmGrade.allCases,id:\.self){Text($0.rawValue).tag($0)}
            }.pickerStyle(.segmented)
            Toggle("智能采样 · 优先 8 步",isOn:Binding(get:{d.book.intelligentSampling != false},set:{d.book.intelligentSampling=$0}))
            H3Controls(book:$d.book,catalog:s.catalog,reviewing:d.options.inspect)
            if d.book.intelligentSampling != false {
                let plan=scheduled.samplingSummary(rows,review:d.options.inspect)
                Text(plan.isEmpty ? "编排后按镜头选择模型":("预计 "+plan+" · 以实际模型为准")).font(.caption).foregroundStyle(iris)
                Text("拍前检查串场、出镜人数与道具交接。无人物试片使用 8 步，人物和动作问题优先用 8 步修复。持续模糊或未启用质检的高风险镜头可用 20 步。").font(.caption)
            }
            Text(d.book.grade == .cinema && !d.book.smartDispatch ? "保留全部角色参考。无参考图的独立镜头先生成分镜图，会增加出图用量。":d.book.grade == .rough ? "新分镜以 15 秒为上限，优先减少镜数。无角色、无对白的空镜仅在节点适配时缩短帧数。":"遵循项目的参考图和分镜设置，保留原分辨率。").font(.caption)
            let seconds=d.range.reduce(0){sum,index in
                let part=d.book.plannedChapter(index)
                return sum+(part.shots.isEmpty ? part.seconds:(part.frames+23)/24)
            }
            Text("预计总时长 "+String(seconds/60)+" 分 "+String(seconds%60)+" 秒 · 每集或章最低 "+String(d.book.minimumSeconds ?? 60)+" 秒，已编排镜头保留。").font(.callout).foregroundStyle(iris)
            let loads=scheduled.workload(d.range,workers:workers,repairing:d.options.inspect && d.options.repairs>0 && Recovery.shared.enabled)
            let needed=loads.reduce(0,+)
            Toggle("按制作范围自动计算上限",isOn:$d.options.automaticLimits)
                .toggleStyle(.switch).controlSize(.small)
            if proposed.automaticLimits {
                Text("待拍 \(needed) 镜 · 最多新建 \(proposed.assets ? proposed.pictures:0) 张标准图 · 视频最多 \(proposed.maxJobs) 次，含质检重做。已有回执优先续接。").font(.caption).foregroundStyle(iris)
            }
            if needed>proposed.maxJobs {
                HStack{
                    Text("预计需新拍 "+String(needed)+" 镜，当前上限 "+String(proposed.maxJobs)+" 次，超出将暂停。").foregroundStyle(.orange)
                    if needed<=1200 && !proposed.automaticLimits {Button("按镜头数设上限"){d.options.maxJobs=needed}}
                    else {Text("请缩小分集范围。")}
                }
            }
            DisclosureGroup("工作流组合与模型"){
                Stepper("估算分配 · "+String(workers)+" 张卡",value:$workers,in:1...4)
                Text("新镜分配预估 "+loads.map(String.init).joined(separator:" / ")+" 镜。尾帧链同组，未分镜章节暂按独立镜头预估。实际只用当前实例，不会租卡。").font(.caption)
                if rows.isEmpty {Text("分镜就绪后显示待拍镜头")}
                Text(scheduled.estimate(d.range,s.jobs,s.boundID,s.hourlyRate,review:d.options.inspect))
                Text(s.catalog?.routeReport ?? "连接烟火 AI 后显示可用模型与帧数").textSelection(.enabled)
                Text("同一连接按图片内容校验复用。自动制作会提前准备下一镜已绑定的参考图。")
            }
            Text(Director.pictureNotice).font(.caption)
            CinemaSwitches(book:$d.book)
            DisclosureGroup("每批限制与交付"){
                VStack(alignment:.leading){
                    if !proposed.automaticLimits {
                        Stepper("标准图最多 \(d.options.pictures) 张",value:$d.options.pictures,in:0...(d.book.wholeLibrary ? max(1200,d.book.art.count+60):60))
                    }
                    Stepper("每镜质检重做最多 \(d.options.repairs) 次",value:$d.options.repairs,in:0...4)
                    Text("重复的动作冲突可按分时标记拆为两段，共占两次重做，仍受全剧和单集额度限制。").font(.caption).foregroundStyle(.secondary)
                    if !proposed.automaticLimits {
                        HStack{
                            TextField("视频尝试",value:$d.options.maxJobs,format:.number).frame(width:76)
                            Text("次视频上限，含补发和重做")
                        }
                    }
                    Toggle("将字幕压入视频",isOn:$d.options.burn)
                    Toggle("每集或每章就绪即剪辑导出（关闭则等待合集）",isOn:$d.options.individual)
                }.padding(8)
            }
            Text("按所选范围编排空白分集，每镜优先 10–15 秒，已有分镜保留。完整批次跳过单镜试拍，使用单独额度。质检未通过时保留候选，暂停对应集交付。").font(.caption).foregroundStyle(.secondary)
        }.panel().disabled(s.busy)
        .alert("本次做到「"+confirmed.stopAfter.rawValue+"」？",isPresented:$confirm){
            Button("取消",role:.cancel){}
            Button("开始制作"){s.perform(stage:"全自动成片",production:true){try await d.withViews(confirmed.assets ? d.libraryViewLimit:0){try await d.autoFilm(s,confirmed:confirmed)}}}
        }message:{
            Text(confirmDetail)
        }
    }
    private var confirmDetail:String {
        let stage=confirmed.stopAfter
        var note="第 \(d.range.lowerBound+1) 至 \(d.range.upperBound) 集或章。"+stage.detail+" 编排可能向所选写作服务发送剧本和相邻集摘录。"
        if Recovery.shared.enabled {
            note+=" 本机规范引用和百分比标记，仅补绑能唯一确定的资产。"
            if confirmed.repairBindings {note+=" 别名和时序核对最多向 DeepSeek 发送 4 次本镜画面提示词和候选道具，含重试。"}
        }
        if stage == .plan {return note}
        if d.book.wholeLibrary {note+=" 即使只拍一集，也先检查全剧角色、造型、场景与道具，包括当前未引用的最新版本。全部过检才拍摄。"}
        note+=" "+Director.pictureNotice+" 重绘也计入标准图上限。仅自动替换未用于拍摄、未锁定的系统标准图。"
        if confirmed.assets {note+=" "+d.libraryViewsNotice}
        let count=confirmed.assets ? confirmed.pictures:0
        note+=" 烟火 AI 可能开机计费，最多 \(count) 张标准图。"
        if d.book.retry {note+="标准图明确失败时每项最多额外重试一次。"}
        if stage == .assets {return note}
        note+=" 最多 \(confirmed.maxJobs) 次新视频尝试，每次可另绘首帧或尾帧，续接已有回执另计。"
        if confirmed.inspect {note+=" 质检会发送参考图、引导帧和相邻镜头抽帧。含已有失败镜头，每镜最多重做 \(confirmed.repairs) 次，拆镜占两次，前段与合成片分别质检。"}
        return note+" 不公开发布。"
    }
}

struct ContinuityPanel:View {
    @Binding var r:Reel
    var art:[ArtItem]
    private func field(_ key:WritableKeyPath<Continuity,String>)->Binding<String>{
        Binding(get:{(r.continuity ?? Continuity())[keyPath:key]},set:{v in
            var record=r.continuity ?? Continuity();record[keyPath:key]=v;r.continuity=record
        })
    }
    var body:some View {
        DisclosureGroup("接续卡 · 位置、姿态与下一镜"){
            VStack{
                HStack{TextField("人物位置",text:field(\.position));TextField("姿态与持物",text:field(\.pose))}
                HStack{TextField("朝向与视线",text:field(\.facing));TextField("情绪",text:field(\.emotion))}
                TextField("下一镜衔接要求",text:field(\.next))
            }
        }
        Picker("对白角色",selection:$r.speakerID){
            Text("自动").tag(UUID?.none)
            ForEach(art.filter{["角色","声线"].contains($0.kind)}){a in Text(a.name).tag(Optional(a.id))}
        }
    }
}

struct TrackStrip:View {
    @ObservedObject var director:Director
    let chapter:Chapter
    var body:some View{
        ScrollView(.horizontal){
            LazyHStack(spacing:3){
                ForEach(chapter.shots.indices,id:\.self){i in
                    let shot=chapter.shots[i]
                    if shot.included {
                        Button{director.focus=i}label:{
                            VStack(alignment:.leading,spacing:3){
                                Text(String(format:"%02d · %.2fs",i+1,Double(shot.frames)/24)).font(.caption.monospacedDigit())
                                if let url=shot.media?.url {
                                    GalleryImage(file:ExhibitAsset(url:url,label:"视频"),pixels:160).frame(height:46)
                                }else{Text("待生成").frame(height:46)}
                                lane(shot.caption.isEmpty ? "":shot.caption,Color.orange)
                                lane((shot.voice==nil ? "":"配音")+(shot.effect==nil ? "":" 音效"),Color.teal)
                                lane(chapter.music==nil ? "":"配乐",iris)
                            }.padding(5).frame(width:max(84,CGFloat(shot.frames)*1.35)).clipped()
                             .background(soft,in:RoundedRectangle(cornerRadius:7))
                             .overlay(RoundedRectangle(cornerRadius:7).stroke(director.focus==i ? iris:.clear,lineWidth:2))
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(3)
        }.frame(height:158)
    }
    func lane(_ text:String,_ color:Color)->some View{
        Text(text.isEmpty ? " ":text).font(.caption).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            .padding(2).background(color.opacity(text.isEmpty ? 0.04:0.24),in:RoundedRectangle(cornerRadius:4))
    }
}
