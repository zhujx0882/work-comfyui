import {conversation,conversations,remember,reply,sensitive} from './conversations.js'
import {writerStage} from './writer.js'
import {workflowMenu} from './workspace.js'
import {displayName,fullPicker,pageInfo} from './picker.js'
import {connection} from './connection.js'
import {titles,presets,prepare,draft,referenceStory,storySpec,storyShots,bestRoute,routeMatch,defaultsFor,secret,shotList,validateCreative} from './director.js'
import {field,originalFor,confirmFinishedVideo,noPending,scan,fail,checkFree,changesFor,inspectRoute,preflight,writePlan,imageStage,videoStage} from './engine.js'
import {locked,archive,findCards,pending,persistReceipt,returnToPreview,forceRelease,resumeWatch,retryLimit,usedRetries} from './recovery.js'
import {handoffKey,dispatch} from './bridge.js'
import {defaultModel,supportsImages,ask} from './plan.js'
import {addFiles} from './attachments.js'
import {checkOriginal} from './chain.js'
import {pngDigest} from './media.js'
import {allItems,saveItem,removeItem,download,projectData} from './library.js'
import {defaultMode} from './character.js'
import {longEditor,shotPrompt} from './long.js'
import {sample,compose} from './film.js'

const $=id=>document.getElementById(id)
function el(tag,parent,text='',cls=''){
  const element=document.createElement(tag)
  element.textContent=text;element.className=cls
  parent.append(element)
  return element
}
function say(text,error=false){
  $('message').textContent=text
  $('message').className=error?'error':''
}
let busy=false,receiptDirty=false,focusReceipt=false,priorReceipt
function act(fn){
  return async e=>{
    if(busy)return
    busy=true
    for(const id of ['composer','planActions','plan','shortcuts','workflows','alert','projects','shots','filePreview','longBody','longBack'])$(id).inert=true
    try{await fn(e)}
    catch(error){say(error.name==='AbortError'?'已停止，未继续后面的操作。':error.message,true)}
    finally{
      busy=false
      if(receiptDirty){
        receiptDirty=false
        displayPending().catch(e=>say(e.message,true))
      }
      for(const id of ['composer','planActions','plan','shortcuts','workflows','alert','projects','shots','filePreview','longBody','longBack'])$(id).inert=false
      if(focusReceipt){focusReceipt=false;goToReceipt()}
    }
  }
}
function button(parent,text,fn,cls=''){
  const btn=el('button',parent,text,cls)
  btn.onclick=act(fn)
  return btn
}
function askUser(title,details,accept,cancel='取消'){
  const box=$('review')
  $('dialogTitle').textContent=title
  $('details').textContent=details
  $('approve').textContent=accept
  box.querySelector('[value=cancel]').textContent=cancel
  $('details').scrollTop=0
  box.returnValue=''
  return new Promise(done=>{box.onclose=()=>done(box.returnValue==='ok');box.showModal()})
}
function openTab(id){
  return chrome.tabs.get(id).then(async t=>{
    await chrome.windows.update(t.windowId,{focused:true});await chrome.tabs.update(id,{active:true})
  })
}
const main=document.querySelector('main')
const fmt=time=>new Date(time).toLocaleString()
let live=[],kind='',selected='',reference=null,frames=[],shots=[],stages=[],last={},paused=false,stop=false
let sequence=null,sequenceStarted=false
let writePrompts,chat,writing=Promise.resolve()
let activeProject='',editorController,clips=[],voice,referenceTarget
const urls=new Map()
const imageTasks=new WeakMap()
function urlOf(file){
  if(!urls.has(file))urls.set(file,URL.createObjectURL(file))
  return urls.get(file)
}
const formIds=['scene','motion','negative','continuity','style','ratio','quality','seconds','count','variants']
const form=()=>Object.fromEntries(formIds.map(k=>[k,$(k).value.trim()]))
function fill(values){
  for(const k of formIds)if(values[k]!==undefined)$(k).value=values[k]
}
function page(name){
  for(const id of ['home','projects','board','long'])$(id).hidden=id!==name
  $('filePreview').hidden=name!=='home'||!reference&&!frames.length
  $('composer').hidden=name!=='home'||!$('plan').hidden
  $('planActions').hidden=name!=='home'||$('plan').hidden
  main.scrollTop=0
}
function edit(){
  $('plan').hidden=true;$('guide').hidden=false;$('shortcuts').hidden=false
  page('home');$('idea').focus()
}
function reset(){
  chat=null
  if(kind)last=form()
  sequence=null
  $('queue').hidden=true;shots=[];drawShots()
  selected=kind='';$('idea').value='';activeProject=''
  clearFile();edit();highlight()
  say('可选择新任务，或输入「沿用上一张图」。')
}
for(const b of document.querySelectorAll('.back'))b.onclick=()=>page('home')
$('reset').onclick=reset
$('edit').onclick=()=>{last=form();selected=sequence?'':kind;sequence=null;edit();highlight()}
for(const k of Object.keys(presets))$('style').add(new Option(k,k))
const tools=[
  ['image','文生图','M3 4h18v16H3z M3 16l6-6 6 6 3-3 3 3 M16 8h.1'],
  ['video','图生视频','M3 5h12v14H3z M15 10l6-4v12l-6-4'],
  ['both','一键成片','M12 2l2.5 7.5L22 12l-7.5 2.5L12 22l-2.5-7.5L2 12l7.5-2.5z'],
  ['imitate','视频模仿','M6 3H3v6 M18 3h3v6 M3 15v6h5 M21 15v6h-5 M10 8l6 4-6 4z'],
  ['story','影视分镜','M3 4h18v16H3z M3 10h18 M10 10v10'],
  ['projects','我的作品','M3 6h7l2 2h9v12H3z M4 12h16']
]
function highlight(){
  for(const b of $('shortcuts').children){
    b.classList.toggle('active',b.dataset.kind===selected)
    b.setAttribute('aria-pressed',String(b.dataset.kind===selected))
  }
}
for(const [id,name,path] of tools){
  const b=button($('shortcuts'),name,async()=>{
    if(id==='projects')return library()
    selected=selected===id?'':id
    highlight()
    if(selected==='imitate'&&!frames.length){$('file').click();return}
    if(selected)await createPlan()
  },'tile')
  b.dataset.kind=id
  const ns='http://www.w3.org/2000/svg'
  const icon=document.createElementNS(ns,'svg'),p=document.createElementNS(ns,'path')
  icon.setAttribute('viewBox','0 0 24 24');icon.setAttribute('aria-hidden','true')
  p.setAttribute('d',path);p.setAttribute('stroke','currentColor');p.setAttribute('fill','none')
  p.setAttribute('stroke-width','1.8');p.setAttribute('stroke-linejoin','round');p.setAttribute('stroke-linecap','round')
  icon.append(p);b.prepend(icon)
}
for(const b of document.querySelectorAll('.example'))b.onclick=()=>{selected='';highlight();$('idea').value=b.textContent;$('idea').focus()}
function clearFile(){
  reference=null;referenceTarget=null;frames=[]
  $('filePreview').hidden=true;$('source').replaceChildren();$('frames').replaceChildren()
}
function setImage(file,label,destination,task){
  clearFile()
  if(task)imageTasks.set(file,task)
  referenceTarget=destination
  reference=file
  const img=el('img',$('source'))
  img.src=urlOf(file);img.alt='参考图'
  el('span',$('source'),label)
  $('filePreview').hidden=false
}
$('removeFile').onclick=clearFile
async function picturePNG(file){
  const img=await createImageBitmap(file)
  const canvas=document.createElement('canvas')
  try{
    canvas.width=img.width;canvas.height=img.height
    canvas.getContext('2d').drawImage(img,0,0)
  }finally{img.close()}
  const png=await new Promise(ok=>canvas.toBlob(ok,'image/png'))
  if(!png)fail('转换图片失败。')
  return png
}
async function chooseFile(file){
  if(!file)return
  clearFile()
  if(file.type.startsWith('video/')){
    say('正在本机取样…')
    const sampleSet=await sample(file)
    frames=sampleSet.frames
    $('source').textContent=sampleSet.summary
    selected='imitate'
  }else if(file.type==='image/png'){
    if(file.size>18*1024*1024)fail('请选择不超过 18 MiB 的 PNG。')
    const decoded=await createImageBitmap(file);decoded.close()
    setImage(file,'本机 PNG · 仅用于确认后的传图')
    if(!selected)selected='video'
  }else{
    const [item]=await addFiles([],[file])
    if(item.text)$('idea').value=item.text.slice(0,5000)
    else{
      setImage(await picturePNG(file),'已在本机转换为 PNG')
      if(!selected)selected='video'
    }
  }
  $('filePreview').hidden=!frames.length&&!reference
  highlight()
  say('素材已在本机就绪。')
}
$('file').onchange=act(async e=>{const f=e.target.files[0];e.target.value='';await chooseFile(f)})
document.addEventListener('dragover',e=>e.preventDefault())
document.addEventListener('drop',e=>{e.preventDefault();if(!$('composer').hidden)act(()=>chooseFile(e.dataTransfer.files[0]))()})
$('idea').onpaste=e=>{const f=e.clipboardData.files[0];if(f){e.preventDefault();act(()=>chooseFile(f))()}}
async function refresh(){
  $('connect').textContent='正在检查已打开的编辑器…'
  const result=await scan()
  live=result.live
  const unique=new Set(live.map(handoffKey)).size
  $('connect').textContent=live.length?'已连接 '+unique+' 个工作流'+(live.length>unique?' · '+live.length+' 个标签页':''):'打开 RunningHub 编辑器后点刷新'
  $('pages').replaceChildren()
  for(const t of [...live,...result.unread]){
    const article=el('article',$('pages'))
    el('p',article,t.label+(t.message?' · '+t.message:''))
    button(article,'查看页面',()=>openTab(t.tabId??t.id),'link')
  }
  if(!live.length)button($('pages'),'打开 RunningHub 工作台',()=>chrome.tabs.create({url:'https://www.runninghub.cn/workspace'}))
  if(!$('plan').hidden)await routes(false)
}
$('scan').onclick=act(refresh)
async function aiDraft(text,images=[],task='plan'){
  const {key,model=defaultModel,modelList}=await connection(true)
  if(!key)fail('请在专业模式的连接设置中填写 DeepSeek 密钥，或使用本地规划。')
  if(secret(text))fail('请先移除输入中的密钥。')
  if(images.length&&!supportsImages(model,modelList))fail('当前模型未声明支持图片，请在专业模式更换模型。')
  if(!await askUser('使用 '+model+'？','将把本次需求'+(images.length?'和 '+images.length+' 张取样图':'')+'发送给 DeepSeek，可能消耗 API 额度。不会提交 RunningHub 任务。','发送并规划'))return null
  say('正在生成可编辑的草稿…')
  return validateCreative(await ask(key,model,JSON.stringify({task,text}),images,true))
}
function holdNote(){
  return priorReceipt?fmt(priorReceipt.time)+' 的'+titles[priorReceipt.kind]+'任务待核对。可先优化并预览，暂不写入或生成。':''
}
function goToReceipt(){
  const box=$('alert')
  if(box.hidden)return
  box.tabIndex=-1
  box.focus({preventScroll:true})
  box.scrollIntoView({block:'start'})
}
$('checkPrior').onclick=$('longCheckPrior').onclick=goToReceipt
// This decision is scoped to the displayed receipt and this click only.
// The caller still runs the normal writer, preview and submission checks.
async function resolvePrior(scope,shotId){
  const record=priorReceipt
  if(!record||record.task||record.eventCount||shotId&&record.id!==shotId){
    if(shotId)focusReceipt=true
    return !shotId
  }
  const current=await pending()
  if(current?.id!==record.id||current.task)fail('旧任务已更新，请重新核对。')
  const box=$('priorDialog')
  $('priorDetails').textContent='旧任务 · '+fmt(record.time)+'\n'+shotLabel(record)+titles[record.kind]+'\n本次将预览'+scope+'。'
  $('keepPrior').textContent=shotId?'保留并核对':'保留，仅预览'
  box.returnValue=''
  const choice=await new Promise(done=>{
    box.onclose=()=>done(box.returnValue)
    box.showModal()
  })
  if(choice==='keep'){
    if((await pending())?.id!==record.id)fail('旧任务已变化，请重新预览。')
    if(shotId)focusReceipt=true
    return !shotId
  }
  if(choice!=='force'){say('已取消，保留旧任务跟踪。');return false}
  await locked(async()=>{
    const {live:now}=await scan()
    await forceRelease(record,now)
  })
  await displayPending()
  await syncAfterRelease(record)
  await noPending()
  say('已强制解除本机旧跟踪，平台受理情况未知。尚未提交生成。')
  return true
}
async function previewOnly(written,details){
  const current=await pending()
  if(!current&&!written.held)return false
  await displayPending()
  const reason=holdNote()||'旧任务状态已更新。请刷新画布，再次预览后确认。'
  say('已完成提示词优化，未写入或提交生成。')
  const jump=await askUser('优化稿 · 仅预览',reason+'\n\n'+details,current?'核对旧任务':'返回编辑',current?'返回编辑':'关闭')
  if(jump&&current)focusReceipt=true
  say('已保留优化稿。'+reason)
  return true
}
const long=longEditor({act,el,button,page,say,askUser,aiDraft,holdNote,resolvePrior,previewOnly,home:()=>page('home'),displayReceipt:displayPending})
// A tab event may request a fresh plan, never a write, upload or submission.
// Resolve the visible plan again after coalescing events. Do not replace
// targets under an approval dialog or an already running batch.
function watchedRoutes(){
  if(priorReceipt)return []
  if(!$('long').hidden)return long.watchRoutes()
  if($('home').hidden||$('plan').hidden||sequenceStarted)return []
  return stages.map(s=>({dest:routeTarget(s),item:s.choices[s.index],choices:s.choices}))
}
let routeTimer
function scheduleScan(relevant,delay){
  if(!watchedRoutes().some(relevant))return
  clearTimeout(routeTimer)
  routeTimer=setTimeout(()=>{
    if(busy||document.querySelector('dialog[open],.fullPicker[open]')||!watchedRoutes().some(relevant))return
    act($('long').hidden?refresh:long.rescan)()
  },delay)
}
chrome.tabs.onRemoved?.addListener((id,info)=>{
  if(!info.isWindowClosing)scheduleScan(({dest,item,choices})=>dest?.tabId===id||
    (!item&&choices.some(c=>c.t.tabId===id&&c.key===dest?.key)),350)
})
chrome.tabs.onUpdated?.addListener((id,changes,tab)=>{
  if(!tab.url||!/^https:\/\//.test(tab.url)||!(changes.status==='complete'||changes.title))return
  const key=handoffKey(tab)
  if(key)scheduleScan(({dest,item})=>dest?.key===key&&(!item||item.why.length),1200)
})
async function openLong(text,values){
  chat=null
  long.setup(text,values,reference,imageTasks.get(reference),referenceTarget)
  await long.saveDraft()
}
$('newLong').onclick=act(()=>{
  const text=$('idea').value.trim()
  return openLong(text,draft(text,'video'))
})
$('asLong').onclick=act(()=>{
  const data=form()
  return openLong([kind==='both'?data.scene:'',data.motion,data.continuity].filter(Boolean).join('。'),data)
})
async function createPlan(){
  const idea=$('idea').value.trim()
  if(sensitive(idea))fail('请先移除密钥或令牌。')
  const spec=storySpec(idea)
  const mode=selected||(!frames.length&&spec.explicit&&!/模仿|复刻|拆解视频|视频.*提取分镜/.test(spec.request)?'story':'')
  const d=draft(spec.copy?spec.request:idea,mode,last,reference?'image':frames.length?'video':'')
  if(spec.copy&&!spec.explicit&&d.kind!=='imitate')d.scene=spec.copy
  const minutes=Number(spec.request.match(/(\d+)\s*分钟/)?.[1]||0)
  const total=minutes?minutes*60+(spec.total||0):spec.total||Number(spec.count)*Number(spec.per)
  const cast=spec.output==='both'&&defaultMode(idea)==='character'
  const shortBoard=!cast&&spec.count&&spec.count<=24&&spec.explicit&&total<=120&&!reference
  if(total>0&&spec.output==='both'&&referenceStory(idea,reference)&&!frames.length&&d.kind!=='imitate')
    return openLong(idea,{...d,seconds:total})
  if(total>10&&!shortBoard&&!frames.length&&d.kind!=='imitate'&&(reference||spec.output==='both'||['video','both'].includes(d.kind)))
    return openLong(idea,{...d,seconds:total})
  chat=null
  activeProject=''
  if(idea||reference||frames.length){
    chat=conversation(idea,$('brain').value,{selected,ref:reference,refTask:imageTasks.get(reference),attachment:!!frames.length})
    await remember(chat)
  }
  try{await planRequest(idea,d,spec)}
  catch(e){
    if(chat)await checkpoint({error:reply(e.message),state:'规划中断'})
    throw e
  }
}
async function planRequest(idea,d,spec){
  if(!d.kind)fail('请选择文生图、图生视频或一键成片，或说明想要图片还是视频。')
  if(d.kind==='imitate'&&!frames.length)fail('请先添加要分析的本机视频。')
  if(d.kind==='story'||d.kind==='imitate'||d.seconds>10){
    kind=d.kind==='imitate'?'imitate':'story'
    if(d.seconds>120)fail('请分段规划，每个项目最多 120 秒。')
    if(reference)fail('分镜会逐镜重新出图。请先移除参考图，或选择图生视频。')
    return board(d,spec)
  }
  if(d.count>6)fail('单批最多 6 项，请拆分任务。')
  kind=d.kind
  if(/沿用|上一张|刚才那张|上次的图/.test(idea)&&!reference&&kind==='video'){
    const image=(await allItems()).find(item=>item.type==='image')
    if(!image)fail('作品库尚无可核实的原图，请添加参考图片。')
    setImage(image.file,'复用 '+fmt(image.time)+' 的原图',image.destination,image.task)
  }
  if(reference&&kind==='image'&&$('brain').value!=='ai')fail('本地文生图不会读取参考图。请移除图片或选择图生视频。')
  if(reference&&kind==='both')fail('已有参考图。请选择「图生视频」跳过出图，或移除参考图。')
  // Empty task shortcuts open the existing canvas settings without a blank request.
  if($('brain').value==='ai'&&(idea||reference)){
    const images=reference?[(await addFiles([],[new File([reference],'ref.png',{type:'image/png'})]))[0].url]:[]
    const ai=await aiDraft(idea,images)
    if(!ai)return
    for(const k of ['scene','motion','negative'])if(ai[k])d[k]=ai[k]
  }
  shots=[]
  await present(d)
}
$('go').onclick=act(createPlan)
$('idea').onkeydown=e=>{if((e.ctrlKey||e.metaKey)&&e.key==='Enter')$('go').click()}
async function present(d,batch=null){
  $('plan').hidden=true
  await refresh()
  sequence=batch
  sequenceStarted=false
  const summary=$('sequence')
  summary.hidden=!batch
  summary.replaceChildren()
  if(batch){
    const video=kind==='both'
    const seconds=batch.reduce((n,s)=>n+s.seconds,0)
    el('h3',summary,batch.length+' 镜 · '+(video?'逐镜出图 → 视频 · 共 '+seconds+' 秒':'逐镜出图'))
    const list=el('details',summary)
    el('summary',list,'核对分镜脚本')
    batch.forEach((shot,i)=>el('p',list,(i+1)+' · '+shot.scene+(video?' / '+shot.motion+' · '+shot.seconds+' 秒':'')))
    el('p',summary,'最多 '+batch.length*(video?2:1)+' 次生成。'+(video?'每镜使用自己的原图，输出独立短片。可在分镜页剪辑。':'每镜生成一张，原图存入本机作品库。'))
  }
  for(const id of ['countLabel','variantsLabel','modeBlock'])$(id).hidden=!!batch
  $('plan').hidden=false;$('guide').hidden=true;$('shortcuts').hidden=true
  $('asLong').hidden=!!batch||kind==='image'
  $('styleLabel').hidden=kind==='video'
  $('imagePrompt').hidden=!!batch||kind==='video'
  $('qualityLabel').hidden=kind==='image'
  $('videoPrompt').hidden=$('duration').hidden=!!batch||kind==='image'
  $('strategy').options[1].disabled=kind!=='both'
  $('strategy').options[0].textContent=kind==='both'?'出图后让我选，再做视频':'确认后生成'
  $('strategy').value=batch&&kind==='both'?'auto':'review'
  $('queue').hidden=true
  fill({scene:'',motion:'',quality:'',ratio:'',style:'自然',seconds:'',count:1,negative:'',variants:'',continuity:'',...d})
  page('home')
  await checkpoint({state:'待预览',error:''})
  await routes(true)
  say('可修改计划。确认前不会写入画布或提交任务。')
}
function routeTarget(s){
  const choice=s?.choices[s.index]
  return choice?{key:choice.key,tabId:choice.t.tabId}:s?.destination
}
async function routes(initial){
  writePrompts=writerStage('writerStage',live,say)
  const receipt=await pending()
  const prior=stages
  const {preferred={}}=await chrome.storage.local.get('preferred')
  stages=prepare(live,kind,preferred,kind==='both'||!!reference)
  // Probe candidates without writing. A busy or incompatible page must
  // not outrank a compatible pair just because it was used last time.
  const params=form()
  const variants=sequence?sequence.map(shot=>({...params,...shot})):[params]
  for(const stage of stages){
    for(const item of stage.choices){
      if(item.why.length)continue
      try{
        // Check every shot against this canvas before choosing it.
        for(const values of variants){
          const input=kind==='both'&&item.kind==='video'?{...values,count:1}:values
          const {changes}=actions(item,input,0)
          const adjustments=changes.filter(c=>['seconds','resolution','aspect_ratio','width','height'].includes(c.name))
          item.rank+=0.1*adjustments.length/variants.length
        }
        await inspectRoute(item,kind==='both'||!!reference,receipt)
      }catch(error){item.why.push(error.message)}
    }
  }
  const suggested=bestRoute(stages)
  $('steps').replaceChildren()
  if(shots.length)button($('steps'),sequence?'编辑分镜':'返回分镜',()=>{
    $('plan').hidden=true;$('guide').hidden=false;$('shortcuts').hidden=false
    $('queue').hidden=true;sequence=null
    drawShots();page('board')
  },'link')
  for(const [i,s] of stages.entries()){
    const card=el('article',$('steps'))
    const head=el('h3',card)
    el('b',head,String(i+2));el('span',head,titles[s.kind])
    const previous=prior.find(step=>step.kind===s.kind)
    const previousChoice=previous?.choices[previous.index]
    s.destination=initial?(s.kind==='video'?referenceTarget:null):
      previousChoice?.why.length&&!previous.destination?null:routeTarget(previous)
    const candidate=suggested[i]||s.choices.find(o=>!o.why.length)
    const match=routeMatch(s.choices,s.destination)
    s.index=!s.destination&&candidate?s.choices.indexOf(candidate):match.index
    let warning
    if(s.destination&&s.index<0){
      warning=el('div',card)
      const duplicate=s.choices.some(o=>o.key===s.destination.key)
      el('p',warning,match.warning,'error')
      const url=s.destination.key.replace(/^handoff:/,'')
      if(!duplicate&&/^https:\/\/(?:[a-z0-9-]+\.)*runninghub\.(cn|ai)\/workflow\/[\w-]+$/i.test(url))
        button(warning,'打开原定工作流',()=>chrome.tabs.create({url}))
    }
    if(!s.choices.length){
      el('p',card,s.kind==='image'?'请打开带正向提示词和 SaveImage 的单图页，然后刷新。':'请打开带媒体加载器、H3 和 SaveVideo 的图生视频页，然后刷新。')
      if(kind==='both'&&!i)el('p',card,'已有图片时，改选「图生视频」即可跳过这一步。')
      const url=(preferred[s.kind]||'').replace(/^handoff:/,'')
      if(!s.destination&&/^https:\/\/(?:[a-z0-9-]+\.)*runninghub\.(cn|ai)\/workflow\/[\w-]+$/i.test(url))
        button(card,'打开上次成功的'+titles[s.kind]+'页',()=>chrome.tabs.create({url}))
      button(card,'打开工作台',()=>chrome.tabs.create({url:'https://www.runninghub.cn/workspace'}))
      continue
    }
    const select=el('select',card)
    select.setAttribute('aria-label',titles[s.kind]+'页面')
    s.choices.forEach((o,j)=>select.add(new Option((o.duplicate?'同一工作流 · ':'')+o.t.label,j)))
    if(s.index<0){
      const placeholder=new Option('请选择工作流','')
      placeholder.disabled=true
      select.add(placeholder,0)
    }
    select.value=s.index<0?'':String(s.index)
    const note=el('p',card)
    const view=button(card,'查看此页',()=>openTab(s.choices[s.index].t.tabId),'link')
    const describe=()=>{
      const o=s.choices[s.index]
      view.disabled=!o
      if(!o)return
      if(warning)warning.hidden=true
      if(s.kind==='video'&&reference)referenceTarget=routeTarget(s)
      note.textContent=o.why.join(' ')||(s.kind==='video'&&kind==='both'?'自动接收上一步原图，将替换当前参考图。':
        s.kind==='video'&&reference?'已准备本机参考图，跳过文生图。':o.hints[0]||'已找到可用页面。')
      if(!o.why.length&&o===suggested[i])note.textContent=o.kind==='image'?
        '推荐 · 正向提示词 #'+o.focus+' → 保存图片 #'+o.output+'。已通过单图检查。':
        '推荐 · H3 #'+o.focus+' → 保存视频 #'+o.output+'。'+note.textContent
      if(o.deferred)note.textContent='待核对任务所在画布，仅检查了节点和参数。'
      if(!o.why.length&&o.key===preferred[s.kind])note.textContent+=' 上次成功使用此工作流。'
      if(o.duplicate||s.choices.length>1)note.textContent+=' 请核对所选标签页。'
      note.className=o.why.length?'error':''
    }
    describe()
    if(match.notice)note.textContent=match.notice+'。'+note.textContent
    function applyDefaults(){
      const defaults=defaultsFor(s.choices[s.index])
      const values=form()
      for(const [k,v] of Object.entries(defaults))if(!sequence&&!values[k]&&v&&k!=='ratio')$(k).value=v
    }
    select.onchange=()=>{
      const unresolved=s.index<0
      s.index=select.value===''?-1:Number(select.value)
      s.destination=routeTarget(s)
      describe()
      if(unresolved&&s.index>=0)applyDefaults()
      budget()
    }
    fullPicker(select,{title:titles[s.kind]+'页面',describe:option=>{
      const choice=s.choices[Number(option.value)]
      const info=pageInfo(choice.t)
      const extra=choice.t.snap.capabilities.workflows&&displayName(choice.t.snap.name)
      const badges=[choice.t.active?'当前':'',choice.why.length?'待检查':'']
      return {...info,group:choice.key,detail:[info.detail,...badges,extra&&!info.name.includes(extra)?extra:''].filter(Boolean).join(' · ')}
    }})
    if(s.index>=0&&(initial||previous?.index===-1))applyDefaults()
  }
  if(reference&&kind==='video'){
    const img=el('img',$('steps'))
    img.src=urlOf(reference);img.alt='将使用这张图';img.style.cssText='width:100%;max-height:150px;object-fit:contain'
  }
  budget()
}
function budget(){
  const n=sequence?.length||Number($('count').value),strategy=$('strategy').value
  const valid=stages.length&&stages.every(s=>s.choices[s.index]&&!s.choices[s.index].why.length)
  const chosen=stages.map(s=>s.choices[s.index])
  const incompatible=valid&&kind==='both'&&(chosen[0].key===chosen[1].key||new URL(chosen[0].t.url).origin!==new URL(chosen[1].t.url).origin)
  const longDuration=!sequence&&kind!=='image'&&+$('seconds').value>10
  const held=holdNote()
  $('checkPrior').hidden=!held
  $('start').textContent=longDuration?'规划分段':held?'优化并预览':'预览并确认'
  $('start').disabled=!longDuration&&(!valid||!!incompatible||sequenceStarted)
  if(longDuration){$('budget').textContent='将按每段最多 10 秒规划，暂不提交生成。';return}
  if(sequenceStarted){$('budget').textContent='本组已经启动。请核对作品与回执，避免重复生成。';return}
  if(incompatible){$('budget').textContent='请在同一站点打开两个不同的工作流，再刷新。';return}
  if(valid&&held){$('budget').textContent=held;return}
  $('budget').textContent=!valid?'工作流尚未就绪，先解决上面的提示。':strategy==='manual'?'仅写入参数，不提交生成。':
    '本次最多 '+(kind==='both'&&strategy==='auto'?2*n:n)+' 次生成。'+(kind==='both'&&strategy==='review'?'选中成图后再单独确认视频。':'')+'积分以平台账单为准。'
}
$('seconds').oninput=$('count').oninput=$('strategy').onchange=budget

const stopCheck=()=>{if(stop)fail('已停止后续步骤，平台上已提交的任务仍需核对。')}
const status=text=>{$('stage').textContent=text;say(text)}
const options={check:stopCheck,status}
async function nextStep(){
  stopCheck()
  while(paused&&!stop)await new Promise(r=>setTimeout(r,300))
  stopCheck()
}
$('pause').onclick=()=>{paused=!paused;$('pause').textContent=paused?'继续':'暂停后续';say(paused?'当前任务结束后暂停。':'继续接力。')}
$('stop').onclick=()=>{stop=true;paused=false;say('正在停止后续任务，不会取消已发出的请求。')}
function prepared(item,base,i){
  const values={...base}
  const extra=base.variants.split('\n').map(x=>x.trim()).filter(Boolean)[i]
  const style=presets[base.style]
  if(item.kind==='image')values.scene=[values.scene,style,base.continuity,extra].filter(Boolean).join('，')
  else values.motion=[values.motion,base.continuity,kind==='video'?extra:''].filter(Boolean).join('，')
  if(+base.count>1)values.seed=crypto.getRandomValues(new Uint32Array(1))[0]
  return values
}
function actions(item,base,i){
  return {...item,changes:changesFor(item,prepared(item,base,i))}
}
function summarize(steps,n,manual){
  const label={text:'提示词',width:'宽度',height:'高度',resolution:'质量',prompt:'运镜',seconds:'秒数',aspect_ratio:'画幅',seed:'种子',noise_seed:'种子'}
  return steps.map(({kind,t,changes})=>titles[kind]+' · '+t.label+'\n'+(changes.map(c=>(label[c.name]||c.name)+'　'+String(c.old).slice(0,42)+' → '+(['text','prompt'].includes(c.name)?'见上方优化稿':c.value)).join('\n')||'沿用当前画布参数')).join('\n\n')+
   (n>1?'\n本批 '+n+' 项，每项使用独立随机种子。':'')+'\n网页可能自动保存。'+(manual?'仅写入，不提交。':'可能消耗 RunningHub 积分，不自动重试。')
}
const shotLabel=({shot})=>shot?.standard?'人物标准图 · ':shot?'镜头 '+shot.index+' / '+shot.total+' · ':''
function videoDestination(record){
  if(record.kind==='image'&&record.to&&record.to!==record.from)return {key:record.to}
}
async function resumeImage(file,record){
  // Retrieving a prior project's image must not replace the open long plan.
  if(!$('long').hidden){
    say('原图已保存到「我的作品」，当前长视频计划已保留。')
    return
  }
  chat=null
  setImage(file,'已恢复的原图',videoDestination(record))
  kind=selected='video'
  activeProject=record.project||''
  await present({motion:''})
}
async function rememberImage(file,record,values){
  const image={type:'image',destination:videoDestination(record),id:record.id,time:Date.now(),file,task:record.task,project:record.project,form:values}
  if(record.shot)image.shot=record.shot
  await saveItem(image)
  imageTasks.set(file,record.task)
  await archive(record,'已核实 PNG')
  return image
}
function imageCard(container,item){
  const card=el('div',container)
  const img=el('img',card)
  img.alt='已核实原图';img.src=urlOf(item.file)
  el('small',card,shotLabel(item)+fmt(item.time))
  button(card,'用这张做视频',async()=>{
    chat=null
    const current=form()
    last=item.form||current
    kind=selected='video'
    // The sequence form holds shot one in hidden inputs. Only a regular
    // review plan can have shared edits that override a saved image.
    const shared=container===$('results')&&!item.shot
    const currentTarget=shared?routeTarget(stages.find(s=>s.kind==='video')):null
    setImage(item.file,'已核实原图',currentTarget||item.destination,item.task)
    const edits=shared?current:{}
    activeProject=item.project||''
    await present({...last,motion:edits.motion||last.motion||'',quality:edits.quality||last.quality||'',seconds:edits.seconds||last.seconds||'',count:1,variants:''})
    $('queue').hidden=true
  })
  button(card,'下载 PNG',()=>download(item.file,'image-'+item.time+'.png'))
  if(container===$('gallery'))button(card,'移除',async()=>{
    if(await askUser('从本机作品库移除？','请先下载需要保留的原图。不会影响云端文件。','移除')){await removeItem(item.id);await library()}
  })
}
function checkpoint(extra={}){
  if(!chat)return
  const current=chat
  if(!$('home').hidden&&!$('plan').hidden||!$('board').hidden){
    Object.assign(current,{kind,form:form(),shots:structuredClone(shots),batch:!!sequence,
      ref:reference,refTask:imageTasks.get(reference),project:activeProject||current.id})
  }
  Object.assign(current,extra)
  const next=writing.then(()=>remember(current))
  writing=next.catch(()=>{})
  return next
}
for(const id of ['plan','shots'])$(id).addEventListener('change',()=>{
  checkpoint()?.catch(e=>say(e.message,true))
})
async function runPlan(){
  await checkpoint()
  try{await executePlan()}
  catch(e){
    await checkpoint({error:reply(e.message),state:'需核对'})
    throw e
  }
}
async function executePlan(){
  const base=form(),n=sequence?.length||+base.count,manual=$('strategy').value==='manual'
  if(!sequence&&kind!=='image'&&+base.seconds>10)
    return openLong([kind==='both'?base.scene:'',base.motion,base.continuity].filter(Boolean).join('。'),base)
  const automatic=kind==='both'&&$('strategy').value==='auto'
  if(sequence&&(sequenceStarted||!n||manual||kind==='both'&&!automatic))fail('请返回分镜，重新核对未完成的镜头。')
  if(!sequence&&(!Number.isInteger(n)||n<1||n>6||((automatic||manual)&&n!==1)))fail('自动接力和仅写入均限一项，其他模式支持 1 至 6 项。')
  if(base.variants.split('\n').filter(x=>x.trim()).length>n)fail('变体数量超过本批数量，请检查。')
  if(secret(JSON.stringify(base)))fail('请先移除密钥。')
  if(!sequence&&(kind!=='video'&&!base.scene||kind!=='image'&&!base.motion))fail('请填写画面描述和需要的运镜。')
  if(base.seconds&&(!Number.isInteger(+base.seconds)||+base.seconds<1||+base.seconds>10))fail('H3 单镜时长需要 1 至 10 秒。')
  if(!manual&&!await resolvePrior('当前计划（'+n+' 项）'))return
  const chosen=stages.map(s=>s.choices[s.index])
  if(chosen.some(c=>!c||c.why.length))fail('请先选择可用工作流。')
  if(!chosen.length)fail('工作流未就绪，请刷新。')
  if(kind==='both'&&new URL(chosen[0].t.url).origin!==new URL(chosen[1].t.url).origin)fail('请使用同一站点的两个编辑器。')
  if(kind==='both'&&chosen[0].key===chosen[1].key)fail('两步需要不同的工作流。')
  const meta={from:handoffKey(chosen[0].t),to:handoffKey(chosen.at(-1).t),project:activeProject||chat?.id||crypto.randomUUID()}
  const work=kind==='both'&&!automatic&&!manual?[chosen[0]]:chosen
  // Each preview uses the previous variant's values, including a return to the original text.
  const simulated=structuredClone(work)
  const inputs=sequence?sequence.map(shot=>({...base,...shot})):Array(n).fill(base)
  // Resolve style, continuity and per-item variants before optimization.
  const drafts=inputs.map((v,i)=>work.map(c=>prepared(c,sequence&&c.kind==='video'?{...v,motion:shotPrompt(v)}:v,i)))
  const request=drafts.map((draft,i)=>{
    const row={id:String(i+1)}
    work.forEach((c,j)=>{
      const v=draft[j]
      changesFor(c,v)
      if(c.kind==='image'){
        row.image=v.scene
        if(v.negative)row.negative=v.negative
      }else{
        row.video=v.motion
        if(v.seconds)row.seconds=Number(v.seconds)
      }
    })
    return row
  })
  const written=await writePrompts(request)
  if(!written)return
  await checkpoint({optimized:written.rows,writerModel:written.model,state:'优化完成，待确认',error:''})
  const batches=drafts.map((draft,i)=>simulated.map((c,j)=>{
    const row=written.rows[i]
    const v=c.kind==='image'?{...draft[j],scene:row.image,negative:row.negative}:{...draft[j],motion:row.video}
    const step={...c,changes:changesFor(c,v)}
    for(const change of step.changes)field(c.t.snap.nodes.find(x=>x.id===change.id),change.name).value=change.value
    return {...step,t:work[j].t}
  }))
  const count=automatic?2*n:n
  const describeDraft=(row,i)=>{
    return [(sequence?'镜头 '+row.id+(automatic?' · '+inputs[i].seconds+' 秒':''):n>1?'第 '+row.id+' 项':''),
      row.image&&'画面 · '+row.image,row.negative&&'负面 · '+row.negative,row.video&&'视频 · '+row.video,
    ].filter(Boolean).join('\n')
  }
  if(await previewOnly(written,written.rows.map(describeDraft).join('\n\n')))return
  const preview='写作助手已优化 · 请核对最终提示词\n'+batches.map((list,i)=>
    describeDraft(written.rows[i],i)+'\n'+summarize(list,sequence?1:n,manual)).join('\n\n')
  const transfer=!manual&&(automatic||kind==='video'&&reference)
  const extra=transfer?'\n允许把 PNG 原图上传到指定视频页并替换参考图。':kind==='video'&&!manual?'\n沿用视频画布中的参考图，请先核对缩略图。':''
  await noPending()
  if(!await askUser(manual?'核对参数':'确认最多 '+count+' 次生成',preview+extra,manual?'写入参数':'确认生成'))return
  await written.verify()
  await checkpoint({state:'已确认，请核对任务',error:''})
  if(sequence){sequenceStarted=true;budget()}
  stop=paused=false
  $('queue').hidden=false;$('pause').hidden=$('stop').hidden=manual
  $('pause').textContent='暂停后续'
  $('results').replaceChildren()
  $('queue').scrollIntoView({block:'nearest'})
  const preferences={}
  try{
    await locked(async()=>{
      await noPending()
      for(const item of work){
        if(sequence||item.deferred)await preflight(item,item.kind==='video'&&!!transfer)
        else await checkFree(item.t)
      }
      for(let index=0;index<n;index++){
        await nextStep()
        status('核对第 '+(index+1)+' 项')
        if(sequence)el('h3',$('results'),'镜头 '+(index+1)+' / '+n)
        const batch=batches[index]
        const stepMeta=sequence?{...meta,shot:{index:index+1,total:n}}:meta
        await writePlan(batch,async()=>{
          if(!manual)for(const item of batch)await preflight(item,item.kind==='video'&&!!transfer)
        })
        if(manual){status('已写入并核对，未提交生成。');return}
        let image=reference
        for(const item of batch){
          await nextStep()
          if(item.kind==='image'){
            const result=await imageStage(item,stepMeta,options)
            image=result.file
            const entry=await rememberImage(image,result.record,inputs[index])
            imageCard($('results'),entry)
            status(automatic?'原图已核实。':'图片已保存到本机作品库。')
          }else{
            const record=await videoStage(item,image,stepMeta,options,imageTasks.get(image))
            if(sequence)el('p',$('results'),'视频完成 · '+record.task)
            status('视频执行完成 · '+record.task)
            button($('results'),'查看视频页',()=>openTab(item.t.tabId))
          }
          preferences[item.kind]=item.key
        }
      }
      const {preferred={}}=await chrome.storage.local.get('preferred')
      await chrome.storage.local.set({preferred:{...preferred,...preferences}})
    })
    if(sequence)status('已完成 '+n+' 镜，生成 '+n+' 张图'+(automatic?'、'+n+' 段视频':'')+'。')
    last=inputs.at(-1)
    if(!manual&&kind==='both'&&!automatic)status('请选择一张原图继续。尚未提交视频。')
    await checkpoint({state:reply($('stage').textContent)})
  }catch(e){
    status('已停止后续步骤。'+e.message)
    await displayPending()
    throw e
  }finally{
    $('pause').hidden=$('stop').hidden=true
    $('queue').scrollIntoView({block:'nearest'})
  }
}
$('start').onclick=act(runPlan)

function sourceReceipt(parent,record){
  const source=record.sourcePNG
  if(record.kind!=='video'||!source||!/^[a-f0-9]{64}$/.test(source.digest))return
  const box=el('div',parent,'','sourcePNG')
  el('p',box,source.task?'来源图片任务 · '+source.task:'本机参考图 · 无图片任务号')
  const picker=el('input',box)
  picker.type='file';picker.accept='image/png';picker.hidden=true
  button(box,'核对参考图 PNG',()=>picker.click(),'link')
  const result=el('p',box,'仅在本机核对文件，不上传。')
  result.setAttribute('role','status')
  picker.onchange=act(async()=>{
    const file=picker.files[0]
    picker.value=''
    if(!file)return
    result.textContent='正在核对…'
    try{
      const same=await pngDigest(file)===source.digest
      result.textContent=same?'与交接时的 PNG 完全一致。':'与交接时的 PNG 不一致，请核对下载来源。'
      result.className=same?'':'error'
    }catch(e){
      result.textContent=e.message
      result.className='error'
    }
  })
}

async function syncAfterRelease(record){
  await long.syncReceipt(record)
  if(!$('home').hidden&&!$('plan').hidden)await refresh()
}
let renderVersion=0
async function displayPending(){
  const version=++renderVersion
  const [record,{studioEvidence,studioWatch:sessionWatch}]=await Promise.all([
    pending(),chrome.storage.session.get(['studioEvidence','studioWatch'])
  ])
  if(version!==renderVersion)return
  priorReceipt=record&&studioEvidence?.id===record.id&&studioEvidence.status?.id?{...record,task:studioEvidence.status.id}:record
  if(!$('plan').hidden)budget()
  long.refreshBudget()
  const box=$('alert')
  const typed=box.querySelector('input:not([type=file]):not([readonly])')
  if(record&&!record.task&&box.dataset.pending===record.id&&typed?.value)return
  box.dataset.pending=record?.id||''
  box.replaceChildren();box.hidden=!record
  if(!record)return
  const w=sessionWatch?.id===record.id?sessionWatch:await resumeWatch(record,live).catch(()=>null)
  if(version!==renderVersion)return
  const evidence=studioEvidence?.id===record.id?studioEvidence:null
  const task=record.task||evidence?.status?.id
  el('h2',box,'待核对任务 · '+shotLabel(record)+titles[record.kind]+' · '+(task||'回执待核对'))
  el('p',box,fmt(record.time)+' · '+(evidence?.status?.complete?'平台已完成':record.phase)+'。先核对网页和费用，避免重复提交。')
  if(record.cardId&&!task)el('p',box,'任务列表曾显示 '+record.cardId+'，尚未核实执行回执。请勿重复提交。')
  if(record.replaces||record.retryCount)el('p',box,'本段已补发 '+(usedRetries(record)||1)+' / '+retryLimit+' 次。')
  if(record.shot&&!task){
    const detail=record.eventCount?'原页有 '+record.eventCount+' 条执行事件，需按任务号核对。':
      '还没有可确认的任务号。请在账单中核对上方提交时间和工作流，旧任务不能用于本次续接。'
    el('p',box,detail)
  }
  sourceReceipt(box,record)
  const target=record.kind==='video'?record.to:record.from
  const t=w?.id===record.id?live.find(t=>t.tabId===w.tabId&&t.doc===w.doc&&handoffKey(t)===target):null
  const origin=t||live.find(t=>handoffKey(t)===target)
  if(origin)button(box,'查看工作流',()=>openTab(origin.tabId))
  if(target.startsWith('handoff:https://www.runninghub.cn/'))button(box,'任务与账单',()=>chrome.tabs.create({url:'https://www.runninghub.cn/call-api/bill-task'}))
  const cards=el('div',box)
  function list(items){
    cards.replaceChildren()
    if(evidence?.status?.complete&&record.kind!=='image')return
    if(task)items=items.filter(item=>item.id===task)
    for(const item of items){
      el('p',cards,'待核对 · '+item.id+' · '+(item.live?'原页任务卡，时间待核对':item.stamp)+' · '+item.phase)
      button(cards,'查看此记录所在页',()=>openTab(item.tabId),'link')
    }
    if(!task&&!items.length)el('p',cards,'暂无可核对的新任务。没有记录不代表未受理。')
  }
  if(evidence)list(evidence.cards)
  button(box,'核对同工作流其他页',async()=>{list(await findCards(record))},'link')
  if(t)button(box,'读取原页回执与结果',async()=>{
    let file
    await locked(async()=>{
      const current=await pending()
      if(current?.id!==record.id||current.task&&current.task!==task)fail('记录已更新，请重新核对。')
      let state=await dispatch(t,{task:'status'})
      if(!w.ticket||state.ticket!==w.ticket)fail('原页已变化，请从账单核对。')
      if(!state.confirmed&&!state.candidates.length){
        const cards=await findCards(record)
        list(cards)
        fail(cards.length?'任务列表有新记录，原页还没有对应的执行事件。请核对账单，暂勿重做。':
          state.phase+' 暂无对应执行事件。先刷新账单，若确认未受理，可恢复预览。')
      }
      if(!state.confirmed&&state.candidates.length){
        const id=prompt('请从平台账单核对提交时间和任务号。仅输入本次的完整任务号，未核对请取消。')
        if(!id)return
        if(task&&task!==id||!/^\d{15,24}$/.test(id)||record.seen.includes(id)||!state.candidates.some(c=>c.id===id))fail('任务号不在本次可核对的回执中。')
        state=await dispatch(t,{task:'match',ticket:w.ticket,id})
      }
      if(state.ticket!==w.ticket||!state.confirmed||!state.id||task&&task!==state.id)fail('未取得一致的回执。请核对平台记录。')
      if(record.kind==='video'&&record.shot&&record.task===state.id&&(state.waiting||state.active))
        state=await confirmFinishedVideo(t,record,state,()=>{},say)
      const complete=!state.waiting&&!state.active&&state.phase==='执行完成'
      const done=await persistReceipt(record,{id:state.id,complete,failed:!!state.failure})
      if(!done)fail('回执与本次记录不一致，请先核对平台任务。')
      if(!current.task||done.phase!==current.phase)await displayPending()
      if(!complete)fail(state.phase)
      if(record.kind==='image'){
        if(!record.proof?.save)fail('原始记录缺少保存节点，请选择已下载的 PNG。')
        file=await originalFor(t,state,record.proof,{status:say})
        await rememberImage(file,done,{})
      }else await archive(done,'视频完成')
      await syncAfterRelease(record)
      say('已从原页核实结果，未重复提交。')
    })
    await displayPending()
    if(file)await resumeImage(file,record)
  })
  if(record.kind==='image'&&record.proof){
    const number=el('input',box)
    number.placeholder='输入在账单中核实的图片任务号'
    if(task){number.value=task;number.readOnly=true}
    const input=el('input',box)
    input.type='file';input.accept='image/png';input.hidden=true
    button(box,'用已下载原图续接',()=>input.click())
    input.onchange=act(async()=>{
      const file=input.files[0];input.value=''
      if(!file)return
      if(!task&&!/^\d{15,24}$/.test(number.value.trim()))fail('请先核实并填写完整的图片任务号。')
      if(record.seen.includes(number.value.trim()))fail('这是提交前已有的任务。')
      await checkOriginal(file,record.proof)
      if(!await askUser('确认任务与原图对应？','已核对原图尺寸和执行参数。请确认任务 '+number.value.trim()+' 的提交时间和下载来源。只恢复原图，不会提交生成。','保存并继续'))return
      await locked(async()=>{
        const current=await pending()
        if(current?.id!==record.id||current.task&&current.task!==number.value.trim())fail('回执有变化，请重新核对原图和编号。')
        if(t){
          const state=await dispatch(t,{task:'status'})
          if(state.ticket===w.ticket){
            if(state.confirmed&&state.id!==number.value.trim())fail('原页任务号与填写的任务号不匹配。')
            if(state.active||state.sending)fail('原页仍在运行，请先核对。')
            if(state.waiting)await dispatch(t,{task:'release',ticket:state.ticket})
          }
        }
        await rememberImage(file,{...record,task:number.value.trim()},{})
      })
      await displayPending()
      if(!$('long').hidden)await long.syncReceipt(record)
      await resumeImage(file,record)
    })
  }
  if(record.shot&&!task){
    button(box,'账单确认未受理，恢复预览',async()=>{
      if(!await askUser('确认平台没有受理第 '+record.shot.index+' 段？',
        fmt(record.time)+' · '+titles[record.kind]+'\n请先刷新平台账单，确认本次无对应任务、无扣费，且网页没有排队或生成中的任务。仅恢复这一段的编辑和预览，保留脚本与已核实的素材。不会提交生成。若不确定，请取消。','已核实，只恢复预览'))return
      await locked(async()=>{
        const {live:now}=await scan()
        await returnToPreview(record,now)
      })
      await displayPending()
      await syncAfterRelease(record)
      say('已恢复第 '+record.shot.index+' 段预览，未重新提交。可从「我的作品」打开原项目。')
    })
  }
  button(box,'核对后结束跟踪',async()=>{
    if(!await askUser('结束跟踪？','确认平台任务已结束或未被受理。结束跟踪不会取消任务，重做可能重复扣费。','已核对，结束'))return
    await locked(async()=>{
      const current=await pending()
      if(current?.id!==record.id||current.task&&current.task!==task)fail('回执已变化，请重新核对。')
      if(t){
        const state=await dispatch(t,{task:'status'})
        if(w?.id===record.id&&state.ticket===w.ticket&&(state.waiting||state.active))
          await dispatch(t,{task:'release',ticket:state.ticket})
      }
      await archive({...record,task},'手动核对')
    })
    await displayPending()
    await syncAfterRelease(record)
    say('已结束本次跟踪，没有重试。未取得视频时，请核对后导入或重置该段。')
  },'link')
}

async function saveProject(){
  const title=prompt('本机项目名称',($('idea').value||$('scene').value||'未命名作品').slice(0,30))
  if(!title?.trim())return
  const data=projectData({version:1,title:title.trim(),form:form(),goal:$('idea').value,kind:kind||'story',shots})
  await saveItem(data);activeProject=data.id
  say('已保存到本机作品库。导出项目时不含原始媒体。')
}
$('saveProject').onclick=$('saveBoard').onclick=act(saveProject)
$('import').onchange=act(async e=>{
  const f=e.target.files[0];e.target.value=''
  if(!f)return
  if(f.size>1024*1024)fail('项目文件过大。')
  await saveItem(projectData(JSON.parse(await f.text())))
  await library()
})
async function library(){
  page('projects')
  const items=await allItems()
  for(const id of ['saved','gallery','log'])$(id).replaceChildren()
  for(const item of items){
    if(item.type==='image'){imageCard($('gallery'),item);continue}
    const card=el('article',$('saved'))
    if(item.type==='long'){long.list(card,item,library);continue}
    el('h3',card,item.title);el('p',card,fmt(item.time)+' · '+item.shots.length+' 镜')
    button(card,'打开',async()=>{
      chat=null;clearFile();activeProject=item.id;shots=structuredClone(item.shots);kind=selected=item.kind
      $('idea').value=item.goal;fill(item.form)
      if(['story','imitate'].includes(kind)||shots.length){drawShots();page('board')}
      else await present(item.form)
    })
    button(card,'导出',()=>download(new Blob([JSON.stringify(item,null,2)],{type:'application/json'}),'project-'+item.time+'.json'))
    button(card,'删除',async()=>{
      if(await askUser('删除本机项目？','请先导出需要保留的项目。不会影响云端或原图。','确认删除')){
        await removeItem(item.id);await library()
      }
    },'link')
  }
  if(!$('saved').children.length)el('p',$('saved'),'暂无项目。生成计划后可以保存。')
  if(!$('gallery').children.length)el('p',$('gallery'),'暂无原图。')
  const {studioLog=[]}=await chrome.storage.local.get('studioLog')
  const paid=studioLog.filter(i=>typeof i.cost==='number')
  $('spend').textContent='最近 '+studioLog.length+' 项 · 已核对 '+paid.length+' 项，共 '+paid.reduce((n,i)=>n+i.cost,0).toFixed(2)+' 积分。未填费用不计入。'
  for(const entry of studioLog){
    const card=el('article',$('log'))
    el('h3',card,shotLabel(entry)+titles[entry.kind]+' · '+entry.result)
    el('p',card,fmt(entry.time)+' · '+(entry.task||'无编号'))
    sourceReceipt(card,entry)
    const cost=el('input',card)
    cost.type='number';cost.min='0';cost.step='.01';cost.placeholder='按账单填实际积分';cost.value=entry.cost??''
    button(card,'记录积分',async()=>{
      if(!cost.value||!cost.checkValidity())fail('请填入正确的账单积分。')
      await locked(async()=>{
        const {studioLog:updated}=await chrome.storage.local.get('studioLog')
        const current=updated.find(r=>r.id===entry.id)
        if(!current)fail('账单记录已更新。')
        current.cost=Number(cost.value)
        await chrome.storage.local.set({studioLog:updated})
      })
      await library()
    },'link')
    if((entry.to||'').startsWith('handoff:https://www.runninghub.cn/'))button(card,'查账单',()=>chrome.tabs.create({url:'https://www.runninghub.cn/call-api/bill-task'}),'link')
  }
}
function move(list,index,change){
  const to=index+change
  if(to>=0&&to<list.length)list.splice(to,0,list.splice(index,1)[0])
}
$('editBoard').onclick=()=>{drawShots();page('board')}
function drawShots(){
  const root=$('shots');root.replaceChildren()
  shots.forEach((s,i)=>{
    const row=el('article',root)
    el('h3',row,'镜头 '+(i+1))
    for(const [key,label] of [['scene','画面'],['motion','运镜'],['seconds','时长（秒）'],['caption','字幕']]){
      const field=el('label',row,label),input=el(['scene','motion'].includes(key)?'textarea':'input',field)
      if(key==='seconds'){input.type='number';input.min=1;input.max=10}
      if(key==='caption')input.maxLength=51
      input.value=s[key]||''
      input.oninput=()=>{s[key]=key==='seconds'?Number(input.value):input.value}
    }
    button(row,'制作这个镜头',async()=>{
      if(!s.scene||!s.motion||!Number.isInteger(s.seconds)||s.seconds<1||s.seconds>10)fail('请填写画面、运镜和 1 至 10 秒的时长。')
      kind=selected='both'
      reference=null
      await present({...s,continuity:$('continuity').value,style:$('style').value})
    })
    button(row,'上移',()=>{move(shots,i,-1);drawShots()})
    button(row,'下移',()=>{move(shots,i,1);drawShots()})
    button(row,'移除',()=>{shots.splice(i,1);drawShots()},'link')
  })
}
async function planShots(output,settings=form()){
  if(!shots.length)fail('请先添加镜头。')
  if(reference)fail('请先移除参考图，避免与分镜原图混用。')
  const batch=structuredClone(shots)
  for(const [i,s] of batch.entries()){
    if(!s.scene.trim()||output==='both'&&(!s.motion.trim()||!Number.isInteger(s.seconds)||s.seconds<1||s.seconds>10))
      fail('请检查镜头 '+(i+1)+' 的画面、运镜和时长（1 至 10 秒）。')
  }
  if(secret(JSON.stringify(batch)))fail('请先移除分镜中的密钥。')
  if(output==='both'&&batch.reduce((n,s)=>n+s.seconds,0)>120)fail('每组最多 120 秒，请拆分任务。')
  kind=output
  referenceTarget=null
  await present({...settings,...batch[0],count:1,variants:''},batch)
}
$('allImages').onclick=act(()=>planShots('image'))
$('allClips').onclick=act(()=>planShots('both'))
async function board(d={},spec=storySpec('')){
  const text=$('idea').value
  kind=frames.length?'imitate':'story'
  const auto=!frames.length&&spec.output
  const scene=spec.copy||d.scene||text||'填写画面描述'
  const local=frames.length?[]:storyShots(spec,scene)
  if($('brain').value==='ai'&&(frames.length||text)){
    const result=await aiDraft(text,frames.map(f=>f.url),'story')
    if(!result)return
    shots=frames.length?(result.shots.length?result.shots:shotList(result.scene,d.seconds||15)):
      storyShots(spec,result.scene||scene,result.shots)
  }else if(frames.length){
    shots=frames.map(f=>({scene:'参考 '+f.time+' 秒画面，填写场景和主体',motion:'保持构图，平稳运镜',seconds:5,caption:''}))
  }else shots=local
  $('frames').replaceChildren()
  for(const f of frames){
    const unit=el('div',$('frames'))
    const img=el('img',unit);img.src=f.url;img.alt='取样帧'
    el('small',unit,f.time+' 秒')
    button(unit,'用此帧做视频',async()=>{
      const image=new Image()
      image.src=f.url;await image.decode()
      const c=document.createElement('canvas');c.width=image.width;c.height=image.height
      c.getContext('2d').drawImage(image,0,0)
      const png=await new Promise(ok=>c.toBlob(ok))
      setImage(png,'本机取样帧')
      kind=selected='video'
      await present({motion:'保持主体一致，镜头平稳推进'})
    },'link')
  }
  fill({continuity:'',variants:'',...d,count:1})
  drawShots();page('board')
  await checkpoint({state:'分镜可编辑'})
  if(auto)return planShots(auto)
  say(frames.length?'取样帧仅用于参考。核对运镜和脚本后逐镜制作。':'分镜可逐镜修改，保存项目后可再次打开。')
}
$('addShot').onclick=()=>{if(shots.length>=24)return say('最多 24 镜。',true);shots.push({scene:'',motion:'',seconds:5,caption:''});drawShots()}
function timeline(){
  const root=$('timeline');root.replaceChildren()
  if(voice){
    el('p',root,'旁白 · '+voice.name)
    button(root,'移除旁白',()=>{voice=null;timeline()},'link')
  }
  clips.forEach((c,i)=>{
    const row=el('article',root)
    el('h3',row,(i+1)+' · '+c.file.name);el('p',row,c.summary)
    for(const [key,title] of [['start','入点（秒）'],['end','出点（秒）'],['caption','字幕']]){
      const label=el('label',row,title),input=el('input',label)
      input.value=c[key]
      if(key==='caption')input.maxLength=51
      else{input.type='number';input.step='.01'}
      input.oninput=()=>{c[key]=key==='caption'?input.value:Number(input.value)}
    }
    button(row,'上移',()=>{move(clips,i,-1);timeline()})
    button(row,'下移',()=>{move(clips,i,1);timeline()})
    button(row,'移除',()=>{clips.splice(i,1);timeline()})
    button(row,'AI 复核',async()=>{
      const result=await aiDraft(shots[i]?.scene||'核对画面稳定性和连贯程度',c.frames.map(f=>f.url),'review')
      if(result)el('p',row,result.review||result.scene)
    })
  })
}
$('clips').onchange=act(async e=>{
  const files=[...e.target.files];e.target.value=''
  if(clips.length+files.length>24)fail('最多 24 段。')
  for(const file of files){
    const shot=shots[clips.length]
    const report=await sample(file,6,{...form(),seconds:shot?.seconds||form().seconds})
    clips.push({file,...report,start:0,end:report.duration,caption:shot?.caption||''})
    timeline()
  }
})
$('voice').onchange=e=>{voice=e.target.files[0];e.target.value='';timeline()}
$('render').onclick=act(async()=>{
  editorController=new AbortController()
  $('cancelRender').hidden=false
  try{
    const movie=await compose({clips:clips.map(c=>({...c})),voice,ratio:$('outputRatio').value,canvas:$('monitor'),progress:say,signal:editorController.signal})
    $('movie').replaceChildren()
    const preview=el('video',$('movie'))
    preview.src=urlOf(movie);preview.controls=true;preview.muted=true
    const name='studio-'+Date.now()+(movie.type.includes('mp4')?'.mp4':'.webm')
    button($('movie'),'下载成片',()=>download(movie,name))
    say('已合成，请预览后下载。')
  }finally{$('cancelRender').hidden=true}
})
$('cancelRender').onclick=()=>editorController?.abort()
$('start').onclick=act(runPlan)
chrome.storage.onChanged.addListener((changes,area)=>{
  if((area==='local'&&changes.studioPending)||(area==='session'&&changes.studioEvidence)){
    if(busy)receiptDirty=true
    else displayPending().catch(e=>say(e.message,true))
  }
})
async function restoreChat(item){
  reset()
  last={}
  $('brain').value=item.brain==='local'?'local':'ai'
  $('idea').value=item.idea||item.goal||''
  if(item.type==='long'||item.setup){
    await displayPending()
    return long.open(item)
  }
  selected=item.selected||''
  if(item.ref)setImage(item.ref,'历史参考图 · 仅在确认后上传',undefined,item.refTask)
  highlight()
  if(!item.form){
    say(item.attachment?'已恢复文字，请重新添加视频。':'已恢复需求，可修改后再次选画布。')
    return
  }
  chat=item.type==='chat'?item:null
  activeProject=item.project||item.id
  kind=item.kind
  shots=structuredClone(item.shots||[])
  fill(item.form)
  if(shots.length||['story','imitate'].includes(kind)){
    drawShots();page('board')
    say('脚本已恢复，请核对已完成的镜头，按需逐镜制作。')
  }else{
    // Restore only an editable plan. Never carry auto-run or old tab handles.
    const original=chat
    chat=null
    try{await present(item.form)}finally{chat=original}
    say('已恢复计划，请核对画布和任务记录，再预览。')
  }
  await displayPending()
}
const resumeChat=conversations({run:act,restore:restoreChat,before:async()=>{
  await Promise.all([long.flush(),writing])
}})
async function initialize(){
  const raw=sessionStorage.getItem('autoCanvas')
  sessionStorage.removeItem('autoCanvas')
  const start=location.hash==='#auto'&&raw
  if(start){
    history.replaceState(null,'','studio.html')
    const {idea,brain,picture}=JSON.parse(raw)
    $('idea').value=idea
    $('brain').value=brain==='local'?'local':'ai'
    if(picture!==undefined){
      try{
        const prefix='data:image/jpeg;base64,'
        if(typeof picture!=='string'||!picture.startsWith(prefix))throw Error()
        const bytes=Uint8Array.from(atob(picture.slice(prefix.length)),c=>c.charCodeAt(0))
        const png=await picturePNG(new Blob([bytes],{type:'image/jpeg'}))
        setImage(png,'专业模式参考图 · 已转为 PNG')
        selected=storySpec(idea).output==='both'?'video':''
        highlight()
      }catch{
        fail('参考图读取失败，已保留文字。请重新添加图片后再选画布。')
      }
    }
    await act(async()=>{
      await refresh()
      await displayPending()
      await createPlan()
    })()
    return
  }
  await refresh()
  await displayPending()
  await act(resumeChat)()
}
initialize().catch(e=>say(e.message,true))

workflowMenu()
