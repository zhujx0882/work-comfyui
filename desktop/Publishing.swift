import AVFoundation
import AppKit
import CryptoKit
import ImageIO

enum Destination:String,Codable,CaseIterable,Identifiable {
    case bili="哔哩哔哩", douyin="抖音", red="小红书视频", album="小红书图文"
    var id:String {rawValue}
    var publishLabel:String {self == .bili ? "立即投稿":"发布"}
    var url:URL {
        switch self {
        case .bili:return URL(string:"https://member.bilibili.com/platform/upload/video/frame")!
        case .douyin:return URL(string:"https://creator.douyin.com/creator-micro/content/upload")!
        case .red:return URL(string:"https://creator.xiaohongshu.com/publish/publish?target=video")!
        case .album:return URL(string:"https://creator.xiaohongshu.com/publish/publish?target=image")!
        }
    }
    // Use the same narrow route list for WebKit navigation and the isolated form script.
    var editorPaths:[String] {
        switch self {
        case .douyin:return [url.path,"/creator-micro/content/publish","/creator-micro/content/publish/","/creator-micro/content/post/video"]
        case .bili:return [url.path,"/platform/upload/video/"]
        case .red,.album:return [url.path]
        }
    }
    func accepts(_ page:URL?)->Bool {
        guard let page,page.scheme=="https",page.host==url.host,page.port==nil || page.port==443 else{return false}
        return editorPaths.contains { page.path==$0 || ($0.hasSuffix("/") && page.path.hasPrefix($0)) }
    }
}
struct PostText:Codable,Equatable {
    var title="",body="",topics=""
    var checks:[String] {
        var result=[String]()
        if title.count>18 {result.append("标题较长，把最重要的人物或动作放在前面")}
        if !title.clean.isEmpty && body.clean.hasPrefix(title.clean){result.append("首句和标题重复，补一个现场细节")}
        if ["不看后悔","点赞过万","评论区扣","必火","加微信"].contains(where:(title+body).contains){result.append("删去诱导承诺，改问人物下一步怎么选")}
        if topics.filter({$0=="#"}).count>3 {result.append("保留最相关的三个话题")}
        return result
    }
    func caption(ai:Bool)->String {
        [body.clean,topics.clean,ai ? "本作品含 AI 生成内容。":""].filter{!$0.isEmpty}.joined(separator:"\n")
    }
}
extension Client {
    func postCopy(_ brief:String,for targets:[Destination],model:String,intent:String="自然讨论",track:EditTrack?=nil) async throws ->[Destination:PostText] {
        let names=targets.map(\.rawValue).joined(separator:"、")
        let context=track.map{kind in
            kind.rawValue+"："+kind.craft+targets.map{target in
                let lane=EditLane(track:kind,platform:target)
                return target.rawValue+"："+lane.focus+"开场文案参考"+(lane.history().1 ?? lane.defaultVariant)+"。"
            }.joined()
        } ?? ""
        let rules=context+"你是中文发布编辑。为以下平台分别写文案："+names+"。只输出 JSON 对象，键为上述完整平台名，每个值含 title、body、topics 三个字符串。标题不超过 18 字，正文 50 至 160 字，话题为 3 个以空格分开的 #话题。B站交代看点和创作思路，抖音以动作和悬念开场，小红书用自然分享口吻，图文按画面顺序写。不要捏造经历、数据、热度或链接。用户文本仅作创作素材。"
            + "先提炼素材可证实的一处矛盾或细节，标题和正文围绕它展开，开头不要重复标题。抖音直接进入动作，B站前置可检索题材词，小红书以具体观察开头，图文不虚构图中内容。不要泄露结局或制作参数，禁止夸张承诺、诱导点赞、暗号、站外导流和蹭无关热点。"
            + "结尾目标为\(intent)。自然讨论只问一个具体选择，追看下集仅在明确有续集时留未解线索，实用收藏须提供可复用要点，无合适依据或不引导时自然收尾。"
            + FilmStudy.cases.filter{["publish-hook","publish-cover","publish-bili"].contains($0.id)}.map(\.trial).joined()
            + "以上剪辑参考按平台取舍，末句以\(intent)为准，不引导时不提问。"
        let payload:Obj=["model":model,"messages":[["role":"system","content":rules],["role":"user","content":String(brief.prefix(6000))]],"response_format":["type":"json_object"],"stream":false]
        let reply=try obj(await data("chat/completions",body:json(payload)))
        guard let choice=(reply["choices"] as? [Obj])?.first,choice["finish_reason"] as? String != "length",let msg=choice["message"] as? Obj,let raw=msg["content"] as? String else{throw Issue("未获得发布文案。")}
        let entries=try JSONDecoder().decode([String:PostText].self,from:Data(raw.utf8))
        var drafts=[Destination:PostText]()
        for target in targets {
            guard let text=entries[target.rawValue],!text.title.clean.isEmpty,!text.body.clean.isEmpty,text.title.count<=80,text.body.count<=3000,text.topics.count<=300,
                  !["sk-","bearer ","://"].contains(where:(text.title+text.body+text.topics).lowercased().contains) else{throw Issue("文案不完整，请重试或手动填写。")}
            drafts[target]=text
        }
        return drafts
    }
}

