import {machinePage,machineInfo,migrationHint,runComfyAccess} from './runcomfy.js'
import {conversation,conversations,remember,reply,sensitive} from './conversations.js'
import {workflowMenu} from './workspace.js'
import {displayName,pageInfo,matches,fullPicker,pageGroups,pageToggle} from './picker.js'
import {connection,saveConnection,clearConnection} from './connection.js'
import {sameWorkflowPage,probe,dispatch,execute,reread,checkPage,handoffKey,pendingNotice,withHandoff,readTaskList,expectedGraph,decode} from './bridge.js'
import {protect,locked as lockChain} from './recovery.js'
import {pairFor,videoPlan,checkOriginal,waitForTask,transferOriginal} from './chain.js'
import {addFiles,attachedData} from './attachments.js'
import {secret,filmIntent} from './director.js'
import {routePlan} from './route.js'
import {canvas} from './canvas.js'
import {localPlan,failureAdvice,validate,payload,ask,fieldsFor,defaultModel,builtins,listModels,supportsImages} from './plan.js'
import {fileGraph} from './file.js'
import {editGraph,parseOperation} from './structure.js'
import {mediaTypes,collectMedia,mediaValue,parseMedia,validName,pngDigest,h3Reference} from './media.js'

const $=id=>document.getElementById(id)
const rc=new URLSearchParams(location.search).get('platform')==='runcomfy'
const platform=rc?'RunComfy':'RunningHub'
const tabInfo=rc?machineInfo:pageInfo
if(rc){
  $('brand').textContent=platform
  $('rc').hidden=false
  $('rcActions').append($('import'))
  $('myFlows').hidden=true
  $('switchSite').href='panel.html'
  $('switchSite').textContent='← 返回 RunningHub 专业模式'
  $('executionHelp').textContent='仅跟踪本面板提交的单次任务。RunComfy 机器按时计费，第三方节点可能额外收费。无编号时请检查网页队列。'
  $('grantRC').onclick=job(async()=>{
    if(!await chrome.permissions.request(runComfyAccess)){
      notice('未授予站点权限，仍可导入本地 JSON。')
      return
    }
    await refresh()
  })
}
function rcCheck(c){
  return '异常或未注册节点 '+c.missing+' 个 · 模型或素材选项未匹配 '+c.unmatched+' 个'+
    (c.missing||c.unmatched?'。请在机器中修复后重新读取，已暂停提交。':'。仍需核对模型文件和外部服务。')
}
$('version').textContent='v'+chrome.runtime.getManifest().version
function el(tag,str,parent,cls=''){
  const a=document.createElement(tag)
  a.textContent=str
  a.className=cls
  if (parent) parent.append(a)
  return a
}
function notice(msg,error=false){
  $('notice').textContent=msg
  $('notice').className=error?'error':''
}
let busy=false, targets=[], plans=[], history=[], ai=true, tabs=[], lastFile
function job(fn){
  return async ()=>{
    if(busy)return
    busy=true
    document.querySelector('main').inert=true
    $('setup').disabled=true
    try {await fn()} catch(e){notice(e.message,true)}
    finally {busy=false;document.querySelector('main').inert=false;$('setup').disabled=false}
  }
}
function button(parent,label,fn){
  const b=el('button',label,parent)
  b.onclick=job(fn)
  return b
}
function cancel(){
  plans=[]
  $('preview').hidden=true
  $('diff').replaceChildren()
}
function reset(){
  hideRoutes()
  cancel()
  $('allowed').replaceChildren()
  $('drive').open=false
  $('diagnostics').hidden=true
  $('execution').hidden=true
  $('tasks').replaceChildren()
  targets=[]
  $('editor').hidden=$('export').hidden=true
  syncComposer()
  $('data').textContent=''
  $('params').replaceChildren()
  $('status').textContent='可先输入指令，也可先读取画布查看节点。'
}
let canvasFilter='canvas',canvasGroups=[]
function groupCanvases(activeId){
  const first=tabs.find(t=>t.id===activeId)
  const ordered=first?[first,...tabs.filter(t=>t!==first)]:tabs
  canvasGroups=pageGroups(ordered,handoffKey).map(pages=>{
    const group={pages,open:false}
    if(pages.length===1)$('tabs').append(pages[0].row)
    else{
      group.root=el('div','',$('tabs'),'canvasGroup')
      group.update=pageToggle(group.root,open=>{
        group.open=open
        syncCanvasList()
      })
      for(const t of pages)group.root.append(t.row)
    }
    return group
  })
}
function showGroup(group,query){
  const {pages,root}=group
  const pickedOnly=canvasFilter==='picked'
  const hits=pages.filter(t=>(pickedOnly?t.box.checked:canvasFilter==='all'||t.isCanvas)&&matches(t.search,query))
  if(!root){
    pages[0].row.hidden=!hits.length
    return
  }
  root.hidden=!hits.length
  if(hits.length){
    // Keep rows stable while expanded. Collapsing never transfers a checkbox.
    const lead=(group.open&&hits.includes(group.lead)&&group.lead)||
      hits.find(t=>t.box.checked&&!t.current.hidden)||hits.find(t=>t.box.checked)||
      hits.find(t=>!t.current.hidden)||hits.find(t=>!t.discarded)||hits[0]
    if(lead!==group.lead)root.prepend(lead.row)
    group.lead=lead
    group.update(group.open,pickedOnly?0:hits.length,hits.length!==pages.length)
    root.classList.toggle('expanded',!pickedOnly&&group.open&&hits.length>1)
  }
  for(const t of pages)t.row.hidden=!hits.includes(t)||(!pickedOnly&&!group.open&&t!==group.lead)
}

