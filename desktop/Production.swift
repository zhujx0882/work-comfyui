import Foundation
import CryptoKit

// A Client owns its cache. A new connection never inherits another gateway's names.
actor InputPool {
    private var names=[Data:String]()
    private var pending=[Data:Task<String,Error>]()
    // Background warming never fetches a cached file. Foreground use still
    // validates the remote bytes in case the worker or its inputs changed.
    func warm(_ client:Client,_ file:URL) async throws {
        let bytes=try Data(contentsOf:file)
        let key=Data(SHA256.hash(data:bytes))
        guard names[key]==nil,pending[key]==nil else{return}
        try Task.checkCancellation()
        _=try await stageBytes(client,bytes,key,nil)
    }
    func stage(_ client:Client,_ file:URL,_ report:(@Sendable (Int)->Void)?=nil)async throws->(String,Bool){
        let bytes=try Data(contentsOf:file)
        guard bytes.count<=32*1024*1024 else{throw Issue("参考图超过 32 MB")}
        let key=Data(SHA256.hash(data:bytes))
        return try await stageBytes(client,bytes,key,report)
    }
    private func stageBytes(_ client:Client,_ bytes:Data,_ key:Data,_ report:(@Sendable (Int)->Void)?)async throws->(String,Bool){
        guard bytes.count<=32*1024*1024 else{throw Issue("参考图超过 32 MB")}
        if let t=pending[key]{return (try await t.value,true)}
        let previous=names[key]
        let task=Task<String,Error>{
            if let n=previous {
                do {
                    let result=try await Recovery.shared.retry(.preflight,"复用参考图前核对原图"){
                        try await client.data("view",params:["type":"input","filename":n,"subfolder":""])
                    }
                    if result==bytes {return n}
                } catch let e as Issue where e.text.contains("HTTP 404") {
                    // The instance may have been recycled.
                }
            }
            try Task.checkCancellation()
            let uploaded=try await client.sendImage(bytes,sent:report)
            // Only retry the readback. An uncertain upload must not trigger another write.
            let echoed=try await Recovery.shared.retry(.inputRead,"参考图回读"){
                try await client.data("view",params:["type":"input","filename":uploaded,"subfolder":""])
            }
            guard echoed==bytes else{throw Issue("优云回读的参考图与上传原图不一致，本镜未提交。")}
            return uploaded
        }
        pending[key]=task
        defer{pending[key]=nil}
        let name=try await task.value
        if names.count>=256,let first=names.keys.first{names[first]=nil}
        names[key]=name
        return (name,name==previous)
    }
}

enum FilmGrade:String,Codable,CaseIterable {
    case rough="极速试片",normal="均衡",cinema="电影"
}
extension Drama {
    var grade:FilmGrade {productionGrade ?? (quick==false && !long ? .cinema:.normal)}
    func route(_ r:Reel)->String {
        if r.lastFrame != nil {
            if r.firstFrame != nil {return "H3 指定首尾帧"}
            if r.tail {return "上镜接续＋指定尾帧"}
            if !pictures(r).isEmpty {return "H3 多参考＋尾帧"}
            return boards || grade == .cinema ? drawingName+" 分镜＋H3 首尾帧":"H3 尾帧引导"
        }
        if r.firstFrame != nil{return "指定首帧"}
        if r.tail{return pictures(r).isEmpty ? "尾帧接续":"尾帧＋参考图"}
        if !pictures(r).isEmpty{return "H3 参考图"}
        if boards || grade == .cinema{return drawingName+" 分镜＋H3"}
        return "H3 文生视频"
    }
    func planSummary(_ scope:Range<Int>)->String {
        let pending=work(scope)
        return previewSchedule(pending).routeSummary(pending)
    }
}

