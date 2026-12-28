import SwiftUI
import AVFoundation
import CryptoKit

struct DubLine:Codable,Equatable {
    var who:UUID?
    var text:String
    var file:URL
    var key:String
    var offset:Int
    var frames:Int
    var audit:SpeechAudit?,edition:Int?,owner:UUID?,repaired:Bool?
    var recordedSource:String?
}
struct SpokenPart {
    var who:UUID?
    var text:String
    var voice:String
    var rate:Int
    var offset:Int
    var frames:Int
    var bridge:SpeechBridge?
    var mood="自然"
    var key:String {
        let value=[who?.uuidString ?? "narrator",text,bridge?.key ?? voice,String(rate),String(frames)].joined(separator:"\u{0}")
        return SHA256.hash(data:Data((value+(bridge?.qwen==true ? "|putonghua-v1":"")+(mood=="自然" ? "":"|"+mood)).utf8)).map{String(format:"%02x",$0)}.joined()
    }
}
extension ArtItem {
    var vocal:Bool {kind=="角色" || kind=="声线"}
}
extension SoundStage {
    static let installed:[(String,String)] = {
        let process=Process(),pipe=Pipe()
        process.executableURL=URL(fileURLWithPath:"/usr/bin/say")
        process.arguments=["-v","?"];process.standardOutput=pipe
        do {try process.run()}catch{return []}
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        // Reading to EOF is sufficient. waitUntilExit can re-enter SwiftUI during static initialization.
        var result=[(String,String)]()
        for row in String(decoding:data,as:UTF8.self).components(separatedBy:.newlines) {
            let fields=row.components(separatedBy:"#")[0].split(whereSeparator:{$0.isWhitespace})
            guard let tag=fields.last,["zh_CN","zh_TW","zh_HK","yue_HK"].contains(String(tag)) else{continue}
            let voice=fields.dropLast().joined(separator:" ")
            if !voice.isEmpty {result.append((voice,String(tag)))}
        }
        return result
    }()
    static var mandarin:[String] {installed.filter{$0.1=="zh_CN"}.map{$0.0}}
    static var local:[String] {
        let names=mandarin
        return voices.filter{names.contains($0)}+names.filter{!voices.contains($0)}
    }
    static func allowsStandardMandarin(_ name:String)->Bool {
        #if TESTING
        // Synthetic seats used by the offline casting tests only. Never passed to say.
        if ["test","only","other","Grandma","Sandy","Flo"].contains(name) ||
            name.range(of:"^voice[0-9]+$",options:.regularExpression) != nil {return true}
        #endif
        return mandarin.contains(name)
    }
    static func label(_ name:String)->String {
        guard let tag=installed.first(where:{$0.0==name})?.1 else{return name+" · 未安装"}
        let area=tag=="zh_CN" ? "普通话":tag=="zh_TW" ? "台湾中文":"粤语"
        return name.components(separatedBy:" (")[0]+" · "+area
    }
}
extension ArtItem {
    var voiceIdentity:String { voiceFamily ?? (name.clean.isEmpty ? id.uuidString:name.clean) }
    var voiceToken:String? {bridge?.key ?? speaker}
    var standardMandarinVoice:Bool {
        if let b=bridge {return b.standardMandarin}
        if let s=speaker {return SoundStage.allowsStandardMandarin(s)}
        return true
    }
    mutating func copyVoice(_ source:ArtItem) {
        speaker=source.speaker;external=source.external;useQwen=source.useQwen
        qwenSpeaker=source.qwenSpeaker;ttsModel=source.ttsModel;ttsID=source.ttsID
        automaticVoice=source.automaticVoice
    }
}

extension Drama {
    var hasUnsupportedVoice:Bool {
        art.contains{$0.vocal && !$0.standardMandarinVoice} || narration?.standardMandarinVoice==false ||
        narrator.map{!SoundStage.allowsStandardMandarin($0)}==true
    }
    // A failed migration must still allow a project to open for editing.
    @discardableResult mutating func migrateMandarinVoices()->Bool {
        guard hasUnsupportedVoice,!SoundStage.mandarin.isEmpty else{return false}
        do {try castEnsemble()}
        catch {
            // Large old casts may exceed the Mandarin pool. Keep all valid pins and the
            // prior revision. Unassigned speakers stay pending, never share a fallback.
            for i in art.indices where art[i].vocal && !art[i].standardMandarinVoice {
                art[i].copyVoice(ArtItem())
            }
            if narration?.standardMandarinVoice==false {narration=nil}
            if let n=narrator,!SoundStage.allowsStandardMandarin(n) {narrator="Tingting"}
        }
        return true
    }

    // Resolve speaker tags with the same parser used for synthesis. Only commit a complete cast.
    @discardableResult mutating func castEnsemble(allowCloud:Bool=true,local:[String]=SoundStage.mandarin,replaceAutomatic:Bool=false)throws->String {
        var candidate=self
        try candidate.resolveVoiceFamilies()
        candidate.addScriptVoices()
        try candidate.resolveVoiceFamilies()
        let summary=try candidate.assignEnsemble(allowCloud:allowCloud,local:local,replaceAutomatic:replaceAutomatic)
        candidate.archiveVoices()
        if art != candidate.art || voiceEditions != candidate.voiceEditions || narration != candidate.narration || narrator != candidate.narrator {self=candidate}
        return summary
    }

