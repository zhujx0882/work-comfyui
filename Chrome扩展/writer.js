// The saved H3 canvas is a read-only writing profile. It has no text output.
// Only the extension contacts DeepSeek. Never queue or modify this canvas.
import {displayName} from './picker.js'
import {probe,handoffKey} from './bridge.js'
import {fresh,noPending} from './engine.js'
import {pending as pendingReceipt} from './recovery.js'
import {connection} from './connection.js'
import {defaultModel,ask} from './plan.js'
import {sensitive} from './conversations.js'
import {openWriter} from './workspace.js'

const $=id=>document.getElementById(id)
const named=t=>displayName(t.title?.trim()||'').replace(/\.json$/i,'')==='写作助手'
const eligible=t=>named(t)&&t.snap.nodes.length===1&&t.snap.nodes[0].type==='MiniMaxH3Easy'&&
  !t.snap.nodes[0].meta?.some(x=>x.name==='@模式'&&x.value!=='正常')
const tabs=async()=> (await chrome.tabs.query({currentWindow:true,url:['https://*.runninghub.cn/workflow/*','https://*.runninghub.ai/workflow/*']})).filter(t=>named(t)&&handoffKey(t))
const pause=ms=>new Promise(ok=>setTimeout(ok,ms))
const cache=new Map()
let opening
async function locate(){
  let pages=await tabs()
  if(!pages.length){
    // Coalesce repeated clicks when the workspace is slow to open the editor.
    if(!opening)opening=openWriter().finally(()=>{setTimeout(()=>{opening=null},30000)})
    await opening
    for(let i=0;!pages.length&&i<24;i++){await pause(500);pages=await tabs()}
  }
  if(pages.length!==1)throw Error(pages.length?'存在多个「写作助手」标签，请只保留目标页后刷新。':'请在「我的工作流」打开写作助手，等待编辑器就绪。')
  const t=pages[0]
  const page={...await probe({...t,label:'写作助手'}),title:t.title}
  if(!eligible(page))throw Error('写作助手应为单独的 MiniMaxH3Easy 节点，请核对工作流。')
  return page
}

const fields={image:'画面',negative:'负面词',video:'视频'}
const label=id=>id==='standard'?'人物标准图':'第 '+id+' 项'
const layout=row=>row.id==='standard'?'standard':Object.keys(fields).filter(k=>Object.hasOwn(row,k)).join(',')

function checkedRow(source,output){
  const {id,seconds,...expected}=source
  const row={id}
  if(Object.hasOwn(output,'seconds')&&output.seconds!==seconds)throw Error('时长不符')
  if(Object.keys(output).some(k=>k!=='id'&&k!=='seconds'&&!Object.hasOwn(expected,k)))throw Error('返回了多余字段')
  for(const [key,name] of Object.entries(fields)){
    if(!Object.hasOwn(expected,key))continue
    const text=output[key]
    if(typeof text!=='string'||!text.trim())throw Error('缺少'+name+'提示词')
    if(text.length>5000)throw Error(name+'超过 5000 字')
    if(sensitive(text)||/https?:\/\/|~~~|[\u0000-\u0008]/i.test(text))throw Error(name+'含不允许的内容')
    if(/<填入优化后的(?:image|video|negative)>/.test(text))throw Error(name+'仍是占位符')
    if(text.trim()===source[key].trim())throw Error(name+'未有效改写')
    row[key]=text.trim()
  }
  return row
}

// Bind by exact ID, never by position. An ambiguous envelope invalidates the
// entire response. Only independently verified rows can survive a partial reply.
function inspectWritten(rows,data){
  const fail=reason=>({accepted:[],issues:[reason]})
  if(!Array.isArray(data?.rows)||Object.keys(data).length!==1)return fail('应只返回 rows 数组')
  const expected=new Set(rows.map(r=>r.id)),byId=new Map()
  if(expected.size!==rows.length)return fail('计划编号重复')
  for(const item of data.rows){
    const id=Number.isSafeInteger(item?.id)?String(item.id):item?.id
    if(!expected.has(id))return fail('返回的编号缺失或不在本批计划中')
    if(byId.has(id))return fail(label(id)+'编号重复')
    byId.set(id,item)
  }
  const accepted=[],issues=[]
  for(const source of rows){
    const item=byId.get(source.id)
    if(!item){issues.push(label(source.id)+'缺失');continue}
    try{accepted.push(checkedRow(source,item))}
    catch(e){issues.push(label(source.id)+e.message)}
  }
  return {accepted,issues}
}

export function validateWritten(rows,data){
  const {accepted,issues}=inspectWritten(rows,data)
  if(issues.length)throw Error(issues.join('、'))
  return accepted
}

// Only an unambiguous plain-text style can be shared. An empty or unsafe
// reference never blocks writing from the plan, nor contributes any H3 data.
export function writerReference(node){
  const raw=node.fields.find(f=>f.name==='prompt')?.value
  const style=typeof raw==='string'?raw.trim():''
  if(node.promptIssue||typeof raw!=='string'||style.length>3000||sensitive(style))
    return {note:'无法安全读取画布风格，已跳过全部画布文字。'}
  if(!style||/^prompt(?:\.{3}|…+)?$/i.test(style))return {note:'画布未填写风格参考。'}
  const profile={type:node.type,style}
  const guide=node.fields.find(f=>f.name==='prompt_optimizer_scene_guide')?.value
  if(typeof guide==='string'&&guide.trim()&&guide.length<=100&&!sensitive(guide))profile.guide=guide.trim()
  return {profile,note:'已包含画布风格参考。'}
}