function syncCanvasList(){
  const picked=tabs.filter(t=>t.box.checked)
  const query=$('canvasSearch').value
  const editors=canvasGroups.filter(g=>g.pages[0].isCanvas)
  const filters={canvas:'画布 '+editors.length,picked:'已选 '+picked.length,all:'全部 '+canvasGroups.length}
  for(const button of $('canvasFilter').children){
    const key=button.dataset.filter
    button.textContent=filters[key]
    button.setAttribute('aria-pressed',String(key===canvasFilter))
  }
  for(const group of canvasGroups)showGroup(group,query)
  const hiddenPicked=picked.filter(t=>t.row.hidden).length
  $('canvasEmpty').hidden=!tabs.length||tabs.some(t=>!t.row.hidden)
  $('canvasEmpty').textContent=canvasFilter==='picked'&&!picked.length?'还没选画布，点「画布」返回列表。':'没有匹配的页面，试试其他关键词或点「全部」。'
  $('canvasPicked').textContent=picked.length?'已选 '+picked.length:''
  syncComposer()
  $('canvasSummary').textContent=picked.map(t=>t.name+' · 标签 '+String(t.id).slice(-5)).join('\n')||'还未选择画布'
  $('canvasHint').hidden=!hiddenPicked
  $('canvasHint').textContent=hiddenPicked?'另有 '+hiddenPicked+' 个已选页面未显示，读取时也会包括。点「已选」核对。':''
}
$('canvasSearch').oninput=()=>{syncCanvasList();$('tabs').scrollTop=0}
for(const b of $('canvasFilter').children)b.onclick=()=>{
  canvasFilter=b.dataset.filter
  $('canvasSearch').value=''
  syncCanvasList()
  $('tabs').scrollTop=0
}
$('canvasFold').onclick=()=>{
  const closed=!$('canvasBody').hidden
  $('canvasBody').hidden=closed
  $('canvasSummary').hidden=!closed
  $('canvasFold').setAttribute('aria-expanded',String(!closed))
}
function markActive(id){
  for(const t of tabs)t.current.hidden=t.id!==id
  syncCanvasList()
}
chrome.tabs.onActivated?.addListener(async()=>{
  const [current]=await chrome.tabs.query({active:true,currentWindow:true})
  if(tabs.every(t=>t.current))markActive(current?.id)
})
function updateTitle(t){
  const path=new URL(t.url).pathname
  t.label=t.type+' '+String(t.id).slice(-5)+' · '+t.name
  t.heading.textContent=t.name
  t.heading.title=rc?t.name:t.name+' · '+path
}
chrome.tabs.onUpdated?.addListener((id,changes,tab)=>{
  if(!changes.title)return
  const t=tabs.find(item=>item.id===id&&item.url===tab.url)
  if(!t?.heading)return
  t.title=changes.title
  Object.assign(t,tabInfo(t))
  updateTitle(t)
  syncCanvasList()
})
async function refresh(){
  reset()
  const granted=!rc||await chrome.permissions.contains(runComfyAccess)
  $('grantRC').hidden=granted
  $('rcTips').open=!granted
  const opened=rc?(granted?await chrome.tabs.query({url:runComfyAccess.origins,currentWindow:true}):[])
    :await chrome.tabs.query({url:['https://*.runninghub.cn/*','https://*.runninghub.ai/*']})
  const [current]=await chrome.tabs.query({active:true,currentWindow:true})
  tabs=opened.filter(t=>t.url&&(!rc||machinePage(t.url)))
  $('tabs').replaceChildren()
  for(const t of tabs){
    const info=tabInfo(t)
    Object.assign(t,info)
    t.isCanvas=rc||new URL(t.url).pathname.startsWith('/workflow/')
  }
  canvasFilter=tabs.some(t=>t.isCanvas)?'canvas':'all'
  $('canvasSearch').value=''
  $('canvasBody').hidden=false
  $('canvasSummary').hidden=true
  $('canvasFold').setAttribute('aria-expanded','true')
  for(const t of tabs){
    const row=t.row=el('div','',$('tabs'),'canvasRow')
    const label=el('label','',row)
    const box=t.box=el('input','',label)
    box.type='checkbox'
    box.checked=(t.isCanvas||canvasFilter==='all')&&(t.id===current?.id||tabs.length===1)
    box.onchange=()=>{reset();syncCanvasList()}
    const path=new URL(t.url).pathname
    const type=t.type=t.isCanvas?'编辑器':path.startsWith('/post/')?'详情':'页'
    t.heading=el('span','',label,'pickerName')
    updateTitle(t)
    const detail=el('div',t.detail,row,'pickerDetail')
    detail.id='tab-detail-'+t.id
    box.setAttribute('aria-describedby',detail.id)
    const bar=el('div','',row,'canvasBar')
    t.current=el('span','当前',bar,'canvasTag active')
    if(t.discarded)el('span','休眠',bar,'canvasTag')
    if(!t.isCanvas)el('span',type==='页'?'普通页':type,bar,'canvasTag')
    button(bar,'查看',async()=>{
      await chrome.windows.update(t.windowId,{focused:true})
      await chrome.tabs.update(t.id,{active:true})
      markActive(t.id)
    })
    if(t.isCanvas){
      button(bar,'单独读取',async()=>{
        if(plans.length&&!confirm('将关闭当前预览，仅切换到所选标签页。继续？'))return
        const next=await probe(t)
        for(const a of tabs)a.box.checked=a===t
        reset()
        syncCanvasList()
        targets=[next]
        $('status').textContent=next.label+' · '+next.snap.nodes.length+' 个节点'
        render()
        notice('已单独读取此页，其他页面保持原状。')
      })
    }
  }
  groupCanvases(current?.id)
  markActive(current?.id)
  $('tabs').scrollTop=0
  $('canvasTools').hidden=!tabs.length
  $('read').hidden=!tabs.length
  $('check').hidden=!tabs.length
  if(rc)$('status').textContent=tabs.length?'找到 '+tabs.length+' 个机器页面。请勾选后先做只读检查。':granted?'未发现已启动的机器编辑器。云端文件列表无法执行工作流。':'可授权连接机器，或直接导入本地 JSON。'
  else if(!tabs.length)$('status').textContent='未找到 RunningHub 标签页。打开工作流后刷新列表，或试用下方示例。'
  notice(rc&&!tabs.length?'可导入工作流，再选「本地指令」离线试改。':'可先写指令再选画布，发送前会先读取。')
}
function download(name,body,type){
  const a=document.createElement('a')
  a.href=URL.createObjectURL(new Blob([body],{type}))
  a.download=name
  a.click()
  setTimeout(()=>URL.revokeObjectURL(a.href),10000)
}
$('check').onclick=job(async()=>{
  const checked=tabs.filter(t=>t.box.checked)
  if(!checked.length)throw Error('请先勾选要检查的页面。')
  reset()
  notice('只读检查中…')
  const results=await Promise.allSettled(checked.map(t=>probe(t,true)))
  const lines=[platform+' 智驾 '+chrome.runtime.getManifest().version+' · 只读检查']
  let ready=0
  results.forEach((r,i)=>{
    const prefix='第 '+(i+1)+' 页 · '
    if(r.status==='rejected'){
      const reason=r.reason?.message || ''
      lines.push(prefix+(/^(页面已跳转|标签页处于|读取画布接口|已发现 ComfyUI|这是作品详情页|发现画布元素|没有找到 ComfyUI|同一页面检测)/.test(reason)?reason:'无法访问，请检查标签页和扩展权限。'))
      return
    }
    const {snap,embedded}=r.value
    const fields=snap.nodes.flatMap(n=>n.fields)
    const prompts=fields.filter(f=>/^(text|prompt|positive|negative|string|text_g|text_l)$/i.test(f.name)).length
    const steps=fields.filter(f=>f.name==='steps').length
    lines.push(prefix+(embedded?'内嵌画布':'主画布')+(snap.rhEditor?' · graph-canvas':'')+' · '+snap.nodes.length+' 个节点 · '+fields.length+' 个参数 · '+prompts+' 个提示词候选 · '+steps+' 个步数字段')
    const c=snap.capabilities
    if(rc&&c)lines.push(rcCheck(c))
    if(c)lines.push('可用接口 '+[c.export&&'导出',c.structure&&'重载',c.workflows&&'工作流列表',c.prompt&&'提交图核对',c.run&&'排队',c.events&&'执行反馈',c.stop&&'中断'].filter(Boolean).join('、'))
    if(c)lines.push('素材字段 '+c.media+' 项 · 支持拖入的加载节点字段 '+c.drop+' 项')
    ready++
  })
  $('report').textContent=lines.join('\n')
  $('status').textContent='按勾选顺序检查，已读到 '+ready+' / '+checked.length+' 个画布。'
  $('diagnostics').hidden=false
  notice('检查完成，没有修改画布或调用模型。')
})
$('download').onclick=()=>download(platform+'-check.txt',$('report').textContent,'text/plain;charset=utf-8')
function scoped(t){
  const range=$('scope').value
  return t.snap.nodes.filter(n=>range==='all' || (range==='selected'?t.snap.selected.includes(n.id):range==='id:'+n.id))
}
let memos=[]
const pinned=new Set()
const references=()=>memos.filter(m=>pinned.has(m.id)).map(({title,body})=>({title,body}))
let attachments=[]
function previewFile(item){
  $('attachmentTitle').textContent=item.name
  const body=$('attachmentBody')
  body.replaceChildren()
  if(item.url){
    el('img','',body).src=item.url
    el('p',item.width+' × '+item.height+' · JPEG',body)
  }else el('pre',item.text,body)
  $('removeAttachment').onclick=()=>{
    $('attachmentPreview').close()
    cancel()
    setFiles(attachments.filter(a=>a!==item))
  }
  $('attachmentPreview').showModal()
}
$('closeAttachment').onclick=()=>$('attachmentPreview').close()
$('attachmentPreview').onclose=()=>{
  $('attachmentBody').replaceChildren()
  $('attachmentTitle').textContent=''
  $('removeAttachment').onclick=null
}
function setFiles(items){
  attachments=items
  $('attachments').hidden=!items.length
  $('attachmentList').replaceChildren()
  for(const item of items){
    const card=button($('attachmentList'),'',()=>previewFile(item))
    card.title=item.name+' · 预览或移除'
    if(item.url)el('img','',card).src=item.url
    else el('b',item.format.toUpperCase(),card)
    el('span',item.name,card)
  }
  $('attachmentList').scrollLeft=0
  updateData()
}
const addToPrompt=files=>job(async()=>{
  if(!ai||$('composer').hidden)return
  notice('正在本机读取附件…')
  const items=await addFiles(attachments,files)
  cancel()
  setFiles(items)
  notice(items.length===1&&items[0].url?'自动选画布会带上这张参考图。点击文件名可检查。':'已添加到本次指令。点击文件名检查内容，确认后再发送。')
})()
$('attach').onclick=()=>$('attachmentFiles').click()
$('attachmentFiles').onchange=()=>{
  const files=Array.from($('attachmentFiles').files)
  $('attachmentFiles').value=''
  if(files.length)addToPrompt(files)
}
$('clearAttachments').onclick=()=>{cancel();setFiles([])}
$('instruction').onpaste=e=>{
  const files=Array.from(e.clipboardData?.files||[])
  if(!ai||!files.length)return
  e.preventDefault()
  addToPrompt(files)
}
$('composer').ondragover=e=>{
  if(!e.dataTransfer.types.includes('Files'))return
  e.preventDefault()
  e.dataTransfer.dropEffect=ai?'copy':'none'
  if(ai)$('composer').classList.add('dragging')
}
$('composer').ondragleave=e=>{
  if(!$('composer').contains(e.relatedTarget))$('composer').classList.remove('dragging')
}
$('composer').ondrop=e=>{
  $('composer').classList.remove('dragging')
  if(!e.dataTransfer.types.includes('Files'))return
  e.preventDefault()
  if(ai)addToPrompt(Array.from(e.dataTransfer.files))
  else notice('请切换至 DeepSeek 智驾后添加附件。',true)
}
function updateData(){
  syncComposer()
  hideRoutes()
  const incompatible=attachments.some(a=>a.url)&&!shownVision
  $('attachmentHint').textContent=incompatible?'图片需切换至图文模型，如 Flash。':
    attachments.length+' 个附件 · 点击预览 · 仅本次发送'
  $('attachmentHint').className=incompatible?'error':''
  $('data').textContent=isFilm()?'进入整片规划时只转入需求和所选参考图，不发送当前各页的参数。':ai?editableTargets().map(t=>t.label+'\n'+payload(scoped(t),$('instruction').value,references(),attachedData(attachments))).join('\n\n'):''
}
function renderMemos(){
  const root=$('memos')
  root.replaceChildren()
  const q=$('queryMemos').value.trim().toLowerCase()
  for(const m of memos.filter(m=>(m.title+' '+m.body).toLowerCase().includes(q))){
    const row=el('article','',root)
    el('b',m.title,row)
    el('p',m.body.slice(0,180),row)
    button(row,'填入',()=>{cancel();mode(m.ai);$('instruction').value=m.body;updateData()})
    button(row,pinned.has(m.id)?'取消参考':'作为参考',()=>{
      pinned.has(m.id)?pinned.delete(m.id):pinned.add(m.id)
      cancel();renderMemos();updateData()
    })
    button(row,'移除',async()=>{
      if(!confirm('从经验库移除「'+m.title+'」？'))return
      await chrome.storage.local.remove('memo:'+m.id)
      pinned.delete(m.id)
      await loadMemos()
      cancel();updateData()
    })
  }
}
async function loadMemos(){
  const all=await chrome.storage.local.get(null)
  memos=Object.entries(all).filter(([k])=>k.startsWith('memo:')).map(([,m])=>m).sort((a,b)=>b.time-a.time)
  renderMemos()
}
$('remember').onclick=job(async()=>{
  const title=$('memoName').value.trim(),body=$('instruction').value.trim()
  if(!title||!body)throw Error('请填写名称和要保存的指令。')
  if(/sk-[a-z0-9_-]{14,}|bearer\s+\S+/i.test(title+' '+body))throw Error('请先移除密钥。')
  const id=crypto.randomUUID()
  await chrome.storage.local.set({['memo:'+id]:{id,title,body,ai,time:Date.now()}})
  $('memoName').value=$('queryMemos').value=''
  await loadMemos()
  notice('已保存到本机经验库。')
})
$('queryMemos').oninput=renderMemos
$('backupMemos').onclick=()=>download('RunningHub-memos.json',JSON.stringify(memos,null,2),'application/json')
loadMemos().catch(e=>notice(e.message,true))
function checkBinding(saved,node,digest,task){
  if(saved?.sent)throw Error(pendingNotice)
  if(saved&&(saved.node!==node||saved.digest!==digest||(task&&task!==saved.task)))
    throw Error('与已记住的图片任务、节点或原图不同。请先核对原记录。')
}
function handoffSummary(t,row){
  const key=handoffKey(t)
  if(!key)return
  row.querySelector('.handoff')?.remove()
  const box=el('div','',row,'handoff')
  chrome.storage.session.get(key).then(data=>{
    const saved=data[key]
    if(!saved||!box.isConnected)return
    let state='需要重新核对目标素材'
    try{
      state=h3Reference(t.snap.nodes,saved.node,saved.digest).matched?'当前图片名匹配':'待预览交接'
    }catch{}
    el('p','原图任务 '+saved.task+' · #'+saved.node+' · '+state,box)
    if(saved.sent)el('p',new Date(saved.sent).toLocaleString()+' · '+pendingNotice,box)
    button(box,'清除交接记录',async()=>{
      if(!confirm('已核对图片任务 '+saved.task+' 对应的视频未提交或已结束？清除后可再次提交，可能重复扣费。仅移除本次交接记录。'))return
      await withHandoff(t,async current=>{
        if(!current||current.id!==saved.id||current.sent!==saved.sent)
          throw Error('交接记录有变化，请重新读取。')
        await chrome.storage.session.remove(key)
      })
      cancel()
      render(true)
      notice('已清除本次交接记录，未修改画布或提交任务。')
    })
  }).catch(()=>notice('读取交接记录失败，请先核对网页。',true))
}
async function reserveHandoff(t){
  return withHandoff(t,async(saved,key)=>{
    if(!saved)return
    if(saved.sent)throw Error(pendingNotice)
    const snap=await reread(t)
    if(snap.token!==t.snap.token||expectedGraph({snap})!==expectedGraph(t)||
        !h3Reference(snap.nodes,saved.node,saved.digest).matched)
      throw Error('原图交接尚未核实，请重新读取目标页并恢复交接。')
    const report=await dispatch(t,{task:'review',expected:expectedGraph(t),boundMedia:saved.node})
    if(report.blockers.length||report.mismatches.length)
      throw Error('本次交接未通过提交图检查。'+report.blockers.slice(0,3).join('、'))
    // Reserve before dispatch so a lost reply or a second tab cannot retry.
    await chrome.storage.session.set({[key]:{...saved,sent:Date.now()}})
    return saved.node
  })
}
function mediaEditor(row,t,n,f){
  row.className='media'
  const list=f.media==='list'
  const propose=value=>{
    const changes=validate([n],{changes:[{id:n.id,name:f.name,value}]})
    preview([{t,changes,summary:'更新素材引用。请核对素材是否仍存在于本工作流对应的输入库。'}])
  }
  if(list){
    try{
      const state=parseMedia(f.value)
      el('p',Object.entries(mediaTypes).map(([kind,label])=>label+' '+state[kind+'s'].length).join(' · '),row)
    }catch(e){el('p',e.message,row);return}
  }else el('p','当前'+mediaTypes[f.media]+' · '+(f.value||'未设置'),row)
  const type=el('select','',row)
  type.hidden=!list
  for(const [k,label] of Object.entries(mediaTypes))type.add(new Option(label,k))
  const choices=el('select','',row)
  choices.multiple=list
  const populate=()=>{
    const names=collectMedia(t.snap.nodes,list?type.value:f.media)
    choices.replaceChildren()
    for(const v of names)if(!f.choices||f.choices.includes(v))choices.add(new Option(v,v))
    choices.hidden=!choices.options.length
    if(!list)choices.value=f.value
  }
  type.onchange=()=>{cancel();populate()}
  choices.onchange=cancel
  if(list){
    if(!t.file&&n.type==='MiniMaxH3EasyMediaLoader'){
      const key=handoffKey(t)
      const task=el('input','',row)
      task.hidden=!key
      task.placeholder='选填已核实的图片任务号，记住本次交接'
      task.inputMode='numeric'
      task.autocomplete='off'
      const input=el('input','',row)
      input.type='file';input.accept='image/png';input.hidden=true
      const check=async file=>{
        cancel()
        const number=task.value.trim()
        if(number&&!/^\d{15,24}$/.test(number))throw Error('请填写完整的 15 至 24 位图片任务号。')
        const hash=file?await pngDigest(file):null
        await withHandoff(t,async(saved,key)=>{
          if(!file&&!saved)throw Error('本次浏览器会话没有此工作流的交接记录，请重新选择原图。')
          const digest=hash||saved.digest
          checkBinding(saved,n.id,digest,number)
          const snap=await reread(t)
          if(!row.isConnected||snap.token!==t.snap.token||expectedGraph({snap})!==expectedGraph(t))
            throw Error('画布已变化，请重新读取后再核对原图。')
          const result=h3Reference(snap.nodes,n.id,digest)
          let binding=saved
          if(number&&key&&!saved){
            binding={id:crypto.randomUUID(),task:number,node:n.id,digest}
            await chrome.storage.session.set({[key]:binding})
            render(true)
          }
          const prefix=binding?'图片任务 '+binding.task+' · ':''
          if(result.matched){
            notice(prefix+'#'+n.id+' 当前图片名与所选 PNG 的 SHA-256 一致。请核对缩略图、启用状态和提交图。')
            return
          }
          const changes=validate([n],{changes:[{id:n.id,name:f.name,value:result.value}]})
          preview([{t,changes,handoff:expectedGraph({snap}),binding:binding?.id,summary:prefix+'本页 #'+result.source+' 当前文件名与原图 SHA-256 一致。将替换 #'+n.id+' 的图片引用。应用后请核对缩略图、启用状态和提交图。'}])
        })
      }
      input.onchange=job(async()=>{
        const file=input.files[0]
        input.value=''
        if(file)await check(file)
      })
      button(row,'用原图核对并预览交接',()=>input.click())
      if(key)button(row,'恢复交接',()=>check(null))
      el('p','本地比对，不上传、不生成。填写任务号后，在当前浏览器会话保留编号、目标及原图摘要。',row)
    }
    for(const [a,label] of [['append','追加'],['replace','替换'],['clear','清空此类']])button(row,'预览'+label,()=>{
      const names=Array.from(choices.selectedOptions,o=>o.value)
      propose(mediaValue(f.value,type.value,a,names,collectMedia(t.snap.nodes,type.value)))
    })
  }else{
    if(t.file){
      const name=el('input','',row)
      name.placeholder='已有素材的相对文件名'
      name.oninput=cancel
      choices.onchange=()=>{cancel();name.value=''}
      button(row,'预览替换',()=>{
        const v=name.value.trim()||choices.value
        if(!validName(v))throw Error('请输入素材库中的相对文件名。')
        propose(v)
      })
    }else{
      button(row,'预览替换',()=>{
        if(!choices.value)throw Error('没有找到可用的素材引用。')
        propose(choices.value)
      })
      if(f.drop){
        const picker=el('input','',row)
        picker.type='file';picker.hidden=true
        picker.accept={image:'image/png,image/jpeg,image/webp,image/gif',video:'video/mp4,video/webm,video/quicktime',audio:'audio/mpeg,audio/wav,audio/x-wav,audio/ogg,audio/mp4,audio/flac'}[f.media]
        picker.onchange=job(async()=>{
          const file=picker.files[0]
          picker.value=''
          if(!file)return
          if(!picker.accept.split(',').includes(file.type)||!file.size||file.size>18*1024*1024)throw Error('请选择支持的非空文件，最大 18 MB。')
          if(!confirm('将 '+file.name+'（'+(file.size/1048576).toFixed(2)+' MB）交给「'+t.label+'」的 #'+n.id+' 加载节点上传并直接替换素材？网页可能自动保存，撤销引用不会删除云端文件。'))return
          cancel()
          const encoded=await new Promise((resolve,reject)=>{
            const reader=new FileReader()
            reader.onload=()=>resolve(reader.result.split(',')[1])
            reader.onerror=()=>reject(Error('读取文件失败。'))
            reader.readAsDataURL(file)
          })
          notice('正在等待加载节点处理素材…')
          const {value}=await dispatch(t,{upload:{id:n.id,name:f.name,old:f.value,filename:file.name,mime:file.type,encoded}})
          const snap=await reread(t)
          const fresh=snap.nodes.find(v=>v.id===n.id)?.fields.find(v=>v.name===f.name)
          if(snap.token!==t.snap.token||fresh?.value!==value)throw Error('无法复核节点新值，请检查页面。')
          t.snap=snap
          history.unshift({t,changes:[{id:n.id,name:f.name,old:f.value,value}]})
          records();render(true)
          notice('已读回 #'+n.id+' 的新引用，请在网页核对素材预览。')
        })
        button(row,'从本机上传并替换',()=>{picker.click()})
      }
    }
  }
  populate()
}
function driveFields(){
  const root=$('allowed')
  const cap=targets[0]?.snap.capabilities
  $('singleBox').hidden=targets.length!==1||!cap?.run||!cap.events||!cap.prompt||
    !targets[0].snap.nodes.some(n=>n.type==='CLIPTextEncode')
  $('quickImage').hidden=$('singleBox').hidden
  $('identified').textContent='按实际连线定位，只检查，不花费算力。'
  root.replaceChildren()
  for(const t of editableTargets()){
    const options=scoped(t).flatMap(n=>n.fields.filter(f=>!f.media&&/^(?:steps|cfg|guidance|denoise(?:_strength)?|(?:noise_)?seed|(?:generation_)?(?:width|height)|num_frames|frame_rate|text|(?:positive_|negative_)?prompt|clip_l|t5xxl)$/i.test(f.name)).map(f=>[n,f]))
    el('p',t.label+' · '+options.length+' 项可选',root)
    for(const [n,f] of options){
      const label=el('label','',root)
      const box=el('input','',label)
      box.type='checkbox'
      box.field=f
      el('span','#'+n.id+' '+n.title+' / '+f.name,label)
    }
  }
}
function params(){
  driveFields()
  const p=$('params')
  p.replaceChildren()
  for(const t of targets){
    el('p',t.label,p)
    if(writerOnly(t)){el('p','只读风格参考。不会运行此节点。',p);continue}
    const nodes=scoped(t)
    for(const n of nodes){
      const d=el('details','',p)
      el('summary','#'+n.id+' '+n.title+' · '+n.fields.length+' 项',d)
      d.open=nodes.length===1
      if(!t.file)button(d,'定位到画布',async()=>{
        await chrome.windows.update((await chrome.tabs.get(t.tabId)).windowId,{focused:true})
        await chrome.tabs.update(t.tabId,{active:true})
        t.snap.selected=(await dispatch(t,{select:[n.id]})).selected
        cancel()
        render(true)
        notice('已定位到 #'+n.id+' · '+n.title)
      })
      if(n.inputs.length)el('p','输入来自 '+n.inputs.map(i=>'#'+i.from+' → '+i.name).join('，'),d)
      for(const [key,label] of [['in','输入'],['out','输出']]){
        const ports=n.ports?.[key]
        if(ports?.length)el('p',label+'端口 '+ports.map(v=>v.i+' '+v.name+' ('+v.type+')').join(' · '),d)
      }
      const layout=el('details','',d)
      layout.hidden=!n.meta?.length
      el('summary','标题、位置、颜色与执行模式',layout)
      for(const f of fieldsFor(n)){
        const row=el('div','',f.meta?layout:d)
        el('label',f.name.replace(/^@/,''),row)
        if(f.media){mediaEditor(row,t,n,f);continue}
        const opts=f.choices || (typeof f.value==='boolean'?[true,false]:null)
        const input=el(opts?'select':typeof f.value==='string'?'textarea':'input','',row)
        if(opts)for(const opt of opts)input.add(new Option(String(opt),String(opt)))
        input.value=String(f.value)
        button(row,'预览此项',()=>preview([build(t,{summary:'手动修改',changes:[{id:n.id,name:f.name,value:input.value}]})]))
      }
    }
  }
  updateData()
}
function render(preserve=false){
  $('chainBox').hidden=rc||targets.some(writerOnly)||!pairFor(targets)
  const previous=$('scope').value
  if(!preserve)cancel()
  $('editor').hidden=!targets.length
  syncComposer()
  $('export').hidden=!targets[0]?.file
  if(!targets.length)return
  const s=$('scope')
  s.replaceChildren(new Option('全部已读取节点 · '+targets.length+' 个工作流','all'))
  if(targets.every(t=>t.snap.selected.length))s.add(new Option('仅读取时选中的节点','selected'))
  if(targets.length===1)for(const n of targets[0].snap.nodes)s.add(new Option('#'+n.id+' · '+n.title,'id:'+n.id))
  if(preserve && Array.from(s.options).some(o=>o.value===previous))s.value=previous
  if(!preserve)$('fields').open=false
  params()
  taskRows()
  if(!preserve)mode(ai)
}
// A local route never sends the request or writes to a workflow.
function hideRoutes(){
  $('routing').hidden=true
  $('routeList').replaceChildren()
}
$('closeRoutes').onclick=hideRoutes
function isFilm(){return !rc&&!targets.some(t=>t.file)&&filmIntent($('instruction').value.trim())}
function writerOnly(t){
  return (rc||!t.file&&displayName(t.title?.trim()).replace(/\.json$/i,'')==='写作助手')&&
    t.snap.nodes.length===1&&t.snap.nodes[0].type==='MiniMaxH3Easy'
}
const editableTargets=()=>targets.filter(t=>!writerOnly(t))
async function openCreator(){
  if(rc)throw Error('请在 RunComfy 选择有输出的目标画布，写作助手仅供参考。')
  const idea=$('instruction').value.trim()
  if(!idea)throw Error('输入创作需求，例如「做 2 个分镜，逐镜出图再生成视频。文案：…」。无需勾选画布。')
  if(secret(idea))throw Error('请先移除密钥或令牌。')
  if(idea.length>5000)throw Error('自动选画布最多支持 5000 字，当前 '+idea.length+' 字。请精简需求。')
  if(attachments.some(a=>!a.url))throw Error('自动选画布不能读取文档附件。请把需要的文案粘贴到指令框，再移除文档。')
  if(attachments.length>1)throw Error('自动选画布一次使用一张参考图。请仅保留要用作首帧的图片。')
  if(plans.some(p=>p.changes.length))throw Error('请先处理或取消当前修改预览。')
  if(history.length&&!confirm('切到创作首页将保留网页现状，但本面板的撤销记录会清空。请先撤销不需要的修改。继续？'))return
  // Pass only the sanitized preview, never the original, filename or other context.
  const picture=attachments[0]?.url
  try{
    sessionStorage.setItem('autoCanvas',JSON.stringify({idea,brain:ai?'ai':'local',picture}))
  }catch{
    throw Error('临时空间不足，草稿和附件已保留。请缩小图片后重试。')
  }
  location.href='studio.html#auto'
}
$('autoCanvas').onclick=job(openCreator)
$('route').onclick=job(async()=>{
  if(plans.length)throw Error('已有修改预览，请先应用或关闭。')
  const text=$('instruction').value
  if(!targets.length)await readSelected(true)
  const plan=routePlan(targets,text)
  hideRoutes()
  const list=$('routeList')
  const title=plan.label||'请明确创作目标'
  el('b',title,list)
  if(!plan.intent){
    el('p','例如「生成一张木舟照片，再做成 10 秒视频」「把这张图做成视频」「模仿视频提取分镜」。仅按操作词和连线匹配。',list)
  }
  if(plan.combined)el('p','可分两页完成。先核实图片任务和原图，再把该图交给视频页。下方也会列出已连通的组合画布。',list)
  function stage({label,options},prefix){
    el('h3',prefix+label,list)
    if(!options.length)el('p','当前没有识别到匹配的输出链。请勾选对应编辑器并重新读取，或检查保存节点和上游连线。',list)
    if(options.length>1)el('p','有多个候选，请按标签页编号和节点核对。',list)
    for(const option of options){
      const t=targets[option.index]
      const card=el('article','',list)
      el('b',t.label,card)
      el('p','入口 #'+option.focus+' · 保存 #'+option.output,card)
      for(const hint of option.hints)el('p',hint,card)
      const cap=t.snap.capabilities
      if(t.file)el('p','本地 JSON 仅供预览和编辑副本。',card)
      else if(!cap.run||!cap.events||!cap.prompt)el('p','执行或核对接口不完整，请在网页检查。',card)
      button(card,'选用此页 · 查看 #'+option.focus,async()=>{
        if($('instruction').value!==text||targets[option.index]!==t||plans.length)
          throw Error('指令或操作范围有变化，请重新规划。')
        const snap=t.file?t.snap:await reread(t)
        if(snap.token!==t.snap.token||expectedGraph({snap})!==expectedGraph(t)){
          hideRoutes()
          throw Error('画布有变化，请重新读取并规划。')
        }
        for(const tab of tabs)tab.box.checked=tab.id===t.tabId
        syncCanvasList()
        t.snap=snap
        targets=[t]
        $('status').textContent=t.label+' · '+snap.nodes.length+' 个节点'
        render()
        $('scope').value='id:'+option.focus
        params()
        $('fields').open=true
        $('fields').scrollIntoView({block:'start'})
        notice('操作范围已限定为本页 #'+option.focus+'。未写入或发送，未提交生成。')
      })
    }
  }
  plan.stages.forEach((s,i)=>stage(s,plan.combined?'第 '+(i+1)+' 步 · ':'匹配 · '))
  if(plan.combined?.options.length)stage(plan.combined,'同页组合 · ')
  $('routing').hidden=false
  $('routing').scrollIntoView({block:'start'})
  notice('仅分析已读取的画布结构。不会调用模型、改图或提交任务。')
})

