import SwiftUI
import CryptoKit
import AVFoundation

struct DiskSnapshot:Codable {
    struct Volume:Codable {
        var total:Int64,free:Int64
        var used:Int64?
        var occupied:Int64 {min(total,max(0,used ?? (total-free)))}
        var fraction:Double {total>0 ? Double(occupied)/Double(total):0}
        var pair:String {String(format:"%.1f / %.1f GiB",Double(occupied)/1073741824,Double(total)/1073741824)}
        var summary:String {"可用 "+DiskSnapshot.size(free)+" / "+DiskSnapshot.size(total)}
    }
    var system:Volume,output:Volume?
    var models:Int64?,temporary:Int64?,renders:Int64?,voice:Int64?
    static func size(_ bytes:Int64?)->String {
        guard let bytes else{return "未统计"}
        return String(format:"%.2f GiB",Double(bytes)/1073741824)
    }
}
extension Tunnel {
    func storageRequest(_ args:[String])async throws->Data {
        guard ssh.isRunning,let resource=Bundle.main.url(forResource:"cloud_storage",withExtension:"py") else{throw Issue("请重新连接后查询存储。")}
        let socket=self.socket
        return try await Task.detached {
            let proc=Process(),out=Pipe()
            proc.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
            proc.arguments=["-F","/dev/null","-T","-S",socket,"-o","BatchMode=yes","-o","ProxyCommand=/usr/bin/false","root@zhijia-instance","python3","-"]+args
            proc.standardOutput=out;proc.standardError=FileHandle.nullDevice
            let input=try FileHandle(forReadingFrom:resource)
            defer{try? input.close()}
            proc.standardInput=input
            try proc.run()
            let timeout=Task {
                do{try await Task.sleep(for:.seconds(36))}catch{return}
                if proc.isRunning {proc.terminate()}
            }
            defer{timeout.cancel()}
            let data=out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus==0 else{throw Issue("存储查询失败，请检查 SSH 连接与云端 Python 环境。")}
            return data
        }.value
    }
    func resourceReport()async throws->CloudReading {
        try JSONDecoder().decode(CloudReading.self,from:await storageRequest(["metrics"]))
    }
    func diskReport()async throws->DiskSnapshot {
        try JSONDecoder().decode(DiskSnapshot.self,from:await storageRequest([]))
    }
    static func owned(_ file:Obj,token:UUID)->String? {
        guard file["subfolder"] as? String=="Zhijia/Verified",file["type"] as? String=="output",
              let name=file["filename"] as? String,
              name.range(of:"^clip_"+token.compactID+#"_[0-9]{5,}_?\.mp4\z"#,options:.regularExpression) != nil else{return nil}
        return name
    }
    func removeVerified(_ file:Obj,token:UUID,local:URL)async throws->Bool {
        guard let name=Self.owned(file,token:token) else{return false}
        let hash=try await Task.detached {
            let asset=AVURLAsset(url:local)
            let reader=try AVAssetReader(asset:asset)
            guard let video=try await asset.loadTracks(withMediaType:.video).first else{return ""}
            let stream=AVAssetReaderTrackOutput(track:video,outputSettings:nil)
            reader.add(stream)
            guard reader.startReading() else{return ""}
            var count=0
            while stream.copyNextSampleBuffer() != nil {count+=1}
            guard reader.status == .completed,count>0 else{return ""}
            let f=try FileHandle(forReadingFrom:local)
            defer{try? f.close()}
            var sum=SHA256()
            while let data=try f.read(upToCount:1048576),!data.isEmpty {sum.update(data:data)}
            return sum.finalize().map{String(format:"%02x",$0)}.joined()
        }.value
        guard !hash.isEmpty else{return false}
        return try obj(await storageRequest([name,hash]))["removed"] as? Bool==true
    }
}
extension UUID {
    var compactID:String {uuidString.lowercased().replacingOccurrences(of:"-",with:"")}
}
struct DiskHistory:Codable {
    let measured:Date
    let value:DiskSnapshot
    static func key(_ project:String,_ id:String)->String {
        "cloudDisk.v1."+SHA256.hash(data:Data((project+"\u{0}"+id).utf8)).map{String(format:"%02x",$0)}.joined()
    }
    static func load(_ key:String,_ defaults:UserDefaults = .standard)->Self? {
        guard let data=defaults.data(forKey:key) else{return nil}
        return try? JSONDecoder().decode(Self.self,from:data)
    }
    func store(_ key:String,_ defaults:UserDefaults = .standard){
        guard value.system.total>0,value.system.free>=0,value.system.free<=value.system.total,
              let data=try? JSONEncoder().encode(self) else{return}
        defaults.set(data,forKey:key)
    }
}
@MainActor extension Studio {
    var lastDisk:DiskHistory? {managed ? DiskHistory.load(DiskHistory.key(projectID.clean,boundID)):nil}
    func refreshDisk()async {
        guard !readingDisk,let current=tunnel,current.ssh.isRunning else{return}
        let id=boundID,project=projectID.clean,host=connectedHost
        readingDisk=true
        defer{readingDisk=false}
        do{
            let value=try await current.diskReport()
            guard tunnel===current,id==boundID,project==projectID.clean,host==connectedHost else{return}
            let now=Date()
            disk=value;diskTime=now;diskError=""
            if managed,let host,host==(try? cloudAPI().account.binding) {
                DiskHistory(measured:now,value:value).store(DiskHistory.key(project,id))
            }
        }catch{if tunnel===current {diskError=error.localizedDescription}}
    }
}
enum VerifiedVideoCleanup {
    static let key="verifiedVideoCleanup"
    static let defaultEnabled=true
    static func enabled(_ defaults:UserDefaults = .standard)->Bool {
        defaults.object(forKey:key)==nil ? defaultEnabled:defaults.bool(forKey:key)
    }
}

extension Project {
    // Receipts created before this policy or while opted out are recovery-only.
    func cleanupToken(_ defaults:UserDefaults = .standard)->UUID? {
        cleanupRequested==true && VerifiedVideoCleanup.enabled(defaults) ? videoToken:nil
    }
}

struct StorageCard:View {
    @ObservedObject var s:Studio
    @AppStorage(VerifiedVideoCleanup.key) var cleanup=VerifiedVideoCleanup.defaultEnabled
    var body:some View {
        VStack(alignment:.leading,spacing:8){
            HStack{
                Label("云端存储",systemImage:"internaldrive").font(.headline).foregroundStyle(iris)
                Spacer()
                if let stamp=s.diskTime {Text("上次读取 "+stamp.formatted(date:.omitted,time:.standard)).font(.caption)}
                Button(s.readingDisk ? "正在统计":"刷新存储"){Task{await s.refreshDisk()}}.disabled(s.tunnel==nil || s.readingDisk)
            }
            let cached=s.disk==nil ? s.lastDisk:nil
            if let cached {
                Text("存储快照 · "+cached.measured.formatted(date:.numeric,time:.standard)+" · 非实时").foregroundStyle(.orange)
            }else if s.tunnel==nil {Text("暂无快照，下次连接后自动记录。").foregroundStyle(.secondary)}
            if let d=s.disk ?? cached?.value {
                Text("系统盘 · "+d.system.summary)
                ProgressView(value:d.system.fraction)
                if let dest=d.output {Text("视频输出所在盘 · "+dest.summary)}
                Text("ComfyUI 模型 "+DiskSnapshot.size(d.models)+"   千问配音环境 "+DiskSnapshot.size(d.voice))
                Text("临时目录 "+DiskSnapshot.size(d.temporary)+"   智驾输出 "+DiskSnapshot.size(d.renders))
                Text("各目录单独统计，外部挂载或链接可能不计入。").font(.caption).foregroundStyle(.secondary)
                if min(d.system.free,d.output?.free ?? d.system.free)<30*1073741824 {
                    Text("可用空间低于 30 GiB，部署新模型前请核对空间。").foregroundStyle(.orange)
                }
            }
            if !s.diskError.isEmpty {Text(s.diskError).foregroundStyle(.orange)}
            Toggle("下载校验后清理云端视频副本",isOn:$cleanup)
            Text("默认开启，仅清理开启期间新提交并通过下载校验的智驾原生视频。清理后无法从云端再次下载，请备份 Mac 上的片段。保留图片、模型和其他工作流。").font(.caption).foregroundStyle(.secondary)
            if !s.cleanupInfo.isEmpty {Text(s.cleanupInfo).font(.caption)}
            CloudArchivePanel(s:s)
        }.task(id:s.tunnel?.socket){
            while !Task.isCancelled {
                await s.refreshDisk()
                do{try await Task.sleep(for:.seconds(60))}catch{return}
            }
        }
    }
}

struct CloudReading:Codable {
    struct GPU:Codable {
        var name:String
        var load:Int?,temperature:Int?,power:Int?
        var memory:DiskSnapshot.Volume?
    }
    var disk:DiskSnapshot.Volume?
    var gpu:GPU?
    var h3Busy:Bool?
    static func gateway(_ stats:Obj)throws->Self {
        guard let row=(stats["devices"] as? [Obj])?.first,
              let total=(row["vram_total"] as? NSNumber)?.int64Value,total>0,
              let free=(row["vram_free"] as? NSNumber)?.int64Value,(0...total).contains(free)
        else{throw Issue("网关未提供显存用量")}
        return Self(gpu:GPU(name:row["name"] as? String ?? "GPU",memory:.init(total:total,free:free)))
    }
}

struct ResourceBar:View {
    @ObservedObject var s:Studio
    @State private var sample:CloudReading?
    @State private var stamp:Date?
    @State private var failed=false
    @State private var request:UUID?
    @State private var details=false
    private var connection:String {
        if let tunnel=s.tunnel {return tunnel.socket}
        return s.ready ? s.client?.root.absoluteString ?? "":""
    }
    @MainActor private func refresh()async {
        let key=connection, token=UUID()
        guard request==nil,!key.isEmpty else{return}
        request=token
        defer{if request==token{request=nil}}
        do {
            let reading:CloudReading
            if let t=s.tunnel {reading=try await t.resourceReport()}
            else if let client=s.client {reading=try CloudReading.gateway(await client.get("system_stats"))}
            else{return}
            guard token==request,key==connection,!Task.isCancelled else{return}
            sample=reading;stamp=Date();failed=false
        }catch{
            if token==request,key==connection,!Task.isCancelled {failed=true;sample=nil}
        }
    }
    private func meter(_ label:String,_ value:String,_ fraction:Double?,_ tint:Color)->some View {
        VStack(alignment:.leading,spacing:6){
            HStack(spacing:4){
                Text(label).bold()
                Spacer(minLength:2)
                Text(value).monospacedDigit().foregroundStyle(fraction==nil ? Color.secondary:ink)
            }.font(.system(size:12)).lineLimit(1).minimumScaleFactor(0.82)
            GeometryReader{g in
                ZStack(alignment:.leading){
                    Capsule().fill(ink.opacity(0.08))
                    Capsule().fill(tint).frame(width:g.size.width*CGFloat(fraction ?? 0))
                }
            }.frame(height:5)
        }.frame(maxWidth:.infinity).accessibilityElement(children:.combine)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7){
            HStack(spacing:7){
                Image(systemName:"cpu").foregroundStyle(iris)
                Text("云端资源").bold()
                if connection.isEmpty {Text("未连接 · 连接后自动显示").foregroundStyle(.secondary)}
                else if failed {Text("读取失败 · 自动重试中").foregroundStyle(.orange)}
                else if let g=sample?.gpu {
                    Text(g.name.replacingOccurrences(of:"NVIDIA GeForce ",with:"")).lineLimit(1)
                    if let t=g.temperature {Text("\(t) °C").foregroundStyle(t>=85 ? Color.orange:Color.secondary)}
                    if let w=g.power {Text("\(w) W").foregroundStyle(.secondary)}
                }else if sample != nil {Text("暂未获取显卡信息").foregroundStyle(.orange)}
                else {Text("正在读取…").foregroundStyle(.secondary)}
                Spacer(minLength:4)
                if let stamp {Text("上次更新 "+stamp.formatted(date:.omitted,time:.standard)).foregroundStyle(.secondary)}
                Button{Task{await refresh()}} label:{Image(systemName:"arrow.clockwise")}
                    .disabled(request != nil || connection.isEmpty).help("刷新云端资源")
                Button{details.toggle()} label:{Image(systemName:details ? "chevron.up":"chevron.down")}
                    .help("查看用量明细")
            }.font(.caption).buttonStyle(.plain)
            if !connection.isEmpty {
                if sample?.h3Busy==true && !failed {
                    Label("H3 模型下载或验证中 · 暂不计入空闲",systemImage:"arrow.down.circle").foregroundStyle(iris)
                }
                let g=sample?.gpu, ram=g?.memory, disk=sample?.disk
                HStack(spacing:20){
                    meter("GPU 利用率",g?.load.map{"\($0)%"} ?? "—",g?.load.map{Double($0)/100},iris)
                    meter("显存",ram?.pair ?? "—",ram?.fraction,(ram?.fraction ?? 0)>=0.9 ? .orange:.teal)
                    meter("系统盘",disk?.pair ?? "—",disk?.fraction,(disk?.fraction ?? 0)>=0.9 ? .orange:.blue)
                }
                if details {
                    HStack {
                        Text("显存可用 "+DiskSnapshot.size(ram?.free))
                        Text("系统盘可用 "+DiskSnapshot.size(disk?.free))
                        Spacer()
                        Button("存储明细"){s.tab=2}.buttonStyle(.link)
                    }.font(.caption.monospacedDigit())
                    Text(s.tunnel==nil ? "网关仅提供显存信息。通过智驾 SSH 连接可显示其他指标。":"用量按已用 / 总量显示。系统盘不含独立挂载盘。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(.horizontal,14).padding(.vertical,10)
        .background(surface,in:RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).stroke(iris.opacity(0.1)))
        .task(id:connection){
            sample=nil;stamp=nil;failed=false;request=nil
            guard !connection.isEmpty else{return}
            while !Task.isCancelled {
                await refresh()
                do{try await Task.sleep(for:.seconds(s.busy ? 5:15))}catch{return}
            }
        }
    }
}

enum StillRecovery {
    static func seed(_ api:Data)->String? {
        guard let graph=try? obj(api),let save=(graph["16"] ?? graph["12"]) as? Obj,
              save["class_type"] as? String=="SaveImage",let inputs=save["inputs"] as? Obj,
              let prefix=inputs["filename_prefix"] as? String,
              let seed=UInt32(prefix.dropFirst("Zhijia/Still_".count)),
              prefix=="Zhijia/Still_"+String(seed) else{return nil}
        return String(seed)
    }
    // ComfyUI stores the exact submitted graph in the PNG prompt tEXt chunk.
    static func matches(_ bytes:Data,api:Data)->Bool {
        guard bytes.starts(with:[137,80,78,71,13,10,26,10]),bytes.count<=32*1024*1024,
              let expected=try? obj(api) else{return false}
        var offset=8,matched=false
        while offset+12<=bytes.count {
            let size=bytes[offset..<offset+4].reduce(0){$0*256+Int($1)}
            guard size<=bytes.count-offset-12 else{return false}
            let chunk=bytes[(offset+4)..<(offset+8+size)]
            if chunk.starts(with:"tEXtprompt\0".utf8) {
                guard !matched,size<=2*1024*1024,let graph=try? obj(Data(chunk.dropFirst(11))),
                      NSDictionary(dictionary:expected).isEqual(to:graph) else{return false}
                matched=true
            }
            offset+=12+size
            if chunk.elementsEqual("IEND".utf8) {
                guard matched,offset==bytes.count,let bitmap=NSBitmapImageRep(data:bytes),
                      let node=(expected["15"] ?? expected["5"]) as? Obj,
                      let fields=node["inputs"] as? Obj else{return false}
                return bitmap.pixelsWide==fields["width"] as? Int && bitmap.pixelsHigh==fields["height"] as? Int
            }
        }
        return false
    }
}

extension Tunnel {
    func locateVideo(_ token:UUID)async throws->Obj? {
        let file=try obj(await storageRequest(["locate-video",token.compactID]))
        return Self.owned(file,token:token)==nil ? nil:file
    }
    func recoverStill(_ api:Data)async throws->Data? {
        guard let seed=StillRecovery.seed(api) else{return nil}
        let data=try await storageRequest(["recover-still",seed])
        guard !data.isEmpty,StillRecovery.matches(data,api:api) else{return nil}
        return data
    }
}
