import Foundation

// MiniMax-AI/MiniMax-H3 skills/h3-prompt-writing. Persist the input roles,
// not the finished text. Optional guides can change before first submission.
struct H3Writing: Codable {
    var end:Int?
    var roles:[String] = []
    var names:[String] = []
    var sheetSlots:[Int]?
    var costumeOwner:[Int:Int]?
    var verifiedWardrobeSlots:[Int]?
    var scopedRoles:[UUID:String]?
    var wrist:Wrist?
    var prefix:String = ""
    var cleanPicture:Bool?
    var exitPose:String?
    var dialogue:[H3Line]?
    var guardSpeechStart:Bool?
    // nil keeps historical prompt bytes stable on receipt recovery.
    var ensembleSlots:[Int]?
    var standardMandarin:Bool?
    var normalizeVoiceDirections:Bool?
    // Only new, verified multi-actor captures opt in. Preserve historical deliveries.
    var wardrobeOnlySlots:[Int]?
    var postDubPhone:Bool?
    var guardDialogueWindows:Bool?
    // Absent on old receipts so that their exact cloud prompts remain reproducible.
    var ambienceOnly:Bool?
    var sustainEmbrace:Bool?
    var separateBackgroundCues:Bool?

    // A set call is a production cue, not a speaking turn for a visible actor.
    // Apply this before inserting <d> blocks, never to the actual dialogue.
    static func setCues(_ text:String)->String {
        text.replacingOccurrences(of:#"(?i)\b(?:a |the )?distant (?:shout|voice|call) (?:calls|brings) the (?:take|scene|action) to a (?:stop|halt)\b"#,
                                  with:"A stop signal reaches the set",options:.regularExpression)
    }

    // Only explicit sustained contact in the action track. Never infer it from
    // dialogue, a single hug, or a scene in which the actors later part.
    static func holdsEmbrace(_ prompt:String)->Bool {
        let body=prompt.components(separatedBy:"\n对白：")[0].lowercased()
        let hold=["remains embraced","remain embraced","stay embraced","still embracing","keep hugging","全程相拥","始终相拥","一直抱着","保持拥抱","仍紧紧相拥"]
        let release=["release","separate","let go","lets go","pull away","pulls away","step back","steps back","break the embrace","breaks the embrace","part ways","stop hugging","no longer","not still","分开","松开","放手","放开","推开","退开","松手","结束拥抱","不再相拥"]
        return hold.contains(where:body.contains) && !release.contains(where:body.contains)
    }