function workflowPicker(t,row){
  const root=el('details','',row)
  el('summary','切换已保存的工作流',root)
  const content=el('div','',root)
  async function list(sync=false){
    const result=await dispatch(t,{workflow:'list',sync})
    content.replaceChildren()
    const {paths,current,modified,save}=result
    // Show exact paths when two files would otherwise look identical.
    const counts=new Map()
    for(const p of paths)counts.set(displayName(p),(counts.get(displayName(p))||0)+1)
    const pathLabel=p=>counts.get(displayName(p))>1?p:displayName(p)
    el('p','当前 · '+(pathLabel(current)||'未命名')+' · '+(modified===true?'有未保存修改':modified===false?'已保存':'保存状态未知'),content)
    if(result.sync)button(content,'同步列表',()=>list(true))
    if(!paths.length){el('p','未找到已保存的工作流，也可在上方单独读取另一个标签页。',content);return}
    const search=el('input','',content)
    search.type='search';search.placeholder='按名称或完整路径搜索'
    const menu=el('select','',content)
    const note=el('p','',content)
    const canOpen=modified===false||(modified===true&&save)
    if(!canOpen)el('p','请先在网页确认并保存当前画布。',content)
    const go=button(content,modified===true&&save?'保存当前并切换':'切换到所选工作流',async()=>{
      const path=menu.value
      if(!path||!canOpen||paths.filter(p=>p===path).length!==1)throw Error('请选择唯一路径。')
      if(plans.length)throw Error('切换前请先应用或关闭当前预览。')
      if(!confirm('在「'+t.label+'」'+(modified?'保存当前工作流并':'')+'切换到 '+path+'？此页的撤销记录会清空。'))return
      try{
        const switched=await dispatch(t,{workflow:'open',path,save:modified===true})
        const source=tabs.find(a=>a.id===t.tabId)
        const next=await probe(source)
        if(next.doc!==t.doc||next.snap.token!==switched.token)throw Error('切换后页面又有变化，请重新读取。')
        targets=targets.map(x=>x===t?next:x)
        history=history.filter(p=>p.t.doc!==t.doc)
        records()
        $('status').textContent=targets.map(x=>x.label+' · '+x.snap.nodes.length+' 个节点').join('\n')
        render()
        notice('已切换并核对 '+switched.count+' 个节点。')
      }catch(e){
        reset()
        throw Error(e.message+' 请重新读取目标画布。')
      }
    })
    const select=()=>{
      go.disabled=!canOpen||!menu.value||menu.value===current||paths.filter(p=>p===menu.value).length!==1
      note.textContent=pathLabel(menu.value)||'请选择目标路径。'
    }
    search.oninput=()=>{
      const query=search.value.trim().toLowerCase()
      const items=paths.filter(p=>p!==current&&matches(p+' '+pathLabel(p),query)).sort()
      menu.replaceChildren(new Option(items.length?'选择工作流 · '+items.length+' 项':'无匹配工作流',''))
      for(const p of items)menu.add(new Option(pathLabel(p),p))
      if(query&&items.length===1)menu.value=items[0]
      select()
    }
    menu.onchange=select
    search.oninput()
    fullPicker(menu,{title:'已保存的工作流',search,describe:o=>({
      name:o.text.split('/').at(-1),detail:o.text.includes('/')?o.text:''
    })})
  }
  const read=button(root,'读取列表',()=>list())
  root.insertBefore(read,content)
}
$('identify').onclick=job(async()=>{
  if(targets.length!==1||targets[0].file||plans.length)throw Error('请单独读取一个在线工作流并关闭已有预览。')
  const t=targets[0]
  const {image,positive}=await dispatch(t,{task:'review',expected:expectedGraph(t),identify:true})
  const node=t.snap.nodes.find(n=>n.id===positive&&n.type==='CLIPTextEncode')
  const text=node?.fields.find(f=>f.name==='text')
  if(!text||!image)throw Error('没有找到可编辑的正面提示词。')
  $('scope').value='id:'+positive
  params()
  const box=[...$('allowed').querySelectorAll('input')].find(b=>b.field===text)
  if(!box)throw Error('该字段不可自驾。')
  box.checked=true
  $('drive').open=true
  $('identified').textContent='已选 #'+positive+' text · '+image.width+'×'+image.height+' · '+image.steps+' 步 · 单张'
  notice('正向连接已核对。输入指令，再选择只改参数或自驾并生成一张。')
})
const chainKey='oneChain'
const getChain=async()=>(await chrome.storage.local.get(chainKey))[chainKey]||(await chrome.storage.session.get(chainKey))[chainKey]
let stopped=false
$('stopChain').onclick=()=>{
  stopped=true
  notice('已要求停止后续步骤。已经发出的任务仍可能运行，请核对网页。')
}
function showChain(record){
  $('chainRecord').hidden=!record
  if(!record)return
  $('chainInfo').textContent=[record.stage,record.image&&'图片 '+record.image,record.video&&'视频 '+record.video,
    new Date(record.time).toLocaleString()].filter(Boolean).join(' · ')
}
if(!rc)getChain().then(showChain).catch(()=>{})
$('clearChain').onclick=job(()=>lockChain(async()=>{
  const record=await getChain()
  if(record&&!confirm('请先核对两页任务与账单，确认任务已结束或未被受理。清除后可重新生成，可能再次扣费。仅清除接力记录？'))return
  await chrome.storage.session.remove(chainKey)
  await chrome.storage.local.remove(chainKey)
  showChain(null)
}))
async function checkChain(t){
  if(rc){
    if(!machinePage(t.url))throw Error('请重新选择 RunComfy 机器画布。')
    return
  }
  await protect(t)
  const record=await getChain()
  if(record&&[record.from,record.to].includes(handoffKey(t))){
    showChain(record)
    throw Error('已有接力记录，请核对任务与账单后再清除，避免重复运行。')
  }
}
async function freshChain(t,uploaded){
  const snap=await reread(t)
  const expected=structuredClone(t.snap)
  if(uploaded)expected.nodes.find(n=>n.id===uploaded.id).fields.find(f=>f.name==='image').value=uploaded.name
  if(snap.token!==expected.token||expectedGraph({snap})!==expectedGraph({snap:expected}))
    throw Error('画布、素材或参数已变化，未继续接力。')
  return snap
}
$('startChain').onclick=job(()=>lockChain(async()=>{
  if(plans.length)throw Error('请先处理已有预览。')
  const prior=await getChain()
  if(prior){showChain(prior);throw Error('已有接力记录，请核对后再清除。')}
  const pair=pairFor(targets)
  if(!pair)throw Error('只选一个单图页和一个 H3 视频页。')
  const {source,video}=pair
  const from=handoffKey(source),to=handoffKey(video)
  if(!from||!to||from===to||new URL(source.url).origin!==new URL(video.url).origin)
    throw Error('需要同一站点的两个不同工作流编辑器。')
  if((await chrome.storage.session.get(to))[to])throw Error('视频页已有交接记录，请先核对。')
  for(const t of [source,video]){
    await protect(t)
    if(!t.snap.capabilities.run||!t.snap.capabilities.events||!t.snap.capabilities.prompt)
      throw Error('需要两个编辑器都开放提交图、运行和反馈接口。')
    await freshChain(t)
    const state=await dispatch(t,{task:'status'})
    if(state.active||state.waiting||state.sending)throw Error('已有任务在运行或等待核对。')
  }
  const plan=videoPlan(video.snap.nodes)
  const {image,positive}=await dispatch(source,{task:'review',expected:expectedGraph(source),identify:true,chain:true})
  const text=source.snap.nodes.find(n=>n.id===positive)?.fields.find(f=>f.name==='text')?.value
  if(!text?.trim())throw Error('请先设置图片正向提示词。')
  const videoGuard={boundMedia:plan.media,videoSave:plan.save}
  const review=async()=>dispatch(video,{task:'review',expected:expectedGraph(video),...videoGuard})
  const before=await review()
  if(before.mismatches.length||before.blockers.some(b=>!b.endsWith('缺少参考图或参考视频 #'+plan.media)))
    throw Error('视频预检未通过。'+[...before.blockers,...before.mismatches].slice(0,4).join('、'))
  if(!confirm('按两页现有提示词接力一次？\n'+source.label+' · '+image.width+'×'+image.height+' · '+image.steps+' 步\n'+
    video.label+' · '+plan.resolution+' · '+plan.seconds+' 秒\n将读取任务 PNG 原件，按需上传到视频页 #'+plan.load+
    '，替换 #'+plan.media+' 参考图。网页可能自动保存。最多提交一次图片和一次视频，均可能扣除 RunningHub 积分。请保持两页和侧栏打开。'))return
  stopped=false
  $('stopChain').hidden=false
  const record={from,to,time:Date.now()}
  const check=()=>{if(stopped)throw Error('已停止接力。请核对已发出的任务。')}
  const save=async stage=>{
    record.stage=stage
    await chrome.storage.local.set({[chainKey]:record})
    showChain(record)
    notice(stage)
  }
  const run=async(t,kind,request)=>{
    const label=kind==='image'?'文生图':'图生视频'
    check()
    await save(label+' · 准备提交，请勿重复运行')
    check()
    const before=await readTaskList(t)
    check()
    const state=await dispatch(t,{task:'run',expected:expectedGraph(t),...request})
    if(before&&state.ticket&&state.waiting)await chrome.storage.session.set({['receipt:'+t.tabId]:{
      ticket:state.ticket,doc:before.doc,frame:t.doc,seen:before.items.map(item=>item.id),running:[]
    }})
    const done=await waitForTask(state,()=>dispatch(t,{task:'status'}),s=>{
      if(s.confirmed)record[kind]=s.id
      notice(label+' · '+s.phase+(s.confirmed?' · '+s.id:''))
    },check)
    await save(label+'完成')
    return done
  }
  try{
    record.proof={width:image.width,height:image.height,proof:image.proof}
    const done=await run(source,'image',{single:{id:positive,hash:image.hash,text},chain:{save:image.save,proof:image.proof}})
    check()
    await save('正在核对原始 PNG 和执行图')
    const {encoded}=await dispatch(source,{task:'original',ticket:done.ticket,id:done.id,node:image.save})
    const file=new Blob([Uint8Array.from(atob(encoded),c=>c.charCodeAt(0))],{type:'image/png'})
    const digest=await checkOriginal(file,image)
    check()
    record.digest=digest
    await save('正在核对视频页并交接原图')
    await withHandoff(video,async saved=>{
      if(saved)throw Error('视频页交接状态已变化。')
      await transferOriginal({video,plan,digest,encoded,check,
        read:name=>freshChain(video,name?{id:plan.load,name}:null),
        upload:async upload=>{
          const result=await dispatch(video,{upload})
          history.unshift({t:video,changes:[{id:plan.load,name:'image',old:plan.old,value:result.value}]})
          return result
        },
        write:async change=>{
          const changes=[change]
          await execute(video,changes,false,null,expectedGraph(video))
          history.unshift({t:video,changes})
        }
      })
    })
    check()
    const after=await review()
    if(after.blockers.length||after.mismatches.length)throw Error('接力后提交图核对失败。')
    record.videoRequested=true
    await run(video,'video',videoGuard)
    await save('两页执行完成，请在视频页查看成品')
  }catch(e){
    if(record.stage)await save(record.stage+' · 已停止，请核对任务与账单')
    throw e
  }finally{
    $('stopChain').hidden=true
    records()
    render(true)
  }
}))

