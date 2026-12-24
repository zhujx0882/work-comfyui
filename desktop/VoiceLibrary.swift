import SwiftUI
import AVFoundation

struct VoiceOption: Identifiable {
    let name:String, traits:String
    var service:SpeechBridge?
    var id:String { service?.key ?? name }
    var source:String { service == nil ? "Mac" : service?.qwen == true ? "千问" : "其他服务" }
    var short:String { name.components(separatedBy:" (")[0] }
    var label:String { short+" · "+traits+" · "+source }

    static func library(_ items:[ArtItem], local:[String]=SoundStage.installed.map(\.0), allowCloud:Bool=true)->[Self] {
        let styles=["Grandma":"年长女声","Grandpa":"年长男声","Sandy":"活力女声","Shelley":"明快女声",
                    "Flo":"成熟女声","Tingting":"自然女声","Eddy":"活力男声","Reed":"沉稳男声",
                    "Rocko":"粗犷男声"]
        // 只提供标准普通话音色：方言、台湾国语、粤语和外语系统音色一律不进入音色池。
        var result=local.filter{SoundStage.allowsStandardMandarin($0)}.map { name in
            let short=name.components(separatedBy:" (")[0]
            let area=SoundStage.label(name).components(separatedBy:" · ").last ?? ""
            return Self(name:name,traits:area+" "+(styles[short] ?? ""))
        }
        if allowCloud {
            for (id,description) in CloudVoice.speakers where CloudVoice.isMandarin(id) {
                result.append(Self(name:id,traits:description,service:SpeechBridge(model:CloudVoice.model,id:id,port:0,qwen:true)))
            }
        }
        for item in items {
            guard let b=item.bridge,!b.qwen,!b.model.isEmpty,!b.id.isEmpty,!result.contains(where:{$0.id==b.key}) else{continue}
            result.append(Self(name:b.id,traits:b.model,service:b))
        }
        return result.sorted{$0.label.localizedStandardCompare($1.label) == .orderedAscending}
    }

    // Local suggestions only. No connection checks or provider weights.
    static func hints(_ text:String)->[(String,Int)] {
        var result=[(String,Int)]()
        func has(_ pattern:String)->Bool {text.range(of:pattern,options:.regularExpression) != nil}
        if has("女|姑娘|小姐|姨|姐|婆|妈妈|奶奶|夫人|发髻|低髻|木簪|新娘|婶|妹妹"){result.append(("女声",60))}
        else if has("男|先生|父亲|爷爷|爸爸|哥哥|叔|新郎|大爷|老伯"){result.append(("男声",60))}
        if has("年长|老人|老年|奶奶|爷爷|婆婆|大爷|六十|七十|八十"){result.append(("年长",45))}
        else if has("中年|成熟|姨|妈妈"){result.append(("成熟",20))}
        else if has("年轻|少年|活泼|元气|活力|孩子|小孩|女孩"){result.append(("活力",14))}
        for (pattern,word) in [("温柔|轻柔|温婉","温柔"),("清亮|明亮|清脆","明亮"),("低沉|浑厚","低沉"),("明快|爽朗","明快"),("沉稳|稳重","沉稳"),("粗犷","粗犷")] where has(pattern){result.append((word,30))}
        return result
    }
    static let dialects=["粤语","台湾","北京","四川","方言","口音","日语","韩语","英语"]
    func score(_ hints:[(String,Int)])->Int {
        var value=0
        for (word,weight) in hints where traits.contains(word){value+=weight}
        for word in Self.dialects+["年长"] where traits.contains(word) && !hints.contains(where:{$0.0==word}) {value -= word=="年长" ? 12:25}
        return value
    }
    func apply(_ actor:inout ArtItem,automatic:Bool=false){
        if let service {
            if service.qwen && !CloudVoice.isMandarin(service.id) {return}
        }else if !SoundStage.allowsStandardMandarin(name){return}
        actor.automaticVoice=automatic
        actor.external=service != nil
        actor.useQwen=service?.qwen==true
        actor.qwenSpeaker=service?.qwen==true ? name:nil
        actor.speaker=service==nil ? name:nil
        if let service,!service.qwen {actor.ttsModel=service.model;actor.ttsID=service.id}
    }
}