    // Dialogue-only labels are not visual cast. Require evidence from the original
    // script for names, and never guess between two possible on-screen aliases.
    private mutating func addScriptVoices(){
        var known=Set(art.filter(\.vocal).flatMap{$0.spokenNames})
        let labels:Set<String>=["旁白","解说","画外音","内心独白","独白","心声"]
        for chapter in parts {
            let scripted=Set(chapter.script.components(separatedBy:.newlines).compactMap{line -> String? in
                guard let mark=line.firstIndex(where:{$0=="：" || $0==":"}) else{return nil}
                return String(line[..<mark]).clean
            })
            for r in chapter.shots where r.included && (r.voice==nil || r.voiceKey != nil) {
                for line in r.caption.components(separatedBy:.newlines) {
                    guard let mark=line.firstIndex(where:{$0=="：" || $0==":"}),
                          !String(line[line.index(after:mark)...]).clean.isEmpty else{continue}
                    let name=String(line[..<mark]).clean
                    guard !known.contains(name),!labels.contains(name),(1...11).contains(name.count),
                          name.range(of:"^[\\p{L}0-9·]+$",options:.regularExpression) != nil,
                          !name.allSatisfy(\.isNumber) else{continue}
                    if let aliases=Self.speakerAliases.first(where:{$0.contains(name)}),
                       identity(r).contains(where:{aliases.contains($0.name.clean)}) {continue}
                    let comment=name.range(of:"^(观众|网友|用户|直播间|粉丝|直播)?(留言|弹幕|评论)[一二三四五六七八九0-9]*$",options:.regularExpression) != nil
                    // Only a line explicitly spoken by this prop justifies an audio-only role.
                    let propSpeech=art.contains{$0.kind=="道具" && $0.name.clean==name} && chapter.script.components(separatedBy:.newlines).contains{raw in
                        let spoken=String(line[line.index(after:mark)...]).clean
                        guard let colon=raw.firstIndex(where:{$0=="：" || $0==":"}) else{return false}
                        let subject=String(raw[..<colon]).clean
                        let quote=String(raw[raw.index(after:colon)...]).clean.trimmingCharacters(in:CharacterSet(charactersIn:"“”「」\"")).clean
                        let verbs=["说话","播报","提示","发出提示音","响起提示音","发出电子音","说"]
                        return quote==spoken && ["","忽然","突然","自动","开始"].contains{adverb in
                            verbs.contains{subject==name+adverb+$0}
                        }
                    }
                    let device=propSpeech || ["广播声","电子音","系统提示音","手机播报","电话音","导航音","提示音","播报声"].contains(name)
                    let offscreen=DialogueEvidence.supported(r,passage:chapter.script).contains{$0.name==name}
                    guard comment || device || scripted.contains(name) || offscreen else{continue}
                    let hint=comment ? "观众评论，自然口语":device ? "设备播报，清晰平稳":"原剧本对白，独立声线"
                    art.append(ArtItem(kind:"声线",name:name,detail:hint))
                    known.insert(name)
                }
            }
        }
    }

    private func isNarration(_ name:String)->Bool {
        name=="旁白" || (["解说","画外音","内心独白","独白","心声"].contains(name) && !art.contains{$0.vocal && $0.name.clean==name})
    }

    private mutating func assignEnsemble(allowCloud:Bool,local:[String],replaceAutomatic:Bool)throws->String {
        var groups=[String:[Int]](),order=[String]()
        for i in art.indices where art[i].vocal {
            let name=art[i].voiceIdentity
            if groups[name]==nil {order.append(name)}
            groups[name,default:[]].append(i)
        }
        for name in order {
            groups[name]?.sort{ lhs,rhs in
                let a=art[lhs],b=art[rhs]
                return (a.id==a.voiceOwner ? 0:1,a.kind=="角色" ? 0:1,a.version) < (b.id==b.voiceOwner ? 0:1,b.kind=="角色" ? 0:1,b.version)
            }
        }
        var weights=[String:Int](),recorded=Set<UUID>()
        for chapter in parts {
            for (index,r) in chapter.shots.enumerated() where r.included {
                for line in r.lines ?? [] {if let who=line.who {recorded.insert(who)}}
                guard !r.caption.clean.isEmpty,r.voice==nil || r.voiceKey != nil else{continue}
                do {
                    // Casting needs only names. Legacy voices are replaced below, before synthesis.
                    for (row,_) in try speechRows(r) {
                        if let actor=row {
                            weights[actor.voiceIdentity,default:0]+=1
                        }
                    }
                }catch{throw Issue("\(chapter.name) 第 \(index+1) 镜 · "+error.localizedDescription)}
            }
        }
        let names=order.sorted{(weights[$0] ?? 0)>(weights[$1] ?? 0)}
        var assigned=[String:ArtItem](),used=[narrationToken:"旁白"]
        // Respect locks, explicit choices, prior recordings and saved cloud identities before allocating.
        for fixed in [true,false] {
          for name in names {
            if !fixed && assigned[name] != nil {continue}
            for i in groups[name] ?? [] {
                let a=art[i]
                guard let token=a.voiceToken,a.standardMandarinVoice else{continue}
                let pinned=a.locked || a.automaticVoice==false || (a.external==true && a.automaticVoice==nil)
                // 已有标准普通话自动音色跨批保留，不因台词权重或参演变化而换声。
                let keep = recorded.contains(a.id) || (!replaceAutomatic && a.automaticVoice != false)
                guard fixed ? pinned : keep else{continue}
                if let old=assigned[name],old.voiceToken != token {
                    if !fixed {
                        if recorded.contains(a.id) {throw Issue("「"+name+"」已有不同录音，请统一指定音色后更新配音。")}
                        continue
                    }
                    throw Issue("「\(name)」有冲突的固定音色，请统一同名角色和声线。")
                }
                if let prior=used[token],prior != name {
                    if !pinned && !recorded.contains(a.id) {continue}
                    throw Issue("「\(name)」和「\(prior)」固定了相同音色，请在资产制作中更换其中一个。")
                }
                assigned[name]=a;used[token]=name
            }
          }
        }
        let pool=VoiceOption.library([],local:local,allowCloud:allowCloud)
        let traits=names.map{name in VoiceOption.hints(name+" "+(groups[name] ?? []).map{art[$0].detail}.joined(separator:" "))}
        let ranked=names.indices.sorted { i,j in
            let a=weights[names[i]] ?? 0,b=weights[names[j]] ?? 0
            if (a>0) != (b>0) {return a>b}
            if traits[i].count != traits[j].count {return traits[i].count>traits[j].count}
            return a==b ? names[i]<names[j]:a>b
        }
        for index in ranked {
            let name=names[index]
            guard assigned[name]==nil,let first=groups[name]?.first else{continue}
            var actor=art[first]
            // A silent extra may keep its previous voice only after speaking roles are covered.
            if !replaceAutomatic,weights[name]==nil,actor.automaticVoice==true,actor.standardMandarinVoice,
               let old=actor.voiceToken,used[old]==nil,pool.contains(where:{$0.id==old}) {
                assigned[name]=actor;used[old]=name
                continue
            }
            let hints=traits[index]
            var selected=pool.filter({used[$0.id]==nil}).max(by:{$0.score(hints)<$1.score(hints)})
            // Do not give a silent extra an incompatible voice just to fill an empty slot.
            if weights[name]==nil,let v=selected,
               hints.contains(where:{($0.0=="女声" && v.traits.contains("男声")) || ($0.0=="男声" && v.traits.contains("女声"))}) {continue}
            // 音色耗尽时，只可回收全剧无台词、未录过音、没有手动指定的自动音色。
            if selected==nil,weights[name] != nil {
                selected=pool.filter { option in
                    guard let owner=used[option.id],weights[owner]==nil,
                          let voice=assigned[owner],voice.automaticVoice==true,
                          let group=groups[owner] else{return false}
                    return group.allSatisfy{ !art[$0].locked && art[$0].automaticVoice != false &&
                        !(art[$0].external==true && art[$0].automaticVoice==nil) && !recorded.contains(art[$0].id) }
                }.max(by:{$0.score(hints)<$1.score(hints)})
                if let token=selected?.id,let owner=used[token] {assigned[owner]=nil}
            }
            guard let selected else {
                if weights[name] != nil {throw Issue("「\(name)」没有独立可用的标准普通话音色。请核对角色别名或释放无台词角色的固定音色。")}
                continue
            }
            selected.apply(&actor,automatic:true)
            let token=selected.id
            assigned[name]=actor;used[token]=name
        }
        for i in art.indices where art[i].vocal {
            if let voice=assigned[art[i].voiceIdentity] {
                art[i].copyVoice(voice)
                art[i].pace=voice.pace;art[i].volume=voice.volume
            }
            else {art[i].speaker=nil;art[i].external=false;art[i].useQwen=false;art[i].qwenSpeaker=nil}
        }
        if let n=narration,!n.standardMandarinVoice {narration=nil}
        if let n=narrator,!SoundStage.allowsStandardMandarin(n) {narrator="Tingting"}
        let cloud=assigned.values.filter{$0.bridge?.qwen==true}.count
        return "独立音色 \(assigned.count) 人 · 千问 \(cloud) 人 · 其他 \(assigned.count-cloud) 人"
    }
}

