import SwiftUI
import WebKit

extension Destination {
    var manager:URL {
        switch self {
        case .bili:return URL(string:"https://member.bilibili.com/platform/upload-manager/article")!
        case .douyin:return URL(string:"https://creator.douyin.com/creator-micro/content/manage")!
        case .album,.red:return URL(string:"https://creator.xiaohongshu.com/new/note-manager")!
        }
    }
}
enum PostOutcome:String,Codable {
    case pending="待核对",missing="当前页未见",login="需登录",ambiguous="待核实",offline="暂时无法核实"
    case submitted="已提交",checking="审核中",live="已发布",rejected="未通过",failed="发布失败",processing="处理中",scheduled="定时发布中",privateOnly="仅自己可见"
    var matched:Bool {
        switch self {case .pending,.missing,.login,.ambiguous,.offline:return false;default:return true}
    }
    var color:Color {
        switch self {case .live:return .green;case .failed,.rejected:return .red;case .submitted,.checking,.processing,.scheduled:return iris;default:return .orange}
    }
}
struct PostObservation:Codable,Equatable {
    let outcome:PostOutcome
    let at:Date
    let detail:String
}
enum TransferStep:String,Codable {
    case submitting="已发起投稿 · 待核对", needsInput="投稿需核对", opening="正在打开投稿页", select="等待选择文件", handed="文件已交给网页", uploading="上传中", failed="上传失败", uncertain="上传结果待核对", uploaded="上传完成", ready="文案已填 · 待确认提交", receipt="网页提示提交成功", rejected="网页提示提交失败"
    var retryable:Bool { self == .failed || self == .select }
}
struct PostTransfer:Codable,Equatable {
    let step:TransferStep
    let percent:Int?
    let detail:String
    var at=Date()
    var label:String {step.rawValue+(percent.map{" · "+String($0)+"%"} ?? "")}
}
extension PostJob {
    var canCheck:Bool {stage == .review || stage == .sent || stage == .failed}
    var visibleStatus:String {
        if stage == .review,let transfer,observation?.outcome.matched != true,lastMatch == nil {return transfer.label}
        if canCheck,let check=observation {
            if !check.outcome.matched,stage == .sent {return "手动登记提交 · "+check.outcome.rawValue}
            if !check.outcome.matched,let lastMatch {return "上次"+lastMatch.outcome.rawValue+" · "+check.outcome.rawValue}
            return check.outcome.rawValue
        }
        return stage == .review ? "待核对 · 尚无平台回执":stage.rawValue
    }
    var confirmedByPage:Bool {observation?.outcome.matched==true || lastMatch != nil || transfer?.step == .receipt}
}

