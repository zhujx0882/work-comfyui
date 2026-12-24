import SwiftUI
import ImageIO

/// Only the image can be opened while production or an asset lock disables editing.
struct AssetThumbnail:View {
    let file:ExhibitAsset
    var pixels=440

    var body:some View {
        Button {OriginalWindow.show(file)} label:{
            GalleryImage(file:file,pixels:pixels,fit:true)
                .overlay(alignment:.bottomTrailing){
                    Image(systemName:"plus.magnifyingglass")
                        .font(.system(size:12,weight:.semibold)).foregroundStyle(.white)
                        .padding(5).background(.black.opacity(0.68),in:Circle()).padding(5)
                }.contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel("查看大图 · "+file.label)
        .help("点击查看大图 · "+file.label)

        .environment(\.isEnabled,true)
    }
}

enum AssetOriginal {
    // Decode only on demand, off the main actor. Apply EXIF orientation at source resolution.
    static func load(_ file:ExhibitAsset) async throws ->CGImage {
        guard file.available,!file.video else{throw Issue("原图不可用，请检查本地文件或重新绑定参考图。")}
        guard let source=CGImageSourceCreateWithURL(file.url as CFURL,nil),
              let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,
              let h=props[kCGImagePropertyPixelHeight] as? Int,w>0,h>0 else{throw Issue("无法读取图片尺寸。")}
        try Task.checkCancellation()
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:max(w,h),
            kCGImageSourceShouldCacheImmediately:true]
        guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
        else{throw Issue("原图解码失败，请检查文件是否完整。")}
        return image
    }
}

struct AssetViewport {
    let pixels:CGSize
    let area:CGSize
    let displayScale:CGFloat

    // 100% maps each source pixel to one physical screen pixel, including Retina.
    var fit:CGFloat {max(0.001,min(area.width/pixels.width,area.height/pixels.height)*displayScale)}
    var minimum:CGFloat {min(1,fit)}
    var maximum:CGFloat {max(4,fit)}
    func clamp(_ value:CGFloat)->CGFloat {min(maximum,max(minimum,value))}
    func size(_ zoom:CGFloat)->CGSize {
        CGSize(width:pixels.width*zoom/displayScale,height:pixels.height*zoom/displayScale)
    }
    func bounded(_ offset:CGSize,at zoom:CGFloat)->CGSize {
        let scaled=size(zoom)
        let x=max(0,(scaled.width-area.width)/2),y=max(0,(scaled.height-area.height)/2)
        return CGSize(width:min(x,max(-x,offset.width)),height:min(y,max(-y,offset.height)))
    }
}

struct AssetImagePreview:View {
    let file:ExhibitAsset
    var closeWindow:(()->Void)?=nil
    var reason:String?=nil
    var adopt:(()throws->Void)?=nil
    @State private var confirmAdoption=false
    @State private var adoptionError=""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale
    @Environment(\.studioLayout) private var layout
    @State private var image:CGImage?
    @State private var failure=""
    @State private var zoom:CGFloat?
    @State private var offset=CGSize.zero
    @GestureState private var drag=CGSize.zero
    @GestureState private var pinch:CGFloat=1

