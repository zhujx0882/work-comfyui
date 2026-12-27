import Foundation

struct WorkflowCall:Codable,Equatable {
    let shot:Int
    let name:String
    let models:[String]
    let adapters:[String]
    let nodes:Int
    var samplingSteps:Int?,frames:Int?
    var acceleration:H3Path?
    var gpuSeconds:Double?
    var generatedAt:Date?
    var routingNote:String?
    var seed:Int?
    var delivery:PromptDelivery?
    var flowEdition:Int?
    var submittedGraph:Data?
    var guideCopies:[String:String]?

    init(_ project:Project,graph:Obj) {
        shot=project.cursor+1
        name=project.workflowStep
        nodes=graph.count
        var bases=[String](),loras=[String]()
        for key in graph.keys.sorted() {
            guard let node=graph[key] as? Obj,let fields=node["inputs"] as? Obj else{continue}
            let slots=["unet_name","ckpt_name","fl2va_model","ref2va_model","lora_name","gate_file"]+(node["class_type"] as? String=="UpscaleModelLoader" ? ["model_name"]:[])
            for slot in slots {
                guard let raw=fields[slot] as? String,raw.count<512,
                      !raw.contains("://"),!raw.lowercased().contains("sk-"),
                      let file=raw.split(whereSeparator:{$0=="/" || $0=="\\"}).last.map(String.init),
                      !["","none","无"].contains(file.lowercased()) else{continue}
                if slot=="lora_name" {
                    if !loras.contains(file){loras.append(file)}
                }else if !bases.contains(file){bases.append(file)}
            }
        }
        models=bases;adapters=loras
        if let sample=PromptDelivery.fields(graph,"9"),(graph["4"] as? Obj)?["class_type"] as? String==QwenStill.node,
           (graph["9"] as? Obj)?["class_type"] as? String=="KSampler" {
            samplingSteps=sample["steps"] as? Int;seed=sample["seed"] as? Int
            routingNote=QwenStill.name+" · CFG 2 · 独立负面提示词"
        }else if let scheduler=graph["9"] as? Obj,scheduler["class_type"] as? String=="Flux2Scheduler" {
            samplingSteps=(scheduler["inputs"] as? Obj)?["steps"] as? Int
            seed=((graph["6"] as? Obj)?["inputs"] as? Obj)?["noise_seed"] as? Int
            if project.guideRecipe?.kind == .wardrobe {routingNote="人物＋服装＋局部遮罩"}
        }else if let recipe=project.guideRecipe,recipe.kind != .upscale {
            samplingSteps=8;seed=recipe.seed;routingNote="千问 Turbo · "+String(recipe.files.count)+" 张输入"
        }
        if project.api==nil,let video=graph["8"] as? Obj,
           let kind=video["class_type"] as? String,kind.hasPrefix("MiniMaxH3") {
            frames=(video["inputs"] as? Obj)?["length"] as? Int
            samplingSteps=((graph["12"] as? Obj)?["inputs"] as? Obj)?["steps"] as? Int
            seed=((graph["9"] as? Obj)?["inputs"] as? Obj)?["noise_seed"] as? Int
            if project.h3Path != nil {acceleration=H3Path.actual(graph)}
            if let route=project.shotRoute,let steps=samplingSteps {
                routingNote=steps==route.steps ? route.reason:"未发现兼容的 "+String(route.steps)+" 步加速模型，改用 "+String(steps)+" 步"
            }
            if let actual=acceleration,let preferred=project.h3Path {
                let fallback=actual != preferred ? "（"+preferred.rawValue+" 条件不符）":""
                let route=actual == .vsa ? "简单单人 · 4 步 Euler":routingNote
                routingNote=[actual.rawValue+fallback,route].compactMap{$0}.joined(separator:" · ")
            }
        }
    }
}

extension Project {
    var workflowStep:String {
        if let guideRecipe {return guideRecipe.workflow}
        if mode=="API 工作流" {return "API · "+(shots.first ?? "自定义工作流")}
        if drawingFrame && drawsMiddle {return "内置 · "+drawingName+" 中间站位帧"}
        if drawingFrame && drawsEnd {return "内置 · "+drawingName+" 目标尾帧"}
        if let motionGuides {return "内置 · H3 多参考＋\(motionGuides.frames.count) 张动作引导图"}
        if !drawingFrame && middleGuide != nil {return "内置 · H3 "+mode+"＋中间关键帧"}
        if !drawingFrame && anchorsStart {return endGuide==nil ? "内置 · H3 首帧＋多参考":"内置 · H3 首尾帧＋多参考"}
        if endGuide != nil && !drawingFrame {return mode=="参考图视频" ? "内置 · H3 多参考＋尾帧引导":(picture != nil || usesBoards ? "内置 · H3 首尾帧":"内置 · H3 尾帧引导")}
        if usesBoards {return drawingFrame ? "内置 · "+drawingName+" 分镜绘图":"内置 · H3 首帧视频"}
        if mode=="文生图" {return "内置 · "+drawingName+" 文生图"}
        if ["文生视频","首帧视频","参考图视频"].contains(mode){return "内置 · H3 "+mode}
        return mode
    }
    var workflowPlan:String {
        if let dispatchInfo {return (dispatchInfo.draw==nil ? "":drawingName+" · ")+dispatchInfo.detail}
        return usesBoards ? "内置 · "+drawingName+" 分镜绘图 → H3 "+(endGuide==nil ? "首帧视频":"首尾帧"):workflowStep
    }
    var currentCall:WorkflowCall? {
        guard receipt != nil,let last=workflowCalls?.last,last.shot==cursor+1,last.name==workflowStep else{return nil}
        return last
    }
    var renderedSteps:Int? {workflowCalls?.last(where:{$0.frames != nil})?.samplingSteps}
    func videoDate(_ index:Int)->Date? {
        workflowCalls?.last(where:{$0.shot==index+1 && $0.frames != nil})?.generatedAt
    }
    var currentVideoSteps:Int? {
        guard !drawingFrame,let call=currentCall,call.frames != nil else{return nil}
        return call.samplingSteps
    }
    var workflowLine:String {
        (flowEdition.map{FlowVersions.label($0)+" · "} ?? "")+flowDescription
    }
    private var flowDescription:String {
        if completed {
            guard let calls=workflowCalls,!calls.isEmpty else{return "历史模式 · "+(mode=="API 工作流" ? workflowStep:mode)+"（未记录调用明细）"}
            var names=[String]()
            for call in calls where !names.contains(call.name){names.append(call.name)}
            return "工作流 · "+names.joined(separator:" → ")
        }
        if cursor>=shots.count {return api==nil ? "本机合成 · Mac":"本机保存结果"}
        if let call=currentCall {
            let route=call.samplingSteps.map{" · "+String($0)+" 步"} ?? ""
            return "当前工作流 · "+call.name+route+(call.routingNote.map{" · "+$0} ?? "")
        }
        return (receipt==nil ? "待调用 · ":"核对任务 · ")+workflowStep
    }
    mutating func recordWorkflow(_ graph:Obj,delivery:PromptDelivery?=nil) {
        var call=WorkflowCall(self,graph:graph)
        call.delivery=delivery
        call.guideCopies=GuideTrace.archive(self,call)
        if let version=flowEdition,api==nil,evoLab != true {
            call.flowEdition=version
            call.submittedGraph=try? JSONSerialization.data(withJSONObject:graph,options:.sortedKeys)
        }
        if workflowCalls==nil {workflowCalls=[]}
        workflowCalls?.append(call)
    }
}