const runners=new WeakMap()
function taskRows(){
  const root=$('tasks')
  $('single').disabled=false
  root.replaceChildren()
  $('execution').hidden=!targets.some(t=>!t.file)
  for(const t of targets.filter(t=>!t.file)){
    const row=el('article','',root),c=t.snap.capabilities
    el('b',t.label,row)
    if(writerOnly(t)){
      el('p','写作助手只读。整片规划时由 DeepSeek 优化提示词，不在此页运行 H3。',row)
      continue
    }
    handoffSummary(t,row)
    if(c.workflows)workflowPicker(t,row)
    if(rc){
      el('p',rcCheck(c),row)
      if(!c.prompt)el('p','此页没有提交图核对接口，请在机器中检查。',row)
    }
    const feedback=el('p',c.events?'等待页面事件':'页面未开放执行反馈，运行请使用网页按钮。',row)
    const expected=()=>expectedGraph(t)
    if(c.prompt){
      const report=el('p','',row)
      button(row,'核对提交图',async()=>{
        report.textContent=''
        const r=await dispatch(t,{task:'review',expected:expected()})
        report.textContent='提交图 '+r.count+' 个节点 · 核对 '+r.compared+' 项 · 跳过 '+r.skipped+' 项 · '+
          (!r.count?'提交图为空':r.blockers?.length?'已阻止提交 '+r.blockers.join('、'):r.mismatches.length?'不一致 '+r.mismatches.join('、'):r.compared?'已核对项一致':'没有可比对的参数')
        if(r.mapped?.length)report.textContent+=' · 已核对选项转换 '+r.mapped.join('、')
        if(r.warnings?.length)report.textContent+=' · 请检查 '+r.warnings.join('、')
        notice(r.blockers?.length?'发现阻止运行的问题，请检查提交图。':'已在页面内检查，没有提交生成。',!!r.blockers?.length)
      })
    }
    if(c.export)button(row,'下载画布',async()=>{
      const {data}=await dispatch(t,{structure:'read'})
      download(platform+'-'+t.tabId+'.json',JSON.stringify(data,null,2),'application/json')
    })
    if(!c.events)continue
    let active,stop,run,seq=0
    const matches=el('div','',row)
    const cards=el('div','',row,'observed')
    const savedKey='receipt:'+t.tabId
    async function forget(ticket){
      const stored=(await chrome.storage.session.get(savedKey))[savedKey]
      if(stored?.ticket===ticket)await chrome.storage.session.remove(savedKey)
    }
    let baseline=null
    async function observe(status){
      if(status.waiting&&status.ticket&&baseline?.ticket!==status.ticket){
        const saved=(await chrome.storage.session.get(savedKey))[savedKey]
        if(status!==active||!row.isConnected)return
        if(saved?.ticket===status.ticket&&saved.frame===t.doc)
          baseline={ticket:saved.ticket,doc:saved.doc,seen:new Set(saved.seen),running:new Set(saved.running)}
      }
      const prior=baseline
      compare.hidden=!(prior&&status.ticket===prior.ticket&&status.waiting&&!status.sending&&!status.confirmed)
      if(!prior||status.ticket!==prior.ticket||!status.waiting||status.confirmed){
        cards.replaceChildren()
        return
      }
      const list=await readTaskList(t)
      if(prior!==baseline||status!==active||!row.isConnected)return
      cards.replaceChildren()
      if(!list||list.doc!==prior.doc){
        el('p','暂时读不到原页面任务列表，请核对平台记录。',cards)
        return
      }
      const hint={
        watermark:'网页正在提示设置水印。请在网页处理后刷新状态，勿重复提交。',
        network:'网页响应失败，任务仍可能已受理。请核对记录，勿重复提交。',
        reload:'网页提示重新加载，暂时无法核实是否受理。请核对平台记录，勿重复提交。',
        loading:'网页任务列表仍在载入，暂时没有记录不能证明提交失败。'
      }[list.hint]
      if(hint)el('p',hint,cards)
      // An empty pre-submit list may mean that history hasn't loaded yet.
      // Keep IDs actually seen in progress separate from late finished cards.
      const unseen=list.items.filter(item=>!prior.seen.has(item.id))
      const fresh=unseen.filter(item=>!item.other)
      const size=prior.running.size
      if(unseen.length!==fresh.length){
        for(const item of unseen)if(item.other)prior.running.delete(item.id)
        el('p','工作流名称不一致，已单独排除 '+(unseen.length-fresh.length)+' 条。若有改名，请核对网页时间与编号，勿重复提交。',cards)
      }
      if(!hint&&!unseen.length&&!prior.running.size){
        const state=list.items.length?'任务列表只有提交前的记录':'当前任务列表为空'
        el('p',state+'。请按工作流、时间和任务号核对，勿重复提交。',cards)
      }
      const changed=prior.running.size!==size
      for(const item of fresh){
        if(prior.running.size<30&&['排队中','生成中'].includes(item.phase))prior.running.add(item.id)
      }
      if(changed||prior.running.size!==size){
        const {ticket,doc,seen,running}=prior
        await chrome.storage.session.set({[savedKey]:{ticket,doc,frame:t.doc,seen:[...seen],running:[...running]}}).catch(()=>{})
        if(prior!==baseline||status!==active||!row.isConnected)return
      }
      const describe=item=>item.phase+(item.stamp?' · '+item.stamp:'')
      const current=new Map(fresh.map(item=>[item.id,describe(item)]))
      if(prior.running.size){
        el('b','提交后见过排队或生成 · 待核对',cards)
        for(const id of [...prior.running].slice(0,6))
          el('p',id+' · '+(current.get(id)||'任务卡暂时不可见，请核对网页'),cards)
      }
      const uncertain=fresh.filter(item=>!prior.running.has(item.id))
      if(uncertain.length){
        const more=el('details','',cards)
        el('summary','未见执行过程 · 可能是历史任务（'+uncertain.length+'）',more)
        for(const item of uncertain.slice(0,6))el('p',item.id+' · '+describe(item),more)
      }
      if(prior.running.size||uncertain.length)
        el('p','可能包含其他会话的任务。请核对网页编号和成品，勿重复提交。',cards)
    }
    // Recover evidence from an already-open sibling without replacing the
    // source document, authorizing a retry or claiming an outer task ID.
    const siblings=el('div','',row,'siblings')
    const compare=button(row,'核对同工作流其他页',async()=>{
      const ticket=active?.ticket,prior=baseline
      siblings.replaceChildren()
      if(!ticket||ticket!==prior?.ticket||active.confirmed||!active.waiting)return
      const source=await chrome.tabs.get(t.tabId)
      if(source.url!==t.url)throw Error('原页面已变化，请先核对网页任务列表。')
      const path=new URL(t.url)
      const same=tab=>{
        if(!tab.url||tab.id===t.tabId||tab.windowId!==source.windowId||tab.discarded)return false
        const u=new URL(tab.url)
        return u.origin===path.origin&&u.pathname===path.pathname
      }
      const peers=(await chrome.tabs.query({windowId:source.windowId})).filter(same)
      if(!peers.length){
        el('p','未找到同一工作流的其他活动页。可用 Chrome 复制原标签页，等待任务列表加载后再核对。',siblings)
        return
      }
      const records=await Promise.all(peers.map(tab=>readTaskList({tabId:tab.id,url:tab.url,embedded:true})))
      if(!row.isConnected||active?.ticket!==ticket||!active.waiting||active.confirmed||baseline!==prior)return
      const found=new Set()
      let missing=0
      records.forEach((record,i)=>{
        if(!record||!record.items.length||record.hint)missing++
        for(const item of record?.items||[]){
          if(!item.named||item.other||!item.stamp||prior.seen.has(item.id)||found.has(item.id))continue
          found.add(item.id)
          if(found.size>8)continue
          const tab=peers[i]
          el('p',item.id+' · '+item.stamp+' · '+item.phase,siblings)
          button(siblings,'查看核对页 '+String(tab.id).slice(-5),async()=>{
            const current=await chrome.tabs.get(tab.id)
            if(!same(current)||current.url!==tab.url)throw Error('核对页已变化，请重新核对。')
            await chrome.tabs.update(tab.id,{active:true})
          })
        }
      })
      el('p','已查 '+peers.length+' 页，其中 '+missing+' 页列表不完整。'+
        (found.size?'发现 '+found.size+' 条待核对记录，最多展示 8 条。可能包含旧任务，请对照提交时间、编号和原图。':'未发现可核对的新记录。')+
        '未认领任务，勿重复提交。',siblings)
    })
    compare.hidden=true
    const ledger=el('a','打开任务与账单 ↗',row)
    ledger.href='https://www.runninghub.cn/call-api/bill-task'
    ledger.target='_blank'
    ledger.rel='noopener noreferrer'
    ledger.hidden=true
    const guidance=el('p','按发起时间、工作流和任务号核对。账单可能早于成品卡片，响应失败也可能已扣积分。',row)
    guidance.hidden=true
    const release=button(row,'结束跟踪',async()=>{
      const ticket=active?.ticket
      if(!ticket||!confirm('已在网页核对该任务已结束或未被接受？结束跟踪不会取消网页任务，若任务仍在运行，重新提交可能重复扣费。'))return
      show(await dispatch(t,{task:'release',ticket}))
      await forget(ticket).catch(()=>{})
      notice('已结束本次跟踪，没有发送新的运行请求。')
    })
    release.hidden=true
    const show=s=>{
      seq++
      if(s.ticket!==active?.ticket||!s.waiting||s.confirmed){
        siblings.replaceChildren()
        compare.hidden=true
      }
      ledger.hidden=guidance.hidden=!(s.waiting&&!s.confirmed&&new URL(t.url).origin==='https://www.runninghub.cn')
      active=s
      if(!s.waiting||s.confirmed)cards.replaceChildren()
      feedback.textContent=s.phase+(s.confirmed?' · '+s.id:'')+(s.time?' · '+new Date(s.time).toLocaleTimeString():'')
      if(stop)stop.hidden=!s.active||!s.confirmed||s.stopping
      if(run)run.disabled=s.active||s.waiting
      if(targets.length===1&&row.isConnected)$('single').disabled=Boolean(s.active||s.waiting)
      release.hidden=s.sending||!(s.waiting||s.active)
      matches.replaceChildren()
      if(s.confirmed&&s.failure?.kind){
        const {node,hint,change}=failureAdvice(t.snap.nodes,s.failure)
        const diagnosis={ticket:s.ticket,id:s.id,...s.failure}
        const check=async(select=false)=>{
          if(plans.length)throw Error('请先处理已有预览。')
          return dispatch(t,{diagnosis,expected:expected(),...(select?{select:[node.id]}:{})})
        }
        el('p',hint,matches)
        if(node)button(matches,'定位失败节点',async()=>{
          const {selected}=await check(true)
          t.snap.selected=selected
          await chrome.tabs.update(t.tabId,{active:true})
          render(true)
          notice('已选中失败节点 #'+node.id+'，未修改参数。')
        })
        const tiling=change?.name==='highres_tiling'
        if(change)button(matches,tiling?'预览关闭高分辨率分块':'预览批量降为 1',async()=>{
          if(!scoped(t).some(n=>n.id===change.id))throw Error('请先将 #'+change.id+' 纳入操作范围。')
          await check()
          const plan=build(t,{summary:tiling?'仅关闭分块开关，保留模式值。可能增加显存占用，应用后不会自动运行。':'尝试降低 #'+change.id+' 的内存占用，每批只生成一张。应用后不会自动运行。',changes:[change]})
          preview([{...plan,diagnosis}])
        })
      }
      for(const item of s.candidates||[]){
        el('p','待核对 · '+item.id+' · '+item.phase,matches)
        button(matches,'匹配此回执',async()=>{
          if(!confirm('已核对「'+t.label+'」网页中的任务编号是 '+item.id+'？'))return
          show(await dispatch(t,{task:'match',id:item.id,ticket:s.ticket}))
        })
      }
    }
    const update=async()=>{
      const rev=++seq,s=await dispatch(t,{task:'status'})
      if(rev===seq&&row.isConnected){show(s);await observe(s)}
    }
    button(row,'刷新状态',update)
    if(c.run)runners.set(t,single=>lockChain(async()=>{
      if(!row.isConnected)throw Error('运行面板已变化，请重新读取。')
      if(plans.some(p=>p.t===t&&p.changes.length))throw Error('当前预览尚未应用，先应用或关闭预览。')
      await checkChain(t)
      if(!single&&!confirm('在「'+t.label+'」提交一次生成任务？将使用 '+platform+' 算力，可能产生费用。'))return
      notice('正在请求运行，请勿重复提交。')
      const before=await readTaskList(t)
      const boundMedia=await reserveHandoff(t)
      if(boundMedia)handoffSummary(t,row)
      const status=await dispatch(t,{task:'run',expected:expected(),...(boundMedia?{boundMedia}:{}),...(single?{single}:{})})
      baseline=before&&status.ticket?{doc:before.doc,ticket:status.ticket,seen:new Set(before.items.map(item=>item.id)),running:new Set()}:null
      show(status)
      if(baseline&&status.waiting){
        const {ticket,doc,seen}=baseline
        await chrome.storage.session.set({[savedKey]:{ticket,doc,frame:t.doc,seen:[...seen]}}).catch(()=>{})
      }
      notice(status.confirmed?'已收到任务编号，详见运行与反馈。':'尚未确认受理，请对照网页任务列表，勿重复提交。',!status.confirmed)
      await observe(status)
    }))
    if(c.run)run=button(row,'运行一次',()=>runners.get(t)())
    if(c.stop){
      stop=button(row,'中断当前任务',async()=>{
        const {id,ticket}=active||{}
        if(!id||!confirm('中断「'+t.label+'」当前任务 '+id+'？请核对网页中正在执行的任务编号。'))return
        show(await dispatch(t,{task:'stop',id,ticket}))
      })
      stop.hidden=true
    }
    const track=async()=>{
      if(!row.isConnected)return
      try{
        if(!document.hidden&&!busy)await update()
      }catch{feedback.textContent='画布已切换或断开，请重新读取。';return}
      if(row.isConnected)setTimeout(track,active?.active||active?.waiting?2300:8000)
    }
    track()
  }
}
async function readSelected(requireAll=false){
  const checked=tabs.filter(t=>t.box.checked)
  if(!checked.length)throw Error('请先勾选工作流标签页。')
  reset()
  notice('正在读取所选画布…')
  const results=await Promise.allSettled(checked.map(t=>probe(t)))
  const lines=[]
  let switched=false
  for(const [i,r] of results.entries()){
    if(r.status!=='rejected')continue
    const old=checked[i]
    const match=await sameWorkflowPage(old,tabs,r.reason)
    if(!match||!old.box.checked||match.tab.box.checked)continue
    const note=old.label+' 暂不可读。同一工作流已有可用页面 '+match.target.label+'（'+match.target.snap.nodes.length+' 个节点）。'
    if(!confirm(note+'\n改选并只读检查该页？不会刷新原页、发送指令或转移任务。'))continue
    old.box.checked=false
    match.tab.box.checked=true
    results[i]={status:'fulfilled',value:match.target}
    lines.push(note)
    switched=true
  }
  if(switched)syncCanvasList()
  results.forEach((r,i)=>{
    if(r.status==='fulfilled'){
      targets.push(r.value)
      lines.push(r.value.label+' · '+r.value.snap.nodes.length+' 个节点')
      if(rc)lines.push(rcCheck(r.value.snap.capabilities),migrationHint(r.value.snap))
      else if(r.value.snap.nodes.some(n=>n.type==='XuanXuanLoopStart'))
        lines.push('检测到旧版轩轩循环。参考分镜请打开「AI影视分镜出图-智驾参考版」，点自动选画布。')
    }else lines.push(checked[i].label+' · '+r.reason.message)
  })
  $('status').textContent=lines.join('\n')
  if(requireAll&&targets.length!==checked.length){
    targets=[]
    render()
    throw Error('部分画布未读到，已停止。请核对勾选和读取结果，未发送指令。')
  }
  render()
  if(switched&&requireAll)throw Error('已切换到同一工作流的可读页面。请先核对标签，再点发送。尚未发送指令。')
  notice('成功读取 '+targets.length+' / '+checked.length+' 个页面，仅对读取成功的页面生成方案。',targets.length!==checked.length)
}
$('read').onclick=job(()=>readSelected())
async function loadFile(data,name){
  const file=fileGraph(data,name),snap=await canvas({},file)
  if(!snap?.nodes)throw Error(snap?.error || '无法读取文件')
  if(lastFile?.dirty && !confirm('当前文件副本尚未下载。确定放弃这些修改并打开另一份文件吗？'))return false
  reset()
  for(const t of tabs)t.box.checked=false
  syncCanvasList()
  history=history.filter(r=>!r.t.file)
  records()
  lastFile={file,snap,label:name}
  $('resume').hidden=false
  targets=[lastFile]
  $('status').textContent='文件模式 · '+name+' · '+snap.nodes.length+' 个节点'+(rc?'\n'+migrationHint(snap):'')
  render()
  notice('仅修改内存中的副本。完成后请下载保存。')
  return true
}
$('resume').onclick=()=>{
  reset()
  for(const t of tabs)t.box.checked=false
  syncCanvasList()
  targets=[lastFile]
  $('status').textContent='文件模式 · '+lastFile.label
  render()
  notice('已恢复当前文件副本。')
}
$('demo').onclick=job(async()=>{
  if(!await loadFile({'3':{class_type:'KSampler',inputs:{steps:20,cfg:7,seed:42,positive:['6',0]}},'6':{class_type:'CLIPTextEncode',inputs:{text:'海边的日落'}}},'练习示例.json'))return
  $('instruction').value='把步数改为 28'
  mode(false)
})
$('import').onclick=()=>$('file').click()
$('file').onchange=job(async()=>{
  const f=$('file').files[0]
  $('file').value=''
  if(!f)return
  const raw=await f.text()
  const data=decode(raw)
  await loadFile(data,f.name)
})
$('export').onclick=()=>{
  const file=targets[0].file
  download(file.name.replace(/\.json$/i,'')+'-智驾.json',JSON.stringify(file.data,null,2),'application/json')
  targets[0].dirty=false
}