extension Drama {
    var narrationToken:String {
        if let n=narration,n.standardMandarinVoice,let t=n.voiceToken {return t}
        if let n=narrator,SoundStage.allowsStandardMandarin(n),!n.clean.isEmpty {return n}
        return "Tingting"
    }
    private static let speakerAliases:[Set<String>]=[
        ["孩子","小孩","小孩子","小朋友","孩童","儿童"],
        ["小姑娘","小女孩","女童"],["小男孩","男童"],
        ["工作人员","站务员","地铁工作人员"],["电子音","电子提示音","系统提示音"]
    ]
    func speechRows(_ r:Reel)throws->[(ArtItem?,String)] {
        let roles=art.filter(\.vocal)
        let fallback=roles.first{$0.id==r.speakerID} ?? r.refs.compactMap{id in roles.first{$0.id==id && $0.kind=="角色"}}.first
        var rows=[(ArtItem?,String)]()
        for line in r.caption.components(separatedBy:.newlines) where !line.clean.isEmpty {
            var who=fallback,words=line.clean
            if let mark=words.firstIndex(where:{$0=="：" || $0==":"}) {
                let label=String(words[..<mark]).clean
                // A delivery annotation is not a new voice. Honour a literal
                // asset name first, including names that contain parentheses.
                let name=roles.contains{$0.name.clean==label} ? label:SpeechTiming.voiceName(label)
                var matches=roles.filter{$0.name.clean==name && name != "旁白"}
                if matches.isEmpty && !isNarration(name) {
                    matches=roles.filter{$0.spokenNames.contains(name)}
                    if Set(matches.map(\.voiceIdentity)).count>1 {throw Issue("对白别名「"+name+"」对应多人，请使用全名。")}
                }
                if matches.isEmpty,let aliases=Self.speakerAliases.first(where:{$0.contains(name)}) {
                    // A synonym is safe only when one named character is present in this shot.
                    let visible=identity(r).filter{aliases.contains($0.name.clean)}
                    if Set(visible.map(\.voiceIdentity)).count==1 {matches=visible}
                }
                if !matches.isEmpty || isNarration(name) {
                    who=matches.first{r.refs.contains($0.id)} ?? matches.first
                    words=String(words[words.index(after:mark)...]).clean
                }else if (label != name || name.count<12) && !name.isEmpty && !name.allSatisfy(\.isNumber) {
                    throw Issue("找不到对白角色「"+name+"」，请在资产库中添加或修改名称。")
                }
            }
            guard !words.isEmpty else{throw Issue("第 \(rows.count+1) 句缺少台词，请补充或移除空的角色标签。")}
            rows.append((who,words))
        }
        return rows
    }
    func partsForSpeech(_ r:Reel)throws->[SpokenPart] {
        let rows=try speechRows(r)
        guard !rows.isEmpty else{return []}
        var weight=rows.reduce(0){$0+max(3,$1.1.count)},left=r.frames
        var plan=[SpokenPart]()
        let fallbackVoice=(narrator.flatMap{SoundStage.allowsStandardMandarin($0) ? $0:nil}) ?? "Tingting"
        for (a,text) in rows {
            let w=max(3,text.count),frames=left*w/weight
            guard frames>0 else{throw Issue("对白过多，请拆分镜头。")}
            let sound=a?.speaker ?? fallbackVoice
            let bridge=a == nil ? narration?.bridge:a?.bridge
            let label=a?.name ?? "旁白"
            if let b=bridge,!b.standardMandarin {
                throw Issue("「"+label+"」音色不是标准普通话，请重新匹配音色后再配音。")
            }
            if bridge == nil && !SoundStage.allowsStandardMandarin(sound) {
                throw Issue("「"+label+"」音色不是标准普通话，请重新匹配音色后再配音。")
            }
            let mood=r.delivery(plan.count)
            let pace=min(270,max(110,Int(Double(a?.pace ?? 180)*mood.scale*r.lineSpeed(plan.count))))
            plan.append(SpokenPart(who:a?.id,text:text,voice:sound,rate:pace,offset:r.frames-left,frames:frames,bridge:bridge,mood:mood.rawValue))
            weight-=w;left-=frames
        }
        return plan
    }
}
extension Director {
    func voiceShot(_ e:Int,_ i:Int,forceLine:Int?=nil,socket:String?=nil,castReady:Bool=false,studio:Studio?=nil)async throws {
        let shot=book.parts[e].shots[i]
        let sourceID=book.id
        func current()->Bool {
            book.id==sourceID && book.parts.indices.contains(e) && book.parts[e].shots.indices.contains(i) && book.parts[e].shots[i]==shot
        }
        guard shot.voice==nil || shot.voiceKey != nil else{throw Issue("该镜已导入配音，移除后才能重新生成。")}
        if !castReady {try book.castEnsemble()}
        let folder=book.directory.appendingPathComponent("声音")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let plan=try book.partsForSpeech(shot)
        for line in plan {
            if let who=line.who,let a=book.art.first(where:{$0.id==who}),a.voiceToken==nil {
                throw Issue("请先为「"+a.name+"」分配独立音色。")
            }
        }
        var voices=[DubLine]()
        for (n,part) in plan.enumerated() {
            let actor=book.art.first{$0.id==part.who}
            let owner=actor?.voiceOwner
            let slot=owner?.uuidString ?? "narrator"
            let version=book.voiceEditions?[slot]?.count
            let baseline=book.voiceEditions?[slot]?.last?.profile
            let cached=shot.lines?.first(where:{$0.key==part.key})
            var reuse:URL?
            if n != forceLine,let old=cached,FileManager.default.fileExists(atPath:old.file.path),
               old.audit==nil || old.audit?.digest==(try? SpeechAudit.digest(old.file)) {reuse=old.file}
            var repaired=cached != nil && reuse==nil && n != forceLine
            while true {
                try Task.checkCancellation()
                guard current(),!stop,studio?.pause != true else{throw CancellationError()}
                let file:URL
                if let reuse {file=reuse}
                else {
                    file=try await Recovery.shared.retry(.speech,"第 \(e+1) 集第 \(i+1) 镜第 \(n+1) 句",stop:{stop || studio?.pause==true || !current()}) {
                        if let bridge=part.bridge {
                            return try await bridge.render(part.text,rate:part.rate,frames:part.frames,folder:folder,socket:socket,mood:part.mood)
                        }
                        return try await SoundStage.speech(part.text,voice:part.voice,frames:part.frames,folder:folder,rate:part.rate)
                    }
                }
                let audit:SpeechAudit
                do {audit=try await Task.detached(priority:.utility){try SpeechAudit.measure(file)}.value}
                catch {
                    try Task.checkCancellation()
                    guard !repaired,Recovery.shared.enabled,book.retry else{throw Issue("第 "+String(n+1)+" 句配音无法解码，请单句重配。")}
                    repaired=true;reuse=nil
                    Recovery.shared.note("对白质检","音频无法解码","原音色单句重配",1)
                    continue
                }
                guard current(),!stop,studio?.pause != true,!Task.isCancelled else{throw CancellationError()}
                if let reason=audit.problem(baseline,frames:part.frames) {
                    guard !repaired,Recovery.shared.enabled,book.retry else{throw Issue("第 "+String(n+1)+" 句配音待复核 · "+reason+"，请试听或选择单句重配。")}
                    repaired=true;reuse=nil
                    Recovery.shared.note("对白质检",reason,"原音色单句重配",1)
                    continue
                }
                voices.append(DubLine(who:part.who,text:part.text,file:file,key:part.key,offset:part.offset,frames:part.frames,audit:audit,edition:version,owner:owner,repaired:repaired || (reuse != nil && cached?.repaired==true)))
                break
            }
        }
        guard try book.partsForSpeech(shot).map(\.key)==plan.map(\.key) else{throw Issue("配音设置已改变，保留原音轨。")}
        for line in voices {
            guard let slot=line.owner?.uuidString,let version=line.edition,version>0,
                  var history=book.voiceEditions?[slot],history.count==version,
                  history[version-1].profile==nil else{continue}
            history[version-1].profile=line.audit
            if let audit=line.audit {
                let copy=folder.appendingPathComponent("样音-"+slot+"-v"+String(version)+"-"+UUID().uuidString+"."+line.file.pathExtension)
                try FileManager.default.copyItem(at:line.file,to:copy)
                guard try SpeechAudit.digest(copy)==audit.digest else{throw Issue("样音保存失败")}
                history[version-1].sample=copy
            }
            book.voiceEditions?[slot]=history
        }
        var updated=shot
        updated.voice=voices.first?.file
        updated.voiceKey=voices.first?.key
        updated.lines=voices.isEmpty ? nil:voices
        book.parts[e].shots[i]=updated
    }
}

