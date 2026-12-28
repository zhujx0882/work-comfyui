import SwiftUI

extension ArtItem {
    var canMakeViews:Bool {fauna==nil && kind=="角色" && !groupRole && !locked}
}
extension PortraitView {
    static func suggested(_ shot:Reel,_ actor:ArtItem,solo:Bool)->Self? {
        let cues=shot.framePrompt.components(separatedBy:CharacterSet(charactersIn:"。；\n")).filter{solo || $0.contains(actor.name)}
        var phrases=cues
        if solo {phrases.append(shot.beat?.scale ?? "");phrases.append(shot.continuity?.facing ?? "")}
        let text=phrases.joined(separator:" ").lowercased()
        if ["背面","背影","背对镜头","背向镜头","背后跟拍","rear view","from behind"].contains(where:text.contains){return .rear}
        if ["右前","右侧45","右侧 45","right three-quarter"].contains(where:text.contains){return .right}
        if ["左前","左侧45","左侧 45","left three-quarter"].contains(where:text.contains){return .left}
        if ["右侧脸","右侧面","right profile"].contains(where:text.contains){return .right}
        if ["侧颜","侧脸","侧面","侧拍","profile"].contains(where:text.contains){return .profile}
        if ["面部特写","脸部特写","眼部特写","眼神特写","脸庞特写","face close-up"].contains(where:text.contains){return .close}
        return nil
    }
}

extension Drama {
    var sixViews:Bool {multiView != false}
    func viewRecord(_ a:ArtItem,_ v:PortraitView)->GuideRecord? {
        (guides ?? []).last{$0.recipe.view==v && $0.recipe.style==style && $0.recipe.sources.first?.matches(a)==true && $0.recipe.width==portraitQuality.format("角色").width}
    }
    func viewReady(_ row:GuideRecord,_ a:ArtItem,_ v:PortraitView)->Bool {
        guard row.recipe.view==v,row.recipe.sources.first?.matches(a)==true,
              let file=row.image,let check=lastCheck(row.id),check.file==file,check.admitted,!needsStyleReview(a,check),
              let digest=row.recipe.baseDigest,check.anchors==[digest],check.digest != digest,
              FileManager.default.fileExists(atPath:file.path) else{return false}
        return true
    }
    mutating func assignViews(_ e:Int,_ i:Int) {
        let shot=parts[e].shots[i]
        // A queued AddGuide retry is bound to this exact failed take and
        // its selected views. Do not silently choose another portrait.
        guard shot.job==nil,shot.qcRepair?.motionRound==nil,retryBinding(e,i)==nil else{return}
        var selected=[UUID:UUID]()
        if sixViews,smartDispatch,shot.firstFrame==nil,shot.photo==nil,shot.guideID==nil,look(shot)==style {
            let cast=identity(shot)
            for a in cast where a.fauna==nil && !a.groupRole && a.variants?[style]==nil {
                var pose=shot
                if !shot.turningViews(a.name,solo:cast.count==1).isEmpty {
                    pose.prompt=shot.openingText.components(separatedBy:"[0%]").first ?? ""
                    pose.continuity=nil
                }
                let angle:PortraitView?
                if let views=decision(shot)?.views(a.id),let first=views.first {
                    angle=BlockingPlan.angles[first]
                }else{angle=PortraitView.suggested(pose,a,solo:cast.count==1)}
                guard let v=angle,let row=viewRecord(a,v),viewReady(row,a,v) else{continue}
                selected[a.id]=row.id
            }
        }
        // Do not silently invalidate an explicitly redrawn AddGuide just
        // before prepareMotion looks it up. Keep its reference set only
        // while the project, shot, prompt and current references still match.
        // A changed script, reference or a manually accepted row cannot pin it.
        if smartDispatch,sixViews,motionRecovery != false,
           selected != (shot.viewSelections ?? [:]),
           let rows=frameDecisions,rows.contains(where:{row in
               row.project==id && row.shot==shot.id && row.slot == .motion &&
               !row.accepted && row.redrawn==true && row.scope==frameScope(e,i)
           }) {return}
        parts[e].shots[i].viewSelections=selected.isEmpty ? nil:selected
    }
    func selectedViews(_ refs:[ArtItem],_ shot:Reel)->[ArtItem] {
        guard let choices=shot.viewSelections,shot.guideID==nil else{return refs}
        return refs.map{a in
            guard let id=choices[a.id],let g=guides?.first(where:{$0.id==id}),
                  let v=g.recipe.view,g.recipe.style==look(shot),viewReady(g,a,v) else{return a}
            var copy=a;copy.image=g.image;return copy
        }
    }
}