function syncComposer(){
  const count=editableTargets().length
  $('composer').classList.toggle('beforeRead',!count)
  const film=isFilm()
  $('autoCanvas').hidden=rc||film&&!attachments.length
  $('generate').hidden=rc&&targets.length>0&&!count||film&&!!attachments.length
  $('generate').textContent=film?'规划整片 · 自动选画布':!count&&targets.length?'写作助手只读 · 选画布':count
    ?ai?'发送给 DeepSeek · '+count+' 个请求':'预览修改'
    :ai?'读取并发送给 DeepSeek':'读取并预览'
  $('instruction').placeholder=ai
    ?count?'可拖入文件或粘贴截图。例：参考这张图，改写正向提示词。':'向 DeepSeek 提问或描述修改需求。\n例如：这两个工作流怎样联动？'
    :'把步数改为 28\n或输入 #3 cfg=6.5'
}
function mode(enabled){
  ai=enabled
  $('attach').hidden=$('currentModel').hidden=!ai
  if(!ai&&attachments.length)setFiles([])
  cancel()
  $('local').setAttribute('aria-pressed',String(!ai))
  $('ai').setAttribute('aria-pressed',String(ai))
  $('privacy').hidden=!ai
  syncComposer()
  $('auto').textContent=ai?'发送给 DeepSeek 并自驾一次':'本地自驾一次'
  $('hint').textContent=ai?'每个工作流单独发送指令、节点信息、连线和可编辑值（含提示词），按 API 用量计费。':'无需密钥。每行一条指令，支持节点编号。'
  $('chips').replaceChildren()
  for(const cmd of ai?['解释工作流','优化正向提示词','调整为竖图 9:16']:['步数=28','宽度=1024','cfg=6.5']){
    button($('chips'),cmd,()=>{$('instruction').value=cmd;cancel();updateData()})
  }
  updateData()
}
function build(t,plan){
  if(plan.changes?.some(c=>t.snap.nodes.find(n=>n.id===String(c.id))?.fields.some(f=>f.name===c.name&&f.media)))
    throw Error('请在加载节点中单独选择素材。')
  return {t,summary:String(plan.summary || ''),changes:validate(scoped(t),plan)}
}
async function structurePlan(t,op){
  if(op.action==='select'){
    const pool=scoped(t)
    const selected=op.ids.map(id=>pool.find(n=>n.id===id))
    if(!selected.length||selected.some(n=>!n))throw Error('有节点不在当前范围内，请核对编号。')
    return {t,op,summary:'仅选中这些节点，不修改工作流。',changes:[{id:op.ids[0],name:'选择节点',
      old:t.snap.selected.map(id=>'#'+id).join('、')||'无选中节点',value:selected.map(n=>'#'+n.id+' '+n.title).join('\n')}]}
  }
  const before=t.file?t.file.data:(await dispatch(t,{structure:'read'})).data
  const {data,change}=editGraph(before,op,new Set(scoped(t).map(n=>n.id)))
  return {t,op,before:JSON.stringify(before),after:JSON.stringify(data),changes:[change],
    summary:'结构调整 · '+change.name+'。请先核对端口与影响范围。'}
}
async function applyStructure(p,undo=false){
  const {t}=p,expected=undo?p.after:p.before,next=decode(undo?p.before:p.after)
  if(t.file){
    if(JSON.stringify(t.file.data)!==expected)throw Error('文件内容已经变化，请重新预览。')
    const file=fileGraph(next,t.file.name)
    const snap=await canvas({},file)
    if(!snap?.nodes)throw Error(snap?.error||'结构修改后无法读取节点。')
    t.file=file
    t.snap=snap
  }else{
    const result=await dispatch(t,{structure:'replace',before:decode(expected),after:next})
    if(!undo)p.after=JSON.stringify(result.data)
    t.snap=await reread(t)
  }
}
function preview(list){
  hideRoutes()
  plans=list
  const root=$('diff')
  root.replaceChildren()
  $('preview').hidden=false
  const count=plans.filter(p=>p.changes.length).length
  $('summary').textContent='有 '+count+' 个工作流可修改'
  $('apply').hidden=count<2 || list.some(p=>p.op)
  for(const p of plans){
    const art=el('article','',root)
    el('b',p.t.label,art)
    el('p',p.summary,art)
    for(const c of p.changes){
      const row=el('div','',art,'change')
      el('b','#'+c.id+' · '+c.name,row)
      el('div','原值　'+c.old,row)
      el('div','新值　'+c.value,row)
    }
    if(p.op?.action==='select'){
      button(art,'选中这些节点',async()=>{
        const t=p.t
        if(t.file)t.snap.selected=[...p.op.ids]
        else t.snap.selected=(await dispatch(t,{select:p.op.ids})).selected
        const remaining=plans.filter(x=>x!==p)
        render()
        if(remaining.length)preview(remaining)
        else if(targets.length===1){$('scope').value='selected';params()}
        notice('已选中 '+t.snap.selected.length+' 个节点。'+(targets.length===1?'操作范围已限定为选中节点。':'如需限定范围，请在各页选中后切换操作范围。'))
      }).className='primary'
      continue
    }
    if(p.op)button(art,'下载原始备份',()=>download('before-'+p.op.action+'.json',p.before,'application/json'))
    if(p.changes.length)button(art,p.t.file?'应用到副本':'应用到此页',()=>commit([p])).className='primary'
  }
  $('preview').scrollIntoView({block:'nearest'})
  notice(count?'请核对每页的新旧值。':'没有待应用的修改，请查看说明。')
}
async function generate(drive=false,runImage=false){
  if(isFilm()||targets.length&&!editableTargets().length&&!drive)return openCreator()
  const goal=$('instruction').value.trim()
  if(rc&&!targets.some(t=>t.file)&&filmIntent(goal))throw Error('此入口支持单次画布操作。整片接力暂未接入 RunComfy，请先描述单镜需求。')
  if(!goal||sensitive(goal))return generatePlan(drive,runImage)
  const item=conversation(goal,ai?'ai':'local',{pro:true,attachment:!!attachments.length})
  await remember(item)
  try{await generatePlan(drive,runImage,item)}
  catch(e){
    item.error=reply(e.message)
    await remember(item)
    throw e
  }
}
async function generatePlan(drive,runImage,item){
  let single=null
  cancel()
  const instruction=$('instruction').value
  if(!instruction.trim())throw Error('请先输入指令。')
  const firstRead=!targets.length
  if(firstRead){
    if(drive)throw Error('请先读取画布并核对允许自驾的参数。')
    await readSelected(true)
  }
  const pagesToEdit=editableTargets()
  if(!pagesToEdit.length)throw Error(rc?'请选择有输出的 RunComfy 画布。':'写作助手只读。创作需求请点「自动选画布」，只改参数请选择生成画布。')
  const {key,model=defaultModel,modelList}=ai?await connection(true):{}
  if(ai && !key){settings();throw Error('先设置密钥，再点击发送。')}
  if(ai&&model!==shownModel)throw Error('智驾模型已在其他窗口更改，请核对后重新发送。')
  const images=ai?attachments.filter(a=>a.url).map(a=>a.url):[]
  if(images.length&&!supportsImages(model,modelList))throw Error('当前模型未声明支持图片，请切换到 Flash 或移除图片。')
  const requests=ai?pagesToEdit.map(t=>payload(scoped(t),instruction,references(),attachedData(attachments))):[]
  if(requests.some(data=>data.length>90000))throw Error('文字和节点合计过长，请减少附件或缩小节点范围。')
  const attachmentNote=attachments.length?'本次将把 '+attachments.length+' 个附件发给 DeepSeek，每个工作流各收到一份。':''
  const boxes=[...$('allowed').querySelectorAll('input:checked')]
  const allowed=new Set(boxes.map(b=>b.field))
  if(drive){
    if(!allowed.size)throw Error('请先勾选本次允许自驾的参数。')
    if(!pagesToEdit.every(t=>scoped(t).some(n=>n.fields.some(f=>allowed.has(f)))))throw Error('请为每个目标至少选择一项，或重新选择页面。')
    const scope=pagesToEdit.map(t=>t.label+'\n'+scoped(t).flatMap(n=>n.fields.filter(f=>allowed.has(f)).map(f=>'#'+n.id+' '+f.name)).join('、')).join('\n')
    let action='不会提交生成。'
    if(runImage){
      const t=pagesToEdit[0],ns=scoped(t)
      const field=ns[0]?.fields.find(f=>f.name==='text')
      if(pagesToEdit.length!==1||!runners.has(t)||ns.length!==1||ns[0].type!=='CLIPTextEncode'||allowed.size!==1||!allowed.has(field))
        throw Error('请选择单个正面 CLIP 节点，且只勾选 text。')
      const id=ns[0].id
      const {image}=await dispatch(t,{task:'review',expected:expectedGraph(t),single:{id}})
      if(!image?.hash)throw Error('页面不支持单图核对。')
      single={id,hash:image.hash}
      action='将提交一次 '+platform+' 生成，消耗算力。单张 '+image.width+'×'+image.height+'，'+image.steps+' 步。不会自动重试。'
    }
    if(!confirm('仅本次自动修改勾选的参数？'+(ai?'将向 DeepSeek 的 '+model+' 发送 '+pagesToEdit.length+' 个请求并产生 API 用量。':'')+attachmentNote+(pagesToEdit[0].file?'仅写入文件副本。':'网页可能自动保存。')+action+'\n'+scope))return
    for(const b of boxes)b.checked=false
  }
  if(ai&&firstRead){
    const pages=pagesToEdit.map(t=>t.label+' · '+scoped(t).length+' 个节点').join('\n')
    const extra=references().length?'另含 '+references().length+' 条已选参考。':''
    if(!confirm('向 DeepSeek（'+model+'）发送 '+requests.length+' 个请求？\n'+pages+
      '\n将发送指令、节点、连线和可编辑值（含提示词）。'+attachmentNote+extra+
      '\n会消耗 API 额度，仅生成预览。取消后可调整范围。')){
      notice('已读取画布，未发送。可先核对节点和附件。')
      return
    }
  }else if(!drive&&attachmentNote&&!confirm(attachmentNote+'共 '+pagesToEdit.length+' 个请求，可能产生 API 费用。确认发送？'))return
  if(attachmentNote)setFiles([])
  const list=[]
  for(const [index,t] of pagesToEdit.entries()){
    notice('正在生成方案 '+(list.length+1)+' / '+pagesToEdit.length)
    try {
      const nodes=scoped(t)
      const op=!ai && parseOperation(instruction)
      const plan=op?{op}:ai?await ask(key,model,requests[index],images):localPlan(nodes,instruction)
      if(ai&&plan.op&&!['connect','disconnect','note','group'].includes(plan.op.action))throw Error('AI 不能执行此结构操作。')
      if(plan.op && plan.changes?.length)throw Error('请将结构和参数操作分开发送。')
      list.push(plan.op?await structurePlan(t,plan.op):build(t,plan))
    }catch(e){list.push({t,summary:'未生成方案 · '+e.message,changes:[]})}
  }
  if(item){
    item.answer=reply(list.map((p,i)=>'画布 '+(i+1)+' · '+p.summary).join('\n'))
    await remember(item)
  }
  if(!drive)return preview(list)
  if(list.some(p=>p.op||!p.changes.length||p.changes.some(c=>!allowed.has(p.t.snap.nodes.find(n=>n.id===c.id)?.fields.find(f=>f.name===c.name))))){
    preview(list)
    notice('有页面无改动、规划失败或超出授权范围。全部停在预览，未写入。',true)
    return
  }
  if(single&&(list[0].changes.length!==1||!list[0].changes[0].value?.trim()))
    throw Error('单图模式需要一个非空的新提示词。')
  const written=await autopilot(list)
  if(single&&written){
    const {t,changes}=list[0]
    await runners.get(t)({...single,text:changes[0].value})
  }
}
$('generate').onclick=job(()=>generate())
$('auto').onclick=job(()=>generate(true))
$('single').onclick=job(()=>generate(true,true))
async function autopilot(list){
  const done=[]
  try{
    for(const p of list){
      const {t,changes}=p
      const before=t.file?await canvas({},t.file):await reread(t)
      if(before.token!==t.snap.token||changes.some(c=>before.nodes.find(n=>n.id===c.id)?.fields.find(f=>f.name===c.name)?.value!==c.old))
        throw Error('参数或工作流已变化，请重新读取。')
    }
    for(const p of list){
      const {t,changes}=p
      notice('正在自驾并核对第 '+(done.length+1)+' 页…')
      if(t.file)p.before=JSON.stringify(t.file.data)
      await execute(t,changes)
      done.push(p)
      if(t.file)p.after=JSON.stringify(t.file.data)
      const fresh=t.file?await canvas({},t.file):await reread(t)
      if(fresh.token!==t.snap.token||changes.some(c=>fresh.nodes.find(n=>n.id===c.id)?.fields.find(f=>f.name===c.name)?.value!==c.value))
        throw Error('节点回读未通过。')
      t.snap=fresh
    }
  }catch(e){
    const failed=[]
    for(const p of done.reverse()){
      try{
        if(p.t.file)await applyStructure(p,true)
        else await execute(p.t,p.changes.map(c=>({...c,old:c.value,value:c.old})),true)
      }catch{failed.push(p.t.label);history.unshift(p)}
    }
    records();render(true)
    notice('自驾停止。'+e.message+(failed.length?' 需手动检查回滚结果 '+failed.join('、'):' 已回退此前成功写入的页面。'),true)
    return
  }
  for(const p of done){
    if(p.t.file)p.t.dirty=true
    history.unshift(p)
  }
  records();render(true)
  notice('自驾完成，已回读核对 '+done.length+' 个工作流、'+done.reduce((a,p)=>a+p.changes.length,0)+' 项参数。未提交生成。')
  return true
}
async function commit(batch){
  if(batch.some(p=>writerOnly(p.t)))throw Error('写作助手为只读画布。')
  for(const p of batch)if(p.op?.action==='remove'&&!confirm('确认在「'+p.t.label+'」执行以下删除？\n'+p.changes[0].value))return
  const errors=[]
  for(const p of batch){
    try {
      if(p.op)await applyStructure(p)
      else {
        if(p.t.file)p.before=JSON.stringify(p.t.file.data)
        if(p.handoff)await withHandoff(p.t,async saved=>{
          if(saved?.sent)throw Error(pendingNotice)
          if(saved?.id!==p.binding)throw Error('交接记录有变化，请重新读取。')
          await execute(p.t,p.changes,false,null,p.handoff)
        })
        else await execute(p.t,p.changes,false,p.diagnosis)
        if(p.t.file)p.after=JSON.stringify(p.t.file.data)
      }
      if(p.t.file)p.t.dirty=true
      delete p.handoff
      history.unshift(p)
      plans=plans.filter(x=>x!==p)
    }catch(e){errors.push(p.t.label+' · '+e.message)}
  }
  records()
  render(true)
  if(plans.length)preview(plans)
  else cancel()
  notice('已应用 '+(batch.length-errors.length)+' / '+batch.length+' 个工作流。'+(errors.join(' / ') || (targets[0].file?'请下载副本。':'请在网页核对并保存。')),!!errors.length)
}
function records(){
  const root=$('records')
  root.replaceChildren()
  $('history').hidden=!history.length
  const shown=new Set()
  for(const p of history){
    const t=p.t, tag=t.doc || t
    if(shown.has(tag))continue
    shown.add(tag)
    const art=el('article','',root)
    el('b',t.label+' · '+p.changes.length+' 项',art)
    const details=el('details','',art)
    el('summary','查看修改记录',details)
    for(const c of p.changes)el('p','#'+c.id+' '+c.name+'\n'+c.old+' → '+c.value,details)
    if(p.op)button(art,'下载操作前备份',()=>download('before-'+p.op.action+'.json',p.before,'application/json'))
    button(art,'撤销上次修改',async()=>{
      const reverse=p.changes.map(c=>({...c,value:c.old,old:c.value}))
      if(p.op||t.file)await applyStructure(p,true)
      else await execute(t,reverse,true)
      if(t.file)t.dirty=true
      history=history.filter(h=>h!==p)
      cancel()
      records()
      if(targets.includes(t))render(true)
      else if(targets.some(x=>x.doc===t.doc))reset()
      notice('已撤销 '+t.label+' 的上一次修改。')
    })
  }
}
let shownModel=defaultModel, shownVision=true, draftList, pendingLookup
function showModel(id=defaultModel,list){
  shownModel=id
  shownVision=supportsImages(id,list)
  $('currentModel').textContent=id+' · '+(shownVision?'图文':'文本')+' · 更换'
  updateData()
}
async function syncModel(){
  const {model,modelList}=await connection().catch(()=>({}))
  showModel(model,modelList)
}
chrome.storage.onChanged.addListener((changes,area)=>{
  if(area==='session'&&(changes.model||changes.modelList||changes.connectionRevision))syncModel()
})
syncModel()

