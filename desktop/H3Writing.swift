import Foundation

// MiniMax-AI/MiniMax-H3 skills/h3-prompt-writing. Persist the input roles,
// not the finished text. Optional guides can change before first submission.
struct H3Writing: Codable {
    var end:Int?
    var roles:[String] = []
    var names:[String] = []
    var sheetSlots:[Int]?
    var costumeOwner:[Int:Int]?
    var prefix:String = ""
    var cleanPicture:Bool?
    var exitPose:String?
    var dialogue:[H3Line]?

    static func performance(_ text:String)->String {
        let markers=ShotCues.matches(#"\[\d+\.\d+s–\d+\.\d+s\]"#,text)
        guard let first=markers.first else{return "Composition and performance: "+text}
        let source=text as NSString
        let opening=source.substring(to:first.range.location).clean
        let beats=markers.enumerated().map { i,match in
            let end=i+1<markers.count ? markers[i+1].range.location:source.length
            return source.substring(with:NSRange(location:match.range.location,length:end-match.range.location)).clean
        }
        return ([opening.isEmpty ? "":"Opening and timing: "+opening,"Visible action in sequence:"]+beats).filter{!$0.isEmpty}.joined(separator:"\n")
    }
    static let direction = """
    对白按说话顺序分段，每次换人另起百分比时间段，开头使用 @[角色名] speaks，留足每句中文发音、停顿及闭口时间。听者不跟读，画外音、心声和设备播报不安排口型。
    逐段标明道具数量、归属、位置、开合、表面与内容，只有剧情指定时才展示图像。普通正文用成行浅色短线或微波浪线，题字留空后期排中文。插画仅在指认页局部出现，图解按原布局。容器取出物品后内部不能残留副本。\n    屏幕倒放上一镜时，用 reverse playback 标明回放，明确监视器内展示的道具名并绑定上一镜同一道具。在单独句子描述屏幕内容，用独立百分比动作段写 presses stop 停格。现场角色、手势和台词另起句，手指停在边框旁，固定机位。正常聊天、通话和电视画面不使用此标记。
    H3 单镜执行：frame 用英文明确风格、景别、构图、光向和初始站位。motion 用自然英文写可见变化、镜头运动方式、必要的幅度与速度、接触反应和收势，保留原有动作方向。标牌等可见文字用英文双引号保留原文。设备屏幕按剧情用无字图标表达，聊天用小圆头像与空白气泡，通话用头像与听筒图标，语音消息用波形，应用桌面用无标签图标。写清亮屏时机，屏内联系人不增加出镜角色或台词。对白逐字放 caption，口型与表情写入 motion，环境物理声随动作写，禁止把配乐、解说、对白写进画面。只使用约定的资产和百分比标记，不写 H3 字段、绝对秒数、Shot、Subject 或 Picture 编号。修复时同样遵守，严禁改变原剧情。交手、绕行或换位时，在 motion 中按 [0%] 起势、实际动作变化百分比、收势分段，明确每个人相对位置、动作方向和朝向，避免越轴。保持同一人的名字，避免混淆镜头运动与人物移动。
    """
    func retention(_ kind:String)->String {
        switch kind {
        case "角色": return "facial identity, build and distinctive features"
        case "场景": return "spatial layout and fixed landmarks, with the lighting of this shot"
        case "道具": return "object shape, material, scale and markings"
        case "造型","服装": return "garment cut, fabric, colors and accessories"
        default:return "the assigned visual features"
        }
    }
}

extension Project {
    var h3Opening:Bool {
        mode != "参考图视频" && (picture != nil || (usesBoards && !drawsEnd) || mode=="首帧视频")
    }
    var h3Mode:String {
        if mode=="参考图视频" {return "Ref2VA"}
        if endGuide != nil {return h3Opening ? "FL2VA":"L2VA"}
        return h3Opening ? "I2VA":"T2VA"
    }
    var h3Count:Int {(picture == nil ? 0:1)+(extraPictures?.count ?? 0)}
    func h3Text(_ i:Int,_ spec:H3Writing)->String {
        let raw=shots[i]
        let content=spec.prefix.isEmpty || !raw.hasPrefix(spec.prefix) ? raw:String(raw.dropFirst(spec.prefix.count))
        var body=content.components(separatedBy:"\n对白：")[0]
        let baseEnd=nativeFrames == nil ? 120:min(360,totalSeconds*24)
        let end=endGuide.map{$0.index+1} ?? spec.end ?? baseEnd
        func clock(_ frames:Int)->String {String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),Double(frames)/24)}
        let t=clock(end)
        var path=[String]()
        if let mid=middleGuide {path.append("Pass through the guided pose and framing at \(clock(mid.index)) seconds without cutting.")}
        path.append("Complete the action by \(t) seconds and preserve the final gaze, hand contact and screen direction.")
        if end<baseEnd {path.append("Hold the achieved state for the remaining frames, with no new action.")}
        if spec.cleanPicture==true {
            let policy=visualGuide?.contains("Device display only (")==true ? "Device interfaces use only text-free symbols.":"Preserve explicitly scripted writing on physical objects and screens."
            path.append("Clean picture only. No subtitles, captions, dialogue text or graphic overlays. "+policy)
        }
        let turns=spec.dialogue ?? []
        let sound=turns.isEmpty ? "Natural location ambience and synchronized movement sounds only. No speech or music.":"Clear foreground Mandarin dialogue exactly as marked, with natural pauses, subtle location ambience and movement sounds. No other voices, narration or music."
        var context=visualGuide?.clean ?? ""
        if (flowEdition ?? 0)>=4 {
            body=H3Writing.performance(body)
            if !context.isEmpty {context="Shot-specific constraints:\n"+context}
            if spec.roles.contains("道具") {
                path.append("Track each prop's count, scale and holder through occlusion. Change possession only at the scripted transfer.")
            }
            if spec.roles.contains("角色") {
                path.append("Keep identity and clothing attached to each actor as they move. Follow the scripted entrances and exits.")
            }
        }
        if (flowEdition ?? 0)>=5 {
            if let mid=middleGuide {
                path.append("Approach the pose at "+clock(mid.index)+"s continuously; carry momentum and contact through it into the follow-through.")
            }
            if let pose=spec.exitPose,!pose.isEmpty {path.append("Final state only: "+pose)}
        }
        if !turns.isEmpty {
            context=context.replacingOccurrences(of:"仅自然环境声，禁止合成对白、旁白、配乐、字幕和水印。",with:"仅指定说话人发声，禁止字幕和水印。")
            for turn in turns.reversed() {
                let direction=turn.direction(spec,reference:h3Mode=="Ref2VA")
                if let location=body.range(of:turn.marker) {
                    body.insert(contentsOf:" "+direction+" ",at:location.upperBound)
                }else{path.insert(direction,at:0)}
            }
        }
        if h3Mode=="Ref2VA" {
            var definitions=[String](),keep=[String](),labels=[String]()
            for index in 0..<h3Count {
                let n=index+1, pic="<Picture \(n)>"
                let kind=spec.roles.indices.contains(index) ? spec.roles[index]:""
                if let owner=spec.costumeOwner?[n] {
                    body=body.replacingOccurrences(of:pic,with:"the outfit of <Subject \(owner)>")
                    body=body.replacingOccurrences(of:"<Subject \(n)>",with:"<Subject \(owner)>")
                    continue
                }
                if kind=="prior" {
                    definitions.append("\(pic) is the preceding shot's final composition.")
                    keep.append("\(pic) ([Shot 1] opening): fully_preserved - match the pose, direction and prop placement.")
                    path.insert("Continue from \(pic) without replaying the previous action.",at:0)
                    labels.append(pic)
                } else {
                    let subject="<Subject \(n)>", features=spec.retention(kind)
                    let name=spec.names.indices.contains(index) ? " ("+spec.names[index]+")":""
                    definitions.append("\(subject)\(name) takes \(features) from \(pic).")
                    if let outfit=spec.costumeOwner?.first(where:{$0.value==n})?.key {
                        definitions.append("\(subject) wears the clothing from <Picture \(outfit)> instead of the base portrait outfit. Both images describe one person.")
                        keep.append("<Picture \(outfit)> (wardrobe of \(subject) in [Shot 1]): partially_preserved - garment cut, colors, fabric and accessories only.")
                    }
                    if spec.sheetSlots?.contains(n)==true {
                        definitions.append("\(pic) shows several angles of ONE person, \(subject). Use the leftmost view for identity, the other views only for orientation. Render a single continuous figure, no duplicates, panels or extra props.")
                    }
                    keep.append("\(subject) (appears in [Shot 1]): fully_preserved - retain \(features) whenever visible.")
                    body=body.replacingOccurrences(of:pic,with:subject)
                    labels.append(subject)
                }
            }
            if drawsRefStart {path.insert("Open on the supplied first-frame guide.",at:0)}
            if endGuide != nil {path.append("Settle into the guided final composition at \(t) seconds.")}
            let task=anchorsStart || middleGuide != nil || endGuide != nil ? "keyframe completion + reference generation":"reference generation"
            let detail="Keep the specified visual style and a continuous camera perspective.\n[Shot 1] "+([body]+path+[context,ScreenLanguage.rule]).filter{!$0.isEmpty}.joined(separator:"\n")
            return ["subject_definitions:\n"+definitions.joined(separator:"\n"),
                    "summary:\n[\(task)] One continuous \(t)-second shot using "+labels.joined(separator:", ")+" only at their indicated appearances.",
                    "retention_analysis:\n"+keep.joined(separator:"\n"),
                    "detailed_description:\n"+detail,"overall_soundscape:\n"+sound,"non_diegetic_music:\nN/A"].joined(separator:"\n\n")
        }
        var first=""
        switch h3Mode {
        case "I2VA":
            first="For the target video, at 0.00 seconds into the target video, <Picture 1> (from [Shot 1]) is fully referenced."
            path.insert("Develop from <Picture 1> with the same identities, clothing and layout.",at:0)
        case "FL2VA":
            first="How the reference pictures align with the target video — Picture 1 (from Shot 1) aligns with the 0.00-second mark of the target video; Picture 2 (from Shot 1) aligns with the \(t)-second mark of the target video."
            path.append("Move continuously from Picture 1 through the intermediate poses into Picture 2 without a cut.")
        case "L2VA":
            first="How the reference pictures align with the target video — <Picture 1> (from [Shot 1]) aligns with the \(t)-second mark of the target video."
            path.append("Approach the pose and framing of <Picture 1> gradually, reaching it only at the end.")
        default: break
        }
        let detail=([body]+path+[context,ScreenLanguage.rule]).filter{!$0.isEmpty}.joined(separator:"\n")
        return [first,"integrated_multimodal_description: [Shot 1] "+detail,"overall_soundscape: "+sound,"non_diegetic_music: N/A"].filter{!$0.isEmpty}.joined(separator:"\n\n")
    }
    func validateH3(_ graph:Obj)throws {
        guard let spec=h3Writing else{return}
        let text=promptForVideo(cursor)
        if let spoken=spec.dialogue,!spoken.isEmpty {
            let blocks=ShotCues.matches(#"<d>[^<>]+</d>"#,text).map{(text as NSString).substring(with:$0.range)}
            guard blocks==spoken.map(\.block),!text.contains("No speech or music."),!text.contains("禁止合成对白") else{
                throw Issue.shot("对白预检 · 说话顺序、台词原文或声音要求冲突，请核对本镜。")
            }
        }
        let refs=mode=="参考图视频"
        let maxPicture=refs ? h3Count:(h3Opening ? 1:0)+(endGuide==nil ? 0:1)
        let tokens=try NSRegularExpression(pattern:#"(?i)<(Picture|Subject|Video|Audio)\s*([0-9]+)>"#)
        let source=text as NSString
        for token in tokens.matches(in:text,range:NSRange(location:0,length:source.length)) {
            let type=source.substring(with:token.range(at:1))
            let number=Int(source.substring(with:token.range(at:2))) ?? 0
            guard number>0,number<=maxPicture,
                  type=="Picture" || (refs && type=="Subject" && spec.costumeOwner?[number]==nil && text.contains("<Subject \(number)>") && !(number==1 && spec.roles.first=="prior")) else {
                throw Issue("H3 引用没有对应输入，请检查本镜资产与手填的图片编号。")
            }
        }
        if (flowEdition ?? 0)>=3,refs {
            let mid=PromptDelivery.fields(graph,"91")?["frame_idx"] as? Int
            let start=PromptDelivery.fields(graph,"87")?["frame_idx"] as? Int
            guard mid==middleGuide?.index,start==(anchorsStart ? 0:nil),
                  (mid ?? 1)>0,(mid ?? 0)<(endGuide?.index ?? nativeFrames ?? 124)
            else{throw Issue.shot("引导帧预检 · 首帧或中间站位帧与原计划不一致，已暂停本镜")}
        }
        let fields=refs ? ["subject_definitions","summary","retention_analysis","detailed_description"]:["integrated_multimodal_description"]
        let headings=fields+["overall_soundscape","non_diegetic_music"]
        let lines=text.components(separatedBy:"\n")
        guard headings.allSatisfy({name in lines.filter{$0.hasPrefix(name+":")}.count==1}) else {
            throw Issue("H3 段落重复，请只填写画面与动作内容，系统会按工作流添加字段。")
        }
        let node=graph["8"] as? Obj, args=node?["inputs"] as? Obj
        let tail=(graph["89"] as? Obj)?["inputs"] as? Obj
        guard args?["length"] as? Int == (nativeFrames ?? 124),
              tail?["frame_idx"] as? Int == endGuide?.index,
              (args?["first_frame"] != nil)==h3Opening,
              node?["class_type"] as? String == (refs ? "MiniMaxH3ReferenceToVideo":"MiniMaxH3ImageToVideo"),
              !refs || ((1...9).contains(h3Count) && h3Count==1+(remotePictures?.count ?? 0) && remoteImage != nil && (spec.roles.isEmpty || spec.roles.count==h3Count)) else {
            throw Issue("H3 模式、参考图数量、片长或尾帧位置已变化，请重新核对本镜。")
        }
    }
}

extension H3Writing {
    mutating func bindCostumes(_ check:CaptureCheck) {
        costumeOwner=nil
        let offset=roles.first=="prior" ? 1:0
        guard Array(roles.dropFirst(offset))==check.refs.map(\.kind),
              Array(names.dropFirst(offset))==check.refs.map(\.name) else{return}
        var groups=[Int:[Int]]()
        for (i,item) in check.refs.enumerated() where item.kind=="造型" {
            let specified=check.decisions.filter{$0.asset==item.id && $0.kept}.map(\.owner)
            let actors=check.refs.indices.filter{j in
                let actor=check.refs[j]
                guard actor.kind=="角色",!actor.name.clean.isEmpty else{return false}
                if !specified.isEmpty {return specified.contains(actor.id)}
                return item.name.hasPrefix(actor.name+"·")
            }
            if actors.count==1,let j=actors.first {
                groups[j+offset+1,default:[]].append(i+offset+1)
            }
        }
        for (owner,slots) in groups where slots.count==1 {
            if costumeOwner==nil {costumeOwner=[:]}
            costumeOwner?[slots[0]]=owner
        }
    }
}

struct H3Line:Codable,Equatable {
    let actor:String
    let number:Int
    let text:String
    let start:Int
    let end:Int
    let marker:String
    var block:String {"<d>[Chinese] "+text+"</d>"}
    func direction(_ spec:H3Writing,reference:Bool)->String {
        var speaker=actor
        if reference,let i=spec.names.indices.first(where:{spec.names[$0]==actor && spec.roles.indices.contains($0) && spec.roles[$0]=="角色"}) {
            speaker="<Subject \(i+1)>"
        }
        let when=String(format:"%.2f–%.2fs",locale:Locale(identifier:"en_US_POSIX"),Double(start)/24,Double(end)/24)
        return "At \(when), \(speaker) (S\(number)), on camera with a clear natural Mandarin voice, says \(block) Match lip movements to these words and pauses. Other actors listen silently."
    }
}

extension Drama {
    func h3Lines(_ r:Reel)->[H3Line] {
        guard alignSpeech==true,!r.caption.clean.isEmpty,let plan=try? partsForSpeech(r),
              let cues=try? ShotCues.intervals(r.framePrompt,end:r.end) else{return []}
        let people=identity(r),turns=SpeechTiming.turns(r,people,plan.map(\.who))
        let cast=art.filter{$0.kind=="角色"}
        return plan.indices.compactMap{i in
            let words=plan[i].text
            guard let t=turns[i],let actor=people.first(where:{$0.id==plan[i].who}),
                  let id=cast.firstIndex(where:{$0.voiceIdentity==actor.voiceIdentity}),
                  !words.contains("<"),!words.contains(">"),!words.contains("["),
                  words.range(of:#"[\p{Han}]"#,options:.regularExpression) != nil,
                  let cue=cues.first(where:{$0.span.contains(t.lowerBound+r.start)}) else{return nil}
            return H3Line(actor:actor.name,number:id+1,text:words,start:t.lowerBound+r.start,end:t.upperBound+r.start,marker:"["+cue.clock+"]")
        }
    }
}