    var body:some View {
        VStack(spacing:12){
            HStack(spacing:12){
                Label(file.label,systemImage:"photo").font(.headline).lineLimit(1).truncationMode(.middle)
                if let image {
                    Text(verbatim:"\(image.width) × \(image.height) px").monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                if image != nil {
                    Button("定位文件"){NSWorkspace.shared.activateFileViewerSelecting([file.url])}
                }
                Button("关闭"){if let closeWindow {closeWindow()}else{dismiss()}}.keyboardShortcut(.cancelAction)
            }
            if let reason,adopt != nil {
                HStack(spacing:14){
                    VStack(alignment:.leading){
                        Text("仅画风未通过 · "+reason).foregroundStyle(.orange).lineLimit(3).help(reason)
                        Text("确认后仅认可这张图的画风差异，绑定到所有引用镜头。保留原记录，不会开机或提交视频。").font(.callout)
                        if !adoptionError.isEmpty {Text(adoptionError).foregroundStyle(.orange)}
                    }
                    Spacer()
                    Button("人工确认采用…"){confirmAdoption=true}.solid().disabled(image==nil)
                }.padding(12).background(soft,in:RoundedRectangle(cornerRadius:12))
                .alert("采用这张道具图？",isPresented:$confirmAdoption){
                    Button("取消",role:.cancel){}
                    Button("确认采用"){
                        do{try adopt?();dismiss()}catch{adoptionError=error.localizedDescription}
                    }
                }message:{Text("此图将成为共享标准图。已生成的视频保留，后续制作使用这张图。")}
            }
            if let image {
                GeometryReader {proxy in
                    let view=AssetViewport(pixels:CGSize(width:image.width,height:image.height),
                        area:CGSize(width:proxy.size.width,height:max(1,proxy.size.height-46)),displayScale:scale)
                    canvas(image,view)
                }
            }else if failure.isEmpty {
                ProgressView("读取原图…").frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                ContentUnavailableView("无法查看大图",systemImage:"photo.badge.exclamationmark",description:Text(failure))
            }
        }
        .padding(18)
        .frame(width:closeWindow==nil ? min(1600,layout.size.width*layout.scale*0.90):nil,height:closeWindow==nil ? min(1080,layout.size.height*layout.scale*0.86):nil)
        .background(graphite).foregroundStyle(ink).tint(iris).preferredColorScheme(.dark)
        .task(id:file.id){
            do {
                let loaded=try await AssetOriginal.load(file)
                try Task.checkCancellation()
                image=loaded
            }catch{if !Task.isCancelled {failure=error.localizedDescription}}
        }
    }

    private func canvas(_ image:CGImage,_ view:AssetViewport)->some View {
        let base=view.clamp(zoom ?? view.fit)
        let level=view.clamp(base*pinch),size=view.size(level)
        let position=view.bounded(CGSize(width:offset.width*level/base+drag.width,
                                         height:offset.height*level/base+drag.height),at:level)
        func change(_ value:CGFloat?) {
            let next=view.clamp(value ?? view.fit)
            offset=view.bounded(CGSize(width:offset.width*next/base,height:offset.height*next/base),at:next)
            zoom=value==nil ? nil:next
        }
        return VStack(spacing:10){
            Image(decorative:image,scale:scale).resizable().interpolation(.high)
                .frame(width:size.width,height:size.height).offset(position)
                .frame(width:view.area.width,height:view.area.height)
                .background(Color.black).clipped().contentShape(Rectangle())
                .onTapGesture(count:2){change(zoom==nil ? max(1,view.fit*2):nil)}
                .gesture(DragGesture().updating($drag){v,state,_ in state=v.translation}
                    .onEnded{v in offset=view.bounded(CGSize(width:offset.width+v.translation.width,
                                                           height:offset.height+v.translation.height),at:base)})
                .simultaneousGesture(MagnifyGesture().updating($pinch){v,state,_ in state=v.magnification}
                    .onEnded{v in change(base*v.magnification)})
            HStack(spacing:12){
                Text("双击缩放 · 放大后拖动查看").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("缩小",systemImage:"minus.magnifyingglass"){change(base/1.5)}
                    .labelStyle(.iconOnly).disabled(base<=view.minimum).help("缩小")
                Text("\(Int((level*100).rounded()))%").monospacedDigit().frame(minWidth:54)
                Button("放大",systemImage:"plus.magnifyingglass"){change(base*1.5)}
                    .labelStyle(.iconOnly).disabled(base>=view.maximum).help("放大")
                Button("原始像素"){change(1)}.help("100% · 一个图像像素对应一个屏幕像素")
                Button("适应窗口"){change(nil)}
            }.frame(height:36)
        }
    }
}

// An asset inspector can itself be a sheet. Keep original-image presentation
// independent of that sheet and of the lifetime of a scrolling thumbnail.
@MainActor enum OriginalWindow {
    static let panel:NSPanel = {
        let p=NSPanel(contentRect:NSRect(x:0,y:0,width:920,height:650),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        p.isReleasedWhenClosed=false
        p.isFloatingPanel=true
        p.worksWhenModal=true
        p.hidesOnDeactivate=true
        p.collectionBehavior=[.fullScreenAuxiliary,.moveToActiveSpace]
        p.minSize=NSSize(width:540,height:380)
        return p
    }()
    static func show(_ file:ExhibitAsset){
        let rect=NSApp.keyWindow?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x:0,y:0,width:1200,height:800)
        let w=min(1600,rect.width*0.86),h=min(1080,rect.height*0.84)
        let preview=AssetImagePreview(file:file,closeWindow:{panel.close()}).id(file.id)
        panel.title=file.label
        panel.contentView=NSHostingView(rootView:preview)
        panel.setFrame(NSRect(x:rect.midX-w/2,y:rect.midY-h/2,width:w,height:h),display:true)
        panel.makeKeyAndOrderFront(nil)
    }
}

extension ArtItem {
    @MainActor func typeset(_ input:URL)throws->URL {
        try validateChinese()
        guard !fixedChinese.isEmpty else{return input}
        guard let image=NSImage(contentsOf:input),let src=image.cgImage(forProposedRect:nil,context:nil,hints:nil),
              let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:src.width,pixelsHigh:src.height,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let ctx=NSGraphicsContext(bitmapImageRep:rep) else{throw Issue("无法读取中文排版底图")}
        let w=CGFloat(src.width),h=CGFloat(src.height)
        NSGraphicsContext.saveGraphicsState()
        defer{NSGraphicsContext.restoreGraphicsState()}
        NSGraphicsContext.current=ctx
        ctx.cgContext.draw(src,in:CGRect(x:0,y:0,width:w,height:h))
        let pt=min(h*0.06,w*0.78/CGFloat(fixedChinese.count+1))
        let attrs:[NSAttributedString.Key:Any]=[.font:NSFont(name:"PingFangSC-Semibold",size:pt) ?? NSFont.systemFont(ofSize:pt),.foregroundColor:NSColor.black]
        let text=fixedChinese as NSString,size=text.size(withAttributes:attrs)
        let point=CGPoint(x:(w-size.width)/2,y:h*(inscriptionY ?? 0.78)-size.height/2)
        NSColor(calibratedRed:1,green:0.97,blue:0.87,alpha:1).setFill()
        NSBezierPath(rect:CGRect(origin:point,size:size).insetBy(dx:-pt*0.45,dy:-pt*0.12)).fill()
        text.draw(at:point,withAttributes:attrs)
        guard let bytes=rep.representation(using:.png,properties:[:]) else{throw Issue("中文排版写入失败")}
        let file=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
        try bytes.write(to:file,options:.atomic)
        return file
    }
}
