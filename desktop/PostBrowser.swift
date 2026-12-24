import SwiftUI
import WebKit

// Only a confirmed, single-use distribution can submit. Keep user edits intact.
let draftScript = #"""
if (location.origin !== originURL || !allowed.some(x=>location.pathname===x || (x.endsWith('/') && location.pathname.startsWith(x)))) return '请先进入官方发布页';
const visible=e=>e && e.getClientRects().length>0 && !e.disabled && !e.readOnly;
if ([...document.querySelectorAll('input[type=password],input[autocomplete=one-time-code]')].some(visible)) return '请先登录';
// Bilibili mounts a temporary MP4 chooser before its visible upload widget.
const bili=originURL==='https://member.bilibili.com';
const red=originURL==='https://creator.xiaohongshu.com';
const douyin=originURL==='https://creator.douyin.com';
const label=bili?'立即投稿':'发布';
const supported=bili||red||douyin;
const captionOnly=douyin&&combine;
const targetParam=new URL(location.href).searchParams.get('target');
const wrongType=red&&targetParam&&targetParam!==(image?'image':'video');
const matchesKind=e=>(image?/image|jpg|png|jpeg/i:/video|mp4|mov/i).test(e.accept);
const pickers=()=>[...document.querySelectorAll('input[type=file]')].filter(e=>!e.disabled&&matchesKind(e)&&(count<2||e.multiple));
const authorized=supported && typeof ticket==='string' && ticket.length>0;
const pending=authorized && globalThis.zjSubmission?.ticket===ticket?globalThis.zjSubmission:null;
if(wrongType && action!=='progress')return '小红书素材类型与当前页面不符，已暂停。';
if((red||douyin)&&action==='inspect'){
 if(pickers().length===1)return '发布控件可见，请核对账号';
 if(/扫码登录|验证码登录|请先登录|立即登录|登录已过期/.test(document.body.innerText))return '请先登录';
 return '等待对应的上传区';
}
const videoFile=e=>!e.disabled && /video|\.mp4\b|\.mov\b/i.test(e.accept);
function videoArea(){
 const areas=[...document.querySelectorAll('.bcc-upload-wrapper .upload-area')].filter(e=>{
   const style=getComputedStyle(e);
   return visible(e)&&style.visibility==='visible'&&style.opacity!=='0'&&style.pointerEvents!=='none'
     && e.innerText.includes('上传视频') && !e.closest('[aria-disabled=true]');
 });
 if(areas.length!==1)return null;
 const area=areas[0],root=area.closest('.bcc-upload-wrapper');
 const files=[...root.querySelectorAll('input[type=file]')].filter(videoFile);
 return files.length===1&&!files[0].files.length ? area:null;
}
if(bili && action==='inspect'){
 if(document.querySelector('input[placeholder*="标题"],textarea[placeholder*="简介"],[contenteditable=true]'))return '已有投稿表单，请核对';
 return videoArea()?'发布控件可见，请核对账号':'等待 B 站视频上传区';
}
if(action==='checkArea')return bili&&videoArea()?'empty':'unknown';
if(action==='progress'||action==='upload'){
 const walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
 const labels=[];
 while(walker.nextNode()){
   const node=walker.currentNode,e=node.parentElement;
   if(!e||!node.nodeValue.trim()||e.closest('textarea,script,style,[contenteditable],input,[role=textbox],button')||!visible(e)||getComputedStyle(e).visibility==='hidden')continue;
   labels.push(node.nodeValue.trim());
 }
 const text=labels.join('\n');
 const line=re=>text.split(/\n/).some(v=>re.test(v.trim()));
 if(line(/^(?:视频|作品|笔记|稿件)?(?:投稿成功|投递成功|发布成功|提交成功)[！!。]?$/))return 'receipt';
 if(supported && action==='progress' && globalThis.zjSubmission?.clicked){
   if(line(/^(?:请|至少|必须|还需|未)(?:选择|添加|填写|设置|上传|输入|补充)?.{0,8}(?:分区|标签|封面|声明|验证|分类|稿件类型).{0,20}$/))return 'formError';
 }
 if(line(/^(?:投稿失败|提交失败|发布失败)(?:[，：,:！!].*)?$/))return 'rejected';
 if(line(/^(?:视频|图片|文件|素材)?(?:上传失败|上传出错|上传中断|文件格式不支持|文件过大)(?:[，：,:！! ].*)?$/))return 'failed';
 const match=text.match(/(?:正在上传|上传中|上传进度|已上传|上传速度)[^\n%]{0,24}?(\d{1,3}(?:\.\d+)?)\s*%/);
 if(match&&+match[1]<100)return 'progress:'+Math.floor(+match[1]);
 if(line(/^(?:正在上传|上传中|视频上传中|图片上传中|等待上传)[…\. ]*$/))return 'progress';
 const bars=[...document.querySelectorAll('[role=progressbar],progress')].filter(e=>visible(e)&&/上传|upload/i.test([e.className,e.getAttribute('aria-label'),e.parentElement?.className].join(' ')));
 if(bars.length){
   const percents=bars.map(e=>100*Number(e.getAttribute('aria-valuenow')??e.getAttribute('value')??NaN)/Number(e.getAttribute('aria-valuemax')??e.getAttribute('max')??(e.tagName==='PROGRESS'?1:100)));
   if(percents.some(n=>!(n>=0&&n<=100)))return 'progress';
   if(Math.min(...percents)<100)return 'progress:'+Math.floor(Math.min(...percents));
 }
 const done=text.split(/\n/).filter(v=>/^(?:视频|文件|图片|素材)?上传(?:完成|成功)[！!。]?$/.test(v.trim())).length;
 if(done>=count && count>0 || line(/^(?:全部上传完成|全部上传成功)$/))return 'uploaded';
 if(match&&+match[1]===100)return 'progress:100';
 if(done||bars.length)return 'progress';
 if(action==='progress'){
   // Some editors remove the completed progress bar. Require both an editable preview and a ready publish button.
   if((red||douyin) && !wrongType && (!authorized || pending?.file) &&
      [...document.querySelectorAll('button,[role=button]')].some(e=>visible(e)&&e.innerText.trim()==='发布'&&!e.closest('header,nav,aside,[aria-disabled=true]')) &&
      [...document.querySelectorAll('[contenteditable=true],textarea')].some(visible)){
     const previews=[...document.querySelectorAll('[class*="preview"] img,[class*="image-item"] img,[class*="img-item"] img')].filter(e=>visible(e)&&e.complete&&e.naturalWidth>0);
     if(image && previews.length===count && !previews.some(e=>e.closest('[class*="loading"],[class*="error"]')))return 'uploaded';
     if(!image && [...document.querySelectorAll('video')].some(e=>e.readyState>=1&&e.duration>0) && /重新上传|更换视频|替换视频/.test(text))return 'uploaded';
   }
   return 'unknown';
 }
 if([...document.querySelectorAll('input[type=file]')].some(e=>e.files?.length))return '当前已有素材，请核对后再操作';
 if([...document.querySelectorAll('textarea,input[type=text],[contenteditable=true]')].some(e=>visible(e)&&(e.isContentEditable?e.innerText:e.value).trim()))return '当前表单已有内容，请手动核对原稿';
}
if (action==='upload') {
  const files=pickers();
  const picker=bili ? videoArea() : files.length===1?files[0]:null;
  if(!picker)return '未找到唯一的空上传框，请在网页内选择素材';
  if(authorized){
    const list=typeof expected==='undefined'?[{name:filename,size:bytes}]:expected;
    if(list.length!==count || !list.length || list.some(f=>!f.name||f.size<=0))return '未能核对发布包文件';
    globalThis.zjSubmission?.controller.abort();
    const flow={ticket,controller:new AbortController(),file:false,clicked:false,edited:false,count,image};
    globalThis.zjSubmission=flow;
    const listen=(name,handler)=>document.addEventListener(name,handler,{capture:true,signal:flow.controller.signal});
    listen('change',ev=>{
      const e=ev.target;
      if(e.type!=='file')return;
      const chosen=[...(e.files||[])];
      if(flow.file || (bili ? !videoFile(e):e!==picker) || chosen.length!==count ||
        chosen.some((f,i)=>f.name!==list[i].name||f.size!==list[i].size))flow.edited=true;
      else flow.file=true;
    });
    listen('drop',ev=>{if(ev.dataTransfer?.files?.length)flow.edited=true});
    listen('click',ev=>{
      if(ev.composedPath().some(e=>e.matches?.('button,[role=button],a,.publish-btn,.submit-add,[class*=submit-btn],[class*=publishBtn],[class*=publish-button]')&&e.innerText?.trim()===label))flow.clicked=true;
      if(flow.file && ev.isTrusted && ev.composedPath().some(e=>e.matches?.('button,a,[role=button],[role=tab],[class*=delete],[class*=remove]')))flow.edited=true;
    });
    listen('submit',()=>{flow.clicked=true});
    listen('input',ev=>{
      if(ev.isTrusted && ev.target.matches('input:not([type=file]),textarea,[contenteditable=true]'))flow.edited=true;
    });
  }
  picker.click();
  return '已请求选择素材';
}
const fields=[...document.querySelectorAll('input:not([type]),input[type=text],textarea,[contenteditable=true]')].filter(visible);
const hint=e=>[e.placeholder,e.getAttribute('data-placeholder'),e.getAttribute('aria-label'),e.className].join(' ');
const find=re=>fields.find(x=>re.test(hint(x)));
const titleField=find(/标题|title-input|稿件名/i);
const bodyField=fields.find(x=>x!==titleField && /简介|描述|正文|分享你的|作品介绍|稿件介绍|description|zone-container|tiptap|ql-editor|ProseMirror|editor-kit/i.test(hint(x)));
if(action==='inspect')return titleField||bodyField||document.querySelector('input[type=file]')?'发布控件可见，请核对账号':'登录状态待核对';
const val=e=>(e?.isContentEditable?e.innerText:e?.value||'').trim();
const flow=pending;
const merged=captionOnly&&!titleField;
const expectedBody=merged?title+'\n'+caption:caption;
const correctFiles=()=>flow && flow.count===count && flow.image===image && flow.file && !flow.edited && !flow.clicked;

