import Foundation
import AppKit

/// Public, independently verified server key. Never accept a key supplied by the connection itself.
struct PinnedHost {
    let host:String, port:String, publicKey:String
    func transportPort(_ defaults:UserDefaults = .standard)->String {
        let value=defaults.integer(forKey:"directSSH."+binding)
        return (1024...65535).contains(value) ? String(value):port
    }
    init(_ command:String, _ key:String) throws {
        let words=command.split(whereSeparator:{$0.isWhitespace}).map(String.init)
        guard words.count==4,words[0]=="ssh",words[1]=="-p",let p=UInt16(words[2]),p>0,
              words[3].hasPrefix("root@") else {throw Issue("请按 ssh -p 端口 root@地址 填写优云登录指令。")}
        let name=String(words[3].dropFirst(5))
        let fields=key.split(whereSeparator:{$0.isWhitespace})
        guard name.range(of:"^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$",options:.regularExpression) != nil,
              fields.count>=2,fields[0]=="ssh-ed25519",let raw=Data(base64Encoded:String(fields[1])),raw.count==51,
              raw.prefix(19)==Data([0,0,0,11]+Array("ssh-ed25519".utf8)+[0,0,0,32])
        else {throw Issue("请提供从优云 HTTPS 终端独立核对的 Ed25519 主机公钥。")}
        host=name;port=String(p);publicKey="ssh-ed25519 "+raw.base64EncodedString()
    }
}
struct DirectSSHTimeout:LocalizedError {
    let port:String
    var errorDescription:String? {"SSH 直连端口 "+port+" 超时，尚未连到烟火 AI。请检查当前网络和优云入站规则，实例运行期间仍计费。"}
}
final class Tunnel {
    let ssh=Process(), input=Pipe(), output=Pipe()
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(String(UUID().compactID.prefix(22)))
    var socket:String {dir.appendingPathComponent("s").path}
    func stop(){
        try? input.fileHandleForWriting.close()
        if ssh.isRunning {ssh.terminate()}
        try? FileManager.default.removeItem(at:dir)
    }
    deinit {stop()}
    func start(_ h:PinnedHost, password:String, localPort:UInt16=18189) async throws ->String {
        guard !password.isEmpty, password.utf8.count<=512,!password.contains("\n"),!password.contains("\r") else {throw Issue("请填入当前实例的 SSH 密码。")}
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        // A single in-memory pipe for OpenSSH askpass. No secrets in argv, environment or files.
        let fifo=dir.appendingPathComponent("ask").path
        guard mkfifo(fifo,0o600)==0 else{throw Issue("无法创建本机认证管道。")}
        let fd=open(fifo,O_RDWR|O_NONBLOCK|O_CLOEXEC)
        guard fd>=0 else{throw Issue("认证管道不可用。")}
        defer {close(fd);unlink(fifo)}
        let data=Data((password+"\n").utf8)
        guard data.withUnsafeBytes({write(fd,$0.baseAddress,$0.count)})==data.count else{throw Issue("认证管道写入失败。")}
        let known=dir.appendingPathComponent("hosts")
        try ("zhijia-instance "+h.publicKey+"\n").write(to:known,atomically:true,encoding:.utf8)
        ssh.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
        let directPort=h.transportPort()
        ssh.arguments=["-F","/dev/null","-C","-T","-M","-S",socket,"-p",directPort,"-o","UserKnownHostsFile="+known.path,
            "-o","GlobalKnownHostsFile=/dev/null","-o","HostKeyAlias=zhijia-instance",
            "-o","StrictHostKeyChecking=yes","-o","HostKeyAlgorithms=ssh-ed25519",
            "-o","PreferredAuthentications=password","-o","NumberOfPasswordPrompts=1",
            "-o","ForwardAgent=no","-o","ConnectTimeout=15","-o","ServerAliveInterval=15",
            "-o","ServerAliveCountMax=3","-o","ExitOnForwardFailure=yes",
            "-L","127.0.0.1:\(localPort):127.0.0.1:8188","root@"+h.host,
            "test -s /root/.yanhuo/pass && printf 'ZJ_GATE:%s\\n' \"$(cat /root/.yanhuo/pass)\" && cat >/dev/null"]
        do {
            let device=try DirectRoute.interface()
            ssh.arguments?.insert(contentsOf:["-o","ProxyCommand=/usr/bin/nc -v -4 -b \(device) -G 13 %h %p"],at:2)
        }
        ssh.environment=["SSH_ASKPASS":Bundle.main.executableURL!.path,"SSH_ASKPASS_REQUIRE":"force","DISPLAY":":0","ZJ_AUTH_PIPE":fifo,"PATH":"/usr/bin:/bin"]
        ssh.standardInput=input;ssh.standardOutput=output;let diag=Pipe();ssh.standardError=diag
        try ssh.run()
        let setupTimeout=Task { [weak self] in
            do{try await Task.sleep(nanoseconds:90_000_000_000)}catch{return}
            if let ssh=self?.ssh,ssh.isRunning {ssh.terminate()}
        }
        defer {setupTimeout.cancel()}
        let reader=output.fileHandleForReading
        return try await Task.detached {
            var buf=Data()
            while buf.count<16384 {
                let d=reader.availableData
                if d.isEmpty {break}
                buf.append(d)
                while let end=buf.firstIndex(of:10) {
                    let line=String(decoding:buf[..<end],as:UTF8.self)
                    buf.removeSubrange(...end)
                    if line.hasPrefix("ZJ_GATE:") {
                        let value=String(line.dropFirst(8)).clean
                        if !value.isEmpty && value.count<512{return value}
                        throw Issue("烟火网关尚未就绪。")
                    }
                }
            }
            let log=String(decoding:diag.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self).lowercased()
            if log.contains("permission denied"){throw Issue("实例 SSH 认证未通过。请从优云实例卡片复制当前实例密码。")}
            if log.contains("host key"){throw Issue("主机公钥校验失败，请在优云网页终端重新核对。")}
            if log.contains("address already in use"){throw Issue("本机 \(localPort) 端口已占用，请检查是否已有隧道。")}
            if log.contains("timed out") || log.contains("operation timeout") {throw DirectSSHTimeout(port:directPort)}
            if log.contains("closed") || log.contains("reset"){throw Issue("SSH 连接被服务器或网络关闭。")}
            if log.contains("refused"){throw Issue("SSH 服务拒绝连接，请检查实例端口。")}
            throw Issue("SSH 已结束。请检查实例运行状态和烟火AI网关启动情况。")
        }.value
    }
}
#if !TESTING
import AppKit
@main struct Launcher {
    @MainActor static func main(){
        if let fifo=ProcessInfo.processInfo.environment["ZJ_AUTH_PIPE"] {
            guard CommandLine.arguments.count==2,CommandLine.arguments[1].lowercased().contains("password"),
                  fifo.hasPrefix(FileManager.default.temporaryDirectory.path+"/"),fifo.hasSuffix("/ask") else {exit(1)}
            var st=stat()
            let fd=open(fifo,O_RDONLY|O_NONBLOCK|O_NOFOLLOW)
            guard fd>=0,fstat(fd,&st)==0,st.st_mode & S_IFMT == S_IFIFO,st.st_uid==getuid() else {exit(1)}
            var buf=[UInt8](repeating:0,count:514)
            let n=read(fd,&buf,buf.count)
            close(fd)
            guard n>1,buf[n-1]==10 else{exit(1)}
            FileHandle.standardOutput.write(Data(buf.prefix(n)))
            exit(0)
        }
        if (CommandLine.arguments.count==2 || CommandLine.arguments.count==3),CommandLine.arguments[1]=="--pipeline-audit" {
            let project=CommandLine.arguments.count==3 ? CommandLine.arguments[2]:nil
            Task { @MainActor in
                do {print(try PipelineAudit.command(project:project));exit(0)}
                catch {print((error as? Issue)?.text ?? error.localizedDescription);exit(1)}
            }
            RunLoop.main.run();return
        }
        if (CommandLine.arguments.count==2 || CommandLine.arguments.count==3),CommandLine.arguments[1]=="--repair-replay" {
            let project=CommandLine.arguments.count==3 ? CommandLine.arguments[2]:nil
            Task { @MainActor in
                do {print(try PipelineAudit.replayCommand(project:project));exit(0)}
                catch {print((error as? Issue)?.text ?? error.localizedDescription);exit(1)}
            }
            RunLoop.main.run();return
        }
        if CommandLine.arguments.count==2,["--evo-import","--evo-audit","--evo-test","--evo-reports","--evo-tick","--evo-preview","--evo-sources","--evo-chart","--evo-now"].contains(CommandLine.arguments[1]) {
            Task { @MainActor in
                do {try await EvoLab.command(CommandLine.arguments[1]);exit(0)}
                catch {print(error.localizedDescription);exit(1)}
            }
            RunLoop.main.run();return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--idle-guard"]) {
            Task { @MainActor in
                do {try await IdleGuard().run();exit(0)}
                catch {print("关机监控未启动或监控已在运行。");exit(1)}
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments.count==2,let action=MaintenanceAction(rawValue:CommandLine.arguments[1]) {
            Task { @MainActor in
                do {try await MaintenanceCommand.run(action);exit(0)}
                catch {
                    print((error as? Issue)?.text ?? "巡检未完成，请核对网络、本机权限和优云状态。")
                    exit(1)
                }
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--check-balance"]) {
            // Read-only health check, deliberately excludes the amount and account identifiers.
            Task { @MainActor in
                let studio=Studio()
                await studio.refreshBalance()
                guard let value=studio.balance.value else {
                    print(studio.balance.failure ?? "未绑定优云账户")
                    exit(1)
                }
                print("PASS 已读取优云"+value.label)
                exit(0)
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments.count==2, ["--connection-check","--storage-status","--resource-status","--speech-nodes"].contains(CommandLine.arguments[1]) {
            Task { @MainActor in
                do {
                    let s=Studio(),api=try s.cloudAPI(),m=try await api.describe()
                    guard m.state=="Running" else{print(m.state);exit(0)}
                    let h=try PinnedHost(m.command,s.hostKey)
                    guard h.binding==api.account.binding,let pass=m.sshPassword ?? s.savedPassword(h) else{throw Issue("请检查主机绑定")}
                    let t=Tunnel()
                    do{
                        let gateway=try await t.start(h,password:pass)
                        let data:Data
                        if CommandLine.arguments[1]=="--connection-check" {
                            let c=try Client(Studio.loop,gateway)
                            let cat=try await c.catalog(Catalog.h3)
                            let q=try obj(await c.inspect("queue"))
                            guard !cat.nodes.isEmpty,let running=q["queue_running"] as? [Any],let pending=q["queue_pending"] as? [Any] else {throw Issue("队列或工作流数据不完整")}
                            data=try JSONSerialization.data(withJSONObject:["port":h.transportPort(),"running":running.count,"pending":pending.count,"nodes":cat.nodes.count])
                        }else if CommandLine.arguments[1]=="--speech-nodes" {
                            let c=try Client(Studio.loop,gateway)
                            let nodes=try await c.get("object_info")
                            let list=nodes.keys.filter{key in ["musetalk","lipsync","wav2lip","latentsync","s2v","infinitetalk","talkinghead","口型"].contains{key.lowercased().contains($0)}}.sorted()
                            var schemas=Obj()
                            for name in list+["MiniMaxH3ImageToVideo","MiniMaxH3ReferenceToVideo","VHS_LoadVideo","LoadVideo","LoadAudio","SaveVideo","WanVideoModelLoader","UNETLoader","LoraLoaderModelOnly","AudioEncoderLoader"] {
                                if let node=nodes[name] as? Obj,let input=node["input"] as? Obj {
                                    var fields=input["required"] as? Obj ?? [:]
                                    for (k,v) in fields {
                                        if let choices=(v as? [Any])?.first as? [String] {
                                            fields[k]=choices.filter{$0.lowercased().contains("talk") || $0.lowercased().contains("lip") || $0.lowercased().contains("wav2") || $0.lowercased().contains("h3")}
                                        }
                                    }
                                    schemas[name]=["inputs":fields,"output":node["output"] ?? [],"api":node["api_node"] ?? false]
                                }
                            }
                            data=try JSONSerialization.data(withJSONObject:schemas)
                        }else if CommandLine.arguments[1]=="--resource-status" {
                            data=try JSONEncoder().encode(await t.resourceReport())
                        }else{
                            data=try JSONEncoder().encode(await t.diskReport())
                        }
                        print(String(decoding:data,as:UTF8.self))
                        t.stop()
                    }catch{t.stop();throw error}
                    exit(0)
                }catch{print(error.localizedDescription);exit(1)}
            }
            RunLoop.main.run()
            return
        }
        if CommandLine.arguments.count==3,CommandLine.arguments[1]=="--check-posts" {
            let app=NSApplication.shared
            app.setActivationPolicy(.accessory)
            Task { @MainActor in
                do {
                    var book=PostBook(file:PublisherStore.root.appendingPathComponent("任务.json"))
                    try book.load()
                    let jobs=book.jobs.filter{$0.canCheck && $0.copy.title==CommandLine.arguments[2]}
                    let found=await PostReader.probe(jobs)
                    for job in jobs {print(job.target.rawValue,found[job.id]?.outcome.rawValue ?? "无法核对")}
                    exit(jobs.isEmpty ? 2:0)
                }catch{exit(1)}
            }
            app.run()
            return
        }
        if CommandLine.arguments.count==5,CommandLine.arguments[1]=="--caption-check" {
            let app=NSApplication.shared
            let file=URL(fileURLWithPath:CommandLine.arguments[2])
            let root=URL(fileURLWithPath:CommandLine.arguments[3])
            Task { @MainActor in
                do {
                    let take=Take(url:file,availableFrames:96,signature:"caption-check")
                    let shot=Reel(caption:CommandLine.arguments[4],end:96,takes:[take],choice:take.id)
                    let part=Chapter(shots:[shot])
                    let book=Drama(title:"画内字幕校验",parts:[part])
                    let result=try await SeriesMix.export(book,0..<1,burn:true,root:root)
                    print(result.path);exit(0)
                }catch{print(error);exit(1)}
            }
            app.run()
            return
        }
        if CommandLine.arguments.count==4,CommandLine.arguments[1]=="--editing-check" {
            let app=NSApplication.shared
            let file=URL(fileURLWithPath:CommandLine.arguments[2])
            let root=URL(fileURLWithPath:CommandLine.arguments[3])
            Task { @MainActor in
                do {
                    let take=Take(url:file,availableFrames:120,signature:"local")
                    let shot=Reel(end:96,takes:[take],choice:take.id)
                    var part=Chapter(shots:[shot])
                    var a=part.pieces[0],b=a
                    a.high=48;a.effect="破风";a.hit=14;a.music="紧张"
                    b.id=UUID();b.low=48;b.transition="淡出";b.music="燃点"
                    part.montage=[a,b]
                    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
                    part.music=try await SoundStage.score(part,folder:root);part.musicKey="check"
                    let book=Drama(title:"剪辑工作室本机校验",parts:[part],exportStems:true)
                    let result=try await SeriesMix.export(book,0..<1,burn:false,root:root)
                    print(result.path);exit(0)
                }catch{print(error);exit(1)}
            }
            app.run()
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-voices"]){
            do {
                for var book in try DramaDB.list() where book.parts.count>1 {
                    do {
                        _ = try book.castEnsemble()
                        let cast=book.art.filter{$0.vocal && $0.voiceOwner != nil}
                        let groups=Dictionary(grouping:cast,by:{$0.voiceOwner!})
                        for group in groups.values {
                            let names=Set(group.map{$0.name})
                            if names.count>1 {print(book.title,names.sorted(),Set(group.compactMap{$0.voiceToken}).sorted())}
                        }
                        print(book.title,"episodes",book.parts.count,"owners",groups.count,"profiles",book.voiceEditions?.count ?? 0)
                    } catch {print(book.title,"REVIEW",error.localizedDescription)}
                }
                exit(0)
            } catch {exit(1)}
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-appearance"]){
            do{
                for book in try DramaDB.list(){
                    let items=book.art.filter{!$0.appearance.temporary.isEmpty}
                    guard !items.isEmpty else{continue}
                    print(book.title,items.count)
                    for a in items{
                        print(a.kind,a.name,a.appearance.base,"|",a.appearance.temporary)
                        if a.drawingPrompt==nil && a.appearance.temporary.components(separatedBy:"；").contains(where:{!$0.isEmpty && book.standardBody(a).contains($0)}){print("REVIEW",a.id)}
                    }
                    for e in book.parts.indices{
                        for i in book.parts[e].shots.indices{
                            let shot=book.parts[e].shots[i]
                            guard items.contains(where:{shot.refs.contains($0.id)}) else{continue}
                            let c=book.captureCheck(e,i)
                            print("shot",e+1,i+1,"unchanged",c.prompt==(book.sceneLock==true ? shot.captureOnly.framePrompt:shot.captureOnly.prompt),"assets",c.cueAssets.filter{a in items.contains{$0.id==a.id}}.map(\.detail),"petal",c.guide.contains("桃花") || c.prompt.contains("桃花"))
                        }
                    }
                }
            }catch{print(error.localizedDescription);exit(1)}
            return
        }
        if CommandLine.arguments.count==3,CommandLine.arguments[1]=="--verify-evo",let index=Int(CommandLine.arguments[2]),(0...13).contains(index){
            let small=index<6 || index==12
            Evo.page=index>=12 ? 6:index%6;verifyHome(page:7,width:small ? 1100:2240,height:small ? 690:1260);return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-resources"]){verifyHome(resources:true,width:1000,height:620);return}
        if CommandLine.arguments.count==2,let page=["--verify-evolution":7,"--verify-gallery":4,"--verify-posts":3,"--verify-settings":2][CommandLine.arguments[1]] {
            verifyHome(page:page,width:1360,height:860);return
        }
        if CommandLine.arguments.count==3 && CommandLine.arguments[1]=="--verify-desk" {
            let mode=CommandLine.arguments[2]
            if mode=="notice" || mode=="compact" {
                verifyHome(page:5,desk:mode,width:mode=="notice" ? 1320:810,height:mode=="notice" ? 920:610);return
            }
            verifyHome(page:5,desk:mode,width:mode=="grid" ? 394:mode=="full" ? 2240:1100,height:mode=="grid" ? 460:mode=="full" ? 1260:760);return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-create"]){verifyHome(page:5,width:1360,height:860);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-create-small"]){verifyHome(page:5,width:1100,height:690);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-create-full"]){verifyHome(page:5,width:2240,height:1260);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-home-small"]){verifyHome(width:1100,height:690);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-home-full"]){verifyHome(width:2240,height:1260);return}
        if CommandLine.arguments.count==3 && CommandLine.arguments[1]=="--verify-tool",
           let tool=["film":"文生视频","draw":"文生图","first":"首帧视频","ref":"参考图视频","imitate":"视频模仿","api":"API 工作流","full":"文生视频"][CommandLine.arguments[2]] {
            let large=CommandLine.arguments[2]=="full"
            verifyHome(page:0,tool:tool,width:large ? 2240:1100,height:large ? 1260:690)
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-styles"]){verifyHome(page:5,styles:true,width:775,height:353);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-voices"]){verifyHome(voices:true,width:740,height:540);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-mask"]){verifyHome(page:5,mask:true,width:760,height:570);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-wardrobe"]){verifyHome(page:5,guides:true,wardrobe:true,width:900,height:620);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-guides"]){verifyHome(page:5,guides:true,width:900,height:620);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-dispatch"]){verifyHome(page:5,dispatch:true,width:850,height:605);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-automatic"]){verifyHome(page:5,automatic:true,width:810,height:540);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-home"]){verifyHome();return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-tasks"]){verifyHome(tasks:true,width:1360,height:860);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-tasks-full"]){verifyHome(tasks:true,width:2240,height:1260);return}
        if CommandLine.arguments.dropFirst().elementsEqual(["--verify-tasks-small"]){verifyHome(tasks:true,width:1100,height:690);return}
        ZJApp.main()
    }
}
#endif