function permission(model,{profile,note},groups,held){
  const dialog=$('writerReview')
  const repair=$('writerRepair')
  repair.checked=false
  $('writerRepairLimit').textContent='允许只补写未通过的项目，每批最多追加 1 次，合计最多 '+(groups.length*2)+' 次 DeepSeek 请求，可能额外计费。'
  const source=profile?'将发送本次提示词和风格参考。':'仅发送本次提示词和分段信息。'
  $('writerNote').textContent='DeepSeek · '+model+'\n'+note+source+'共 '+groups.length+' 次请求，可能消耗 API 额度。不传图，不运行写作画布。'+(held?'上一笔任务待核对，本次仅预览优化稿。':'优化完成后另行确认生成。')
  $('writerText').textContent=[profile?.guide?'场景指导 · '+profile.guide:'',profile?.style?'画布风格参考\n'+profile.style:'',...groups.flatMap(g=>g.rows.map(r=>
    label(r.id)+(r.seconds?' · '+r.seconds+' 秒':'')+'\n'+[r.image&&'画面 · '+r.image,r.negative&&'负面 · '+r.negative,r.video&&'视频 · '+r.video].filter(Boolean).join('\n')))].filter(Boolean).join('\n\n')
  dialog.returnValue=''
  return new Promise(resolve=>{
    dialog.onclose=()=>{$('writerText').textContent='';resolve(dialog.returnValue==='ok'?{repair:repair.checked}:null)}
    dialog.showModal()
  })
}

export function writerStage(id,live,say){
  const root=$(id),matches=live.filter(named)
  let selected=matches.length===1&&eligible(matches[0])?matches[0]:null
  const show=()=>{root.textContent='第一步 · 写作助手 → DeepSeek\n'+(selected?
    '已选标签 '+String(selected.tabId).slice(-5)+' · H3 #'+selected.snap.nodes[0].id+' · 只读\n'+writerReference(selected.snap.nodes[0]).note:
    matches.length?'请核对同名标签与 H3 节点。未匹配前不会生成。':'预览时自动打开同名工作流。也可从「我的工作流」先打开。')}
  show()
  return async rows=>{
    const held=!!await pendingReceipt()
    const {key,model=defaultModel}=await connection(true)
    if(!key)throw Error('写作助手需要 DeepSeek，请先在专业模式的连接设置中填写密钥。未提交生成。')
    if(!rows.length||sensitive(rows))throw Error('请核对提示词并移除敏感内容。')
    say('正在核对写作助手画布…')
    if(!selected){selected=await locate();show()}
    const t=selected
    const verify=async()=>{
      const pages=await tabs()
      if(pages.length!==1||pages[0].id!==t.tabId||pages[0].url!==t.url)throw Error('写作助手已切换或存在多个同名标签，请刷新。')
      await fresh(t)
      const settings=await connection(true)
      if(settings.key!==key||(settings.model||defaultModel)!==model)throw Error('DeepSeek 设置已改变，请重新预览。')
    }
    await verify()
    const reference=writerReference(t.snap.nodes[0])
    const {profile}=reference
    // Reuse identical reviewed batches while this sidebar is open. Identity,
    // source text, clip durations and model are all part of the key.
    const groups=[]
    for(const row of rows){
      const group=groups.at(-1)
      if(!group||layout(group.rows[0])!==layout(row)||group.rows.length>=6||JSON.stringify(group.rows).length+JSON.stringify(row).length>10000)groups.push({rows:[row]})
      else group.rows.push(row)
    }
    for(const g of groups){
      g.cacheKey=JSON.stringify([t.doc,t.snap.token,model,profile,g.rows])
      g.valid=new Map(cache.get(g.cacheKey))
      g.missing=()=>g.rows.filter(row=>!g.valid.has(row.id))
    }
    const pending=groups.filter(g=>g.missing().length)
    const consent=pending.length?await permission(model,reference,pending.map(g=>({rows:g.missing()})),held):{}
    if(!consent){say('已取消优化，未写入或提交。');return null}
    for(const [i,g] of pending.entries()){
      const batch='写作助手第 '+(i+1)+' / '+pending.length+' 批'
      for(let attempt=0;attempt<=(consent.repair?1:0);attempt++){
        await verify()
        const rows=g.missing()
        say(batch+(attempt?' 正在补写':' 正在优化')+' · '+rows.map(r=>label(r.id)).join('、'))
        let reply
        try{
          const data=await ask(key,model,JSON.stringify({task:'writer',profile,rows}),[],'writer')
          reply=inspectWritten(rows,data)
        }catch(e){
          if(e.code!=='WRITER_FORMAT')throw Error(batch+'未完成，未提交生成。'+e.message)
          reply={accepted:[],issues:[e.message]}
        }
        for(const row of reply.accepted)g.valid.set(row.id,row)
        if(reply.accepted.length){
          cache.delete(g.cacheKey)
          if(cache.size>=40)cache.delete(cache.keys().next().value)
          cache.set(g.cacheKey,new Map(g.valid))
        }
        if(!reply.issues.length)break
        if(!consent.repair||attempt)throw Error(batch+' · '+reply.issues.join('、')+'。未提交生成。请再次预览，相同批次已通过的项目会复用。')
      }
    }
    const output=groups.flatMap(g=>g.rows.map(r=>g.valid.get(r.id)))
    validateWritten(rows,{rows:output})
    await verify()
    root.textContent='写作助手 · 已核对 '+rows.length+' 项 · '+model+' · '+(pending.length?'优化完成':'复用本次优化稿')
    // A draft begun while blocked stays read-only even if another window
    // resolves that receipt during optimization.
    return {rows:output,held,model,verify:async()=>{
      await verify()
      await noPending()
    }}
  }
}
