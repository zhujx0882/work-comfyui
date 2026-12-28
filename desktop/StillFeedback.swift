import Foundation

/// Only the current failed picture can contribute terms. Never use the video
/// critique, the history of other attempts or the repair model's free text.
struct StillFeedback: Codable, Equatable {
    let reason: String
    let terms: [String]
    var line: String { terms.joined(separator: "、") }

    static let guidance = """
    可选字段 focus 只摘录本次质检中最需排除的一个可见错误原文（至多40字）。不要摘录缺少的物品、正确内容、目标状态或猜测。没有则留空。修改指令正面补全缺失项，保留已正确的数量、持有人、左右手和接触位置。未要求换手时不得自行改变握法。
    """
    static let motionTerms = "镜像错手、道具复制、重复人物、持握悬空、动作重影、穿模、服装串色、分屏拼贴、多格分镜、字幕、水印"
    static func verifiedFocus(_ input:Any?,in reason:String)->String? {
        guard let value=input as? String,(2...40).contains(value.count),reason.contains(value) else{return nil}
        return value
    }

    // A release separates the hand from the shaft. The far end can still
    // touch a different object. Require an explicit pair in this beat and
    // a visible gap involving that same pair in the current inspection.
    static let tasselGap="红缨与门钉之间留有空隙"
    static let tasselPlacement="先对准门钉再摆放整杆长枪。红缨末端的几根细丝贴着凸起的金属门钉表面，露出门钉的金属边缘。保持双手张开，手指与枪杆间留出空隙。"
    static func missedReleaseContact(_ reason:String, moment:String)->Bool {
        guard releasing(moment) else{return false}
        func matches(_ text:String,_ pattern:String)->Bool {
            text.range(of:pattern,options:[.regularExpression,.caseInsensitive]) != nil
        }
        let tassel="(?:红缨|枪缨|缨穗)"
        let touch="(?:末端|流苏|穗)?(?:轻轻|轻|正)?(?:擦过|擦到|擦着|擦碰|擦|扫过|触碰|碰到|拂过)"
        let stud="(?:右侧|左侧)?(?:城门|木门|铜门)?的?门钉"
        let english=#"\btassel\s+(?:grazes?|grazing|brushes|brushing|touches|touching)\s+(?:the\s+)?(?:door|gate)[ -]studs?\b"#
        guard matches(moment,tassel+touch+stud+"|"+english),
              !matches(moment,#"(?:避免|禁止|不让|不要|未见|没有|未能|不可|不画).{0,8}(?:红缨|枪缨|缨穗)|\b(?:not|never|avoid|without|no)\b.{0,24}\btassel\b"#) else{return false}
        let miss=tassel+"[^，,]{0,8}(?:远离|未触及|未擦到|未擦过|没碰到|未接触)"+stud
        let gap=tassel+"[^，,]{0,18}[，,]?(?:与|和|距)"+stud+"(?:之间)?(?:明显|仍|完全|可见|有|留有|存在)?(?:分离|隔开|间隙|空隙|太远|较远)"
        return reason.components(separatedBy:CharacterSet(charactersIn:"。；;\n！!?？")).contains { sentence in
            !matches(sentence,"疑似|可能|是否|似乎|未见|不确定|未发现|并未|没有|无法确认|不再|不应|避免|禁止|不得|不要|应当|未分离|已接触|已擦|并不") &&
            matches(sentence,miss+"|"+gap)
        }
    }

    // A quoted focus can only rank existing evidence, never add a new
    // defect or remove a negation from a clause.
    init?(reason: String, target: String, base: String, issues: [String] = [],
          focus: String? = nil, asset: ArtItem? = nil, moment: String? = nil) {
        let report = String(reason.clean.prefix(1200))
        guard !report.isEmpty else { return nil }
        func matches(_ text: String, _ pattern: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        var result = [String]()
        func add(_ term: String) {
            guard result.count < 3, !result.contains(term), !base.contains(term),
                  !target.contains(term) else { return }
            result.append(term)
        }
        let parts = report.components(separatedBy: CharacterSet(charactersIn: "，,。；;\n！!?？"))
            .map { $0.clean }.filter { !$0.isEmpty }
        let evidence = parts.filter { part in
            !matches(part, #"未见|未发现|未出现|未观察|没有|并无|不存在|无明显|并未|(?:无|未|不再)(?:多余|额外|重复|重影|穿模|乱码|错手|错位|穿盾|穿透|截断|裁切|出画|分屏|多出|涂抹|伪文字|双轮廓|多脸)|已消除|已修复|可能|疑似|似乎|无法(?:确认|判断|辨认)|不确定|难以判断|^(?:应当|应为|需|请|避免|禁止|不要|要求|设定|目标|保留|保持|建议)|(?:基本|均|完全|都)(?:正确|符合|一致)"#)
        }
        let priority = Self.verifiedFocus(focus,in:report)
        let ordered = priority.map { quote in
            evidence.filter { $0.contains(quote) } + evidence.filter { !$0.contains(quote) }
        } ?? evidence
        let observed = evidence.joined(separator: "；")
        let duplicate = #"多余|多出|额外|分身|重复|多于|数量超|超出|又出现|多画|复制出"#
        let release = Self.releasing(moment ?? target)
        if asset==nil, release, Self.missedReleaseContact(report,moment:moment ?? target) {add(Self.tasselGap)}
        if let asset {
            if let count=asset.objectCount, count>0,
               matches(observed, #"重复绘制|多余实物|多出[一二两三四五六七八九十0-9]+[件支把杆根只面枚张块条本]|数量超出|明显多于|超出设定数量"#) {
                add("独立实物超过设定的\(count)件")
            }
            if asset.kind == "场景", !asset.usesCustomDrawing, matches(observed, #"出现(?:了)?(?:真人|人物|路人)|多余人物|人物入镜"#) {
                add("空场景中出现实体人物")
            }
            if asset.displayType != nil, matches(observed, #"界面溢出|画面溢出|超出屏幕|屏幕外|越出边框"#) {
                add("界面越过屏幕边框")
            }
        }
        for part in ordered where result.count < 3 {
            // Don't invert a missing item into an exclusion. Corrections and
            // their desired replacements belong to the positive prompt.
            if matches(part, #"缺少|缺失|缺件|遗漏|少了|少画|未画|未呈现|未显示|未表现|看不到|未按|应当|要求为"#) { continue }
            if matches(part, duplicate), matches(part, #"分身|人物|人像|角色|女子|男子|少女|一名|一人|持盾者|人数|武师|站着|人影"#) {
                if matches(part, #"持盾者|持盾人物"#) { add("额外的持盾者") }
                else if part.contains("发带") { add("多出的发带人物分身") }
                else { add("同一角色在画面中出现多次") }
            }
            if matches(part, #"画面(?:中)?(?:出现|共有|共|有)|可见"#),
               matches(part, #"(?:出现|共有|共|有|可见)(?:了)?[三3](?:人|名人物|个人)"#),
               matches(observed, duplicate+"|人数错误|而非仅"), !matches(target, #"三人|三名|3人|3名|three people"#) {
                add("多出的第三人")
            }
            if (asset?.objectCount ?? 1)==1, matches(part, #"[两2][根面枚杆支]|第二|多余|多出|额外|重复|另一|复制|[2-9]杆|各持一"#),
               matches(observed, duplicate+"|重叠错位|数量错误|仅一|仅有一|唯一|而非一") {
                if matches(part, #"杆枪|长枪|红缨枪"#), !matches(target, #"双枪|各持|每人|[2-9两二三四五六七八九十][杆支把]|two spears"#) {
                    add("额外复制的长枪")
                }
                if matches(part, #"圆盾|面盾|枚盾"#), !matches(target, #"两面盾|双盾|各持|每人|[2-9二三四五六七八九十两][面枚]圆盾"#) {
                    add("多出的第二面圆盾")
                }
                if matches(part, #"木棍|短棍"#), !matches(target, #"双棍|两根|各持|每人|[2-9二三四五六七八九十]根"#) {
                    add("多出的第二根棍子")
                }
            }
            if release, matches(part, #"仍.{0,4}握|双手握枪|手指.{0,4}粘|仍.{0,4}持枪"#) {
                add("松手后物体仍粘在掌心")
            }
            if !release, matches(target, #"双手.{0,6}(握|持)|分握|both hands"#),
               matches(part, #"仅单手|只用一只手|仅前手|后手张开|单手握"#) {
                add("双手持物时后手脱离握点")
            }
            if matches(part, #"错手|左右手颠倒|左右手反|持握手错误|握持手错误|持物手错误|误用.{0,5}[左右]手|拿反"#) {
                add("持物手与空手互换")
            }
            if matches(part, #"持有人错误|归属不清|归属错误"#) { add("道具错接到另一个人物的手上") }
            if matches(part, #"眉尾缺口不够清晰|眉尾缺口被填|眉尾连成"#),
               matches(target, #"眉.{0,10}(缺口|断开)"#) { add("眉尾缺口被填平") }
            if matches(part, #"仍压.{0,6}肩"#),matches(target, #"抬离.{0,6}肩|离肩|肩.{0,5}露出空隙"#) {
                add("抬起后仍压在肩上")
            }
            if matches(part, #"穿盾|穿透盾|盾后.{0,8}(伸出|延伸|露出)|贯穿盾"#),
               matches(target, #"盾面|止于|抵住|格挡|shield"#) { add("杆身从盾背穿出") }
            if matches(target,#"枪杆|枪身|长枪|\bspear\b|shaft"#) {
                if matches(part,#"(枪头|枪尖).{0,20}(脱节|错位|断开|悬浮|分离|偏离中轴)"#),
                   !matches(part,#"与.{0,3}(盾|木棍|门|手|衣)|未脱节|未错位|未断开|未分离"#),
                   !matches(target,#"折断|断枪|卸下枪头|拆下枪头|broken spear"#) { add("枪头脱离杆身中轴") }
                if matches(part,#"(长枪|枪杆|杆身|木棍|短棍).{0,18}(混接|错接|粘连|融为一体)"#) { add("不同器械相互粘连混接") }
            }
            if matches(part, #"(触及|击中|碰到|落在|打在|敲在).{0,5}枪头"#),
               matches(target, #"杆身|直杆|枪杆中段|shaft"#) { add("接点落在枪头根部") }
            if matches(part, #"接点悬空|未接触|未碰到|接触点.{0,6}间隙|接点.{0,6}空隙"#),
               !release, matches(target, #"贴紧|必须碰到|击中|抵住|相触|直接接触"#) { add("命中时接点之间留缝") }
            if matches(part, #"拼贴|分屏|多格|画面割裂"#) { add("同一空间分成并排画格") }
            if matches(part, #"重影|双重轮廓|双轮廓"#) { add("轮廓重复偏移") }
            if matches(part, #"涂抹|糊成一片|纹理糊成"#) { add("纹理被糊成色块") }
            if matches(part, #"多余的文字|表面乱码|伪文字|乱码字符"#) { add("表面散布无意义的字符") }
            if matches(part, #"人脸重叠|多脸|两张脸|多张脸|双脸"#) { add("同一头部出现两张脸") }
            if matches(part, #"多余手臂|多出.{0,4}手(?!指)|第三只手|[三3]\s*只手|手臂连接异常|多肢|多条腿"#) { add("同一身体长出额外的手臂或腿") }
            if matches(part, #"裁切|截断|出画|裁掉"#), matches(target, #"全身|完整入画|full body"#) {
                add("画面边缘截断主体轮廓")
            }
            // Only a named accessory paired with a visibly different requested
            // colour. Never negate an unqualified colour across the frame.
            for m in ShotCues.matches(#"(发簪|头簪|发带|腰带|衣领|袖口|鞋子|外套|裙摆|上衣)(?:呈现|呈|为|是|画成|变成|实际为)(银灰|银白|金黄|素黑|[红黄蓝绿白黑灰紫金银棕]色)"#,part) {
                guard let noun = Range(m.range(at:1),in:part), let color = Range(m.range(at:2),in:part) else { continue }
                let name = String(part[noun]), wrong = String(part[color])
                guard target.contains(name), !target.contains(wrong),
                      matches(target, name + #".{0,10}(?:素黑|银灰|银白|[红黄蓝绿白黑灰紫金银棕]色)|(?:素黑|银灰|银白|[红黄蓝绿白黑灰紫金银棕]色).{0,4}"# + name) else { continue }
                add(wrong + "的" + name)
            }
        }
        let coded = ["face":"单个头部五官重叠","ghost":"轮廓重复偏移","smear":"纹理被糊成色块",
                     "limbs":"关节反折或肢体粘连","identity":"人物脸型和年龄漂移","costume":"服饰细节串到其他人物",
                     "angle":"错用其他拍摄视角","style":"不同画风混杂"]
        for issue in issues { if let term = coded[issue] { add(term) } }
        guard !result.isEmpty else { return nil }
        self.reason = report
        terms = result
    }

    static func releasing(_ moment: String) -> Bool {
        guard moment.range(of:#"未脱手|不脱手|不得脱手|接住|重新握紧|catches\b|caught\b"#,
                           options:[.regularExpression,.caseInsensitive])==nil else{return false}
        return moment.range(of: #"高抛|抛起|抛向|脱手|腾空旋转|双手松开|撒手|手指释放|松手抛|toss(?:es)?|throws? .{0,14}(?:air|upward)|releases? .{0,20}(?:spear|staff|weapon)"#,
                     options:[.regularExpression,.caseInsensitive]) != nil
    }
}

extension QwenStill {
    /// Replace this picture's additions, including when the previous attempt
    /// itself had dynamic feedback. Project and layout exclusions stay intact.
    func correcting(_ reason: String, target: String, issues: [String] = [],
                    focus: String? = nil, asset: ArtItem? = nil, moment: String? = nil) -> Self {
        var base = negative
        if let feedback, base.hasSuffix("\n"+feedback.line) { base.removeLast(feedback.line.count+1) }
        if base.hasSuffix("\n"+StillFeedback.motionTerms), StillFeedback.releasing(moment ?? target) {
            base.removeLast(StillFeedback.motionTerms.count)
            base += StillFeedback.motionTerms.replacingOccurrences(of:"持握悬空、",with:"")
        }
        let next = StillFeedback(reason:reason,target:target,base:base,issues:issues,focus:focus,asset:asset,moment:moment)
        return Self(base:base,feedback:next)
    }
}

extension QualityRepair {
    func pictureReason(_ draw:ShotDispatch.Draw,index:Int?,shot:Reel)->String? {
        guard board,rejectedStage==draw,remedy?.tactic != "manual" else{return nil}
        if draw == .middle {
            guard let index,rejectedIndex==index,
                  rejectedTimeline==Evo.hash(shot.captureOnly.framePrompt+String(shot.end)) else{return nil}
        }
        return qcReason
    }
}
