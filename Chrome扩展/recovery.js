// Non-mutating evidence gathering. The background never calls run, upload or match.
import {readTaskList,handoffKey,dispatch} from './bridge.js'
export const ledgerKey='studioPending'
export const pending=async()=> (await chrome.storage.local.get(ledgerKey))[ledgerKey]
export const locked=fn=>navigator.locks.request('rh-chain-run',{ifAvailable:true},lock=>{
  if(!lock)throw Error('已有窗口在执行，请勿重复提交。')
  return fn()
})
export async function protect(t){
  const item=await pending()
  if(item&&[item.from,item.to].includes(handoffKey(t)))throw Error('创作首页还有未核对的任务，请先查看记录。')
}
export function recentCard(card,record,now=Date.now()){
  if(!card.named||card.other||record.seen?.includes(card.id)||record.task&&card.id!==record.task)return false
  if(card.live)return now>=record.time&&now-record.time<20*60*1000
  if(!card.stamp)return false
  const stamp=Date.parse(card.stamp.replace(' ','T')+'+08:00')
  return Number.isFinite(stamp)&&stamp>=record.time-60000&&stamp<=now+60000
}
export async function findCards(record,{blockLive=false}={}){
  const key=record.kind==='video'?record.to:record.from
  const tabs=await chrome.tabs.query({url:['https://*.runninghub.cn/workflow/*','https://*.runninghub.ai/workflow/*']})
  const peers=tabs.filter(t=>!t.discarded&&t.url&&handoffKey(t)===key)
  const results=await Promise.all(peers.map(t=>readTaskList({tabId:t.id,url:t.url,embedded:true})))
  const {studioWatch:w}=await chrome.storage.session.get('studioWatch')
  const found=new Map()
  for(const [i,r] of results.entries())for(const card of r?.items||[]){
    if(blockLive&&card.live&&!card.other)throw Error('同一工作流仍有排队或生成中的任务，请先核对。')
    if(!recentCard(card,record))continue
    // Active cards have no timestamp. Show them only on the original watched
    // tab, as hints. They cannot bind a receipt or authorize a submission.
    if(card.live){
      if(w?.id===record.id&&w.tabId===peers[i].id&&!found.has(card.id))
        found.set(card.id,{...card,tabId:peers[i].id})
      continue
    }
    if(!found.has(card.id)||found.get(card.id).live||card.phase.includes('下载'))found.set(card.id,{...card,tabId:peers[i].id})
  }
  return [...found.values()].slice(0,8)
}
// Restore the browser-session pointer on the original open document only.
// Older builds kept no persistent ticket. For those, allow a read-only
// reconnection to an unnumbered wait from the original tab and time only.
export async function resumeWatch(record,live){
  if(!record?.tabId)return
  const key=record.kind==='video'?record.to:record.from
  const t=live.find(x=>x.tabId===record.tabId&&handoffKey(x)===key)
  if(!t||record.watch&&record.watch.doc!==t.doc)return
  const state=await dispatch(t,{task:'status'})
  if(!state.ticket)return
  if(record.watch){
    if(record.watch.id!==record.id||record.watch.tabId!==t.tabId||record.watch.ticket!==state.ticket)return
  }else if(record.task||state.confirmed||state.id||!state.waiting||!Number.isFinite(state.time)||
    state.time<record.time||state.time>record.time+60000)return
  if((await pending())?.id!==record.id)return
  await watch(record,t,state)
  return {id:record.id,tabId:t.tabId,doc:t.doc,ticket:state.ticket}
}
export async function watch(record,t,status){
  const ref={id:record.id,tabId:t.tabId,doc:t.doc,ticket:status.ticket}
  await chrome.storage.session.set({studioWatch:ref})
  await chrome.alarms?.create('studioWatch',{periodInMinutes:1})
}
export async function unwatch(){
  await chrome.alarms?.clear('studioWatch')
  await chrome.storage.session.remove(['studioWatch','studioEvidence'])
}
// Called under rh-chain-run after the original document and ticket match.
// Save evidence before attempting any PNG access, including manual recovery.
export async function persistReceipt(record,status){
  const current=await pending()
  if(!current||current.id!==record.id||!status.id||current.seen?.includes(status.id)||
     current.task&&current.task!==status.id)return null
  const phase=status.complete?'平台执行完成':status.failed?'平台执行失败':
    current.phase==='等待回执'?'已收到任务编号':current.phase
  const next={...current,task:status.id,phase}
  if(current.task!==next.task||current.phase!==phase)
    await chrome.storage.local.set({[ledgerKey]:next})
  return next
}
export async function inspectPending(){
  const record=await pending(),{studioWatch:w}=await chrome.storage.session.get('studioWatch')
  if(!record||record.id!==w?.id||Date.now()-record.time>20*60*1000){
    // Stop polling but keep the session ticket available for explicit recovery.
    if((await chrome.storage.session.get('studioWatch')).studioWatch?.id===w?.id)
      await chrome.alarms?.clear('studioWatch')
    return
  }
  let status
  try{
    const tab=await chrome.tabs.get(w.tabId)
    if(handoffKey(tab)===(record.kind==='video'?record.to:record.from)){
      const [r]=await chrome.scripting.executeScript({target:{tabId:w.tabId,documentIds:[w.doc]},world:'MAIN',func:()=>{
        const job=window[Symbol.for('rh.workflow.assist.execution.v3')]
        if(job?.confirmed&&typeof job.id==='string'&&/^[\w.:-]{1,180}$/.test(job.id))
          return {ticket:job.ticket,id:job.id,complete:job.terminal&&job.phase==='执行完成',failed:!!job.failure}
      }})
      if(w.ticket&&r?.result?.ticket===w.ticket)status={id:r.result.id,complete:!!r.result.complete,failed:!!r.result.failed}
    }
  }catch{}
  // The active runner owns the ledger while it holds the execution lock.
  // If the panel was closed, persist only a confirmed document + ticket
  // receipt. A history card is never enough to set or replace a task ID.
  if(status&&(!record.task||record.task===status.id)&&!record.seen?.includes(status.id)){
    await navigator.locks.request('rh-chain-run',{ifAvailable:true},async lock=>{
      if(!lock)return
      await persistReceipt(record,status)
    })
  }else status=undefined
  const latest=await pending()
  if(latest?.id!==record.id)return
  if(latest.task&&latest.task!==status?.id)status=undefined
  const cards=await findCards({...latest,task:latest.task||status?.id})
  if((await pending())?.id===record.id)await chrome.storage.session.set({studioEvidence:{id:record.id,cards,...(status?{status}:{})}})
}
export async function baseline(t){
  const peers=await chrome.tabs.query({url:['https://*.runninghub.cn/workflow/*','https://*.runninghub.ai/workflow/*']})
  const pages=await Promise.all(peers.filter(tab=>tab.url&&!tab.discarded&&handoffKey(tab)===handoffKey(t))
    .map(tab=>readTaskList({tabId:tab.id,url:tab.url,embedded:true})))
  return [...new Set(pages.flatMap(page=>page?.items.map(i=>i.id)||[]))]
}
export async function archive(record,result){
  const {studioLog=[]}=await chrome.storage.local.get('studioLog')
  const {id,kind,time,task,from,to,cost,project}=record
  const entry={id,kind,time,task,from,to,cost,project,result}
  if(record.shot)entry.shot=record.shot
  if(record.cardId)entry.cardId=record.cardId
  if(record.replaces)entry.replaces=record.replaces
  if(record.retryCount)entry.retryCount=record.retryCount
  if(record.firstAttempt)entry.firstAttempt=record.firstAttempt
  if(record.tabId!=null)entry.tabId=record.tabId
  if(record.saveNode!=null)entry.saveNode=record.saveNode
  if(kind==='video'&&record.sourcePNG)entry.sourcePNG=record.sourcePNG
  await chrome.storage.local.set({studioLog:[entry,...studioLog.filter(x=>x.id!==id)].slice(0,120)})
  if((await pending())?.id===id){await unwatch();await chrome.storage.local.remove(ledgerKey)}
}