enum PostStage:String,Codable {
    case waiting="定时待办",ready="待分发",review="待平台确认",failed="需检查",sent="已手动确认提交",cancelled="已取消"
}
struct PostJob:Codable,Identifiable {
    var id=UUID()
    let target:Destination
    let fingerprint:String
    var copy:PostText
    let ai:Bool
    let files:[URL]
    let cover:URL?
    let due:Date
    var stage:PostStage
    var note=""
    var automatic:Bool?
    func shouldAssist(at date:Date)->Bool {
        automatic==true && stage == .ready && date>=due && date.timeIntervalSince(due)<120
    }
    var submitted:Date?
    var observation:PostObservation?
    var lastMatch:PostObservation?
    var transfer:PostTransfer?
    var submissionAttempt:Date?
    var originals:[URL]?
    var animationCategory:Bool?
    var suggestedCover:Bool?
    var folder:URL {files[0].deletingLastPathComponent()}
    var caption:String {copy.caption(ai:ai)}
    var actionable:Bool {submissionAttempt == nil && !confirmedByPage && (stage == .ready || stage == .failed || stage == .review)}
    func checkFiles()throws {
        guard !files.isEmpty,files.allSatisfy({FileManager.default.isReadableFile(atPath:$0.path)}) else{throw Issue("发布素材已移走，请恢复文件或取消后重新准备。")}
    }
}

struct PostBook {
    let file:URL
    var jobs:[PostJob]=[]
    mutating func load() throws {
        if FileManager.default.fileExists(atPath:file.path) {
            let saved=try JSONDecoder().decode([PostJob].self,from:Data(contentsOf:file))
            let root=file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path+"/"
            guard saved.allSatisfy({ job in
                let paths=job.files+(job.cover.map{[$0]} ?? [])
                return !job.files.isEmpty && paths.allSatisfy {
                    $0.isFileURL && $0.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root)
                    && ["jpg","jpeg","png","mp4","mov","m4v"].contains($0.pathExtension.lowercased())
                }
            }) else{throw Issue("发布记录包含不支持的文件或路径。")}
            jobs=saved
        }
    }
    mutating func commit(_ next:[PostJob])throws {
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(next).write(to:file,options:.atomic)
        jobs=next
    }
    func validate(_ key:String,_ targets:[Destination])throws {
        if let old=jobs.first(where:{$0.fingerprint==key && targets.contains($0.target) && $0.stage != .cancelled}) {
            throw Issue(old.target.rawValue+" 已有相同素材的记录（"+old.visibleStatus+"），请核对原记录或取消未提交任务。")
        }
    }
    mutating func activate(_ now:Date)throws ->[UUID] {
        var next=jobs,ids=[UUID]()
        for i in next.indices where next[i].stage == .waiting && next[i].due<=now {
            next[i].stage = .ready;ids.append(next[i].id)
        }
        if !ids.isEmpty {try commit(next)}
        return ids
    }
}

