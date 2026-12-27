import Foundation

// A plan is captured before submission. The actual steps and files come from
// the emitted graph, never from the plan (a gateway may lack an adapter).
struct ShotRoute:Codable,Equatable {
    let steps:Int
    let reason:String
    let family:String
    var label:String {String(steps)+" 步 · "+reason}
    static func protect(_ reason:String)->Self {Self(steps:20,reason:reason,family:"原版")}
    func guarded(_ disabled:Set<String>)->Self {
        disabled.contains(family) ? .protect(family+"加速未通过，回退原版"):self
    }
}

extension Drama {
    func shotRoute(_ e:Int,_ i:Int,review:Bool)->ShotRoute {
        let r=parts[e].shots[i]
        if let steps=r.qcRepair?.motionSteps,review,smartDispatch,motionRecovery != false {
            return ShotRoute(steps:steps,reason:r.qcRepair!.heading,family:"精准引导")
        }
        if intelligentSampling==false {return .protect("项目锁定原版")}
        guard [720,1280].contains(width) else{return .protect("超出 768p 加速模型适配范围")}
        if r.attempts>0 {return .protect("云端任务失败")}
        let base=initialRoute(e,i,review:review)
        if let fix=r.qcRepair {
            if base.steps==20 {return .protect(fix.heading+" · "+base.reason)}
            if fix.increase {return .protect(fix.heading+" · 加强细节采样")}
            return ShotRoute(steps:8,reason:fix.heading,family:base.family)
        }
        if r.repair != nil {return .protect("旧版修复任务")}
        return base
    }

    private func initialRoute(_ e:Int,_ i:Int,review:Bool)->ShotRoute {
        let shots=parts[e].shots,r=shots[i]
        func sensitive(_ category:String)->ShotRoute {
            review ? ShotRoute(steps:8,reason:category+" · 加强质检",family:category):.protect(category+"未启用视觉质检")
        }
        let next=shots.dropFirst(i+1).first(where:{$0.included}) ??
            parts.dropFirst(e+1).lazy.compactMap({$0.shots.first(where:{$0.included})}).first
        if r.lastFrame != nil {return ShotRoute(steps:8,reason:"指定尾帧引导",family:"尾帧引导")}
        if r.tail || next?.tail==true {return sensitive("尾帧接续链")}
        let actors=identity(r)
        let refs=pictures(r)
        let anchored=actors.allSatisfy{a in refs.contains{$0.id==a.id && $0.image != nil}}
        if !anchored && r.firstFrame==nil {
            return .protect("人物参考不足")
        }
        let scale=r.beat?.scale.lowercased() ?? ""
        let text=[r.scene,scale,r.prompt,r.beat?.purpose ?? "",r.continuity?.pose ?? ""].joined(separator:" ").lowercased()
        // Props and places (sewing box, sewing shop) alone are not fine motion.
        let macro=["微距","穿针","针尖","手部特写","极近特写","macro shot","extreme close","hand close-up","threading the needle"]
        let detail=["刺绣","银针","织补","绣花","指尖","针脚","needle","embroid","fingertip","stitching"]
        let close=["特写","close-up","close up","insert shot"].contains(where:scale.contains)
        if macro.contains(where:text.contains) || (close && detail.contains(where:text.contains)) {
            return sensitive("手部与精细纹理")
        }
        let action=["打斗","跑酷","冲刺","飞跃","追逐","跳跃","转身","奔跑","摔倒","旋转","交接","递给","快切","高速","连续动作","一镜到底","跟拍","sprint","parkour","fight","chase","running","leap","jump","spin","turns around","hands over","tracking shot","rapid "]
        if action.contains(where:text.contains) {return sensitive("复杂动作或运镜")}
        if actors.count>3 || actors.contains(where:\.groupRole) {return sensitive("群像")}
        let hasVoice = !r.caption.clean.isEmpty || r.speakerID != nil || r.voice != nil || !(r.lines ?? []).isEmpty
        if actors.isEmpty {
            let empty = !hasVoice && r.firstFrame==nil &&
                r.refs.allSatisfy({id in art.contains{$0.id==id && ["场景","道具"].contains($0.kind)}}) &&
                ["空镜","无人","纯景","no people","empty street","without people","unoccupied"].contains(where:text.contains)
            if grade == .rough && empty {return ShotRoute(steps:8,reason:"无人物试片",family:"试片空镜")}
            return ShotRoute(steps:8,reason:empty ? "独立环境":"常规镜头",family:"常规")
        }
        guard !["远景","全景","wide shot","long shot","wide angle","wide-angle"].contains(where:text.contains) else{return sensitive("远景人物")}
        if actors.count>=2 && (!hasVoice || !anchored) {return sensitive("多人动作")}
        let category=actors.count==3 ? "三人对白":actors.count==2 ? "双人对白":"单人镜头"
        return ShotRoute(steps:8,reason:category+(review ? " · 逐镜质检":""),family:category)
    }

