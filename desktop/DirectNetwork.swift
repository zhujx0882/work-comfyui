import Foundation
import Network
import SystemConfiguration

enum DirectRoute {
    static func interface() throws ->String {
        func config(_ key:String)->[String:Any] {
            SCDynamicStoreCopyValue(nil,key as CFString) as? [String:Any] ?? [:]
        }
        let order=config("Setup:/Network/Global/IPv4")["ServiceOrder"] as? [String] ?? []
        for service in order {
            let state=config("State:/Network/Service/\(service)/IPv4")
            if let name=state["InterfaceName"] as? String,
               name.range(of:"^en[0-9]+$",options:.regularExpression) != nil,
               state["Router"] != nil {return name}
        }
        throw Issue("未找到可直连的网卡，请检查 Wi-Fi 或以太网。智驾不会切换到 VPN。")
    }
}

// In-process CONNECT relay. TLS remains between URLSession/WebKit and the origin.
final class DirectNetwork: @unchecked Sendable {
    static let shared=DirectNetwork()
    private let queue=DispatchQueue(label:"studio.direct")
    private let monitor=NWPathMonitor()
    private let listener:NWListener?
    private let token=UUID().uuidString
    private let ready=DispatchSemaphore(value:0)
    private init(){
        let p=NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
        listener=try? NWListener(using:p)
        monitor.start(queue:queue)
        listener?.newConnectionHandler={ [weak self] client in
            guard let self else {client.cancel();return}
            client.start(queue:self.queue)
            let session=DirectSession(client,self.queue)
            session.open(self.monitor.currentPath.availableInterfaces,self.token)
        }
        listener?.stateUpdateHandler={ [weak self] state in
            switch state {case .ready,.failed: self?.ready.signal();default:break}
        }
        listener?.start(queue:queue)
        if listener != nil {_=ready.wait(timeout:.now()+2)}
    }
    var config:ProxyConfiguration {
        // A closed loopback port fails closed if the listener couldn't start.
        var c=ProxyConfiguration(httpCONNECTProxy:.hostPort(host:"127.0.0.1",port:listener?.port ?? 1),tlsOptions:nil)
        c.applyCredential(username:"local",password:token)
        c.allowFailover=false
        return c
    }
}

private final class DirectSession: @unchecked Sendable {
    let client:NWConnection,queue:DispatchQueue
    var remote:NWConnection?
    var active=false
    init(_ client:NWConnection,_ queue:DispatchQueue){self.client=client;self.queue=queue}
    func close(){client.cancel();remote?.cancel();remote?.stateUpdateHandler=nil}
    func open(_ devices:[NWInterface],_ token:String){
        queue.asyncAfter(deadline:.now()+20){[weak self] in if self?.active==false {self?.close()}}
        guard let name=try? DirectRoute.interface(),let device=devices.first(where:{$0.name==name}) else {close();return}
        header(device,token,Data())
    }
    func header(_ device:NWInterface,_ token:String,_ prefix:Data){
        client.receive(minimumIncompleteLength:1,maximumLength:16384){data,_,done,error in
            guard let data,!done,error==nil,prefix.count+data.count<=32768 else {self.close();return}
            let bytes=prefix+data
            guard let end=bytes.range(of:Data("\r\n\r\n".utf8)) else {self.header(device,token,bytes);return}
            let lines=String(decoding:bytes[..<end.lowerBound],as:UTF8.self).components(separatedBy:"\r\n")
            let request=lines[0].split(separator:" ")
            guard request.count==3,request[0]=="CONNECT" else {self.close();return}
            let auth=Data(("local:"+token).utf8).base64EncodedString()
            guard lines.contains(where:{$0.lowercased().hasPrefix("proxy-authorization: basic ") && $0.hasSuffix(auth)}) else {
                let challenge="HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"Studio\"\r\nContent-Length: 0\r\n\r\n"
                self.client.send(content:Data(challenge.utf8),completion:.contentProcessed{error in
                    if error != nil {self.close()} else {self.header(device,token,Data())}
                });return
            }
            let dest=request[1].split(separator:":")
            guard dest.count==2,let n=UInt16(dest[1]),n>0,let port=NWEndpoint.Port(rawValue:n),
                  dest[0].range(of:"^[A-Za-z0-9.-]+$",options:.regularExpression) != nil else {self.close();return}
            let p=NWParameters.tcp
            p.requiredInterface=device;p.preferNoProxies=true
            let upstream=NWConnection(host:NWEndpoint.Host(String(dest[0])),port:port,using:p)
            self.remote=upstream
            upstream.stateUpdateHandler={state in
                switch state {
                case .ready:
                    guard !self.active else{return}
                    self.active=true
                    self.client.send(content:Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8),completion:.idempotent)
                    if end.upperBound<bytes.count {upstream.send(content:bytes[end.upperBound...],completion:.idempotent)}
                    self.pipe(self.client,upstream);self.pipe(upstream,self.client)
                case .failed,.cancelled,.waiting:self.close()
                default:break
                }
            }
            upstream.start(queue:self.queue)
        }
    }
    func pipe(_ from:NWConnection,_ to:NWConnection){
        from.receive(minimumIncompleteLength:1,maximumLength:131072){data,_,done,error in
            guard let data,!data.isEmpty else{self.close();return}
            to.send(content:data,completion:.contentProcessed{err in
                if done || error != nil || err != nil {self.close()} else {self.pipe(from,to)}
            })
        }
    }
}
