import Foundation

// The writer is responsible for arbitrary narrative. Only repair unambiguous
// mechanics locally. Keep the edit out of the script, captions and take IDs.
struct ActionRehearsal {
    static let direction="""
    拍前在心里逐拍预演，不输出推理。核对上镜实拍收势→本镜起势→准备→施力/接触→卸力/松手→收势。逐人追踪自身左右手、重心、脚步、视线、手中物和支点。一只手同一时刻只承担相容的动作；先腾手再抓取，交接时接稳再松，兵器先离开身体路径再转身或靠近。开门、跨槛、下跪要有先后。接镜不得凭空持物，交代来源、去向和落点。群体道具按总数逐人分配。保持同一人造型和显著标记，近景画外物件只写接续状态。首帧只写动作开始前的状态，接触与结果分时写；不要在同一瞬间画起止两种姿势。时间不够优先删冗余运镜，不能删剧情动作、减少次数或改对白。没有证据不新增道具或替角色换手。
    """
    var shot:Reel
    var notes=[String]()
    var summary:String {notes.joined(separator:"；")}

    mutating func nameSpeaker(_ exchange:DialogueExchange) {
        // Limit substitutions to the first word of the asking cue. Never
        // relabel another actor, or touch the quoted dialogue.
        let turn=exchange.question
        guard turn.cue.text.range(of:#"(?i)^(?:she|he)\s+(?:turns|looks|leans|bends)\b"#,options:.regularExpression) != nil,
              shot.movementText.components(separatedBy:turn.cue.text).count==2,
              !turn.speaker.contains("]"),!turn.speaker.contains("[") else{return}
        let rest=turn.cue.text.drop(while:{!$0.isWhitespace})
        let line="@["+turn.speaker+"]"+rest
        let visual=shot.framePrompt.replacingOccurrences(of:turn.cue.text,with:line)
        guard ShotSimplify.tags(visual)==ShotSimplify.tags(shot.framePrompt),
              let a=try? ShotCues.intervals(shot.framePrompt,end:shot.end),
              let b=try? ShotCues.intervals(visual,end:shot.end),a.map(\.span)==b.map(\.span) else{return}
        shot.prompt=visual+String(shot.prompt.dropFirst(shot.framePrompt.count))
        notes.append(turn.speaker+"先转向"+exchange.answer.speaker+"发问，再由对方回答")
    }

    init(_ source:Reel,previous:Reel?=nil,assets:[ArtItem]=[]) {
        shot=source
        guard source.start==0,source.firstFrame==nil,source.lastFrame==nil,source.middleGuide==nil,
              source.photo==nil,source.guideID==nil,source.manualOK==nil,source.repairStart==nil,
              source.qcRepair?.patch==nil,source.qcRepair?.splitAt==nil,source.qcRepair?.anchorEntry != true,
              source.qcRepair?.rejectedStage==nil,!source.accepted,
              !ScreenReplay.requested(source.framePrompt),
              let before=try? ShotCues.intervals(source.framePrompt,end:source.end),
              let first=before.first,first.span.lowerBound==0,!source.openingText.contains("[0%]") else{return}
        var setup=source.openingText,beats=source.movementText
        func has(_ s:String,_ p:String)->Bool {s.range(of:p,options:[.regularExpression,.caseInsensitive]) != nil}
        func change(_ s:inout String,_ p:String,_ replacement:String) {
            s=s.replacingOccurrences(of:p,with:replacement,options:[.regularExpression,.caseInsensitive])
        }
        // Match by the actor and the same named object, never just a prop
        // keyword elsewhere in a scene. The previous approved shot must exist.
        if let prior=previous,first.span.count>=60,
           let match=ShotCues.matches(#"(?i)In her right fist (one short [^.\n@]{0,35}@\[[^\]]*(?:棍|棒)\]) hovers above the [^.\n]{0,26}shaft\."#,setup).first,
           let range=Range(match.range,in:setup),let prop=Range(match.range(at:1),in:setup),
           let actorHit=ShotCues.matches(#"@\[(.*?)\]"#,String(setup[..<range.lowerBound])).last,
           let actorRange=Range(actorHit.range(at:1),in:setup),
           case let actor=String(setup[actorRange]),
           let actorStart=prior.movementText.range(of:"@["+actor+"]"),
           has(String(prior.movementText[actorStart.upperBound...].prefix(166)),#"\bright hand empty\b"#),
           ShotSimplify.tags(String(setup[prop])).isDisjoint(with:ShotSimplify.tags(prior.framePrompt)),
           first.text.contains("@["+actor+"]"),has(first.text,#"taps? .{0,30}shaft .*with the stick in her right hand"#),
           setup.contains("belt"),has(setup,#"铃|\bbell\b"#),has(first.text,"lowers her left palm and taps"),has(setup,#"empty left palm"#) {
            let old=String(setup[prop])
            // The free hand requires a reachable stick, not a new left/right
            // relationship to the bell or a change to the partner's crouch.
            setup.replaceSubrange(range,with:"Her right hand is open beside her hip. \(old) is tucked into her belt within reach.")
            change(&setup,#"empty left palm extends forward"#,"empty left palm stays raised near the spear point")
            change(&beats,#"lowers her left palm and taps"#,"draws the stick with her right hand, lowers her left palm, then taps")
            if beats != source.movementText {
                shot.link?.entry=actor+"左掌举在枪尖前，右手空着靠近腰间短棍，取棍后再敲枪杆"
                notes.append("空手接镜，先取棍再敲击")
            }else{setup=source.openingText}
        }
        if first.span.count>=42,has(setup,#"red tassel"#),
           has(first.text,#"lifts .{0,60}from low across .{0,20} to upright .{0,30}then bows"#),
           !has(setup,#"tight|close[- ]up|cropped|bottom margin"#) {
            setup+=" The whole head of the spear and the hanging tassel have a clear bottom margin."
            change(&beats,#"to upright beside her, then bows"#,"to upright on her outer side clear of her partner, steadies the butt on the ground, then bows")
            notes.append("给枪头和垂缨留边，立稳后再行礼")
        }
        if first.span.count>=36,MotionGoal.opensDoors(first.text),!has(first.text,#"swaps?|switch|exchanges?|换手"#) {
            for (bound,free) in [("left","right"),("right","left")] {
                let conflict="grips one door leaf in each hand and pulls both doors open"
                if has(first.text,#"keeps @\[[^\]]*盾\] (?:tight )?on (?:her|his) "#+bound+" (?:fore)?arm, "+conflict),
                   !has(setup,free+#" hand (?:holds|grips)"#) {
                    change(&beats,conflict,"steps clear, turns to the doorway and pulls both doors open one leaf at a time with the free "+free+" hand, then stands to the side")
                    notes.append("持盾臂不换手，侧身让开，用空手依次拉门")
                }
            }
            if has(setup,#"holds a single @\[[^\]]*棍\] upright with its foot on the [^\.]{0,30}by her left shoe"#),
               has(first.text,#"pushes the doors apart"#),!has(first.text,#"both hands|right hand|left hand"#) {
                change(&setup,#"(holds a single @\[[^\]]*棍\] upright) with its foot"#,"$1 in her left hand with its foot")
                change(&beats,"pushes the doors apart","pushes the doors apart one at a time with her free right hand")
                change(&beats,"and kneels on one knee","plants her forward foot, then kneels on one knee")
                notes.append("左手支棍，右手开门，跨槛后先站稳")
            }
        }
        if has(setup,#"medium close two-shot"#),MotionGoal.lowOffscreenGrip(setup) != nil,
           has(beats,#"wipes .{0,48}right hand.{0,25}left hand still holding"#),
           !has(setup,#"chest line|upper chest|visible|upright|raised"#) {
            setup+=" Cut at the upper chest. The whole shaft stays horizontal below the frame. Both shoulders relaxed."
            change(&beats,"and wipes her eyes","raises her free right elbow and wipes her eyes")
            notes.append("胸上构图，左手低持留在画外，右手抬起擦泪")
        }
        // The receiver cannot both retain a two-handed grip and embrace.
        // Move the one existing drop, never create another or change its owner.
        if has(first.text,#"closes both .{0,16}hands around .{0,20}shaft"#),
           let give=before.first(where:{has($0.text,"lets go of the spear with both hands and lunges")}),
           let hug=before.first(where:{has($0.text,"wraps both arms around")}),
           give.span.count>=42,give.span.upperBound==hug.span.lowerBound,
           has(hug.text,#"The released spear drops onto the [^\.]{1,80} and settles flat"#),
           !has(give.text,#"catches|regrips|puts down|drops"#) {
            change(&beats,"lets go of the spear with both hands and lunges","lets go of the spear with both hands. The receiver guides it outside their path and opens both hands. The spear lands flat on the bricks. The first woman then lunges")
            change(&beats,#"The released spear drops onto the ([^\.]{1,80}) and settles flat"#,"The same spear rests flat on the $1")
            notes.append("接稳、依次松手、枪落在侧面，再靠近拥抱")
        }
        if let group=GroupAllocation(source.framePrompt,assets:assets),
           !beats.contains("total in the formation") {
            let tag="@["+group.kit+"]"
            beats=beats.replacingOccurrences(of:group.phrase,with:group.phrase+" (\(group.count) total in the formation, one per person)")
            if beats.contains(tag) && beats.contains("total in the formation") {notes.append("队列共\(group.count)件，每人一件")}
        }
        guard !notes.isEmpty else{return}
        let visual=setup+"\n"+beats
        guard let after=try? ShotCues.intervals(visual,end:source.end),before.map(\.span)==after.map(\.span),
              ShotSimplify.tags(visual)==ShotSimplify.tags(source.framePrompt) else{
            shot=source;notes=[];return
        }
        shot.prompt=visual+String(source.prompt.dropFirst(source.framePrompt.count))
    }
}

extension Drama {
    func rehearsed(_ e:Int,_ i:Int)->ActionRehearsal? {
        let r=parts[e].shots[i]
        guard smartDispatch,!r.accepted,r.included,r.many != false else{return nil}
        var prior:Reel?
        if ["match","continue"].contains(r.link?.transition ?? ""),
           let (n,j)=previousIndex(e,i),n==e,acceptedShot(n,j),sameSet(e,j,i) {prior=parts[n].shots[j]}
        var plan=ActionRehearsal(r,previous:prior,assets:visualAssets(r))
        if !r.caption.clean.isEmpty,let exchange=DialogueExchange(r,lines:h3Lines(r)) {
            plan.nameSpeaker(exchange)
        }
        return plan.notes.isEmpty ? nil:plan
    }
}

// A timed, visible exchange. Speaker windows come from the same voice
// schedule sent to H3. Text matching alone must never infer the speaker.
struct DialogueExchange {
    struct Turn {
        let speaker:String
        let cue:ShotCues.Interval
        let window:Range<Int>
        var point:MotionPoint {
            MotionPoint(index:window.lowerBound+window.count/2,span:window,rank:7,required:true)
        }
    }
    let question,answer:Turn
    var turns:[Turn] {[question,answer]}

    init?(_ shot:Reel,lines:[H3Line]) {
        guard shot.start==0,lines.count>=2,
              let cues=try? ShotCues.intervals(shot.captureOnly.framePrompt,end:shot.end),
              !ScreenReplay.requested(shot.framePrompt) else{return nil}
        let onScreen=ShotSimplify.tags(shot.openingText)
        func turn(_ line:H3Line)->Turn? {
            guard !line.actor.isEmpty,onScreen.contains(line.actor),line.end-line.start>=18,
                  let cue=cues.first(where:{$0.span.contains(line.start)}),
                  line.end<=cue.span.upperBound,
                  !lines.contains(where:{$0.actor != line.actor && $0.start<line.end && line.start<$0.end}),
                  cue.text.range(of:#"画外|旁白|内心|背对镜头|(?i)\b(?:off[- ]?(?:screen|camera)|voice[- ]?over|silently|never|without speaking)\b"#,options:.regularExpression)==nil
            else{return nil}
            let inset=(line.end-line.start)/4
            return Turn(speaker:line.actor,cue:cue,window:(line.start+inset)..<(line.end-inset))
        }
        var pairs=[(Turn,Turn)]()
        for (a,b) in zip(lines,lines.dropFirst()) {
            guard a.actor != b.actor,a.end<=b.start,b.start-a.end<=24,
                  let first=turn(a),let second=turn(b),
                  first.cue.span.upperBound==second.cue.span.lowerBound,
                  first.cue.text.contains("@["+b.actor+"]"),
                  first.cue.text.range(of:#"转向|望向|看向|俯身|侧身|(?i)\b(?:turns? (?:to|towards?)|looks? (?:at|towards?)|leans? (?:to|towards?)|bends? down)\b"#,options:.regularExpression) != nil,
                  first.cue.text.range(of:#"询问|问道|问|(?i)\basks?\b"#,options:.regularExpression) != nil,
                  second.cue.text.contains("@["+b.actor+"]"),
                  second.cue.text.range(of:#"答|回应|(?i)\b(?:answers?|repl(?:y|ies)|responds?)\b"#,options:.regularExpression) != nil
            else{continue}
            pairs.append((first,second))
        }
        guard pairs.count==1,let pair=pairs.first else{return nil}
        (question,answer)=pair
    }

    func note(at frame:Int)->String {
        guard let active=turns.first(where:{$0.window.contains(frame)}) else{return ""}
        let other=active.speaker==question.speaker ? answer.speaker:question.speaker
        return "对话停格。"+active.speaker+"在说话，面向"+other+"，嘴部自然可辨；"+other+"是听者，保持闭唇。只拍当前轮次，不提前执行下一段手势或转身。"
    }
    func anchors(_ original:[MotionPoint])->[MotionPoint] {
        guard (3...5).contains(original.count),let start=original.first,let end=original.last,
              start.index==0,end.index>answer.point.index+6,
              original.dropFirst().dropLast().allSatisfy({$0.phase == .movement && $0.rank<8}) else{return original}
        // No contact, escape or handover evidence may be sacrificed for speech.
        let rest=original.dropFirst().dropLast().filter{p in !turns.contains{$0.cue.span.contains(p.index)}}
        guard rest.filter({$0.required && $0.rank>=3}).count<=1 else{return original}
        var result=[start,question.point,answer.point,end]
        if let extra=rest.filter({$0.rank>=3}).max(by:{($0.required ? 100:0)+$0.rank < ($1.required ? 100:0)+$1.rank}) {
            guard result.allSatisfy({abs(extra.index-$0.index)>=12}) else{return original}
            result.append(extra)
        }
        result.sort{$0.index<$1.index}
        return MotionPoint.adjusted(result,by:result.map(\.index)) ?? original
    }
}

// Carry a completed hand-to-portrait switch through subsequent dialogue.
// A later screen instruction takes precedence, including in the current cue.
struct DisplayPortrait {
    let device:String,actor:String
    var rule:String {
        device+"画面已经切换。显示区内持续显示"+actor+"本人的脸部特写，保留同一发型与五官。头像仅在屏幕内框中，现场人物和机身位置按当前动作。核对内框内容，不能回到之前的手部画面。"
    }
    func setup(_ original:String)->String {
        original.replacingOccurrences(of:#"(?i)(?:still )?(?:showing|shows?|displays?) (?:the |a )?(?:frozen |cropped ){1,2}hand\b|(?:还|仍)?(?:显示|定格在|停在)(?:着)?(?:原来|裁切|裁剪|定格|后|的|一只)*手(?:部特写|部画面|的特写)?"#,with:"显示"+actor+"的脸部特写",options:.regularExpression)
    }
    init?(_ instant:GuideInstant,assets:[ArtItem]) {
        guard instant.index>0,!ScreenReplay.requested(instant.before) else{return nil}
        let screens=assets.filter{$0.kind=="道具" && ScreenReplay.device($0.name) && instant.before.contains("@["+$0.name+"]")}
        guard screens.count==1,let screen=screens.first else{return nil}
        let change=#"(?i)(?:screen|monitor|display|屏幕|屏内|监视器|显示器)(?:\])?\s*(?:image\s+)?(?:switch(?:es)?|cuts?|changes?|returns?|shows?|displays?|goes|turns?|从|由|切换|切回|切到|转为|变成|显示|换成|黑屏)|(?:playback (?:resumes?|restarts?)|回放继续|恢复播放|切回|黑屏)"#
        let cues=instant.cues.prefix{$0.span.lowerBound<=instant.index}
        guard let cue=cues.last(where:{$0.text.range(of:change,options:.regularExpression) != nil}),
              cue.span.upperBound<=instant.index,
              let span=cue.text.range(of:#"(?i)(?:screen|monitor|display|屏幕|屏内|监视器|显示器)(?:\])?\s*(?:image\s+)?(?:switch(?:es)? from|changes? from|从|由)[^.;。；\n@]{0,36}(?:hand\b|手部|手的特写|手掌)[^.;。；\n@]{0,16}(?:to |切换到|切到|换成|变成|切换为|转为)\s*"#,options:.regularExpression) else{return nil}
        let rest=String(cue.text[span.upperBound...])
        guard rest.range(of:change,options:.regularExpression)==nil,
              cue.text[..<span.lowerBound].range(of:#"(?i)(?:禁止|不要|不会|没有|never|without|not)\s*(?:the )?$"#,options:.regularExpression)==nil,
              let role=assets.first(where:{$0.kind=="角色" && !$0.groupRole && rest.hasPrefix("@["+$0.name+"]")}) else{return nil}
        let description=String(rest.dropFirst(role.name.count+3))
        guard description.range(of:#"(?i)^[^.;，,。；\n@]{0,30}(?:\bface\b|脸|面部|正面头像)"#,options:.regularExpression) != nil else{return nil}
        device=screen.name;actor=role.name
    }
}

// A depicted prop can be part of the playback, not part of the set.
// Keep the H3 binding; never feed a standalone object plate to Qwen when
// the only occurrence of this prop is inside an explicitly named display.
struct DisplayInsert {
    let display:String
    let items:[ArtItem]
    var video:String {
        let names=items.map(\.name).joined(separator:"、")
        return names+"只属于"+display+"显示区内的回放影像。所有像素裁在屏幕内框内，现场桌面、人物手中和屏外空间均不摆放实物。"
    }
    // A frozen insert remains visible after dialogue starts. Only carry a
    // completed, explicitly described crop, never a future or replaced image.
    func frozenGrip(_ instant:GuideInstant)->String {
        guard instant.index>0,items.count==1,let prop=items.first else{return ""}
        let events=instant.cues.prefix{$0.span.lowerBound<=instant.index}
        guard let event=events.last(where:{$0.text.contains("@["+prop.name+"]")}),
              event.span.upperBound<=instant.index,event.text.contains("@["+display+"]"),
              event.text.range(of:#"(?i)playback frozen|frozen playback|定格|暂停回放"#,options:.regularExpression) != nil,
              event.text.range(of:#"(?i)crop box|shrinks to|裁切|裁剪"#,options:.regularExpression) != nil else{return ""}
        let marker="@["+prop.name+"]"
        guard let hit=event.text.range(of:marker) else{return ""}
        let clause=String(event.text[..<hit.lowerBound])
        guard clause.range(of:#"(?i)(?:\bhand (?:gripping|holding)|[手掌](?:正|牢牢)?(?:紧握|握住|握着|抓住))\s*$"#,options:.regularExpression) != nil,
              !events.contains(where:{cue in
                  cue.span.lowerBound>=event.span.upperBound && cue.text.range(of:#"(?i)切[换至到]|黑屏|熄灭|关掉|继续播放|恢复播放|画面改变|移出画面|切走|(?:screen|monitor) (?:changes|turns|shows|goes|displays)|(?:resumes?|starts?|restarts?) (?:playback|playing)|playback resumes?|cuts? to|fades? (?:out|to)|leaves? the frame"#,options:.regularExpression) != nil
              }) else{return ""}
        return display+"内框的回放已定格在裁切后的特写。显示区内只见一只手握着"+prop.name+"的局部，手指包住握点。保留屏幕边框与控制区。屏外不添加手或实物。"
    }
    func instruction(_ instant:GuideInstant)->String {
        let present=items.filter{(instant.index==0 ? instant.intro:instant.before).contains("@["+$0.name+"]")}
        if present.isEmpty {
            return "屏幕只显示此时的画面。桌面仅按现场布置，片中物件与回放中的手只能出现在显示区内，不能出现在台面或人物身上。"
        }
        let grip=frozenGrip(instant)
        let corners = !grip.isEmpty && instant.intro.lowercased().contains("crop handles") ? "显示区内沿保留开场的小裁切角标。":""
        return video+grip+corners
    }
    init?(_ r:Reel,_ assets:[ArtItem]) {
        let text=r.captureOnly.framePrompt
        guard !ScreenReplay.requested(text) else{return nil}
        let displays=assets.filter{$0.kind=="道具" && ScreenReplay.device($0.name) && text.contains("@["+$0.name+"]")}
        guard displays.count==1,let device=displays.first else{return nil}
        let clauses=text.components(separatedBy:CharacterSet(charactersIn:"。.!?！？\n"))
        let scope=#"(?i)(?:screen (?:shows?|displays?)|(?:screen|monitor) (?:image|playback)|(?:crop box|crop handles)|frozen playback|playback frozen|image shrinks to|屏幕(?:内|上|里|显示)|屏内|画面裁[切剪]|回放画面)"#
        let tagged="@["+device.name+"]"
        let props=assets.filter{$0.kind=="道具" && $0.id != device.id && $0.name.count>=2}
        let found=props.filter{prop in
            let label="@["+prop.name+"]"
            guard (r.assetDetails?[prop.id] ?? "").isEmpty,text.contains(label),
                  !text.replacingOccurrences(of:label,with:"").contains(prop.name) else{return false}
            return clauses.indices.filter{clauses[$0].contains(label)}.allSatisfy{i in
                let phrase=clauses[i]
                let related=phrase.contains(tagged) || (i>0 && clauses[i-1].contains(tagged) && clauses[i-1].range(of:scope,options:.regularExpression) != nil)
                return related && phrase.range(of:scope,options:.regularExpression) != nil &&
                    phrase.range(of:#"(?i)屏外|桌上|桌面|旁边|映出实物|实物|放下|拿起|\b(?:outside|beside|next to|table|desk|picks? up|puts? down|physical)\b"#,options:.regularExpression)==nil
            }
        }
        guard !found.isEmpty else{return nil}
        display=device.name;items=found
    }
}
