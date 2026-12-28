import AVFoundation
@preconcurrency import CoreImage
import CoreText
import SwiftUI

struct Subtitle:Codable,Identifiable {
    var id=UUID()
    var start,end:Double
    var text:String
    var look:String?
    static func stamp(_ seconds:Double)->String {
        let n=Int((seconds*1000).rounded())
        return String(format:"%02d:%02d:%02d,%03d",n/3600000,n/60000%60,n/1000%60,n%1000)
    }
    static func srt(_ lines:[Self])->String {
        lines.enumerated().map {i,c in "\(i+1)\n"+stamp(c.start)+" --> "+stamp(c.end)+"\n"+c.text.clean+"\n"}.joined(separator:"\n")
    }
    static func split(_ text:String,from:Double,to:Double)->[Self] {
        var parts=[String](),piece=""
        for ch in text.clean {
            piece.append(ch)
            if piece.count>=22 || (piece.count>=7 && "，。！？；,.!?\n".contains(ch)) {
                if !piece.clean.isEmpty {parts.append(piece.clean)}
                piece=""
            }
        }
        if !piece.clean.isEmpty {parts.append(piece.clean)}
        let count=parts.map(\.count).reduce(0,+)
        var cursor=from
        return parts.map{line in
            let start=cursor
            cursor += (to-from)*Double(line.count)/Double(count)
            return Self(start:start,end:min(to,cursor),text:line)
        }
    }
    // Measure 50 ms windows, prefer a short pause over cutting through speech.
    static func ranges(_ pcm:Data)->[Range<Int>] {
        let samples=pcm.count/2
        var peaks=[Int]()
        pcm.withUnsafeBytes{bytes in
            let values=bytes.bindMemory(to:Int16.self)
            for i in stride(from:0,to:samples,by:800){
                var energy=0
                for j in i..<min(i+800,samples){energy+=abs(Int(values[j]))}
                peaks.append(energy/800)
            }
        }
        var ranges=[Range<Int>](),start=0
        while start<peaks.count {
            if peaks[start]<30 {start+=1;continue}
            let limit=min(start+140,peaks.count)
            var end=limit
            if limit<peaks.count {
                var quiet=Int.max
                for i in (start+70)..<(limit-2) {
                    let level=peaks[i]+peaks[i+1]+peaks[i+2]
                    if level<=quiet {quiet=level;end=i+1}
                }
            }
            var last=end
            while last>start+1 && peaks[last-1]<30 {last-=1}
            if last-start>=3 {ranges.append(start*1600..<min(pcm.count,last*1600))}
            start=end
        }
        return ranges
    }
    static func recognize(_ url:URL,client:Client,progress:@escaping @MainActor(Int,Int)->Void)async throws ->[Self] {
        let asset=AVURLAsset(url:url)
        let duration=try await asset.load(.duration).seconds
        guard duration.isFinite,duration>0,duration<=600.1 else{throw Issue("自动字幕支持最长 10 分钟的视频。")}
        guard let track=try await asset.loadTracks(withMediaType:.audio).first else{throw Issue("视频没有音轨，可仅制作片头。")}
        let offset=max(0,try await track.load(.timeRange).start.seconds)
        let pcm=try ReferenceMedia.pcmAudio(asset,track)
        let windows=ranges(pcm)
        var lines=[Self]()
        for (i,range) in windows.enumerated(){
            try Task.checkCancellation()
            await progress(i+1,windows.count)
            let text=try await client.transcribe(ReferenceMedia.wav(pcm.subdata(in:range)))
            let from=offset+Double(range.lowerBound)/32000,to=min(duration,offset+Double(range.upperBound)/32000)
            if to>from {lines+=split(text,from:from,to:to)}
        }
        guard !lines.isEmpty else{throw Issue("未识别到对白，可保留原声并仅制作片头。")}
        return lines
    }
}