@MainActor extension Director {
    var libraryViewLimit:Int {
        guard book.wholeLibrary else{return 60}
        let people=book.libraryStandards.filter{$0.canMakeViews}.count
        let unknown=book.parts.filter{$0.shots.isEmpty && $0.extractedScriptKey==nil && !$0.script.clean.isEmpty}.count
        return max(60,people*10,unknown*60)
    }
    var libraryViewsNotice:String {
        book.sixViews && book.wholeLibrary ? "全剧六视图 · 每位单人角色另绘 5 个角度，每个角度最多重绘一次，最多新增 \(libraryViewLimit) 张视角图。另计云机及图文费用。":viewsNotice
    }
    var viewsNotice:String {
        book.sixViews ? "开启角色六视图。单人正面全身过检后，以原图另绘左前、右前、侧面、背面、特写。每个角度最多重绘一次，每人额外最多 10 张，每批额外最多 60 张，另计云机及图文费用。":"已关闭自动补视角。"
    }
    func withViews(_ amount:Int,_ work:()async throws->Void)async rethrows {
        let old=viewBudget
        viewBudget=book.sixViews ? amount:0
        defer{viewBudget=old}
        try await work()
    }
    func completeViews(_ s:Studio,_ id:UUID,only:PortraitView?=nil)async throws {
        guard viewBudget>0,let original=book.art.first(where:{$0.id==id}),original.canMakeViews,original.image != nil,original.pendingImage==nil else{return}
        try await lockPortraitStyle(s,id)
        guard let a=book.art.first(where:{$0.id==id}),let base=a.image else{throw Issue("正面图已变更")}
        let project=book.id,style=book.style
        let digest=try PictureReview.hash(base)
        try await inspectPicture(s,a,style:style)
        var order=only.map{[$0]} ?? PortraitView.allCases
        if only==nil,let p=order.firstIndex(where:{book.viewRecord(a,$0)?.pending==true}) {
            let resumed=order.remove(at:p);order.insert(resumed,at:0)
        }
        var waiting=[String]()
        for view in order {
            if viewBudget<=0 {waiting.append(view.rawValue);continue}
            var fix="",attempt=0
            var remedy:AssetRemedy?
            var row=book.viewRecord(a,view)
            if row?.recipe.baseDigest != digest {row=nil}
            if let current=row,book.viewReady(current,a,view),let file=current.image,
               (try? PictureReview.hash(file))==book.lastCheck(current.id)?.digest,only==nil {continue}
            if let current=row,!current.pending,only==nil,current.recipe.retake==true,
               book.lastCheck(current.id)?.result.verdict=="fail",book.retry,Recovery.shared.enabled,
               view == .profile,a.detail.contains("右鬓"),!current.recipe.prompt.contains("右鬓完全藏于头部远侧") {
                // One new attempt only for a migrated, previously mirrored profile.
                fix="左侧发色以基础造型为准，腰部原有配饰逐层保持，不增加新配饰。"
                row=nil;attempt=1
            }
            if let current=row,!current.pending,only != nil || current.image.map({!FileManager.default.fileExists(atPath:$0.path)})==true {
                row=nil
            }
            while true {
                guard !stop,!s.pause,!Task.isCancelled,project==book.id,book.style==style,
                      book.art.first(where:{$0.id==id})==a,try PictureReview.hash(base)==digest else{throw Issue("已暂停或角色基准变化，保留已完成视角")}
                if row==nil || row?.pending==true {
                    var plan=try book.makeGuide(.angle,[id],shot:nil,angle:view,instruction:fix)
                    plan.retake=attempt>0;plan.remedy=remedy
                    if let remedy {
                        plan.qwen=plan.qwen?.correcting(remedy.previous,target:plan.prompt,issues:remedy.defects,focus:remedy.focus,asset:a)
                    }
                    if let existing=row {plan=existing.recipe}
                    guard viewBudget>0 else{waiting.append(view.rawValue);break}
                    viewBudget-=1
                    message=a.name+" · "+view.rawValue+(attempt>0 ? " · 重绘 1/1":" · 生成")
                    try await createGuides(s,[plan],resume:row?.id,nested:true)
                    guard !stop,!s.pause,!Task.isCancelled,project==book.id,let new=book.viewRecord(a,view),new.recipe==plan,!new.pending else{throw Issue("视角图等待回执，已保留任务")}
                    row=new
                }
                guard let current=row else{throw Issue("视角任务记录缺失")}
                do {
                    try await reviewGuide(s,current)
                    break
                }catch let block as PictureBlocked {
                    guard block.result.verdict=="fail",attempt==0,current.recipe.retake != true,
                          Recovery.shared.enabled,book.retry,viewBudget>0 else{waiting.append(view.rawValue);break}
                    let advice=try await planAssetRepair(s,a,next:current.recipe.prompt,guide:current)
                    remedy=advice
                    fix=block.result.repairInstruction+" "+advice.instruction;attempt+=1;row=nil
                }
            }
        }
        if !waiting.isEmpty {message=a.name+" · 待补视角 "+waiting.joined(separator:"、")+"，仅使用已通过的参考图"}
        else {message=a.name+" · 所选视角已通过"}
    }
}

