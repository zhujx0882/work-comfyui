import SwiftUI

struct PowerPanel: View {
    @ObservedObject var s:Studio
    @State private var starting=false
    @State private var stopping=false
    @State private var removing=false
    @State private var advanced=false
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Label("优云实例",systemImage:"power").font(.headline)
                Spacer()
                if s.managed {
                    Text(s.boundID).font(.body.monospaced()).textSelection(.enabled)
                    Button("刷新"){s.perform{try await s.checkCloud()}}
                }else{
                    Link("获取优云 API 密钥 ↗",destination:URL(string:"https://console.compshare.cn/uaccount/api_manage")!)
                }
            }
            if s.managed {
                Text(s.cloudInfo).foregroundStyle(teal).textSelection(.enabled)
                HStack {
                    Button("开机并连接"){starting=true}.solid().disabled(s.ready)
                    Button("仅连接"){s.perform{try await s.cloudConnect(start:false)}}.disabled(s.ready)
                    Spacer()
                    Button("关机…"){stopping=true}
                    Button("解除绑定…"){removing=true}
                }
                ShutdownOptions(s:s)
                Text("确认生成后可自动开机。已经开机的外部实例只连接，结束时保留。").font(.callout).foregroundStyle(.secondary)
            }else{
                Text("绑定一次，即可在智驾里开关机、连接并检查工作流。只想记住 SSH 密码，可直接用下方的 SSH 连接。").font(.callout).foregroundStyle(.secondary)
                TextField("优云实例 ID · uhost-…",text:$s.instanceID)
                HStack {
                    SecureField("账户 API 公钥 · PublicKey",text:$s.cloudPublic)
                    SecureField("账户 API 私钥 · PrivateKey",text:$s.cloudPrivate)
                }
                DisclosureGroup("多个项目时指定项目 ID",isExpanded:$advanced){
                    TextField("项目 ID · org-…",text:$s.projectID)
                }
                HStack{
                    Button("验证并保存到钥匙串"){s.perform{try await s.bindCloud()}}.solid()
                        .disabled(s.cloudPublic.clean.isEmpty || s.cloudPrivate.clean.isEmpty || s.instanceID.clean.isEmpty)
                    Text("只读验证，不开机。请使用独立的最小权限密钥。").font(.callout).foregroundStyle(.secondary)
                }
            }
            if !s.times.marks.isEmpty {
                Divider()
                DisclosureGroup("本次耗时 · "+(s.times.marks.last ?? "")){
                    Text(s.times.summary).font(.callout.monospacedDigit()).textSelection(.enabled)
                }
            }
        }.panel()
        .alert("启动并连接这台按量实例？",isPresented:$starting){
            Button("取消",role:.cancel){}
            Button("开机并连接"){s.perform{try await s.cloudConnect(start:true)}}
        }message:{Text("\(s.boundID) · 按优云当前费率计费。若需要开机，最晚约 \(s.minutes) 分钟关机，届时即使正在生成也可能中断。已运行的外部实例不更改定时计划。")}
        .alert("关闭优云实例？",isPresented:$stopping){
            Button("取消",role:.cancel){}
            Button("确认关机",role:.destructive){s.perform{try await s.stopCloud()}}
        }message:{Text("\(s.boundID) · 关机会中断未保存的远程工作。若当前离线，无法检查其他任务，请先确认无人使用。")}
        .alert("解除本机绑定？",isPresented:$removing){
            Button("取消",role:.cancel){}
            Button("解除绑定",role:.destructive){do{try s.clearCloud()}catch{s.error=error.localizedDescription}}
        }message:{Text("移除本机保存的优云 API 密钥，不会关闭云主机。已有的云端定时关机仍然生效。")}
    }
}

struct ShutdownOptions:View {
    @ObservedObject var s:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack{
                Toggle("空闲 30 分钟后关机",isOn:$s.autoStop).toggleStyle(.switch)
                Spacer()
                if let lease=s.lease {
                    Text("最晚关机 "+Date(timeIntervalSince1970:Double(lease.deadline)).formatted(date:.abbreviated,time:.shortened))
                }else{
                    Picker("本次开机最长",selection:$s.minutes){
                        ForEach([15,30,60,90,120,180,240,360],id:\.self){Text("\($0) 分钟").tag($0)}
                    }.frame(width:220)
                }
            }
            if s.autoStop {
                Text("全部下载校验后开始计时。有新任务则重新计时，等待期间仍计费。").font(.callout)
                if s.lease.map({Double($0.deadline)-Date().timeIntervalSince1970<=1800}) ?? (s.minutes<=30) {
                    Text("最晚关机时间优先，可能等不满 30 分钟。").foregroundStyle(.orange)
                }
            }
            Text("只管理智驾本次开机。平台到点直接关机，长片请预留生成和等待时间。")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