struct CutRecord:Codable {
    let title,goal:String
    let captions:[Subtitle]
    static var root:URL {Project.library.appendingPathComponent("剪辑作品")}
    static func entries(_ root:URL)->[Exhibit] {
        let dirs=(try? FileManager.default.contentsOfDirectory(at:root.appendingPathComponent("剪辑作品"),includingPropertiesForKeys:nil)) ?? []
        return dirs.compactMap{dir in
            guard UUID(uuidString:dir.lastPathComponent) != nil,
                  let bytes=try? Data(contentsOf:dir.appendingPathComponent("剪辑.json")),
                  let info=try? JSONDecoder().decode(Self.self,from:bytes) else{return nil}
            let files=[ExhibitAsset(url:dir.appendingPathComponent("发布版.mp4"),label:"剪辑成片"),ExhibitAsset(url:dir.appendingPathComponent("封面.jpg"),label:"首帧封面")].filter(\.available)
            guard !files.isEmpty else{return nil}
            let date=(try? dir.resourceValues(forKeys:[.creationDateKey]))?.creationDate ?? .distantPast
            return Exhibit(id:dir.path,title:info.title,date:date,source:"发布前剪辑",goal:info.goal,caption:"作品说明",assets:files)
        }
    }
}

struct ReleaseStyle {
    var font="醒目黑体",large=false,coverOnly=true,ending="",coverTime=0.0
    static func hook(_ source:String)->String {
        source.components(separatedBy:CharacterSet(charactersIn:"\n。！？!?；;")).map{$0.clean}.first{
            (2...18).contains($0.count) && !$0.contains("://") && !$0.contains("提示词")
        } ?? ""
    }
    static func rows(_ text:String,limit:Int)->[String] {
        let a=Array(text.clean.replacingOccurrences(of:"\n",with:" "))
        guard a.count>limit else{return [String(a)]}
        let mid=a.count/2
        let punct="，。！？、：；,.!?”）"
        var best=mid,score=Int.max
        for i in 1..<a.count where !punct.contains(a[i]) {
            let cost=abs(i-mid)*2 + (punct.contains(a[i-1]) ? 0:5) + (min(i,a.count-i)<a.count/3 ? 50:0)
            if cost<score {best=i;score=cost}
        }
        return [String(a[..<best]),String(a[best...])]
    }
    func cover(_ file:URL,title:String,wide:Bool,root:URL)throws->URL {
        guard (1...18).contains(title.clean.count),let source=CIImage(contentsOf:file,options:[.applyOrientationProperty:true]) else{throw Issue("请检查底图与标题。")}
        let size=wide ? CGSize(width:1792,height:1024):CGSize(width:1024,height:1792)
        let rect=CGRect(origin:.zero,size:size)
        let scale=max(size.width/source.extent.width,size.height/source.extent.height)
        let image=source.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
        let base=image.transformed(by:CGAffineTransform(translationX:rect.midX-image.extent.midX,y:rect.midY-image.extent.midY))
        let result=try layer(title,size:size,title:true).composited(over:base)
        guard let still=CIContext().createCGImage(result,from:rect) else{throw Issue("封面合成失败")}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let output=root.appendingPathComponent(UUID().uuidString+".jpg")
        try PostSource.jpeg(still,to:output)
        return output
    }
    func layer(_ text:String,size:CGSize,title:Bool)throws->CIImage {
        let w=size.width,h=size.height
        let point=min(w,h)*(title ? 0.079:0.052)*(large ? 1.17:1)
        let type=font=="典雅宋体" ? NSFont(name:"Songti SC Bold",size:point):nil
        let face=type ?? NSFont.systemFont(ofSize:point,weight:title ? .heavy:.semibold)
        let ink:NSColor=title && font != "简洁白字" ? NSColor(srgbRed:1,green:0.86,blue:0.42,alpha:1):.white
        let lines=Self.rows(text,limit:min(16,Int(w*0.72/point))).map{
            CTLineCreateWithAttributedString(NSAttributedString(string:$0,attributes:[.font:face,.foregroundColor:ink]))
        }
        let widths=lines.map{CGFloat(CTLineGetTypographicBounds($0,nil,nil,nil))}
        let width=widths.max() ?? 0
        let scale=min(1,w*0.72/max(1,width))
        let stride=point*1.32*scale
        let bw=ceil(width*scale+point*0.75),bh=ceil(CGFloat(lines.count)*stride+point*0.42)
        guard let ctx=CGContext(data:nil,width:Int(bw),height:Int(bh),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{throw Issue("无法排版字幕。")}
        ctx.addPath(CGPath(roundedRect:CGRect(x:0,y:0,width:bw,height:bh),cornerWidth:point*0.18,cornerHeight:point*0.18,transform:nil))
        ctx.setFillColor(CGColor(gray:0.04,alpha:0.78));ctx.fillPath()
        ctx.scaleBy(x:scale,y:scale)
        for (i,line) in lines.enumerated(){
            let baseline=bh-point*0.21-stride*CGFloat(i+1)+point*0.31*scale
            ctx.textPosition=CGPoint(x:(bw/scale-widths[i])/2,y:baseline/scale)
            CTLineDraw(line,ctx)
        }
        guard let image=ctx.makeImage() else{throw Issue("文字生成失败。")}
        return CIImage(cgImage:image).transformed(by:CGAffineTransform(translationX:w*0.46-bw/2,y:title ? h*0.88-bh:h*0.20))
    }
}

enum CutRenderer {
    static func overlay(_ text:String,size:CGSize,title:Bool,look:String?=nil)throws ->CIImage {
        let lines=text.clean.replacingOccurrences(of:"\n",with:" ")
        let w=size.width,h=size.height
        let outlined=look=="日系动画" || look=="高对比"
        let fontSize=min(w,h)*(title ? 0.083:(look=="高对比" ? 0.067:(outlined ? 0.060:0.056)))
        let fallback=NSFont.systemFont(ofSize:fontSize,weight:title ? .heavy:.semibold)
        let font=outlined ? (NSFont(name:"PingFangSC-Semibold",size:fontSize) ?? fallback):fallback
        let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:look=="高对比" ? NSColor.yellow:NSColor.white]
        let line=CTLineCreateWithAttributedString(NSAttributedString(string:lines,attributes:attrs))
        let length=CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))
        let scale=min(1,w*0.84/max(length,1))
        let bh=ceil(fontSize*1.64),bw=ceil(length*scale+fontSize*0.95)
        guard let ctx=CGContext(data:nil,width:Int(bw),height:Int(bh),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{throw Issue("创建文字图层失败。")}
        ctx.addPath(CGPath(roundedRect:CGRect(x:0,y:0,width:bw,height:bh),cornerWidth:bh*0.18,cornerHeight:bh*0.18,transform:nil))
        ctx.setFillColor(CGColor(gray:0.035,alpha:title ? 0.79:(look=="日系动画" ? 0:0.68)));ctx.fillPath()
        if title {
            ctx.setFillColor(CGColor(red:0.75,green:1,blue:0.24,alpha:1))
            ctx.fill(CGRect(x:0,y:bh*0.22,width:fontSize*0.12,height:bh*0.56))
        }
        ctx.translateBy(x:(bw-length*scale)/2,y:(bh-fontSize*scale)/2+fontSize*scale*0.18)
        ctx.scaleBy(x:scale,y:scale)
        // Painting the fill last protects thin Chinese strokes on bright backgrounds.
        if outlined {
            var border=attrs
            border[.strokeColor]=NSColor.black
            border[.strokeWidth]=9
            let outline=CTLineCreateWithAttributedString(NSAttributedString(string:lines,attributes:border))
            ctx.saveGState()
            ctx.setLineJoin(.round)
            ctx.setShadow(offset:CGSize(width:0,height:-fontSize*0.045),blur:fontSize*0.10,color:CGColor(gray:0,alpha:0.75))
            ctx.textPosition = .zero;CTLineDraw(outline,ctx)
            ctx.restoreGState()
        }
        ctx.textPosition = .zero;CTLineDraw(line,ctx)
        guard let image=ctx.makeImage() else{throw Issue("文字生成失败。")}
        return CIImage(cgImage:image).transformed(by:CGAffineTransform(translationX:((w-bw)*0.5).rounded(),y:(title ? h*0.82-bh:(look=="上方避让" ? h*0.84-bh:h*0.13)).rounded()))
    }
    static func render(source:URL,poster:URL?,title:String,seconds:Double,lines:[Subtitle],goal:String,root:URL=CutRecord.root,style:ReleaseStyle?=nil)async throws ->URL {
        let asset=AVURLAsset(url:source)
        guard let track=try await asset.loadTracks(withMediaType:.video).first else{throw Issue("原片不可读。")}
        let duration=try await asset.load(.duration).seconds
        let raw=try await track.load(.naturalSize),transform=try await track.load(.preferredTransform)
        let size=CGRect(origin:.zero,size:raw).applying(transform).standardized.size
        let rect=CGRect(origin:.zero,size:size)
        let cues=lines.filter{!$0.text.clean.isEmpty}
        var last=0.0
        for cue in cues {
            guard cue.start>=last-0.0001,cue.start>=0,cue.end>cue.start,cue.end<=duration+0.05,cue.text.count<=60 else{throw Issue("请检查字幕是否重叠、超出片长或超过 60 字。")}
            last=cue.end
        }
        guard !title.clean.isEmpty || poster != nil || !cues.isEmpty || style?.ending.clean.isEmpty==false else{throw Issue("请添加标题、配图或字幕。")}
        let heading=title.clean.isEmpty ? nil:try (style?.layer(title,size:size,title:true) ?? overlay(title,size:size,title:true))
        let endText=style?.ending.clean ?? ""
        let endLayer=endText.isEmpty ? nil:try style?.layer(endText,size:size,title:true)
        let showCard=style?.coverOnly != true
        if endLayer != nil && duration < (heading != nil || (poster != nil && showCard) ? seconds:0)+2.5 {throw Issue("片尾需要 2.5 秒，请缩短片头或清空片尾。")}
        let card:CIImage?
        if let poster {
            guard let picture=CIImage(contentsOf:poster,options:[.applyOrientationProperty:true]) else{throw Issue("首帧配图不可读。")}
            let factor=max(size.width/picture.extent.width,size.height/picture.extent.height)
            let zoom=picture.transformed(by:CGAffineTransform(scaleX:factor,y:factor))
            card=zoom.transformed(by:CGAffineTransform(translationX:rect.midX-zoom.extent.midX,y:rect.midY-zoom.extent.midY)).cropped(to:rect)
        }else{card=nil}
        let subtitles=try cues.map{try style?.layer($0.text,size:size,title:false) ?? overlay($0.text,size:size,title:false,look:$0.look)}
        let comp=try await AVVideoComposition.videoComposition(with:asset,applyingCIFiltersWithHandler:{ request in
            let t=request.compositionTime.seconds
            var frame=request.sourceImage
            if t<seconds {
                if showCard {frame=card ?? frame}
                if let heading {frame=heading.composited(over:frame)}
            }
            if t>=duration-2.5,let endLayer {frame=endLayer.composited(over:frame)}
            if let i=cues.firstIndex(where:{$0.start<=t && t<$0.end}){frame=subtitles[i].composited(over:frame)}
            request.finish(with:frame.cropped(to:rect),context:nil)
        })
        let folder=root.appendingPathComponent(UUID().uuidString)
        let fm=FileManager.default
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        var saved=false
        defer{if !saved {try? fm.removeItem(at:folder)}}
        guard let exporter=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetHighestQuality) else{throw Issue("无法创建导出任务。")}
        let output=folder.appendingPathComponent("发布版.mp4")
        exporter.videoComposition=comp
        try await exporter.export(to:output,as:.mp4)
        let result=AVURLAsset(url:output)
        guard let v=try await result.loadTracks(withMediaType:.video).first,try await v.load(.naturalSize)==size,
              abs(try await result.load(.duration).seconds-duration)<0.15 else{throw Issue("导出尺寸或时长校验失败。")}
        if try await !asset.loadTracks(withMediaType:.audio).isEmpty {
            guard try await !result.loadTracks(withMediaType:.audio).isEmpty else{throw Issue("剪辑丢失音轨。")}
        }
        let gen=AVAssetImageGenerator(asset:result)
        gen.appliesPreferredTrackTransform=true;gen.requestedTimeToleranceAfter = .zero
        let image:CGImage
        if let style {
            let base:CIImage
            if let card {base=card}
            else {
                guard style.coverTime<duration else{throw Issue("封面时间超出片长。")}
                let sourceGen=AVAssetImageGenerator(asset:asset)
                sourceGen.appliesPreferredTrackTransform=true
                sourceGen.requestedTimeToleranceBefore = .zero
                sourceGen.requestedTimeToleranceAfter = CMTime(seconds:0.1,preferredTimescale:600)
                base=CIImage(cgImage:try await sourceGen.image(at:CMTime(seconds:style.coverTime,preferredTimescale:600)).image)
            }
            guard let still=CIContext().createCGImage(heading?.composited(over:base) ?? base,from:rect) else{throw Issue("封面生成失败。")}
            image=still
        }else{image=try await gen.image(at:.zero).image}
        try PostSource.jpeg(image,to:folder.appendingPathComponent("封面.jpg"))
        if !cues.isEmpty {try Subtitle.srt(cues).write(to:folder.appendingPathComponent("字幕.srt"),atomically:true,encoding:.utf8)}
        let record=CutRecord(title:title.clean.isEmpty ? "剪辑版":title.clean,goal:goal,captions:cues)
        try JSONEncoder().encode(record).write(to:folder.appendingPathComponent("剪辑.json"),options:.atomic)
        saved=true
        return output
    }
}

