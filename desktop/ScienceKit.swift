import AppKit
import AVFoundation
import CoreText
import CryptoKit

struct ScienceScene:Codable,Equatable,Identifiable {
    var id=UUID();var label:String;var note:String;var text:String
    var path="本机图解",visual="",kind=6
    var cast:[String]?,exit:String?,usesProp:Bool?
}
struct ScienceTopic:Codable,Equatable,Identifiable {
    var id=UUID();var title:String;var field:String;var point:String
    var refs:[String];var scenes:[ScienceScene];var scores=[0,0,0],evidence=[String](),audit="",approved=false
    var play:SciencePlay?
    var script:String {
        if let p=play {
            return scenes.enumerated().map{i,s in
                "【\(i*12)—\((i+1)*12)秒｜\(p.place) · \(s.label)】\n\(s.note)\n\(s.text)\n镜尾 · \(s.exit ?? "")"
            }.joined(separator:"\n\n")
        }
        return scenes.map(\.text).joined(separator:"\n") }
    var total:Int {scores.reduce(0,+)}
}
enum ScienceSeason {
    static let name="假如世界变了一点点"
    static let sources=[["https://imagine.gsfc.nasa.gov/ask_astro/earth.html","https://openstax.org/books/college-physics/pages/4-2-newtons-first-law-of-motion-inertia"],["https://openstax.org/books/university-physics-volume-1/pages/1-4-dimensional-analysis","https://openstax.org/books/biology-ap-courses-2e/pages/4-2-prokaryotic-cells"],["https://science.nasa.gov/moon/tides/","https://oceanservice.noaa.gov/education/tutorial_tides/tides06_variations.html"],["https://www.usgs.gov/water-science-school/science/oceans-and-seas-and-water-cycle","https://www.usgs.gov/water-science-school/science/evaporation-and-water-cycle"],["https://openstax.org/books/physics/pages/4-3-newtons-second-law-of-motion","https://www1.grc.nasa.gov/beginners-guide-to-aeronautics/free-fall-without-air-resistance/"],["https://science.nasa.gov/learn/basics-of-space-flight/chapter6-2/","https://science.nasa.gov/ems/01_intro/"]]
    static let rows=[
    """
    地球突然停转一秒|天文|惯性与参考系
    地球急刹车|赤道 · 思想实验|假如脚下的地球停转一秒，你能站稳吗？先把你放在赤道，一脚刚刚离地。
    谁先刹车|只让固体地球停下|我们给地面装一个想象中的刹车。空气、海水，还有腾空的你，都没接到刹车指令。
    一天绕一圈|40,000 km ÷ 24 h|赤道一圈大约四万公里，地球大约一天转一圈。你站着不动，也在向东飞驰。
    一秒的距离|约 463 m / s|把速度换成每秒，是四百六十多米。忽略阻力和碰撞，一秒就能越过四段百米直道。
    换到北极|离转轴越近，线速度越小|可把你搬到北极点，情况就不同了。那里几乎就在转轴上，自转带来的线速度接近零。
    现实的边界|惯性 ≠ 实际落点|四百多米是理想估算。真实的风、碰撞和地面变形都会改变结果。你会选在哪里按下暂停键？
    """,
    """
    人类缩小一百倍|物理|面积与体积的缩放
    水杯变泳池|身高 170 cm → 1.7 cm|你在厨房醒来，发现自己还没有一枚硬币高。昨天那杯水，现在成了一座游泳池。
    缩小的规则|所有长度 × 1/100|假设身体每个方向都缩短到百分之一，密度不变。猜一猜，体重也只剩百分之一吗？
    先算一张纸|面积 × 1/10,000|拿一张正方形纸。长和宽各缩小一百倍，两项相乘，面积只剩原来的万分之一。
    再叠一层|体积 × 1/1,000,000|把纸想成方糖，再把厚度也缩小一百倍。体积只剩百万分之一，质量也跟着变。
    散热的难题|表面积 / 体积 × 100|体积比表面积缩得快。相同体积对应的散热表面，反而是原来的一百倍。
    不是小号大人|几何模型 · 非生理预测|这不代表散热速度一定快一百倍。细胞、血管和呼吸都不能简单等比缩小。小人可真难当。
    """,
    """
    月球突然消失|天文|月球和太阳的引潮力
    海边的赌约|月球消失，潮汐还在吗？|如果今晚月球突然消失了，明天还要查潮汐表吗？在海边等一等，太阳也有话说。
    近与远|近端与远端引力不同|月球对地球近侧的吸引强一点，远侧弱一点。正是这种差异，让海水有了重新分布的趋势。
    还有一位选手|太阳也能引潮|即使拿走月球，太阳对地球两端的吸引也有差别。海水仍会对这个差别作出响应。
    距离的分量|太阳引潮力约为月球的 46%|太阳虽然巨大，却离我们很远。它的引潮力，大约是月球引潮力的百分之四十六。
    海湾有自己的节奏|引潮力 ≠ 当地潮高|可别把明天的潮高直接乘上这个数字。海湾形状、海底深浅，都会影响海水怎么动。
    答案藏在岸边|仍有太阳潮|这个假设只讨论引潮作用。没有月亮，潮汐也不会归零。我们熟悉的涨落节奏却会变样。
    """,
    """
    海洋一夜蒸发|地球科学|水循环与能量守恒
    海水去了哪|蒸发 ≠ 消失|如果一夜之间海水全蒸发了，第二天能走到海底吗？先别穿鞋，咱们得找回那片海。
    看不见的水|液态 → 气态|蒸发只是水从液态变成气态。假设一滴也没逃出地球，那些水的总质量并没有减少。
    谁给它供能|汽化需要吸收能量|晾干一件湿衣服都需要能量。要在一个晚上把整片海变成水蒸气，能量从哪里来？
    盐留下来了|水分子离开 · 盐主要留下|再看盐水。单纯的蒸发会带走水分子，大部分溶解的盐留在原地，逐渐浓缩、析出。
    回到天空|冷却 → 凝结 → 放热|只要条件合适，水蒸气就能凝结成小水滴，释放能量。你看见的白云里就有小水滴。
    一个缺条件的问题|先问能量从哪来|没说清能量和温度，就没法预报第二天。这个假设里最难解释的，其实是那一夜。
    """,
    """
    地表重力变成两倍|物理|质量、重量与自由落体
    背包突然变沉|重力加速度 × 2|早上拎起书包，你以为有人偷偷塞了砖头。打开一看，书一本没多。是重力变了。
    先分清两个量|质量 m · 重量 mg|假设当地的重力加速度突然变成两倍。书包的质量不变，受到的重力却会翻倍。
    用牛顿算一遍|5 kg × 9.8 m/s² = 49 N|一个五千克的书包，原来受到的重力约四十九牛顿。现在，变成了九十八牛顿。
    跳起来试试|同样起跳速度 · 高度减半|假如脚离地那一刻速度相同，忽略空气阻力，你跳到的最大高度只有原来的一半。
    落地有多快|时间比约 0.71|从同样高度由静止落下，用时却不会减半。算上时间的平方，大约是原来的七成。
    关键是条件|同高度 · 无阻力|跳高时固定的是初速度，掉落时固定的是高度。下次听到翻倍，先问一句，什么没变？
    """,
    """
    如果能看见所有电磁波|光学|电磁波谱与伪彩色
    看见无线信号|想象一双多波段眼睛|假如你能看见所有电磁波，家里的无线信号会是什么颜色？先别急着猜，可能根本没有答案。
    一扇小窗|可见光只是很小一段|从无线电波到伽马射线，电磁波跨越极宽的范围。人的眼睛只接收其中一小段。
    黑暗里的热茶|热红外 · 示意配色|关上灯，桌上的热茶依然发出红外辐射。用热像仪看，茶杯会从背景里显出来。
    红色是谁涂的|探测强度 → 显示颜色|热像仪里的亮红色，是人选的显示方式。换一套配色，同一杯热茶也可以显示成白色。
    信号没有天生的颜色|无线电波 ≠ 可见光|无线信号同样可以被测量，再映射成图像。它没有一种人眼本来就能看见的颜色。
    给你一支画笔|先读图例，再看颜色|如果让你给看不见的世界配色，你会让什么最亮？读科学图片时，别忘了先找图例。
    """
    ]
    static var topics:[ScienceTopic] {
        rows.enumerated().map{i,row in
            let lines=row.components(separatedBy:"\n").map{$0.components(separatedBy:"|")}
            return ScienceTopic(title:lines[0][0],field:lines[0][1],point:lines[0][2],refs:sources[i],scenes:lines.dropFirst().map{ScienceScene(label:$0[0],note:$0[1],text:$0[2],kind:i)},audit:"原创思想实验 · 片中假设与已知原理分开说明。请在发布前对照来源复核。",approved:true)
        }
    }
}

