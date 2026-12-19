import AppKit
import Foundation
import AVFoundation
import Security

typealias Obj = [String:Any]
struct Issue: LocalizedError {
    let text:String
    init(_ s:String){text=s}
    var errorDescription:String?{text}
}
func obj(_ data:Data) throws -> Obj {
    guard let value = try JSONSerialization.jsonObject(with:data) as? Obj else {throw Issue("返回的数据格式不正确。")}
    return value
}
func json(_ o:Obj) throws -> Data {try JSONSerialization.data(withJSONObject:o,options:[.sortedKeys])}
extension String {
    var clean:String {trimmingCharacters(in:.whitespacesAndNewlines)}
    var normalized:String {lowercased().filter{$0.isLetter || $0.isNumber}}
}
enum Vault {
    static func query(_ key:String)->Obj {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"studio.zhijia.yun",kSecAttrAccount as String:key]
    }
    static func get(_ key:String)->String {
        var q=query(key), value:CFTypeRef?
        q[kSecReturnData as String]=true
        guard SecItemCopyMatching(q as CFDictionary,&value)==errSecSuccess, let d=value as? Data else{return ""}
        return String(decoding:d,as:UTF8.self)
    }
    static func put(_ key:String,_ text:String) throws {
        let q=query(key)
        if text.isEmpty {
            let code=SecItemDelete(q as CFDictionary)
            if code != errSecSuccess && code != errSecItemNotFound {throw Issue("钥匙串删除失败。")}
            return
        }
        var fields:Obj=[kSecValueData as String:Data(text.utf8),kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var code=SecItemUpdate(q as CFDictionary,fields as CFDictionary)
        if code==errSecItemNotFound {
            fields.merge(q){a,_ in a}
            code=SecItemAdd(fields as CFDictionary,nil)
        }
        if code != errSecSuccess {throw Issue("钥匙串保存失败，请检查本机授权。")}
    }
}
final class NoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void){completionHandler(nil)}
}
struct Client {
    let root:URL
    private let auth:String
    static let session:URLSession = {
        let c=URLSessionConfiguration.ephemeral
        c.httpCookieStorage=nil
        c.urlCredentialStorage=nil
        c.urlCache=nil
        return URLSession(configuration:c,delegate:NoRedirect(),delegateQueue:nil)
    }()
    static func endpoint(_ input:String) throws ->URL {
        guard let c=URLComponents(string:input.clean),let h=c.host?.lowercased(),!h.isEmpty,
              c.user==nil,c.password==nil,c.query==nil,c.fragment==nil,
              c.scheme=="https" || (c.scheme=="http" && ["localhost","127.0.0.1","[::1]"].contains(h)),
              let url=c.url else { throw Issue("请填优云分配的 HTTPS 网关根地址，或本机隧道地址。不要附加密码、令牌或查询参数。") }
        return url.standardized
    }
    init(_ address:String,_ pass:String) throws {
        root=try Self.endpoint(address)
        auth=pass.isEmpty ? "" : "Basic "+Data(("yanhuo:"+pass).utf8).base64EncodedString()
    }
    init(deepSeek:String) throws {
        guard !deepSeek.clean.isEmpty else {throw Issue("请在连接设置里单独保存 DeepSeek 密钥，或直接手填分镜。")}
        root=URL(string:"https://api.deepseek.com")!
        auth="Bearer "+deepSeek.clean
    }
    func data(_ path:String,body:Data?=nil,mime:String="application/json",params:[String:String]=[:]) async throws ->Data {
        var u=URLComponents(url:root.appendingPathComponent(path),resolvingAgainstBaseURL:false)!
        if !params.isEmpty {u.queryItems=params.map{URLQueryItem(name:$0.key,value:$0.value)}}
        guard let url=u.url else {throw Issue("请求地址错误。")}
        var r=URLRequest(url:url,timeoutInterval:path=="system_stats" ? 40 : (path.hasPrefix("object_info/") ? 45 : 150))
        if !auth.isEmpty {r.setValue(auth,forHTTPHeaderField:"Authorization")}
        if let body {r.httpMethod="POST";r.httpBody=body;r.setValue(mime,forHTTPHeaderField:"Content-Type")}
        let (d,res)=try await Self.session.data(for:r)
        guard let http=res as? HTTPURLResponse else{throw Issue("未收到服务响应。")}
        switch http.statusCode {
        case 200...299:return d
        case 401,403:throw Issue(root.host=="api.deepseek.com" ? "DeepSeek 拒绝访问，请检查密钥。" : "网关鉴权失败，请使用烟火AI网关密码，勿用 SSH 密码。")
        case 400,422:
            let fields=(try? obj(d))?["node_errors"] as? Obj
            throw Issue("服务拒绝请求，请检查模型和参数。节点 "+(fields?.keys.sorted().joined(separator:", ") ?? "未知"))
        default:throw Issue("服务返回 HTTP \(http.statusCode)，请核对地址、服务状态与余额。")
        }
    }
    func get(_ path:String) async throws ->Obj {try obj(await data(path))}
    func upload(_ file:URL) async throws ->String {
        let raw=try Data(contentsOf:file)
        guard raw.count<=32*1024*1024,raw.starts(with:[137,80,78,71]) || raw.starts(with:[255,216,255]) else{throw Issue("首帧需使用 32MB 以内的 PNG 或 JPEG。")}
        let b=UUID().uuidString, name="studio-"+UUID().uuidString+(raw.first==137 ? ".png" : ".jpg")
        var d=Data("--\(b)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
        d.append(raw);d.append(Data("\r\n--\(b)--\r\n".utf8))
        let response=try obj(await data("upload/image",body:d,mime:"multipart/form-data; boundary="+b))
        guard let s=response["name"] as? String,s==name else{throw Issue("图像上传结果不匹配，请检查网关。")}
        return s
    }
    func plan(_ prompt:String,_ count:Int,_ model:String,seconds:Int) async throws ->[String] {
        let rules="你是短片导演。把需求分成恰好 \(count) 镜，总长 \(seconds) 秒，末镜 \(seconds-(count-1)*5) 秒，其他镜各 5 秒。保持人物、服装、方向和光线连续，讲清景别、动作与运镜。仅输出 JSON 对象，shots 是 \(count) 个非空字符串的数组，每项是简洁英文视频提示词。不要链接、代码或其他字段。"
        let body:Obj=["model":model,"messages":[["role":"system","content":rules],["role":"user","content":prompt]],"response_format":["type":"json_object"],"stream":false]
        let out=try obj(await data("chat/completions",body:json(body)))
        guard let choices=out["choices"] as? [Obj],let m=choices.first?["message"] as? Obj,let content=m["content"] as? String,
              let shots=try obj(Data(content.utf8))["shots"] as? [String],shots.count==count,shots.allSatisfy({!$0.clean.isEmpty && $0.count<3800 && !$0.contains("://") && !$0.contains("sk-")}) else {throw Issue("分镜数量或内容不符合要求，已保留原稿。")}
        return shots
    }
}
extension Client {
    // Only safe, read-only probes may be retried. Never replay prompt submissions.
    func inspect(_ path:String) async throws ->Data {
        do {return try await data(path)}
        catch let e as URLError where [.timedOut,.networkConnectionLost,.cannotConnectToHost].contains(e.code) {
            try await Task.sleep(nanoseconds:800_000_000)
            return try await data(path)
        }
    }
    func catalog(_ types:Set<String>) async throws ->Catalog {
        guard types.count<=600 else{throw Issue("节点类型超过 600 个。")}
        // For plugins with a slash in their class name the single-node route cannot be used.
        if types.contains(where:{$0.isEmpty || $0.contains("/") || $0=="." || $0==".."}) {
            return Catalog(nodes:try await get("object_info"))
        }
        var result=Obj()
        let sorted=types.sorted()
        for start in stride(from:0,to:sorted.count,by:4) {
            let batch=sorted[start..<min(start+4,sorted.count)]
            let parts=try await withThrowingTaskGroup(of:Data.self) { group -> [Data] in
                for name in batch {
                    group.addTask {try await self.inspect("object_info/"+name)}
                }
                var rows=[Data]()
                for try await row in group {rows.append(row)}
                return rows
            }
            for d in parts {result.merge(try obj(d)){old,_ in old}}
        }
        return Catalog(nodes:result)
    }
}
struct Catalog {
    static let h3:Set<String> = ["UNETLoader","CLIPLoader","VAELoader","LoraLoaderModelOnly",
        "MiniMaxH3SigmaShift","MiniMaxH3ImageToVideo","MiniMaxH3ReferenceToVideo","LoadImage",
        "RandomNoise","BasicGuider","KSamplerSelect","BasicScheduler","SamplerCustomAdvanced",
        "VAEDecode","VAEDecodeAudio","CreateVideo","SaveVideo"]

