import Foundation
import Darwin

struct TrafficSample:Codable {
    let device:String
    let time:Double
    let rx,tx:UInt64
    struct Rate {
        let down,up:Double
        static func label(_ value:Double)->String {
            if value>=1_000_000_000 {return String(format:"%.2f GB/s",value/1e9)}
            if value>=1_000_000 {return String(format:"%.2f MB/s",value/1e6)}
            if value>=1_000 {return String(format:"%.1f KB/s",value/1000)}
            return String(format:"%.0f B/s",value)
        }
    }
    func rate(since last:TrafficSample?)->Rate? {
        guard let last,last.device==device,rx>=last.rx,tx>=last.tx else{return nil}
        let dt=time-last.time
        guard dt>=0.2,dt<=30 else{return nil}
        return Rate(down:Double(rx-last.rx)/dt,up:Double(tx-last.tx)/dt)
    }
    static func mac()->Self? {
        // The physical link already includes traffic carried by VPN tunnels.
        var mib:[Int32]=[CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0]
        var size=0
        guard sysctl(&mib,6,nil,&size,nil,0)==0,size>0 else{return nil}
        var bytes=Data(count:size)
        guard bytes.withUnsafeMutableBytes({sysctl(&mib,6,$0.baseAddress,&size,nil,0)})==0 else{return nil}
        var devices=[String](),rx:UInt64=0,tx:UInt64=0
        bytes.withUnsafeBytes{(buf:UnsafeRawBufferPointer) in
            var offset=0
            while offset+4<=size {
                let length=Int(buf.loadUnaligned(fromByteOffset:offset,as:UInt16.self))
                guard length>=4,offset+length<=size else{return}
                defer{offset+=length}
                guard buf[offset+3]==RTM_IFINFO2,length>=MemoryLayout<if_msghdr2>.size else{continue}
                let row=buf.loadUnaligned(fromByteOffset:offset,as:if_msghdr2.self)
                var name=[CChar](repeating:0,count:Int(IF_NAMESIZE))
                guard row.ifm_flags & IFF_UP != 0,row.ifm_flags & IFF_RUNNING != 0,
                      if_indextoname(UInt32(row.ifm_index),&name) != nil else{continue}
                let id=String(cString:name)
                guard id.hasPrefix("en"),row.ifm_data.ifi_ibytes>0 || row.ifm_data.ifi_obytes>0 else{continue}
                devices.append(id);rx+=row.ifm_data.ifi_ibytes;tx+=row.ifm_data.ifi_obytes
            }
        }
        return devices.isEmpty ? nil:Self(device:devices.sorted().joined(separator:"+"),time:ProcessInfo.processInfo.systemUptime,rx:rx,tx:tx)
    }
}

import SwiftUI

extension Tunnel {
    // One lightweight stream on the existing connection, no new instance or login.
    func networkStream()->AsyncStream<TrafficSample?> {
        AsyncStream(bufferingPolicy:.bufferingNewest(1)){continuation in
            guard ssh.isRunning,let file=Bundle.main.url(forResource:"network_meter",withExtension:"py"),
                  let source=try? FileHandle(forReadingFrom:file) else{continuation.finish();return}
            defer{try? source.close()}
            let proc=Process(),output=Pipe()
            proc.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
            proc.arguments=["-F","/dev/null","-T","-S",socket,"-o","BatchMode=yes","-o","ProxyCommand=/usr/bin/false","root@zhijia-instance","python3","-u","-"]
            proc.standardInput=source;proc.standardOutput=output;proc.standardError=FileHandle.nullDevice
            do {try proc.run()}catch{continuation.finish();return}
            let reader=Task.detached {
                defer{continuation.finish()}
                do {
                    for try await line in output.fileHandleForReading.bytes.lines {
                        if Task.isCancelled {break}
                        continuation.yield(try? JSONDecoder().decode(TrafficSample.self,from:Data(line.utf8)))
                    }
                } catch {}
            }
            continuation.onTermination={_ in
                reader.cancel()
                if proc.isRunning {proc.terminate()}
            }
        }
    }
}

