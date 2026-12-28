import SwiftUI
import WebKit

// Only a confirmed, single-use distribution can submit. Keep user edits intact.
let draftScript = #"""
if (location.origin !== originURL || !allowed.some(x=>location.pathname===x || (x.endsWith('/') && location.pathname.startsWith(x)))) return '请先进入官方发布页';
const shown=e=>e && e.getClientRects().length>0 && getComputedStyle(e).visibility!=='hidden' && getComputedStyle(e).opacity!=='0';
const visible=e=>shown(e) && !e.disabled && !e.readOnly;
const blockedByVerification=()=>[...document.querySelectorAll('.geetest_panel,[class*=captcha-container],iframe[src*="/captcha/"],[id*=captcha_container]')].some(shown);
if(action!=='progress' && blockedByVerification())return '平台需要人工验证，已暂停。';
if ([...document.querySelectorAll('input[type=password],input[autocomplete=one-time-code]')].some(visible)) return '请先登录';
// Bilibili mounts a temporary MP4 chooser before its visible upload widget.
const bili=originURL==='https://member.bilibili.com';
const red=originURL==='https://creator.xiaohongshu.com';
const douyin=originURL==='https://creator.douyin.com';
const dyVideo=douyin && location.pathname==='/creator-micro/content/post/video';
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
   if(line(/^[^一-龥]{0,24}请先上传封面[！!。]?$/))return 'coverError';
   if(line(/^(?:请|至少|必须|还需|未)(?:选择|添加|填写|设置|上传|输入|补充)?.{0,8}(?:分区|标签|封面|声明|验证|分类|稿件类型).{0,20}$/))return 'formError';
 }
 if(line(/^(?:投稿失败|提交失败|发布失败)(?:[，：,:！!].*)?$/))return 'rejected';
 if(line(/^(?:视频|图片|文件|素材)?(?:上传失败|上传出错|上传中断|文件格式不支持|文件过大)(?:[，：,:！! ].*)?$/))return 'failed';
 const match=text.match(/(?:正在上传|上传中|上传进度|已上传|上传速度)[^\n%]{0,24}?(\d{1,3}(?:\.\d+)?)\s*%/);
 if(match&&+match[1]<100)return 'progress:'+Math.floor(+match[1]);
 // Video sites render percent and transfer rate in separate sibling nodes.
 if((bili||douyin) && line(/^(已上传[：:].*\/.*[KMGT]B|当前速度[：:].*\/s|上传过程中请不要删除\/移动文件)/i)){
   const rates=labels.filter(t=>/^\d{1,3}(\.\d+)?%$/.test(t));
   if(rates.length===1 && parseFloat(rates[0])<100)return 'progress:'+Math.floor(parseFloat(rates[0]));
   if(!line(/^(?:视频|全部)?上传(?:完成|成功)$/))return 'progress';
 }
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
   // Red removes the progress indicator and may split the filename across spans.
   // A disabled submit button is fine here for filling, never for committing.
   if(red && !image && !wrongType && count===1 && pending?.file && !pending.edited && !pending.clicked &&
      !line(/^(?:取消上传|正在转码|视频转码中|上传中|正在上传|转码失败)/)){
     const inside=[...document.querySelectorAll('span,p,div,button,h2,h3,h4,h5,[role=button]')].filter(e=>
       shown(e)&&!e.closest('header,nav,aside,[contenteditable],textarea,[role=textbox],[role=dialog]'));
     const has=name=>inside.some(e=>e.innerText.trim()===name);
     const names=inside.filter(e=>e.innerText.trim()===filename);
     if(filename && names.filter(e=>!names.some(c=>c!==e && e.contains(c))).length===1 &&
        has('重新上传') && has('笔记预览') && has('发布') && !has('取消上传') &&
        inside.some(e=>/^默认截取第一帧作为封面/.test(e.innerText.trim())) &&
        [...document.querySelectorAll('input[placeholder*="标题"]')].filter(visible).length===1 &&
        [...document.querySelectorAll('[contenteditable=true],textarea')].some(visible))return 'uploaded';
   }
   // Other layouts require an editable preview and a ready publish button.
   if((red||douyin) && !wrongType && (!authorized || pending?.file) &&
      [...document.querySelectorAll('button,[role=button]')].some(e=>visible(e)&&e.innerText.trim()==='发布'&&!e.closest('header,nav,aside,[aria-disabled=true]')) &&
      [...document.querySelectorAll('[contenteditable=true],textarea')].some(visible)){
     const previews=[...document.querySelectorAll('[class*="preview"] img,[class*="image-item"] img,[class*="img-item"] img')].filter(e=>visible(e)&&e.complete&&e.naturalWidth>0);
     if(image && previews.length===count && !previews.some(e=>e.closest('[class*="loading"],[class*="error"]')))return 'uploaded';
     // This editor removes the bar before 100% and can lack a mounted video.
     if(dyVideo && pending?.file && line(/^重新上传$/) && line(/^预览视频$/) &&
        line(/^(快速检测|作品未见异常|重新检测)$/) && !line(/^(取消上传|正在转码|上传中)/))return 'uploaded';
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
      // A programmatic radio click can synchronously produce a trusted input.
      if(ev.target===flow.selecting && ev.target.type==='radio')return;
      if(ev.target===flow.inserting && ev.inputType==='insertText')return;
      if(ev.isTrusted && ev.target.matches('input:not([type=file]),textarea,[contenteditable=true]'))flow.edited=true;
    });
  }
  picker.click();
  return '已请求选择素材';
}
const fields=[...document.querySelectorAll('input:not([type]),input[type=text],textarea,[contenteditable=true]')].filter(visible);
const hint=e=>[e.placeholder,e.getAttribute('data-placeholder'),e.getAttribute('aria-label'),e.className].join(' ');
const find=re=>{
 const matches=fields.filter(x=>!x.closest('header,nav,aside,[role=dialog]') && re.test(hint(x)));
 return matches.length===1?matches[0]:null;
};
const titleField=find(/标题|title-input|稿件名/i);
const editors=fields.filter(e=>e.isContentEditable && !e.closest('header,nav,aside,[role=dialog]'));
const bodies=fields.filter(x=>x!==titleField && /简介|描述|正文|分享你的|作品介绍|稿件介绍|description|zone-container|tiptap|ql-editor|ProseMirror|editor-kit/i.test(hint(x)));
const bodyField=bodies.length===1?bodies[0]:(!bodies.length && dyVideo && titleField && editors.length===1?editors[0]:null);
if(action==='inspect')return titleField||bodyField||document.querySelector('input[type=file]')?'发布控件可见，请核对账号':'登录状态待核对';
const val=e=>(e?.isContentEditable?e.innerText:e?.value||'').replace(/\u200b/g,'').trim();
const flow=pending;
const merged=captionOnly&&!titleField&&!fields.some(x=>/标题|title-input/i.test(hint(x)));
// Douyin serializes a rich editor block separately from its visible DOM.
// Keep all text and topics in one block. Never let the AI notice become the only saved line.
const singleBlock=dyVideo && bodyField?.isContentEditable;
const norm=t=>t.replace(/\s+/g,' ').trim();
const expectedBody=singleBlock?norm(merged?title+' '+caption:caption):merged?title+'\n'+caption:caption;
function captionStored(){
 if(!singleBlock || !/[\r\n]/.test(caption))return true;
 // Check a second, platform-rendered surface. Never count the text we just inserted.
 const counters=[...document.querySelectorAll('span,div,p')].filter(e=>shown(e) &&
   !e.closest('[contenteditable],textarea,header,nav,aside') && /^\d+\s*\/\s*1000$/.test(e.innerText.trim()));
 const sizes=new Set([expectedBody.length,Array.from(expectedBody).length]);
 if(counters.length)return counters.every(e=>sizes.has(parseInt(e.innerText,10)));
 const preview=norm(merged?expectedBody:title+' '+expectedBody);
 return [...document.querySelectorAll('div,p,span')].some(e=>shown(e) && !e.contains(bodyField) &&
    !e.closest('[contenteditable],textarea,header,nav,aside') && norm(e.innerText)===preview);
}
const correctFiles=()=>flow && flow.count===count && flow.image===image && flow.file && !flow.edited && !flow.clicked;

