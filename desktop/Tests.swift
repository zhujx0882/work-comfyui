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
        try await cloudTests(c,host)
        print("PASS: endpoint checks, missing nodes, graph validation, missing receipt, no resubmit on restore, two shots, \(duration.seconds)s, \(size), audio=\(audio.count)")
    }
}