enum ScienceMotion {
    static func draw(_ c:CGContext,_ scene:ScienceScene,_ index:Int,_ t:Double,_ size:CGSize,_ still:CGImage?){
        let w=Double(size.width),h=Double(size.height),pi=Double.pi
        if let image=still {
            let scale=max(w/Double(image.width),h/Double(image.height))*(1+0.08*t)
            let a=Double(image.width)*scale,b=Double(image.height)*scale
            c.draw(image,in:CGRect(x:(w-a)/2,y:(h-b)/2,width:a,height:b));return
        }
        func ink(_ hex:Int,_ opacity:Double=1)->CGColor {
            CGColor(red:Double(hex>>16)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255,alpha:opacity)
        }
        let mint=ink(0x64e3cf),cream=ink(0xf3f5ff),gold=ink(0xffbd62),low=ink(0x243854),blue=ink(0x788fff)
        c.setFillColor(ink(0x081326));c.fill(CGRect(origin:.zero,size:size))
        let k=min(w/1280,h/720)
        c.translateBy(x:(w-1280*k)/2,y:(h-720*k)/2);c.scaleBy(x:k,y:k)
        func dot(_ x:Double,_ y:Double,_ r:Double,_ color:CGColor){
            c.setFillColor(color);c.fillEllipse(in:CGRect(x:x-r,y:y-r,width:r*2,height:r*2))
        }
        func line(_ x:Double,_ y:Double,_ u:Double,_ v:Double,_ color:CGColor,_ weight:Double=2){
            c.setStrokeColor(color);c.setLineWidth(weight);c.move(to:CGPoint(x:x,y:y));c.addLine(to:CGPoint(x:u,y:v));c.strokePath()
        }
        func label(_ str:String,_ x:Double,_ y:Double,_ pt:Double,_ width:Double,_ color:CGColor){
            let f=CTFontCreateWithName("PingFangSC-Semibold" as CFString,pt,nil)
            let l=CTLineCreateWithAttributedString(NSAttributedString(string:str,attributes:[.font:f,.foregroundColor:color]))
            let advance=CTLineGetTypographicBounds(l,nil,nil,nil)
            c.saveGState();c.translateBy(x:x,y:y);let ratio=min(1,width/max(1,advance));c.scaleBy(x:ratio,y:ratio)
            c.textMatrix = .identity;c.textPosition = .zero;CTLineDraw(l,c);c.restoreGState()
        }
        for j in 0..<72 {dot(Double(j*293%1260)+10,Double(j*j*89%690)+15,Double(j%3+1)*0.53,low)}
        let p=(Double(index)+t)/6
        line(72,635,1208,635,low,2);line(72,635,72+1136*p,635,mint,3)
        label("思 想 实 验   /   "+(scene.kind<6 ? String(ScienceSeason.rows[scene.kind].prefix(while:{$0 != "|"})):"科学小课堂"),72,660,22,720,mint)
        label(String(format:"%02d    /    06",index+1),1059,660,21,152,cream)
        label(scene.label,74,423,56,550,cream);label(scene.note,76,326,35,533,gold)
        label("原理示意   ·   非等比例模拟",76,238,21,460,ink(0x9fb6cf))
        let x=918.0,y=393.0,a=t*pi*2
        func orbit(_ rx:Double,_ ry:Double,_ col:CGColor,_ weight:Double=2){
            c.setStrokeColor(col);c.setLineWidth(weight);c.strokeEllipse(in:CGRect(x:x-rx,y:y-ry,width:rx*2,height:ry*2))
        }
        switch scene.kind {
        case 0,2:
            let tide=scene.kind==2
            if tide {dot(1180,393,27,gold);orbit(159+13*cos(a),131,mint,6)}
            dot(x,y,126,ink(0x194e8d));orbit(126,126,blue)
            c.saveGState();c.addEllipse(in:CGRect(x:x-126,y:y-126,width:252,height:252));c.clip()
            for j in -3...3 {
                let v=Double(j)*31,r=sqrt(126*126-v*v)
                line(x-r,y+v,x+r,y+v,ink(0x4481b7))
            }
            for j in 0..<9 {orbit(max(1,126*abs(cos(Double(j)*pi/9+a*0.33))),126,ink(0x4481b7),1)}
            c.restoreGState()
            if tide {
                if index<2 {dot(x+198*cos(a*0.33),y+184*sin(a*0.33),18,cream)}
                label("太阳方向 →",1040,215,20,140,gold)
            }else{
                let lat=index==4 ? 118.0:0
                line(x-161,y+lat,x+160,y+lat,mint,3);dot(x-125+250*t,y+lat,10,gold)
                label(index==4 ? "高纬度":"赤道",875,203,23,170,mint)
            }
        case 1:
            let side=230-130*t
            for i in 0...10 {
                let u=Double(i)*side/10
                line(x-side/2+u,y-side/2,x-side/2+u,y+side/2,blue)
                line(x-side/2,y-side/2+u,x+side/2,y-side/2+u,blue)
            }
            if index>=3 {for j in 1...5 {let v=Double(j)*8;line(x-side/2+v,y+side/2+v,x+side/2+v,y+side/2+v,mint);line(x+side/2+v,y-side/2+v,x+side/2+v,y+side/2+v,mint)}}
            label("L    →    L²    →    L³",792,192,26,300,cream)
        case 3:
            dot(1080,533,48,gold)
            for j in 0..<4 {dot(798+Double(j)*39,526+21*sin(Double(j)),42,ink(0x94cde6))}
            for j in 0..<50 {
                let f=(t*2+Double(j)/50).truncatingRemainder(dividingBy:1)
                dot(741+Double(j*67%343),282+214*(index==4 ? 1-f:f),4,mint)
            }
            for j in 0..<4 {for m in 0..<80 {let u=Double(m);dot(690+u*5.7,258-Double(j)*12+9*sin(u*0.24+a),3,blue)}}
            if index==3 {for j in 0..<28 {dot(705+Double(j*37%413),194+Double(j%4)*5,4,cream)}}
        case 4:
            for j in 0...1 {
                let u=821.0+Double(j)*208
                line(u-75,259,u+75,259,low,6)
                let f=(t*3).truncatingRemainder(dividingBy:1)
                let v=index==3 ? 4*f*(1-f)/Double(j+1):max(0,1-f*f*Double(j+1))
                dot(u,282+248*v,23,j==0 ? mint:gold);label(j==0 ? "g":"2g",u-12,204,28,95,cream)
            }
        case 5:
            let colors=[0xf77476,0xffbe62,0xe6dd72,0x61df93,0x55cbef,0x9597ff,0xc58aff]
            for j in 0..<7 {
                let base=Double(j)*39+265
                for m in 0..<210 {
                    let u=Double(m),freq=Double(j+1)*0.023
                    line(709+u*2,base+14*sin(u*freq-a),711+u*2,base+14*sin((u+1)*freq-a),ink(colors[j]),2.7)
                }
            }
            label("波长与频率  /  示意配色",768,191,22,360,cream)
        default:
            for j in 1...4 {orbit(Double(j)*44,Double(j)*44,low)}
            for j in 1...4 {let v=a*Double(j)/4;dot(x+44*Double(j)*cos(v),y+44*Double(j)*sin(v),10,mint)}
            dot(x,y,27,gold)
        }
    }
    static func render(_ scene:ScienceScene,index:Int,frames:Int,size:CGSize,output:URL,image:URL?=nil) async throws {
        let w=Int(size.width),h=Int(size.height)
        let still=try image.map{url -> CGImage in
            guard let cg=NSBitmapImageRep(data:try Data(contentsOf:url))?.cgImage else{throw Issue("科普配图无法解码")}
            return cg
        }
        let writer=try AVAssetWriter(outputURL:output,fileType:.mp4)
        let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:w,AVVideoHeightKey:h])
        let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:w,kCVPixelBufferHeightKey as String:h])
        writer.add(input)
        guard writer.startWriting() else{throw Issue("本机编码器无法启动")}
        var done=false
        defer{if !done {writer.cancelWriting();try? FileManager.default.removeItem(at:output)}}
        writer.startSession(atSourceTime:.zero)
        guard let pool=adaptor.pixelBufferPool else{throw Issue("图解画布创建失败")}
        for n in 0..<frames {
            try Task.checkCancellation()
            let limit=Date().addingTimeInterval(20)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing,Date()<limit else{throw Issue("本地图解编码超时")}
                try await Task.sleep(for:.milliseconds(3))
            }
            try autoreleasepool {
                var ptr:CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil,pool,&ptr)==0,let b=ptr else{throw Issue("无可用视频缓冲")}
                CVPixelBufferLockBaseAddress(b,[])
                guard let ctx=CGContext(data:CVPixelBufferGetBaseAddress(b),width:w,height:h,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(b),space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue) else{CVPixelBufferUnlockBaseAddress(b,[]);throw Issue("绘制图解失败")}
                draw(ctx,scene,index,Double(n)/Double(frames),size,still)
                CVPixelBufferUnlockBaseAddress(b,[])
                guard adaptor.append(b,withPresentationTime:CMTime(value:Int64(n),timescale:24)) else{throw Issue("编码图解失败")}
            }
        }
        input.markAsFinished();await writer.finishWriting()
        guard writer.status == .completed else{throw Issue("图解文件未写完")}
        done=true
    }
}
