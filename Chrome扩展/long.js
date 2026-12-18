import {defaultMode,suggestedCast,characterRule,pinRule,fixedRows,firstImage,startImage,imageTask,orderedFiles,boardPNG} from './character.js'
import {writerStage} from './writer.js'
import {conversation,remember,reply,sensitive} from './conversations.js'
import {prepare,secret,bestRoute,storySpec,routeMatch,referenceStory} from './director.js'
import {prepareBoard,syncNextShot,changesFor,checkVideoPrompt,scan,inspectRoute,preflight,noPending,imageStage,videoStage,recoverVideo,writePlan,fail} from './engine.js'
import {locked,archive,pending,forcedResult,retryLimit,usedRetries} from './recovery.js'
import {download,saveLong,allItems,removeItem} from './library.js'
import {pngDigest} from './media.js'
import {sample,tailFrame,compose} from './film.js'
import {fullPicker,pageInfo} from './picker.js'

const $=id=>document.getElementById(id)
const hasCast=mode=>['character','reference'].includes(mode)
const modes={reference:'参考分镜',character:'人物一致性优先',continuous:'连续拍摄',story:'智能分镜',mixed:'混合模式'}
const labels={anchor:'第一镜人物图',board:'本段分镜图',ref:'原始参考图',tail:'上一段尾帧',fresh:'重新出图'}
const status={waiting:'待制作',image:'图片回执待核对',video:'视频回执待核对',missing:'待导入短片',done:'已完成',ready:'已备图'}
export function splitDuration(n,idea,mode){
  if(!Number.isInteger(n)||n<1||n>600)fail('总时长请填 1 至 600 的整数。')
  if(hasCast(mode)&&idea){
    const {count,per}=storySpec(idea)
    if(count||per){
      const k=count||Math.ceil(n/per)
      if(!Number.isInteger(k)||k<1||k>60||n<k||n>10*k||per&&(!count&&per>10||count&&count*per!==n))
        fail('请核对人物分镜数量与总时长。最多 60 镜，每镜 1 至 10 秒。')
      return Array.from({length:k},(_,i)=>!count&&per?Math.min(per,n-i*per):Math.floor(n/k)+Number(i<n%k))
    }
  }
  if(mode==='reference'){
    const k=Math.min(60,Math.ceil(n/5))
    return Array.from({length:k},(_,i)=>Math.floor(n/k)+Number(i<n%k))
  }
  return Array.from({length:Math.ceil(n/10)},(_,i)=>Math.min(10,n-i*10))
}
// All sources (reference, previous frame or freshly generated still) need
// the scene as well as camera motion. Earlier local drafts embedded both.
export function shotPrompt(shot){
  const scene=shot.scene?.trim()||'',motion=shot.motion?.trim()||''
  if(!scene||motion===scene||motion.startsWith(scene+'，')||motion.startsWith(scene+'。'))return motion
  const goal=scene.replace(/[，。；,;]+$/,'')
  return goal+'。'+motion
}
export function longDraft(idea,seconds,mode,ref,ai=[]){
  const parts=splitDuration(seconds,idea,mode)
  const copy=storySpec(idea).copy
  const script=copy||idea.replace(/(?:制作|生成|做)?\s*\d+\s*(?:秒|分钟)(?:的)?/g,'').replace(/(?:16:9|9:16|1:1|720p|480p|参考图|视频|短片)/gi,'').replace(/[，,]{2,}/g,'，').replace(/^[，,。\s]+|[，,。\s]+$/g,'')||'保持原场景'
  const lines=script.split(/[。；\n]+/).map(x=>x.trim()).filter(Boolean)
  const verbs=['交代环境，缓慢推近','平稳跟随主体，保持光线和动作连贯','侧向平移，突出细节','缓慢拉远，保留自然余韵']
  if(ai.length&&ai.length!==parts.length)fail('分镜数量不符，请按计划镜数重新规划。')
  return parts.map((seconds,i)=>{
    const scene=ai[i]?.scene||(lines.length<parts.length?lines[Math.floor(i*lines.length/parts.length)]:
      lines.slice(Math.floor(i*lines.length/parts.length),Math.floor((i+1)*lines.length/parts.length)).join('。'))||script
    const cut=mode==='story'||mode==='mixed'&&(i%3===0||/转场|换景|切换场景/.test(scene))
    const source=mode==='reference'?'fresh':i===0?(ref?'ref':'fresh'):mode==='character'?(ref?'ref':'anchor'):cut?'fresh':'tail'
    const direction=verbs[i===0?0:i===parts.length-1?3:1+(i-1)%2]
    const motion=ai[i]?.motion||direction
    const caption=ai[i]?.caption||(copy&&lines.length===parts.length?scene:'')
    return {scene,motion,seconds,source,caption:caption.slice(0,51),state:'waiting'}
  })
}
const todo=s=>['waiting','ready'].includes(s.state)
const needsImage=s=>s.source==='fresh'&&!s.png
export function estimate(shots,pic,sec,standard=false){
  const work=shots.filter(todo)
  const images=work.filter(needsImage).length+Number(standard)
  const seconds=work.reduce((n,s)=>n+s.seconds,0)
  const amount=(!images||pic!=='')&&(!seconds||sec!=='')?images*Number(pic)+seconds*Number(sec):null
  return {images,videos:work.length,seconds,amount}
}
function subtitles(shots){
  const stamp=n=>new Date(n*1000).toISOString().slice(11,19)+',000'
  let t=0,count=0
  return shots.map(s=>{
    const start=t;t+=s.seconds
    return s.caption?[++count,stamp(start)+' --> '+stamp(t),s.caption,''].join('\n'):''
  }).filter(Boolean).join('\n')
}

