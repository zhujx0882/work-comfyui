import AppKit
import Foundation
import AVFoundation
import Security

typealias Obj = [String:Any]
struct Issue: LocalizedError {
    let text:String
    private(set) var isolatedAsset=false
    private(set) var isolatedShot=false
    // Only a completed batch with isolated, saved shot holds can yield to the
    // user's waiting redraws. An arbitrary cloud failure is never a summary.
    private(set) var deferredBatch:UUID?
    private(set) var priorReceipts:Set<String>?
    static func deferred(_ text:String,project:UUID,priorReceipts:Set<String>?=nil)->Issue {
        var summary=Issue(text)
        summary.deferredBatch=project
        summary.priorReceipts=priorReceipts
        return summary
    }
    static func shot(_ text:String)->Issue {
        var problem=Issue(text)
        problem.isolatedShot=true
        return problem
    }
    init(_ s:String){text=s}
    static func asset(_ text:String)->Issue {
        var issue=Issue(text)
        issue.isolatedAsset=true
        return issue
    }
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
    static let service="studio.zhijia.yun"
    private static let lock=NSRecursiveLock()
    nonisolated(unsafe) static var folder:URL?
    nonisolated(unsafe) static var legacyReader:((String)->String?)? = { keychainGet($0) }
    nonisolated(unsafe) private static var tried:Set<String>=[]
    private struct State:Codable {var items:[String:String]=[:]; var settled:[String]=[]}
    private static var base:URL {
        folder ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("智驾AI/Vault",isDirectory:true)
    }
    private static var file:URL { base.appendingPathComponent("secrets.json") }
    static func query(_ key:String)->Obj {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:key]
    }
    private static func keychainGet(_ key:String)->String? {
        var q=query(key), value:CFTypeRef?
        q[kSecReturnData as String]=true
        let code=SecItemCopyMatching(q as CFDictionary,&value)
        if code==errSecSuccess,let d=value as? Data {return String(decoding:d,as:UTF8.self)}
        if code==errSecItemNotFound {return ""}
        return nil
    }
    private static func write(_ state:State) throws {
        let fm=FileManager.default
        try fm.createDirectory(at:base,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:base.path)
        let data=try JSONEncoder().encode(state)
        let tmp=base.appendingPathComponent(".secrets.\(UUID().uuidString)")
        try data.write(to:tmp)
        defer{try? fm.removeItem(at:tmp)}
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:tmp.path)
        if fm.fileExists(atPath:file.path) {
            _=try fm.replaceItemAt(file,withItemAt:tmp)
        } else {
            try fm.moveItem(at:tmp,to:file)
        }
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        var url=file
        var values=URLResourceValues()
        values.isExcludedFromBackup=true
        try? url.setResourceValues(values)
    }
    private static func readState()->State {
        if let data=try? Data(contentsOf:file),let state=try? JSONDecoder().decode(State.self,from:data) {return state}
        return State()
    }
    private static func settle(_ state:inout State,_ key:String) {if !state.settled.contains(key){state.settled.append(key)}}
    static func get(_ key:String)->String {
        lock.lock(); defer{lock.unlock()}
        var state=readState()
        if let value=state.items[key] {return value}
        if state.settled.contains(key) || tried.contains(key) {return ""}
        tried.insert(key)
        guard let old=legacyReader?(key) else {return ""}
        settle(&state,key)
        if !old.isEmpty {state.items[key]=old}
        try? write(state)
        return old
    }
    static func put(_ key:String,_ text:String) throws {
        lock.lock(); defer{lock.unlock()}
        var state=readState()
        settle(&state,key)
        if text.isEmpty {
            state.items.removeValue(forKey:key)
            do {try write(state)} catch {throw Issue("本机凭据保存失败，请检查“Application Support/智驾AI/Vault”目录权限。")}
            var q=query(key)
            q[kSecUseAuthenticationUI as String]=kSecUseAuthenticationUIFail
            SecItemDelete(q as CFDictionary)
            return
        }
        state.items[key]=text
        do {try write(state)} catch {throw Issue("本机凭据保存失败，请检查“Application Support/智驾AI/Vault”目录权限。")}
    }
    static func resetForTests(folder:URL,legacy:((String)->String?)?) {
        lock.lock(); defer{lock.unlock()}
        self.folder=folder
        self.legacyReader=legacy
        tried=[]
    }
}
final class NoRedirect:NSObject,URLSessionTaskDelegate {
    let sent:(@Sendable (Int)->Void)?
    init(sent:(@Sendable (Int)->Void)?=nil){self.sent=sent;super.init()}
    func urlSession(_ session:URLSession,task:URLSessionTask,didSendBodyData bytesSent:Int64,totalBytesSent:Int64,totalBytesExpectedToSend:Int64){
        guard totalBytesExpectedToSend>0 else{return}
        sent?(min(100,Int(100*totalBytesSent/totalBytesExpectedToSend)))
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void){completionHandler(nil)}
}
enum Storyboard {
    static let maxSeconds=600
    static let maxShots=maxSeconds/5
    static let batchSize=20
}
struct WriterUnavailable:LocalizedError {
    let code:Int
    var errorDescription:String? {"写作服务暂不可用（HTTP \(code)）"}
}
struct Client {
    let root:URL
    let inputs=InputPool()
    private let auth:String
    static let session=makeSession(local:false)
    static let loopback=makeSession(local:true)
    private static func makeSession(local:Bool)->URLSession {
        let c=URLSessionConfiguration.ephemeral
        if local {c.connectionProxyDictionary=[:]}
        else {c.proxyConfigurations=[DirectNetwork.shared.config]}
        c.httpCookieStorage=nil
        c.urlCredentialStorage=nil
        c.urlCache=nil
        return URLSession(configuration:c,delegate:NoRedirect(),delegateQueue:nil)
    }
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
    func data(_ path:String,body:Data?=nil,mime:String="application/json",params:[String:String]=[:],sent:(@Sendable (Int)->Void)?=nil) async throws ->Data {
        var u=URLComponents(url:root.appendingPathComponent(path),resolvingAgainstBaseURL:false)!
        if !params.isEmpty {u.queryItems=params.map{URLQueryItem(name:$0.key,value:$0.value)}}
        if path.hasPrefix("userdata/workflows/") {
            let file=String(path.dropFirst("userdata/".count))
            guard body==nil,let encoded=file.addingPercentEncoding(withAllowedCharacters:.alphanumerics),
                  let base=URLComponents(url:root.appendingPathComponent("userdata"),resolvingAgainstBaseURL:false) else{throw Issue("工作流路径无效")}
            u.percentEncodedPath=base.percentEncodedPath+"/"+encoded
        }
        guard let url=u.url else {throw Issue("请求地址错误。")}
        var r=URLRequest(url:url,timeoutInterval:path=="models" ? 15 : path=="system_stats" ? 40 : (path.hasPrefix("object_info/") ? 45 : 150))
        if !auth.isEmpty {r.setValue(auth,forHTTPHeaderField:"Authorization")}
        if let body {r.httpMethod="POST";r.httpBody=body;r.setValue(mime,forHTTPHeaderField:"Content-Type")}
        let local=["localhost","127.0.0.1","[::1]","::1"].contains(url.host?.lowercased() ?? "")
        let (d,res)=try await (local ? Self.loopback:Self.session).data(for:r,delegate:sent.map{NoRedirect(sent:$0)})
        guard let http=res as? HTTPURLResponse else{throw Issue("未收到服务响应。")}
        switch http.statusCode {
        case 200...299:return d
        case 401,403:throw Issue(root.host=="api.deepseek.com" ? "DeepSeek 拒绝访问，请检查密钥。" : "网关鉴权失败，请使用烟火AI网关密码，勿用 SSH 密码。")
        case 400,422:
            let fields=(try? obj(d))?["node_errors"] as? Obj
            throw Issue("服务拒绝请求，请检查模型和参数。节点 "+(fields?.keys.sorted().joined(separator:", ") ?? "未知"))
        case 429,500,502,503,504:
            if path=="chat/completions" {throw WriterUnavailable(code:http.statusCode)}
            fallthrough
        default:throw Issue("服务返回 HTTP \(http.statusCode)，请核对地址、服务状态与余额。")
        }
    }
    func get(_ path:String) async throws ->Obj {try obj(await data(path))}
    func upload(_ file:URL,sent:(@Sendable (Int)->Void)?=nil) async throws ->String {
        try await sendImage(Data(contentsOf:file),sent:sent)
    }
    func sendImage(_ raw:Data,sent:(@Sendable (Int)->Void)?=nil) async throws->String {
        guard raw.count<=32*1024*1024,raw.starts(with:[137,80,78,71]) || raw.starts(with:[255,216,255]) else{throw Issue("首帧需使用 32MB 以内的 PNG 或 JPEG。")}
        let b=UUID().uuidString, name="studio-"+UUID().uuidString+(raw.first==137 ? ".png" : ".jpg")
        var d=Data("--\(b)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
        d.append(raw);d.append(Data("\r\n--\(b)--\r\n".utf8))
        let response=try obj(await data("upload/image",body:d,mime:"multipart/form-data; boundary="+b,sent:sent))
        guard let s=response["name"] as? String,s==name else{throw Issue("图像上传结果不匹配，请检查网关。")}
        return s
    }
    @MainActor
    func plan(_ prompt:String,_ count:Int,_ model:String,seconds:Int,paired:Bool=false,
              progress:(Int,Int)->Void = {_,_ in}) async throws ->[String] {
        guard (1...Storyboard.maxSeconds).contains(seconds),count==(seconds+4)/5 else {
            throw Issue("分镜总时长或镜头数量不符。")
        }
        var result=[String]()
        while result.count<count {
            try Task.checkCancellation()
            let first=result.count+1, last=min(count,result.count+Storyboard.batchSize)
            let number=last-first+1
            progress(first,last)
            let schema=paired ? "每项为对象，包含 frame 和 motion 两个非空英文字符串。frame 是独立的静态首帧绘图描述，重复人物外观、服装、环境、构图与光线，不写运镜。motion 是从该首帧开始的主体动作与运镜。" : "每项是简洁英文视频提示词。"
            let rules="你是短片导演。全片共 \(count) 镜，总长 \(seconds) 秒。仅全片最后一镜为 \(seconds-(count-1)*5) 秒，其他镜各 5 秒。本次只写第 \(first) 至 \(last) 镜，恰好 \(number) 镜。按全片进度推进剧情，不重复前文，结局留到全片末尾。保持人物、服装、方向和光线连续，讲清景别、动作与运镜。仅输出 JSON 对象，shots 是 \(number) 项的数组。\(schema)不要链接、代码或其他字段。"
            var request=prompt
            if let opening=result.first {
                request+="\n人物与风格参考（首镜）\n"+opening+"\n接续以下两镜的动作\n"+result.suffix(2).joined(separator:"\n")
            }
            let part=try await planBatch(request,number,model,rules:rules,paired:paired)
            result.append(contentsOf:part)
        }
        return result
    }
    private func planBatch(_ prompt:String,_ count:Int,_ model:String,rules:String,paired:Bool) async throws ->[String] {
        let body:Obj=["model":model,"messages":[["role":"system","content":rules],["role":"user","content":prompt]],"response_format":["type":"json_object"],"stream":false]
        let out=try obj(await data("chat/completions",body:json(body)))
        guard let choices=out["choices"] as? [Obj],let m=choices.first?["message"] as? Obj,let content=m["content"] as? String,
              choices.first?["finish_reason"] as? String != "length",
              let entries=try obj(Data(content.utf8))["shots"] as? [Any],entries.count==count else{throw Issue("分镜数量不符合要求，已保留原稿。")}
        let shots=try entries.map { entry ->String in
            let fields=paired ? [(entry as? Obj)?["frame"] as? String,(entry as? Obj)?["motion"] as? String]:[entry as? String]
            let parts=fields.map{($0 ?? "").components(separatedBy:.newlines).joined(separator:" ").clean}
            guard parts.allSatisfy({!$0.isEmpty && !$0.contains("://") && !$0.lowercased().contains("sk-")}),parts.joined().count<3800 else{throw Issue("分镜内容不完整，已保留原稿。")}
            return parts.joined(separator:"\n")
        }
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
    func catalog(_ types:Set<String>,optional:Bool=false) async throws ->Catalog {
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
                    group.addTask {
                        do {return try await self.inspect("object_info/"+name)}
                        catch {
                            try Task.checkCancellation()
                            guard optional else{throw error}
                            return Data("{}".utf8)
                        }
                    }
                }
                var rows=[Data]()
                for try await row in group {rows.append(row)}
                return rows
            }
            for d in parts {
                do {result.merge(try obj(d)){old,_ in old}}
                catch {if !optional {throw error}}
            }
        }
        return Catalog(nodes:result)
    }
}
// ComfyUI Autogrow TemplatePrefix uses range(max). The human-facing
// <Picture 1> labels are independent of these zero-based socket names.
enum H3Inputs {
    static let node="MiniMaxH3ReferenceToVideo"
    static let prefix="ref_images.ref_image_"
    static func port(_ index:Int)->String {prefix+String(index)}
    static func validate(_ fields:Obj,definition:Obj)throws {
        let supplied=Set(fields.keys.filter{$0.hasPrefix("ref_images.")})
        guard !supplied.isEmpty else{return} // text-only H3
        let input=definition["input"] as? Obj
        let specs=(input?["optional"] as? Obj)?["ref_images"] ?? (input?["required"] as? Obj)?["ref_images"]
        var limit=9
        if let spec=specs as? [Any],let kind=spec.first as? String,kind.contains("AUTOGROW"),
           let template=(spec.last as? Obj)?["template"] as? Obj {
            guard template["prefix"] as? String=="ref_image_" else{throw Issue.shot("H3 参考图输入定义已变化，请检查云端节点。")}
            limit=min(limit,template["max"] as? Int ?? limit)
        }
        guard supplied.count<=limit, supplied==Set((0..<supplied.count).map(port)) else{
            throw Issue.shot("H3 参考图端口不连续或超过云端上限（从 0 起，最多 \(limit) 张），已在提交前拦截。")
        }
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
            throw Issue("未发现"+description+"，请核对镜像版本和模型盘。")
        }
        let vae=choices("VAELoader","vae_name")
        let base=try find(unets.filter{!$0.normalized.contains("ref2va") && !SamplingPolicy.fourStepModel($0)},"H3 视频底模",[["cobijada","h3"],["cobijada"],["h3","fl2va","int8"]])
        let clip=try find(choices("CLIPLoader","clip_name"),"H3 文本编码器",[["qwen3","h3","int8"],["qwen3","h3"]])
        let video=try find(vae,"H3 视频 VAE",[["h3","video","vae","int8"],["h3","video","vae"]])
        let audio=try find(vae,"H3 音频 VAE",[["h3","audio","vae"]])
        let turbo=loras.first{$0==Self.first8}
        return Models(base:base,clip:clip,video:video,audio:audio,turbo:turbo)
    }
    func validate(_ graph:Obj)throws {
        guard !graph.isEmpty,graph.count<=600 else{throw Issue("请导入 ComfyUI 导出的 API 格式工作流。")}
        for (id,v) in graph {
            guard let n=v as? Obj,let type=n["class_type"] as? String,let fields=n["inputs"] as? Obj else{throw Issue("请选择 API 格式 JSON，普通画布 JSON 需要先导出为 API 格式。")}
            guard let def=nodes[type] as? Obj else{throw Issue("云端缺少节点 "+type)}
            if type==H3Inputs.node {try H3Inputs.validate(fields,definition:def)}
            let req=((def["input"] as? Obj)?["required"] as? Obj) ?? [:]
            for k in req.keys {
                if type=="TextEncodeQwenImage21",k=="images",let schema=req[k] as? [Any],
                   let kind=schema.first as? String,kind.contains("AUTOGROW"),fields[k]==nil {
                    let supplied=fields.keys.filter{$0.hasPrefix("images.")}
                    let template=(schema.last as? Obj)?["template"] as? Obj
                    let names=template?["names"] as? [String] ?? []
                    guard supplied.allSatisfy({names.contains(String($0.dropFirst(7)))}) else{throw Issue("云端千问未提供所需的多图输入位")}
                    continue
                }
                if type=="MiniMaxH3ReferenceToVideo",["ref_images","ref_videos","ref_audios"].contains(k),let schema=req[k] as? [Any],let t=schema.first as? String,t.contains("AUTOGROW"){continue}
                guard let value=fields[k] else {throw Issue("#\(id) \(type) 缺少参数 \(k)")}
                let options=choices(type,k)
                if type=="UpscaleModelLoader",k=="model_name",options.isEmpty {throw Issue("云端未列出高清放大模型，请核对模型盘。")}
                if let s=value as? String,!options.isEmpty,!options.contains(s),k != "image" {throw Issue("#\(id) \(type) 未提供选项 \(s.prefix(100))")}
            }
        }
    }
}
enum VideoFormat:Int,CaseIterable {
    case test=864,hd=1280,hdTall=720,full=1920,fullTall=1080,qhd=2560,qhdTall=1440
    var portrait:Bool {self == .hdTall || self == .fullTall || self == .qhdTall}
    var height:Int {
        switch self {
        case .test:return 480
        case .hd:return 720
        case .hdTall:return 1280
        case .full:return 1080
        case .fullTall:return 1920
        case .qhd:return 1440
        case .qhdTall:return 2560
        }
    }
    var size:CGSize {CGSize(width:rawValue,height:height)}
    var high:Bool {max(rawValue,height)>1280}
    var label:String {
        let tier=high ? (max(rawValue,height)==2560 ? "2K":"1K"):(self == .test ? "480p":"720p")
        return tier+(self == .test ? " 试片":portrait ? " 竖屏":" 横屏")+" · \(rawValue) × \(height)"
    }
    // H3 uses 32-pixel blocks. The compositor trims only the alignment padding.
    var gpuWidth:Int {((rawValue+31)/32)*32}
    var gpuHeight:Int {((height+31)/32)*32}
}