struct VoiceSelector:View {
    @Binding var item:ArtItem
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    var body:some View{
        VStack(alignment:.leading){
            HStack{
                VoiceLibraryButton(items:d.book.art,title:item.bridge.map{($0.qwen ? "千问 · ":"其他服务 · ")+$0.id} ?? item.speaker.map{SoundStage.label($0)} ?? "选择音色",selected:item.voiceToken){v in
                    let identity=item.voiceIdentity
                    for i in d.book.art.indices where d.book.art[i].vocal && d.book.art[i].voiceIdentity==identity && !d.book.art[i].locked {
                        v.apply(&d.book.art[i])
                    }
                }.disabled(item.locked)
                if item.voiceToken != nil {
                    Text(item.automaticVoice==true ? "自动匹配":"已指定").foregroundStyle(.secondary)
                    Button("恢复自动"){
                        let identity=item.voiceIdentity
                        for i in d.book.art.indices where d.book.art[i].vocal && d.book.art[i].voiceIdentity==identity && !d.book.art[i].locked {
                            d.book.art[i].copyVoice(ArtItem())
                        }
                    }.disabled(item.locked)
                }
                Spacer()
                Stepper("语速 \(item.pace ?? 180)",value:Binding(get:{item.pace ?? 180},set:{value in d.book.setVoiceControls(item,rate:value)}),in:120...260,step:10).disabled(item.locked)
            }
            if !item.standardMandarinVoice {
                Text("原音色不在标准普通话库内，请重新匹配。").foregroundStyle(.orange)
            }
            VoiceArchiveRow(item:item,d:d)
            if let v=item.bridge?.key ?? item.speaker {
                let others=d.book.art.filter{$0.vocal && $0.id != item.id && $0.voiceIdentity != item.voiceIdentity && ($0.bridge?.key ?? $0.speaker)==v}
                if !others.isEmpty {Text("与 "+others.map(\.name).joined(separator:"、")+" 共用音色").foregroundStyle(.orange)}
            }
            Slider(value:Binding(get:{item.volume ?? 1},set:{value in d.book.setVoiceControls(item,level:value)}),in:0...1){Text("角色音量 \(Int((item.volume ?? 1)*100))%")}.disabled(item.locked)
        }
    }
}