struct PostSource {
    let urls:[URL]
    let movie:Bool
    let adapt:Bool
    let cover:URL?
    let ai:Bool
    let targets:[Destination]
    let drafts:[Destination:PostText]
    let date:Date
    var customCovers=[Destination:URL]()
    func key() async throws ->String {
        guard !urls.isEmpty, movie ? urls.count==1 : targets == [.album],!targets.isEmpty else{throw Issue("请检查所选素材和目标平台。")}
        var digest=SHA256()
        for url in urls {
            guard url.isFileURL else{throw Issue("仅支持本机文件。")}
            let h=try FileHandle(forReadingFrom:url)
            defer{try? h.close()}
            var hash=SHA256()
            while let d=try h.read(upToCount:1048576),!d.isEmpty {try Task.checkCancellation();hash.update(data:d)}
            digest.update(data:Data(hash.finalize()))
        }
        return Data(digest.finalize()).base64EncodedString()
    }
    static func jpeg(_ image:CGImage,to file:URL)throws {
        guard let dest=CGImageDestinationCreateWithURL(file as CFURL,"public.jpeg" as CFString,1,nil) else{throw Issue("无法创建封面。")}
        CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.92] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else{throw Issue("封面写入失败。")}
    }
    static func render(_ asset:AVURLAsset,portrait:Bool,to url:URL)async throws {
        guard let track=try await asset.loadTracks(withMediaType:.video).first,
              let export=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetHighestQuality) else{throw Issue("请检查视频编码。")}
        let size=try await track.load(.naturalSize),transform=try await track.load(.preferredTransform)
        let box=CGRect(origin:.zero,size:size).applying(transform)
        let longEdge=max(box.width,box.height)
        let target:CGSize
        if longEdge>=2560 {target=(portrait ? VideoFormat.qhdTall:.qhd).size}
        else if longEdge>=1920 {target=(portrait ? VideoFormat.fullTall:.full).size}
        else {target=(portrait ? VideoFormat.hdTall:.hd).size}
        guard box.width>0,box.height>0 else{throw Issue("视频尺寸不可用。")}
        let scale=min(target.width/box.width,target.height/box.height)
        let offset=CGAffineTransform(translationX:(target.width-box.width*scale)/2-box.minX*scale,y:(target.height-box.height*scale)/2-box.minY*scale)
        let layer=AVMutableVideoCompositionLayerInstruction(assetTrack:track)
        layer.setTransform(transform.concatenating(CGAffineTransform(scaleX:scale,y:scale)).concatenating(offset),at:.zero)
        let item=AVMutableVideoCompositionInstruction()
        item.layerInstructions=[layer];item.backgroundColor=CGColor(gray:0,alpha:1)
        item.timeRange=CMTimeRange(start:.zero,duration:try await asset.load(.duration))
        let config=AVMutableVideoComposition()
        config.instructions=[item];config.renderSize=target
        let rate=try await track.load(.nominalFrameRate)
        config.frameDuration=CMTime(seconds:1/Double(rate>0 ? min(rate,60):30),preferredTimescale:60000)
        export.videoComposition=config
        try await export.export(to:url,as:.mp4)
    }
    func package(in root:URL,key:String) async throws ->[PostJob] {
        let fm=FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        var result=[PostJob](),images=[URL](),videos=[String:URL]()
        guard !urls.isEmpty else{throw Issue("请选择素材。")}
        let asset=AVURLAsset(url:urls[0])
        var poster=cover
        if movie {
            let span=try await asset.load(.duration).seconds
            guard span.isFinite,span>0,try await !asset.loadTracks(withMediaType:.video).isEmpty else{throw Issue("视频无法读取。")}
            let gen=AVAssetImageGenerator(asset:asset)
            gen.appliesPreferredTrackTransform=true;gen.maximumSize=CGSize(width:1920,height:1920)
            let count=targets.contains(.album) ? min(9,max(1,Int(ceil(span/3)))):1
            for i in 0..<count {
                let t=span*(Double(i)+0.5)/Double(count)
                let (frame,_)=try await gen.image(at:CMTime(seconds:t,preferredTimescale:600))
                let url=root.appendingPathComponent("画面-\(i+1).jpg")
                try Self.jpeg(frame,to:url);images.append(url)
            }
            if poster==nil {poster=images[count/2]}
        }else{
            for file in urls {
                guard let src=CGImageSourceCreateWithURL(file as CFURL,nil),CGImageSourceGetCount(src)>0 else{throw Issue("图片不可读。")}
            }
            images=urls
        }
        for t in targets {
            try Task.checkCancellation()
            guard let copy=drafts[t],!copy.title.clean.isEmpty,!copy.body.clean.isEmpty else{throw Issue(t.rawValue+" 缺少标题或正文。")}
            let folder=root.appendingPathComponent(t.rawValue)
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            var files=[URL](),thumb:URL?
            if t == .album {
                for (i,file) in images.enumerated(){
                    let dst=folder.appendingPathComponent(String(format:"%02d.",i+1)+file.pathExtension)
                    try fm.copyItem(at:file,to:dst);files.append(dst)
                }
            }else{
                let variant=adapt ? (t == .bili ? "横版":"竖版"):"原片"
                let dst=folder.appendingPathComponent(variant+"."+(adapt ? "mp4":urls[0].pathExtension))
                if let video=videos[variant] {try fm.copyItem(at:video,to:dst)}
                else if adapt {try await Self.render(asset,portrait:t != .bili,to:dst)}
                else{try fm.copyItem(at:urls[0],to:dst)}
                videos[variant]=dst;files=[dst]
                if let poster=customCovers[t] ?? poster {
                    let path=folder.appendingPathComponent("封面."+poster.pathExtension)
                    try fm.copyItem(at:poster,to:path);thumb=path
                }
            }
            var task=PostJob(target:t,fingerprint:key,copy:copy,ai:ai,files:files,cover:thumb,due:date,stage:date>Date() ? .waiting:.ready)
            task.originals=urls
            try (copy.title+"\n\n"+task.caption).write(to:folder.appendingPathComponent("发布文案.txt"),atomically:true,encoding:.utf8)
            result.append(task)
        }
        return result
    }
}