struct Models {
    static func h3Prompt(_ text:String)->String {
        "integrated_multimodal_description: "+ScreenLanguage.apply(text)+"\nsound_effects: natural location sound, no speech, no music"
    }
    var base,clip,video,audio:String
    var turbo:String?
    var samplingOverride:Int?
    var steps:Int {max(8,samplingOverride ?? (turbo != nil ? 8 : 20))}
    func graph(_ text:String,_ width:Int,image:String?,seed:Int,ref:Bool=false,more:[String]=[],frames:Int=124,finalPrompt:String?=nil)->Obj {
        var g=Obj()
        func node(_ id:String,_ type:String,_ inputs:Obj){g[id]=["class_type":type,"inputs":inputs] as Obj}
        func link(_ id:String,_ i:Int=0)->[Any]{[id,i]}
        node("1","UNETLoader",["unet_name":base,"weight_dtype":"default"])
        node("2","CLIPLoader",["clip_name":clip,"type":"minimax","device":"default"])
        node("3","VAELoader",["vae_name":video])
        node("4","VAELoader",["vae_name":audio])
        if let turbo {node("5","LoraLoaderModelOnly",["model":link("1"),"lora_name":turbo,"strength_model":1.0])}
        node("6","MiniMaxH3SigmaShift",["model":link(turbo==nil ? "1":"5"),"shift_video":12.0,"shift_audio":3.0])
        let format=VideoFormat(rawValue:width) ?? .hd
        var inputs:Obj=["clip":link("2"),"vae":link("3"),"prompt":finalPrompt ?? Self.h3Prompt(text),"width":format.gpuWidth,"height":format.gpuHeight,"length":frames]
        if let image {
            node("7","LoadImage",["image":image])
            inputs[ref ? H3Inputs.port(0):"first_frame"]=link("7")
        }
        if ref {
            for (index,name) in more.enumerated(){
                let id=String(index+18)
                node(id,"LoadImage",["image":name])
                inputs[H3Inputs.port(index+1)]=link(id)
            }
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
    var guideRecipe:GuideRecipe?
    var stillFormat:StillFormat?
    var stillQwen:QwenStill?
    var formatLabel:String {if let guideRecipe{return guideRecipe.label};if let stillFormat{return stillFormat.label+" · PNG"};return api != nil ? "原工作流尺寸":(VideoFormat(rawValue:width)?.label ?? "未知尺寸")}
    var mode:String
    var flowProject:UUID?
    var flowEdition:Int?
    var screenReplay:ScreenReplay?
    var h3Writing:H3Writing?
    var picture:String?
    var remoteImage:String?
    var autoPost:Bool?
    var creationGoal:String?
    var visualGuide:String?
    var storyAssets:StoryAssets?
    var workflowCalls:[WorkflowCall]?
    var cuts:[ShotCut]?
    var blockingLabel:String?
    var sheetSeals:[String:String]?
    var remedy:AssetRemedy?
    var propAttempt:PropAttempt?
    var propRepairLevel:Int?
    var imageRedo:Bool?, imageSeals:[String:String]?
    var portraitTargetText:String?
    var directorKey:String?
    var h3Path:H3Path?
    var shotRoute:ShotRoute?
    var qcRepair:QualityRepair?
    var checkedReferences:[UUID]?,captureNotes:String?
    var dispatchInfo:ShotDispatch?
    var videoSeed:Int?
    var plannedSeconds:Int?,nativeFrames:Int?
    var extraPictures:[String]?
    var remotePictures:[String]?
    var endGuide:EndGuide?
    var middleGuide:EndGuide?
    var motionGuides:MotionGuides?
    var revision:ShotRevision?
    var boardReady:Bool?
    var reusedGuide:UUID?
    // FLUX 定格多候选：计划的种子、已下载的候选数；全部完成后本地择优覆盖分镜图再送质检。
    var stillSeeds:[Int]?,stillDone:Int?,stillPick:String?
    var stillReserve:StillReserve?
    // 对比实验：覆盖定格采样步数（仅实验室使用，正式拍摄为 nil，即 8 步）。
    var stillSteps:Int?
    var adaptation:String?
    var cursor=0
    var receipt:String?
    var videoToken:UUID?
    var cleanupRequested:Bool?
    var confirmedFailure:String?
    var failureDetail:String?
    var repairedPortReceipt:String?
    // Only a confirmed failure of the last submitted legacy nine-image graph
    // qualifies. Never rotate an uncertain receipt, a custom graph or a saved clip.
    var legacyPortFailure:Bool {
        guard let id=receipt,!id.isEmpty,id==confirmedFailure,!completed,cursor==0,
              shots.count==1,api==nil,png != true,evoLab != true,revision==nil,
              !drawingFrame,mode=="参考图视频",repairedPortReceipt==nil,
              picture != nil,extraPictures?.count==8,videoToken != nil,
              let sent=workflowCalls?.last?.delivery,sent.taskID==id,sent.kind==H3Inputs.node,
              !sent.verified,!FileManager.default.fileExists(atPath:clip(0).path),
              !FileManager.default.fileExists(atPath:finalURL.path) else{return false}
        let ports=sent.pictures.filter{$0.hasPrefix(H3Inputs.prefix)}.map{String($0.prefix(while:{$0 != "="}))}
        return ports==(1...9).map(H3Inputs.port)
    }
    func checkReceipt()throws {
        if let receipt,receipt==confirmedFailure,!completed {
            let reason=failureDetail ?? (status.hasPrefix("云端明确返回了失败") ? status:"云端已确认该任务失败。")
            throw Issue.shot(reason+" 已保留失败回执，停止轮询旧任务号。请从分镜与拍摄核对后续跑。")
        }
    }
    mutating func repairLegacyPorts()throws {
        guard legacyPortFailure else{throw Issue.shot("未确认旧版九图失败，保留原回执。")}
        repairedPortReceipt=receipt
        receipt=nil;confirmedFailure=nil;failureDetail=nil;videoToken=nil;cleanupRequested=nil
        remoteImage=nil;remotePictures=nil
        status="已修正旧版九图输入位，待重新提交"
    }
    var completed=false
    var status="准备就绪"
    var api:Data?
    var cloudID:String?
    var elapsedSeconds:Double?
    var stages:String?
    var prefix:String {String(id.uuidString.prefix(8))}
    var evoLab:Bool?,labDeadline:Date?
    var folder:URL { (evoLab==true ? EvoLab.folder:Self.library).appendingPathComponent(id.uuidString,isDirectory:true) }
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
    static func read()->[Project]{read(at:library)}
    static func read(at library:URL)->[Project]{
        let files=(try? FileManager.default.contentsOfDirectory(at:library,includingPropertiesForKeys:nil)) ?? []
        return files.compactMap{folder -> Project? in
            guard let d=try? Data(contentsOf:folder.appendingPathComponent("project.json")),let p=try? JSONDecoder().decode(Project.self,from:d),p.id.uuidString==folder.lastPathComponent,
                  !p.shots.isEmpty,p.cursor>=0,p.cursor<=p.shots.count,VideoFormat(rawValue:p.width) != nil else{return nil}
            return p
        }.sorted{$0.created>$1.created}
    }
}
enum Film {
    static func assemble(_ clips:[URL],width:Int,seconds:Int?=nil,cuts:[ShotCut]?=nil,destination:URL) async throws {
        let total=seconds ?? clips.count*5
        guard total>5*(clips.count-1),total<=(clips.count==1 ? 15:5*clips.count) else{throw Issue("目标秒数与镜头数量不符。")}
        let timeline=cuts ?? ShotCut.full(clips.count,total)
        try ShotCut.check(timeline,count:clips.count,seconds:total)
        try await assembleTimeline(clips,width:width,timeline:timeline,destination:destination)
    }
    static func joinRepair(_ a:URL,_ b:URL,cut:Int,end:Int,width:Int,destination:URL)async throws {
        guard cut>0,cut<end,end<=H3Timing.maxFrames else{throw Issue("拆镜帧数无效")}
        try await assembleTimeline([a,b],width:width,timeline:[ShotCut(index:0,end:cut),ShotCut(index:1,end:end-cut)],destination:destination)
    }
    private static func assembleTimeline(_ clips:[URL],width:Int,timeline:[ShotCut],destination:URL)async throws {
        let composition=AVMutableComposition()
        guard !clips.isEmpty,let video=composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw Issue("无法建立视频轨。")}
        let audio=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid)
        guard let size=VideoFormat(rawValue:width)?.size else{throw Issue("无法识别成片分辨率。")}
        var cursor=CMTime.zero, instructions=[AVMutableVideoCompositionInstruction]()
        for part in timeline where part.included {
            let url=clips[part.index]
            let offset=CMTime(value:Int64(part.start),timescale:24)
            let asset=AVURLAsset(url:url)
            guard let v=try await asset.loadTracks(withMediaType:.video).first else{throw Issue("视频无法解码。")}
            let length=CMTime(value:Int64(part.frames),timescale:24)
            let range=try await v.load(.timeRange)
            guard CMTimeCompare(range.duration,CMTimeAdd(offset,length))>=0 else{throw Issue("第 \(part.index+1) 镜长度不足，已保留原片。")}
            try video.insertTimeRange(CMTimeRange(start:CMTimeAdd(range.start,offset),duration:length),of:v,at:cursor)
            if let a=try await asset.loadTracks(withMediaType:.audio).first {
                let ar=try await a.load(.timeRange)
                let interval=CMTimeRangeGetIntersection(ar,otherRange:CMTimeRange(start:CMTimeAdd(range.start,offset),duration:length))
                if interval.duration.seconds>0 {
                    let gap=CMTimeSubtract(interval.start,CMTimeAdd(range.start,offset))
                    try audio?.insertTimeRange(interval,of:a,at:CMTimeAdd(cursor,gap))
                }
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
        guard let track=try await AVURLAsset(url:tmp).loadTracks(withMediaType:.video).first,
              try await track.load(.naturalSize)==size else{throw Issue("合成尺寸与所选画质不符，已保留原片。")}
        try FileManager.default.moveItem(at:tmp,to:destination)
    }
}
extension Client {
    func submit(_ payload:Data) async throws -> String {
        guard let graph=try obj(payload)["prompt"] as? Obj else{throw Issue("工作流无法核对")}
        try SamplingPolicy.validate(graph)
        let response=try obj(await data("prompt",body:payload))
        guard let s=response["prompt_id"] as? String,UUID(uuidString:s) != nil else{throw Issue("未收到明确回执，请用记录查询，勿重复提交。")}
        return s
    }
    static func generationDate(_ history:Obj,_ id:String,now:Date=Date())->Date? {
        guard let job=history[id] as? Obj,let status=job["status"] as? Obj,
              status["status_str"] as? String=="success",
              let events=status["messages"] as? [Any] else{return nil}
        for case let event as [Any] in events.reversed() {
            guard event.count>=2,event[0] as? String=="execution_success",
                  let detail=event[1] as? Obj,detail["prompt_id"] as? String==id,
                  let stamp=detail["timestamp"] as? NSNumber else{continue}
            let seconds=stamp.doubleValue/1000
            if seconds>=1_577_836_800,seconds<=now.timeIntervalSince1970+300 {
                return Date(timeIntervalSince1970:seconds)
            }
        }
        return nil
    }
    func result(_ id:String,png:Bool=false) async throws ->(Obj?,Obj?,Date?) {
        guard UUID(uuidString:id) != nil else{throw Issue("任务编号不正确。")}
        let history=try await get("history/"+id)
        let info=(history[id] as? Obj)?["prompt"]
        if let fields=info as? [Any],fields.count>1,fields[1] as? String != id {throw Issue("返回的工作流与原任务编号不一致，请核对回执。")}
        let file=try Self.output(history,id,png:png)
        if let fields=info as? [Any],fields.count>2 {
            guard fields[1] as? String==id else{throw Issue("返回的工作流与原任务编号不一致，请核对回执。")}
            return (file,fields[2] as? Obj,file==nil ? nil:Self.generationDate(history,id))
        }
        return (file,info as? Obj,file==nil ? nil:Self.generationDate(history,id))
    }
    static func output(_ history:Obj,_ id:String,png:Bool)throws->Obj? {
        guard let job=history[id] as? Obj else{return nil}
        let status=job["status"] as? Obj
        if status?["status_str"] as? String=="error" {
            for case let event as [Any] in status?["messages"] as? [Any] ?? [] {
                guard event.count>1,event[0] as? String=="execution_error",let detail=event[1] as? Obj else{continue}
                if let receipt=detail["prompt_id"] as? String,receipt != id {throw Issue("错误回执与本镜不一致，禁止补发。")}
                let type=detail["exception_type"] as? String ?? ""
                let why=detail["exception_message"] as? String ?? ""
                if type.hasSuffix("OutOfMemoryError") || why.lowercased().contains("cuda out of memory") {
                    throw Issue("云端明确返回了失败。显存不足，需等待空闲释放模型。")
                }
                let node=detail["node_type"] as? String ?? ""
                if why.contains("unexpected keyword argument") {
                    throw Issue.shot("云端明确返回了失败。节点参数不兼容，已停止自动补发，请核对工作流。（"+String(node.prefix(80))+"）")
                }
                let cause=[node,type,String(why.split(separator:"\n").first ?? "").clean].filter{!$0.isEmpty}.joined(separator:" · ")
                if !cause.isEmpty {
                    throw Issue("云端明确返回了失败。请检查节点或显存后再重做该镜头。（"+String(cause.prefix(160))+"）")
                }
            }
            throw Issue("云端明确返回了失败。请检查节点或显存后再重做该镜头。")
        }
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
    func queuePosition(_ id:String) async throws -> String? {
        let q=try await get("queue")
        for key in ["queue_running","queue_pending"] {
            if let n=(q[key] as? [[Any]])?.firstIndex(where:{$0.count>1 && $0[1] as? String==id}){
                return key=="queue_running" ? "云端执行中":"云端排队 · 第 "+String(n+1)+" 位"
            }
        }
        return nil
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

extension Client {
    @MainActor func samplingSocket(_ receipt:String)->URLSessionWebSocketTask? {
        guard root.absoluteString.trimmingCharacters(in:CharacterSet(charactersIn:"/"))==Studio.loop,
              UUID(uuidString:receipt) != nil,
              let url=URL(string:"ws://127.0.0.1:18189/ws?clientId="+receipt) else{return nil}
        var request=URLRequest(url:url)
        request.setValue(auth,forHTTPHeaderField:"Authorization")
        return Self.loopback.webSocketTask(with:request)
    }
}
