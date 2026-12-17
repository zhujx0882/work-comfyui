import {canvas} from './canvas.js'
import {localPlan,validate,payload,ask} from './plan.js'
import {fileGraph} from './file.js'

const $=id=>document.getElementById(id)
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
let busy=false, targets=[], plans=[], history=[], ai=false, tabs=[], lastFile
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
  cancel()
  $('diagnostics').hidden=true
  targets=[]
  $('editor').hidden=$('export').hidden=true
  $('data').textContent=''
  $('params').replaceChildren()
  $('status').textContent='请勾选目标页面，再读取画布。'
}
async function refresh(){
  reset()
  tabs=await chrome.tabs.query({url:['https://*.runninghub.cn/*','https://*.runninghub.ai/*']})
  const [current]=await chrome.tabs.query({active:true,currentWindow:true})
  $('tabs').replaceChildren()
  for(const [i,t] of tabs.entries()){
    const row=el('label','',$('tabs'))
    const box=el('input','',row)
    box.type='checkbox'
    box.checked=t.id===current?.id || tabs.length===1
    box.onchange=reset
    t.box=box
    t.label='页 '+String(t.id).slice(-5)+' · '+(t.title || new URL(t.url).hostname)
    el('span',t.label,row).title=t.label+' · '+new URL(t.url).pathname
    const show=button(row,'查看',async()=>{
      await chrome.windows.update(t.windowId,{focused:true})
      await chrome.tabs.update(t.id,{active:true})
    })
    show.addEventListener('click',e=>e.preventDefault())
  }
  $('read').hidden=!tabs.length
  $('check').hidden=!tabs.length
  if(!tabs.length)$('status').textContent='未找到 RunningHub 标签页。打开工作流后刷新列表，或试用下方示例。'
  notice('可勾选多个工作流，按页面预览修改。')
}
async function probe(t,inspect=false){
  const live=await chrome.tabs.get(t.id)
  if(live.url!==t.url)throw Error('页面已跳转，请刷新列表并重新勾选。')
  if(live.discarded)throw Error('标签页处于休眠状态，请先点「查看」激活。')
  const results=await chrome.scripting.executeScript({target:{tabId:t.id,allFrames:true},world:'MAIN',func:canvas,args:[{inspect}]})
  const failure=results.find(r=>r.result?.error)
  if(failure)throw Error(inspect?'读取画布接口时出错，请确认页面只打开一个画布。':failure.result.error)
  const good=results.filter(r=>r.result?.nodes?.length)
  if(!good.length){
    if(results.some(r=>r.result?.empty))throw Error('已发现 ComfyUI，但画布没有节点，请等待加载或打开工作流。')
    if(new URL(t.url).pathname.startsWith('/post/'))throw Error('这是作品详情页，请先进入 ComfyUI 工作流编辑器。')
    if(results.some(r=>r.result?.surfaces))throw Error('发现画布元素，暂时未找到可访问的节点接口。')
    throw Error('没有找到 ComfyUI 画布，请确认网站权限和编辑器是否已加载。')
  }
  if(good.length>1)throw Error('同一页面检测到多个画布，无法确定目标。请单独打开工作流。')
  return {label:t.label,tabId:t.id,doc:good[0].documentId,snap:good[0].result,embedded:good[0].frameId!==0}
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
  const lines=['RunningHub 智驾 '+chrome.runtime.getManifest().version+' · 只读检查']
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
    lines.push(prefix+(embedded?'内嵌画布':'主画布')+' · '+snap.nodes.length+' 个节点 · '+fields.length+' 个参数 · '+prompts+' 个提示词候选 · '+steps+' 个步数字段')
    ready++
  })
  $('report').textContent=lines.join('\n')
  $('status').textContent='按勾选顺序检查，已读到 '+ready+' / '+checked.length+' 个画布。'
  $('diagnostics').hidden=false
  notice('检查完成，没有修改画布或调用模型。')
})
$('download').onclick=()=>download('RunningHub-check.txt',$('report').textContent,'text/plain;charset=utf-8')
async function execute(t,changes){
  const args={changes,token:t.snap.token}
  let result
  if(t.file)result=await canvas(args,t.file)
  else {
    const [r]=await chrome.scripting.executeScript({target:{tabId:t.tabId,documentIds:[t.doc]},world:'MAIN',func:canvas,args:[args]})
    result=r?.result
  }
  if(!result?.ok)throw Error(result?.error || '画布已关闭或网页已刷新，请重新读取。')
  for(const c of changes)t.snap.nodes.find(n=>n.id===c.id).fields.find(f=>f.name===c.name).value=c.value
}
function scoped(t){
  const range=$('scope').value
  return t.snap.nodes.filter(n=>range==='all' || (range==='selected'?t.snap.selected.includes(n.id):range==='id:'+n.id))
}
function updateData(){
  $('data').textContent=ai?targets.map(t=>t.label+'\n'+payload(scoped(t),$('instruction').value)).join('\n\n'):''
}
function params(){
  const p=$('params')
  p.replaceChildren()
  for(const t of targets){
    el('p',t.label,p)
    for(const n of scoped(t)){
      const d=el('details','',p)
      el('summary','#'+n.id+' '+n.title+' · '+n.fields.length+' 项',d)
      d.open=scoped(t).length===1
      for(const f of n.fields){
        const row=el('div','',d)
        el('label',f.name,row)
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
function render(){
  cancel()
  $('editor').hidden=!targets.length
  $('export').hidden=!targets[0]?.file
  if(!targets.length)return
  const s=$('scope')
  s.replaceChildren(new Option('全部已读取节点 · '+targets.length+' 个工作流','all'))
  if(targets.every(t=>t.snap.selected.length))s.add(new Option('仅读取时选中的节点','selected'))
  if(targets.length===1)for(const n of targets[0].snap.nodes)s.add(new Option('#'+n.id+' · '+n.title,'id:'+n.id))
  $('fields').open=false
  params()
  mode(ai)
}
$('read').onclick=job(async()=>{
  const checked=tabs.filter(t=>t.box.checked)
  if(!checked.length)throw Error('请先勾选工作流标签页。')
  reset()
  notice('正在读取所选画布…')
  const results=await Promise.allSettled(checked.map(t=>probe(t)))
  const lines=[]
  results.forEach((r,i)=>{
    if(r.status==='fulfilled'){
      targets.push(r.value)
      lines.push(checked[i].label+' · '+r.value.snap.nodes.length+' 个节点')
    }else lines.push(checked[i].label+' · '+r.reason.message)
  })
  $('status').textContent=lines.join('\n')
  render()
  notice('成功读取 '+targets.length+' / '+checked.length+' 个页面，仅对读取成功的页面生成方案。',targets.length!==checked.length)
})
async function loadFile(data,name){
  const file=fileGraph(data,name),snap=await canvas({},file)
  if(!snap?.nodes)throw Error(snap?.error || '无法读取文件')
  if(lastFile?.dirty && !confirm('当前文件副本尚未下载。确定放弃这些修改并打开另一份文件吗？'))return false
  reset()
  for(const t of tabs)t.box.checked=false
  history=history.filter(r=>!r.t.file)
  records()
  lastFile={file,snap,label:name}
  $('resume').hidden=false
  targets=[lastFile]
  $('status').textContent='文件模式 · '+name+' · '+snap.nodes.length+' 个节点'
  render()
  notice('仅修改内存中的副本。完成后请下载保存。')
  return true
}
$('resume').onclick=()=>{
  reset()
  for(const t of tabs)t.box.checked=false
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
  const data=JSON.parse(raw,(k,v,ctx)=>{
    if(typeof v==='number' && Number.isInteger(v) && !Number.isSafeInteger(v)){
      if(ctx?.source && JSON.rawJSON)return JSON.rawJSON(ctx.source)
      throw Error('文件含超长整数，请更新 Chrome 以保留原始精度。')
    }
    return v
  })
  await loadFile(data,f.name)
})
$('export').onclick=()=>{
  const file=targets[0].file
  download(file.name.replace(/\.json$/i,'')+'-智驾.json',JSON.stringify(file.data,null,2),'application/json')
  targets[0].dirty=false
}

function mode(enabled){
  ai=enabled
  cancel()
  $('local').setAttribute('aria-pressed',String(!ai))
  $('ai').setAttribute('aria-pressed',String(ai))
  $('privacy').hidden=!ai
  $('generate').textContent=ai?'发送给 DeepSeek · '+targets.length+' 个请求':'预览修改'
  $('hint').textContent=ai?'每个工作流单独发送指令、节点信息、连线和可编辑值（含提示词），按 API 用量计费。':'无需密钥。每行一条指令，支持节点编号。'
  $('instruction').placeholder=ai?'例：保留主体，把正向提示词改成水彩风格':'把步数改为 28\n或输入 #3 cfg=6.5'
  $('chips').replaceChildren()
  for(const cmd of ai?['解释工作流','优化正向提示词','调整为竖图 9:16']:['步数=28','宽度=1024','cfg=6.5']){
    button($('chips'),cmd,()=>{$('instruction').value=cmd;cancel();updateData()})
  }
  updateData()
}
function build(t,plan){
  return {t,summary:String(plan.summary || ''),changes:validate(scoped(t),plan)}
}
function preview(list){
  plans=list
  const root=$('diff')
  root.replaceChildren()
  $('preview').hidden=false
  const count=plans.filter(p=>p.changes.length).length
  $('summary').textContent='有 '+count+' 个工作流可修改'
  $('apply').hidden=count<2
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
    if(p.changes.length)button(art,p.t.file?'应用到副本':'应用到此页',()=>commit([p])).className='primary'
  }
  $('preview').scrollIntoView({block:'nearest'})
  notice(count?'请核对每页的新旧值。':'没有待应用的修改，请查看说明。')
}
$('generate').onclick=job(async()=>{
  cancel()
  const instruction=$('instruction').value
  if(!instruction.trim())throw Error('请先输入指令。')
  const {key,model}=await chrome.storage.session.get(['key','model'])
  if(ai && !key){settings();throw Error('先设置密钥，再点击发送。')}
  const list=[]
  for(const t of targets){
    notice('正在生成方案 '+(list.length+1)+' / '+targets.length)
    try {
      const nodes=scoped(t)
      const plan=ai?await ask(key,model,payload(nodes,instruction)):localPlan(nodes,instruction)
      list.push(build(t,plan))
    }catch(e){list.push({t,summary:'未生成方案 · '+e.message,changes:[]})}
  }
  preview(list)
})
async function commit(batch){
  const errors=[]
  for(const p of batch){
    try {
      await execute(p.t,p.changes)
      if(p.t.file)p.t.dirty=true
      history.unshift(p)
      plans=plans.filter(x=>x!==p)
    }catch(e){errors.push(p.t.label+' · '+e.message)}
  }
  records()
  params()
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
    const t=p.t, tag=t.doc || t.file
    if(shown.has(tag))continue
    shown.add(tag)
    const art=el('article','',root)
    el('b',t.label+' · '+p.changes.length+' 项',art)
    button(art,'撤销上次修改',async()=>{
      const reverse=p.changes.map(c=>({...c,value:c.old,old:c.value}))
      await execute(t,reverse)
      if(t.file)t.dirty=true
      history=history.filter(h=>h!==p)
      cancel()
      records()
      if(targets.includes(t))params()
      else if(targets.some(x=>x.doc===t.doc))reset()
      notice('已撤销 '+t.label+' 的上一次修改。')
    })
  }
}
async function settings(){
  const {key,model}=await chrome.storage.session.get(['key','model'])
  $('key').value=''
  $('model').value=model || 'deepseek-flash'
  $('keyState').textContent=key?'本次会话已设置，留空继续使用。':'尚未设置密钥。'
  $('settings').showModal()
}
$('save').onclick=async()=>{
  const key=$('key').value.trim()
  if(key && !/^sk-[a-z0-9_-]+$/i.test(key)){$('keyState').textContent='请检查密钥格式。';return}
  await chrome.storage.session.set({model:$('model').value,...(key?{key}:{})})
  $('settings').close()
  notice('已保存本次会话设置。')
}
$('clear').onclick=async()=>{
  await chrome.storage.session.remove('key')
  $('settings').close()
  notice('已清除密钥。')
}
$('settings').onclose=()=>{$('key').value=''}
$('close').onclick=()=>$('settings').close()
$('setup').onclick=settings
$('refresh').onclick=job(refresh)
$('scope').onchange=()=>{cancel();params()}
$('instruction').oninput=()=>{cancel();updateData()}
$('ai').onclick=()=>mode(true)
$('local').onclick=()=>mode(false)
$('cancel').onclick=cancel
$('apply').onclick=job(()=>commit(plans.filter(p=>p.changes.length)))
job(refresh)()
