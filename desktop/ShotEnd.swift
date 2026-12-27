import SwiftUI
import UniformTypeIdentifiers

// H3 rounds the generated length up. The editor's out point is exclusive.
struct EndGuide:Codable,Equatable {
    static let node="MiniMaxH3AddGuide"
    let file:URL
    let index:Int
    func validate(_ cat:Catalog,frames:Int,opening:Bool=false)throws {
        guard (opening ? index==0:index>0),index<frames else{throw Issue("尾帧位置超过本镜可生成长度，请检查出点。")}
        guard let def=cat.nodes[Self.node] as? Obj,let input=def["input"] as? Obj,
              let req=input["required"] as? Obj,let opt=input["optional"] as? Obj,
              req["frame_idx"] != nil,req["positive"] != nil,req["latent"] != nil,
              opt["image"] != nil,opt["vae"] != nil else{throw Issue("当前工作流缺少 H3 首尾帧引导节点。请升级云端，或关闭自动调度并清除目标尾帧。")}
    }
    func apply(_ g:inout Obj,remote:String?,frames:Int,opening:Bool=false,middle:Bool=false,slot:Int?=nil)throws {
        guard (opening ? index==0:index>0),index<frames,let remote,!remote.clean.isEmpty,
              var guider=g["10"] as? Obj,guider["class_type"] as? String=="BasicGuider",
              var args=guider["inputs"] as? Obj,let input=args["conditioning"] as? [Any] else{throw Issue("无法绑定本镜引导帧，请检查图片和出点。")}
        let port=slot ?? (opening ? 86:middle ? 90:88)
        let loader=String(port),node=String(port+1)
        guard g[node]==nil,g[loader]==nil else{throw Issue("引导帧节点重复，未提交视频")}
        g[loader]=["class_type":"LoadImage","inputs":["image":remote]] as Obj
        let guide:Obj=["positive":input,"latent":["8",1],"frame_idx":index,"image":[loader,0] as [Any],"vae":["3",0]]
        g[node]=["class_type":Self.node,"inputs":guide] as Obj
        args["conditioning"]=[node,0] as [Any]
        guider["inputs"]=args;g["10"]=guider
    }
}

struct EndGuidePicker:View {
    @ObservedObject var d:Director
    @ObservedObject var s:Studio
    @Binding var r:Reel
    let e:Int,i:Int
    private var next:Reel? {d.book.parts[e].shots.dropFirst(i+1).first{$0.included}}
    private var nextBoards:[GuideRecord] {
        guard let next else{return []}
        return (d.book.guides ?? []).filter{$0.recipe.kind == .board && $0.recipe.target==next.id && d.book.usableGuide($0,for:next)}
    }
    private func set(_ url:URL) {
        s.perform(stage:"尾帧质检"){d.stop=false;try await d.bindFrame(s,url,e,i,.last)}
    }
    var body:some View {
        VStack(alignment:.leading){
            if r.frames>2 {
                HStack {
                    Button("指定中间关键帧…"){
                        let panel=NSOpenPanel();panel.allowedContentTypes=[.png,.jpeg]
                        if panel.runModal() == .OK,let url=panel.url {
                            s.perform(stage:"中间帧质检"){d.stop=false;try await d.bindFrame(s,url,e,i,.middle)}
                        }
                    }
                    if let mid=r.middleGuide {
                        GalleryImage(file:ExhibitAsset(url:mid.file,label:"中间关键帧"),pixels:240,fit:true).frame(width:96,height:54).clipped()
                        Stepper(String(format:"生成第 %.2f 秒",Double(mid.index)/24),value:Binding(get:{max(r.start+1,min(mid.index,r.end-2))},set:{r.middleGuide=EndGuide(file:mid.file,index:$0)}),in:(r.start+1)...(r.end-2))
                        Button("清除"){r.middleGuide=nil}
                    }else{Text("可选 · 用一张完整画面引导入场或交接瞬间").font(.caption)}
                }
            }else if r.middleGuide != nil {Button("清除超出范围的中间关键帧"){r.middleGuide=nil}}
            HStack {
            Button("指定尾帧…") {
                let panel=NSOpenPanel();panel.allowedContentTypes=[.png,.jpeg]
                if panel.runModal() == .OK,let url=panel.url {set(url)}
            }
            if let next,let frame=next.firstFrame {
                Button("用下一镜首帧"){set(frame)}
            }
            let boards=nextBoards
            if !boards.isEmpty {
                Menu("用下一镜预演图") {
                    ForEach(boards.reversed()){record in
                        if let file=record.image {
                            Button(record.recipe.title+" · "+String(record.recipe.seed)){set(file)}
                        }
                    }
                }.fixedSize()
            }
            if let url=r.lastFrame {
                GalleryImage(file:ExhibitAsset(url:url,label:"目标尾帧"),pixels:240,fit:true).frame(width:120,height:68).clipped()
                Button("清除尾帧"){r.lastFrame=nil}
                Text("引导第 \(r.end) 帧的构图和动作，保留此出点。").font(.caption)
            }else{
                Text("可选 · 约束镜头结束时的位置和姿态").font(.caption).foregroundStyle(.secondary)
            }
            }
        }.disabled(r.job != nil)
    }
}

// Repair anchors live on this attempt, never on the shared cast or another shot.
// They use conditioning ports, independently of the nine ref_images inputs.
struct MotionGuides:Codable,Equatable {
    let frames:[EndGuide]
    let cutEnd:Int
    var seals:[String:String]?
    static let ports=[86,90,92,94,88]
    var ports:[Int] { Array(Self.ports.prefix(max(0,frames.count-1)))+[88] }
    var indices:[Int] {frames.map(\.index)}
    static func validIndices(_ values:[Int],end:Int)->Bool {
        guard end>2,(3...5).contains(values.count),values.first==0,values.last==end-1,
              values.allSatisfy({(0..<end).contains($0)}) else{return false}
        return zip(values,values.dropFirst()).allSatisfy{$1-$0>=6}
    }
    func validate(_ length:Int)throws {
        guard cutEnd<=length,Self.validIndices(indices,end:cutEnd),
              Set(frames.map(\.file)).count==frames.count else {
            throw Issue.shot("动作引导帧数量、时序或图片重复，请重新检查原镜时长")
        }
    }
    func apply(_ graph:inout Obj,files:[String],length:Int)throws {
        try validate(length)
        guard files.count==frames.count,Set(files).count==files.count,
              let encoder=graph["8"] as? Obj,encoder["class_type"] as? String=="MiniMaxH3ReferenceToVideo",
              let input=encoder["inputs"] as? Obj,input["length"] as? Int==length else{
            throw Issue.shot("动作引导图上传不完整，或 H3 时长与定稿不符")
        }
        for i in frames.indices {
            try frames[i].apply(&graph,remote:files[i],frames:length,opening:i==0,slot:ports[i])
        }
    }
}

extension Project {
    func checkMotionPlan()throws {
        guard let plan=motionGuides else{return}
        try plan.validate(nativeFrames ?? 124)
        guard mode=="参考图视频",api==nil,png != true,shots.count==1,!usesBoards,
              !anchorsStart,middleGuide==nil,endGuide==nil,(1...9).contains(h3Count),
              h3Writing?.end==nil || h3Writing?.end==plan.cutEnd,
              plan.seals?.count==plan.frames.count,Set(plan.seals?.values.map{$0} ?? []).count==plan.frames.count,
              plan.frames.allSatisfy({plan.seals?[$0.file.path] != nil}) else{
            throw Issue.shot("动作引导帧与镜头时长、参考图或手动设置冲突，未提交视频")
        }
    }
}
