import SwiftUI
import UniformTypeIdentifiers

// Normalized top-left coordinates, shared by the preview and PNG renderer.
struct MaskStroke {
    var points:[CGPoint]
    let radius:CGFloat
    let erase:Bool

    func paint(_ context:CGContext,size:CGSize,preview:Bool) {
        guard let first=points.first else{return}
        func xy(_ p:CGPoint)->CGPoint {CGPoint(x:p.x*size.width,y:p.y*size.height)}
        let r=radius*min(size.width,size.height)
        let color=CGColor(gray:erase ? 0:1,alpha:1)
        context.setBlendMode(erase && preview ? .clear:.normal)
        context.setStrokeColor(color);context.setFillColor(color)
        context.setLineWidth(2*r);context.setLineCap(.round);context.setLineJoin(.round)
        let start=xy(first)
        context.fillEllipse(in:CGRect(x:start.x-r,y:start.y-r,width:2*r,height:2*r))
        context.beginPath();context.move(to:start)
        for point in points.dropFirst() {context.addLine(to:xy(point))}
        context.strokePath()
    }

    static func raster(_ strokes:[Self],aspect:CGFloat,limit:Int=2048)throws->CGImage {
        guard aspect.isFinite,aspect>0,limit>0,limit<=4096 else{throw Issue("人物图比例异常。")}
        let w=max(1,Int((CGFloat(limit)*min(1,aspect)).rounded()))
        let h=max(1,Int((CGFloat(limit)*min(1,1/aspect)).rounded()))
        let size=CGSize(width:w,height:h)
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                               space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
              let buffer=ctx.data else{throw Issue("无法创建局部遮罩。")}
        ctx.setFillColor(gray:0,alpha:1);ctx.fill(CGRect(origin:.zero,size:size))
        ctx.translateBy(x:0,y:CGFloat(h));ctx.scaleBy(x:1,y:-1)
        for stroke in strokes {stroke.paint(ctx,size:size,preview:false)}
        ctx.flush()
        let samples=UnsafeBufferPointer(start:buffer.assumingMemoryBound(to:UInt8.self),count:w*h)
        guard samples.contains(255) else{throw Issue("请先涂出需要更换的衣服。")}
        guard samples.contains(0) else{throw Issue("请留出脸、手和背景，只涂需要换装的区域。")}
        guard let image=ctx.makeImage() else{throw Issue("无法生成遮罩。")}
        return image
    }
    static func save(_ strokes:[Self],source:URL,folder:URL)throws->URL {
        let (w,h)=try GuideRecipe.pixels(source)
        let image=try raster(strokes,aspect:CGFloat(w)/CGFloat(h))
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let url=folder.appendingPathComponent(UUID().uuidString+".png")
        guard let dest=CGImageDestinationCreateWithURL(url as CFURL,UTType.png.identifier as CFString,1,nil)
        else{throw Issue("无法创建遮罩文件。")}
        CGImageDestinationAddImage(dest,image,nil)
        guard CGImageDestinationFinalize(dest) else{throw Issue("未能保存换装遮罩。")}
        return url
    }
}

struct MaskPainter:View {
    let image:NSImage
    let aspect:CGFloat
    @State var strokes:[MaskStroke]
    let apply:([MaskStroke])throws->Void
    @Environment(\.dismiss) private var dismiss
    @State private var redo=[MaskStroke]()
    @State private var drawing:MaskStroke?
    @State private var eraser=false
    @State private var size:Double=7
    @State private var hide=false
    @State private var warning=""

    private var preview:some View {
        GeometryReader {geo in
            ZStack {
                Image(nsImage:image).resizable()
                if !hide {
                    Canvas{canvas,bounds in
                        canvas.withCGContext{ctx in
                            for stroke in strokes {stroke.paint(ctx,size:bounds,preview:true)}
                            drawing?.paint(ctx,size:bounds,preview:true)
                        }
                    }.colorMultiply(iris).opacity(0.65)
                }
            }.frame(width:geo.size.width,height:geo.size.height)
                .clipped().contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged{value in
                    guard !hide,geo.size.width>0,geo.size.height>0 else{return}
                    let pt=CGPoint(x:min(1,max(0,value.location.x/geo.size.width)),y:min(1,max(0,value.location.y/geo.size.height)))
                    if drawing==nil {drawing=MaskStroke(points:[],radius:CGFloat(size)/200,erase:eraser)}
                    drawing?.points.append(pt)
                }.onEnded{_ in
                    if let drawing {strokes.append(drawing);self.drawing=nil;redo=[];warning=""}
                })
        }.aspectRatio(aspect,contentMode:.fit)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("绘制换装区域",systemImage:"paintbrush.pointed").font(.title2.bold())
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("使用遮罩") {
                    do{try apply(strokes);dismiss()}catch{warning=error.localizedDescription}
                }.disabled(strokes.isEmpty).solid()
            }
            HStack {
                Picker("工具",selection:$eraser) {
                    Text("画笔").tag(false);Text("橡皮").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:130)
                Slider(value:$size,in:1...32,step:1).frame(width:130)
                Text("\(Int(size))%").monospacedDigit().frame(width:42)
                Spacer()
                Button("撤销"){if let last=strokes.popLast(){redo.append(last)}}.disabled(strokes.isEmpty)
                Button("重做"){if let last=redo.popLast(){strokes.append(last)}}.disabled(redo.isEmpty)
                Button("清空"){strokes=[];redo=[]}.disabled(strokes.isEmpty)
                Toggle("看原图",isOn:$hide).toggleStyle(.button)
            }
            preview.frame(maxWidth:.infinity,maxHeight:.infinity).background(.black.opacity(0.32),in:RoundedRectangle(cornerRadius:12))
            Text(warning.isEmpty ? (hide ? "正在查看原图，关闭「看原图」后继续绘制。":"紫色部分将替换为参考服装。沿衣物边缘涂画，避开头发、脸和手。"):warning)
                .foregroundStyle(warning.isEmpty ? Color.secondary:Color.orange)
        }.padding(20).frame(width:760,height:570).background(graphite).tint(iris)
    }
}
