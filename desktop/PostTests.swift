import Foundation
import WebKit
import AVFoundation

@MainActor func testPublishing(_ c:Client,_ video:URL) async throws {
    precondition(Destination.douyin.accepts(URL(string:"https://creator.douyin.com/creator-micro/content/post/video?from=upload")))
    for path in ["/creator-micro/content/post/video/other","/creator-micro/content/post/image","/creator-micro/content/manage"] {
        precondition(!Destination.douyin.accepts(URL(string:"https://creator.douyin.com"+path)))
    }
    let dir=Project.library.appendingPathComponent("发布测试")
    let all=Destination.allCases
    let copy=try await c.postCopy("一艘船",for:all,model:"mock")
    precondition(copy.count==4)
    let due=Date().addingTimeInterval(3600)
    let source=PostSource(urls:[video],movie:true,adapt:true,cover:nil,ai:true,targets:all,drafts:copy,date:due)
    let key=try await source.key()
    let jobs=try await source.package(in:dir,key:key)
    precondition(jobs.count==4 && jobs.allSatisfy{$0.stage == .waiting && $0.caption.contains("AI")})
    for j in jobs {
        try j.checkFiles()
        precondition(j.target.accepts(j.target.url))
        precondition(!j.target.accepts(URL(string:"https://example.com"+j.target.url.path)))
        precondition(!j.target.accepts(URL(string:"https://"+j.target.url.host!+"/account")))
        if j.target == .album {precondition(j.files.count==4);continue}
        precondition(FileManager.default.fileExists(atPath:j.cover!.path))
        let asset=AVURLAsset(url:j.files[0])
        let track=try await asset.loadTracks(withMediaType:.video).first!
        let dim=try await track.load(.naturalSize)
        let length=try await asset.load(.duration).seconds
        let audio=try await asset.loadTracks(withMediaType:.audio)
        precondition(abs(length-10)<0.15 && !audio.isEmpty)
        precondition(dim==(j.target == .bili ? CGSize(width:1280,height:720):CGSize(width:720,height:1280)))
    }
    let renamed=dir.appendingPathComponent("renamed.mp4")
    try FileManager.default.copyItem(at:video,to:renamed)
    let same=try await PostSource(urls:[renamed],movie:true,adapt:false,cover:nil,ai:false,targets:[.bili],drafts:copy,date:due).key()
    precondition(key==same)
    let file=dir.appendingPathComponent("jobs.json")
    var b=PostBook(file:file)
    try b.commit(jobs)
    do{try b.validate(same,[.bili]);fatalError("duplicate")}catch{}
    let early=try b.activate(due.addingTimeInterval(-1))
    let now=try b.activate(due)
    precondition(early.isEmpty && now.count==4)
    var records=b.jobs
    records[0].automatic=true
    precondition(records[0].shouldAssist(at:due) && !records[0].shouldAssist(at:due.addingTimeInterval(120)) && !records[1].shouldAssist(at:due))
    records[0].stage = .review;records[1].stage = .sent;records[2].stage = .cancelled
    precondition(records[0].visibleStatus.contains("待核对"))
    records[0].observation=PostObservation(outcome:.checking,at:due,detail:"测试")
    try b.commit(records)
    var restored=PostBook(file:file)
    try restored.load()
    let again=try restored.activate(due.addingTimeInterval(90))
    precondition(again.isEmpty && restored.jobs.map(\.stage)==[.review,.sent,.cancelled,.ready])
    precondition(restored.jobs[0].visibleStatus=="审核中" && !restored.jobs[0].actionable)
    precondition(restored.jobs[1].visibleStatus=="已手动确认提交")
    try restored.validate(key,[.red])
    let album=PostSource(urls:jobs.last!.files,movie:false,adapt:false,cover:nil,ai:false,targets:[.album],drafts:copy,date:Date())
    let picture=try await album.package(in:dir.appendingPathComponent("photos"),key:album.key())
    precondition(picture.first?.files.count==4 && picture.first?.stage == .ready)
    let store=PublisherStore()
    let studio=Studio()
    studio.key="mock";studio.testWriter=c;studio.selectWriter("deepseek-flash")
    var finished=Project(address:"offline",shots:["一艘船"],width:1280,mode:"文生视频")
    finished.completed=true;finished.autoPost=true
    try finished.save()
    try FileManager.default.copyItem(at:video,to:finished.finalURL)
    await store.fromFinished(finished,studio:studio)
    precondition(store.ready.count==4,store.status)
    let one=store.ready[0]
    var updated=one.copy;updated.title="新标题"
    try store.revise(one,updated)
    let againStore=PublisherStore()
    precondition(againStore.ready.first?.copy.title=="新标题")
    try againStore.set(one,.review)
    precondition(PublisherStore().ready.count==3)
    againStore.recordTransfer(one.id,PostTransfer(step:.uploading,percent:43,detail:"测试进度"))
    precondition(PublisherStore().book.jobs.first{$0.id==one.id}?.transfer?.percent==43)
    againStore.recordTransfer(one.id,PostTransfer(step:.failed,percent:nil,detail:"上传失败"))
    precondition(againStore.canTransfer(one.id))
    againStore.recordTransfer(one.id,PostTransfer(step:.receipt,percent:nil,detail:"网页提示提交成功"))
    againStore.recordTransfer(one.id,PostTransfer(step:.select,percent:nil,detail:"不应被更新"))
    let saved=PublisherStore().book.jobs.first{$0.id==one.id}!
    precondition(!saved.actionable && saved.transfer?.step == .receipt && saved.submitted != nil)
    precondition(!againStore.canTransfer(one.id) && saved.visibleStatus != "已发布")
    print("PASS transfer persistence, retry, receipt and lock")
    let skipStore=PublisherStore()
    skipStore.book=PostBook(file:dir.appendingPathComponent("未登录测试.json"))
    var pending=jobs.filter{$0.target != .bili}
    for index in pending.indices {pending[index].stage = .ready}
    try skipStore.book.commit(pending)
    skipStore.logins=[.red:.no,.douyin:.no]
    skipStore.distribute(pending,autoSubmit:true)
    precondition(skipStore.ready.count==3 && skipStore.status.contains("需登录"))
    print("PASS offline accounts keep unsubmitted batch ready")
    let bili=jobs.first{$0.target == .bili}!
    try await testUploadMonitor(bili)
    for item in jobs {try await testUploadMonitor(item,submit:true)}
    try await testPostWebKit()
    print("PASS finished project to four prepared packages, revision and restart")
    print("PASS 4 platform drafts, audio, 720p landscape/portrait, covers, albums, duplicate, due time and recovery")
}