function modelNotice(message,error=false){
  $('modelState').textContent=message
  $('modelState').className=error?'error':''
}
function renderModels(list,selected){
  draftList=list
  const options=list?.items||builtins
  const menu=$('model')
  menu.replaceChildren()
  for(const {id,name} of options)menu.add(new Option((name&&name!==id?name+' · '+id:id)+(supportsImages(id,list)?' · 图文':''),id))
  const missing=!options.some(m=>m.id===selected)
  if(missing){
    const empty=new Option('请选择模型','')
    empty.disabled=true
    menu.add(empty,0)
  }
  menu.value=missing?'':selected
  const summary=list?'已获取 '+options.length+' 个模型 · '+new Date(list.time).toLocaleTimeString():'内置列表，点击刷新查询最新模型。'
  modelNotice(missing?'当前模型不在列表中，请重新选择。':summary,missing)
}
function rememberHint(){
  $('rememberHint').textContent=$('rememberKey').checked?
    '本机加密保存，重启后自动使用。能使用此 Chrome 个人资料的人也能调用。':
    '仅限本次会话。保存后会删除本机记住的设置，重启需重新填写。'
}
$('rememberKey').onchange=rememberHint
async function settings(){
  if($('settings').open)return
  const info=await connection().catch(e=>({error:e.message}))
  $('key').value=''
  $('rememberKey').checked=info.remember||!info.hasKey&&!info.model
  rememberHint()
  $('keyState').textContent=info.error||(info.hasKey?
    (info.remember?'此设备已记住密钥。':'本次会话已设置。')+'留空继续使用。':'尚未设置密钥。')
  renderModels(info.modelList,info.model||defaultModel)
  $('settings').showModal()
}
function setLookup(controller){
  pendingLookup=controller
  for(const id of ['save','key','rememberKey','model','refreshModels','clear'])$(id).disabled=!!controller
  $('refreshModels').textContent=controller?'刷新中…':'刷新模型'
}
const validKey=k=>/^sk-[a-z0-9_-]+$/i.test(k)
$('key').oninput=()=>{
  if(draftList)renderModels(null,$('model').value)
}
$('refreshModels').onclick=async()=>{
  if(pendingLookup)return
  const controller=new AbortController()
  setLookup(controller)
  const timer=setTimeout(()=>controller.abort(),12000)
  try{
    const key=$('key').value.trim()||(await connection(true)).key
    if(!key||!validKey(key))return modelNotice('请先输入有效的 DeepSeek API Key。',true)
    modelNotice('正在查询 DeepSeek 模型列表…')
    const items=await listModels(key,controller.signal)
    if(pendingLookup===controller)renderModels({items,time:Date.now()},$('model').value)
  }catch(e){
    if(pendingLookup===controller)modelNotice(e.message+' 已保留原列表。',true)
  }finally{
    clearTimeout(timer)
    if(pendingLookup===controller)setLookup(null)
  }
}
$('model').onchange=()=>modelNotice('已选 '+$('model').value+'，保存后生效。')
$('save').onclick=async()=>{
  const key=$('key').value.trim(),model=$('model').value
  if(key&&!validKey(key))return modelNotice('请检查密钥格式。',true)
  if(!model)return modelNotice('请先选择智驾模型。',true)
  const remember=$('rememberKey').checked
  await changeConnection(async()=>{
    const hasKey=await saveConnection({key,model,modelList:draftList||null,remember})
    showModel(model,draftList)
    notice((remember?(hasKey?'已在此设备记住密钥和模型':'已在此设备记住模型，尚无密钥'):'已保存本次会话设置')+' · '+model)
  })
}
let saving=false
async function changeConnection(fn){
  if(saving||pendingLookup)return
  saving=true
  const controls=[...$('settings').querySelectorAll('button,input,select')]
  controls.forEach(c=>c.disabled=true)
  try{
    await fn()
    $('key').value=''
    $('settings').close()
  }catch{
    modelNotice('设置未能完整更新，请重新打开连接设置核对。',true)
  }finally{
    saving=false
    controls.forEach(c=>c.disabled=false)
  }
}
$('settings').oncancel=e=>{if(saving)e.preventDefault();else $('key').value=''}
$('clear').onclick=()=>changeConnection(async()=>{
  await clearConnection()
  showModel()
  notice('已清除此设备和本次会话的密钥、模型与列表。')
})
$('settings').onclose=()=>{
  if($('settings').open)return
  pendingLookup?.abort()
  setLookup(null)
  draftList=null
  $('key').value=''
}
$('close').onclick=()=>{$('key').value='';$('settings').close()}
$('setup').onclick=$('currentModel').onclick=settings
$('refresh').onclick=job(refresh)
$('scope').onchange=()=>{cancel();params()}
$('instruction').oninput=()=>{cancel();updateData()}
$('ai').onclick=()=>mode(true)
$('local').onclick=()=>mode(false)
$('cancel').onclick=cancel
$('apply').onclick=job(()=>commit(plans.filter(p=>p.changes.length)))
const resumeChat=conversations({pro:true,run:job,before:()=>{
  if(targets.some(t=>t.dirty))throw Error('请先下载已修改的文件副本。')
},restore:item=>{
  if((plans.length||attachments.length||$('instruction').value.trim()&&$('instruction').value.trim()!==item.goal)&&
    !confirm('用历史指令替换当前输入？将清除附件和修改预览。'))return
  setFiles([])
  $('instruction').value=item.goal
  mode(item.brain==='ai')
  $('instruction').focus()
  notice(item.attachment?'已恢复指令，请重新添加附件并核对画布。':'已恢复指令，请核对当前画布后再发送。')
}})
mode(true)
job(async()=>{await refresh();if(!rc)await resumeChat()})()
if(location.hash==='#settings')settings()

if(!rc)workflowMenu()