struct SpeechBridge:Sendable {
    let model:String,id:String,port:Int
    var qwen=false
    var key:String {"bridge:\(port):\(model.count):\(model):\(id)"}
    var standardMandarin:Bool {qwen && model==CloudVoice.model && CloudVoice.isMandarin(id)}
    func render(_ text:String,rate:Int,frames:Int,folder:URL,socket:String?=nil,mood:String="自然")async throws->URL {
        guard standardMandarin else{throw Issue("仅允许已核对的标准普通话音色，请重新匹配。")}
        guard let socket else{throw Issue("请在云端连接页连接优云后再生成千问配音。")}
        guard text.count<=200 else{throw Issue("千问单句限 200 字，请拆分台词。")}
        let fields:Obj=["model":model,"voice":id,"input":text,"speed":Double(rate)/180,
                        "response_format":"wav","frames":frames,"mood":mood]
        let payload=try JSONSerialization.data(withJSONObject:fields)
        let data=try await CloudVoice.request(payload,socket:socket)
        guard data.count>44,data.prefix(4)==Data("RIFF".utf8),data[8..<12]==Data("WAVE".utf8) else{throw Issue("外部配音失败，请检查模型、音色及 WAV 支持。")}
        let file=folder.appendingPathComponent(UUID().uuidString+".wav")
        try data.write(to:file,options:.atomic)
        do {
            let asset=AVURLAsset(url:file)
            guard let audio=try await asset.loadTracks(withMediaType:.audio).first else{throw Issue("返回的声音无法解码")}
            let seconds=try await audio.load(.timeRange).duration.seconds
            guard seconds>0.04,seconds<=Double(frames)/24+0.04 else{throw Issue("外部配音时长不合适，请调节语速或拆分台词。")}
            return file
        }catch{try? FileManager.default.removeItem(at:file);throw error}
    }
}
extension ArtItem {
    var bridge:SpeechBridge? {
        guard external==true else{return nil}
        if useQwen==true{return SpeechBridge(model:CloudVoice.model,id:qwenSpeaker ?? "Vivian",port:0,qwen:true)}
        return SpeechBridge(model:ttsModel?.clean ?? "",id:ttsID?.clean ?? "",port:Int(UserDefaults.standard.string(forKey:"voicePort") ?? "") ?? 0)
    }
}
struct DubEditor:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @Binding var r:Reel
    let e:Int,i:Int
    @State private var player:AVAudioPlayer?
    private func percent(_ path:WritableKeyPath<Reel,[String:Int]?>,_ n:Int)->Binding<Int> {
        let key=r.deliveryKey(n)
        return Binding(get:{r[keyPath:path]?[key] ?? 100},set:{value in
            var all=r[keyPath:path] ?? [:]
            all[key]=value==100 ? nil:value
            r[keyPath:path]=all.isEmpty ? nil:all
        })
    }
    private func audition(_ line:DubLine,_ n:Int) {
        do {
            player?.stop()
            let audio=try AVAudioPlayer(contentsOf:line.file)
            let role=d.book.art.first{$0.id==line.who}
            audio.volume=Float(r.lineGain(n)*(role?.volume ?? 1))
            guard audio.play() else{throw Issue("无法播放，请更新本句配音。")}
            player=audio
        }catch{d.failure=error.localizedDescription}
    }
    private func save(_ line:DubLine,_ n:Int) {
        let panel=NSSavePanel()
        panel.nameFieldStringValue="第\(e+1)集-第\(i+1)镜-第\(n+1)句."+line.file.pathExtension
        if panel.runModal() == .OK,let url=panel.url {
            do {
                guard url.standardizedFileURL != line.file.standardizedFileURL else{return}
                try Data(contentsOf:line.file).write(to:url,options:.atomic)
            }catch{d.failure=error.localizedDescription}
        }
    }
    private var importedLines:Bool {r.voice != nil && r.voiceKey==nil && r.lines?.isEmpty==false}
    private func row(_ n:Int,_ words:String,_ part:SpokenPart?,_ span:Range<Int>?)->some View {
        let role=d.book.art.first{$0.id==part?.who}
        let recorded=r.lines.flatMap{$0.indices.contains(n) && $0[n].key==part?.key ? $0[n].recordedSource:nil}
        let voice=recorded ?? part?.bridge?.id ?? part?.voice ?? "待分配"
        let speed=percent(\.lineSpeeds,n),gain=percent(\.lineGains,n)
        return VStack(alignment:.leading,spacing:6) {
            Text(String(n+1)+" · "+words).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            HStack {
                Text((role?.name ?? (part==nil ? "待核对":"旁白"))+" · "+voice)
                if let span {Text(String(format:"开口 %.2f 秒",Double(span.lowerBound)/24))}
                else if let role,role.kind=="角色",r.refs.contains(role.id),!SpeechTiming.offscreen(words) {
                    Text("缺少开口时段").foregroundStyle(.orange)
                }else if part != nil {Text("仅配音")}
            }.font(.caption).foregroundStyle(.secondary)
            if importedLines {
                Stepper("音量 \(gain.wrappedValue)%",value:gain,in:0...100,step:5)
            }else {ViewThatFits {
                HStack {controls(n,speed,gain)}
                VStack(alignment:.leading){controls(n,speed,gain)}
            }}
            if let lines=r.lines,lines.indices.contains(n),lines[n].key==part?.key {
                HStack {
                    Button("试听"){audition(lines[n],n)}
                    Button("停止"){player?.stop()}
                    Button("导出原音…"){save(lines[n],n)}
                    if !importedLines {Button("单句重配"){update(n)}}
                }.controlSize(.small)
            }else{
                HStack {
                    Text("待更新配音").font(.caption).foregroundStyle(.secondary)
                    if r.lines != nil && !importedLines {Button("单句重配"){update(n)}.controlSize(.small)}
                }
            }
        }.padding(9).frame(maxWidth:.infinity,alignment:.leading)
            .background(.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
    }
    @ViewBuilder private func controls(_ n:Int,_ speed:Binding<Int>,_ gain:Binding<Int>)->some View {
        Picker("情绪",selection:Binding(get:{r.delivery(n)},set:{ mood in
            var all=r.lineMoods ?? [:]
            all[r.deliveryKey(n)]=mood == .normal ? nil:mood.rawValue
            r.lineMoods=all.isEmpty ? nil:all
        })){
            ForEach(Delivery.allCases,id:\.rawValue){ Text($0.rawValue).tag($0) }
        }.frame(width:134)
        Stepper("语速 \(speed.wrappedValue)%",value:speed,in:80...120,step:5).fixedSize()
        Stepper("音量 \(gain.wrappedValue)%",value:gain,in:0...100,step:5).fixedSize()
    }
    var body:some View {
        Text("多人对白每行一句。写「林舟：等等我」让本人开口，写「林舟（画外音）：等等我」沿用林舟的声音，画面人物无需对嘴。").font(.caption)
        if !r.speechLines.isEmpty {
            DisclosureGroup("逐句配音与口型 · "+String(r.speechLines.count)+" 句"){
                let plan=(try? d.book.partsForSpeech(r)) ?? []
                let spans=SpeechTiming.turns(r,d.book.identity(r),plan.map(\.who))
                let issues=SpeechTiming.cueIssues(r,d.book.art)
                if !issues.short.isEmpty {Text(issues.short.joined(separator:"\n")).foregroundStyle(.orange).font(.caption)}
                ForEach(Array(r.speechLines.enumerated()),id:\.offset){ n, words in
                    row(n,words,plan.indices.contains(n) ? plan[n]:nil,spans.indices.contains(n) ? spans[n]:nil)
                }
                Text(importedLines ? "本镜已导入逐句配音。可试听、调音量或导出。需要重新生成时，先移除配音。":"情绪和语速调整后请更新配音。音量在试听和合成时生效，导出原音保留录制电平。开口为分镜计划，实际口型请到精剪核对。").font(.caption)
            }.disabled(r.voice != nil && r.voiceKey==nil && !importedLines).onDisappear{player?.stop()}
        }
        HStack{
            Button("更新本镜配音"){update(nil)}.disabled(r.voice != nil && r.voiceKey==nil)
            if let lines=r.lines {
                Menu("单句重配"){
                    ForEach(lines.indices,id:\.self){n in Button("\(n+1) · "+String(lines[n].text.prefix(18))){update(n)}}
                }
            }
            Button("导入音效…"){
                let panel=NSOpenPanel();panel.allowedContentTypes=[.audio]
                if panel.runModal() == .OK,let url=panel.url {
                    do{r.effect=try d.book.copyIn(url)}catch{d.failure=error.localizedDescription}
                }
            }
            if r.effect != nil {
                Button("移除音效"){r.effect=nil}
                Slider(value:Binding(get:{r.effectVolume ?? 1},set:{r.effectVolume=$0}),in:0...1){Text("音效")}
            }
        }
    }
    func update(_ index:Int?){
        s.perform{try await d.voiceShot(e,i,forceLine:index,socket:s.tunnel?.socket);try d.save();d.message="本镜配音已更新，合成后生效。"}
    }
}

