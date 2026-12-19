import Foundation
import AppKit

/// Public, independently verified server key. Never accept a key supplied by the connection itself.
struct PinnedHost {
    let host:String, port:String, publicKey:String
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
final class Tunnel {
    let ssh=Process(), input=Pipe(), output=Pipe()
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    func stop(){
        try? input.fileHandleForWriting.close()
        if ssh.isRunning {ssh.terminate()}
        try? FileManager.default.removeItem(at:dir)
    }
    deinit {stop()}
    func start(_ h:PinnedHost, password:String) async throws ->String {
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
        ssh.arguments=["-F","/dev/null","-C","-T","-p",h.port,"-o","UserKnownHostsFile="+known.path,
            "-o","GlobalKnownHostsFile=/dev/null","-o","HostKeyAlias=zhijia-instance",
            "-o","StrictHostKeyChecking=yes","-o","HostKeyAlgorithms=ssh-ed25519",
            "-o","PreferredAuthentications=password","-o","NumberOfPasswordPrompts=1",
            "-o","ForwardAgent=no","-o","ConnectTimeout=15","-o","ServerAliveInterval=15",
            "-o","ServerAliveCountMax=3","-o","ExitOnForwardFailure=yes",
            "-L","127.0.0.1:18189:127.0.0.1:8188","root@"+h.host,
            "test -s /root/.yanhuo/pass && printf 'ZJ_GATE:%s\\n' \"$(cat /root/.yanhuo/pass)\" && cat >/dev/null"]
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
            if log.contains("address already in use"){throw Issue("本机 18189 端口已占用，请检查是否已有隧道。")}
            if log.contains("timed out"){throw Issue("SSH 连接超时，请检查网络及实例状态。")}
            if log.contains("closed") || log.contains("reset"){throw Issue("SSH 连接被服务器或网络关闭。")}
            if log.contains("refused"){throw Issue("SSH 服务拒绝连接，请检查实例端口。")}
            throw Issue("SSH 已结束。请检查实例运行状态和烟火AI网关启动情况。")
        }.value
    }
}
#if !TESTING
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
        ZJApp.main()
    }
}
#endif