enum H3Timing {
    static let maxFrames=360
    // The H3 conditioning nodes at 24 fps use the 17k + 5 grid. The timeline
    // excludes the alignment padding, including the last two frames at 15 s.
    static func length(_ seconds:Int)->Int {
        let count=min(15,max(5,seconds))*24
        return 5+((count-5+16)/17)*17
    }
    static func sampleKey(_ mode:String,_ seconds:Int)->String {
        mode+" · "+String(max(seconds,5))+" 秒"
    }
}
extension Reel {
    var shootSeconds:Int {max(5,(end+23)/24)}
    var usableFrames:Int {min(H3Timing.maxFrames,media?.availableFrames ?? 120)}
}
extension Catalog {
    func supportsLength(_ node:String,_ frames:Int)->Bool {
        guard let schema=nodes[node] as? Obj,let input=schema["input"] as? Obj,
              let fields=input["required"] as? Obj,let length=fields["length"] as? [Any],
              length.first as? String=="INT",let params=length.last as? Obj,
              let low=params["min"] as? Int,let high=params["max"] as? Int,let step=params["step"] as? Int,
              low>0,step>0,frames>=low,frames<=high else{return false}
        return (frames-low)%step==0
    }
    func validateDuration(_ p:Project)throws {
        guard p.api==nil,p.png != true,p.totalSeconds>5,p.shots.count==1 else{return}
        let node=p.mode=="参考图视频" ? "MiniMaxH3ReferenceToVideo":"MiniMaxH3ImageToVideo"
        let count=H3Timing.length(p.totalSeconds)
        guard p.totalSeconds<=15,p.nativeFrames==count,supportsLength(node,count) else {
            throw Issue("当前 \(node) 未确认支持 \(p.totalSeconds) 秒所需的 \(count) 帧，已停止提交，请检查节点或缩短镜头。")
        }
    }
    func frameCount(for node:String,seconds:Int)->Int {
        guard (1...4).contains(seconds),
              let schema=nodes[node] as? Obj,let input=schema["input"] as? Obj,
              let fields=input["required"] as? Obj,let length=fields["length"] as? [Any],
              length.first as? String=="INT",let params=length.last as? Obj,
              let minF=params["min"] as? Int,let maxF=params["max"] as? Int,
              let step=params["step"] as? Int,step>0,minF>0,minF<=124,maxF>=124 else{return 124}
        let frames=seconds*24+4
        guard frames>=minF,(frames-minF)%step==0,(124-frames)%step==0 else{return 124}
        return frames
    }
    var routeReport:String {
        guard let m=try? selected() else{return "当前连接没有完整的 H3 模型组合"}
        let longNodes=["MiniMaxH3ImageToVideo","MiniMaxH3ReferenceToVideo"]
        let ranges=longNodes.map{node in (10...15).filter{supportsLength(node,H3Timing.length($0))}.map(String.init).joined(separator:"、")}
        let frames=(1...4).map{frameCount(for:"MiniMaxH3ImageToVideo",seconds:$0)}.filter{$0<124}
        let refSteps=loras.contains(Self.ref8) ? "8":""
        let engines="多参考加速 · "+(refSteps.isEmpty ? "未发现专用模型":refSteps+" 步")+"，首帧加速 · "+(loras.contains(Self.first8) ? "8 步可用":"未发现 8 步模型")
        return engines+"\n首帧与文生视频 "+String(m.steps)+" 步 · "+m.base+"\n参考图 "+(shared ? "可用":"缺少模型")+" · "+(frames.isEmpty ? "默认 124 帧":"节点声明可选 "+frames.map(String.init).joined(separator:"、")+" 帧，短帧仅试片使用")+"\n节点声明可选秒数（非实测） · 文生及首帧 "+(ranges[0].isEmpty ? "待核对":ranges[0])+" · 多参考 "+(ranges[1].isEmpty ? "待核对":ranges[1])
    }
}

extension Drama {
    func estimate(_ scope:Range<Int>,_ history:[Project],_ host:String,_ rate:Double?,review:Bool=false)->String {
        var demand=[String:Int]()
        let empty=scope.filter{parts[$0].shots.isEmpty}.reduce(0){$0+plannedChapter($1).plannedCount(dynamic==true && grade != .rough)}
        let rows=work(scope)
        let scheduled=previewSchedule(rows)
        for (e,i) in rows {
            let r=scheduled.parts[e].shots[i]
            if r.job != nil {continue}
            let mode=scheduled.dispatch(e,i).sampleMode
            let steps=scheduled.shotRoute(e,i,review:review).steps
            demand[H3Timing.sampleKey(mode,r.shootSeconds)+" · "+String(steps)+" 步",default:0]+=1
        }
        var lines=[String]()
        if empty>0 {lines.append("尚未拆分的章节预计 "+String(empty)+" 镜，完成分镜后再估算费用")}
        let samples=Dictionary(grouping:history.filter{!host.isEmpty && $0.completed && $0.cloudID==host && $0.width==width && $0.shots.count==1 && $0.api==nil && $0.elapsedSeconds != nil && $0.actualH3 == .original && ($0.nativeFrames ?? 124)>=124 && $0.revision==nil},by:{job in
            let actual=job.workflowCalls?.last?.samplingSteps
            return H3Timing.sampleKey(job.dispatchInfo?.sampleMode ?? job.mode,job.totalSeconds)+" · "+String(actual ?? 0)+" 步"
        })
        for mode in demand.keys.sorted() {
            let values=(samples[mode] ?? []).sorted{$0.created>$1.created}.prefix(12).compactMap(\.elapsedSeconds).sorted()
            guard values.count>=2 else{lines.append(mode+" · 同机同画幅完整样本不足 2 镜");continue}
            let duration=(values[(values.count-1)/2]+values[values.count/2])/2 * Double(demand[mode]!)
            let cost=rate.map{String(format:" · 约 ¥%.2f（¥%.2f/小时）",duration/3600*$0,$0)} ?? ""
            lines.append(mode+String(format:" · 约 %.1f 分钟",duration/60)+cost+" · 取最近 "+String(values.count)+" 镜耗时中位数")
        }
        if !demand.isEmpty {lines.append("按原工作流样本估算待拍新镜，未折算加速收益，不含历史任务、开机、标准图、质检、返工、配音与空闲。")}
        return lines.joined(separator:"\n")
    }
}

extension Drama {
    // Keep adjacent continuity chains on the same worker. Pending receipts stay on their original host.
    func workload(_ scope:Range<Int>,workers:Int,repairing:Bool=false)->[Int] {
        var chains=[Int](),previous=false
        let waiting=Set(work(scope,repairing:repairing).map{parts[$0.0].shots[$0.1].id})
        for e in scope {
            let chapter=parts[e]
            if chapter.shots.isEmpty {
                chains.append(contentsOf:repeatElement(1,count:plannedChapter(e).plannedCount(dynamic==true && grade != .rough)))
                previous=false
            }
            for shot in chapter.shots where shot.included {
                guard waiting.contains(shot.id),shot.job==nil else{previous=false;continue}
                if previous && shot.tail {chains[chains.count-1]+=1}else{chains.append(1)}
                previous=true
            }
        }
        var loads=[Int](repeating:0,count:min(4,max(1,workers)))
        for length in chains.sorted(by:>) {
            if let i=loads.indices.min(by:{loads[$0]<loads[$1]}) {loads[i]+=length}
        }
        return loads
    }
}