@MainActor private func testPostWebKit()async throws {
    _=NSApplication.shared
    for link in ["bitbrowser://cc/","bitbrowser://cc","BITBROWSER://CC/?probe=1"] {
        precondition(PublishingNavigation.policy(for:URL(string:link)) == .cancel)
    }
    for link in ["https://creator.douyin.com/creator-micro/content/upload","https://creator.xiaohongshu.com/creator/post","https://member.bilibili.com/","bitbrowser://other/","bitbrowser://cc/open","about:blank"] {
        precondition(PublishingNavigation.policy(for:URL(string:link)) == .allow)
    }
    let probe=PublishingProfile.makeView()
    precondition(probe.navigationDelegate === PublishingNavigation.background)
    let foreground=PostBrowser(.douyin)
    precondition(foreground.web.navigationDelegate === foreground)
    print("PASS external URL prompt guard · background, foreground, platform pages and unrelated URLs")
    let config=WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let web=WKWebView(frame:CGRect(x:0,y:0,width:980,height:680),configuration:config)
    let base=URL(string:"https://fixture.invalid/post")!
    web.loadHTMLString("<input placeholder='标题'><div contenteditable='true' class='tiptap'></div><button onclick='window.sent=true'>发布</button>",baseURL:base)
    for _ in 0..<300 {
        if !web.isLoading && web.url != nil {break}
        try await Task.sleep(for:.milliseconds(40))
    }
    let params:[String:Any]=["originURL":"https://fixture.invalid","allowed":["/post"],"title":"测试作品","caption":"图文内容","action":"fill","combine":false,"count":1,"image":false]
    let answer=try await web.callAsyncJavaScript(draftScript,arguments:params,in:nil,contentWorld:.defaultClient)
    guard answer as? String=="已填写标题和正文，请核对" else{throw Issue("WebKit 表单检查失败 "+String(describing:answer))}
    let result=try await web.evaluateJavaScript("document.querySelector('input').value==='测试作品' && document.querySelector('div').innerText==='图文内容' && !window.sent")
    precondition(result as? Bool==true)
    for target in [Destination.bili,.douyin,.red,.album] {
        web.loadHTMLString("<input type=file><div>作品管理</div>",baseURL:target.url)
        for _ in 0..<300 {
            if !web.isLoading && web.url==target.url {break}
            try await Task.sleep(for:.milliseconds(30))
        }
        let bare=await LoginIndicator.inspect(web,for:target)
        precondition(bare == .unknown)
        _=try await web.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend','<header><div class=avatar>用户</div></header>')")
        let signed=await LoginIndicator.inspect(web,for:target)
        precondition(signed == .yes)
        _=try await web.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend','<button>扫码登录</button>')")
        let expired=await LoginIndicator.inspect(web,for:target)
        precondition(expired == .no)
    }
    print("PASS login indicators · account, sign-out overlay, uncertain editor across four destinations")
    print("PASS embedded WebKit fixture, isolated field filling, no submission")
}