struct GalleryEditor:View {
    let asset:ExhibitAsset
    let entry:Exhibit
    let studio:Studio
    let done:(URL)->Void
    @Environment(\.dismiss) var dismiss
    @State private var title:String
    @State private var track=EditTrack.short
    @State private var target:Destination?
    @State private var variant=""
    @State private var recommendation=""
    @State private var sample:EvoFact?
    @State private var style=ReleaseStyle()
    @State private var seconds=2.0
    @State private var poster:URL?
    @State private var captions=[Subtitle]()
    @State private var status=""
    @State private var busy=false
    @State private var replace=false
    @State private var output:URL?
    init(asset:ExhibitAsset,entry:Exhibit,studio:Studio,track:EditTrack = .short,target:Destination?=nil,done:@escaping (URL)->Void){
        _track=State(initialValue:track);_target=State(initialValue:target)
        self.asset=asset;self.entry=entry;self.studio=studio;self.done=done
        let subject=entry.title.contains(" · ") ? entry.goal:entry.title
        _title=State(initialValue:ReleaseStyle.hook(subject.clean.isEmpty ? entry.goal:subject))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text("发布前自动剪辑").font(.title2.bold())
                Spacer()
                Button("关闭"){dismiss()}.disabled(busy)
            }
            if let sample,output != nil {
                HStack{
                    Text(sample.title).font(.headline)
                    Spacer()
                    ForEach(["优秀","一般","不满意"],id:\.self){grade in
                        Button(grade){
                            do{
                                let db=try EvoDB()
                                guard try db.config().enabled else{throw Issue("经验库未开启")}
                                try db.preference(sample,EvoRating(grade:grade,note:"发布剪辑复盘"))
                                status="已评价 · "+grade
                            }catch{status=error.localizedDescription}
                        }
                    }
                }
            }else{
                HStack {
                    Picker("类型",selection:$track){ForEach(EditTrack.allCases,id:\.self){Text($0.rawValue)}}
                    Picker("版本",selection:$target){
                        Text("原片").tag(nil as Destination?)
                        ForEach(Destination.allCases){Text($0.rawValue).tag(Optional($0))}
                    }
                    Picker("实际开场",selection:$variant){
                        Text("不记录").tag("")
                        ForEach(EditLane.variants,id:\.self){Text($0)}
                    }
                }.disabled(busy || output != nil)
                .task(id:EditLane(track:track,platform:target)){
                    let lane=EditLane(track:track,platform:target)
                    recommendation=(lane.history().1.map{"个人偏好 · "+$0} ?? "可试 · "+lane.defaultVariant)+"　"+track.craft+" "+lane.focus
                }
                Text(recommendation).font(.caption).foregroundStyle(iris).fixedSize(horizontal:false,vertical:true)
            }
            HStack(alignment:.top,spacing:14){
                GalleryPlayer(url:output ?? asset.url).id(output ?? asset.url).frame(width:344,height:210)
                VStack(alignment:.leading,spacing:10){
                    HStack {
                        Text("开场与封面").bold()
                        Spacer()
                        Menu("从对白选看点"){
                            ForEach(captions.filter{!$0.text.clean.isEmpty && $0.text.count<=32}){cue in
                                Button(cue.text){title=cue.text;style.coverTime=cue.start}
                            }
                        }.disabled(captions.isEmpty)
                    }
                    TextField("输入开场看点，留空可仅做字幕",text:$title)
                        .onChange(of:title){_,new in title=String(new.prefix(32))}
                    HStack{
                        Menu(poster?.lastPathComponent ?? "使用原片画面"){
                            Button("使用原片画面"){poster=nil}
                            ForEach(entry.assets.filter{!$0.video}){image in Button(image.label){poster=image.url}}
                            Button("选择本机图片…"){
                                let p=NSOpenPanel();p.allowedContentTypes=[.jpeg,.png]
                                if p.runModal() == .OK {poster=p.url}
                            }
                        }
                        Stepper(String(format:"%.1f 秒",seconds),value:$seconds,in:0.5...5,step:0.5)
                    }
                    if poster != nil {Toggle("配图仅作封面，保留开场动作",isOn:$style.coverOnly)}
                    else {Stepper(String(format:"原片封面取帧 · %.1f 秒",style.coverTime),value:$style.coverTime,in:0...86400,step:0.5)}
                    TextField("片尾 2.5 秒 · 可选，提一个与剧情有关的问题",text:$style.ending)
                        .onChange(of:style.ending){_,v in style.ending=String(v.prefix(28))}
                    Text("标题写入片头与封面，字幕自动分行。保留原声和片长。").font(.caption).foregroundStyle(.secondary)
                }.disabled(busy || output != nil)
            }
            HStack{
                Picker("字样",selection:$style.font){
                    ForEach(["醒目黑体","典雅宋体","简洁白字"],id:\.self){Text($0)}
                }.pickerStyle(.segmented).frame(width:350).disabled(busy || output != nil)
                Toggle("大字",isOn:$style.large).disabled(busy || output != nil)
                Spacer()
                Text("语音字幕 · \(captions.count) 条").bold()
                Spacer()
                Button("识别音频生成字幕…"){replace=true}.disabled(busy || output != nil)
            }
            Text("按停顿估算时间，可修改起止秒数和文字。清空某行文字即可删除该条。").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack{
                    ForEach($captions){$cue in
                        HStack{
                            TextField("起",value:$cue.start,format:.number.precision(.fractionLength(0...3))).frame(width:75)
                            Text("到")
                            TextField("止",value:$cue.end,format:.number.precision(.fractionLength(0...3))).frame(width:75)
                            TextField("字幕",text:$cue.text)
                        }
                    }
                }
            }.frame(maxHeight:.infinity).disabled(busy || output != nil)
            HStack{
                if busy {ProgressView().controlSize(.small)}
                Text(status).font(.callout).foregroundStyle(iris)
                Spacer()
                if let output {
                    Button("继续调整"){self.output=nil;status="修改后将另存新版本"}
                    Button("使用剪辑版"){done(output);dismiss()}.solid()
                }else{
                    Button("自动剪辑并另存"){render()}.solid().disabled(busy)
                }
            }
        }.padding(20).frame(width:820,height:min(660,(NSScreen.main?.visibleFrame.height ?? 760)-75)).textFieldStyle(.roundedBorder).interactiveDismissDisabled(busy)
        .alert("将音频分段发给 DeepSeek 识别？",isPresented:$replace){
            Button("取消",role:.cancel){}
            Button("识别并替换字幕"){recognize()}
        }message:{Text("仅发送音频，按用量计费。识别完成后替换当前字幕，原视频不变。")}
    }
    func recognize(){
        busy=true;status="读取音轨…"
        Task {
            defer{busy=false}
            do {
                let client=try Client(deepSeek:studio.key)
                captions=try await Subtitle.recognize(asset.url,client:client){i,n in status="语音识别 · \(i) / \(n)"}
                status="请核对字幕，再另存剪辑版。"
            }catch{status=error.localizedDescription}
        }
    }
    func render(){
        busy=true;status="正在合成片头和字幕…"
        Task {
            defer{busy=false}
            do{
                output=try await CutRenderer.render(source:asset.url,poster:poster,title:title,seconds:seconds,lines:captions,goal:entry.goal,style:style)
                status="已保存到展馆，可播放检查。"
                sample=nil
                if let output,!variant.isEmpty {
                    let f=EditLane(track:track,platform:target).sample(source:asset.url,output:output,variant:variant,font:style.font)
                    do{
                        let db=try EvoDB()
                        guard try db.config().enabled else{status="已保存，经验库未开启";return}
                        try db.fact(f);sample=f
                    }catch{status="已保存，复盘记录未写入"}
                }
            }catch{status=error.localizedDescription}
        }
    }
}