    // A recorded message is dubbed from the off-camera character's locked voice.
    // Keep its visual cue and timing without also asking H3 to invent the recording.
    static func silentMessage(_ body:String)->String {
        let replacements=[
            (#"(?i)\b(?:an? |the )?(?:aged |elderly |young |older )?(?:standard Mainland Mandarin )?voice (?:begins|starts) from the (?:phone )?speaker\b"#,"the phone starts message playback silently"),
            (#"(?i)\bthe (?:aged |elderly |young |older )?voice resumes\b"#,"silent message playback resumes"),
            (#"(?i)\blips parting to speak\b"#,"lips part briefly in anticipation, interrupted before any sound")
        ]
        return replacements.reduce(body) { s,pair in
            s.replacingOccurrences(of:pair.0,with:pair.1,options:.regularExpression)
        }
    }


    func fittedLook(_ slot:Int,owner:Int)->String? {
        guard wardrobeOnlySlots?.contains(slot)==true,costumeOwner?[slot]==owner,
              roles.count==names.count,roles.indices.contains(slot-1),roles.indices.contains(owner-1),
              roles[slot-1]=="造型",roles[owner-1]=="角色",!names[owner-1].isEmpty,
              costumeOwner?.values.filter({$0==owner}).count==1 else{return nil}
        let stem=names[owner-1]+"·"
        guard names[slot-1].hasPrefix(stem) else{return nil}
        let garment=String(names[slot-1].dropFirst(stem.count))
        return garment.range(of:#"\A[\p{Han}]{2,22}\z"#,options:.regularExpression) == nil ? nil:garment
    }

    // Bind only sentence-leading action subjects with unique, explicit picture-name
    // declarations. Leave ambiguous surnames, quoted words and dialogue untouched.
    func bindActionOwners(_ script:String)->String {
        guard let slots=wardrobeOnlySlots,!slots.isEmpty,roles.count==names.count else{return script}
        var aliases=[String:[Int]]()
        for i in roles.indices where roles[i]=="角色" {
            guard names[i].range(of:#"\A[\p{Han}]{2,4}\z"#,options:.regularExpression) != nil,
                  let first=names[i].first,let latin=String(first).applyingTransform(.toLatin,reverse:false)
            else{return script}
            let surname=latin.folding(options:.diacriticInsensitive,locale:Locale(identifier:"en_US_POSIX")).capitalized
            aliases[surname,default:[]].append(i+1)
        }
        var rows=script.components(separatedBy:"\n")
        for (alias,owners) in aliases where owners.count==1 {
            guard let owner=owners.first,alias.range(of:#"\A[A-Z][a-z]{2,7}\z"#,options:.regularExpression) != nil,
                  script.contains("<Picture \(owner)> "+names[owner-1]),
                  slots.contains(where:{fittedLook($0,owner:owner) != nil}) else{continue}
            let pattern = #"(\A\[[0-9.s–-]+\]\s+|(?<=[.!?])\s+)"# + alias + #"(?=\s+(?:silently |slowly |alone |now )?(?:raises|lifts|faces|holds|points|turns|steps|lowers|closes|opens|keeps|looks|stays|pulls|reaches|moves|takes|passes|nods|sits|stands)\b)"#
            for j in rows.indices where rows[j].hasPrefix("[") && !rows[j].contains("<d>") && !rows[j].contains("“") && !rows[j].contains("\"") {
                rows[j]=rows[j].replacingOccurrences(of:pattern,with:"$1<Picture \(owner)>",options:.regularExpression)
            }
        }
        return rows.joined(separator:"\n")
    }


    // Run on stage directions before inserting the script's dialogue blocks.
    // Do not replace place names in scene descriptions or speaker labels.
    static func neutralVoice(_ text:String)->String {
        let places="Hangzhou|Sichuan|Beijing|Shanghai|Guangdong|Cantonese|Shanghainese|Taiwanese|Hokkien|Chongqing|Hong Kong"
        let regional="杭州|浙江|上海|江浙|四川|成都|广东|广州|重庆|北京|东北|天津|河南|山东|台湾|闽南"
        let rules=[
            (#"(?i)\b(?:"# + places + #")(?:[- ]accented)?\s+voice\b"#,"standard Mainland Mandarin voice"),
            (#"(?i)\b(?:"# + places + #")(?:[- ]accented)?\s+(?:accent|dialect|mandarin)\b"#,"standard Mainland Mandarin"),
            (#"(?:[带操用说]着?|略带|带有|一口)(?:"# + regional + #")(?:方言|口音|腔调|腔|话)"#,"用标准普通话"),
            (#"(?:"# + regional + #")(?:方言|口音|腔调|腔|话)(?=的?(?:声音|嗓音|女声|男声|说|问|喊|答|传))"#,"标准普通话")
        ]
        return rules.reduce(text) { s,rule in
            s.replacingOccurrences(of:rule.0,with:rule.1,options:.regularExpression)
        }
    }

    // The beat summary is for planning. H3 has spoken it verbatim as narration.
    static func visualDirections(_ guide:String)->String {
        guide.components(separatedBy:"\n").map {line in
            guard line.clean.hasPrefix("叙事目标 "),let split=line.range(of:" · 景别 ") else{return line}
            return "景别 "+String(line[split.upperBound...])
        }.joined(separator:"\n")
    }

    // Only rephrase a reaction explicitly confined to a handset, before
    // inserting dialogue. Previously saved guides retain the exact old bytes.
    static func insetReactions(_ script:String)->String {
        let clauses=[
            (#"(?i)(\binside (?:the |a )?(?:small |upright |vertical |handheld ){0,3}(?:smart)?phone(?: screen)?\b(?:(?!outside|beyond|in the air)[^\n.!?<>]){0,120}?)\bfloating heart icons\b"#,
             "$1tiny heart icons scrolling up within a masked column of screen pixels inside the bezel"),
            (#"((?:手机屏幕内|手机屏内|手机玻璃内|手机内|手机里)(?:(?!屏外|机外|空中|外面)[^\n。！？<>]){0,65}?)(?:上浮|漂浮|飘浮)的?爱心"#,
             "$1沿屏内窄栏向上滚动、到内边缘即消失的小爱心")
        ]
        return clauses.reduce(script){value,pair in
            value.replacingOccurrences(of:pair.0,with:pair.1,options:.regularExpression)
        }
    }

    static func printToStage(_ script:String)->String? {
        let spans=ShotCues.matches(#"\[(\d+\.\d+)s–\d+\.\d+s\]"#,script)
        let source=script as NSString
        guard let first=spans.first else{return nil}
        let intro=source.substring(to:first.range.location).lowercased()
        guard ["printed surface","the print shows","海报特写","海报纸面"].contains(where:intro.contains),
              !["live performer","台上已经","台上已有","台上站着"].contains(where:intro.contains) else{return nil}
        for (k,span) in spans.enumerated() {
            let end=k+1<spans.count ? spans[k+1].range.location:source.length
            let beat=source.substring(with:NSRange(location:span.range.location,length:end-span.range.location)).lowercased()
            guard ["from the flat poster to the stage","from the poster to the stage","从海报转向舞台","从海报转到舞台"].contains(where:beat.contains) else{continue}
            guard k>0 else{return nil}
            let early=source.substring(to:span.range.location).lowercased()
            if ["walks onstage","on stage already","steps to center","上台","舞台中央站"].contains(where:early.contains) {return nil}
            let start=source.substring(with:span.range(at:1))
            let audience=early.contains("full house") || early.contains("座无虚席") ? " Keep the visible seats occupied by a seated audience.":""
            return "Before \(start)s keep the depicted performer flat and motionless in the printed poster. Keep the live performers out of frame.\(audience) Only at \(start)s refocus onto the real stage and reveal the live cast. The stage lineup belongs after this reveal."
        }
        return nil
    }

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
    若有 missingSpeechCues，逐句核对原文和入画状态。只给确实出镜说话的角色补齐动作时间段，同一人再次接话也要标记。不要把说完、换气、微笑或听者反应写成新一句。保留原对白和道具动作，遮挡或切到插入镜头后可让原说话人延续画外音。
    若有 shortSpeechCues，结合剧情适当提前该句开口，让动作与对白并行，在下一人接话前自然说完。保护原台词、说话人、动作因果与接镜，不能靠抢读或删词解决。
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
        let end=motionGuides?.cutEnd ?? endGuide.map{$0.index+1} ?? spec.end ?? baseEnd
        func clock(_ frames:Int)->String {String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),Double(frames)/24)}
        let t=clock(end)
        var path=[String]()
        if let motionGuides {
            let moments=motionGuides.indices.map{clock($0)+"s"}.joined(separator:", ")
            path.append("Follow the guided poses at "+moments+" in order, moving continuously between them. Preserve hand contact, prop ownership and momentum through each transition without freezing or cutting.")
        }
        if let mid=middleGuide {path.append("Pass through the guided pose and framing at \(clock(mid.index)) seconds without cutting.")}
        path.append("Complete the action by \(t) seconds and preserve the final gaze, hand contact and screen direction.")
        if end<baseEnd {path.append("Hold the achieved state for the remaining frames, with no new action.")}
        if spec.cleanPicture==true {
            let policy=visualGuide?.contains("Device display only (")==true ? "Device interfaces use only text-free symbols.":"Preserve explicitly scripted writing on physical objects and screens."
            path.append("Clean picture only. No subtitles, captions, dialogue text or graphic overlays. "+policy)
        }
        let turns=spec.dialogue ?? []
        var sound=turns.isEmpty ? "Natural location ambience and synchronized movement sounds only. No speech or music.":"Clear foreground Mandarin dialogue exactly as marked, with natural pauses, subtle location ambience and movement sounds. No other voices, narration or music."
        var context=visualGuide?.clean ?? ""
        if spec.separateBackgroundCues==true {
            body=H3Writing.setCues(body).replacingOccurrences(
                of:#"(?i)\b(?:the |an )?off-?screen reply rings out\b"#,
                with:"The actors register a cue from outside the frame",options:.regularExpression)
        }
        if spec.standardMandarin==true {
            context=H3Writing.visualDirections(context)
            if spec.normalizeVoiceDirections==true {
                body=H3Writing.neutralVoice(body)
                context=H3Writing.neutralVoice(context)
            }
            if !turns.isEmpty {
                sound="Standard Mainland Mandarin (Putonghua) only. Neutral accent, clear syllables and accurate tones. Speak each marked line exactly once in its time window. No dialect, ad-libs, narration, background voices, device speech or music. Elsewhere use nonverbal ambience and synchronized sound effects only."
            }
        }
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
        if h3Mode=="Ref2VA",spec.wardrobeOnlySlots != nil {body=spec.bindActionOwners(body)}
        if spec.sustainEmbrace==true,(h3Opening || anchorsStart),endGuide != nil {
            path.append("Once the pair embraces, keep their arms wrapped around each other and torsos touching continuously through the final frame. Allow facial expression and head movement within the embrace. Preserve this contact as the framing changes.")
        }
        if spec.ambienceOnly==true,turns.isEmpty,spec.postDubPhone != true {
            path.append("Throughout the shot, including the final hold, convey reactions through eyes and body motion. No lip articulation or spoken reaction.")
            sound="Continuous quiet location ambience. Only synchronized physical sounds of visible movement and contact. Let those sounds decay into room tone at the end. No dialogue, narration, crowd chatter, calls, whispers, device voices or music."
        }
        if spec.postDubPhone==true,turns.isEmpty {
            body=H3Writing.silentMessage(body)
            if context.contains("Device display only ("),context.contains("No screen lettering"),
               context.contains("white waveform and play triangle"),context.contains("Avatar only") {
                path.append("During the message, show one icon-only row inside the phone glass: a circular avatar alongside a play triangle and waveform. Keep the area directly below the avatar flat and blank throughout playback, even in close-up.")
            }
            sound="Quiet location ambience and the scripted nonverbal effects only. Keep phone voices and visible actors silent. The recorded message is added in post-production. No synthesized speech or music."
        }
        if context.contains("Screen bounds by interval.") {
            body=H3Writing.insetReactions(body)
        }
        if !turns.isEmpty {
            if spec.guardDialogueWindows==true,spec.standardMandarin==true,turns.count>1,
               let first=turns.first,let last=turns.last,
               turns.allSatisfy({$0.start>=0 && $0.start<$0.end && $0.end<=end &&
                                    !$0.marker.isEmpty && body.components(separatedBy:$0.marker).count==2}),
               zip(turns,turns.dropFirst()).allSatisfy({a,b in
                   guard a.end<=b.start,let m=body.range(of:a.marker),let n=body.range(of:b.marker) else{return false}
                   return m.upperBound<=n.lowerBound
               }) {
                if first.start>0 {
                    body="Opening until \(clock(first.start))s: silent acting, lips closed. Keep the opening action and location sounds. The first voice and mouth movement begin together at \(clock(first.start))s. "+body
                }
                for (a,b) in zip(turns,turns.dropFirst()) where a.end<b.start {
                    path.append("From \(clock(a.end))s until \(clock(b.start))s, hold the dialogue pause with relaxed closed lips.")
                }
                if last.end<end {path.append("After \(clock(last.end))s, return to relaxed closed lips and location ambience only.")}
                sound+=" Dialogue timing: "+turns.map{"S\($0.number) only at \(clock($0.start))–\(clock($0.end))s"}.joined(separator:", ")+". Keep all other intervals free of voices."
            }
            if spec.guardSpeechStart==true || spec.standardMandarin==true,turns.count==1,let turn=turns.first,
               turn.start>0,turn.start<turn.end,turn.end<=end,body.contains(turn.marker) {
                let before=clock(turn.start),after=clock(turn.end)
                body="Opening until \(before)s: keep all lips together and use location ambience only. Begin articulation and speech together at \(before)s. "+body
                if turn.end<end {path.append("After \(after)s, return to relaxed closed lips and location ambience only.")}
            }
            context=context.replacingOccurrences(of:"仅自然环境声，禁止合成对白、旁白、配乐、字幕和水印。",with:"仅指定说话人发声，禁止字幕和水印。")
            for turn in turns.reversed() {
                var direction=turn.direction(spec,reference:h3Mode=="Ref2VA")
                if spec.standardMandarin==true,let marker=body.range(of:turn.marker) {
                    let following=body[marker.upperBound...].split(separator:"\n",omittingEmptySubsequences:true)
                    if following.count>=2,following[0].contains("lowers it slightly"),
                       following[1].hasPrefix("["),following[1].contains("takes the same phone from"),
                       body[..<marker.lowerBound].contains("phone to her ear") {
                        direction+=" The phone is already off her ear as her lips part. Only she holds it throughout the line. The listener reaches for it after her last syllable."
                    }
                }
                if let location=body.range(of:turn.marker) {
                    body.insert(contentsOf:" "+direction+" ",at:location.upperBound)
                }else{path.insert(direction,at:0)}
            }
        }
        if h3Mode=="Ref2VA" {
            if spec.ensembleSlots != nil,let transition=H3Writing.printToStage(body) {
                body=transition+"\n"+body
            }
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
                    let subject="<Subject \(n)>"
                    let ensemble=kind=="角色" && spec.ensembleSlots?.contains(n)==true
                    let features=ensemble ? "the scripted group size, distinct faces and individual costumes of this ensemble":spec.retention(kind)
                    let name=spec.names.indices.contains(index) ? " ("+spec.names[index]+")":""
                    if let band=spec.wrist,band.item==n,kind=="道具",
                       spec.roles.indices.contains(band.owner-1),spec.roles[band.owner-1]=="角色" {
                        let wearer="<Subject \(band.owner)>"
                        definitions.append("\(subject)\(name) is a single accessory fitted to \(wearer)'s own \(band.side) wrist. \(pic) supplies only its shape and material. It appears attached to that wrist, never as a loose object.")
                        keep.append("\(subject) (worn by \(wearer) in [Shot 1]): fully_preserved - stays on the same wrist through rotation and sleeve occlusion.")
                        body=body.replacingOccurrences(of:pic,with:subject)
                        continue
                    }
                    definitions.append("\(subject)\(name) takes \(features) from \(pic).")
                    if let outfit=spec.costumeOwner?.first(where:{$0.value==n})?.key {
                        if let look=spec.fittedLook(outfit,owner:n) {
                            definitions.append("\(subject) is a single performer. Use \(pic) for face, hair and build. From <Picture \(outfit)> transfer ONLY the \(look) garments onto that same body. Exclude the fitting model completely, including in the background.")
                        }else if let garment=spec.verifiedGarment(outfit,owner:n) {
                            definitions.append("\(subject) wears \(garment) from <Picture \(outfit)> throughout the shot. Take only face, hair, age and build from \(pic). Ignore the costume model's face and build.")
                        }else{
                            definitions.append("\(subject) wears the clothing from <Picture \(outfit)> instead of the base portrait outfit. Both images describe one person.")
                        }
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
            let task=motionGuides != nil || anchorsStart || middleGuide != nil || endGuide != nil ? "keyframe completion + reference generation":"reference generation"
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
        if let round=qcRepair?.motionRound {
            guard (1...2).contains(round),motionGuides != nil,qcRepair?.originalChoice != nil else{
                throw Issue.shot("本轮精准修复缺少来源或引导帧，未发送任务。")
            }
        }
        if motionGuides != nil,let steps=qcRepair?.motionSteps ?? shotRoute?.steps {
            guard [8,20].contains(steps),steps==shotRoute?.steps,
                  PromptDelivery.fields(graph,"12")?["steps"] as? Int==steps else{
                throw Issue.shot("实际采样与精准引导方案不一致，未发送任务。")
            }
        }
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
        if let motionGuides {
            try checkMotionPlan()
            for (port,frame) in zip(motionGuides.ports,motionGuides.frames) {
                guard PromptDelivery.fields(graph,String(port+1))?["frame_idx"] as? Int==frame.index else{
                    throw Issue.shot("动作引导时间与原分镜不符，已暂停本镜")
                }
            }
        }else if (flowEdition ?? 0)>=3,refs {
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
              tail?["frame_idx"] as? Int == (motionGuides?.indices.last ?? endGuide?.index),
              (args?["first_frame"] != nil)==h3Opening,
              node?["class_type"] as? String == (refs ? "MiniMaxH3ReferenceToVideo":"MiniMaxH3ImageToVideo"),
              !refs || ((1...9).contains(h3Count) && h3Count==1+(remotePictures?.count ?? 0) && remoteImage != nil && (spec.roles.isEmpty || spec.roles.count==h3Count)) else {
            throw Issue("H3 模式、参考图数量、片长或尾帧位置已变化，请重新核对本镜。")
        }
    }
}

extension H3Writing {
    // Restrict substitutions to the structured default outfit fields of
    // the exact owner. Names, camera text and authored action cues are opaque.
    static func scopedRole(_ line:String,actor:String,look:String)->String {
        let head="角色 "+actor+" · "
        guard line.hasPrefix(head),line.contains("【常服】"),
              !line.contains("\n"),!line.contains("<"),!line.contains("@[") else{return line}
        let detail=String(line.dropFirst(head.count))
        let stripped=detail.replacingOccurrences(of:#"【(?:常服|外衣|内搭|下装|鞋履|色材)】[^【；;。\n]*[；;。]?"#,with:"",options:.regularExpression)
            .trimmingCharacters(in:CharacterSet(charactersIn:"，、,；;。 "))
        return head+stripped+"。"+actor+"的衣着与配色仅取本镜造型「"+look+"」，人物图用于脸型、眉眼和体型。"
    }
    func verifiedGarment(_ slot:Int,owner:Int)->String? {
        guard slot>0,owner>0,slot<=names.count,owner<=names.count,roles.count==names.count,
              costumeOwner?[slot]==owner,verifiedWardrobeSlots?.contains(slot)==true,
              roles[owner-1]=="角色",roles[slot-1]=="造型" else{return nil}
        let stem=names[owner-1]+"·",full=names[slot-1]
        guard full.hasPrefix(stem) else{return nil}
        let label=String(full.dropFirst(stem.count))
        guard label.range(of:#"\A[\p{Han}]{2,18}(短打|布褂|练功服|训练服|运动服|校服|制服|套装|长袍|长衫|衣衫|外套|马甲|轻甲|盔甲|裙装)\z"#,options:.regularExpression) != nil else{return nil}
        return label
    }
    mutating func bindCostumes(_ check:CaptureCheck) {
        costumeOwner=nil
        verifiedWardrobeSlots=nil
        wardrobeOnlySlots=nil
        scopedRoles=nil
        ensembleSlots=nil
        wrist=nil
        let offset=roles.first=="prior" ? 1:0
        guard Array(roles.dropFirst(offset))==check.refs.map(\.kind),
              Array(names.dropFirst(offset))==check.refs.map(\.name) else{return}
        // Do not opt new captures into the 213 ensemble/reveal experiment.
        // The decoder and renderer above are retained to replay its receipts.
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

// A reference of an item being worn describes its shape, not another
// free-standing copy. Require independent agreement from staging and exit.
extension H3Writing {
    struct Wrist:Codable,Equatable {
        let item:Int,owner:Int,right:Bool
        var side:String {right ? "right":"left"}
    }

    func fixedWrist(_ r:Reel,_ refs:[ArtItem])->Wrist? {
        let offset=roles.first=="prior" ? 1:0
        guard Array(roles.dropFirst(offset))==refs.map(\.kind),
              Array(names.dropFirst(offset))==refs.map(\.name),
              r.firstFrame==nil,r.photo==nil,r.guideID==nil,!r.hasTransfer else{return nil}
        let wrists=refs.indices.filter{i in
            refs[i].kind=="道具" && ["护腕","手表","手环","手镯","腕带"].contains(where:refs[i].name.hasSuffix)
        }
        guard wrists.count==1,let i=wrists.first,(refs[i].objectCount ?? 1)==1,
              r.assetDetails?[refs[i].id]==nil else{return nil}
        let item=refs[i].name
        let action=r.framePrompt.lowercased(),exit=r.handoff+"。"+(r.continuity?.pose ?? "")
        let script=action+"。"+exit
        let movable=["摘下","解下","解开","脱下","换手","取下","取走","转交","扣到","戴上","滑落","另一只","双腕","一对","两只","两条","两件","两枚","remove","unfasten","unbuckle","takes off","take off","detach","both wrists","pair of","another ","second wrist","two wrist"]
        guard !movable.contains(where:script.contains),refs[i].conflictingQuantity(action,expected:1)==nil,
              !["一对","成对","左右各","两只","两件","一双"].contains(where:(item+refs[i].detail).contains) else{return nil}
        let marker="@["+item.lowercased()+"]"
        guard action.components(separatedBy:marker).count==2,let point=action.range(of:marker) else{return nil}
        let before=String(action[..<point.lowerBound].suffix(240))
        let after=String(action[point.upperBound...].prefix(45))
        let cast=refs.indices.filter{refs[$0].kind=="角色" && !refs[$0].name.clean.isEmpty}
        let actorTags=cast.compactMap {j -> (Int,String.Index)? in
            guard let pos=before.range(of:"@["+refs[j].name.lowercased()+"]",options:.backwards) else{return nil}
            return (j,pos.lowerBound)
        }
        guard let (j,start)=actorTags.max(by:{$0.1<$1.1}),!refs[j].groupRole,
              r.assetDetails?[refs[j].id]==nil,cast.filter({refs[$0].name==refs[j].name}).count==1 else{return nil}
        let lead=String(before[start...])
        guard !lead.contains("%]"),!lead.contains("；"),!lead.contains(";") else{return nil}
        let actor=NSRegularExpression.escapedPattern(for:refs[j].name)
        let prop=NSRegularExpression.escapedPattern(for:item)
        for right in [true,false] {
            let side=right ? "右":"左",other=right ? "左":"右",en=right ? "right":"left"
            guard !script.contains(other+"腕"),!script.contains(other+"手腕"),
                  !action.contains(right ? "left wrist":"right wrist") else{continue}
            let onWrist=after.range(of:"^\\s*(?:buckled |fastened |secured )?on (?:her |his |their |the )?"+en+" wrist\\b",options:.regularExpression) != nil
            let worn=lead.range(of:side+"手?腕(?:上)?(?:戴着|佩戴|戴|扣着|系着|绑着)$",options:.regularExpression) != nil
            let named=actor+"(?:的)?"+side+"手?腕"
            let atExit=prop+"(?:仍)?(?:在|戴在|扣在|系在)"+named+"|"+actor+"[^，。；：、]{0,16}、?"+side+"手?腕(?:上)?(?:戴着|佩戴|戴|扣着|系着|绑着)"+prop
            if (onWrist || worn) && exit.range(of:atExit,options:.regularExpression) != nil {
                return Wrist(item:i+offset+1,owner:j+offset+1,right:right)
            }
        }
        return nil
    }
}

struct H3Line:Codable,Equatable {
    let actor:String
    let number:Int
    let text:String
    let start:Int
    let end:Int
    let marker:String
    var mood:String?
    var block:String {"<d>[Chinese] "+text+"</d>"}
    func direction(_ spec:H3Writing,reference:Bool)->String {
        var speaker=actor
        if reference,let i=spec.names.indices.first(where:{spec.names[$0]==actor && spec.roles.indices.contains($0) && spec.roles[$0]=="角色"}) {
            speaker="<Subject \(i+1)>"
        }
        let when=String(format:"%.2f–%.2fs",locale:Locale(identifier:"en_US_POSIX"),Double(start)/24,Double(end)/24)
        let tone=Delivery(rawValue:mood ?? "")?.direction ?? ""
        let acting=tone.isEmpty ? "":" "+tone
        let language=spec.standardMandarin==true ? "standard Mainland Mandarin":"Mandarin"
        return "At \(when), \(speaker) (S\(number)), on camera with a clear natural \(language) voice, says\(acting) \(block) Match lip movements to these words and pauses. Other actors listen silently."
    }
}

extension Drama {
    func h3Lines(_ r:Reel)->[H3Line] {
        guard alignSpeech==true,!r.caption.clean.isEmpty,let plan=try? partsForSpeech(r),
              let cues=try? ShotCues.intervals(SpeechTiming.performance(r),end:r.end) else{return []}
        let people=identity(r),turns=SpeechTiming.turns(r,people,plan.map(\.who))
        // H3 S identifiers are local to this prompt, independent of picture
        // slots and of the voice profile used for the final series mix.
        var voices=[String:Int]()
        return plan.indices.compactMap{i in
            let words=plan[i].text
            guard let t=turns[i],let actor=people.first(where:{$0.id==plan[i].who}),
                  !words.contains("<"),!words.contains(">"),!words.contains("["),
                  words.range(of:#"[\p{Han}]"#,options:.regularExpression) != nil,
                  let cue=cues.first(where:{$0.span.contains(t.lowerBound+r.start)}) else{return nil}
            let id=voices[actor.voiceIdentity] ?? (voices.count+1)
            voices[actor.voiceIdentity]=id
            let mood=r.delivery(i)
            return H3Line(actor:actor.name,number:id,text:words,start:t.lowerBound+r.start,end:t.upperBound+r.start,marker:"["+cue.clock+"]",mood:mood == .normal ? nil:mood.rawValue)
        }
    }
}