struct PortraitSetRow:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    let item:ArtItem
    @State private var selected:PortraitView?
    @State private var confirm=false
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("角色六视图").font(.headline)
                Button(d.queueing(s) ? "排队补齐缺失视角…":"补齐缺失视角…"){selected=nil;confirm=true}
                    .disabled(!item.canMakeViews || item.needsStandard || item.pendingImage != nil)
                Text("普通镜头选单图，转身时自动组合已过检视角，每人占 1 个参考位。点角度可单独重做。").font(.caption).foregroundStyle(.secondary)
            }
            if let old=d.book.preRepairPortrait(item) {
                HStack {
                    AssetThumbnail(file:ExhibitAsset(url:old.file,label:item.name+" · 修复前画风参考"),pixels:180).frame(width:48,height:56)
                    Text("修复前原图 · 只识别画风，不用作人物或构图参考。请先按原画风重绘正面图。").font(.caption).foregroundStyle(.orange)
                }
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:105),spacing:8)],spacing:8) {
                tile(nil)
                ForEach(PortraitView.allCases,id:\.self){v in tile(v)}
            }
        }.alert("确认制作角色视角？",isPresented:$confirm){
            Button("取消",role:.cancel){}
            Button(d.queueing(s) ? "确认排队":"开始制作"){
                do {
                    guard let file=item.image else{throw Issue("请先生成角色正面图。")}
                    let previous=selected.flatMap{d.book.viewRecord(item,$0)?.id}
                    let job=ProductionWork.views(item,selected,try PictureReview.hash(file),previous)
                    try d.productionLine.submit(job,d,s)
                }catch {d.failure=error.localizedDescription}
            }
        }message:{Text("将发送角色图及设定，旧角色可能需要先识别画风。"+(selected.map{"重做"+$0.rawValue+"，最多 2 张。"} ?? "补齐五个角度，含重绘最多 10 张。")+"可能启动优云并计费。")}
    }
    private func tile(_ view:PortraitView?)->some View {
        let row=view.flatMap{d.book.viewRecord(item,$0)}
        let file=view==nil ? item.image:row?.image
        let name=view?.rawValue ?? "正面全身"
        let check=view==nil ? d.book.checks?.last(where:{$0.id==item.id && $0.file==file}):row.flatMap{d.book.lastCheck($0.id)}
        let ok=check.map{$0.file==file && $0.admitted && !d.book.needsStyleReview(item,$0)} ?? false
        return VStack(spacing:5){
            if let file {
                AssetThumbnail(file:ExhibitAsset(url:file,label:item.name+" · "+name),pixels:320).frame(width:94,height:130)
            }else{Image(systemName:"person.crop.rectangle").frame(width:94,height:130).foregroundStyle(.secondary)}
            Text(name).font(.callout)
            Text(row?.pending==true ? "待核对":file==nil ? "待生成":ok ? check?.result.identityScore.map{"身份 \($0) 分"} ?? "已通过":"待复核")
                .font(.caption).foregroundStyle(ok ? Color.green:Color.orange).help(check?.result.label ?? "")
            if let view {
                if let row {AssetDecisionButton(d:d,s:s,target:row.id)}
                Button((d.queueing(s) ? "排队":"")+(row?.pending==true ? "继续":file==nil ? "生成":"重做")){selected=view;confirm=true}
                    .disabled(!item.canMakeViews || item.needsStandard || item.pendingImage != nil)
            }
        }
    }
}

