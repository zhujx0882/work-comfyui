import SwiftUI

private struct PowerAction:ButtonStyle {
    let color:Color
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.system(size:14,weight:.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal,14).frame(height:36)
            .background(color.opacity(configuration.isPressed ? 0.78:1),in:RoundedRectangle(cornerRadius:10))
            .opacity(enabled ? 1:0.45)
            .contentShape(RoundedRectangle(cornerRadius:10))
    }
}

struct PowerPanel: View {
    @ObservedObject var s:Studio
    var film:FilmSnapshot?=nil
    var now:Double=0
    @State private var starting=false
    @State private var stopping=false
    @State private var removing=false
    @State private var advanced=false
    var compact=false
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
                if let film,film.alive {
                    Text(film.outdated(now) ? "后台优云状态待核实":"后台优云 · "+film.power+" · "+film.clock(film.checked))
                        .foregroundStyle(iris)
                    Text("后台独立运行，不需要在这里重复连接。").font(.callout)
                }
                if s.cloudInfo != "尚未查询" || film?.alive != true {
                    Text("工作台查询 · "+s.cloudInfo).foregroundStyle(iris).textSelection(.enabled)
                }
                HStack {
                    Button{starting=true} label:{Label("开机并连接",systemImage:"power")}
                        .buttonStyle(PowerAction(color:Color(red:0.02,green:0.48,blue:0.33))).disabled(s.ready)
                    Button{s.perform{try await s.cloudConnect(start:false)}} label:{Label("仅连接",systemImage:"link")}
                        .buttonStyle(PowerAction(color:Color(red:0.13,green:0.35,blue:0.8))).disabled(s.ready)
                    Spacer()
                    Button{stopping=true} label:{Label("关机",systemImage:"power")}
                        .buttonStyle(PowerAction(color:Color(red:0.79,green:0.14,blue:0.21)))
                    Button("解除绑定…"){removing=true}
                }
                if !compact {StorageCard(s:s);ShutdownOptions(s:s)}
                Text("确认生成后可自动开机。已经开机的外部实例只连接，结束时保留。").font(.callout).foregroundStyle(.secondary)
            }else{
                Text("绑定一次，即可在智驾里开关机、连接并检查工作流。只想记住 SSH 密码，可前往「连接环境」。").font(.callout).foregroundStyle(.secondary)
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
            Button("开机并连接"){s.perform{try await s.startForEditing()}}
        }message:{Text("\(s.boundID) · 按优云当前费率计费。智驾不会设置强制定时。"+(s.autoStop ? "仅调试时，连续空闲 60 分钟才关机。":"自动关机已关闭。")+"退出或断网可能继续计费。")}
        .alert("关闭优云实例？",isPresented:$stopping){
            Button("取消",role:.cancel){}
            Button("确认关机",role:.destructive){s.perform{try await s.stopCloud()}}
        }message:{Text("\(s.boundID) · 关机会中断未保存的远程工作。将复查 ComfyUI 队列，有任务或无法确认时不会关机。")}
        .alert("解除本机绑定？",isPresented:$removing){
            Button("取消",role:.cancel){}
            Button("解除绑定",role:.destructive){do{try s.clearCloud()}catch{s.error=error.localizedDescription}}
        }message:{Text("移除本机保存的优云 API 密钥，不会关闭云主机。已有的云端定时关机仍然生效。")}
    }
}

struct ShutdownOptions:View {
    @ObservedObject var s:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Label("任务运行或排队时保持开机",systemImage:"shield.checkered")
                    .font(.callout.weight(.semibold)).foregroundStyle(iris)
                Spacer()
                Toggle("空闲自动关机",isOn:$s.autoStop).toggleStyle(.switch).disabled(s.busy)
            }
            if s.autoStop {
                DownloadIdleControl(s:s)
                Text("后台监控会接管已绑定的优云实例。退出智驾后仍可运行，需保持 Mac 开机、登录并联网。")
                    .font(.callout).foregroundStyle(.secondary)
            }else{
                Text("自动关机已关闭，请及时手动关机以结束计费。").font(.callout).foregroundStyle(.orange)
            }
        }
    }
}

struct DownloadIdleControl:View {
    @ObservedObject var s:Studio
    @State private var editing=false
    @State private var draft=""
    private var minutes:Int? {
        guard let n=Int(draft.clean),DownloadIdle.bounds.contains(n) else{return nil}
        return n
    }
    var body:some View {
        VStack(alignment:.leading,spacing:7){
            HStack {
                Text("全部下载后连续空闲").font(.callout)
                Text("\(s.idleMinutes) 分钟后关机").bold().foregroundStyle(iris)
                Button(editing ? "取消":"调整时长"){
                    draft=String(s.idleMinutes);editing.toggle()
                }
                if s.idleMinutes != DownloadIdle.standard {
                    Button("恢复 30 分钟"){s.applyIdleMinutes(DownloadIdle.standard);editing=false}
                }
            }
            if editing {
                HStack {
                    ForEach([5,15,30,60,120],id:\.self){n in
                        Button("\(n)"){draft=String(n)}
                    }
                    TextField("分钟",text:$draft).frame(width:62).onSubmit{apply()}
                    Text("分钟")
                    Button("应用"){apply()}.disabled(minutes==nil)
                }
                Text(minutes==nil ? "请输入 1 至 1440 的整数。":"已空闲的时间会保留。若已达到新时长，复查队列后将关机。")
                    .font(.caption).foregroundStyle(minutes==nil ? Color.orange:Color.secondary)
            }
            Text("默认 30 分钟 · 仅开机调试仍为 60 分钟。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func apply(){
        guard let minutes else{return}
        s.applyIdleMinutes(minutes);editing=false
    }
}