// Two independent launches, local fixture only. No account data is inspected.
@MainActor func profileTest(_ phase:String,_ port:String)async throws {
    _=NSApplication.shared
    guard let number=UInt16(port),["write","read"].contains(phase) else{throw Issue("invalid fixture")}
    let web=PublishingProfile.makeView()
    precondition(web.configuration.websiteDataStore.isPersistent)
    precondition(web.configuration.websiteDataStore === PublishingProfile.store)
    let url=URL(string:"http://127.0.0.1:\(number)/profile")!
    web.load(URLRequest(url:url))
    for _ in 0..<300 {
        if !web.isLoading && web.url==url {break}
        try await Task.sleep(for:.milliseconds(30))
    }
    guard web.url==url,!web.isLoading else{throw Issue("fixture did not load")}
    let script=phase=="write" ?
        "localStorage.setItem('studioFixture','ready');localStorage.getItem('studioFixture')" :
        "(()=>{const v=localStorage.getItem('studioFixture');localStorage.removeItem('studioFixture');return v})()"
    let marker=try await web.evaluateJavaScript(script)
    guard marker as? String=="ready" else{throw Issue("persistent profile marker missing")}
    try await Task.sleep(for:.seconds(1))
    print("PASS WebKit persistent profile "+phase)
}

@MainActor private func testUploadMonitor(_ original:PostJob,submit:Bool=false)async throws {
    var job=original
    job.stage = .ready
    let window=PostBrowser(job.target)
    defer{window.stop();window.panel.orderOut(nil)}
    window.job=job
    window.allowed={$0==job.id}
    var attempts=0
    let store=PublisherStore()
    if submit {
        let path=job.folder.deletingLastPathComponent().appendingPathComponent("自动投稿记录.json")
        store.book=PostBook(file:path)
        try store.book.commit([job])
        try store.set(job,.review)
        window.onTransfer={store.recordTransfer($0,$1)}
        window.reserve={item in
            attempts+=1
            return store.reserveSubmission(item)
        }
    }
    var fixture="""
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; form-action 'none'">
    <input id=temporary type=file multiple accept=".mp4,.mov" onclick="window.wrong=true;return false">
    <input type=file accept=".txt" onclick="window.wrong=true;return false">
    <div id=slot></div>
    <p id='progress'></p><button onclick='window.published=true'>发布</button>
    """
    if job.target != .bili {
        fixture=fixture.replacingOccurrences(of:"accept=\".mp4,.mov\"",with:"accept=\".txt\"")
            .replacingOccurrences(of:"window.published=true'>发布",with:"window.published=true'>存草稿")
    }
    let web=window.web
    web.loadHTMLString(fixture,baseURL:job.target.url)
    for _ in 0..<200 {
        if !web.isLoading && web.url==job.target.url {break}
        try await Task.sleep(for:.milliseconds(50))
    }
    func waitFor(_ step:TransferStep)async throws {
        for _ in 0..<100 {
            if window.transfer?.step==step{return}
            try await Task.sleep(for:.milliseconds(60))
        }
        throw Issue("上传监测状态未达到 "+step.rawValue+" · "+window.message)
    }
    let early=await window.run("inspect")
    guard !early.hasPrefix("发布控件") else{throw Issue("过早选择临时控件 "+early)}
    if job.target == .bili {
    _=try await web.evaluateJavaScript("""
    document.getElementById('slot').innerHTML=`
      <div class="bcc-upload-wrapper">
        <div class="upload-area" onclick="document.getElementById('real').click()"><div class="upload-btn no-events">上传视频</div></div>
        <input hidden multiple id=real type=file accept=".mp4,.mov" onchange="document.getElementById('progress').innerText='上传中 36%'">
      </div>`
    """)
    } else {
        let field=job.target == .album ? "multiple accept='.jpg,.jpeg,.png,.webp'" : "accept='.mp4,.mov'"
        _=try await web.evaluateJavaScript("""
        document.getElementById('slot').innerHTML=`<input hidden id=real type=file \(field) onchange="document.getElementById('progress').innerText='上传中 36%'">`
        """)
    }
    let ready=await window.run("inspect")
    guard ready.hasPrefix("发布控件") else{throw Issue("未匹配正式上传区 "+ready)}
    if submit {
        window.show(job,automatic:true,autoSubmit:true)
        precondition(!window.panel.isVisible && !window.panel.isKeyWindow)
    } else {await window.upload()}
    // WKOpenPanel completion precedes the page's asynchronous change event.
    try await waitFor(.uploading)
    let selected=try await web.evaluateJavaScript("!window.wrong && document.querySelector('#real').files.length===\(job.files.count) && document.querySelector('#real').files[0].size>0")
    guard selected as? Bool==true else{throw Issue("WebKit 未接收测试视频 "+window.message)}
    print("PASS",job.target.rawValue,"native WebKit picker · files",job.files.count)
    _=try await web.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend','<input placeholder=标题><textarea placeholder=简介></textarea>')")

    precondition(window.transfer?.percent==36)
    let blank=try await web.evaluateJavaScript("document.querySelector('input[placeholder]').value==='' && !window.published")
    precondition(blank as? Bool==true)
    if job.target == .douyin {
        _=try await web.evaluateJavaScript("history.replaceState({},'', '/creator-micro/content/post/video')")
    }
    if submit {
        if job.ai && job.target == .bili {
            _=try await web.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend','<input placeholder=创作声明 value=含AI生成内容 readonly>')")
        } else if job.ai && job.target == .red {
            _=try await web.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend','<span>笔记含AI合成内容</span>')")
        } else if job.ai && job.target == .douyin {
            // Model the platform retaining the last rich-text block, even if the DOM shows more.
            _=try await web.evaluateJavaScript(#"""
            const editor=document.createElement('div');editor.contentEditable='true';editor.className='zone-container';
            document.querySelector('textarea').replaceWith(editor);
            document.body.insertAdjacentHTML('beforeend','<span id=count>0 / 1000</span><span>内容由AI生成</span>');
            editor.oninput=()=>{
                window.savedCaption=editor.innerText.split('\n').pop();
                document.querySelector('#count').innerText=window.savedCaption.length+' / 1000';
            };
            true
            """#)
        }
        let file=job.files[0].deletingPathExtension().lastPathComponent
        _=try await web.callAsyncJavaScript("""
        document.querySelector('input[placeholder]').value=file;
        document.body.insertAdjacentHTML('beforeend','<button id="now"><span>\(job.target.publishLabel)</span></button>');
        window.clicks=0;
        document.getElementById('now').onclick=()=>{window.clicks++;document.getElementById('progress').innerText='投稿成功'};
        """,arguments:["file":file],in:nil,contentWorld:.page)
    }
    _=try await web.evaluateJavaScript("document.getElementById('progress').innerText='全部上传完成'")
    try await waitFor(.ready)
    let filled=try await web.evaluateJavaScript("document.querySelector('input[placeholder]').value.length>0 && (document.querySelector('textarea')?.value || window.savedCaption || '').length>0 && !window.published")
    precondition(filled as? Bool==true)
    if submit {
        try await waitFor(.receipt)
        if job.ai && job.target == .douyin {
            let saved=try await web.evaluateJavaScript("window.savedCaption")
            guard saved as? String == job.caption.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ") else{
                throw Issue("抖音编辑器未保存完整正文、话题与 AI 声明")
            }
            print("PASS Douyin native editor stored full caption in one block")
        }
        let clicks=try await web.evaluateJavaScript("window.clicks")
        precondition(clicks as? Int==1 && attempts==1 && !store.reserveSubmission(job))
        var loaded=PostBook(file:store.book.file)
        try loaded.load()
        precondition(loaded.jobs[0].submissionAttempt != nil && !loaded.jobs[0].actionable)
        precondition(!window.panel.isVisible && !window.panel.isKeyWindow)
        print("PASS",job.target.rawValue,"hidden one-shot native WebKit submission · filename correction, click once, persisted lock, mock receipt")
        return
    }
    _=try await web.evaluateJavaScript("document.getElementById('progress').innerText='投稿成功'")
    try await waitFor(.receipt)
    print("PASS WebKit transfer monitor · progress before fill, receipt and no publish click")
}