import CryptoKit
import ImageIO

extension Reel {
    // Blocking changes alone do not imply a change of viewing angle.
    func turningViews(_ name:String,solo:Bool)->[PortraitView] {
        let clauses=ShotCues.plain(captureOnly.framePrompt).lowercased().components(separatedBy:CharacterSet(charactersIn:"。；;\n，,[]"))
        let text=clauses.compactMap{line -> String? in
            if solo {return line}
            guard let range=line.range(of:name.lowercased()) else{return nil}
            return String(line[range.upperBound...])
        }.joined(separator:" ")
        func has(_ tokens:[String])->Bool {tokens.contains(where:text.contains)}
        let turn=has(["转身","回头","转过身","转向镜头","转体","旋身","侧身","绕到","turns around","turns back","turns to face","turns away","pivots","spins","looks back","turns sideways","circles behind"])
        let rear=has(["背面","背向镜头","背影","背对镜头","back to camera","from behind","rear view","turns away"])
        let side=has(["侧面","侧脸","侧身","profile","sideways"])
        guard turn || (has(["正面","面向镜头","front view","faces camera"]) && (rear || side)) else{return []}
        let angle:PortraitView=has(["右前","right three-quarter"]) ? .right:has(["左前","left three-quarter"]) ? .left:.profile
        return (side && !rear && !has(["转身","回头","spins"])) ? [angle]:[.rear,angle]
    }

    var crossingCue:ShotCues.Interval? {
        guard end-start>=72,let cues=try? ShotCues.intervals(captureOnly.framePrompt,end:end),cues.count>=2 else{return nil}
        let center=(start+end)/2
        return cues.filter{cue in
            let t=cue.text.lowercased(),mid=(cue.span.lowerBound+cue.span.upperBound)/2
            return mid>start+12 && mid<end-13 && ["交手","交锋","擦肩","格挡","交叉","换位","绕到","闪避","对打","挥剑","缠斗","cross paths","swap positions","circles behind","dodge","parries","clash","grapple","blocks the"].contains(where:t.contains)
        }.min{abs($0.span.lowerBound+$0.span.upperBound-2*center)<abs($1.span.lowerBound+$1.span.upperBound-2*center)}
    }
}