const unique=list=>list.length===1?list[0]:null;
const exact=(name,root=document)=>{
 const all=[...root.querySelectorAll('span,div,p,label,li,button,strong,h1,h2,h3,h4,h5,h6,[role=heading],[role=option],[role=radio]')].filter(e=>shown(e) && e.innerText.trim()===name && !e.closest('nav,aside,header,[contenteditable],textarea'));
 return unique(all.filter(e=>!all.some(x=>x!==e && e.contains(x))));
};
// Some Douyin sheets have only an h5 and two buttons, no dialog role.
// Only the sheet opened by this ticket may be confirmed. Never use a page-wide OK.
const modalSelector='[role=dialog],dialog[open],[aria-modal=true]';
const modalButton=(root,text)=>unique([...root.querySelectorAll('button,[role=button]')].filter(e=>
  shown(e) && e.innerText.trim()===text && !e.closest('a,[disabled],[aria-disabled=true],button[type=submit]')));
function sheet(title,radio){
 const heading=exact(title);
 if(!heading)return null;
 const modal=heading.closest(modalSelector);
 for(let root=modal||heading.parentElement,i=0;root && root!==document.body && i<10;i++,root=root.parentElement){
   if(root.matches('.geetest_panel,form,main') || root.querySelector('textarea,iframe,[contenteditable],input:not([type=radio]):not([type=hidden])') ||
      [...root.querySelectorAll('button,[role=button]')].some(e=>shown(e)&&e.innerText.trim()===label))return null;
   if(modalButton(root,'确定') && (modal || modalButton(root,'取消')) &&
      (!radio || exact('内容由AI生成',root) && (modal || exact('请选择声明类型（单选）',root))))return root;
   if(modal)break;
 }
 return null;
}
function coverFrame(area,heading){
 const pos=heading.getBoundingClientRect();
 const candidates=[...area.querySelectorAll('img,div,span')].filter(e=>{
   if(!shown(e)||e.closest('a,button,[role=button][aria-disabled=true],[aria-selected=true],[class*=selected]') ||
      /AI生成|上传|图标/.test(e.alt||'') || (e.innerText||'').trim())return false;
   const r=e.getBoundingClientRect();
   if(r.top<pos.bottom-2 || r.top>pos.bottom+70 || r.width<72 || r.width>180 || r.height<50 || r.height>140)return false;
   if(e.tagName==='IMG')return e.complete && e.naturalWidth>=72 && e.naturalHeight>=50;
   return bili && /^url\(/.test(getComputedStyle(e).backgroundImage);
 });
 const cells=candidates.filter(e=>!candidates.some(c=>c!==e&&e.contains(c)));
 if(cells.length<2 || cells.length>12)return null;
 const first=cells[0],rect=first.getBoundingClientRect();
 if(!cells.every((e,i)=>{
   const r=e.getBoundingClientRect();
   return (e.parentElement===first.parentElement || e.parentElement.parentElement===first.parentElement.parentElement) &&
     Math.abs(r.top-rect.top)<3 && Math.abs(r.width-rect.width)<3 && Math.abs(r.height-rect.height)<3 &&
     (!i || r.left>=cells[i-1].getBoundingClientRect().right-1);
 }))return null;
 return first;
}
// Actions here are restricted to the original upload ticket. Each distinct field
// action runs once. The final check and commit are read-only until the publish click.
function platformFields(){
 if(red && !image && typeof ai!=='undefined' && ai) {
   const reason='请在小红书内容类型声明中选择「笔记含AI合成内容」。';
   const field=exact('添加内容类型声明'),option=exact('笔记含AI合成内容');
   if(!field && option && !option.closest('[role=listbox],[role=option],[class*=dropdown],[role=menu]'))return '';
   if(action!=='prepareForm' || !field)return reason;
   flow.steps??=new Set();
   const key=option?'noteAI':'noteMenu';
   const control=option || field;
   if(flow.steps.has(key) || control.closest('a,button[type=submit],[aria-disabled=true]'))return reason;
   flow.steps.add(key);control.scrollIntoView({block:'center'});control.click();return 'preparing';
 }
 if(!bili && !douyin)return '';
 if(dyVideo && exact('是否确认应用此封面？'))return '请在原网页确认横竖封面。';
 const preparing=action==='prepareForm';
 const steps=flow.steps??=new Set();
 function once(key,element,reason){
   if(!preparing || !element || steps.has(key) || element.closest('a,[disabled],[aria-disabled=true],button[type=submit]'))return reason;
   steps.add(key);element.scrollIntoView({block:'center'});
   if(element instanceof SVGElement)element.dispatchEvent(new MouseEvent('click',{bubbles:true,cancelable:true}));
   else if(key==='aiOption' && element.type==='radio'){
     flow.selecting=element;
     try{element.click()}finally{flow.selecting=null}
   }else element.click();
   return 'preparing';
 }
 if(typeof ai!=='undefined' && ai){
   if(bili){
     const input=unique([...document.querySelectorAll('input[placeholder*="创作声明"]')].filter(shown));
     const reason='请在 B 站创作声明中选择「含AI生成内容」。';
     if(!input)return reason;
     if(input.value.trim()!=='含AI生成内容'){
       if(input.value.trim())return reason;
       const option=exact('含AI生成内容');
       return option?once('aiOption',option,reason):once('aiOpen',input,reason);
     }
   }else{
     const reason='请在抖音自主声明中选择「内容由AI生成」并确定。';
     const heading=exact('对作品内容添加声明');
     if(heading && steps.has('aiOpen')){
       const dialog=sheet('对作品内容添加声明',true);
       if(!dialog)return reason;
       flow.dialog=dialog;
       const option=exact('内容由AI生成',dialog);
       const row=option.closest('label,[role=radio]') || option.parentElement;
       const radio=row.matches('[role=radio]')?row:unique([...row.querySelectorAll('input[type=radio]')]);
       const checked=radio?radio.checked===true || radio.getAttribute('aria-checked')==='true':exact('作者声明：内容由AI生成',dialog);
       if(!checked)return once('aiOption',radio || option,reason);
       return once('aiConfirm',modalButton(dialog,'确定'),reason);
     }
     if(heading || flow.dialog && shown(flow.dialog))return reason;
     if(exact('请选择自主声明') || !exact('内容由AI生成') && (!exact('作者声明：内容由AI生成') || steps.has('aiOpen')))return once('aiOpen',exact('请选择自主声明'),reason);
   }
 }
 if(bili && typeof animationCategory!=='undefined' && animationCategory){
   const tag=unique(fields.filter(e=>/创建标签/.test(e.placeholder)));
   const section=exact('分区')||unique([...document.querySelectorAll('h2,h3,h4')].filter(e=>shown(e)&&e.innerText.trim()==='分区'));
   let box=section?.parentElement;
   while(box && box!==document.body && box.innerText.trim().replace(/[*\s]/g,'')==='分区')box=box.parentElement;
   const reason='请将 B 站分区改为「动画」，避免继承上次投稿分区。';
   if(!box || box===document.body)return reason;
   // Only touch a category selector when animation was explicitly requested.
   const controls=[...box.querySelectorAll('[role=combobox],[class*=select-trigger],[class*=select-input],[class*=select__input],.bcc-select-input,.select-wrap,[class*=select-controller]')].filter(shown);
   const selector=unique(controls.filter(e=>!controls.some(c=>c!==e && e.contains(c))));
   if(!/(^|\s)动画($|\s)/.test((selector?.value||selector?.innerText||box.innerText).trim()) || steps.has('categoryOpen')&&!steps.has('categorySet')){
     const option=unique([...document.querySelectorAll('[role=option],li,[class*=select-item]')].filter(e=>shown(e) && e.innerText.trim()==='动画'));
     return steps.has('categoryOpen')?once('categorySet',option,reason):once('categoryOpen',selector,reason);
   }
   const tags=typeof topics==='string'?topics.match(/#[^\s#]+/g)||[]:[];
   const tagBox=tag?.closest('[class*=tag-container],[class*=tag-input-wrap],[class*=tag-list]') || tag?.parentElement?.parentElement;
   // Remove only known stale default tags, inside this post's tag editor.
   // A trusted edit invalidates the ticket, so this cannot discard a user's changes.
   if(tagBox && tagBox!==document.body && tags.length && !tag.value){
     for(const old of ['生活记录','记录','剪辑']){
       const name=exact(old,tagBox);
       if(!name || tags.includes('#'+old))continue;
       const reason='请核对 B 站沿用的旧标签「'+old+'」。';
       for(let row=name.parentElement;row && row!==tagBox;row=row.parentElement){
         if(row.innerText.trim()!==old || row.contains(tag))break;
         const close=unique([...row.querySelectorAll('img,svg,[class*=close],[class*=remove]')].filter(e=>{
           const r=e.getBoundingClientRect();
           return shown(e) && !e.contains(name) && r.width>=6 && r.width<=18 && r.height>=6 && r.height<=18 &&
             r.left>=name.getBoundingClientRect().right-1 && !e.closest('a,button[type=submit]');
         }));
         if(close)return once('remove:'+old,close,reason);
       }
       return reason;
     }
   }
   const missing=tags.filter(t=>!tagBox || !exact(t.slice(1),tagBox));
   if(preparing && missing.length && tag && !tag.value && /^#[\u4e00-\u9fffA-Za-z0-9]{1,20}$/.test(missing[0]) && !steps.has(missing[0])){
     steps.add(missing[0]);
     if(fill(tag,missing[0].slice(1))){
       tag.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',code:'Enter',keyCode:13,which:13,bubbles:true,cancelable:true}));
       return 'preparing';
     }
   }
   if(missing.length)return '请核对 B 站标签，补充 '+missing.join(' ')+'，移除不相关的历史标签。';
 }
 const missing=bili?exact('添加封面'):[...document.querySelectorAll('span,div,button')].some(e=>shown(e) && e.innerText.trim()==='选择封面');
 const needCover=!!missing || (douyin && !!exact('横/竖双封面缺失') && !exact('封面检测通过'));
 if(exact('封面设置中，请稍后...') || dyVideo && exact('封面检测中'))return '正在等待平台确认封面。';
 if(needCover && (bili || dyVideo)){
   const reason='请在原投稿页选择'+(bili?'视频封面。':'横竖封面。');
   if(typeof suggestedCover==='undefined'||!suggestedCover)return reason;
   const labels=bili?['以下为系统推荐封面，使用AI生成可获取更优质封面','以下为系统推荐封面','系统推荐封面']:['智能推荐封面','推荐封面'];
   const heading=labels.map(x=>exact(x)).find(Boolean);
   for(let area=heading?.parentElement,i=0;area && i<6 && area!==document.body;i++,area=area.parentElement){
     if(area.innerText.length>200 || area.querySelector('video,input[type=text],[contenteditable=true]'))break;
     const frame=coverFrame(area,heading);
     if(frame)return once('cover',frame,reason);
     const frames=[...area.querySelectorAll('img')].filter(e=>shown(e)&&e.complete&&e.naturalWidth>=120&&e.naturalHeight>=68&&
        !e.closest('a,button,[aria-selected=true],[class*=selected]') && !/AI生成|上传|图标/.test(e.alt) &&
        !/^(?:AI生成|上传封面|上传图片)$/.test(e.parentElement.innerText.trim()));
     if(frames.length>=2 && frames.length<=20 && frames.every(e=>e.parentElement===frames[0].parentElement || e.parentElement.parentElement===frames[0].parentElement.parentElement))return once('cover',frames[0],reason);
   }
   return reason;
 }
 return '';
}
function checkSubmission(){
 if(!correctFiles())return '素材、页面或投稿状态已改变，已停止自动投稿。';
 const dialogs=[...document.querySelectorAll('[role=dialog],dialog[open],.geetest_panel,[aria-modal=true]')].filter(shown);
 if(action==='prepareForm' && dyVideo && flow.steps?.has('cover') && !flow.steps.has('coverConfirm')){
   const panel=sheet('是否确认应用此封面？',false);
   if(panel && (!dialogs.length || dialogs.length===1 && dialogs[0]===panel)){
     flow.steps.add('coverConfirm');modalButton(panel,'确定').click();return 'preparing';
   }
 }
 if(action==='prepareForm' && douyin && flow.steps?.has('aiOpen') && dialogs.length===1 && exact('对作品内容添加声明',dialogs[0]) && !dialogs[0].matches('.geetest_panel'))flow.dialog=dialogs[0];
 if(dialogs.length && !(action==='prepareForm' && flow.dialog && dialogs.length===1 && dialogs[0]===flow.dialog))return '请处理网页弹窗或验证。';
 if(!title.trim() || (!merged && val(titleField)!==title.trim()))return '请核对标题，当前标题与发布包不一致。';
 if(!norm(caption)||norm(val(bodyField))!==norm(expectedBody))return '请核对简介，网页正文与发布包不一致。';
 if(!captionStored())return '抖音字数或预览未确认完整正文。请在原作品核对文案、话题与 AI 声明，切勿重复投稿。';
 const problem=platformFields();
 if(problem)return problem;
 if([...document.querySelectorAll('[aria-invalid=true],:invalid,.form-error,.error-tip,.bcc-form-item.is-error')].some(shown))return '有必填项未通过检查，请核对封面、分区、标签和声明。';
 const isPublish=e=>e.innerText?.trim()===label;
 if(douyin && !dyVideo && !location.pathname.startsWith('/creator-micro/content/publish'))return '等待抖音作品编辑页。';
 if(document.querySelector('[aria-busy=true]') || [...document.querySelectorAll('progress,[role=progressbar]')].some(e=>shown(e)&&/上传|upload/i.test([e.className,e.getAttribute('aria-label'),e.parentElement?.className].join(' '))&&Number(e.getAttribute('aria-valuenow')??e.value??0)<Number(e.getAttribute('aria-valuemax')??e.max??100)))return '等待上传结束。';
 const options=[...document.querySelectorAll(bili?'button,[role=button],a,div,span':'button,[role=button],.publish-btn,[class*="publishBtn"],[class*="publish-button"]')].filter(e=>shown(e)&&isPublish(e)&&!e.closest('[contenteditable],textarea,[role=textbox],nav,header,aside,[role=navigation]'));
 const buttons=options.filter(e=>!options.some(child=>child!==e&&e.contains(child)));
 if(buttons.length!==1)return '未找到唯一的「'+label+'」，请核对页面。';
 const btn=buttons[0].closest('button,[role=button],a,.submit-add,[class*=submit-btn]')||buttons[0];
 if(!isPublish(btn)||btn.closest('[disabled],[aria-disabled=true],[aria-busy=true],.disabled,[class*="-disabled"],[class*="--loading"]')||getComputedStyle(btn).pointerEvents==='none')return label+'尚不可用，请检查必填项。';
 if(action==='commitSubmission'){
   flow.clicked=true;
   btn.click();
   return 'clicked';
 }
 return 'ready';
}
if(action==='prepareForm'||action==='checkSubmission'||action==='commitSubmission')return checkSubmission();
if(action!=='fill')return '未知操作';
function fill(e,v){
 if(!e)return false;
 const old=val(e);
 if(old===v.trim())return true;
 if(old && !(e===titleField && flow?.file && !flow.edited && !flow.clicked && [filename,filename.replace(/\.[^.]+$/,'')].includes(old)))return false;
 if(e.maxLength>0 && v.length>e.maxLength)return false;
 e.focus();
 if(e===bodyField && singleBlock && document.activeElement===e && !old){
   // WebKit's native insert updates the editor model as well as the HTML.
   const selection=getSelection(),range=document.createRange();
   range.selectNodeContents(e);selection.removeAllRanges();selection.addRange(range);
   if(flow)flow.inserting=e;
   try{document.execCommand('insertText',false,v)}catch{}finally{if(flow)flow.inserting=null}
   if(val(e)){
     e.blur();
     return norm(val(e))===v;
   }
 }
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
        // Keep upload progress and editor callbacks alive behind other platform windows.
        web.configuration.preferences.inactiveSchedulingPolicy = .none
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
        // Upload, editor, declaration and generated covers finish independently.
        // Require two consecutive clean reads. An issued click consumes the ticket.
        var stable=false
        for _ in 0..<90 {
            do{try await Task.sleep(for:.seconds(1))}catch{return}
            guard token==generation,submissionTicket != nil,allowed?(item.id)==true else{return}
            let result=await run("prepareForm")
            guard token==generation,!Task.isCancelled else{return}
            if result != "ready" {stable=false}
            if result=="preparing" {message="正在核对平台声明与封面…";continue}
            if result=="请先登录" || result.contains("人工验证") || result.contains("投稿状态已改变") {
                report(.needsInput,result);return
            }
            if result=="ready" {
                if !stable {stable=true;message="等待表单稳定，再核对素材和发布设置…";continue}
                guard allowed?(item.id)==true,submissionTicket != nil,reserve?(item)==true else{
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
        report(.needsInput,message+" 本次自动投稿已停止，请在原网页继续。")
    }
    func watch(){
        monitoring?.cancel()
        let token=generation
        monitoring=Task { [weak self] in
            guard let self,let job else{return}
            var idle=0,fillWait=0
            for _ in 0..<1800 {
                do{try await Task.sleep(for:.seconds(1))}catch{return}
                guard token==generation,allowed?(job.id)==true else{return}
                if let page=web.url,page.scheme=="https",page.host=="creator.xiaohongshu.com",
                   page.port==nil || page.port==443,page.path=="/publish/success",
                   target == .red || target == .album,handed {
                    let receipt=try? await web.callAsyncJavaScript(#"""
                    return location.origin==='https://creator.xiaohongshu.com' && location.pathname==='/publish/success' &&
                        document.body.innerText.split(/\n/).some(line=>/^发布成功[！!。]?$/.test(line.trim()));
                    """#,arguments:[:],in:nil,contentWorld:.defaultClient)
                    guard token==generation,!Task.isCancelled,allowed?(job.id)==true else{return}
                    if receipt as? Bool == true {
                        report(.receipt,"小红书提示发布成功，正在核对笔记管理页。")
                        onClose?();return
                    }
                }
                if let page=web.url,page.scheme=="https",page.host==target.manager.host,
                   page.port==nil || page.port==443,page.path==target.manager.path {
                    // Douyin shows its short-lived receipt on the manager route.
                    // A redirect alone must not be treated as a successful post.
                    if awaitingReceipt,target == .douyin {
                        let receipt=try? await web.callAsyncJavaScript(#"""
                        return location.origin==='https://creator.douyin.com' && location.pathname==='/creator-micro/content/manage' &&
                           [...document.querySelectorAll('[role=status],[role=alert],[class*=message],[class*=toast]')].some(e=>
                              e.getClientRects().length>0 && getComputedStyle(e).visibility==='visible' && /^发布成功[！!。]?$/.test(e.innerText.trim()));
                        """#,arguments:[:],in:nil,contentWorld:.defaultClient)
                        guard token==generation,!Task.isCancelled,allowed?(job.id)==true else{return}
                        if receipt as? Bool == true {report(.receipt,"抖音提示发布成功，正在核对作品管理页。")}
                    }
                    onClose?();return
                }
                let state=await run("progress")
                guard token==generation,!Task.isCancelled,allowed?(job.id)==true else{return}
                if state=="请先登录" && !awaitingReceipt {
                    report(.needsInput,"请先登录，自动发布已停止。请在作品管理中核对是否已提交。");return
                }
                if state=="receipt" {
                    report(.receipt,"网页提示提交成功，正在核对作品管理页。")
                    onClose?();return
                }
                if state=="coverError" && awaitingReceipt {
                    report(.needsInput,"平台要求先上传封面。请在原投稿页补选封面并确认，视频无需重传。")
                    return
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
                // Keep the exact reason visible while watching for a manual receipt.
                if transfer?.step == .needsInput {continue}
                if state.hasPrefix("progress"){
                    idle=0
                    let percent=Int(state.dropFirst("progress:".count))
                    report(.uploading,percent==100 ? "传输达到 100%，等待平台确认。":"等待平台确认上传完成。",percent)
                }else if state=="uploaded" {
                    if transfer?.step != .uploaded {idle=0}
                    if filled {continue}
                    if transfer?.step == .needsInput {continue}
                    report(.uploaded,submissionTicket==nil ? "请核对网页中的素材和文案，再手动提交。":"已上传，正在核对投稿信息。")
                    if handed && !filled {
                        let result=await run("fill")
                        guard token==generation,!Task.isCancelled else{return}
                        if result.hasPrefix("已填写") {
                            filled=true;report(.ready,submissionTicket==nil ? "请核对账号、素材、标题和正文，在网页确认发布。":"正在核对本次发布信息。")
                            await submitOnce(job,token:token)
                        } else if result.hasPrefix("已填") {
                            if submissionTicket == nil {filled=true;report(.uploaded,result)}
                            else {
                                // A title may mount several seconds before the rich-text editor.
                                // fill() only writes empty fields, never an edited value.
                                fillWait+=1
                                if fillWait>=30 {report(.needsInput,result+"。已保留原投稿页，请核对。");return}
                            }
                        } else if submissionTicket != nil {
                            fillWait+=1
                            if fillWait>=30 || result.hasPrefix("未能核对") || result.contains("已编辑") || result.contains("人工验证") {
                                report(.needsInput,"已上传，"+result+"。请核对原页面的标题和简介。");return
                            }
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
            submissionTicket=nil
            if let step=transfer?.step,[.handed,.uploading,.uploaded,.uncertain].contains(step) {
                report(.uncertain,"监测超时，已停止自动发布，请检查原页面。不会重复上传。")
            }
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
        if web.url?.host=="creator.xiaohongshu.com",web.url?.path=="/publish/success",handed {
            if transfer?.step != .receipt {message="正在核对小红书发布回执，请勿重复提交。"}
            return
        }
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
        let paths=target.editorPaths
        if action=="prepareForm" || action=="checkSubmission" || action=="commitSubmission" {
            guard target == job?.target,submissionTicket != nil,handed,filled,awaitingReceipt==(action=="commitSubmission") else{return "本次未授权"}
        }
        let file=job?.files.first
        let expected:[[String:Any]]=(job?.files ?? []).map{url in
            ["name":url.lastPathComponent,"size":(try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? -1]
        }
        let args:[String:Any]=[
            "expected":expected,"ai":job?.ai ?? false,"topics":job?.copy.topics ?? "",
            "animationCategory":job?.animationCategory == true,"suggestedCover":job?.suggestedCover == true,
            "ticket":submissionTicket ?? "","filename":file?.lastPathComponent ?? "",
            "bytes":(try? file?.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? -1,
            "action":action,"allowed":paths,"originURL":"https://"+target.url.host!,
            "image":target == .album,"count":job?.files.count ?? 0,"combine":target == .douyin,
            "title":job?.copy.title ?? "","caption":job?.caption ?? ""
        ]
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
       text(/^(?:立即登录|登录|短信登录|去登录|登录后发布|请先登录|扫码登录|验证码登录|手机号登录|密码登录|登录已过期|登录失效|账号登录|请重新登录|请使用.{0,12}扫码登录)$/))return 'no';
    if(/\/(?:login|passport)(?:\/|$)/i.test(location.pathname))return 'no';
    if(text(/^(退出登录|退出当前账号|切换账号|安全退出)$/))return 'yes';
    const profile=any('header [class*=avatar],nav [class*=avatar],[class*=user-avatar],[class*=userAvatar],[class*=user-info] img,[class*=userInfo] img,[class*=account] [class*=avatar],[class*=avatar] img,img[class*=avatar],[class*=nickname],[class*=user-name]');
    const workspace=text(/^(?:稿件管理|作品管理|内容管理|笔记管理|创作首页|投稿管理|数据中心|发布笔记|上传视频|视频投稿|创作中心|发布作品|创作服务平台)$/);
    const editor=any('input[placeholder*=标题],textarea[placeholder*=描述],[contenteditable=true]')||!!document.querySelector('input[type=file]');
    const douyinUpload=expected==='creator.douyin.com' && location.pathname==='/creator-micro/content/upload' &&
        text(/^内容管理$/) && text(/^发布视频$/) && text(/^上传视频$/) &&
        !!document.querySelector('input[type=file][accept*="video"],input[type=file][accept*="mp4"]');
    return douyinUpload || (profile && (workspace || editor)) ? 'yes':'unknown';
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
