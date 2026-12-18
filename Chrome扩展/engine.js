import {verifyBill,matchBill,completedBill} from './billing.js'
import {pageInfo} from './picker.js'
import {probe,dispatch,execute,reread,handoffKey,expectedGraph,withHandoff,readTaskList} from './bridge.js'
import {videoFile,delay,imageFromCard,resultPage} from './clip.js'
import {validate} from './plan.js'
import {checkOriginal,videoPlan,transferOriginal,waitForTask} from './chain.js'
import {pending,watch,ledgerKey,archive,baseline,recentCard,findCards,retryBasis,unchangedQueue,returnToPreview,retryLimit,usedRetries} from './recovery.js'
import {pngDigest,parseMedia} from './media.js'
export const fail=message=>{throw Error(message)}
export const field=(n,name)=>n?.fields.find(f=>f.name===name)
const value=(n,name)=>field(n,name)?.value
export const named=(t,type)=>t.snap.nodes.filter(n=>n.type===type)
export async function scan(){
  const tabs=(await chrome.tabs.query({currentWindow:true,url:['https://*.runninghub.cn/workflow/*','https://*.runninghub.ai/workflow/*']}))
    .filter(t=>t.url&&handoffKey(t))
  const live=[],unread=[]
  for(let i=0;i<tabs.length;i+=4){
    await Promise.all(tabs.slice(i,i+4).map(async t=>{
      t.label=pageInfo(t).name+' · '+String(t.id).slice(-5)
      try{
        const page=await probe(t)
        page.active=t.active
        page.title=t.title
        live.push(page)
      }catch(e){unread.push({label:t.label,id:t.id,key:handoffKey(t),message:e.message})}
    }))
  }
  return {live:live.sort((a,b)=>Number(b.active)-Number(a.active)||a.tabId-b.tabId),unread}
}
// Compare only after a confirmed previous shot. Never write the new
// snapshot back to the editor. Non-batch edits still require an exact match.
export function checkNextShot(ref,snap){
  if(ref.token!==snap.token||ref.nodes.length!==snap.nodes.length)
    fail('画布已变动，工作流或节点已更换，请重新匹配。')
  const byId=new Map(snap.nodes.map(n=>[n.id,n]))
  const equal=(a,b)=>JSON.stringify(a)===JSON.stringify(b)
  const changes=[]
  for(const old of ref.nodes){
    const now=byId.get(old.id)
    if(!now||now.type!==old.type||!equal(now.inputs,old.inputs))
      fail('画布已变动，#'+old.id+' 节点类型或连线变化，请重新核对。')
    const mode=n=>n.meta.find(f=>f.name==='@模式')?.value
    if(mode(old)!==mode(now))changes.push('#'+old.id+' 模式')
    const names=new Set([...old.fields,...now.fields].map(f=>f.name))
    for(const name of names){
      const a=field(old,name)?.value,b=field(now,name)?.value
      if(equal(a,b))continue
      if(name==='seed'&&old.type==='SelfLiftAvatarH3Sampler'&&[a,b].every(v=>Number.isSafeInteger(v)&&v>=0)&&
         ['randomize','increment','decrement'].includes(field(old,'control_after_generate')?.value))continue
      if(name==='media_state'&&old.type==='MiniMaxH3EasyMediaLoader'&&typeof a==='string'&&typeof b==='string'){
        try{if(equal(JSON.parse(a),JSON.parse(b)))continue}catch{}
      }
      changes.push('#'+old.id+' '+name)
    }
  }
  if(changes.length)fail('画布已变动，请核对 '+changes.slice(0,4).join('、')+'。未提交下一段。')
}
export async function syncNextShot(t,check){
  check()
  const snap=await reread(t)
  checkNextShot(t.snap,snap)
  check()
  t.snap=snap
}
export async function fresh(t,uploaded){
  const snap=await reread(t),ref=structuredClone(t.snap)
  if(uploaded)field(ref.nodes.find(n=>n.id===uploaded.id),'image').value=uploaded.name
  if(snap.token!==ref.token||expectedGraph({snap})!==expectedGraph({snap:ref})){
    checkNextShot(ref,snap)
    fail('画布已变动，请重新匹配，确认参数后再操作。')
  }
  return snap
}
export async function checkFree(t){
  const {run,prompt,events}=t.snap.capabilities
  if(!run||!prompt||!events)fail('此页未开放完整的运行和反馈接口，请切换到可用的编辑器。')
  await fresh(t)
  const state=await dispatch(t,{task:'status'})
  if(state.sending||state.waiting||state.active)fail('此页有未结束的请求，请在专业模式核对回执。')
  if((await chrome.storage.session.get(handoffKey(t)))[handoffKey(t)])fail('此页有专业模式的交接记录，请先核对。')
}
export async function noPending(){
  if(await pending())fail('上一笔请求尚未核对，请先处理首页任务。')
  if((await chrome.storage.local.get('oneChain')).oneChain||(await chrome.storage.session.get('oneChain')).oneChain)
    fail('专业模式有未清除的接力记录，请先核对任务与账单。')
}
export function changesFor(item,form){
  const {t,kind,focus}=item
  const node=t.snap.nodes.find(n=>n.id===focus)
  const changes=[]
  const put=(n,name,v)=>{
    if(v===undefined||v===''||v===null)return
    if(!field(n,name)){
      if(name==='prompt'&&n?.promptIssue)fail('#'+n.id+' '+n.promptIssue)
      fail((n?'#'+n.id+' ':'')+'找不到可编辑的 '+name+' 参数。')
    }
    changes.push({id:n.id,name,value:v})
  }
  if(kind==='image'){
    if(node?.type!=='CLIPTextEncode')fail('请选用标准单图工作流。写作节点请用专业模式。')
    put(node,'text',form.scene)
    const latent=item.referenceBoard?named(t,'ImageScale'):[...named(t,'EmptyLatentImage'),...named(t,'EmptySD3LatentImage')]
    if(form.ratio&&latent.length!==1)fail('无法唯一定位画幅，请在专业模式核对空潜空间节点。')
    if(form.ratio&&latent.length===1){
      const [width,height]=({'9:16':[576,1024],'16:9':[1024,576],'1:1':[768,768]})[form.ratio]
      if(!width||!height)fail('请选择支持的画幅。')
      put(latent[0],'width',width);put(latent[0],'height',height)
    }
    if(form.negative){
      const other=named(t,'CLIPTextEncode').filter(n=>n.id!==focus)
      if(other.length!==1)fail('负向提示词不唯一。')
      put(other[0],'text',form.negative)
    }
    if(form.seed!=null){
      const candidates=[...named(t,'RandomNoise'),...named(t,'KSampler')]
      if(candidates.length!==1)fail('无法唯一定位种子，先生成一张。')
      const sampler=candidates[0]
      put(sampler,sampler?.type==='RandomNoise'?'noise_seed':'seed',form.seed)
    }
  }else if(kind==='video'){
    put(node,'prompt',form.motion)
    put(node,'seconds',form.seconds)
    put(node,'resolution',form.quality)
    put(node,'aspect_ratio',form.ratio)
    if(form.seed!=null)put(named(t,'SelfLiftAvatarH3Sampler')[0],'seed',form.seed)
  }else fail('此类型仅提供引导，请切换专业模式。')
  return validate(t.snap.nodes,{changes})
}
export async function checkVideoPrompt(item,change){
  if(item.kind!=='video'||!change||change.id!==item.focus||change.name!=='prompt')
    fail('请选择要试写的视频提示词。')
  await noPending()
  const {t}=item
  await checkFree(t)
  const result=await dispatch(t,{changes:[change],testPrompt:true,handoff:true,expected:expectedGraph(t)})
  if(!result.restored)fail('未确认原提示词已恢复，请核对画布。')
  await fresh(t)
}
const review=(t,args)=>dispatch(t,{task:'review',expected:expectedGraph(t),...args})
async function checkSubmissionPage(t,options){
  for(let attempt=0;;attempt++){
    options?.check?.()
    const offline=navigator.onLine===false
    const page=offline?null:await readTaskList(t)
    if(page?.hint==='watermark')fail('请先在原页处理水印提示。尚未提交。')
    if(!offline&&!['network','reload','loading'].includes(page?.hint))return page
    const reason=offline?'当前设备已离线':page?.hint==='loading'?'原页任务列表仍在加载':'原页显示网络响应失败'
    // Only wait for a transient read inside an approved long-film run.
    // A reload would change document identity and must be handled separately.
    if(!options?.signal||page?.hint==='reload')fail(reason+'。请先恢复连接，尚未提交。')
    const seconds=[2,5,10,20][attempt]||30
    options.status(reason+'，'+seconds+' 秒后重新检查，不会重复提交。')
    await delay(seconds*1000,options.signal)
    options.check()
    await noPending()
    await checkFree(t)
  }
}
// A receipt can keep the canvas busy. Never enter its review/write lock to
// build a text preview. Execution always calls the strict checks separately.
export async function inspectRoute(item,transfer,receipt){
  if(receipt && item.key===(receipt.kind==='video'?receipt.to:receipt.from)){
    await fresh(item.t)
    item.deferred=true
    item.rank+=10
    return
  }
  await preflight(item,transfer,item.plannedSeconds)
}
export async function preflight(item,transfer,plannedSeconds,options){
  const {t,kind,focus}=item
  await checkFree(t)
  await checkSubmissionPage(t,options)
  if(kind==='image'){
    const {image,positive}=await review(t,{identify:true,chain:true,referenceBoard:!!item.referenceBoard})
    if(!image||positive!==focus)fail('正面提示词与计划不一致，未提交。')
    return {image,positive}
  }
  const plan=videoPlan(t.snap.nodes,plannedSeconds)
  const gen=named(t,'MiniMaxH3Easy')[0]
  if(value(gen,'prompt_optimizer')===true)fail('请先关闭 H3 提示词优化，避免额外模型请求。')
  if(!transfer){
    const state=parseMedia(plan.raw)
    if(state.images.length!==1)fail('请先选择一张参考图。')
  }
  const guard={boundMedia:plan.media,videoSave:plan.save}
  const report=await review(t,guard)
  const errors=report.blockers.filter(m=>!(transfer&&m.endsWith('缺少参考图或参考视频 #'+plan.media)))
  if(errors.length||report.mismatches.length)fail([...errors,...report.mismatches].join(' · '))
  return {plan,guard}
}
// Only the current plan's explicit, validated fields can change. Roll back
// earlier pages on failed readback before asking the host to queue anything.
export async function writePlan(steps,after){
  const done=[]
  try{
    for(const {t} of steps)await fresh(t)
    for(const {t,changes} of steps){
      if(!changes.length)continue
      await execute(t,changes,false,null,expectedGraph(t))
      done.push({t,changes})
      t.snap=await fresh(t)
    }
    if(after)await after()
  }catch(e){
    let conflict=false
    for(const {t,changes} of done.reverse()){
      try{await execute(t,changes.map(c=>({...c,old:c.value,value:c.old})),true)}catch{conflict=true}
    }
    if(conflict)fail(e.message+' 回退未完全成功，请检查画布。')
    throw e
  }
}
export const encode=file=>new Promise((resolve,reject)=>{
  const reader=new FileReader()
  reader.onload=()=>resolve(reader.result.split(',')[1])
  reader.onerror=()=>reject(Error('文件读取失败。'))
  reader.readAsDataURL(file)
})
// Confirm an accepted video even if its last progress event never advances.
// Require the exact watched document, ticket, same-workflow download card and
// successful bill. Missing evidence can only delay the read, never retry.
export async function confirmFinishedVideo(t,record,state,check,status){
  const workflow=t.url.match(/^https:\/\/www\.runninghub\.cn\/workflow\/(\d{15,24})\/?(?:[?#]|$)/)?.[1]
  const id=record.task
  if(!workflow||record.kind!=='video'||!record.shot||!t.embedded||record.tabId!==t.tabId||
    handoffKey(t)!==record.to||record.watch?.doc!==t.doc||record.watch?.id!==record.id||
    !record.watch.ticket||record.watch.ticket!==state.ticket||!state.confirmed||state.id!==id||
    !/^\d{15,24}$/.test(id)||record.seen?.includes(id)||state.sending||state.stopping||state.failure||
    !record.saveNode||!(state.active||state.waiting))return state
  const downloadable=async()=> (await findCards(record)).some(c=>c.id===id&&c.phase.startsWith('结果可下载'))
  if(!await downloadable())return state
  check()
  status('任务卡已有视频，正核实账单是否成功 · '+id+'，不会重新生成。')
  if(!await completedBill(workflow,id,record.time,check))return state
  check()
  const current=await pending()
  if(current?.id!==record.id||current.task!==id||current.watch?.ticket!==state.ticket||
    !await downloadable())fail('视频完成证据已变化，请按任务号核对。')
  check()
  return dispatch(t,{task:'finishVideoWatch',ticket:state.ticket,id,node:record.saveNode})
}
export async function submit(item,meta,request,output,options){
  const {t,kind}=item
  const {check,status}=options
  await noPending()
  const seen=await baseline(t)
  const page=await checkSubmissionPage(t,options)
  for(const card of page?.items||[])if(!seen.includes(card.id))seen.push(card.id)
  await fresh(t)
  check()
  const record={id:crypto.randomUUID(),kind,tabId:t.tabId,from:meta.from,to:meta.to,project:meta.project,
    time:Date.now(),seen,proof:output,phase:'等待回执'}
  if(meta.shot)record.shot=meta.shot
  if(options.replaces)record.replaces=options.replaces
  const basis=options.reserveRetry&&await retryBasis(record,page,options.upstream)
  if(basis)record.anchorWorkflow=basis.workflow
  const anchor=basis?.task||(kind==='video'?options.retryAnchor:null)
  const count=usedRetries(options)
  if(count)record.retryCount=count
  if(anchor)record.firstAttempt=options.firstAttempt||record.time
  const workflow=record.shot&&options.confirmReceipt&&options.reserveRetry&&
    /^\d{15,24}$/.test(anchor)&&t.embedded&&page&&!page.hint&&
    (basis||page.items.some(c=>c.id===anchor&&c.named&&!c.other&&c.stamp))&&!page.items.some(c=>c.live)&&
    t.url.match(/^https:\/\/www\.runninghub\.cn\/workflow\/(\d{15,24})\/?(?:[?#]|$)/)?.[1]
  if(kind==='video')record.saveNode=request.videoSave
  if(kind==='video'&&meta.sourcePNG)record.sourcePNG=meta.sourcePNG
  const save=()=>chrome.storage.local.set({[ledgerKey]:record})
  await save()
  let initial,entered=false
  try{
    if(options.beforeSubmit)await options.beforeSubmit(record)
    check()
    if(options.beforeRetry)await options.beforeRetry()
    check()
    entered=true
    initial=await dispatch(t,{task:'run',expected:expectedGraph(t),...request})
  }catch(e){
    // Only a positive pre-queue signal permits rollback. Transport loss may
    // occur after platform acceptance, so never clear that pending record.
    if(!entered||e.beforeQueue){
      await archive(record,'提交前停止')
      if(options.beforeQueueStop)await options.beforeQueueStop(record)
    }
    throw e
  }
  if(!initial.ticket)fail('本次跟踪号缺失，请在平台核对任务。')
  record.watch={id:record.id,tabId:t.tabId,doc:t.doc,ticket:initial.ticket}
  if(initial.confirmed)record.task=initial.id
  else if(!initial.sending)record.phase=initial.phase
  await save()
  await watch(record,t,initial)
  let lastRead=0,card=null,observed=false,grace=0
  let billAfter=record.time+45000,finishAfter=record.time+30000
  const retry=new Error()
  let failedId
  const failed=[...(options.failedIds||[])]
  const sameFailure=state=>state.ticket===initial.ticket&&state.confirmed&&state.id===record.task&&
    !state.active&&!state.waiting&&!state.sending&&!state.stopping&&state.failure?.kind==='network'
  const absence=async(allowWait=false)=>{
    check()
    if(await unchangedQueue(t,record,anchor,page.doc,check,status,failedId,allowWait)===false)return false
    await fresh(t)
    const state=await dispatch(t,{task:'status'})
    const clear=failedId?sameFailure(state):state.ticket===initial.ticket&&!state.sending&&state.waiting&&
      !state.ambiguous&&!state.id&&!state.confirmed&&!state.active&&!state.candidates.length
    if((await pending())?.id!==record.id||!clear)fail('出现回执或跟踪变化，未自动补发。')
    check()
    return true
  }
  const verifyRetry=async()=>{
    status('正在核对同工作流任务列表和新打开的账单页，已补发 '+count+' / '+retryLimit+'。')
    if(!await absence(!!options.signal)){
      status('任务列表网络异常，30 秒后复查原页，不计入补发。')
      await delay(30000,options.signal)
      return false
    }
    const clear=await verifyBill(workflow,anchor,record.firstAttempt,check,status,failed,record.anchorWorkflow,options.signal)
    if(clear===null){
      status('账单暂不可读，30 秒后继续核对原任务，不计入补发。')
      await delay(30000,options.signal)
      return false
    }
    if(!clear)fail('账单有新任务、已计费或无法确认最新记录，未自动补发。')
    await absence()
    if(count>=retryLimit)fail('本段已达到 '+retryLimit+' 次补发上限。保留记录，请核对任务和账单。')
    await options.reserveRetry(record,count+1)
    await absence()
    if(failedId)await archive(record,'网络失败已核实')
    else await returnToPreview(record,[t])
    if(options.beforeQueueStop)await options.beforeQueueStop(record)
    return true
  }
  const poll=async()=>{
    let next=await dispatch(t,{task:'status'})
    if(options.confirmReceipt&&next.ticket===initial.ticket&&!next.confirmed&&!next.sending&&next.waiting&&
       Date.now()-lastRead>=4000){
      lastRead=Date.now()
      const page=await readTaskList(t)
      const current=(page?.items||[]).filter(c=>recentCard(c,record))
      if(page?.items.some(c=>!seen.includes(c.id)))observed=true
      card=current.length===1?current[0]:null
      if((options.onVideo||workflow)&&record.cardId&&current.some(c=>c.id!==record.cardId))
        fail('同一工作流出现多个新任务编号，请核对对应片段。')
      if(card&&record.cardId!==card.id){
        record.cardId=card.id
        await save()
      }
    }
    if(card&&!next.confirmed&&!next.sending&&next.waiting&&next.ticket===initial.ticket){
      // An active card alone is never a receipt. Require an event on this
      // ticket, the exact number and the caller's approved matching policy.
      const events=next.candidates.filter(c=>!seen.includes(c.id))
      if(events.length===1&&events[0].id===card.id){
        check()
        if(!await options.confirmReceipt(card,record))fail('未确认回执，已暂停。平台可能仍在运行，请勿重复提交。')
        check()
        const page=await readTaskList(t)
        const cards=(page?.items||[]).filter(c=>recentCard(c,record))
        const state=await dispatch(t,{task:'status'})
        const matches=state.candidates.filter(c=>!seen.includes(c.id))
        if(cards.length!==1||cards[0].id!==card.id||state.ticket!==initial.ticket||matches.length!==1||matches[0].id!==card.id||
           (await pending())?.id!==record.id)fail('回执已变化，请核对任务记录。')
        next=await dispatch(t,{task:'match',ticket:initial.ticket,id:card.id})
      }else if(card.live&&!events.length){
        next={...next,trackingCard:true,phase:card.phase+' · '+card.id+' · 等待原页回执，请勿重复提交'}
      }
    }
    // RunningHub may briefly remove the live card before inserting history.
    // Remember the first ID, but never promote a card to a confirmed receipt.
    if((options.onVideo||workflow)&&record.cardId&&next.ticket===initial.ticket&&next.waiting&&!next.confirmed&&!next.sending){
      if(next.trackingCard)grace=0
      else if(!next.candidates.length){
        grace||=Date.now()
        if(Date.now()-grace<120000)return {...next,trackingCard:true,
          phase:'已见任务 '+record.cardId+' · '+(card?card.phase:'列表暂未返回')+' · 等待执行事件，不重复提交'}
      }
    }
    if(workflow&&!card&&next.ticket===initial.ticket&&next.waiting&&!next.confirmed&&!next.sending&&
       next.candidates.length===1&&!seen.includes(next.candidates[0].id)){
      observed=true
      const id=next.candidates[0].id
      if(record.cardId&&record.cardId!==id)fail('任务卡与原页执行事件编号冲突，已暂停。')
      if(!next.ambiguous&&/^\d{15,24}$/.test(id)&&Date.now()>=billAfter){
        status('已收到执行事件，正在用账单核对 '+id+'，不会补发。')
        const match=await matchBill(workflow,anchor,record.firstAttempt,check,failed,id,record.time,record.anchorWorkflow)
        billAfter=Date.now()+120000
        check()
        if(match&&await options.confirmReceipt({id,named:true,bill:true},record)){
          const latest=await readTaskList(t,6000)
          const state=await dispatch(t,{task:'status'})
          if(!latest||latest.doc!==page.doc||latest.items.some(c=>!seen.includes(c.id)&&c.id!==id)||
            state.ticket!==initial.ticket||state.candidates.length!==1||state.candidates[0].id!==id||
            (await pending())?.id!==record.id)fail('账单核对期间任务记录变化，已暂停。')
          check()
          next=await dispatch(t,{task:'match',ticket:initial.ticket,id})
        }
      }
      if(!next.confirmed)return {...next,trackingCard:true,phase:'收到执行事件 '+id+' · 等待对应任务卡或账单，不重复提交'}
    }
    if(workflow&&!observed&&!next.ambiguous&&next.ticket===initial.ticket&&!next.confirmed&&!next.sending&&next.waiting&&!next.candidates.length){
      const left=Math.ceil((Math.max(record.time,initial.time||0)+120000-Date.now())/1000)
      if(left>0)return {...next,trackingCard:true,phase:next.phase+' · 已补发 '+count+' / '+retryLimit+'，'+left+' 秒后核对账单'}
      if(await verifyRetry())throw retry
      return {...next,trackingCard:true,phase:'等待账单恢复，先复查原页回执'}
    }
    if(record.shot&&!workflow&&!next.confirmed&&next.waiting&&!next.sending&&!next.ambiguous&&!next.trackingCard&&!next.candidates.length)
      next={...next,phase:next.phase+' 缺少可核验的上游任务或完整列表，无法安全补发。'}
    if(next.ticket===initial.ticket&&next.confirmed&&next.id&&!record.task){
      record.task=next.id
      record.phase='已收到任务编号'
      await save()
    }
    if(kind==='video'&&options.onVideo&&next.confirmed&&next.ticket===initial.ticket&&
       (next.active||next.waiting)&&Date.now()>=finishAfter){
      next=await confirmFinishedVideo(t,record,next,check,status)
      finishAfter=Date.now()+15000
    }
    return next
  }
  let done
  try{
    done=await waitForTask(initial,poll,s=>{
      status((kind==='image'?'① 图片':'视频')+' · '+s.phase+(s.confirmed?' · '+s.id:''))
    },check)
  }catch(e){
    if(e!==retry&&workflow&&/^\d{15,24}$/.test(record.task)&&!seen.includes(record.task)&&!failed.includes(record.task)){
      check()
      const state=await dispatch(t,{task:'status'}).catch(()=>null)
      if(state&&sameFailure(state)){
        failedId=record.task
        failed.push(failedId)
        const until=Date.now()+120000
        while(Date.now()<until){
          check()
          status('网络或响应失败，'+Math.ceil((until-Date.now())/1000)+' 秒后核对账单及失败任务。')
          await new Promise(ok=>setTimeout(ok,1000))
        }
        while(!await verifyRetry())check()
      }
    }
    if(e===retry||failedId){
      status('已核实无新增在途或收费任务，重新核对画布后补发 '+(count+1)+' / '+retryLimit+'。')
      await preflight(item,false,undefined,options)
      return submit(item,meta,request,output,{...options,replaces:record.id,failedIds:failed,retryCount:count+1,firstAttempt:record.firstAttempt,
        beforeRetry:()=>unchangedQueue(t,record,anchor,page.doc,check,status,failedId)})
    }
    if(!record.task&&(await pending())?.id===record.id){
      record.phase='受理待核对'
      const state=await dispatch(t,{task:'status'}).catch(()=>null)
      if(state?.ticket===initial.ticket&&!state.confirmed){
        record.phase=state.phase
        record.eventCount=state.candidates.length
      }
      await save()
    }
    throw e
  }
  record.phase='平台执行完成'
  await save()
  return {done,record}
}
// The approved source is the project PNG. Read back its exact loader name and
// revalidate the whole submission graph, including the VAE and scale edges.
export async function prepareBoard(item,file,options){
  const {t}=item
  if(!item.referenceBoard||!file||file.size>18*1024*1024)fail('请核对分镜画布及 18 MiB 以内的参考图。')
  const [load]=named(t,'LoadImage'),widget=field(load,'image')
  if(!widget?.drop||named(t,'LoadImage').length!==1)fail('分镜画布需要唯一的可上传图片节点。')
  const filename=await pngDigest(file)+'.png'
  await noPending()
  await preflight(item,false,undefined,options)
  options.check()
  if(widget.value!==filename){
    options.status('上传分镜参考图并核对文件')
    const encoded=await encode(file)
    options.check()
    const response=await uploadFrame(t,{id:load.id,name:'image',old:widget.value,filename,mime:'image/png',encoded},options)
    if(response.value!==filename)fail('分镜参考图上传文件名不一致，未提交。')
    t.snap=await fresh(t,{id:load.id,name:filename})
  }
  options.check()
  return filename
}
export async function imageStage(item,meta,options){
  const {t}=item
  const {image,positive}=await preflight(item,false,undefined,options)
  const text=value(t.snap.nodes.find(n=>n.id===positive),'text')
  const {record,done}=await submit(item,meta,{...(item.referenceBoard?{referenceBoard:true,boardName:item.boardName}:{}),single:{id:positive,hash:image.hash,text},chain:{save:image.save,proof:image.proof}},
    {width:image.width,height:image.height,save:image.save,proof:image.proof},options)
  options.check()
  return {record,file:await originalFor(t,done,image,options)}
}
export async function originalFor(t,done,image,{signal,status=()=>{},check=()=>{}}={}){
  if(!done.confirmed||!done.ticket||!done.id||done.phase!=='执行完成')fail('缺少图片完成回执。')
  let backup
  try{
    for(let attempt=0;;attempt++){
      check()
      // After a timeout, check a ready task card before spending another
      // 30 seconds on the same editor. Only the first read can start here
      // without a preceding transient failure.
      let file
      if(attempt){
        if(backup)await backup.reveal().catch(()=>{})
        file=await imageFromCard(t,done,signal,status)
        check()
      }
      if(!file){
        const result=await dispatch(t,{task:'original',ticket:done.ticket,id:done.id,node:image.save,retryPNG:true})
        check()
        if(result.encoded)file=new Blob([Uint8Array.from(atob(result.encoded),c=>c.charCodeAt(0))],{type:'image/png'})
        else if(!result.retryPNG)fail('原图返回异常，请按原任务号核对。')
        else if(!attempt){
          status('已确认图片任务 '+done.id+'，正在按编号检查任务卡原图。')
          file=await imageFromCard(t,done,signal,status)
        }else if(signal&&attempt===1){
          check()
          backup=await resultPage(t).catch(()=>null)
          if(backup)status('已在后台打开同工作流任务列表，只取回原图，不提交生成。')
        }
      }
      if(file){
        await checkOriginal(file,image)
        check()
        return file
      }
      if(!signal&&attempt>=1)fail('任务 '+done.id+' 已完成，原图暂不可读。请保留原页，点「读取原页回执与结果」，勿重新生成。')
      const seconds=[2,5,10,20][attempt]||30
      status('图片已生成 · '+done.id+'。'+seconds+' 秒后第 '+(attempt+1)+' 次取回重试，不会重新生成。')
      await delay(seconds*1000,signal)
    }
  }finally{await backup?.close().catch(()=>{})}
}
// Upload retries run only inside the long-video handoff, before submit().
// An unknown timeout or a graph change must not enter this loop.
async function uploadFrame(t,upload,options){
  if(!options.onVideo&&!options.signal)return dispatch(t,{upload})
  for(let attempt=0;;attempt++){
    options.check()
    const result=await dispatch(t,{upload:{...upload,batch:true}})
    if(!result.uploadFailed)return result
    const seconds=[3,8,15][attempt]||30
    options.status('图片上传网络异常，'+seconds+' 秒后再次交接同一张图。尚未提交生成。')
    for(let i=0;i<seconds*4;i++){
      options.check()
      await new Promise(ok=>setTimeout(ok,250))
    }
    options.check()
    await noPending()
    const snap=await reread(t)
    const current=field(snap.nodes.find(n=>n.id===upload.id),'image')?.value
    if(current===upload.filename){
      await fresh(t,{id:upload.id,name:upload.filename})
      return {value:current}
    }
    await checkFree(t)
    await checkSubmissionPage(t,options)
  }
}
export async function videoStage(item,file,meta,options,imageTask){
  const {t}=item
  await noPending()
  const {plan}=await preflight(item,!!file,undefined,options)
  let sourcePNG
  if(file){
    options.status('核对参考图并交给视频页')
    if(file.size>18*1024*1024)fail('原图超过 18 MiB，未上传。')
    const digest=await pngDigest(file),encoded=await encode(file)
    await withHandoff(t,async prior=>{
      if(prior)fail('已存在手动交接，请先核对。')
      await transferOriginal({video:t,plan,digest,encoded,check:options.check,
        read:name=>fresh(t,name?{id:plan.load,name}:null),
        upload:upload=>uploadFrame(t,upload,options),
        write:change=>execute(t,[change],false,null,expectedGraph(t))})
    })
    // Only retain the verified file digest and an explicitly linked task.
    // The same file can be produced by several different image requests.
    sourcePNG={digest}
    if(typeof imageTask==='string'&&/^[\w.:-]{1,180}$/.test(imageTask))sourcePNG.task=imageTask
  }
  const {guard}=await preflight(item,false,undefined,options)
  const {record,done}=await submit(item,{...meta,sourcePNG},guard,null,options)
  await archive(record,'视频完成')
  if(options.onVideo)await options.onVideo(record,()=>videoFile(t,done,plan.save,{...options,continuous:true}))
  return record
}
export async function recoverVideo(item,record){
  const {t}=item
  if(!record.task||!record.to||record.to!==handoffKey(t))fail('请切回生成该段的原工作流。')
  await noPending()
  await fresh(t)
  const state=await dispatch(t,{task:'status'})
  if(!state.confirmed||!state.ticket||state.id!==record.task||state.waiting||state.active||state.phase!=='执行完成')
    fail('原页已更换或没有该任务的完成回执。请按任务编号导入视频。')
  const node=videoPlan(t.snap.nodes).save
  if(record.saveNode!=null&&record.saveNode!==node)fail('视频保存节点已变化，请核实后手动导入。')
  return videoFile(t,state,node)
}