private struct TrafficWindow {
    var sample:TrafficSample?
    var rate:TrafficSample.Rate?
    var received:Date?
    mutating func push(_ next:TrafficSample?) {
        rate=next?.rate(since:sample);sample=next;received=next==nil ? nil:Date()
    }
    var stale:Bool {received.map{Date().timeIntervalSince($0)>8} ?? false}
    var stamp:String {received?.formatted(date:.omitted,time:.standard) ?? "—"}
}

struct NetworkMeter:View {
    @ObservedObject var s:Studio
    @State private var mac=TrafficWindow()
    @State private var cloud=TrafficWindow()
    @Environment(\.studioLayout) private var layout
    @State private var details=false
    private var key:String {s.ready ? s.tunnel?.socket ?? "":""}
    private func row(_ title:String,_ window:TrafficWindow,offline:Bool=false)->some View {
        HStack(spacing:6){
            Text(title).foregroundStyle(ink).bold().frame(width:32,alignment:.leading)
            if offline || window.stale || window.rate==nil {
                Text(offline ? "未连接":window.stale ? "更新延迟":"采样中…")
                    .foregroundStyle(window.stale && !offline ? Color.orange:Color.secondary).frame(width:176,alignment:.leading)
            } else if let rate=window.rate {
                Text("↑ "+TrafficSample.Rate.label(rate.up)).foregroundStyle(iris).frame(width:85,alignment:.leading)
                Text("↓ "+TrafficSample.Rate.label(rate.down)).foregroundStyle(aqua).frame(width:85,alignment:.leading)
            }
        }.font(.system(size:12,weight:.medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.85)
    }
    private var panel:some View {
            VStack(alignment:.leading,spacing:10){
                Text("实时网速    ↑ 上传    ↓ 下载").font(.headline)
                row("Mac",mac)
                Text("本机网卡 "+(mac.sample?.device ?? "—")+" · "+mac.stamp)
                row("优云",cloud,offline:key.isEmpty)
                Text("实例网卡 "+(cloud.sample?.device ?? "—")+" · "+cloud.stamp)
                Text("按两端网卡的总流量计算，包含其他应用。Mac 每秒采样，优云每 2 秒采样。网速不代表单个任务的传输速度或线路上限。")
                if key.isEmpty {Text("通过智驾 SSH 连接优云后显示实例网速。")}
            }.font(.callout).foregroundStyle(.secondary).frame(width:310,alignment:.leading).fixedSize(horizontal:false,vertical:true).padding(16)
    }
    var body:some View {
        Button{details.toggle()}label:{
            Group{
                if layout.size.width>=1430 {
                HStack(spacing:10){row("Mac",mac);Divider().frame(height:13);row("优云",cloud,offline:key.isEmpty)}.fixedSize()
                } else {
                VStack(alignment:.leading,spacing:2){row("Mac",mac);row("优云",cloud,offline:key.isEmpty)}.fixedSize()
                }
            }.padding(.horizontal,9).padding(.vertical,4).background(soft,in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).help("↑ 上传   ↓ 下载 · 点击查看网卡和采样时间")
        .popover(isPresented:$details){
            panel
        }
        .task {
            while !Task.isCancelled {
                mac.push(TrafficSample.mac())
                do{try await Task.sleep(for:.seconds(1))}catch{return}
            }
        }
        .task(id:key){
            cloud=TrafficWindow()
            guard !key.isEmpty,let session=s.tunnel else{return}
            while !Task.isCancelled && session===s.tunnel && s.ready {
                for await sample in session.networkStream(){
                    guard !Task.isCancelled,session===s.tunnel,s.ready else{return}
                    cloud.push(sample)
                }
                if Task.isCancelled{return}
                cloud=TrafficWindow()
                do{try await Task.sleep(for:.seconds(8))}catch{return}
            }
        }
    }
}
