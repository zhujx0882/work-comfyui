import SwiftUI
import SQLite3
import AVFoundation
import ImageIO

struct CloudCopy:Codable,Hashable {
    let name:String,digest:String,size:Int64
    var video:Bool {name.hasSuffix(".mp4")}
    var known:Bool {
        name.range(of:#"^(?:clip_[0-9a-f]{32}_[0-9]{5,}_?\.mp4|Shot_[0-9]+_[0-9]{5,}_?\.mp4|Still_[0-9]+_[0-9]{5,}_?\.png)\z"#,options:.regularExpression) != nil &&
        digest.range(of:#"^[a-f0-9]{64}\z"#,options:.regularExpression) != nil && size>0
    }
}

struct CloudArchive {
    var files=[CloudCopy]()
    var local=[String:URL]()
    var owners=[String:Set<UUID>]()
    var names=[UUID:String]()
    var pending=Set<UUID>()
    var revision=0
    var projects:[UUID] {
        Set(files.filter{!$0.video}.flatMap{owners[$0.digest] ?? []}).sorted{
            (names[$0] ?? "",$0.uuidString)<(names[$1] ?? "",$1.uuidString)
        }
    }
    func eligible(_ f:CloudCopy,video:Bool,selected:Set<UUID>)->Bool {
        guard f.known,f.video==video,local[f.digest] != nil else{return false}
        if video {return true}
        guard let group=owners[f.digest],!group.isEmpty else{return false}
        return group.isSubset(of:selected) && group.isDisjoint(with:pending)
    }
    static func summary(_ files:[CloudCopy])->String {
        "\(files.count) 个 · "+ByteCountFormatter.string(fromByteCount:files.reduce(0){$0+$1.size},countStyle:.file)
    }
    // Resolve local filenames and job IDs across revisions, including copied assets
    // in renamed projects. A digest can belong to several independent projects.
    static func index(_ remote:[CloudCopy],videosOnly:Bool=false)throws->CloudArchive {
        var result=CloudArchive(files:remote)
        var jobOwners=[UUID:Set<UUID>](),paths=[URL:Set<UUID>]()
        let library=Project.library.resolvingSymlinksInPath().standardizedFileURL
        let jobs=Project.read(),known=Set(jobs.map(\.id))
        func collect(_ value:Any,_ owner:UUID) {
            if let dict=value as? Obj {for v in dict.values {collect(v,owner)}}
            else if let list=value as? [Any] {for v in list {collect(v,owner)}}
            else if let str=value as? String {
                if str.count==36,let id=UUID(uuidString:str),known.contains(id) {jobOwners[id,default:[]].insert(owner)}
                if str.hasPrefix("file:"),let url=URL(string:str),url.isFileURL,url.pathExtension.lowercased()=="png" {
                    paths[url,default:[]].insert(owner)
                }
            }
        }
        if !videosOnly {try DramaDB.openDB {db in
            var q:OpaquePointer?
            guard sqlite3_prepare_v2(db,"SELECT rev,data FROM drafts ORDER BY rev DESC",-1,&q,nil)==SQLITE_OK else{throw Issue("无法读取工程索引")}
            defer{sqlite3_finalize(q)}
            while true {
                let rc=sqlite3_step(q)
                if rc==SQLITE_DONE {break}
                guard rc==SQLITE_ROW,let raw=sqlite3_column_blob(q,1) else{throw Issue("工程索引不完整")}
                let data=Data(bytes:raw,count:Int(sqlite3_column_bytes(q,1)))
                let record=try obj(data)
                guard let key=record["id"] as? String,let id=UUID(uuidString:key) else{throw Issue("工程标识缺失")}
                if result.names[id]==nil {
                    let book=try JSONDecoder().decode(Drama.self,from:data)
                    result.names[id]=book.title
                    if book.inFlight {result.pending.insert(id)}
                }
                result.revision=max(result.revision,Int(sqlite3_column_int64(q,0)))
                collect(record,id)
            }
        }}
        for job in jobs {
            let ids=jobOwners[job.id] ?? []
            for i in job.shots.indices {
                if !videosOnly {paths[job.board(i),default:[]].formUnion(ids)}
                if job.png==true {paths[job.clip(i),default:[]].formUnion(ids)}
                else if i<job.cursor {paths[job.clip(i),default:[]].formUnion(ids)}
            }
            if job.completed {paths[job.finalURL,default:[]].formUnion(ids)}
        }
        let targets=Set(remote.map(\.digest))
        var cache=[URL:String]()
        for (path,ids) in paths {
            if videosOnly && path.pathExtension != "mp4" {continue}
            let file=path.resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(library.path+"/"),["png","mp4"].contains(file.pathExtension.lowercased()),
                  let hash=cache[file] ?? (try? PictureReview.hash(file)),targets.contains(hash) else{continue}
            cache[file]=hash
            result.local[hash]=file
            result.owners[hash,default:[]].formUnion(ids)
        }
        return result
    }

    static func verify(_ file:URL,_ copy:CloudCopy)async throws {
        guard file.pathExtension.lowercased()==(copy.video ? "mp4":"png"),
              try PictureReview.hash(file)==copy.digest else{throw Issue("本地文件变化，已保留云端副本")}
        if copy.video {
            let asset=AVURLAsset(url:file)
            let reader=try AVAssetReader(asset:asset)
            guard let track=try await asset.loadTracks(withMediaType:.video).first else{throw Issue("缺少视频轨")}
            let output=AVAssetReaderTrackOutput(track:track,outputSettings:nil)
            reader.add(output)
            guard reader.startReading() else{throw Issue("本地视频不可读")}
            var count=0
            while output.copyNextSampleBuffer() != nil {count+=1}
            guard count>0,reader.status == .completed else{throw Issue("本地视频读取未完成")}
        }else{
            guard let source=CGImageSourceCreateWithURL(file as CFURL,nil),
                  CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary) != nil,
                  CGImageSourceGetStatusAtIndex(source,0) == .statusComplete else{throw Issue("本地图片不完整")}
        }
    }
}

@MainActor extension Studio {
    func archiveConnection()async throws->(Tunnel,Client) {
        guard ready,active==nil,pending==nil,let t=tunnel,let c=client,
              connectedHost==(try cloudAPI()).account.binding,c.root.absoluteString==Studio.loop,
              try await c.idle(),t===tunnel else{throw Issue("请连接已绑定的优云实例，等待队列空闲后再清理。")}
        return (t,c)
    }
    func scanArchive(videosOnly:Bool=false)async throws->CloudArchive {
        let (t,_)=try await archiveConnection()
        let data=try await t.storageRequest(["archive-list"])
        let rows=try JSONDecoder().decode([CloudCopy].self,from:data)
        guard rows.allSatisfy(\.known),Set(rows.map(\.name)).count==rows.count,t===tunnel else{throw Issue("清单异常，请重新扫描")}
        return try await Task.detached {try CloudArchive.index(rows,videosOnly:videosOnly)}.value
    }
    func removeArchive(_ preview:CloudArchive,video:Bool,selected:Set<UUID>,progress:(String)->Void)async throws->String {
        let (t,c)=try await archiveConnection()
        let chosen=preview.files.filter{preview.eligible($0,video:video,selected:selected)}
        let now=try await scanArchive(videosOnly:video)
        let current=Set(now.files)
        guard !chosen.isEmpty,(video || now.revision==preview.revision),
              chosen.allSatisfy({current.contains($0) && now.eligible($0,video:video,selected:selected)}) else{
            throw Issue("工程或云端清单已变更，请重新扫描。")
        }
        var removed=[CloudCopy]()
        for (i,row) in chosen.enumerated() {
            progress("核验 \(i+1)/\(chosen.count) · 已清理 \(removed.count) 个")
            guard let path=now.local[row.digest],(try? await CloudArchive.verify(path,row)) != nil else{continue}
            guard !Task.isCancelled,t===tunnel,active==nil,pending==nil,try await c.idle(),t===tunnel else{break}
            if try obj(await t.storageRequest(["archive-remove",row.name,row.digest]))["removed"] as? Bool==true {removed.append(row)}
        }
        let after=try JSONDecoder().decode([CloudCopy].self,from:await t.storageRequest(["archive-list"]))
        let remain=Set(after.map(\.name))
        let gone=removed.filter{!remain.contains($0.name)}
        return "已核实清理 "+CloudArchive.summary(gone)+"，跳过或未确认 \(chosen.count-gone.count) 个"
    }
}


struct CloudArchivePanel:View {
    @ObservedObject var s:Studio
    @State private var scan:CloudArchive?
    @State private var selected=Set<UUID>()
    @State private var video=false
    @State private var notice=""
    @State private var confirm=false
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Divider()
            HStack {
                Label("云端作品清理",systemImage:"externaldrive").font(.headline)
                Spacer()
                Button("扫描云端副本"){run(false)}.disabled(s.tunnel==nil || !s.ready)
            }
            Text("仅扫描智驾输出。保留 Mac 原件、上传缓存、模型和无法核对的文件。").font(.caption).foregroundStyle(.secondary)
            if !notice.isEmpty {Text(notice).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
            if let data=scan {
                Picker("清理范围",selection:$video) {
                    Text("按项目选图片").tag(false)
                    Text("历史视频").tag(true)
                }.pickerStyle(.segmented)
                if !video {
                    if data.projects.isEmpty {Text("暂无能与本地工程匹配的云端图片。")}
                    ForEach(data.projects,id:\.self){id in
                        let images=data.files.filter{!$0.video && data.owners[$0.digest]?.contains(id)==true}
                        Toggle(isOn:Binding(get:{selected.contains(id)},set:{on in
                            if on {selected.insert(id)}else{selected.remove(id)}
                        })){
                            Text((data.names[id] ?? "")+" · "+String(id.uuidString.prefix(6)))
                            Text(data.pending.contains(id) ? "任务未完成，已保护":CloudArchive.summary(images))
                                .foregroundStyle(.secondary)
                        }.disabled(data.pending.contains(id))
                    }
                    Text("共享图需勾选全部关联项目，只计一次。").font(.caption)
                }
                let matched=data.files.filter{data.eligible($0,video:video,selected:selected)}
                let others=data.files.filter{$0.video==video}.count-matched.count
                Text("已选 "+CloudArchive.summary(matched)+" · 保留 \(others) 个").font(.callout)
                Button(video ? "清理已下载的历史视频…":"清理所选项目图片…",role:.destructive){confirm=true}
                    .disabled(matched.isEmpty)
                    .alert("永久删除优云"+(video ? "历史视频":"项目图片")+"？",isPresented:$confirm){
                        Button("取消",role:.cancel){}
                        Button("确认删除云端副本",role:.destructive){run(true)}
                    }message:{Text(CloudArchive.summary(matched)+"。仅删除与本地一致且可读取的云端副本，删除后无法从云端历史再次下载。")}
            }
        }.onChange(of:s.tunnel?.socket){_,_ in scan=nil;selected=[];notice=""}
    }
    private func run(_ remove:Bool) {
        guard !s.busy else{return}
        let old=scan,ids=selected,kind=video
        scan=nil;selected=[];notice="正在核对云端清单和本地工程…"
        s.perform {
            do {
                if remove,let old {
                    notice=try await s.removeArchive(old,video:kind,selected:ids){notice=$0}
                    await s.refreshDisk()
                }else{scan=try await s.scanArchive();notice=""}
            }catch{notice=(remove ? "已停止，请重新扫描确认剩余文件。":"扫描失败。")+error.localizedDescription}
        }
    }
}