enum CloudVoice {
    static let model="Qwen3-TTS-12Hz-1.7B-CustomVoice"
    // 只保留标准普通话 CustomVoice 音色；Dylan（北京话）、Eric（四川话）及外语角色不再提供。
    static let speakers=[
        ("Vivian","标准普通话 · 明亮女声"),("Serena","标准普通话 · 温柔女声"),("Uncle_Fu","标准普通话 · 低沉男声")
    ]
    static func isMandarin(_ id:String)->Bool {speakers.contains{$0.0==id}}
    static func approvedArchive(_ token:String)->Bool {
        SoundStage.mandarin.contains(token) || speakers.contains {
            SpeechBridge(model:model,id:$0.0,port:0,qwen:true).key==token
        }
    }
    static func request(_ data:Data,socket:String)async throws->Data {
        try await Task.detached {
            let proc=Process(),input=Pipe(),output=Pipe()
            proc.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
            proc.arguments=["-F","/dev/null","-T","-S",socket,"-o","BatchMode=yes","-o","ProxyCommand=/usr/bin/false","root@zhijia-instance","/root/zhijia-tts/env/bin/python","/root/zhijia-tts/qwen_voice.py"]
            proc.standardInput=input;proc.standardOutput=output;proc.standardError=FileHandle.nullDevice
            try proc.run()
            let timeout=Task {
                do{try await Task.sleep(for:.seconds(220))}catch{return}
                if proc.isRunning {proc.terminate()}
            }
            defer{timeout.cancel()}
            try input.fileHandleForWriting.write(contentsOf:data)
            try input.fileHandleForWriting.close()
            let result=output.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if result==Data("QUEUE_UNAVAILABLE".utf8){throw Issue("优云已连接，但无法确认绘图队列状态。未开始配音，请检查 ComfyUI 就绪状态后重试。")}
            if result==Data("GPU_BUSY".utf8){throw Issue("优云队列忙或剩余显存不足 7 GiB，请等视频任务结束再配音。")}
            guard proc.terminationStatus==0,result.count>44 else{throw Issue("优云配音未返回音频，请核对 SSH 连接和模型部署。")}
            return result
        }.value
    }
}