@MainActor final class VoicePreview:ObservableObject {
    @Published var playing:String?
    @Published var warning=""
    var player:AVAudioPlayer?
    var say:Process?
    var monitor:Task<Void,Never>?
    func stop(){
        monitor?.cancel();player?.stop()
        if let say,say.isRunning {say.terminate()}
        say=nil;player=nil;playing=nil
    }
    func toggle(_ v:VoiceOption){
        let previous=playing
        stop();warning=""
        guard v.id != previous else{return}
        do{
            if v.service?.qwen==true {
                guard CloudVoice.speakers.contains(where:{$0.0==v.name}),
                      let url=Bundle.main.url(forResource:v.name,withExtension:"wav",subdirectory:"Qwen") else{throw Issue("缺少本地样音")}
                player=try AVAudioPlayer(contentsOf:url)
                guard player?.play()==true else{throw Issue("无法播放样音")}
            }else{
                guard v.service==nil,SoundStage.installed.contains(where:{$0.0==v.name}),SoundStage.allowsStandardMandarin(v.name) else{return}
                let p=Process()
                p.executableURL=URL(fileURLWithPath:"/usr/bin/say")
                p.arguments=["-v",v.name,"风又来了。走吧，我们一起去看海。"]
                try p.run();say=p
            }
            playing=v.id
            monitor=Task{ [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.milliseconds(150))
                    guard !Task.isCancelled,let self else{return}
                    if self.player?.isPlaying != true && self.say?.isRunning != true {self.playing=nil;return}
                }
            }
        }catch{warning=error.localizedDescription}
    }
}

struct VoiceLibraryButton:View {
    let items:[ArtItem]
    var title="音色库"
    var selected:String?
    var choose:((VoiceOption)->Void)?
    @State private var open=false
    var body:some View {
        Button{open=true}label:{Label(title,systemImage:"waveform")}
            .sheet(isPresented:$open){VoiceLibrary(items:items,selected:selected,choose:choose)}
    }
}
struct VoiceLibrary:View {
    let items:[ArtItem]
    var selected:String?
    var choose:((VoiceOption)->Void)?
    @State private var query=""
    @StateObject private var audio=VoicePreview()
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        let all=VoiceOption.library(items)
        let results=all.filter{query.clean.isEmpty || $0.label.localizedCaseInsensitiveContains(query.clean)}
        VStack(alignment:.leading,spacing:14){
            HStack{
                Label("音色库",systemImage:"waveform").font(.title2.bold()).foregroundStyle(iris)
                Text("\(results.count) / \(all.count)").foregroundStyle(.secondary)
                Spacer()
                Button("完成"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Text("仅提供标准普通话音色，已过滤方言和外语。千问播放本机样音，正式配音时才使用优云。Mac 试听由系统朗读。").foregroundStyle(.secondary)
            TextField("搜索名称、声线或来源",text:$query).textFieldStyle(.roundedBorder)
            if !audio.warning.isEmpty {Text(audio.warning).foregroundStyle(.orange)}
            ScrollView {
                if results.isEmpty {Text("没有匹配的音色").padding()}
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10){
                    ForEach(results){v in
                        VStack(alignment:.leading,spacing:9){
                            HStack{
                                Text(v.short).bold().lineLimit(1)
                                Spacer()
                                Text(v.source).foregroundStyle(iris)
                            }
                            Text(v.traits).foregroundStyle(.secondary).lineLimit(1)
                            HStack{
                                if v.service==nil || v.service?.qwen==true {
                                    Button(audio.playing==v.id ? "停止":"本机试听"){audio.toggle(v)}
                                }else{Text("无本机样音").font(.caption)}
                                Spacer()
                                if selected==v.id {Text("已选").foregroundStyle(iris)}
                                else if let choose {Button("选用"){audio.stop();choose(v);dismiss()}.tint(iris)}
                            }
                        }.padding(13).background(surface,in:RoundedRectangle(cornerRadius:12))
                    }
                }.padding(.trailing,6)
            }
        }.padding(22).frame(width:740,height:540).background(graphite).preferredColorScheme(.dark).onDisappear{audio.stop()}
    }
}