extension Drama {
    // Compose approved originals locally. Never feed a contact sheet back to FLUX.
    func turnSheet(_ actor:ArtItem,_ r:Reel,solo:Bool)throws->(URL,String)? {
        guard smartDispatch,sixViews,r.photo==nil,r.firstFrame==nil,r.guideID==nil,r.many != false,
              look(r)==style,!actor.groupRole,actor.variants?[style]==nil,let front=actor.image else{return nil}
        let angles:[PortraitView]
        let requested=decision(r)?.views(actor.id)
        if let codes=requested {
            guard codes.count>1 else{return nil}
            angles=codes.compactMap{BlockingPlan.angles[$0]}
        }else{angles=r.turningViews(actor.name,solo:solo)}
        guard !angles.isEmpty,let base=lastCheck(actor.id),base.file==front,base.admitted,
              !needsStyleReview(actor,base),try PictureReview.hash(front)==base.digest else{return nil}
        var inputs=[URL](),hashes=[String]()
        if requested?.contains("front") != false {inputs.append(front);hashes.append(base.digest)}
        for v in angles {
            guard let g=viewRecord(actor,v),viewReady(g,actor,v),let url=g.image,
                  g.recipe.baseDigest==base.digest,let digest=lastCheck(g.id)?.digest,
                  !hashes.contains(digest),try PictureReview.hash(url)==digest else{continue}
            inputs.append(url);hashes.append(digest)
        }
        guard inputs.count>1 else{return nil}
        if requested?.contains("front")==false,let face=angles.firstIndex(where:{$0 != .rear}),face<inputs.count {
            inputs.swapAt(0,face);hashes.swapAt(0,face)
        }
        let folder=directory.appendingPathComponent("人物组合参考")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let width=2048,height=inputs.count==2 ? 1792:1280
        guard let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{throw Issue("组合人物参考图失败")}
        ctx.setFillColor(gray:0.96,alpha:1);ctx.fill(CGRect(x:0,y:0,width:width,height:height))
        ctx.interpolationQuality = .high
        let cell=CGFloat(width)/CGFloat(inputs.count)
        for (i,url) in inputs.enumerated() {
            let opts=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:2048] as CFDictionary
            guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),let img=CGImageSourceCreateThumbnailAtIndex(src,0,opts),
                  try PictureReview.hash(url)==hashes[i] else{throw Issue("角色视图已变化，请重新质检")}
            let scale=min((cell-8)/CGFloat(img.width),CGFloat(height)/CGFloat(img.height))
            let w=CGFloat(img.width)*scale,h=CGFloat(img.height)*scale
            ctx.draw(img,in:CGRect(x:cell*(CGFloat(i)+0.5)-w/2,y:(CGFloat(height)-h)/2,width:w,height:h))
        }
        guard let cg=ctx.makeImage(),let data=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) else{throw Issue("无法编码人物组合参考图")}
        let seal=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        let out=folder.appendingPathComponent(seal+".png")
        if (try? PictureReview.hash(out)) != seal {try data.write(to:out,options:.atomic)}
        return (out,seal)
    }

    /// Apply only to a new H3 job once the final reference slots, including
    /// the prior-frame offset, are known. Never mutate an asset or a receipt.
    func scopeWardrobe(_ p:inout Project,_ check:CaptureCheck,_ r:Reel) {
        guard p.receipt==nil,p.workflowCalls?.isEmpty != false,p.mode=="参考图视频",
              let writing=p.h3Writing,let mapping=writing.costumeOwner,!mapping.isEmpty,
              let guide=p.visualGuide,r.photo==nil,r.guideID==nil,r.firstFrame==nil,
              !StillWardrobe.changing(r.captureOnly) else{return}
        let offset=writing.roles.first=="prior" ? 1:0
        var lines=guide.components(separatedBy:"\n")
        for (slot,owner) in mapping {
            let i=slot-1-offset,j=owner-1-offset
            guard check.refs.indices.contains(i),check.refs.indices.contains(j) else{continue}
            let actor=check.refs[j],look=check.refs[i]
            guard actor.kind=="角色",!actor.groupRole,look.kind=="造型",
                  look.name.hasPrefix(actor.name+"·"),
                  (look.name+look.detail).range(of:"短打|布褂|练功服|训练服|运动服|校服|制服|套装|长袍|长衫|衣衫|外套|铠甲|轻甲|盔甲|裙装|【外衣】|【内搭】",options:.regularExpression) != nil,
                  check.refs.filter({$0.kind=="角色" && $0.name==actor.name}).count==1,
                  let verified=StillWardrobe.selected(actor.name,from:visualAssets(r),in:r,at:r.end-1),
                  verified.id==look.id,let file=verified.image,look.image==file,
                  let qc=lastCheck(look.id),qc.admitted,qc.file==file,
                  qc.context.contains(verified.reviewLine),qc.digest==(try? PictureReview.hash(file)) else{continue}
            let matches=lines.indices.filter{lines[$0]==actor.line}
            guard matches.count==1,let line=matches.first else{continue}
            if smartDispatch,check.refs.filter({$0.kind=="角色"}).count>1,
               !check.refs.contains(where:{$0.kind=="角色" && $0.groupRole}) {
                let existing=p.h3Writing?.wardrobeOnlySlots ?? []
                p.h3Writing?.wardrobeOnlySlots=Set(existing+[slot]).sorted()
            }
            if let plan=r.qcRepair,!plan.board,plan.defects.contains(.identity) {
                var slots=p.h3Writing?.verifiedWardrobeSlots ?? []
                if !slots.contains(slot) {slots.append(slot)}
                p.h3Writing?.verifiedWardrobeSlots=slots.sorted()
            }
            let scoped=H3Writing.scopedRole(lines[line],actor:actor.name,look:look.name)
            guard scoped != lines[line] else{continue}
            lines[line]=scoped
            if p.h3Writing?.scopedRoles==nil {p.h3Writing?.scopedRoles=[:]}
            p.h3Writing?.scopedRoles?[actor.id]=scoped
        }
        p.visualGuide=lines.joined(separator:"\n")
    }

    func stageCapture(_ p:inout Project,_ check:CaptureCheck,_ e:Int,_ i:Int,anchor input:URL?,plan:ShotDispatch,
                      automaticMotionEntry:Bool=false)throws {
        let r=parts[e].shots[i],cast=identity(r)
        // With AddGuide the raw tail is an editing source, not a second
        // opening. Only the frame that passes prepareMotion belongs in H3.
        // Resolve the offset before numbering both portraits and text tags.
        var stagedShot=r
        if automaticMotionEntry {
            guard input != nil,r.tail,r.autoTail==true,r.keepTail==nil,r.firstFrame==nil,
                  r.middleGuide==nil,r.lastFrame==nil,plan.draw==nil,!plan.anchorPrior,
                  !check.refs.isEmpty,p.mode=="参考图视频",p.receipt==nil else{
                throw Issue.shot("自动接镜与指定帧或参考图冲突，未提交视频")
            }
            stagedShot.tail=false
        }
        let anchor=automaticMotionEntry ? nil:input
        let edition=flowEdition
        p.flowEdition=edition
        p.flowProject=id
        if smartDispatch && !cast.isEmpty {p.blockingLabel=routeLabel(r)}
        var staged=check,slots=[Int](),seals=[String:String]()
        for (j,item) in check.refs.enumerated() where item.kind=="角色" {
            guard let actor=cast.first(where:{$0.id==item.id}),let (url,seal)=try turnSheet(actor,r,solo:cast.count==1) else{continue}
            staged.refs[j].image=url;slots.append(j+(anchor==nil ? 1:2));seals[url.path]=seal
        }
        try p.applyCapture(staged,stagedShot,anchor:anchor)
        if edition>=2,p.mode=="参考图视频" {
            p.h3Writing?.bindCostumes(check)
            if edition>=8,p.receipt==nil,p.workflowCalls?.isEmpty != false {
                scopeWardrobe(&p,check,r)
                if smartDispatch,anchor==nil,r.photo==nil,r.guideID==nil,r.many != false,
                   r.firstFrame==nil,r.lastFrame==nil,r.middleGuide==nil,plan.draw==nil,
                   r.earlySpeechOnly(check.spoken) {
                    p.h3Writing?.guardSpeechStart=true
                }
                let shot=r.captureOnly
                if smartDispatch,check.spoken.isEmpty,!cast.isEmpty,
                   check.refs.contains(where:{$0.kind=="道具" && $0.name.contains("手机")}),
                   shot.framePrompt.range(of:#"(?i)voice[- ]message|语音消息|语音留言"#,options:.regularExpression) != nil,
                   let speech=try? partsForSpeech(r),!speech.isEmpty,
                   speech.allSatisfy({line in
                       guard let id=line.who,let voice=art.first(where:{$0.id==id}) else{return false}
                       return !cast.contains(where:{$0.voiceIdentity==voice.voiceIdentity})
                   }) {
                    p.h3Writing?.postDubPhone=true
                }
                let wrist=p.h3Writing?.fixedWrist(shot,check.refs)
                p.h3Writing?.wrist=wrist
                if r.photo==nil,r.guideID==nil,r.firstFrame==nil,anchor==nil,
                   let inventory=r.qcRepair?.openingTable(shot,check.refs) {
                    p.visualGuide=[p.visualGuide ?? "",inventory].joined(separator:"\n")
                }
            }
        }
        if edition>=5,let handoff=r.continuity {
            let states=[("position",handoff.position),("pose",handoff.pose),("facing",handoff.facing)]
            p.h3Writing?.exitPose=states.compactMap { label,value in
                let v=ShotCues.plain(value).clean
                return v.isEmpty || v.contains("<") ? nil:label+" "+v
            }.joined(separator:", ")
        }
        if !slots.isEmpty {p.h3Writing?.sheetSlots=slots;p.sheetSeals=seals}
        if smartDispatch {p.dispatchInfo=bindDispatch(plan,e,i,primary:anchor,refs:check.refs,edition:edition)}
        if p.usesBoards {p.stillQwen=qwen}
        if plan.draw == .middle {
            guard let index=p.dispatchInfo?.guideIndex,index<r.end-1 else{throw Issue("中间帧缺少有效动作段，请重新编排本镜。")}
            p.middleGuide=EndGuide(file:p.board(0),index:index)
            try p.validateMiddleBinding()
        }
        if let end=plan.draw == .ending ? p.board(0):plan.target {p.endGuide=EndGuide(file:end,index:r.end-1)}
    }
}