// Neither a timeout nor an empty task list proves platform rejection.
// A forced release is a separate, explicitly chosen local outcome.
export const forcedResult='强制解除（受理未知）'
export const returnToPreview=(record,live)=>releaseUnnumbered(record,live,false)
export const forceRelease=(record,live)=>releaseUnnumbered(record,live,true)
async function releaseUnnumbered(record,live,force){
  const current=await pending()
  if(!current||current.id!==record.id||current.task||current.project!==record.project||
      current.time!==record.time||current.kind!==record.kind||current.tabId!==record.tabId||
      current.from!==record.from||current.to!==record.to||(!force&&!record.shot))
    throw Error('记录已更新，请重新核对任务。')
  if(force&&current.eventCount)throw Error('旧任务有执行事件，请先读取原页回执。')
  const target=current.kind==='video'?current.to:current.from
  const session=(await chrome.storage.session.get('studioWatch')).studioWatch
  const w=session?.id===current.id?session:current.watch
  const t=live.find(x=>x.tabId===current.tabId&&handoffKey(x)===target)
  // A closed tab cannot be queried. Do not mistake an unreadable open tab
  // (including one in another window) for a closed tab.
  if(!t&&(!force||(await chrome.tabs.query({})).some(tab=>tab.id===current.tabId&&(!tab.url||handoffKey(tab)===target))))
    throw Error('请先切回原工作流标签页并刷新画布列表，核对是否有运行中的任务。')
  const page=t?await readTaskList(t):null
  if(page?.hint==='network'||page?.hint==='reload'||navigator.onLine===false)
    throw Error('网页连接异常，请恢复连接后再核对。')
  if((page?.items||[]).some(card=>recentCard(card,current))||(await findCards(current,{blockLive:force})).length)
    throw Error('发现新任务卡，请核对编号与账单，未解除跟踪。')
  const {studioEvidence:evidence}=await chrome.storage.session.get('studioEvidence')
  if(force&&evidence?.id===current.id&&(evidence.status?.id||evidence.cards?.length))
    throw Error('旧任务有新回执或任务卡，请先核对。')
  const latest=await pending()
  if(latest?.id!==current.id||latest.task||latest.eventCount!==current.eventCount)
    throw Error('记录已更新，请重新核对任务。')
  if(!t)return archive(current,forcedResult)
  const state=await dispatch(t,{task:'status'})
  if(state.active||state.sending||state.confirmed||state.id||state.candidates.length)
    throw Error('原页有任务或执行事件，不能按未受理恢复。请读取原页回执。')
  if(state.waiting){
    // v0.20.5 retained the tab but no persistent ticket. An unnumbered
    // legacy wait may be released only on that tab near submission time.
    const match=w?w.id===current.id&&w.tabId===t.tabId&&w.doc===t.doc&&w.ticket===state.ticket:
      state.time>=current.time&&state.time-current.time<=60000
    if(!match||!state.ticket)throw Error('原页跟踪已变更，未解除其他任务。')
    await dispatch(t,{task:'release',ticket:state.ticket,ifNoEvidence:true})
  }
  await archive(current,force?forcedResult:'已核对未受理')
}