function checkSubmission(){
 if(!correctFiles())return '素材、页面或投稿状态已改变，已停止自动投稿。';
 const shown=e=>e.getClientRects().length>0 && getComputedStyle(e).visibility==='visible' && getComputedStyle(e).opacity!=='0';
 if([...document.querySelectorAll('[role=dialog],dialog[open],.geetest_panel,[aria-modal=true]')].some(shown))return '请处理网页弹窗或验证。';
 if(!title.trim() || (!merged && val(titleField)!==title.trim()))return '请核对标题，当前标题与发布包不一致。';
 const norm=t=>t.replace(/\s+/g,' ').trim();
 if(!norm(caption)||norm(val(bodyField))!==norm(expectedBody))return '请核对简介，网页正文与发布包不一致。';
 if([...document.querySelectorAll('[aria-invalid=true],:invalid,.form-error,.error-tip,.bcc-form-item.is-error')].some(shown))return '有必填项未通过检查，请核对封面、分区、标签和声明。';
 const exact=e=>e.innerText?.trim()===label;
 if(douyin && !location.pathname.startsWith('/creator-micro/content/publish'))return '等待抖音作品编辑页。';
 if(document.querySelector('[aria-busy=true]') || [...document.querySelectorAll('progress,[role=progressbar]')].some(e=>shown(e)&&/上传|upload/i.test([e.className,e.getAttribute('aria-label'),e.parentElement?.className].join(' '))&&Number(e.getAttribute('aria-valuenow')??e.value??0)<Number(e.getAttribute('aria-valuemax')??e.max??100)))return '等待上传结束。';
 const options=[...document.querySelectorAll(bili?'button,[role=button],a,div,span':'button,[role=button],.publish-btn,[class*="publishBtn"],[class*="publish-button"]')].filter(e=>shown(e)&&exact(e)&&!e.closest('[contenteditable],textarea,[role=textbox],nav,header,aside,[role=navigation]'));
 const buttons=options.filter(e=>!options.some(child=>child!==e&&e.contains(child)));
 if(buttons.length!==1)return '未找到唯一的「'+label+'」，请核对页面。';
 const btn=buttons[0].closest('button,[role=button],a,.submit-add,[class*=submit-btn]')||buttons[0];
 if(!exact(btn)||btn.closest('[disabled],[aria-disabled=true],[aria-busy=true],.disabled,[class*="-disabled"],[class*="--loading"]')||getComputedStyle(btn).pointerEvents==='none')return label+'尚不可用，请检查必填项。';
 if(action==='commitSubmission'){
   flow.clicked=true;
   btn.click();
   return 'clicked';
 }
 return 'ready';
}
if(action==='checkSubmission'||action==='commitSubmission')return checkSubmission();
if(action!=='fill')return '未知操作';
function fill(e,v){
 if(!e)return false;
 const old=val(e);
 if(old===v.trim())return true;
 if(old && !(e===titleField && flow?.file && !flow.edited && !flow.clicked && [filename,filename.replace(/\.[^.]+$/,'')].includes(old)))return false;
 if(e.maxLength>0 && v.length>e.maxLength)return false;
 e.focus();
 if(e.isContentEditable)e.innerText=v;
 else Object.getOwnPropertyDescriptor(e instanceof HTMLTextAreaElement?HTMLTextAreaElement.prototype:HTMLInputElement.prototype,'value').set.call(e,v);
 e.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertText',data:v}));
 e.dispatchEvent(new Event('change',{bubbles:true}));e.blur();
 return true;
}
if(authorized&&!correctFiles())return '未能核对文件或页面已编辑，请手动检查';
const a=merged||fill(titleField,title);
const b=fill(bodyField,expectedBody);
return a&&b?'已填写标题和正文，请核对':a?'已填标题，请核对正文':b?'已填正文，请核对标题':'未找到可填写的空栏，请手动粘贴';
"""#

// Block this external-app probe before macOS
// attempts to launch an external app, including in background status views.
@MainActor class PublishingNavigation:NSObject,WKNavigationDelegate {
    static let background=PublishingNavigation()
    static func policy(for url:URL?)->WKNavigationActionPolicy {
        guard let url,url.scheme?.lowercased()=="bitbrowser",url.host?.lowercased()=="cc",
              url.path.isEmpty || url.path=="/" else{return .allow}
        return .cancel
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                 decisionHandler:@escaping @MainActor (WKNavigationActionPolicy)->Void) {
        decisionHandler(Self.policy(for:action.request.url))
    }
}

// Retain the pre-1.0.2 WebKit profile. Creating a new identifier would strand existing sign-ins.
@MainActor enum PublishingProfile {
    static let store:WKWebsiteDataStore = {
        let data=WKWebsiteDataStore.default()
        data.proxyConfigurations=[DirectNetwork.shared.config]
        return data
    }()
    static func makeView()->WKWebView {
        let config=WKWebViewConfiguration()
        config.websiteDataStore=store
        let view=WKWebView(frame:CGRect(x:0,y:0,width:1100,height:760),configuration:config)
        view.navigationDelegate=PublishingNavigation.background
        return view
    }
}

@MainActor final class PostBrowser:PublishingNavigation,ObservableObject,WKUIDelegate,NSWindowDelegate {
    let target:Destination
    var onClose:(()->Void)?
    var onTransfer:((UUID,PostTransfer)->Void)?
    var allowed:((UUID)->Bool)?
    @Published var transfer:PostTransfer?
    var reserve:((PostJob)->Bool)?
    @Published private(set) var submissionTicket:String?
    private var awaitingReceipt=false
    private var generation=UUID()
    private var monitoring:Task<Void,Never>?
    private var handed=false
    private var filled=false
    private var attempted=false
    private func report(_ step:TransferStep,_ text:String,_ percent:Int?=nil){
        guard let job else{return}
        if [.select,.failed,.receipt,.rejected,.needsInput].contains(step){submissionTicket=nil}
        message=text
        if transfer?.step==step && transfer?.detail==text && transfer?.percent==percent{return}
        let state=PostTransfer(step:step,percent:percent,detail:text)
        transfer=state
        onTransfer?(job.id,state)
    }
    let web=PublishingProfile.makeView()
    let panel=NSWindow(contentRect:NSRect(x:0,y:0,width:1100,height:755),styleMask:[.titled,.resizable,.closable,.miniaturizable],backing:.buffered,defer:false)
    @Published var job:PostJob?
    @Published var message="请在平台页面登录并核对账号"
    @Published var location=""
    private var grant:(UUID,Date)?
    private var automate:Task<Void,Never>?
    init(_ destination:Destination) {
        target=destination
        super.init()
        web.uiDelegate=self;web.navigationDelegate=self
        panel.isReleasedWhenClosed=false;panel.delegate=self;panel.center()
        panel.title="智驾 · "+target.rawValue
        panel.contentView=NSHostingView(rootView:PostWindow(browser:self))
    }
    func show(_ entry:PostJob?=nil,automatic:Bool=false,autoSubmit:Bool=false) {
        let fresh=entry?.id != job?.id || web.url==nil
        #if TESTING
        // An upload test must have loaded its in-memory fixture. Never navigate or take focus.
        precondition(!fresh && web.url==target.url && !panel.isVisible)
        #else
        if fresh {
            stop();awaitingReceipt=entry?.submissionAttempt != nil;job=entry;transfer=entry?.transfer;filled=false;handed=false;attempted=false
            message="等待官方页面，请核对登录账号"
            web.load(URLRequest(url:target.url))
        }
        panel.makeKeyAndOrderFront(nil)
        #endif
        guard let entry else{return}
        if fresh,let prior=transfer,[.opening,.handed,.uploading].contains(prior.step) {
            report(.uncertain,"上次监测已中断，先核对管理页和投稿页，再决定是否重新上传。")
        }
        if automatic && !attempted && entry.transfer==nil {
            attempted=true
            if autoSubmit && entry.target == target && entry.stage == .ready && entry.submissionAttempt==nil {
                submissionTicket=UUID().uuidString
            }
            report(.opening,submissionTicket==nil ? "等待上传控件，不会自动发布":"本次将自动发布一次，点击停止辅助可取消。")
            let token=generation
            automate=Task { [weak self] in
                guard let self else{return}
                var stable=0
                for _ in 0..<75 {
                    do {try await Task.sleep(for:.seconds(1))}catch{return}
                    guard token==generation,!handed,allowed?(entry.id)==true else{return}
                    if target.accepts(web.url) && (target != .bili || !web.isLoading) {
                        let state=await run("inspect")
                        guard token==generation,!handed,!Task.isCancelled else{return}
                        if state=="请先登录" {
                            report(.select,"请先登录并核对账号。未自动上传或发布，登录后可手动上传。")
                            return
                        }
                        if state.hasPrefix("已有投稿表单"){submissionTicket=nil;report(.uncertain,"页面已有投稿表单，未重复上传。请核对视频和标题。");return}
                        stable=state.hasPrefix("发布控件") ? stable+1 : 0
                        if stable >= 2 {automate=nil;await upload();return}
                    } else {
                        stable=0
                    }
                }
                report(.select,"未找到上传控件。请登录并打开投稿页，再选择素材。")
            }
        } else if !handed && transfer==nil {
            report(.select,"旧任务没有上传回执，请先核对作品管理页和投稿页。")
        } else if handed {watch()}
    }
    func stop(){
        submissionTicket=nil;generation=UUID()
        automate?.cancel();automate=nil;monitoring?.cancel();monitoring=nil;grant=nil
    }
    private func submitOnce(_ item:PostJob,token:UUID)async {
        guard submissionTicket != nil,handed,target == item.target,!awaitingReceipt else{return}
        for _ in 0..<5 {
            do{try await Task.sleep(for:.seconds(1))}catch{return}
            guard token==generation,submissionTicket != nil,allowed?(item.id)==true else{return}
            let result=await run("checkSubmission")
            guard token==generation,!Task.isCancelled else{return}
            if result=="ready" {
                guard reserve?(item)==true else{
                    submissionTicket=nil;report(.needsInput,"未能保存投稿记录，未自动提交。");return
                }
                awaitingReceipt=true
                let answer=await run("commitSubmission")
                submissionTicket=nil
                guard token==generation,!Task.isCancelled else{return}
                report(.submitting,answer=="clicked" ? "已点击「\(target.publishLabel)」，等待平台回执。请勿重复提交。":"提交结果待核对。"+answer)
                return
            }
            message=result
        }
        submissionTicket=nil
        report(.needsInput,message+" 本次自动投稿已停止。")
    }
    func watch(){
        monitoring?.cancel()
        let token=generation
        monitoring=Task { [weak self] in
            guard let self,let job else{return}
            var idle=0
            for _ in 0..<1800 {
                do{try await Task.sleep(for:.seconds(1))}catch{return}
                guard token==generation,allowed?(job.id)==true else{return}
                if web.url?.host==target.manager.host && web.url?.path==target.manager.path {onClose?();return}
                let state=await run("progress")
                guard token==generation,!Task.isCancelled,allowed?(job.id)==true else{return}
                if state=="请先登录" && !awaitingReceipt {
                    report(.needsInput,"请先登录，自动发布已停止。请在作品管理中核对是否已提交。");return
                }
                if state=="receipt" {
                    report(.receipt,"网页提示提交成功，正在核对作品管理页。")
                    onClose?();return
                }
                if state=="formError" && awaitingReceipt {
                    report(.needsInput,"平台提示还需补充信息或验证。请在当前页面核对必填项，智驾不会再次点击。")
                    return
                }
                if state=="rejected" {report(.rejected,"请核对平台提示，修正后在网页提交，无需重复上传。");return}
                if awaitingReceipt {
                    idle+=1
                    if idle==8 {onClose?()}
                    if idle==30 {report(.submitting,"未收到明确回执，请检查网页提示和稿件管理。不会自动重试。");return}
                    continue
                }
                if state=="failed" {report(.failed,"网页报告上传出错。请检查格式和网络，确认没有进行中的上传后重试。");return}
                if state.hasPrefix("progress"){
                    idle=0
                    let percent=Int(state.dropFirst("progress:".count))
                    report(.uploading,percent==100 ? "传输达到 100%，等待平台确认。":"等待平台确认上传完成。",percent)
                }else if state=="uploaded" {
                    idle=0
                    if filled {continue}
                    report(.uploaded,submissionTicket==nil ? "请核对网页中的素材和文案，再手动提交。":"已上传，正在核对投稿信息。")
                    if handed && !filled {
                        let result=await run("fill")
                        guard token==generation,!Task.isCancelled else{return}
                        if result.hasPrefix("已填写") {
                            filled=true;report(.ready,submissionTicket==nil ? "请核对账号、素材、标题和正文，在网页确认发布。":"正在核对本次发布信息。")
                            await submitOnce(job,token:token)
                        } else if result.hasPrefix("已填") {
                            if submissionTicket != nil {
                                filled=true;submissionTicket=nil;report(.needsInput,result+"。未自动投稿，请手动核对。")
                            } else {filled=true;report(.uploaded,result)}
                        } else if submissionTicket != nil && result.hasPrefix("未能核对") {
                            filled=true;submissionTicket=nil;report(.needsInput,result)
                        }
                    }
                }else{
                    idle+=1
                    if idle==15 && transfer?.step != .uploaded && transfer?.step != .ready {
                        let empty=target == .bili ? await run("checkArea"):"unknown"
                        guard token==generation,!Task.isCancelled else{return}
                        report(.uncertain,empty=="empty" ? "B 站仍显示空上传区。请检查是否已有稿件，确认未上传后将上方视频拖入网页。" : "网页未提供明确进度，请查看平台提示。仍在监测，不会自动重传。")
                    }
                }
            }
            if transfer?.step == .uploading {report(.uncertain,"监测超时，请检查网页上传进度。")}
        }
    }
    func accepted(){
        grant=nil;handed=true;filled=false
        report(.handed,"等待网页返回上传进度，文件选择不代表上传完成。")
        watch()
    }
    func pauseMonitoring(){
        stop()
        if let step=transfer?.step,[.opening,.handed,.uploading].contains(step){
            report(.uncertain,"监测已停止，网页上传可能仍在进行，请核对后再操作。")
        }
    }
    func windowWillClose(_ notification:Notification){pauseMonitoring();onClose?()}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
        location=web.url?.host ?? ""
        if web.url?.host==target.manager.host && web.url?.path==target.manager.path {message="作品管理 · 请核对标题、时间和审核状态";return}
        if target.accepts(web.url) {
            if transfer==nil {Task {message=await run("inspect")}}
        }else{message="请登录并回到官方投稿页"}
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){
        if transfer?.step == .opening {report(.select,"页面加载失败，请检查网络并返回投稿页。")}
        else {message="无法加载，请核对网页状态。"}
    }
    func webView(_ webView:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,for navigationAction:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView? {
        if navigationAction.request.url?.scheme=="https" {webView.load(navigationAction.request)}
        return nil
    }
    func webView(_ webView:WKWebView,runOpenPanelWith parameters:WKOpenPanelParameters,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping ([URL]?)->Void) {
        guard frame.isMainFrame,target.accepts(web.url),target.accepts(frame.request.url),let job,allowed?(job.id)==true else{completionHandler(nil);return}
        if let (id,until)=grant,id==job.id,until>Date(),job.files.count==1 || parameters.allowsMultipleSelection {
            guard target != .bili || parameters.allowsMultipleSelection else{grant=nil;completionHandler(nil);report(.select,"文件选择框与 B 站视频区不符，请手动拖入视频。");return}
            accepted();completionHandler(job.files);return
        }
        grant=nil
        let picker=NSOpenPanel();picker.directoryURL=job.folder;picker.allowsMultipleSelection=parameters.allowsMultipleSelection
        let token=generation
        picker.beginSheetModal(for:panel){[weak self] answer in
            guard let self,answer == .OK,token==self.generation,self.allowed?(job.id)==true,self.target.accepts(self.web.url) else{completionHandler(nil);return}
            if picker.urls.map({$0.standardizedFileURL})==job.files.map({$0.standardizedFileURL}) {self.accepted()}
            else {self.stop();self.message="已手选其他文件，请手动核对文案及发布结果。"}
            completionHandler(picker.urls)
        }
    }
    func dragVideo(_ item:PostJob)->NSItemProvider {
        guard target == .bili,job?.id==item.id,allowed?(item.id)==true,
              target.accepts(web.url),item.files.count==1,(try? item.checkFiles()) != nil,
              let provider=NSItemProvider(contentsOf:item.files[0]) else{
            message="请先打开 B 站视频投稿页并检查文件。"
            return NSItemProvider()
        }
        stop()
        handed=false
        report(.uncertain,"请拖到网页中央上传区，等待 B 站返回进度。")
        watch()
        return provider
    }
    func upload(retry:Bool=false) async {
        guard !awaitingReceipt,let job,target.accepts(web.url),allowed?(job.id)==true,grant==nil else{message="请核对投稿页、任务状态和账号";return}
        if handed && !retry {message="文件已交给网页，未重复上传。";return}
        do {try job.checkFiles()}catch{report(.failed,error.localizedDescription);return}
        let authorized=retry ? nil:submissionTicket
        stop()
        submissionTicket=authorized
        let token=generation
        let state=await run("progress")
        guard token==generation,allowed?(job.id)==true else{return}
        guard state=="unknown" || (state=="failed" && retry) else{
            if state=="failed" {report(.failed,"网页提示上传失败，请先清除失败项。")}
            else {report(.uncertain,"网页已有素材、提交提示或尚未就绪，请手动核对。未重复上传。");watch()}
            return
        }
        if state=="failed" {report(.failed,"请先在网页移除失败项，再重试上传。");return}
        handed=false
        grant=(job.id,Date().addingTimeInterval(3))
        let result=await run("upload")
        guard token==generation,!handed else{return}
        if result != "已请求选择素材" {grant=nil;report(.select,result);return}
        try? await Task.sleep(for:.seconds(3))
        guard token==generation,!handed else{return}
        grant=nil
        report(.select,"网页未接收文件。请点击网页内的上传按钮，从已定位的素材目录选取文件。")
    }
    func run(_ action:String)async->String {
        guard target.accepts(web.url),action=="inspect" || job != nil else{return "请先进入官方发布页"}
        var paths=[target.url.path]
        if target == .bili {paths.append("/platform/upload/video/")}
        if target == .douyin {paths.append("/creator-micro/content/publish");paths.append("/creator-micro/content/publish/")}
        if action=="checkSubmission" || action=="commitSubmission" {
            guard target == job?.target,submissionTicket != nil,handed,filled,awaitingReceipt==(action=="commitSubmission") else{return "本次未授权"}
        }
        let file=job?.files.first
        let expected:[[String:Any]]=(job?.files ?? []).map{url in
            ["name":url.lastPathComponent,"size":(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? -1]
        }
        let args:[String:Any]=["expected":expected,"ticket":submissionTicket ?? "","filename":file?.lastPathComponent ?? "","bytes":(try? file?.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? -1,"action":action,"allowed":paths,"originURL":"https://"+target.url.host!,"image":target == .album,"count":job?.files.count ?? 0,"combine":target == .douyin,"title":job?.copy.title ?? "","caption":job?.caption ?? ""]
        do{return try await web.callAsyncJavaScript(draftScript,arguments:args,in:nil,contentWorld:.defaultClient) as? String ?? "请手动核对"}
        catch{return "页面暂不可用，请手动填写"}
    }
}
struct WebSurface:NSViewRepresentable {
    let web:WKWebView
    func makeNSView(context:Context)->WKWebView {web}
    func updateNSView(_ nsView:WKWebView,context:Context){}
}
func copyPost(_ text:String){NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string)}
struct PostWindow:View {
    @ObservedObject var browser:PostBrowser
    @State private var confirmUpload=false
    var body:some View {
        VStack(alignment:.leading){
            HStack {
                Text(browser.target.rawValue).bold()
                Text(browser.location).foregroundStyle(.secondary)
                Spacer()
                Button("回到投稿页"){browser.pauseMonitoring();browser.web.load(URLRequest(url:browser.target.url))}
                Button("外部浏览器 · 系统线路"){NSWorkspace.shared.open(browser.target.url)}
            }
            if let task=browser.job {
                HStack{
                    Button(browser.transfer?.step == .failed ? "重试上传…" : "上传素材…"){confirmUpload=true}
                        .disabled(browser.transfer?.step.retryable == false && browser.transfer?.step != .uncertain)
                        .alert("确认上传这份素材？",isPresented:$confirmUpload){
                            Button("取消",role:.cancel){}
                            Button("确认没有重复稿件，上传"){Task{await browser.upload(retry:true)}}
                        }message:{Text("请先核对作品管理页、草稿和当前上传进度，确认尚未提交且没有正在上传的同一素材。此操作不会提交发布。")}
                    Button("填写文案"){Task{browser.message=await browser.run("fill")}}
                    Button("复制标题"){copyPost(task.copy.title)}
                    Button("复制正文"){copyPost(task.caption)}
                    Button("定位素材和封面"){NSWorkspace.shared.open(task.folder)}
                    Button("停止辅助"){browser.pauseMonitoring();browser.message="已停止后续辅助，网页上传可能仍在进行"}
                }
                if browser.target == .bili,let video=task.files.first,
                   browser.transfer == nil || browser.transfer?.step == .uncertain || browser.transfer?.step.retryable == true {
                    HStack {
                        Label("拖入下方上传区 · "+video.lastPathComponent,systemImage:"film")
                            .padding(8).foregroundStyle(iris).background(iris.opacity(0.1),in:RoundedRectangle(cornerRadius:8))
                            .onDrag {browser.dragVideo(task)}
                        Button("在访达中选中视频"){NSWorkspace.shared.activateFileViewerSelecting([video])}
                        Text("请先确认本次视频尚未上传。").font(.caption)
                    }
                }
                if let info=browser.transfer {
                    HStack {
                        Text(info.label).bold()
                        if let value=info.percent {ProgressView(value:Double(value),total:100)}
                    }
                }
                Text(browser.submissionTicket != nil ? "本次将自动点击一次「\(browser.target.publishLabel)」。停止辅助可撤销尚未执行的操作。":"请核对账号、可见范围、话题与 AI 标识。已发起投稿时请勿重复点击。").font(.callout)
            }
            Text(browser.message).foregroundStyle(iris)
            WebSurface(web:browser.web).frame(minWidth:800,minHeight:450)
        }.padding()
    }
}

enum LoginIndicator:String {
    case checking="检测中",yes="已登录",no="需登录",unknown="待核实"
    var tint:Color {
        switch self {case .checking:return iris;case .yes:return .green;case .no:return .orange;case .unknown:return .secondary}
    }
    static let script = #"""
    if(location.hostname!==expected || location.protocol!=='https:')return 'unknown';
    const visible=e=>e.getClientRects().length>0 && getComputedStyle(e).visibility!=='hidden' && getComputedStyle(e).opacity!=='0';
    const any=q=>[...document.querySelectorAll(q)].some(visible);
    const text=re=>[...document.querySelectorAll('button,a,[role=button],span,div,h1,h2,h3,p')].some(e=>e.childElementCount<2 && visible(e) && re.test(e.textContent.trim()));
    if(any('input[type=password],input[autocomplete=one-time-code]') ||
       text(/^(?:立即登录|登录|去登录|登录后发布|请先登录|扫码登录|验证码登录|手机号登录|密码登录|登录已过期|登录失效|账号登录|请重新登录|请使用.{0,12}扫码登录)$/))return 'no';
    if(/\/(?:login|passport)(?:\/|$)/i.test(location.pathname))return 'no';
    if(text(/^(退出登录|退出当前账号|切换账号|安全退出)$/))return 'yes';
    const profile=any('header [class*=avatar],nav [class*=avatar],[class*=user-avatar],[class*=userAvatar],[class*=user-info] img,[class*=userInfo] img,[class*=account] [class*=avatar],[class*=avatar] img,img[class*=avatar],[class*=nickname],[class*=user-name]');
    const workspace=text(/^(?:稿件管理|作品管理|内容管理|笔记管理|创作首页|投稿管理|数据中心|发布笔记|上传视频|视频投稿|创作中心|发布作品|创作服务平台)$/);
    const editor=any('input[placeholder*=标题],textarea[placeholder*=描述],[contenteditable=true]')||!!document.querySelector('input[type=file]');
    return profile && (workspace || editor) ? 'yes':'unknown';
    """#
    @MainActor static func inspect(_ web:WKWebView,for target:Destination)async->Self {
        guard !web.isLoading,let url=web.url,url.scheme=="https",url.port==nil || url.port==443 else{return .unknown}
        let host=url.host ?? ""
        if target == .bili && host=="passport.bilibili.com" && url.path.contains("login") {return .no}
        guard host==target.url.host else{return .unknown}
        let value=try? await web.callAsyncJavaScript(script,arguments:["expected":host],in:nil,contentWorld:.defaultClient)
        guard url==web.url,!web.isLoading else{return .unknown}
        switch value as? String {case "yes":return .yes;case "no":return .no;default:return .unknown}
    }
}