export function longEditor({act,el,button,page,say,askUser,aiDraft,holdNote,resolvePrior,previewOnly,home,displayReceipt}){
  let writePrompts,project,targets={},paused=false,stop=false,editor,url='',refURL=''
  let stage='',holding=false,joined=0,reading
  const active=()=>!$('longControls').hidden
  function progress(label){
    stage=label
    const total=project.shots.length,done=updateCount()
    const current=stop?'正在停止':holding?'已暂停，点「继续」恢复':paused?'当前步骤结束后暂停':stage
    if($('longStage').textContent!==current)$('longStage').textContent=current
    $('longCount').textContent=(editor?'已拼接 '+joined:'已完成 '+done)+' / '+total+' 段'
    $('longMeter').max=total;$('longMeter').value=editor?joined:done
    $('longMeter').setAttribute('aria-label',editor?'已拼接的分段':'已核实的短片')
  }
  function updateCount(){
    const total=project.shots.length,done=project.shots.filter(s=>s.state==='done'&&s.file).length
    $('longProgress').max=total;$('longProgress').value=done
    $('longInfo').textContent=modes[project.mode]+' · '+project.seconds+' 秒 · '+project.ratio+' · '+project.quality+' · 完成 '+done+' / '+total+' 段'
    return done
  }
  function running(on){
    $('longControls').hidden=!on
    if(on){
      joined=0
      stop=paused=holding=false
      $('longPause').hidden=!!editor
      $('longPause').textContent='暂停后续'
      $('longStop').disabled=false
      $('longStop').textContent=editor?'停止合成':'停止后续'
      progress(editor?'本机合成中':'正在核对画布')
      say(editor?'请保持页面在前台。':'请保持侧栏打开，无需再次确认。')
    }
    budget()
  }
  const check=()=>{if(stop)fail('已停止后续操作，已提交的任务请核对回执。')}
  const next=async()=>{
    if(paused){
      holding=true;progress(stage);say('后续步骤已暂停。')
      while(paused&&!stop)await new Promise(r=>setTimeout(r,300))
      holding=false
    }
    check()
  }
  $('longStop').onclick=()=>{
    stop=true;editor?.abort();reading?.abort();progress(stage)
    $('longPause').hidden=true;$('longStop').disabled=true
    say(editor?'正在停止本机合成。':'不会撤回已提交的任务。')
  }
  $('longPause').onclick=()=>{
    paused=!paused
    $('longPause').textContent=paused?'继续':'暂停后续'
    if(!paused)holding=false
    progress(stage)
  }
  $('longJump').onclick=()=>{
    $('longReview').focus({preventScroll:true})
    $('longReview').scrollIntoView({block:'end'})
  }
  function clearMovie(){
    if(url)URL.revokeObjectURL(url)
    url=''
    $('longMovie').hidden=true
    $('longCanvas').hidden=true
    $('longResult').replaceChildren()
  }
  function hint(){
    const n=+$('totalSeconds').value
    const mode=$('longMode').value
    $('characterSetup').hidden=!hasCast(mode)
    if(!project.ref)$('longSource').textContent=mode==='reference'?
      '未带图。确认生成后，图像全能先生成 1 张人物标准图，分镜画布再逐镜重绘，最后由视频画布生成各段。也可返回首页添加已有合照。':
      '未带入图片，可在拆分后导入分镜图，或由文生图画布生成首图。'
    $('openBoard').hidden=mode!=='reference'
    let count
    try{count=splitDuration(n,$('longIdea').value,mode).length}catch(e){$('longHint').textContent=e.message;return}
    $('longHint').textContent=count+' 段，每段最多 10 秒。'+
      ({reference:'每段先用同一参考图重绘一张分镜，再交给视频画布。请打开「AI影视分镜出图-智驾参考版」。参考图按画幅居中裁切，单人原图不能锁定多人，建议使用合照并分别描述服装。',character:'每段用同一张原图或第一镜图片，减少人物变样。动作和背景可能重置，换景可导入不同分镜图。',continuous:'按裁切点提取尾帧，无法保证人物全程一致。',story:'逐镜独立出图，首镜优先使用参考图。',mixed:'默认每三段换景，拆分后可逐段调整。'})[mode]
  }
  $('longIdea').oninput=$('totalSeconds').oninput=$('longMode').onchange=hint
  for(const b of $('longPresets').children)b.onclick=()=>{$('totalSeconds').value=b.textContent;hint()}
  // Blur, preview and receipt updates may overlap. Keep revision writes in order.
  let writing=Promise.resolve()
  function save(){
    const current=project
    const next=writing.then(()=>persist(current))
    writing=next.catch(()=>{})
    return next
  }
  async function persist(project){
    if(sensitive(project.character||'')||sensitive(project.idea||'')||sensitive(project.title||'')||project.shots.some(s=>sensitive([s.scene,s.motion,s.caption])))fail('请先移除密钥或令牌。')
    project.time=Date.now()
    if(project.type==='chat')await remember(project)
    else await saveLong(project)
  }
  function showReference(){
    if(refURL)URL.revokeObjectURL(refURL)
    const image=$('longReference')
    image.hidden=!project.ref
    if(project.ref)image.src=refURL=URL.createObjectURL(project.ref)
    else image.removeAttribute('src')
    $('downloadStandard').hidden=!(project.mode==='reference'&&project.ref&&project.refTask)
    $('downloadStandard').onclick=()=>download(project.ref,'cast-reference.png')
  }
  $('longBack').onclick=act(async()=>{
    if(project.shots.length){
      try{await save()}
      catch(e){if(!await askUser('无法保存当前更改',e.message+' 仍然返回首页吗？','放弃未保存更改'))return}
    }
    if(refURL)URL.revokeObjectURL(refURL)
    clearMovie()
    home()
  })
  function setup(idea,values,reference,task,destination,existing){
    clearMovie()
    project=existing||conversation(idea,$('brain').value,{setup:true,ref:reference,refTask:task,shots:[],destinations:destination?{video:destination}:{},auto:true})
    targets={}
    page('long')
    $('longSetup').hidden=false;$('longPlan').hidden=true
    $('longIdea').value=idea
    $('longTitle').value='长视频 '+new Date().toLocaleString()
    const useBoard=referenceStory(idea,reference)
    $('totalSeconds').value=values.seconds>10||useBoard&&values.seconds?values.seconds:60
    $('longMode').value=useBoard?'reference':defaultMode(idea)
    $('characterText').value=existing?.character??values.character??(useBoard&&!reference?suggestedCast(idea):'')
    $('longRatio').value=values.ratio||'16:9'
    $('longQuality').value=values.quality||'720P'
    $('longSource').textContent=reference?'已带入参考图。拆分后自动匹配画布，确认生成后才上传图片。':'未带入图片，可在拆分后导入分镜图，或由文生图画布生成首图。'
    if(existing){
      $('longMode').value=existing.mode
      $('longTitle').value=existing.title
      $('totalSeconds').value=existing.seconds
    }
    showReference();hint();say('先选总时长和拍摄方式，再拆分镜头。')
  }
  async function saveDraft(){
    if(!project||$('long').hidden)return
    if(project.type==='chat'){
      const idea=$('longIdea').value.trim()
      if(!idea)return
      Object.assign(project,{goal:idea,character:hasCast($('longMode').value)?$('characterText').value.trim():'',seconds:$('totalSeconds').value,mode:$('longMode').value,
        title:$('longTitle').value.trim(),ratio:$('longRatio').value,quality:$('longQuality').value})
    }
    await save()
  }
  $('longBody').addEventListener('change',e=>{
    if(e.target.type!=='file'&&!e.target.disabled)saveDraft().catch(e=>say(e.message,true))
  })
  async function plan(ai){
    project.brain=ai?'ai':'local'
    delete project.error
    await saveDraft()
    try{await build(ai)}
    catch(e){
      if(project.type==='chat'&&project.rev){
        project.error=reply(e.message)
        await saveDraft()
      }
      throw e
    }
  }
  async function build(ai){
    const idea=$('longIdea').value.trim(),seconds=+$('totalSeconds').value,mode=$('longMode').value
    const parts=splitDuration(seconds,idea,mode)
    if(!idea||secret(idea))fail('请填写拍摄要求，移除密钥或令牌。')
    const shots=[]
    const brief=characterRule(project)+(mode==='reference'?'每个镜头单独重绘。若有多人，先固定每人编号、发型、标志服装和颜色，逐镜重复出场者的对应特征。首镜交代各人造型。':'')+(storySpec(idea).copy||idea.replace(/\d+\s*(?:秒|分钟)/g,''))
    if(ai){
      for(let offset=0;offset<parts.length;offset+=12){
        const durations=parts.slice(offset,offset+12)
        const result=await aiDraft(brief+'\n全片 '+seconds+' 秒，共 '+parts.length+' 镜。'+modes[mode]+'。只输出第 '+(offset+1)+' 至 '+(offset+durations.length)+' 镜，共 '+durations.length+' 镜。各镜秒数 '+durations.join('、')+'。保持主体一致，每镜提供画面、运镜及简短字幕。'+(offset?'前镜画面 '+shots.at(-1).scene:''),[],'story')
        if(!result)return
        if(result.shots.length!==durations.length)fail('返回镜数不符，未提交生成。可改用本地拆分。')
        shots.push(...result.shots)
      }
    }
    Object.assign(project,{type:'long',idea,seconds,mode,title:$('longTitle').value.trim()||'长视频',ratio:$('longRatio').value,quality:$('longQuality').value,
      shots:longDraft(idea,seconds,mode,project.ref,shots),pic:'',sec:''})
    delete project.setup
    delete project.goal
    await save()
    await open(project)
  }
  $('longBuild').onclick=act(()=>plan(false))
  $('longAI').onclick=act(()=>plan(true))
  $('longRedraft').onclick=act(async()=>{
    if(!await askUser('另建一个计划？','当前镜头和进度保存在本机，新计划单独制作。','保存并另建'))return
    await save()
    const prior=project
    setup(prior.idea,prior,prior.ref,prior.refTask,prior.destinations.video)
    $('longMode').value=prior.mode;hint();await saveDraft()
  })
  $('longSave').onclick=act(async()=>{await save();say('已保存，重新打开「我的作品」可以继续。')})
  for(const [id,key] of [['longPicPrice','pic'],['longSecPrice','sec']]){
    $(id).oninput=()=>{project[key]=$(id).value;budget()}
  }
  $('longVoice').onchange=act(async e=>{
    const file=e.target.files[0];e.target.value=''
    if(!file)return
    project.voice=file;clearMovie();budget();await save()
  })
  $('longMute').onclick=act(async()=>{delete project.voice;clearMovie();budget();await save()})
  $('longAuto').onchange=()=>{project.auto=$('longAuto').checked}
  $('longSrt').onclick=act(()=>{
    const data=subtitles(project.shots)
    if(!data)fail('请先在镜头中填写字幕。')
    download(new Blob([data],{type:'text/plain;charset=utf-8'}),'subtitles.srt')
  })
  const input=(s,kind)=>kind==='image'?{scene:s.scene,ratio:project.ratio}:
    {motion:shotPrompt(s),seconds:s.seconds,ratio:project.ratio,quality:project.quality}
  function step(target,s,optimized){
    const values=input(s,target.kind)
    if(optimized){
      if(target.kind==='image')values.scene=optimized.image
      else values.motion=optimized.video
    }
    return {...target,changes:changesFor(target,values)}
  }
  const requestFor=(s,picture)=>{
    const index=project.shots.indexOf(s)+1
    const where=project.mode==='reference'?'全片 '+project.shots.length+' 镜中的第 '+index+' 镜。仅呈现本镜的单一时刻。':''
    return {id:String(index),seconds:s.seconds,
      ...(picture?{image:pinRule(project,where+s.scene)}:{}),video:pinRule(project,where+shotPrompt(s))}
  }
  const needsStandard=work=>project.mode==='reference'&&!project.ref&&work.some(needsImage)
  const standardPrompt=()=>pinRule(project,'人物标准图，单张完整的全身定妆合照。所有角色并排站立，面部清晰，各自发型和服装配色明显不同，人物互不遮挡，简洁中性背景，无文字、无分格。只提取以下故事的人物外观，不描绘比赛、动作、天气或场景变化。'+project.idea)
  function acceptStandard(item,s,file,task){
    item.ref=file
    item.refTask=task
    delete s.standard
    delete s.receipt
    s.state='waiting'
    showReference()
  }
  let routeRows=[]
  function watchRoutes(){
    if(!project||$('long').hidden||$('longPlan').hidden||active()||allDone()||project.shots.some(unresolved))return []
    return routeRows.map(row=>({dest:project.destinations[row.key],item:targets[row.key],choices:row.choices}))
  }
  async function routes(){
    const container=$('longRoutes')
    container.replaceChildren();targets={};routeRows=[];$('longWriter').textContent=''
    const work=project.shots.filter(todo)
    if(!work.length){budget();say(allDone()?'全部短片已就绪，可在本机合成。':$('longGuide').textContent);return}
    say('正在核对已打开的画布…')
    const {live,unread}=await scan()
    const receipt=await pending()
    writePrompts=writerStage('longWriter',live,say)
    const {preferred}=await chrome.storage.local.get('preferred')
    const stages=prepare(live,work.some(needsImage)?'both':'video',preferred,true,project.mode==='reference',work[0].seconds)
    if(needsStandard(work)){
      const [standard]=prepare(live,'image',preferred)
      stages.unshift({...standard,kind:'standard'})
    }
    for(const stage of stages){
      const dest=project.destinations[stage.kind]
      for(const c of stage.choices){
        if(c.why.length)continue
        try{
          if(stage.kind==='standard')step(c,{scene:standardPrompt()})
          else for(const s of work)if(c.kind==='video'||needsImage(s))step(c,s)
          await inspectRoute(c,true,receipt)
        }catch(e){c.why.push(e.message)}
      }
      if(dest){
        stage.match=routeMatch(stage.choices,dest)
        if(stage.match.index>=0)stage.choices[stage.match.index].rank-=1000
      }
    }
    const suggested=bestRoute(stages.slice(-2))
    if(stages.length===3){
      const first=stages[0].choices.filter(c=>!c.why.length&&suggested.length&&
        !suggested.some(x=>x.key===c.key)&&new URL(c.t.url).origin===new URL(suggested[0].t.url).origin)
      suggested.unshift(first.sort((a,b)=>a.rank-b.rank)[0])
    }
    for(const [i,stage] of stages.entries()){
      const key=stage.kind,dest=project.destinations[key]
      const label=key==='standard'?'人物标准图':key==='video'?'图生视频':project.mode==='reference'?'参考分镜':'文生图'
      const wrap=el('div',container)
      el('label',wrap,label)
      const select=el('select',wrap)
      select.setAttribute('aria-label','长视频'+label)
      select.add(new Option('请选择可用画布',''))
      stage.choices.forEach((c,j)=>select.add(new Option(c.t.label,j)))
      const selected=dest?stage.match.index:stage.choices.indexOf(suggested[i]||stage.choices.find(c=>!c.why.length)||stage.choices[0])
      select.value=selected<0?'':String(selected)
      const note=el('p',wrap)
      const row={key,label,wrap,note,choices:stage.choices,notice:stage.match?.notice}
      routeRows.push(row)
      const choose=event=>{
        const item=select.value===''?null:stage.choices[+select.value]
        if(event)row.notice=''
        targets[key]=item
        note.textContent=!item?(stage.match?.warning||'请打开可用的'+label+'工作流并刷新。'):item.why.join(' ')||(item.deferred?'待核对任务所在画布，仅检查了节点和参数。':'画布读取检查通过')
        if(!item&&!stage.choices.some(c=>c.key===dest?.key)){
          const board=key==='image'&&project.mode==='reference'
          const waiting=unread.find(t=>dest?t.key===dest.key:board&&t.label.includes('智驾参考版'))
          if(waiting)note.textContent=waiting.label+' · '+waiting.message
          else if(board&&!dest)note.textContent='请从「选分镜工作流」打开智驾参考版，等节点显示后点「刷新画布」。'
        }
        if(key==='video'&&item&&!item.why.length&&item.t.snap.nodes.find(n=>n.id===item.focus)?.fields.find(f=>f.name==='seconds')?.value>10)
          note.textContent='原画布填入了整片时长。确认后将改用每镜秒数，提交前再次核对。'
        if(row.notice)note.textContent=row.notice+'。'+note.textContent
        note.className=!item||item.why.length?'error':''
        if(item&&!item.why.length)project.destinations[key]={key:item.key,tabId:item.t.tabId}
        budget()
      }
      select.onchange=choose;choose()
      fullPicker(select,{title:label,describe:o=>{
        const c=stage.choices[+o.value]
        const info=pageInfo(c.t)
        return {...info,group:c.key,detail:info.detail+(c.why.length?' · 待检查':c.deferred?' · 待核对':' · 可用')}
      }})
    }
    say($('longStart').disabled?$('longGuide').textContent:'核对分段后，到末尾查看费用和预览。')
  }
  $('longScan').onclick=$('longRescan').onclick=act(routes)
  const blockedRoute=work=>routeRows.find(({key})=>
    (!work||key==='video'||(key==='standard'?needsStandard(work):work.some(needsImage)))&&
    (!targets[key]||targets[key].why.length))
  $('longPick').onclick=()=>{
    const picker=blockedRoute()?.wrap.querySelector('.fullPicker')
    if(!picker)return
    picker.open=true
    picker.querySelector('summary').focus({preventScroll:true})
    picker.scrollIntoView({block:'center'})
  }
  $('longProbe').onclick=act(async()=>{
    const item=targets.video,s=project.shots.find(todo)
    if(!item||item.why.length||!s?.motion.trim())fail('请核对视频画布和待制作分段的运镜。')
    await noPending()
    const written=await writePrompts([requestFor(s,false)])
    if(!written)return
    const change=step(item,s,fixedRows(project,written.rows)[0]).changes.find(c=>c.name==='prompt')
    if(!change)fail('提示词与画布一致，无需试写。')
    const title='试写第 '+(project.shots.indexOf(s)+1)+' 段提示词？'
    if(!await askUser(title,item.t.label+' · #'+change.id+'\n仅临时修改提示词，检查实际提交内容后还原。网页可能自动保存。试写时不会上传图片、再次调用模型或提交生成。\n\n'+change.value,'试写并还原'))return
    say('正在核对编辑框与提交值，完成后还原…')
    await written.verify()
    await locked(()=>checkVideoPrompt(item,change))
    say('试写通过，已核对并恢复原提示词。未上传或提交生成。')
  })

  const unresolved=s=>!todo(s)&&s.state!=='done'
  const allDone=()=>project.shots.every(s=>s.state==='done'&&s.file)
  function cost(list){
    const standard=needsStandard(list.filter(todo))
    const {images,videos,amount}=estimate(list,project.pic,project.sec,standard)
    return '剩余计划 '+(images+videos)+' 次生成（'+images+' 图、'+videos+' 视频，不含补发）。'+
      (standard?'含 1 张人物标准图和 '+(images-1)+' 张分镜图。':'')+(amount===null?'可填单价估算，实际以平台账单为准。':'约 '+amount.toFixed(2)+' 积分，以账单为准。')
  }
  const editableShots=()=>project.shots.filter(s=>s.state==='waiting')
  const numberOf=s=>project.shots.indexOf(s)+1
  function castStatus(){
    const waiting=editableShots()
    const fixed=hasCast(project.mode)
    $('castBoard').hidden=!project.ref||project.mode==='reference'||!waiting.some(s=>s.source!=='board')
    const boards=waiting.filter(s=>s.source==='board').length
    $('castEdit').hidden=!fixed
    $('castTitle').textContent=fixed?'人物参考与分镜首帧':'人物与分镜首帧'
    $('castHint').textContent=needsStandard(waiting)?'先生成一张共用人物标准图，随后逐镜重绘。可在下方固定每个人的发型与服装。':project.mode==='reference'?'同一原图逐镜重绘。选择「重新出图」的镜头会先生成分镜图，已导入的分镜图直接交给视频画布。':fixed?'每镜保留同一人物描述。优先使用各段选定的分镜图。沿用同一张图时，构图与动作可能重新开始。':'只调整未拍镜头，已完成、已备图和待核对的镜头保持原样。'
    $('castCount').textContent=waiting.length?'待拍 '+waiting.length+' 段，已选分镜图 '+boards+' 张。按文件名数字顺序导入，单张替换请展开对应镜头。':'当前没有可换图的待拍镜头。'
    $('castImport').hidden=$('castExport').hidden=!waiting.length
    $('castApply').hidden=!waiting.length||fixed
    $('castCompare').hidden=!project.shots.some(s=>s.file)
  }
  $('castText').oninput=()=>{project.character=$('castText').value.trim()}
  async function withPictures(answer,items){
    if(!items.length)return answer
    const grid=document.createElement('div')
    grid.className='castPair'
    $('details').prepend(grid)
    const urls=[]
    try{
      for(const {label,file,url} of items){
        const figure=el('figure',grid)
        const img=el('img',figure)
        img.alt=label;img.tabIndex=0;img.loading='lazy'
        if(file){img.src=URL.createObjectURL(file);urls.push(img.src)}
        else img.src=url
        img.onclick=()=>figure.classList.toggle('large')
        img.onkeydown=e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();img.click()}}
        el('figcaption',figure,label)
      }
      return await answer
    }finally{grid.remove();for(const url of urls)URL.revokeObjectURL(url)}
  }
  async function commitCast(changes){
    // Keep the current local project intact if storage is full or another
    // sidebar updated the revision during review.
    await writing
    const prior=project
    project={...prior,...changes}
    try{await save()}catch(e){project=prior;throw e}
    draw();await routes()
  }
  $('castBoard').onclick=act(async()=>{
    const list=editableShots().filter(s=>s.source!=='board')
    if(!project.ref||!list.length)return
    if(!await askUser('待拍段改用参考分镜？','为 '+list.length+' 段增加逐镜重绘步骤，先出图再生成视频。保留已备图、已完成、待核对及导入的分镜。此处只更新本机计划。','修改计划'))return
    const shots=project.shots.map(s=>list.includes(s)?{...s,source:'fresh'}:s)
    const destinations={...project.destinations}
    delete destinations.image
    await commitCast({mode:'reference',shots,destinations})
  })
  $('castApply').onclick=act(async()=>{
    const list=editableShots().filter(s=>s.source!=='board')
    if(!await askUser('切换到人物一致性优先？','将为 '+list.length+' 个待拍镜头使用同一张人物图。保留分镜图、已备图和已完成的短片。姿势和背景可能重新开始。不会提交生成。','应用到待拍段'))return
    const shots=project.shots.map((s,i)=>list.includes(s)?{...s,source:project.ref?'ref':i?'anchor':'fresh'}:s)
    await commitCast({mode:'character',shots})
    $('castText').focus()
  })
  async function importBoards(input,work){
    const chosen=Array.from(input.files);input.value=''
    if(!chosen.length)return
    const files=orderedFiles(chosen,work.length)
    const replacements=new Map(),seen=new Map(),pictures=[],ratio=project.ratio.split(':').map(Number)
    let bytes=0
    if(project.ref)pictures.push({file:project.ref,label:'人物原图'})
    for(const [i,s] of work.entries()){
      if(s.state!=='waiting'||!numberOf(s))fail('镜头状态已变化，请重新选择。')
      const {png,width,height}=await boardPNG(files[i])
      bytes+=png.size
      if(bytes>128*1024*1024)fail('分镜图转换后合计超过 128 MiB，请逐段导入。')
      let warning=Math.abs(width/height/(ratio[0]/ratio[1])-1)>.06?' · 画幅不同':''
      const hash=await pngDigest(png)
      if(seen.has(hash))warning+=' · 与第 '+seen.get(hash)+' 段相同'
      else seen.set(hash,numberOf(s))
      pictures.push({file:png,label:'第 '+numberOf(s)+' 段 · '+files[i].name+warning})
      replacements.set(s,{...s,board:png,source:'board'})
    }
    const answer=askUser('核对 '+work.length+' 张分镜图','点击图片放大，对照人物和顺序。仅在本机保存，确认视频生成后才上传各段所选首帧。','采用这些首帧')
    if(!await withPictures(answer,pictures))return
    await commitCast({shots:project.shots.map(s=>replacements.get(s)||s)})
    say('已保存 '+work.length+' 张分镜首帧。可展开对应镜头替换。')
  }
  $('castFiles').onchange=act(e=>importBoards(e.target,editableShots()))
  $('castExport').onclick=act(async()=>{
    const work=editableShots()
    if(!work.length)return
    if(work.some(s=>!s.scene.trim()))fail('请补全画面描述后再导出分镜词。')
    await save()
    const written=await writePrompts(work.map(s=>({id:String(numberOf(s)),image:pinRule(project,s.scene)})))
    if(!written)return
    const lines=fixedRows(project,written.rows).map(row=>row.image.replace(/[\r\n]+/g,' '))
    if(!await askUser('核对分镜出图提示词',work.map((s,i)=>'第 '+numberOf(s)+' 段 · '+lines[i]).join('\n\n')+'\n\n导出的文本每行一镜。请在分镜工作流选择同一张人物原图。','下载分镜词')){say('已取消导出，未提交生成。');return}
    await written.verify()
    download(new Blob([lines.join('\n')],{type:'text/plain;charset=utf-8'}),'storyboard-'+Date.now()+'.txt')
    say('分镜词已导出。请核对分镜工作流的参考图和镜头数量，出图后按顺序导入。')
  })
  $('castCompare').onclick=act(async()=>{
    const list=project.shots.filter(s=>s.file)
    const pictures=[]
    const ref=firstImage(project)
    if(ref)pictures.push({file:ref,label:'人物参考'})
    for(const s of list){
      say('正在本机抽帧 · 第 '+numberOf(s)+' 段')
      const frames=await sample(s.file,3)
      for(const frame of frames.frames)pictures.push({url:frame.url,label:'第 '+numberOf(s)+' 段 · '+frame.time+' 秒'})
    }
    await withPictures(askUser('人物外观对照','每段抽取三个时刻。点击放大，检查五官、发型、服装与配饰。仅供人工复核。','完成'),pictures)
    say('已在本机核对画面，未上传或提交。')
  })
  function issue(work){
    if(!work.length)return '没有待执行镜头。'
    if([project.pic,project.sec].some(x=>x!==''&&(!Number.isFinite(+x)||+x<0)))return '请检查估算单价。'
    const blocked=blockedRoute(work)
    if(blocked)return blocked.label+' · '+blocked.note.textContent
    const {image,video}=targets
    if(!video||video.why.length)return video?.why[0]||'请检查图生视频画布。'
    if(work.some(needsImage)){
      if(!image||image.why.length)return image?.why[0]||(project.mode==='reference'?'请打开「AI影视分镜出图-智驾参考版」并刷新画布。原版的轩轩循环节点不参与执行。':'请检查文生图画布。')
      if(needsStandard(work)){
        const {standard}=targets
        if(!standard||standard.why.length)return standard?.why[0]||'请打开图像全能等文生图画布生成标准图，再点刷新画布。'
        if([image.key,video.key].includes(standard.key)||new URL(standard.t.url).origin!==new URL(image.t.url).origin)
          return '标准图、分镜与视频需要同一站点的三个不同画布。'
      }
      if(image.key===video.key||new URL(image.t.url).origin!==new URL(video.t.url).origin)return '请选同一站点的两个不同画布。'
    }
    for(const s of work){
      const i=project.shots.indexOf(s)
      if(!s.motion.trim()||!s.scene.trim())return '请补全第 '+(i+1)+' 段的画面与运镜。'
      if(s.source==='board'&&!s.board)return '第 '+(i+1)+' 段缺少分镜图。'
      if(s.source==='anchor'&&(!i||!firstImage(project)&&!(work.includes(project.shots[0])&&needsImage(project.shots[0]))))
        return '请先制作第一镜或导入分镜图，再单独预览第 '+(i+1)+' 段。'
      if(s.source==='ref'&&!project.ref)return '请先添加参考图。'
      if(s.source==='tail'&&!project.shots[i-1]?.file&&!work.includes(project.shots[i-1]))return '第 '+(i+1)+' 段需要上一段视频。'
    }
    return ''
  }
  function budget(){
    const shots=project.shots,finished=updateCount()
    $('longName').textContent=project.title
    const waiting=shots.findIndex(unresolved)
    const missing=shots[waiting]?.state==='missing'
    const message=waiting>=0&&shots[waiting].standard?'人物标准图任务尚未核实，请先核对原图与账单。':waiting>=0?'第 '+(waiting+1)+' 段'+(missing?'缺少短片。先取回或导入，避免重复生成。':'的任务尚未核实，后续已暂停。请核对提交时间和账单。'):allDone()?'':issue(shots.filter(todo))
    const done=allDone(),busy=active()
    castStatus()
    const scope=finished?'剩余 '+(shots.length-finished)+' 段':'全部 '+shots.length+' 段'
    const held=holdNote()
    const notices=routeRows.filter(r=>r.notice).map(r=>r.label+' '+r.notice)
    $('longReconnect').hidden=done||waiting>=0||!notices.length
    $('longReconnect').textContent=notices.join('。')
    $('longRepair').hidden=done||waiting>=0||!blockedRoute()
    $('longReview').hidden=busy
    $('longReviewTitle').textContent=done?'全部短片已就绪':message?'需要处理':held?'整片预览 · '+project.seconds+' 秒':'整片确认 · '+project.seconds+' 秒'
    $('longCheckPrior').hidden=busy||done||waiting>=0||!held
    $('longProbe').hidden=!!held||busy||done||waiting>=0||!targets.video||!!targets.video.why.length
    $('longBill').hidden=done||waiting>=0
    $('longBill').textContent=cost(shots)
    $('longAutoLabel').hidden=done
    $('longGuide').className=message?'error':''
    $('longGuide').textContent=done?'本机合成不消耗生成积分。合成时请保持页面在前台。':
      message||held||'预览不扣 RunningHub 积分。点「确认生成」才会提交。'
    $('longResolve').hidden=busy||waiting<0
    $('longResolve').textContent=shots[waiting]?.standard?'核对标准图回执':waiting<0?'核对本段':(missing?'处理第 ':'核对第 ')+(waiting+1)+(missing?' 段短片':' 段回执')
    $('longStart').hidden=busy||done||waiting>=0
    $('longStart').disabled=busy||!!message||done
    $('longStart').textContent=(held?'优化并预览':'预览并确认')+scope
    $('longCompose').hidden=$('longCompose').disabled=busy||!done
    $('longVoiceName').textContent=project.voice?.name||'未添加旁白，保留原声。'
    $('longMute').hidden=!project.voice
  }
  async function attach(s,file,manual,recovered=false){
    const report=await sample(file,5)
    if(report.duration<s.seconds-.3||report.duration>s.seconds+1)fail('片长与计划不符，请核对任务和文件。')
    const ratio=project.ratio.split(':').map(Number)
    const wrong=Math.abs(report.width/report.height/(ratio[0]/ratio[1])-1)>.06
    if(!manual&&(wrong||!report.changes||report.black))fail('片段尺寸或运动检查有疑问，请核对后手动导入。')
    if(manual||recovered){
      const answer=askUser('核对第 '+(project.shots.indexOf(s)+1)+' 段',file.name+'\n'+report.summary+
      (wrong?'\n画幅不同，合成时会保留黑边。':'')+'\n请确认文件对应任务 '+(s.videoTask||'（手动提供）')+'，将仅保存在本机。','采用此片段')
      const gallery=el('div',$('details'),'','row')
      for(const frame of report.frames){
        const im=el('img',gallery)
        im.src=frame.url;im.alt=frame.time+' 秒';im.style.width='45%'
      }
      try{if(!await answer)return false}finally{gallery.remove()}
    }
    Object.assign(s,{file,summary:report.summary,end:Math.min(report.duration,s.seconds),state:'done',manual})
    clearMovie()
    await save()
    return true
  }
  async function restoreClip(s,i){
    await locked(async()=>{
      const {studioLog=[]}=await chrome.storage.local.get('studioLog')
      const record=studioLog.find(e=>e.project===project.id&&e.id===s.receipt&&e.kind==='video'&&
        e.task===s.videoTask&&e.shot?.index===i+1&&e.shot.total===project.shots.length&&e.result==='视频完成')
      if(!record)fail('没有匹配的完成记录，请核对任务编号并手动导入视频。')
      say('正在从原页读取第 '+(i+1)+' 段，不会再次生成。')
      const {live}=await scan()
      const t=live.find(t=>t.tabId===(record.tabId??project.destinations.video?.tabId))
      if(!t)fail('未连接到生成该段的原标签页，请按任务编号手动导入视频。')
      const file=await recoverVideo({t},record)
      if(!await attach(s,file,false,true)){say('未采用短片，未提交生成。');return}
      draw();await routes()
      say('已取回第 '+(i+1)+' 段，未提交生成。')
    })
  }
  function draw(){
    const root=$('longShots')
    root.replaceChildren()
    let t=0
    for(const [i,s] of project.shots.entries()){
      const row=el('details',root,'','card')
      row.open=unresolved(s)||i===project.shots.findIndex(todo)
      const title=el('summary',row,'第 '+(i+1)+' 段 · '+t+'–'+(t+s.seconds)+' 秒 · ')
      el('span',title,status[s.state])
      t+=s.seconds
      const source=el('select',el('label',row,'起始画面'))
      for(const [key,name] of Object.entries(labels))if(!(key==='tail'&&!i||key==='ref'&&!project.ref||key==='anchor'&&(!i||project.ref||project.mode==='reference')||key==='board'&&!s.board))source.add(new Option(name,key))
      source.value=s.source;source.disabled=s.state!=='waiting'
      for(const [key,title] of [['scene','画面'],['motion','运镜与动作'],['caption','字幕']]){
        const label=el('label',row,title)
        const f=el(key==='caption'?'input':'textarea',label)
        f.value=s[key];f.maxLength=key==='caption'?51:5000
        f.disabled=key==='scene'?s.state!=='waiting':key==='motion'&&!todo(s)
        f.oninput=()=>{s[key]=f.value;clearMovie();budget()}
      }
      source.onchange=act(async()=>{
        s.source=source.value
        await routes()
      })
      if(s.state==='waiting'){
        const board=el('input',el('label',row,s.board?'替换本段分镜图':'导入本段分镜图','button'))
        board.type='file';board.accept='image/png,image/jpeg,image/webp';board.hidden=true
        board.onchange=act(()=>importBoards(board,[s]))
      }
      if(s.imageTask)el('p',row,'图片任务 '+s.imageTask)
      if(s.png&&project.mode==='reference')button(row,'下载分镜图',()=>download(s.png,'shot-'+String(i+1).padStart(3,'0')+'.png'),'link')
      if(s.videoTask)el('p',row,'视频任务 '+s.videoTask)
      if(s.imageRetries&&usedRetries(s.imageRetries))el('p',row,'图片已预留补发 '+usedRetries(s.imageRetries)+' / '+retryLimit+' 次。')
      if(usedRetries(s))el('p',row,'本段已预留补发 '+usedRetries(s)+' / '+retryLimit+' 次。')
      if(s.summary)el('p',row,s.summary)
      const actions=el('div',row,'','row')
      if(s.file)button(actions,'下载分段',()=>download(s.file,'shot-'+String(i+1).padStart(3,'0')+(s.file.type.includes('webm')?'.webm':'.mp4')))
      if(todo(s)&&!project.shots.some(unresolved)){
        button(actions,'单段预览',()=>run(i))
      }
      if(s.state==='missing'&&s.videoTask){
        button(actions,'从原页取回短片',()=>restoreClip(s,i))
        el('p',actions,'只读取已完成的任务。若原页已刷新，请按上方任务号下载并导入。')
      }
      if(!['image','video'].includes(s.state)){
        const upload=el('input',el('label',actions,'导入本段视频','button'))
        upload.type='file';upload.accept='video/*';upload.hidden=true
        upload.onchange=act(async()=>{
          const file=upload.files[0];upload.value=''
          if(!file)return
          await noPending()
          await attach(s,file,true)
          draw();await routes()
        })
      }
      if(s.state!=='waiting'){
        button(actions,s.state==='done'?'重做本段':'核对后重置本段',async()=>{
          await noPending()
          if(!await askUser('重置第 '+(i+1)+' 段？','请先核对平台任务与账单。重做可能再次扣费，将移除本段短片，保留已核实的图片及后续短片。后续尾帧衔接可能需要单独重做。','只重置，不提交'))return
          for(const k of ['file','videoTask','summary','receipt','standard','end','manual'])delete s[k]
          s.state=s.png?'ready':'waiting'
          clearMovie();await save();draw();await routes()
        },'link')
      }
    }
    budget()
  }
  async function open(item){
    clearMovie()
    project=item;targets={};showReference()
    $('castText').value=item.character||''
    $('castPanel').open=hasCast(item.mode)
    page('long')
    $('longSetup').hidden=true;$('longPlan').hidden=false
    $('longPicPrice').value=item.pic;$('longSecPrice').value=item.sec
    $('longAuto').checked=item.auto
    await reconcile(item)
  }
  async function syncReceipt(record){
    if(!project||$('long').hidden||$('longPlan').hidden)return
    if(project.id===record.project&&project.shots.some(s=>s.receipt===record.id))await reconcile(project)
    else await routes()
  }
  async function reconcile(item){
    const {studioLog=[]}=await chrome.storage.local.get('studioLog')
    let restored=false
    for(const s of item.shots.filter(x=>['image','video'].includes(x.state))){
      const receipt=studioLog.find(e=>e.id===s.receipt&&e.project===item.id&&e.kind===s.state)
      if(!receipt)continue
      if(!receipt.task&&['已核对未受理','提交前停止',forcedResult].includes(receipt.result)&&
         receipt.shot?.index===item.shots.indexOf(s)+1&&receipt.shot.total===item.shots.length){
        const budget=s.state==='video'?s:(s.imageRetries??={})
        if(!s.standard&&receipt.result==='已核对未受理'&&budget.retryOf!==receipt.id){
          budget.retryCount=Math.min(retryLimit,Math.max(usedRetries(budget),usedRetries(receipt))+1)
          budget.retryOf=receipt.id
          budget.retrySince=receipt.firstAttempt||receipt.time
        }
        delete s.standard
        delete s.receipt
        s.state=s.png?'ready':'waiting'
        restored=true
        continue
      }
      if(receipt.result==='手动核对'){
        if(s.standard)continue
        s.state='missing'
        if(receipt.task){
          if(receipt.kind==='video')s.videoTask=receipt.task
          else s.imageTask=receipt.task
        }
        continue
      }
      if(!receipt.task||!['视频完成','已核实 PNG'].includes(receipt.result))continue
      if(s.state==='video'){
        s.state='missing';s.videoTask=receipt.task
      }else{
        const image=(await allItems()).find(x=>x.type==='image'&&x.id===s.receipt&&x.task===receipt.task)
        if(image&&s.standard&&receipt.shot?.standard&&receipt.shot.index===item.shots.indexOf(s)+1&&receipt.shot.total===item.shots.length&&image.project===item.id){
          acceptStandard(item,s,image.file,image.task)
          restored=true
        }else if(image&&!s.standard&&!receipt.shot?.standard){s.png=image.file;s.imageTask=image.task;s.state='ready';restored=true}
      }
    }
    if(restored)await save()
    draw();await routes()
  }
  async function render(){
    if(!allDone())fail('请先补齐全部短片。')
    clearMovie()
    await save()
    editor=new AbortController();running(true)
    $('longMovie').hidden=false
    $('longMovie').scrollIntoView({block:'nearest'})
    try{
      const movie=await compose({clips:project.shots.map(s=>({file:s.file,start:0,end:s.end,caption:s.caption})),
        voice:project.voice,ratio:project.ratio,canvas:$('longCanvas'),progress,signal:editor.signal,
        onClipDone:n=>{joined=n;progress(stage)}})
      progress('正在核对成片')
      const report=await sample(movie,6,{ratio:project.ratio,seconds:project.seconds})
      editor.signal.throwIfAborted()
      $('longCanvas').hidden=true
      const root=$('longResult')
      el('p',root,report.summary)
      const video=el('video',root)
      video.src=url=URL.createObjectURL(movie);video.controls=true;video.muted=true
      button(root,'下载成片',()=>download(movie,'film-'+Date.now()+(movie.type.includes('mp4')?'.mp4':'.webm')),'primary')
      $('longMovie').scrollIntoView({block:'nearest'})
      say('本机合成完成，请预览后下载。')
    }catch(e){clearMovie();throw e}
    finally{editor=null;running(false)}
  }
  $('longCompose').onclick=act(render)
  $('longResolve').onclick=()=>{
    const i=project.shots.findIndex(unresolved)
    if(i<0)return
    const shot=project.shots[i]
    const box=$('alert')
    if(!box.hidden&&box.dataset.pending===shot.receipt&&['image','video'].includes(shot.state)){
      return act(async()=>{
        const receipt=await pending()
        if(receipt?.id!==shot.receipt||receipt.project!==project.id||receipt.kind!==shot.state||
            receipt.shot?.index!==i+1||receipt.shot.total!==project.shots.length)fail('任务记录已变化，请重新核对。')
        if(await resolvePrior('第 '+(i+1)+' 段',shot.receipt))await run(i)
      })()
    }
    const row=$('longShots').children[i]
    row.open=true
    const destination=!box.hidden&&box.dataset.pending===shot.receipt?box:row
    destination.tabIndex=-1
    destination.focus({preventScroll:true})
    destination.scrollIntoView({block:'start'})
  }
  $('longStart').onclick=act(()=>run())
  async function run(index){
    if(project.shots.some(unresolved))fail('请先处理待核对的任务或补齐短片。')
    const work=index===undefined?project.shots.filter(todo):[project.shots[index]]
    const scope=index!==undefined?'第 '+(index+1)+' 段':(work.length===project.shots.length?'全部 ':'剩余 ')+work.length+' 段'
    if(!await resolvePrior(scope))return
    delete project.error
    await save()
    const reason=issue(work)
    if(reason)fail(reason)
    const {video,image,standard}=targets
    const makeStandard=needsStandard(work)
    const requests=work.map(s=>requestFor(s,needsImage(s)))
    if(makeStandard)requests.unshift({id:'standard',image:standardPrompt()})
    const written=await writePrompts(requests)
    if(!written)return
    const finalRows=fixedRows(project,written.rows)
    project.optimized=finalRows
    project.writerModel=written.model
    await save()
    const master=makeStandard?finalRows[0]:null
    if(master)step(standard,{},master)
    const optimized=new Map(work.map((s,i)=>[s,finalRows[i+Number(makeStandard)]]))
    const preview=work.map(s=>{
      const row=optimized.get(s)
      if(needsImage(s))step(image,s,row)
      step(video,s,row)
      return '第 '+(project.shots.indexOf(s)+1)+' 段 · '+s.seconds+' 秒 · '+(s.png?'沿用已核实原图':labels[s.source])+'\n'+(needsImage(s)?'首帧：'+row.image+'\n':'')+'视频：'+row.video
    })
    if(master)preview.unshift('先生成 1 张人物标准图，核实 PNG 后用作所有待绘分镜的参考。\n'+master.image)
    const pageNames=[master&&standard.t.label,work.some(needsImage)&&image.t.label,video.t.label].filter(Boolean)
    if(await previewOnly(written,scope+' · '+project.quality+' · '+project.ratio+'\n'+preview.join('\n\n')))return
    await noPending()
    const confirm=askUser('核对'+scope+' · '+project.quality+' · '+project.ratio,
      '写作助手已优化 → '+pageNames.join(' → ')+'\n'+cost(work)+(image?.referenceBoard&&work.some(needsImage)?'\n同一张参考图将上传至分镜画布，按所选画幅居中裁切及重绘。每镜生成的 PNG 分别上传至视频画布。不能保证人脸完全一致。':'')+(work.some(s=>s.source==='ref')?'\n参考图可能保留原背景。需要换景时，请先核对场景，建议只试第一段。':'')+'\n将按顺序改写画布并上传所选原图、分镜首帧或上一段尾帧，可能自动保存和扣费。素材和进度保存在本机。原页唯一执行事件与任务卡或账单编号一致时自动接续。上传明确报网络错误时仅重传同一张素材。已完成的图片和短片按原任务号取回。取图连续失败时会临时打开同一工作流的后台页核对结果，不运行该页。网络异常时自动重试读取，直至恢复或手动停止。\n分镜图和视频排队返回失败、响应失败、超时、空值或 Failed to fetch 时，每次等待 2 分钟。列表与新账单均核实上游任务且无新任务或事件，才可补发。账单暂不可读时继续查询，不计入补发。已受理的网络失败还需任务卡及账单确认失败且未扣费。每镜的图片和视频各最多补发 3 次（各含首次共 4 次）。平台延迟入账仍可能重复扣费。请保持侧栏和原页打开。\n\n'+preview.join('\n\n'),'确认生成')
    const images=work.filter(s=>s.source==='board').map(s=>({file:s.board,label:'第 '+(project.shots.indexOf(s)+1)+' 段'}))
    if(hasCast(project.mode)&&firstImage(project)&&!images.some(x=>x.file===firstImage(project)))images.unshift({file:firstImage(project),label:'人物参考'})
    if(!await withPictures(confirm,images)){say('已取消预览，未提交生成。');return}
    await written.verify()
    reading=new AbortController()
    running(true)
    try{
      await locked(async()=>{
        await noPending();await save()
        const guard={check,signal:reading.signal,status:msg=>{progress('等待画布恢复');say(msg)}}
        await preflight(video,true,work[0].seconds,guard)
        if(work.some(needsImage))await preflight(image,false,undefined,guard)
        if(master)await preflight(standard,false,undefined,guard)
        for(const s of work){
          const i=project.shots.indexOf(s)
          const row=$('longShots').children[i]
          const badge=row.querySelector('summary span')
          const status=msg=>{
            row.classList.add('current')
            badge.textContent='制作中'
            progress(s.standard?'正在核对人物标准图':'第 '+(i+1)+' 段 · '+(msg.includes('取回重试')?(s.state==='image'?'正在自动取回首帧':'正在自动取回短片'):'正在制作'))
            if(!stop)say(msg)
          }
          const meta={from:needsImage(s)?image.key:video.key,to:video.key,project:project.id,shot:{index:i+1,total:project.shots.length}}
          // The batch approval covers a single matching pair on the original
          // page. submit() checks the card and event again before binding.
          const confirmReceipt=async(card,record)=>{
            check()
            if(record.project!==project.id||record.shot?.index!==i+1||record.id!==s.receipt||
               !card.named||card.other||!/^\d{15,24}$/.test(card.id)||record.seen.includes(card.id))return false
            status('正在复核原页任务号 '+card.id)
            return true
          }
          const options={status,check,signal:reading.signal,confirmReceipt,beforeQueueStop:async record=>{
            if(s.receipt!==record.id)return
            delete s.standard
            delete s.receipt
            s.state=s.png?'ready':'waiting'
            await save()
          },beforeSubmit:async record=>{
            status(record.shot?.standard?'正在提交人物标准图':record.kind==='image'?'正在提交图片，等待回执':'正在提交视频，等待回执')
            if(record.shot?.standard)s.standard=true
            s.state=record.kind;s.receipt=record.id;await save()
          }}
          // A still and the following video are separate paid operations.
          // Keep their first-attempt timestamps and reservation limits separate.
          const retryOptions=kind=>{
            const prior=project.shots[i-1]
            const previous=prior?.state==='done'&&!prior.manual?prior.videoTask:undefined
            const video=kind==='video'
            const budget=video?s:(s.imageRetries??={})
            return {...options,upstream:video?[imageTask(project,s),previous]:[previous,project.refTask],
              retryAnchor:video?previous:undefined,retryCount:usedRetries(budget),firstAttempt:budget.retrySince,
              reserveRetry:async(record,n)=>{
                check()
                if(n!==usedRetries(budget)+1||n>retryLimit||s.receipt!==record.id||record.kind!==kind||
                   record.project!==project.id||record.shot?.index!==i+1)fail('分段状态已变化，未补发。')
                budget.retryOf=record.id
                budget.retryCount=n
                budget.retrySince=record.firstAttempt
                await save()
              }}
          }
          await next()
          if(master&&!project.ref&&needsImage(s)){
            status('正在制作共用人物标准图')
            progress('正在制作人物标准图')
            const part=step(standard,{},master)
            await writePlan([part],()=>preflight(part,false,undefined,options))
            const result=await imageStage(part,{...meta,from:standard.key,to:image.key,shot:{...meta.shot,standard:true}},options)
            // Commit the verified original before releasing the paid task.
            // Never put it in s.png, which is exclusively a video first frame.
            acceptStandard(project,s,result.file,result.record.task)
            await save()
            await archive(result.record,'已核实 PNG')
            await next()
          }
          if(needsImage(s)){
            status('正在准备首帧图片')
            if(image.referenceBoard)image.boardName=await prepareBoard(image,project.ref,options)
            const part=step(image,s,optimized.get(s))
            await writePlan([part],()=>preflight(part,false,undefined,options))
            const result=await imageStage(part,meta,retryOptions('image'))
            s.png=result.file;s.imageTask=result.record.task;s.state='ready'
            await save()
            await archive(result.record,'已核实 PNG')
          }
          await next()
          status(s.source==='tail'?'正在提取上一段尾帧':'正在准备参考图')
          const png=s.source==='tail'&&!s.png?await tailFrame(project.shots[i-1].file,project.shots[i-1].end):startImage(project,s)
          if(!png)fail('第 '+(i+1)+' 段参考图缺失，未提交视频。')
          if(s!==work[0])await syncNextShot(video.t,check)
          const part=step(video,s,optimized.get(s))
          await writePlan([part],()=>preflight(part,true,undefined,options))
          options.onVideo=async(record,fetchClip)=>{
            s.state='missing';s.videoTask=record.task;await save()
            status('核对视频原件')
            const file=await fetchClip()
            await attach(s,file,false)
          }
          const videoOptions=retryOptions('video')
          await videoStage(part,png,meta,videoOptions,imageTask(project,s))
          badge.textContent='已完成'
          row.classList.remove('current')
          progress('第 '+(i+1)+' 段已核实')
          say('第 '+(i+1)+' 段已保存到本机。')
          check()
        }
        if(allDone()&&project.auto)await next()
      })
      say(allDone()?'短片已全部收齐，可在本机合成。':'本次片段已完成。可在末尾继续预览剩余分段。')
    }catch(e){
      const pending=project.shots.findIndex(unresolved)
      const reason=pending>=0?'第 '+(pending+1)+' 段需核对，请勿重复提交。':''
      const message=(stop?'':'已停止后续步骤。')+reason+(stop&&e.name==='AbortError'?'已停止取回，已生成的片段可按任务号恢复。':e.message)
      project.error=reply(message)
      try{await save()}catch{throw Error(message+' 最新状态未能保存，请核对任务后再继续。')}
      throw Error(message)
    }finally{
      reading=null
      running(false)
      draw()
      if(project.shots.some(unresolved))await displayReceipt()
    }
    if(allDone()&&project.auto)await render()
  }
  function list(card,item,refresh){
    el('h3',card,item.title)
    el('p',card,'长视频 · '+item.seconds+' 秒 · 已完成 '+item.shots.filter(s=>s.state==='done').length+' / '+item.shots.length+' 段')
    button(card,'打开长视频',()=>open(item))
    button(card,'删除',async()=>{
      if(!await askUser('删除本机长视频项目？','将移除保存的脚本、原图和分段视频。请提前下载需要的文件。','删除本机项目'))return
      await locked(async()=>{await noPending();await removeItem(item.id)})
      await refresh()
    },'link')
  }
  function refreshBudget(){
    if(project&&!$('long').hidden&&!$('longPlan').hidden)budget()
  }
  return {watchRoutes,rescan:routes,setup,list,syncReceipt,saveDraft,refreshBudget,flush:()=>writing,open:async item=>{
    if(item.type==='long')return open(item)
    setup(item.goal,item,item.ref,item.refTask,item.destinations.video,item)
  }}
}
