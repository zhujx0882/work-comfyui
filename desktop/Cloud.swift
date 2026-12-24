import Foundation
import CryptoKit
extension PinnedHost {
    var binding:String {
        let bytes=Data("\(host):\(port) \(publicKey)".utf8)
        return SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined()
    }
}

struct CloudAccount:Codable {
    let id:String
    var project:String
    let publicKey:String
    let privateKey:String
    let binding:String
    static let vaultName="compshare/managed-instance"
    static func read() ->Self? {
        try? JSONDecoder().decode(Self.self,from:Data(Vault.get(vaultName).utf8))
    }
    func store() throws {
        try Vault.put(Self.vaultName,String(decoding:try JSONEncoder().encode(self),as:UTF8.self))
    }
}
struct Machine {
    let id:String, region:String, zone:String, state:String, charge:String, image:String
    let deadline:Int, epoch:Int, stoppedAt:Int, releaseAt:Int
    let spot:Bool, command:String, credential:String
    let hourly:Double?
    init(_ row:Obj, expected:String) throws {
        guard let id=row["UHostId"] as? String, id==expected,
              let region=row["Region"] as? String,!region.isEmpty,
              let zone=row["Zone"] as? String,!zone.isEmpty,
              let state=row["State"] as? String,!state.isEmpty else {
            throw Issue("实例信息不完整或实例 ID 不匹配，未执行电源操作。")
        }
        self.id=id;self.region=region;self.zone=zone;self.state=state
        charge=row["ChargeType"] as? String ?? ""
        image=row["CompShareImageName"] as? String ?? ""
        deadline=(row["SchedulerStopTime"] as? NSNumber)?.intValue ?? 0
        epoch=(row["StartTime"] as? NSNumber)?.intValue ?? 0
        stoppedAt=(row["StopTime"] as? Int) ?? 0
        releaseAt=(row["ReleaseTime"] as? Int) ?? 0
        spot=row["IsSpot"] as? Bool ?? false
        command=row["SshLoginCommand"] as? String ?? ""
        credential=row["Password"] as? String ?? ""
        if let compute=row["InstancePrice"] as? NSNumber,compute.doubleValue>0 {
            hourly=compute.doubleValue+((row["CompShareImagePrice"] as? NSNumber)?.doubleValue ?? 0)+((row["DiskPrice"] as? NSNumber)?.doubleValue ?? 0)
        }else{hourly=nil}
    }
    var sshPassword:String? {
        guard !credential.isEmpty,let data=Data(base64Encoded:credential),
              let value=String(data:data,encoding:.utf8),!value.isEmpty else{return nil}
        return value
    }
    var label:String {
        let text=["Running":"运行中","Starting":"启动中","Stopped":"已关机","Stopping":"关机中"][state] ?? state
        let fee=hourly.map{String(format:" · 约 ¥%.2f/小时",$0)} ?? ""
        let timer=deadline>Int(Date().timeIntervalSince1970) && state=="Running" ? " · 定时关机 "+Date(timeIntervalSince1970:Double(deadline)).formatted(date:.omitted,time:.shortened) : ""
        return text+" · "+image+fee+timer
    }
    func requireNoTimer() throws {
        guard deadline<=Int(Date().timeIntervalSince1970) else {
            throw Issue("优云仍有定时关机，可能中断生成。请先在控制台取消定时关机，再继续。")
        }
    }
    func checkStart()throws {
        try requireNoTimer()
        guard state=="Stopped",charge.lowercased()=="postpay",!spot,image.lowercased().contains("烟火") else {
            throw Issue("只支持已关机、非抢占的按量烟火AI 实例。请核对镜像及计费方式。")
        }
    }
}
struct Lease:Codable,Equatable {
    let id:String,epoch:Int,deadline:Int
    func matches(_ m:Machine)->Bool {
        m.id==id && m.state=="Running" && epoch>0 && m.epoch==epoch && deadline==m.deadline
    }
}