// The queue may resolve without an ID. A blank or stale editor alone never
// authorizes a second dispatch. Require a known prior clip on every read.
export const retryLimit=3
export function usedRetries(s){
  const count=s.retryCount??(s.retryOf?1:0)
  return Number.isInteger(count)&&count>=0&&count<=retryLimit?count:retryLimit
}
// A prior result from this project may be on another workflow. Accept
// only an archived success, also present on the submitting page before queue.
const historicalCard=(c,id)=>c.id===id&&c.stamp&&!c.live&&/^(记录已出现|结果可下载)/.test(c.phase)
export async function retryBasis(record,page,upstream){
  if(!record.project||!record.shot||!page||!Array.isArray(upstream))return
  const {studioLog=[]}=await chrome.storage.local.get('studioLog')
  for(const task of upstream){
    if(typeof task!=='string'||!/^\d{15,24}$/.test(task))continue
    const matches=studioLog.filter(r=>r.project===record.project&&r.task===task&&r.shot&&
      r.shot.total===record.shot.total&&r.time<record.time&&
      (r.kind==='image'&&r.result==='已核实 PNG'&&
        (r.shot.standard||r.shot.index===record.shot.index&&record.kind==='video')||
       r.kind==='video'&&r.result==='视频完成'&&r.shot.index===record.shot.index-1))
    if(matches.length!==1)continue
    const r=matches[0]
    const workflow=(r.kind==='image'?r.from:r.to)?.match(/^handoff:https:\/\/www\.runninghub\.cn\/workflow\/(\d{15,24})$/)?.[1]
    if(workflow&&page.items.some(c=>historicalCard(c,task)))
      return {task,workflow}
  }
}
export async function unchangedQueue(t,record,anchor,doc,check,status,failedId,allowWait=false){
  for(let attempt=0;attempt<4;attempt++){
    check()
    const peers=(await chrome.tabs.query({url:['https://*.runninghub.cn/workflow/*']}))
      .filter(p=>p.url&&handoffKey(p)===(record.kind==='image'?record.from:record.to))
    const pages=await Promise.all(peers.map(p=>p.discarded?null:readTaskList({tabId:p.id,url:p.url,embedded:true},6000)))
    const original=pages[peers.findIndex(p=>p.id===t.tabId)]
    if(!doc||!peers.some(p=>p.id===t.tabId)||original&&original.doc!==doc)
      throw Error('原编辑器已关闭或刷新，未自动补发。')
    const failedCard=c=>c.id===failedId&&c.phase==='失败'&&recentCard(c,record)
    if(pages.some(p=>p?.items.some(c=>c.live||!record.seen.includes(c.id)&&!failedCard(c))))
      throw Error('同工作流发现新任务或在途任务，未自动补发。')
    const missing=pages.findIndex(p=>!p||p.hint||!p.items.length)
    if(allowWait&&(navigator.onLine===false||pages.some(p=>['network','loading'].includes(p?.hint))))return false
    if(missing<0&&failedId&&!original.items.some(failedCard))throw Error('原页未核实对应失败任务，未自动补发。')
    if(missing<0&&original.items.some(c=>record.anchorWorkflow?historicalCard(c,anchor):c.id===anchor&&c.named&&c.stamp&&!c.other))return true
    const reason=missing<0?'原页未找到已核实的上游任务':'标签 '+String(peers[missing].id).slice(-5)+
      (!pages[missing]?' 任务列表未读全':pages[missing].hint?' 任务列表暂不可用':' 任务列表为空')
    if(attempt===3)throw Error(reason+'，未自动补发。')
    status(reason+'，正在重读 '+(attempt+1)+' / 3，不计入补发。')
    for(let i=0;i<[4,8,16][attempt];i++){
      check()
      await new Promise(ok=>setTimeout(ok,250))
    }
  }
}