enum Delivery:String,CaseIterable {
    case normal="自然",soft="轻声",urgent="急切",angry="愤怒",sad="哽咽",calm="释然",happy="喜悦"
    var direction:String {
        switch self {
        case .normal:return ""
        case .soft:return "softly"
        case .urgent:return "with urgency"
        case .angry:return "with anger"
        case .sad:return "choking back tears"
        case .calm:return "with relief"
        case .happy:return "joyfully"
        }
    }
    var scale:Double {
        switch self {
        case .normal:return 1
        case .urgent:return 1.11
        case .soft:return 0.94
        case .angry:return 1.06
        case .sad:return 0.88
        case .calm:return 0.92
        case .happy:return 1.04
        }
    }
}
extension Reel {
    var speechLines:[String] {caption.components(separatedBy:.newlines).map(\.clean).filter{!$0.isEmpty}}
    func deliveryKey(_ n:Int)->String {String(n)+"|"+(speechLines.indices.contains(n) ? speechLines[n]:"")}
    func delivery(_ n:Int)->Delivery {Delivery(rawValue:lineMoods?[deliveryKey(n)] ?? "") ?? .normal}
    func lineSpeed(_ n:Int)->Double {Double(min(120,max(80,lineSpeeds?[deliveryKey(n)] ?? 100)))*0.01}
    func lineGain(_ n:Int)->Double {Double(min(100,max(0,lineGains?[deliveryKey(n)] ?? 100)))*0.01}
}
struct VoiceEdition:Codable,Equatable {
    var token:String,rate:Int,volume:Double,sample:URL?,profile:SpeechAudit?
}
extension ArtItem {
    var spokenNames:[String] {
        let raw=name.clean
        let names=raw.components(separatedBy:CharacterSet(charactersIn:"/／")).map(\.clean)
        guard names.count==2,names.allSatisfy({(2...10).contains($0.count)}),
              names[0].hasSuffix(names[1]) || names[1].hasSuffix(names[0]) else{return [raw]}
        return [raw]+names
    }
}
extension Drama {
    mutating func resolveVoiceFamilies()throws {
        let ids=art.indices.filter{art[$0].vocal}
        var links=[String:Set<String>]()
        for i in ids {
            let aliases=art[i].spokenNames
            guard aliases.count==3,let full=aliases.dropFirst().max(by:{$0.count<$1.count}) else{continue}
            for key in aliases {links[key,default:[]].insert(full)}
        }
        // Also honour explicit labels such as 小满（唐小满） in the asset heading.
        // Do not guess from names or plain mentions in the rest of the description.
        let roster=Set(ids.map{art[$0].name.clean})
        for i in ids {
            let short=art[i].name.clean
            guard short.count>=2 else{continue}
            let heading=art[i].detail.clean.replacingOccurrences(of:"(",with:"（").replacingOccurrences(of:")",with:"）")
            guard heading.hasPrefix(short+"（"),let close=heading.firstIndex(of:"）") else{continue}
            let full=String(heading[..<close].dropFirst(short.count+1)).clean
            if full != short,full.hasSuffix(short),roster.contains(full) {links[short,default:[]].insert(full)}
        }
        var groups=[String:[Int]]()
        for i in ids {
            let a=art[i],raw=a.name.clean
            let candidates=links[raw] ?? []
            guard candidates.count<2 else{throw Issue("别名「"+raw+"」指向多个角色，请使用全名。")}
            let label=candidates.first ?? (raw.isEmpty ? a.id.uuidString:raw)
            groups[label,default:[]].append(i)
        }
        // An established owner survives wardrobe versions and later display-name edits.
        var canonical=[UUID:String]()
        for i in ids {
            let a=art[i]
            guard let owner=a.voiceOwner else{continue}
            if canonical[owner]==nil || a.id==owner {canonical[owner]=links[a.name.clean]?.first ?? a.voiceIdentity}
        }
        var resolved=[String:[Int]]()
        for (label,rows) in groups {
            let owners=Set(rows.compactMap{art[$0].voiceOwner})
            let target=owners.count==1 ? canonical[owners.first!] ?? label : label
            resolved[target,default:[]].append(contentsOf:rows)
        }
        for (name,rows) in resolved {
            let existing=Set(rows.compactMap{art[$0].voiceOwner})
            let first=rows.first{art[$0].kind=="角色" && art[$0].name.clean==name} ?? rows[0]
            let owner=existing.count==1 ? existing.first! : (art[first].voiceOwner ?? art[first].id)
            for i in rows {art[i].voiceOwner=owner;art[i].voiceFamily=name}
        }
    }
    mutating func setVoiceControls(_ actor:ArtItem,rate:Int?=nil,level:Double?=nil){
        for i in art.indices where art[i].vocal && art[i].voiceIdentity==actor.voiceIdentity && !art[i].locked {
            if let rate {art[i].pace=rate}
            if let level {art[i].volume=level}
        }
    }
    mutating func archiveVoices(){
        var versions=voiceEditions ?? [:]
        for actor in art where actor.vocal {
            guard let owner=actor.voiceOwner?.uuidString,let token=actor.voiceToken else{continue}
            let next=VoiceEdition(token:token,rate:actor.pace ?? 180,volume:actor.volume ?? 1,sample:nil,profile:nil)
            if let old=versions[owner]?.last,old.token==token && old.rate==next.rate && old.volume==next.volume {continue}
            versions[owner,default:[]].append(next)
        }
        if !versions.isEmpty {voiceEditions=versions}
    }
}