// GetBalance is account-wide. Never subtract the local instance estimates from it.
struct CloudBalance:Equatable {
    let amount:Decimal
    let available:Bool
    var label:String { available ? "可用余额":"账户余额" }
    var money:String {
        let formatter=NumberFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator=false
        formatter.minimumFractionDigits=2
        formatter.maximumFractionDigits=2
        formatter.roundingMode = .halfUp
        let number=NSDecimalNumber(decimal:amount)
        return "¥"+(formatter.string(from:number) ?? number.stringValue)
    }
    init(_ body:Obj)throws {
        // The API model nests the amounts in AccountInfo, older replies put them at the root.
        let fields=body["AccountInfo"] as? Obj ?? body
        available=fields["AmountAvailable"] != nil
        let raw=fields[available ? "AmountAvailable":"Amount"]
        let string:String
        if let s=raw as? String {string=s.clean}
        else if let n=raw as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(){string=n.stringValue}
        else {string=""}
        guard string.range(of:#"^[+-]?[0-9]{1,20}(\.[0-9]{1,16})?$"#,options:.regularExpression) != nil,
              let value=Decimal(string:string,locale:Locale(identifier:"en_US_POSIX")),!value.isNaN else {
            throw Issue("优云未返回有效的余额金额，请到财务中心核对。")
        }
        amount=value
    }
}

struct CloudAPI {
    enum Action:String {
        case projects="GetProjectList", describe="DescribeCompShareInstance", balance="GetBalance"
        case start="StartCompShareInstance", stop="StopCompShareInstance"
    }
    var account:CloudAccount
    #if TESTING
    var mock:((Action,[String:String]) async throws ->Obj)?
    #endif
    // UCloud's documented signature for flat request fields. Never send the private key.
    static func signature(_ fields:[String:String],secret:String)->String {
        let raw=fields.keys.sorted().map{$0+fields[$0]!}.joined()+secret
        return Insecure.SHA1.hash(data:Data(raw.utf8)).map{String(format:"%02x",$0)}.joined()
    }
    func call(_ action:Action,_ input:[String:String]=[:]) async throws ->Obj {
        var fields=input
        fields["Action"]=action.rawValue
        if action != .projects && action != .balance {fields["ProjectId"]=account.project}
        #if TESTING
        guard let mock else{throw Issue("测试不能访问真实优云。")}
        return try await mock(action,fields)
        #else
        fields["PublicKey"]=account.publicKey
        fields["Signature"]=Self.signature(fields,secret:account.privateKey)
        var u=URLComponents()
        u.queryItems=fields.keys.sorted().map{URLQueryItem(name:$0,value:fields[$0])}
        var r=URLRequest(url:URL(string:"https://api.compshare.cn")!,timeoutInterval:20)
        r.httpMethod="POST"
        r.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        r.httpBody=u.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B").data(using:.utf8)
        let (data,response)=try await Client.session.data(for:r)
        guard let h=response as? HTTPURLResponse,h.statusCode==200 else {throw Issue("优云请求未确认，请刷新实例状态。")}
        let body=try obj(data)
        guard let code=body["RetCode"] as? Int,code==0 else {
            if action == .balance {
                throw Issue("优云余额查询未获确认（\(body["RetCode"] as? Int ?? -1)），请核对账户查询权限。")
            }
            if action == .start,body["RetCode"] as? Int==226604 {
                throw Issue("优云 StartCompShareInstance 返回 226604（当前资源暂时不足），未启动实例。可稍后重试，或在控制台手动开机后点「连接并继续」。")
            }
            throw Issue("优云 \(action.rawValue) 返回 \(body["RetCode"] as? Int ?? -1)，请核对密钥、权限及实例状态。")
        }
        guard body["Action"] as? String==action.rawValue+"Response" else{throw Issue("优云响应与请求不匹配。")}
        return body
        #endif
    }
    mutating func resolveProject()async throws {
        if account.project.isEmpty {
            let projects=try await call(.projects)["ProjectSet"] as? [Obj] ?? []
            guard projects.count==1,let p=projects.first?["ProjectId"] as? String else {
                throw Issue("无法唯一确定项目，请填入优云项目 ID 后验证。")
            }
            account.project=p
        }
        guard account.project.range(of:"^org-[a-zA-Z0-9_-]+$",options:.regularExpression) != nil else {throw Issue("请核对优云项目 ID。")}
    }
    func balance()async throws ->CloudBalance {
        try CloudBalance(await call(.balance))
    }
    func describe()async throws ->Machine {
        guard account.id.range(of:"^uhost-[a-z0-9]+$",options:.regularExpression) != nil,!account.project.isEmpty else {throw Issue("请配置项目和实例 ID。")}
        let data=try await call(.describe,["UHostIds.0":account.id,"Limit":"1"])
        guard let rows=data["UHostSet"] as? [Obj],rows.count==1 else{throw Issue("未找到绑定实例，请检查项目或实例是否已回收。")}
        return try Machine(rows[0],expected:account.id)
    }
    func change(_ action:Action,_ m:Machine)async throws {
        guard m.id==account.id else{throw Issue("禁止操作其他实例。")}
        let args=["UHostId":m.id,"Region":m.region,"Zone":m.zone]
        switch action {
        case .start:try m.checkStart()
        case .stop:guard m.state=="Running" else{throw Issue("当前实例不在运行。")}
        default:throw Issue("电源操作不正确。")
        }
        let body=try await call(action,args)
        guard body["UHostId"] as? String==m.id else{throw Issue("优云未确认目标实例，请刷新。")}
    }
    func poll(_ desired:String,attempts:Int=40,interval:UInt64=4_000_000_000)async throws ->Machine {
        for i in 0..<attempts {
            if i>0 {try await Task.sleep(nanoseconds:interval)}
            do {
                let m=try await describe()
                if m.state==desired{return m}
            } catch is URLError {continue}
        }
        throw Issue("优云未在等待时间内确认 \(desired)，请到实例列表核对。")
    }
    func stop(_ machine:Machine)async throws ->Machine {
        do{try await change(.stop,machine)}
        catch {
            let latest=try await describe()
            if latest.state=="Stopped"{return latest}
            if latest.state != "Stopping"{throw error}
        }
        return try await poll("Stopped")
    }
    // Never schedule a platform stop. A fixed deadline cannot observe ComfyUI's queue.
    func confirmBoot(_ m:Machine,requested:Int,previous:Int)async throws ->Lease {
        // The first Running response can still carry the previous boot timestamp.
        // Bind only after two consistent reads for this new boot.
        var candidate:Lease?
        for i in 0..<8 {
            #if !TESTING
            if i>0 {try await Task.sleep(nanoseconds:2_000_000_000)}
            #endif
            let checked:Machine
            do {checked=try await describe()} catch is URLError {candidate=nil;continue}
            guard checked.state=="Running",checked.region==m.region,checked.zone==m.zone,checked.image==m.image else{
                throw Issue("实例状态已变化，请检查实例。")
            }
            try checked.requireNoTimer()
            let stamp=checked.epoch
            guard stamp>0,stamp != previous,stamp>=requested-30,stamp<=Int(Date().timeIntervalSince1970)+30 else{
                candidate=nil;continue
            }
            guard m.epoch==previous || m.epoch<requested-30 || m.epoch==stamp else {
                throw Issue("运行批次变化，请检查实例。")
            }
            let next=Lease(id:m.id,epoch:stamp,deadline:checked.deadline)
            if let candidate {
                guard candidate==next else{throw Issue("运行批次或定时计划发生变化。")}
                return next
            }
            candidate=next
        }
        throw Issue("未能核实本次启动时间。")
    }
}

extension Client {
    static func idle(_ q:Obj)->Bool {
        guard let r=q["queue_running"] as? [Any],let p=q["queue_pending"] as? [Any] else{return false}
        return r.isEmpty && p.isEmpty
    }
    func idle()async throws ->Bool {Self.idle(try await get("queue"))}
}
