import {displayName} from './picker.js'
import {machinePage} from './runcomfy.js'
import {canvas} from './canvas.js'
import {fieldsFor} from './plan.js'
// Only retry transient reads. Never reload a tab, submit a job or move a receipt.
const warming=e=>/graph-canvas|画布尚未就绪|画布没有节点|没有找到 ComfyUI 画布|未找到可访问的节点接口/.test(e.message)
async function probe(t,inspect=false){
  for(const delay of [0,500,1250]){
    if(delay)await new Promise(ok=>setTimeout(ok,delay))
    try{return await probeOnce(t,inspect)}
    catch(e){if(inspect||!warming(e)||delay===1250)throw e}
  }
}
export async function sameWorkflowPage(t,tabs,error){
  const key=handoffKey(t)
  if(!key||!(warming(error)||/接口超时|标签页处于休眠/.test(error.message)))return
  // Never infer identity from a title or a short ID. Stay inside the same window.
  const choices=tabs.filter(x=>x.id!==t.id&&x.windowId===t.windowId&&!x.discarded&&!x.box.checked&&handoffKey(x)===key)
  for(const x of choices.sort((a,b)=>Number(b.active)-Number(a.active)||(b.lastAccessed||0)-(a.lastAccessed||0)).slice(0,4)){
    try{
      const target=await probeOnce(x)
      if(target.snap.capabilities.prompt&&target.snap.capabilities.run)return {tab:x,target}
    }catch{}
  }
}
async function probeOnce(t,inspect=false){
  const live=await chrome.tabs.get(t.id)
  if(live.url!==t.url)throw Error('页面已跳转，请刷新列表并重新勾选。')
  if(live.discarded)throw Error('标签页处于休眠状态，请先点「查看」激活。')
  const reading=chrome.scripting.executeScript({target:{tabId:t.id,allFrames:true},world:'MAIN',func:canvas,args:[{inspect,runComfy:machinePage(t.url)}]})
  // Limit the wait for a read only. A late response must never enter another
  // tab's plan. A write or queue request must not be abandoned this way.
  let timer,results
  try{
    results=await Promise.race([reading,new Promise((_,reject)=>{
      timer=setTimeout(()=>reject(Error('读取画布接口超时，编辑器可能仍在加载。请打开这一页后重试。')),12000)
    })])
  }finally{clearTimeout(timer)}
  const failure=results.find(r=>r.result?.error)
  if(failure)throw Error(inspect?'读取画布接口时出错，请确认页面只打开一个画布。':failure.result.error)
  const good=results.filter(r=>r.result?.nodes?.length)
  if(!good.length){
    if(results.some(r=>r.result?.empty))throw Error('已发现 ComfyUI，但画布没有节点，请等待加载或打开工作流。')
    if(results.some(r=>r.result?.rhEditor))throw Error('发现画布元素 graph-canvas，但当前版本未能连接节点接口。可先从工作台下载 JSON 导入。')
    if(new URL(t.url).pathname.startsWith('/post/'))throw Error('这是作品详情页，请先进入 ComfyUI 工作流编辑器。')
    if(results.some(r=>r.result?.surfaces))throw Error('发现画布元素，暂时未找到可访问的节点接口。')
    if(results.some(r=>r.result?.editorFrame))throw Error('已发现 ComfyUI 编辑器页面，画布尚未就绪。若页面提示响应失败，请重新打开副本后再检查。')
    throw Error('没有找到 ComfyUI 画布，请确认网站权限和编辑器是否已加载。')
  }
  if(good.length>1)throw Error('同一页面检测到多个画布，无法确定目标。请单独打开工作流。')
  const snap=good[0].result
  const name=displayName(snap.name)
  const label=snap.capabilities?.workflows&&name&&!t.label.includes(name)?t.label+' · '+name:t.label
  return {label,title:t.title,tabId:t.id,url:t.url,doc:good[0].documentId,snap,embedded:good[0].frameId!==0}
}
async function dispatch(t,request){
  const args={...request,token:t.snap.token}
  let result
  if(t.file)result=await canvas(args,t.file)
  else {
    await checkPage(t)
    // Passing nested objects via chrome.scripting can strip nulls such as input.link.
    const wire=args.structure?{token:args.token,structureJSON:JSON.stringify(args)}:args
    const [r]=await chrome.scripting.executeScript({target:{tabId:t.tabId,documentIds:[t.doc]},world:'MAIN',func:canvas,args:[{...wire,runComfy:machinePage(t.url)}]})
    result=r?.result
    if(result?.ok&&args.structure&&typeof result.json==='string')result.data=decode(result.json)
  }
  if(!result?.ok){
    const error=Error(result?.error || '画布已关闭或网页已刷新，请重新读取。')
    if(request.task==='run'&&result?.beforeQueue===true)error.beforeQueue=true
    throw error
  }
  return result
}
async function execute(t,changes,undo=false,diagnosis=null,handoff=null){
  const guard=handoff?{handoff:true,expected:handoff}:diagnosis?{diagnosis,expected:expectedGraph(t)}:{}
  await dispatch(t,{changes,undo,...guard})
  for(const c of changes){
    const n=t.snap.nodes.find(n=>n.id===c.id)
    fieldsFor(n).find(f=>f.name===c.name).value=c.value
    if(c.name==='@标题')n.title=c.value||n.type
  }
}
async function checkPage(t){
  const live=await chrome.tabs.get(t.tabId)
  if(live.url!==t.url||live.discarded)throw Error('网页已跳转或休眠，请刷新列表后再读取。')
}
async function reread(t){
  await checkPage(t)
  const [r]=await chrome.scripting.executeScript({target:{tabId:t.tabId,documentIds:[t.doc]},world:'MAIN',func:canvas,args:[{runComfy:machinePage(t.url)}]})
  if(!r?.result?.nodes)throw Error('已操作，但刷新失败，请重新读取。')
  return r.result
}
// One opt-in handoff per hosted workflow for the browser session. Keep IDs
// as strings. Never store the PNG, a local path, query string or prompt.
function handoffKey(t){
  if(machinePage(t.url))return ''
  const {origin,pathname}=new URL(t.url)
  const path=pathname.replace(/\/$/,'')
  return /^\/workflow\/[\w-]+$/.test(path)?'handoff:'+origin+path:''
}
const pendingNotice='本次交接已发起过视频请求。先查任务与账单，确认已结束或未受理后再清除交接记录。'
async function withHandoff(t,fn){
  const key=handoffKey(t)
  if(!key)return fn(null)
  return navigator.locks.request(key,async()=>{
    const saved=(await chrome.storage.session.get(key))[key]
    return fn(saved,key)
  })
}
// RunningHub can render taskid in the parent while the iframe resolves with
// a boolean. A DOM observation is never an authorization to interrupt or retry.
function readTaskCards(url){
  if(location.href!==url||!location.pathname.startsWith('/workflow/'))return null
  const text=document.body?.innerText||''
  if(!text.includes('任务列表')||text.length>300000)return null
  const ids=new Map()
  const pattern=/\btask\s*id\s*[:：]\s*(\d{15,24})(?![\w.-])/ig
  // Do not pass titles, prompts, URLs or other text to the side panel.
  for(const m of text.matchAll(pattern))ids.set(m[1],'记录已出现')
  if(ids.size>150)return null
  const metadata=new Map()
  const visibleText=(root,selector)=>{
    const nodes=[...root.querySelectorAll(selector)].filter(n=>n.getClientRects().length)
    return nodes.length===1?nodes[0].innerText.trim():''
  }
  const workflow=visibleText(document,'.workflow-title .title .show p')
  const walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT)
  for(let leaf=walker.nextNode();leaf;leaf=walker.nextNode()){
    if(!/task\s*id/i.test(leaf.data))continue
    let el=leaf.parentElement
    // Keep the card's own controls and status together. Never search its
    // neighbours for a download button or interpret the title as a phase.
    const running=el?.closest('.workflow-result-wrap .list-wrap .rh-task-item')
    const card=running||el?.closest('.history-list .history-item')
    if(card)el=card
    for(let i=0;el&&el!==document.body&&i<(card?1:7);i++,el=el.parentElement){
      if(el.textContent.length>2500||!el.getClientRects().length)break
      const title=card?visibleText(card,'.history-name__title'):''
      const body=title?el.innerText.replace(title,''):el.innerText||''
      const hits=[...body.matchAll(pattern)]
      if(!hits.length)continue
      if(hits.length!==1||!ids.has(hits[0][1]))break
      const id=hits[0][1]
      if(card){
        const created=visibleText(card,'.history-create-time')
        const stamp=/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$/.test(created)?created:''
        // A name mismatch is a warning. Equal names never prove ownership.
        const live=running&&visibleText(card,'.rh-task-id')?.match(pattern)?.length===1&&
          /^(生成中|排队中)/.test(visibleText(card,'.rh-task-status'))
        metadata.set(id,{other:Boolean(workflow&&title&&workflow!==title),named:Boolean(workflow&&title),stamp,...(live?{live:true}:{})})
      }
      const time=body.match(/运行时长\s*[:：]\s*(\d{1,3}:\d{2}(?::\d{2})?)/)?.[1]
      const state=/任务失败|生成失败|运行失败|执行失败/.test(body)?'失败':
        /已取消|已中断/.test(body)?'已取消或中断':
        time&&/下载/.test(body)?'结果可下载 · '+time:
        /生成中/.test(body)?'生成中':/排队中/.test(body)?'排队中':''
      if(state){ids.set(id,state);break}
    }
  }
  // An outer-page notice is never a task receipt.
  const hint=text.includes('设置水印提醒')&&text.includes('无需设置')?'watermark':
    /响应失败|返回失败|请求失败|请求超时|Failed to fetch/i.test(text)?'network':
    !ids.size&&text.includes('暂无数据')&&text.includes('重新加载')&&
      [...document.querySelectorAll('[role="alert"] button')].some(btn=>
        btn.getClientRects().length&&btn.innerText.trim()==='重新加载')?'reload':
    text.includes('暂无数据')&&text.includes('Thinking')?'loading':''
  return {items:[...ids].map(([id,phase])=>({id,phase,...metadata.get(id)})),hint}
}
async function readTaskList(t,timeout=1600){
  if(!t.embedded||!new URL(t.url).pathname.startsWith('/workflow/'))return null
  let timer
  try{
    const [page]=await Promise.race([
      chrome.scripting.executeScript({target:{tabId:t.tabId,frameIds:[0]},func:readTaskCards,args:[t.url]}),
      new Promise(resolve=>{timer=setTimeout(()=>resolve([]),timeout)})
    ])
    return page?.documentId&&Array.isArray(page.result?.items)?{doc:page.documentId,items:page.result.items,hint:page.result.hint}:null
  }catch{return null}
  finally{clearTimeout(timer)}
}
const expectedGraph=t=>JSON.stringify(t.snap.nodes.map(n=>[n.id,n.type,n.fields.map(f=>[f.name,f.value]),n.meta.map(f=>[f.name,f.value]),n.inputs.map(i=>[i.name,i.from,i.slot])]))
function decode(json){
  return JSON.parse(json,(k,v,ctx)=>{
    if(typeof v==='number' && Number.isInteger(v) && !Number.isSafeInteger(v)){
      if(ctx?.source && JSON.rawJSON)return JSON.rawJSON(ctx.source)
      throw Error('文件含超长整数，请更新 Chrome 以保留原始精度。')
    }
    return v
  })
}

export {probe,dispatch,execute,reread,checkPage,handoffKey,pendingNotice,withHandoff,readTaskList,expectedGraph,decode}