// Compare broad acoustic changes, not speaker identity. Ignore silence between words.
struct SpeechAudit:Codable,Equatable {
    let digest:String,level:Double,seconds:Double,clipping:Double
    let pitch:Double?
    static func digest(_ file:URL)throws->String {
        Data(SHA256.hash(data:try Data(contentsOf:file,options:.mappedIfSafe))).base64EncodedString()
    }
    static func measure(_ file:URL)throws->SpeechAudit {
        let input=try AVAudioFile(forReading:file)
        let rate=input.processingFormat.sampleRate
        guard rate>=8000,input.length>0,Double(input.length)/rate<=120,
              let buf=AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:AVAudioFrameCount(input.length)) else{throw Issue("配音格式或长度异常")}
        try input.read(into:buf)
        guard let data=buf.floatChannelData?[0],buf.frameLength>0 else{throw Issue("配音无法读取")}
        let n=Int(buf.frameLength),strideSize=max(1,Int(rate/6000))
        var peak=0,total=0.0,hz=[Double]()
        for i in 0..<n {
            let x=Double(data[i])
            guard x.isFinite else{throw Issue("配音含无效采样")}
            total+=x*x
            if abs(x)>0.999 {peak+=1}
        }
        let sampleRate=rate/Double(strideSize),size=Int(sampleRate*0.04)
        for start in stride(from:0,to:max(0,n-size*strideSize),by:max(n/36,Int(rate*0.04))) {
            let a=(0..<size).map{Double(data[start+$0*strideSize])}
            var best=0.62,lag=0
            for k in Int(sampleRate/380)...Int(sampleRate/75) {
                var xx=0.0,yy=0.0,xy=0.0
                for i in k..<size {xx+=a[i]*a[i];yy+=a[i-k]*a[i-k];xy+=a[i]*a[i-k]}
                if xx<0.002 || yy<0.002 {continue}
                let c=xy/sqrt(xx*yy)
                if c>best {lag=k;best=c}
            }
            if lag>0 {hz.append(sampleRate/Double(lag))}
        }
        return SpeechAudit(digest:try digest(file),level:10*log10(max(1e-12,total/Double(n))),seconds:Double(n)/rate,clipping:Double(peak)/Double(n),pitch:hz.count>=6 ? hz.sorted()[hz.count/2]:nil)
    }
    func problem(_ baseline:SpeechAudit?,frames:Int)->String? {
        if seconds<0.04 || seconds>Double(frames)/24+0.05 {return "时长不匹配"}
        if level < -58 {return "近乎静音"}
        if clipping>0.025 {return "严重削波"}
        guard let base=baseline,min(seconds,base.seconds)>0.8 else{return nil}
        let delta=abs(level-base.level)
        if delta>22 {return "与参考样音响度差异过大"}
        if let p=pitch,let q=base.pitch,abs(log2(p/q))>0.8,delta>12 {return "音高与响度同时异常"}
        return nil
    }
}

private struct VoiceArchiveRow:View {
    let item:ArtItem
    @ObservedObject var d:Director
    @State private var player:AVAudioPlayer?
    var body:some View {
        if let owner=item.voiceOwner,let history=d.book.voiceEditions?[owner.uuidString],let latest=history.last {
            DisclosureGroup("声音档案 · "+item.voiceIdentity+" · v"+String(history.count)){
                let linked=Set(d.book.art.filter{$0.voiceOwner==owner}.map(\.name))
                Text("全剧共用 · "+linked.sorted().joined(separator:"、")).font(.caption)
                if latest.token != item.voiceToken || latest.rate != (item.pace ?? 180) || latest.volume != (item.volume ?? 1) {
                    Text("新设置将在下次配音时定版").foregroundStyle(.orange)
                }
                ForEach(history.indices.reversed().map{$0},id:\.self){n in
                    let v=history[n]
                    HStack{
                        Text("v\(n+1) · "+v.token+" · 语速 \(v.rate) · 音量 \(Int(100*v.volume))%").font(.caption).textSelection(.enabled)
                        if !CloudVoice.approvedArchive(v.token) {
                            Text("历史音色已停用").font(.caption)
                        }else if let url=v.sample {
                            Button("试听样音"){
                                player?.stop()
                                do {player=try AVAudioPlayer(contentsOf:url);player?.play()}
                                catch {d.failure="样音文件不可用，请检查原配音。"}
                            }
                        }else{Text("待首次配音").font(.caption)}
                    }
                }
            }.onDisappear{player?.stop()}
        }
    }
}
