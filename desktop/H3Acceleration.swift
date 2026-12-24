import SwiftUI

enum H3Policy:String,Codable,CaseIterable {
    case original="原工作流", safe="稳妥加速", adaptive="空镜增强", trial="多参考试验"
}
enum H3Path:String,Codable {
    case original="标准", sage="Sage", sol="Sage + Sol", vsa="Ref2VA VSA + INT8"
    static let sageNode="PathchSageAttentionKJ",solNode="SolAttnPatch",vsaNode="ZhijiaH3RefVSAPatch"
    static let int8="minimax_h3_ref2va_pruned_int8_convrot.safetensors"
    static let gate="fasth3_vsa_gate.safetensors"
    static let turbo="minimax_h3_ref2v_turbo_4step_v0.1_comfyui_bf16.safetensors"
    static func actual(_ g:Obj)->Self {
        func source(_ key:String)->String? {
            guard let link=PromptDelivery.fields(g,key)?["model"] as? [Any],link.count==2,link[1] as? Int==0 else{return nil}
            return link.first as? String
        }
        let first=(g["81"] as? Obj)?["class_type"] as? String
        if source("6")=="81" {
            if first==vsaNode {return .vsa}
            if first==sageNode {return .sage}
        }
        if source("6")=="82",source("82")=="81",first==sageNode,
           (g["82"] as? Obj)?["class_type"] as? String==solNode {return .sol}
        return .original
    }
    // Only built-in H3 nodes, never custom graphs or user prompts.
    static func chain(_ g:Obj)->Data? {
        let ids=["1","2","3","4","5","6","9","10","11","12","13","81","82"]
        guard (g["6"] as? Obj)?["class_type"] as? String=="MiniMaxH3SigmaShift" else{return nil}
        var nodes=Obj()
        for id in ids where g[id] != nil {
            guard let type=(g[id] as? Obj)?["class_type"] as? String,let inputs=PromptDelivery.fields(g,id) else{return nil}
            nodes[id]=["class_type":type,"inputs":inputs] as Obj
        }
        if let video=PromptDelivery.fields(g,"8") {
            nodes["8"]=video.filter{["width","height","length","ref_image_size"].contains($0.key)}
        }
        return try? JSONSerialization.data(withJSONObject:nodes,options:[.sortedKeys])
    }
}

extension Drama {
    func chooseH3(_ e:Int,_ i:Int,review:Bool,route:ShotRoute,blocked:Set<H3Path>)->H3Path {
        let policy=h3Policy ?? .safe
        let r=parts[e].shots[i]
        guard policy != .original,smartDispatch,intelligentSampling != false,
              route.steps==8,r.attempts==0,r.qcRepair==nil,r.repair==nil,
              !blocked.contains(.sage) else{return .original}
        guard review,policy != .safe,grade != .cinema,!r.tail,r.firstFrame==nil,
              r.middleGuide==nil,r.lastFrame==nil,!r.hasSpeech,!r.actionBeat,!r.composed,
              r.photo==nil,r.guideID==nil else{return .sage}
        let delicate=["特写","情绪","哽咽","落泪","说话","对白","交谈","口型","哭泣","转场","追逐","走位","搏斗","close-up","close up","speaking","talking","speaks","whisper","dialogue","weeping","crying","lip sync","match cut"]
        guard !delicate.contains(where:r.staging.contains) else{return .sage}
        let plan=dispatch(e,i)
        guard plan.draw==nil,plan.target==nil,!plan.anchorPrior else{return .sage}
        if plan.mode=="文生视频",r.sceneryOnly,identity(r).isEmpty,
           ["无人物试片","独立环境"].contains(route.reason),!blocked.contains(.sol) {return .sol}
        return .sage
    }
}

