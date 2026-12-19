import Foundation
import AVFoundation

@main struct Smoke {
    @MainActor static func main() async throws {
        defer {try? FileManager.default.removeItem(at:Project.library)}
        for v in ["http://example.org","https://a:b@host","https://a/path?token=bad","http://localhost.example.org","file:///tmp/foo","https://x#token"] {
            precondition((try? Client.endpoint(v))==nil)
        }
        let publicData=Data([0,0,0,11]+Array("ssh-ed25519".utf8)+[0,0,0,32]+[UInt8](repeating:1,count:32))
        let publicLine="ssh-ed25519 "+publicData.base64EncodedString()
        let host=try PinnedHost("ssh -p 23 root@example.org",publicLine+" test")
        precondition(host.host=="example.org" && host.publicKey==publicLine)
        for invalid in ["ssh -p 0 root@example.org","ssh -p 22 root@a;b","ssh -p 22 root@example.org -v","ssh -p 22 root@-o"] {
            precondition((try? PinnedHost(invalid,publicLine))==nil)
        }
        precondition((try? PinnedHost("ssh -p 22 root@example.org","ssh-ed25519 invalid"))==nil)
        let addr=CommandLine.arguments[1],c=try Client(addr,"mock")
        do {_=try await c.get("redirect");fatalError("redirect accepted")}catch{}
        let cat=try await c.catalog(Catalog.h3)
        precondition(cat.nodes.count==16)
        let m=try cat.selected()
        precondition(m.steps==4 && cat.shared)
        let graph=m.graph("a boat",864,image:nil,seed:5)
        try cat.validate(graph)
        precondition(graph["7"]==nil)
        precondition((try? Catalog(nodes:[:]).validate(graph))==nil)
        precondition((try? cat.validate(["nodes":[]]))==nil)
        let s=Studio()
        s.client=c;s.catalog=cat;s.ready=true
        let augmented=try await s.customCatalog(["1":["class_type":"FixtureOnly"]],cat,c)
        precondition(augmented.nodes["FixtureOnly"] != nil && cat.nodes["FixtureOnly"]==nil)
        let input=Project(address:addr,shots:["boat in mist","approach shore"],width:1280,mode:"文生视频")
        try await s.execute(input)
        guard let p=Project.read().first,p.completed,p.cursor==2 else {fatalError("completion")}
        let video=AVURLAsset(url:p.finalURL)
        let duration=try await video.load(.duration)
        let tracks=try await video.loadTracks(withMediaType:.video)
        let size=try await tracks[0].load(.naturalSize)
        let audio=try await video.loadTracks(withMediaType:.audio)
        precondition(abs(duration.seconds-10)<0.05 && size.width==1280 && size.height==720 && audio.count==1)
        var resumed=Project(address:addr,shots:["recovered"],width:864,mode:"文生视频")
        resumed.receipt=UUID().uuidString
        try resumed.save()
        let restored=Project.read().first{$0.id==resumed.id}!
        try await s.execute(restored)
        let stats=try await c.get("counts")
        precondition(stats["posts"] as? Int==2 && stats["downloads"] as? Int==3 && stats["leaks"] as? Int==0)
        for (image,ref) in [(nil as String?,false),("test.png",false),("test.png",true)] {
            let g=m.graph("portrait",720,image:image,seed:5,ref:ref)
            let params=(g["8"] as! Obj)["inputs"] as! Obj
            precondition(params["width"] as? Int==736 && params["height"] as? Int==1280)
        }
        let vertical=Project(address:addr,shots:["portrait"],width:720,mode:"文生视频")
        try await s.execute(vertical)
        let saved=Project.read().first{$0.id==vertical.id}!
        let asset=AVURLAsset(url:saved.finalURL)
        let track=try await asset.loadTracks(withMediaType:.video).first!
        let frame=try await track.load(.naturalSize)
        let sound=try await asset.loadTracks(withMediaType:.audio)
        precondition(saved.completed && saved.width==720 && frame==CGSize(width:720,height:1280) && sound.count==1)
        print("PASS portrait",frame,saved.formatLabel)
        for (value,n) in [("0",0),("1",1),("5",1),("37",8),("120",24),("240",48),("241",0),("bad",0)] {
            s.secondsText=value;precondition(s.count==n)
        }
        let trimmed=p.folder.appendingPathComponent("trimmed.mp4")
        try await Film.assemble([p.clip(0),p.clip(1)],width:864,seconds:7,destination:trimmed)
        let span=try await AVURLAsset(url:trimmed).load(.duration).seconds
        precondition(abs(span-7)<0.05)
        let still=p.folder.appendingPathComponent("test.json")
        try json(["1":["class_type":"SaveImage","inputs":Obj()]] as Obj).write(to:still)
        s.mode="API 工作流";s.custom=still
        try await s.prepare()
        let photo=s.pending!
        precondition(photo.png==true)
        try await s.execute(photo)
        let bytes=try Data(contentsOf:photo.finalURL)
        precondition(bytes.starts(with:[137,80,78,71]))
        print("PASS duration input, trimmed",span,"seconds, PNG workflow",bytes.count)
        try await cloudTests(c,host)
        print("PASS: endpoint checks, missing nodes, graph validation, missing receipt, no resubmit on restore, two shots, \(duration.seconds)s, \(size), audio=\(audio.count)")
    }
}