    let nodes:Obj
    func choices(_ node:String,_ slot:String) ->[String] {
        guard let inputs=(nodes[node] as? Obj)?["input"] as? Obj,let fields=inputs["required"] as? Obj,let schema=fields[slot] as? [Any] else{return []}
        return (schema.first as? [String]) ?? ((schema.last as? Obj)?["options"] as? [String]) ?? []
    }
    var unets:[String]{choices("UNETLoader","unet_name")}
    var loras:[String]{choices("LoraLoaderModelOnly","lora_name")}
    var shared:Bool {unets.contains{$0.normalized.contains("ref2va")}}
    func selected() throws ->Models {
        func find(_ list:[String],_ description:String,_ tokens:[[String]])throws -> String {
            for group in tokens {
                if let m=list.sorted().first(where:{s in group.allSatisfy{s.normalized.contains($0)}}){return m}
            }
            throw Issue("未发现"+description+"，请核对镜像版本、模型盘或改用自定义 API 工作流。")
        }
        let vae=choices("VAELoader","vae_name")
        let base=try find(unets.filter{!$0.normalized.contains("ref2va")},"H3 视频底模",[["cobijada","h3"],["cobijada"],["h3","fl2va","int8"],["h3","fastvideo","4step"]])
        let clip=try find(choices("CLIPLoader","clip_name"),"H3 文本编码器",[["qwen3","h3","int8"],["qwen3","h3"]])
        let video=try find(vae,"H3 视频 VAE",[["h3","video","vae","int8"],["h3","video","vae"]])
        let audio=try find(vae,"H3 音频 VAE",[["h3","audio","vae"]])
        let turbo=base.normalized.contains("4step") ? nil : try? find(loras,"四步 LoRA",[["fl2v","turbo","4"],["h3","dmad","4"],["h3","lightx2v","4"]])
        return Models(base:base,clip:clip,video:video,audio:audio,turbo:turbo)
    }
    func validate(_ graph:Obj)throws {
        guard !graph.isEmpty,graph.count<=600 else{throw Issue("请导入 ComfyUI 导出的 API 格式工作流。")}
        for (id,v) in graph {
            guard let n=v as? Obj,let type=n["class_type"] as? String,let fields=n["inputs"] as? Obj else{throw Issue("请选择 API 格式 JSON，普通画布 JSON 需要先导出为 API 格式。")}
            guard let def=nodes[type] as? Obj else{throw Issue("云端缺少节点 "+type)}
            let req=((def["input"] as? Obj)?["required"] as? Obj) ?? [:]
            for k in req.keys {
                guard let value=fields[k] else {throw Issue("#\(id) \(type) 缺少参数 \(k)")}
                let options=choices(type,k)
                if let s=value as? String,!options.isEmpty,!options.contains(s),k != "image" {throw Issue("#\(id) \(type) 未提供选项 \(s.prefix(100))")}
            }
        }
    }
}
struct Models {
    var base,clip,video,audio:String
    var turbo:String?
    var steps:Int {turbo != nil || base.normalized.contains("4step") ? 4 : 20}
    func graph(_ text:String,_ width:Int,image:String?,seed:Int,ref:Bool=false)->Obj {
        var g=Obj()
        func node(_ id:String,_ type:String,_ inputs:Obj){g[id]=["class_type":type,"inputs":inputs] as Obj}
        func link(_ id:String,_ i:Int=0)->[Any]{[id,i]}
        node("1","UNETLoader",["unet_name":base,"weight_dtype":"default"])
        node("2","CLIPLoader",["clip_name":clip,"type":"minimax","device":"default"])
        node("3","VAELoader",["vae_name":video])
        node("4","VAELoader",["vae_name":audio])
        if let turbo {node("5","LoraLoaderModelOnly",["model":link("1"),"lora_name":turbo,"strength_model":1.0])}
        node("6","MiniMaxH3SigmaShift",["model":link(turbo==nil ? "1":"5"),"shift_video":12.0,"shift_audio":3.0])
        var inputs:Obj=["clip":link("2"),"vae":link("3"),"prompt":"integrated_multimodal_description: "+text+"\nsound_effects: natural location sound, no speech, no music","width":width==720 ? 736:width,"height":width==720 ? 1280:(width==1280 ? 736:480),"length":124]
        if let image {
            node("7","LoadImage",["image":image])
            inputs[ref ? "ref_images.ref_image_1":"first_frame"]=link("7")
        }
        if ref {inputs["ref_image_size"]="match"; inputs["audio_vae"]=link("4")}
        node("8",ref ? "MiniMaxH3ReferenceToVideo":"MiniMaxH3ImageToVideo",inputs)
        node("9","RandomNoise",["noise_seed":seed])
        node("10","BasicGuider",["model":link("6"),"conditioning":link("8")])
        node("11","KSamplerSelect",["sampler_name":"res_multistep"])
        node("12","BasicScheduler",["model":link("6"),"scheduler":"simple","steps":steps,"denoise":1.0])
        node("13","SamplerCustomAdvanced",["noise":link("9"),"guider":link("10"),"sampler":link("11"),"sigmas":link("12"),"latent_image":link("8",1)])
        node("14","VAEDecode",["samples":link("13"),"vae":link("3")])
        node("15","VAEDecodeAudio",["samples":link("13"),"vae":link("4")])
        node("16","CreateVideo",["images":link("14"),"fps":24.0,"audio":link("15")])
        node("17","SaveVideo",["video":link("16"),"filename_prefix":"Zhijia/Shot_\(seed)","format":"mp4","codec":"h264"])
        return g
    }
}

struct Project:Codable,Identifiable {
    var id=UUID()
    var created=Date()
    var address:String
    var shots:[String]
    var width:Int
    var seconds:Int?
    var totalSeconds:Int {seconds ?? shots.count*5}
    var png:Bool?
    var formatLabel:String {api != nil ? "原工作流尺寸":(width==720 ? "720 × 1280 竖屏":(width==1280 ? "1280 × 720 横屏":"864 × 480 试片"))}
    var mode:String
    var picture:String?
    var remoteImage:String?
    var cursor=0
    var receipt:String?
    var completed=false
    var status="准备就绪"
    var api:Data?
    var cloudID:String?
    var stages:String?
    var prefix:String {String(id.uuidString.prefix(8))}
    var folder:URL { Self.library.appendingPathComponent(id.uuidString,isDirectory:true) }
    #if TESTING
    static var library=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    #else
    static var library:URL { FileManager.default.urls(for:.moviesDirectory,in:.userDomainMask)[0].appendingPathComponent("智驾作品",isDirectory:true) }
    #endif
    var file:URL {folder.appendingPathComponent("project.json")}
    var finalURL:URL {folder.appendingPathComponent(png==true ? "成图.png":"成片.mp4")}
    func clip(_ index:Int)->URL {folder.appendingPathComponent(String(format:png==true ? "%03d.png":"%03d.mp4",index+1))}
    func save()throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(self).write(to:file,options:.atomic)
    }
    static func read()->[Project]{
        let files=(try? FileManager.default.contentsOfDirectory(at:library,includingPropertiesForKeys:nil)) ?? []
        return files.compactMap{folder -> Project? in
            guard let d=try? Data(contentsOf:folder.appendingPathComponent("project.json")),let p=try? JSONDecoder().decode(Project.self,from:d),p.id.uuidString==folder.lastPathComponent,
                  !p.shots.isEmpty,p.cursor>=0,p.cursor<=p.shots.count,[864,1280,720].contains(p.width) else{return nil}
            return p
        }.sorted{$0.created>$1.created}
    }
}
enum Film {
    static func assemble(_ clips:[URL],width:Int,seconds:Int?=nil,destination:URL) async throws {
        let composition=AVMutableComposition()
        guard !clips.isEmpty,let video=composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw Issue("无法建立视频轨。")}
        let audio=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid)
        let size=CGSize(width:width,height:width==720 ? 1280:(width==1280 ? 720 : 480))
        var cursor=CMTime.zero, instructions=[AVMutableVideoCompositionInstruction]()
        let total=seconds ?? clips.count*5
        guard total>5*(clips.count-1),total<=5*clips.count else{throw Issue("目标秒数与镜头数量不符。")}
        for (index,url) in clips.enumerated() {
            let asset=AVURLAsset(url:url)
            guard let v=try await asset.loadTracks(withMediaType:.video).first else{throw Issue("视频无法解码。")}
            let length=CMTime(value:Int64(min(5,total-index*5)),timescale:1)
            let range=try await v.load(.timeRange)
            guard CMTimeCompare(range.duration,length)>=0 else{throw Issue("镜头不足 5 秒，已保留原片。")}
            try video.insertTimeRange(CMTimeRange(start:range.start,duration:length),of:v,at:cursor)
            if let a=try await asset.loadTracks(withMediaType:.audio).first {
                let ar=try await a.load(.timeRange)
                try audio?.insertTimeRange(CMTimeRange(start:ar.start,duration:CMTimeMinimum(length,ar.duration)),of:a,at:cursor)
            }
            let source=try await v.load(.naturalSize)
            let scale=max(size.width/source.width,size.height/source.height)
            let layer=AVMutableVideoCompositionLayerInstruction(assetTrack:video)
            layer.setTransform(CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:(size.width-source.width*scale)/2,ty:(size.height-source.height*scale)/2),at:cursor)
            let item=AVMutableVideoCompositionInstruction()
            item.timeRange=CMTimeRange(start:cursor,duration:length)
            item.layerInstructions=[layer];instructions.append(item)
            cursor=CMTimeAdd(cursor,length)
        }
        let config=AVMutableVideoComposition()
        config.renderSize=size;config.frameDuration=CMTime(value:1,timescale:24);config.instructions=instructions
        guard let export=AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetHighestQuality) else{throw Issue("无法创建本地合成任务。")}
        export.videoComposition=config
        let tmp=destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".mp4")
        defer {try? FileManager.default.removeItem(at:tmp)}
        try await export.export(to:tmp,as:.mp4)
        let duration=try await AVURLAsset(url:tmp).load(.duration)
        guard abs(duration.seconds-cursor.seconds)<0.08 else{throw Issue("导出的时长不正确。")}
        try FileManager.default.moveItem(at:tmp,to:destination)
    }
}
extension Client {
    func submit(_ graph:Obj, id:String) async throws -> String {
        let response=try obj(await data("prompt",body:json(["prompt":graph,"client_id":id,"prompt_id":id])))
        guard let s=response["prompt_id"] as? String,UUID(uuidString:s) != nil else{throw Issue("未收到明确回执，请用记录查询，勿重复提交。")}
        return s
    }
    func result(_ id:String,png:Bool=false) async throws ->Obj? {
        guard UUID(uuidString:id) != nil else{throw Issue("任务编号不正确。")}
        let history=try await get("history/"+id)
        guard let job=history[id] as? Obj else{return nil}
        let status=job["status"] as? Obj
        if status?["status_str"] as? String=="error"{throw Issue("云端明确返回了失败。请检查节点或显存后再重做该镜头。")}
        guard let outputs=job["outputs"] as? Obj else{return nil}
        for case let row as Obj in outputs.values {
            for key in ["images","gifs","videos"] {
                if let files=row[key] as? [Obj],let file=files.first(where:{ f in
                    guard let name=f["filename"] as? String else{return false}
                    return name.lowercased().hasSuffix(png ? ".png":".mp4") && !name.contains("/") && !name.contains("\\") && (f["type"] as? String ?? "output")=="output"
                }) {return file}
            }
        }
        if status?["completed"] as? Bool==true {throw Issue("任务已完成但没有预期格式的输出，请检查保存节点。")}
        return nil
    }
    func queued(_ id:String) async throws -> Bool {
        let q=try await get("queue")
        return ["queue_running","queue_pending"].contains{ k in
            (q[k] as? [[Any]] ?? []).contains{$0.count>1 && $0[1] as? String==id}
        }
    }
    func fetch(_ out:Obj,to url:URL) async throws {
        guard let name=out["filename"] as? String else{throw Issue("结果中缺少文件名。")}
        let d=try await data("view",params:["filename":name,"subfolder":out["subfolder"] as? String ?? "","type":"output"])
        if url.pathExtension=="png" {
            guard d.starts(with:[137,80,78,71,13,10,26,10]),let image=NSBitmapImageRep(data:d),image.pixelsWide>0 else{throw Issue("无法读取 PNG 输出。")}
        }else if d.count<=12 || d[4..<8] != Data("ftyp".utf8) {throw Issue("下载结果不是 MP4，请检查网关。")}
        try d.write(to:url,options:.atomic)
    }
}
