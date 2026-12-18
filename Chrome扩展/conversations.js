// Store instructions and editable plans only. Never replay a model call, a
// workflow command, a selected tab or a previous approval from this view.
import {allItems,getItem,removeChat,saveRevision} from './library.js'
import {secret,titles} from './director.js'

export function sensitive(value){
  const text=typeof value==='string'?value:JSON.stringify(value)
  return secret(text)||/(?:password|api[_ -]?key|(?:access|refresh)[_ -]?token|secret[_ -]?key|密码|密钥)\s*["']?\s*[:=：]|data:[^\s,]*;base64,/i.test(text)
}
export function conversation(goal,brain,extra={}){
  return {id:crypto.randomUUID(),type:'chat',goal,brain,...extra}
}
export async function remember(entry){
  if(sensitive(entry))throw Error('内容疑似含凭据或内嵌数据，未保存到历史。')
  entry.time=Date.now()
  await saveRevision(entry)
}
export function reply(text){
  return sensitive(text)?'已略过可能含敏感信息的回复。':text.slice(0,8000)
}

function describe(item,pending,log){
  const long=item.type==='long'
  const mode=item.brain==='ai'?'DeepSeek':item.brain==='local'?'本地':''
  const shots=item.shots||[]
  const kind=item.pro?'专业模式':long?'长视频 · '+item.seconds+' 秒':item.setup?'长视频草稿':titles[item.kind]||'创作需求'
  const progress=long?shots.filter(s=>s.state==='done'&&s.file).length+' / '+shots.length+' 段':shots.length?shots.length+' 镜':''
  const waiting=shots.findIndex(s=>['image','video','missing'].includes(s.state))
  const task=pending?.project===(item.project||item.id)?'回执待核对':waiting>=0?'第 '+(waiting+1)+' 段需核对':log.find(e=>e.project===(item.project||item.id))?.result
  const label=[mode,kind,progress,task||item.state].filter(Boolean).join(' · ')
  const plan=shots.length?shots.map((s,i)=>(i+1)+' · '+[s.scene,s.motion,s.caption].filter(Boolean).join(' / ')).join('\n'):
    [item.form?.scene,item.form?.motion].filter(Boolean).join('\n')
  const written=item.optimized?.map(r=>[r.image,r.negative,r.video].filter(Boolean).join(' / ')).map((line,i)=>
    item.optimized[i].id+' · '+line).join('\n')
  const text=[item.idea||item.goal||item.title,plan,item.answer,
    written&&'上次优化稿 · '+item.writerModel+'\n'+written,item.error].filter(Boolean)
  return {label,text,task}
}
function node(parent,tag,text='',cls=''){
  const child=document.createElement(tag)
  child.className=cls;child.textContent=text;parent.append(child)
  return child
}
export function conversations({pro=false,run,restore,before=async()=>{}}){
  const trigger=document.getElementById('recent')
  const dialog=node(document.body,'dialog')
  dialog.id='conversations'
  dialog.setAttribute('aria-label','历史对话')
  const top=node(dialog,'div','','chatTop')
  node(top,'h2','历史对话')
  node(top,'button','关闭').onclick=()=>dialog.close()
  const search=node(dialog,'input')
  search.type='search';search.placeholder='搜索需求、项目或回复'
  search.setAttribute('aria-label',search.placeholder)
  node(dialog,'p','仅保存在本机。继续时先核对计划，不会自动提交。')
  const list=node(dialog,'div','','chatList')
  dialog.onclose=()=>{list.replaceChildren();search.oninput=null}
  async function resume(id){
    const item=await getItem(id)
    if(!item||!['chat','project','long'].includes(item.type))throw Error('记录已移除，请重新打开历史。')
    if(!!item.pro!==pro){
      const draft=document.getElementById(pro?'instruction':'idea')
      if((draft.value.trim()||!document.getElementById(pro?'attachments':'filePreview').hidden)&&
        !confirm('跨模式继续会离开当前页面。请确认已保存需要保留的内容。'))return
      location.href=(pro?'studio':'panel')+'.html#resume='+encodeURIComponent(id)
      return
    }
    await restore(item)
  }
  async function show(){
    const items=(await allItems(true)).filter(x=>['chat','long','project'].includes(x.type))
    const {studioPending,studioLog=[]}=await chrome.storage.local.get(['studioPending','studioLog'])
    const render=()=>{
      list.replaceChildren()
      const q=search.value.trim().toLowerCase()
      for(const item of items){
        const {label,text,task}=describe(item,studioPending,studioLog)
        if(![item.title,label,...text].join(' ').toLowerCase().includes(q))continue
        const card=node(list,'article')
        node(card,'small',new Date(item.time).toLocaleString())
        node(card,'strong',label)
        const details=node(card,'details')
        node(details,'summary',(item.title||item.goal||'查看对话').slice(0,85))
        text.forEach((t,i)=>node(details,'p',(i?'智驾 · ':'需求 · ')+t))
        if(item.attachment)node(details,'p','请重新添加原附件。')
        const actions=node(card,'div','','chatTop')
        const action=item.pro?'继续对话':item.type==='long'?'继续项目':item.form?'继续编辑':'继续需求'
        node(actions,'button',action,'primary').onclick=run(async()=>{
          dialog.close()
          await resume(item.id)
        })
        if(item.type==='chat'&&studioPending?.project!==(item.project||item.id)){
          node(actions,'button','删除').onclick=run(async()=>{
            if(!confirm('删除这条本机对话？不会撤销任务或删除作品。'))return
            await removeChat(item)
            await show()
          })
        }
        if(task&&item.type!=='long')node(card,'p','请先核对已有结果，避免重复生成。')
      }
      if(!list.childElementCount)node(list,'p',q?'没有匹配的对话。':'自动选画布或发送指令后，记录会出现在这里。')
    }
    search.oninput=render;render()
    if(!dialog.open)dialog.showModal()
    search.focus()
  }
  trigger.onclick=run(async()=>{await before();search.value='';await show()})
  return async()=>{
    const match=location.hash.match(/^#resume=([a-f0-9-]{36})$/i)
    if(!match)return
    window.history.replaceState(null,'',location.pathname)
    await resume(match[1])
  }
}