extension Catalog {
    static func allowH3Patches(_ gpu:String,flags:[String])->Bool {
        let overrides=["--use-sage-attention","--use-flash-attention","--use-quad-cross-attention","--use-split-cross-attention"]
        return gpu.contains("4090") && !flags.contains{overrides.contains(String($0.prefix(while:{$0 != "="})))}
    }
    static let attentionNodes:Set<String>=[H3Path.sageNode,H3Path.solNode,H3Path.vsaNode]
    var sageReady:Bool {choices(H3Path.sageNode,"sage_attention").contains("auto")}
    var solReady:Bool {sageReady && nodes[H3Path.solNode] != nil}
    var vsaReady:Bool {
        unets.contains(H3Path.int8) && loras.contains(H3Path.turbo) &&
        choices(H3Path.vsaNode,"gate_file").contains(H3Path.gate) &&
        choices("KSamplerSelect","sampler_name").contains("euler")
    }
    var acceleratorStatus:String {
        let sage=sageReady ? "Sage 可用":"Sage 未就绪"
        let sol=solReady ? "Sol 已识别":"Sol 未就绪"
        return [sage,sol,"最低 8 步"].joined(separator:"  ·  ")
    }
    // Nonessential model patches are applied before SigmaShift. Guider and
    // scheduler both keep their single connection to its output.
    func accelerated(_ g:Obj,_ p:Project)->Obj {
        guard let requested=p.h3Path,requested != .original,p.api==nil,p.png != true,
              p.receipt==nil,p.revision==nil,p.qcRepair==nil,
              let fields=PromptDelivery.fields(g,"12"),let steps=fields["steps"] as? Int,
              steps==8,steps==p.shotRoute?.steps,
              var shift=g["6"] as? Obj,var inputs=shift["inputs"] as? Obj,
              let source=inputs["model"] as? [Any],g["81"]==nil,g["82"]==nil else{return g}
        func link(_ key:String)->[Any] {[key,0]}
        func node(_ kind:String,_ args:Obj)->Obj {["class_type":kind,"inputs":args]}
        func bind(_ graph:Obj,_ key:String)->Obj? {
            var out=graph
            inputs["model"]=link(key);shift["inputs"]=inputs;out["6"]=shift
            // Validate optional nodes independently. Other nodes may require
            // a separate catalog fetch (e.g. AddGuide).
            do {try validate(out.filter{["1","5","11","12","81","82"].contains($0.key)})}
            catch {return nil}
            return out
        }
        let plain = !p.needsGuideNode && !p.usesBoards
        guard sageReady else{return g}
        var sage=g
        sage["81"]=node(H3Path.sageNode,["model":source,"sage_attention":"auto"])
        if requested == .sol,plain,solReady,p.mode=="文生视频",p.picture==nil,
           [720,1280].contains(p.width),["独立环境","无人物试片"].contains(p.shotRoute?.reason ?? "") {
            var out=sage
            out["82"]=node(H3Path.solNode,["model":link("81"),"tau":0.8,"start_percent":0.2,
                "end_percent":0.85,"min_tokens":12288,"int8_qk":true,"int8_pv":false,
                "sink_conditioning":"exact_kv_and_rows","morton":false,"morton_curve":"2d_frame",
                "dense_blocks":"0-2,47-49","verbose":false,"use_tma":false])
            if let checked=bind(out,"82"){return checked}
        }
        return bind(sage,"81") ?? g
    }
}

extension Project {
    var actualH3:H3Path {workflowCalls?.last(where:{$0.frames != nil})?.acceleration ?? .original}
    mutating func withdrawAcceleration()->Bool {
        guard let id=receipt,confirmedFailure==id,let call=currentCall,call.frames != nil,
              let actual=call.acceleration,actual != .original,h3Path != .original else{return false}
        h3Path = .original
        return true
    }
}

struct H3Controls:View {
    @Binding var book:Drama
    let catalog:Catalog?
    let reviewing:Bool
    var body:some View {
        let value:H3Policy=book.h3Policy == .trial ? .adaptive:(book.h3Policy ?? .safe)
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Picker("H3 加速",selection:Binding(get:{value},set:{book.h3Policy=$0})){
                    ForEach(H3Policy.allCases.filter{$0 != .trial},id:\.self){Text($0.rawValue).tag($0)}
                }.frame(maxWidth:285)
                Text(catalog?.acceleratorStatus ?? "连接后核对云端节点").font(.caption).foregroundStyle(.secondary)
            }
            let active=book.smartDispatch && book.intelligentSampling != false
            let sparse=reviewing && book.grade != .cinema
            if !active {Text("开启智能调度和智能采样后生效。")}
            else if value == .original {Text("保留原有采样步数，不添加注意力加速节点。")}
            else if value == .safe {Text("对兼容的 8 步新镜头启用 Sage。重做与 20 步任务沿用原流程。")}
            else if !sparse {Text("稀疏加速需开启视觉质检且不使用电影档，当前仅尝试 Sage。")}
            else {Text("仅在独立无人空镜叠加 Sol，其他镜头使用稳妥加速。")}
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
    }
}