// Read visible manager rows only. No inputs, page writes, clicks or private API calls.
let postStatusScript = #"""
if(location.origin!==originURL || location.pathname.replace(/\/$/,'')!==route)return '暂时无法核实';
const clean=x=>(x||'').trim().replace(/\s+/g,' ');
const shown=e=>e.getClientRects().length && getComputedStyle(e).visibility!=='hidden' && getComputedStyle(e).opacity!=='0';
const fields=[...document.querySelectorAll('a,span,div,h1,h2,h3,h4,p,button,[role=button],td,strong,[title]')].filter(e=>e.childElementCount<3 && shown(e));
if(fields.some(e=>/^(请先登录|扫码登录|立即登录|验证码登录|密码登录|登录已过期|登录|请重新登录)$/.test(clean(e.innerText))))return '需登录';
// Douyin displays a single title + description button. A title prefix alone
// is unsafe (e.g. episode 1 versus episode 10). Require the original body too.
const douyin=location.hostname==='creator.douyin.com';
const bili=location.hostname==='member.bilibili.com';
function combined(e){
 if(!douyin || typeof body!=='string' || !clean(body) || !e.matches('button,[role=button]'))return false;
 const label=clean(e.innerText),prefix=clean(title)+' '+clean(body);
 return label===prefix || label.startsWith(prefix+' #') || label.startsWith(prefix+' 本作品含 AI 生成内容。');
}
const matches=fields.filter(e=>clean(e.innerText)===clean(title)||clean(e.title)===clean(title)||combined(e));
if(!matches.length){
 // A title followed only by the AI notice can indicate a dropped rich-text body.
 // Never call this a successful match or let the missing entry suggest a new upload.
 if(douyin && typeof body==='string' && clean(body) && fields.some(e=>
    e.matches('button,[role=button]') && clean(e.innerText)===clean(title)+' 本作品含 AI 生成内容。'))return '待核实';
 const managed=/(全部稿件|全部笔记|全部作品|已发布|审核中|进行中)\s*[(（]?\s*\d+|暂无(笔记|稿件|作品)|20\d\d[年./-]\d{1,2}[月./-]\d{1,2}/.test(document.body.innerText);
 return managed?'当前页未见':'待核对';
}
const candidates=new Map();
const stamp=/(20\d\d)[年.\/-](\d{1,2})[月.\/-](\d{1,2})日?\s+(\d{1,2}):(\d{2})(?::(\d{2}))?/g;
for(const el of matches) {
 let row=el;
 for(let i=0;i<7 && row && row!==document.body;i++,row=row.parentElement){
   const text=row.innerText||'';
   if(text.length>1700)break;
   const dates=[...text.matchAll(stamp)];
   if(dates.length>1)break;
   if(dates.length!==1)continue;
   if(/全部稿件|全部笔记|作品管理|笔记管理/.test(text))break;
   const [,y,m,d,h,min,s]=dates[0];
   const when=new Date(+y,+m-1,+d,+h,+min,+(s||0)).getTime();
   if(!Number.isFinite(when)||when<earliest-60000||when>earliest+86400000)break;
   if(kind!=='other'){
     const video=!!row.querySelector('video,[class*="video-icon"],[class*="videoIcon"]') || /(^|\n)\s*(视频|视频笔记|\d{1,2}:\d\d)\s*($|\n)/.test(text);
     const album=!!row.querySelector('[class*="image-icon"],[class*="imageIcon"]') || /(^|\n)\s*(图文|图文笔记|图片|\d+张图片)\s*($|\n)/.test(text);
     if(video===album)continue;
     if(video!==(kind==='video'))break;
   }
   const states=[...row.querySelectorAll('span,div,p,em,strong,td,small,a,button')].filter(shown).map(e=>clean(e.innerText)).filter(x=>x!==clean(title));
   const rules=[['仅自己可见',/^(仅自己可见|私密|仅自己可看)$/],['未通过',/^(审核未通过|审核不通过|未通过|已退回|已驳回|不通过)$/],['发布失败',/^(投稿失败|发布失败|上传失败)$/],['审核中',/^(审核中|待审核|修改审核中|审核中，请耐心等待)$/],['定时发布中',/^(定时发布中|待定时发布)$/],['处理中',/^(转码中|处理中|发布中)$/],['已发布',/^(已发布|已公开|发布成功)$/],['已提交',/^(已提交|投稿成功)$/]];
   const state=rules.find(([,re])=>states.some(x=>re.test(x)));
   if(state){candidates.set(row,state[0]);break}
   // Some published rows have no textual moderation badge. Only confirm
   // submission, never infer public visibility from a date or a view count.
   const metrics=['播放','点赞','评论'].every(m=>states.includes(m));
   const link=bili && [...row.querySelectorAll('a[href]')].some(a=>
     shown(a) && clean(a.innerText)===clean(title) && /^https:\/\/www\.bilibili\.com\/video\/BV[A-Za-z0-9]{10}\/?(?:[?#]|$)/.test(a.href));
   const note=location.hostname==='creator.xiaohongshu.com' && row.matches('.note-card') &&
       row.querySelector('.note-card__row--time') && row.querySelector('.note-card__row--stats');
   if(note || (douyin && combined(el) && metrics) || (link && states.includes('编辑'))){
     candidates.set(row,'已提交');break;
   }
 }
}
return candidates.size===1 ? [...candidates.values()][0]:'待核实';
"""#

@MainActor enum PostReader {
    static func read(_ job:PostJob,web:WKWebView)async ->PostOutcome {
        let url=job.target.manager
        guard let page=web.url,page.scheme=="https" else{return .offline}
        if page.host=="passport.bilibili.com" || (page.host==url.host && page.path.contains("login")) {return .login}
        guard page.host==url.host else{return .offline}
        let args:[String:Any]=["originURL":"https://"+url.host!,"route":url.path,"title":job.copy.title,"body":job.copy.body,"earliest":(job.submissionAttempt ?? job.due).timeIntervalSince1970*1000,"kind":job.target == .red ? "video":job.target == .album ? "album":"other"]
        do {guard let result=try await web.callAsyncJavaScript(postStatusScript,arguments:args,in:nil,contentWorld:.defaultClient) as? String,
              let state=PostOutcome(rawValue:result),web.url==page else{return .offline}
        return state
        }catch{
            if CommandLine.arguments.contains("--check-posts"){print("WebKit",(error as NSError).code)}
            return .offline
        }
    }
    static func probe(_ jobs:[PostJob])async->[UUID:PostObservation] {
        var results=[UUID:PostObservation]()
        let groups=Dictionary(grouping:jobs.filter(\.canCheck),by:{$0.target.manager})
        let views=groups.mapValues{items in
            let web=PublishingProfile.makeView()
            web.configuration.preferences.inactiveSchedulingPolicy = .none
            web.load(URLRequest(url:items[0].target.manager,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:35))
            return web
        }
        defer{views.values.forEach{$0.stopLoading()}}
        var statuses=[UUID:PostOutcome]()
        var finished=Set<URL>()
        for step in 0..<32 {
            if finished.count==groups.count {break}
            do{try await Task.sleep(for:.seconds(1))}catch{return results}
            for (url,items) in groups where !finished.contains(url) {
                guard let web=views[url],!web.isLoading || step>=8 else{continue}
                for job in items {statuses[job.id]=await read(job,web:web)}
                if step>=14 && !web.isLoading && items.allSatisfy({statuses[$0.id]?.matched==true || statuses[$0.id] == .login || statuses[$0.id] == .missing}){finished.insert(url)}
            }
        }
        for (url,items) in groups {
            if CommandLine.arguments.contains("--check-posts"),let web=views[url] {
                let meta=try? await web.evaluateJavaScript(#"""
                (()=>{const t=document.body.innerText;return [document.readyState,/全部笔记|全部稿件|作品管理|笔记管理|稿件管理/.test(t),/20\d\d[年./-]\d{1,2}[月./-]\d{1,2}/.test(t),/暂无笔记|暂无作品|暂无稿件/.test(t)].join(',')})()
                """#)
                print(url.host!, "ready,manager,dates,empty",meta as? String ?? "-")
            }
            for job in items {
                var outcome=statuses[job.id] ?? .offline
                if outcome.matched && items.filter({$0.target==job.target && $0.copy.title.clean==job.copy.title.clean}).count>1 {outcome = .ambiguous}
                let detail:String
                switch outcome {
                case .login:detail="请在智驾内登录后刷新"
                case .missing:detail="当前管理页未见此标题，请核对账号、作品标题和分页"
                case .ambiguous:detail=job.target == .douyin ? "请核对原作品的标题、正文、话题与时间。若只剩 AI 声明，请编辑原作品，勿重复投稿。":"无法唯一确认标题、投稿时间、类型或状态，请手动核对"
                case .pending,.offline:detail="未读取到明确的作品状态，请打开平台管理页核对"
                default:detail="平台管理页匹配到作品和状态"
                }
                results[job.id]=PostObservation(outcome:outcome,at:Date(),detail:detail)
            }
        }
        return results
    }
}