    func samplingSummary(_ rows:[(Int,Int)],review:Bool)->String {
        var counts=[Int:Int]()
        for (e,i) in rows {
            let shot=parts[e].shots[i]
            if shot.job != nil {counts[0,default:0]+=1;continue}
            if review,shot.qcRepair==nil,shot.needsRepair,let round=nextMotionRound(e,i) {
                counts[round==2 ? 20:8,default:0]+=1
            }else{
                counts[shotRoute(e,i,review:review).steps,default:0]+=1
            }
        }
        return [20,8,0].compactMap{n in
            counts[n].map{(n==0 ? "原任务":String(n)+" 步")+" × "+String($0)}
        }.joined(separator:"  ·  ")
    }
}

extension Catalog {
    static let first8="minimax_h3_fl2v_turbo_8step_v1.0_768p_comfyui_bf16.safetensors"
    static let ref8="minimax_h3_ref2v_turbo_8step_v1.0_768p_comfyui_bf16.safetensors"
    static let ref4="minimax_h3_ref2v_turbo_4step_v1.0_768p_comfyui_bf16.safetensors"
    func videoModels(_ p:Project)throws->Models {
        var m=try selected()
        if p.mode=="参考图视频" {
            let bases=unets.filter{file in
                let name=file.normalized
                return file != H3Path.int8 && name.contains("ref2va") && !["step","turbo","fusion","flash","distill"].contains(where:name.contains)
            }.sorted()
            guard let base=bases.first(where:{$0.hasSuffix("minimax_h3_ref2va_pruned_bf16.safetensors")}) ?? bases.first
            else{throw Issue("参考模式缺少未蒸馏的 Ref2VA 底模，请检查共享模型盘。")}
            m.base=base;m.turbo=nil
            if p.shotRoute?.steps != 20,base.hasSuffix("minimax_h3_ref2va_pruned_bf16.safetensors"),loras.contains(Self.ref8) {
                m.turbo=Self.ref8
            }
        }else if p.shotRoute?.steps==20 {
            m.turbo=nil
        }
        if p.flowEdition==8 || FlowVersions.retired(p.flowEdition),p.api==nil,p.png != true,p.evoLab != true,p.shotRoute?.steps != 20 {
            let adapter=p.mode=="参考图视频" ? Self.ref8:Self.first8
            guard loras.contains(adapter),m.turbo==adapter else{throw Issue("W1.5.1 缺少匹配的 v1.0 八步模型，请核对底模和 LoRA。")}
        }
        return m
    }
}

enum SamplingPolicy {
    static func fourStepModel(_ name:String)->Bool {
        name.range(of:#"(?i)(?:^|[^0-9])4[\s._-]*steps?|(?:^|[^a-z])steps?[\s._-]*4(?!\d)"#,options:.regularExpression) != nil
    }

    static func validate(_ graph:Obj)throws {
        for (id,value) in graph {
            guard let node=value as? Obj,let input=node["inputs"] as? Obj else{continue}
            let type=node["class_type"] as? String ?? ""
            for key in ["steps","num_steps","sampling_steps","num_inference_steps"] where input[key] != nil {
                let raw=input[key]!
                let n=(raw as? NSNumber)?.doubleValue ?? Double((raw as? String ?? "").clean)
                guard let n,n.isFinite,n>=8 else{throw Issue("节点 \(id) · \(type) 采样步数需明确设置为 8 步或以上，未提交。")}
            }
            if type=="ManualSigmas" {
                guard let sigmas=input["sigmas"] as? String,sigmas.split(separator:",").compactMap({Double(String($0).clean)}).count>=9 else{
                    throw Issue("节点 \(id) 的采样序列不足 8 步或无法核实，未提交。")
                }
            }
            for key in ["lora_name","unet_name","ckpt_name","model_name"] {
                if let name=input[key] as? String,fourStepModel(name){throw Issue("节点 \(id) 使用四步模型，请改用兼容的 8 步模型。")}
            }
        }
    }
}

extension Project {
    // A receipt belongs to the original job. Never replace it to change the sampler.
    mutating func prepareSampling()throws {
        guard !completed,receipt==nil else{return}
        if let route=shotRoute,route.steps<8 {
            shotRoute=ShotRoute(steps:8,reason:"旧任务升级至最低 8 步",family:route.family)
        }
        if h3Path == .vsa {h3Path = .sage}
        guard let data=api,guideRecipe==nil else{return}
        var graph=try obj(data)
        if png==true,stillFormat != nil,var node=graph["9"] as? Obj,node["class_type"] as? String=="Flux2Scheduler",
           var input=node["inputs"] as? Obj,input["steps"] as? Int==4 {
            input["steps"]=8;node["inputs"]=input;graph["9"]=node
            api=try json(graph)
        }
        try SamplingPolicy.validate(graph)
    }
}

