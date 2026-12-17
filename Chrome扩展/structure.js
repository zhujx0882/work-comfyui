// Pure, copy-on-write edit of a ComfyUI workflow (0.4 tuple links or 1.0 object links).
// AI output can only specify the operations below. It never supplies a replacement graph.
function index(data){
  if(!Array.isArray(data?.nodes)||!Array.isArray(data.links))throw Error('结构编辑需要完整的 ComfyUI 工作流文件。')
  const map=new Map(data.nodes.map(n=>[String(n.id),n]))
  if(map.size!==data.nodes.length)throw Error('存在重复节点 ID。')
  const node=id=>{
    const n=map.get(String(id))
    if(!n)throw Error('未找到节点 #'+id)
    return n
  }
  const edges=new Map()
  for(const link of data.links){
    const [id,a,out,b,input]=Array.isArray(link)?link:[link.id,link.origin_id,link.origin_slot,link.target_id,link.target_slot]
    if(edges.has(id)||!node(a).outputs?.[out]?.links?.includes(id)||node(b).inputs?.[input]?.link!==id)
      throw Error('连线 '+id+' 的两端记录不一致，请在编辑器检查。')
    edges.set(id,{id,a:String(a),out,b:String(b),input})
  }
  for(const n of data.nodes){
    for(const [i,v] of (n.inputs||[]).entries()){
      const e=edges.get(v.link)
      if(v.link!=null && (e?.b!==String(n.id)||e.input!==i))throw Error('节点 #'+n.id+' 有失效的输入连接。')
    }
    for(const [i,v] of (n.outputs||[]).entries())for(const id of v.links||[]){
      const e=edges.get(id)
      if(e?.a!==String(n.id)||e.out!==i)throw Error('节点 #'+n.id+' 有失效的输出连接。')
    }
  }
  return {node,edges}
}

// Resolve by exact name, then by a unique case-insensitive match. Never take
// the first match for duplicate names (common for custom loader outputs).
function port(node,key,ref){
  const list=node[key]||[],label='#'+node.id+(key==='inputs'?' 输入':' 输出')
  const raw=typeof ref==='string'?ref.trim():''
  if(typeof ref==='number'||/^\d+$/.test(raw)){
    const i=Number(ref)
    if(Number.isSafeInteger(i)&&i>=0&&list[i])return i
  }else if(raw){
    const names=list.map((v,i)=>({name:String(v.name??'').trim(),i}))
    let matches=names.filter(v=>v.name===raw)
    if(!matches.length)matches=names.filter(v=>v.name.toLowerCase()===raw.toLowerCase())
    if(matches.length===1)return matches[0].i
    if(matches.length>1)throw Error(label+'端口「'+raw+'」重名，请改用序号 '+matches.map(v=>v.i).join('、')+'。')
  }
  throw Error(label+'端口不存在，请核对名称或从 0 开始的序号。')
}

function endpoint(raw){
  const match=raw.trim().match(/^#?([\w-]+(?::[\w-]+)*)[.:：](.+)$/)
  if(!match||!match[2].trim())throw Error('端口写法示例为 #1.IMAGE 或 #2.0。')
  const slot=match[2].trim()
  return [match[1],/^\d+$/.test(slot)?Number(slot):slot]
}

function nodeList(raw){
  const ids=raw.split(/[,，、]/).map(s=>s.trim().replace(/^#/,''))
  if(ids.some(id=>!/^[-\w]+(?::[-\w]+)*$/.test(id)))throw Error('节点编号请用逗号分隔。')
  if(new Set(ids).size!==ids.length)throw Error('节点编号重复，请核对。')
  return ids
}

export function parseOperation(text){
  const line=text.trim()
  let m=line.match(/^连接\s*(.+?)(?:->|→|到)(.+)$/)
  if(m){
    const [from,out]=endpoint(m[1]),[id,input]=endpoint(m[2])
    return {action:'connect',from,out,id,input}
  }
  m=line.match(/^断开\s*(.+)$/)
  if(m){
    const [id,input]=endpoint(m[1])
    return {action:'disconnect',id,input}
  }
  m=line.match(/^(删除|选中|选择)(?:节点)?\s*(.+)$/)
  if(m)return {action:m[1]==='删除'?'remove':'select',ids:nodeList(m[2])}
  m=line.match(/^注释\s*#?([\w:-]+)\s+([\s\S]+)$/)
  if(m)return {action:'note',id:m[1],text:m[2]}
  m=line.match(/^分组\s*([#\w:,，、-]+)\s+(.+)$/)
  if(m)return {action:'group',ids:nodeList(m[1]),text:m[2]}
  return null
}

// A reroute may be shared by many links. Follow each link's complete parent
// chain and verify the reverse membership before removing orphaned points.
function updateRoutes(data,removed){
  if(data.floatingLinks?.length||data.extra?.floatingLinks?.length)throw Error('含未接完的悬空连线，请先在网页完成或移除。')
  const legacy=data.extra?.reroutes?.length
  if(legacy&&data.reroutes?.length)throw Error('存在两套重路由记录，请先核对工作流版本。')
  const points=(legacy?data.extra.reroutes:data.reroutes)||[]
  const fail=()=>{throw Error('重路由记录不一致，请先在编辑器核对。')}
  const byId=new Map(points.map(r=>[r.id,r]))
  const parent=new Map(data.links.map(l=>[l.id??l[0],l.parentId]))
  const extensions=data.extra?.linkExtensions||[]
  if(byId.size!==points.length||new Set(extensions.map(x=>x.id)).size!==extensions.length)fail()
  for(const ext of extensions){
    if(!parent.has(ext.id)||parent.get(ext.id)!=null)fail()
    parent.set(ext.id,ext.parentId)
  }
  const usage=new Map(points.map(r=>[r.id,new Set()]))
  for(const [link,last] of parent){
    let cursor=last
    while(cursor!=null){
      const r=byId.get(cursor)
      if(!r||usage.get(cursor).has(link))fail()
      usage.get(cursor).add(link)
      cursor=r.parentId
    }
  }
  const kept=[],pruned=[]
  for(const r of points){
    const links=usage.get(r.id)
    if(r.floating||!links.size||!Array.isArray(r.linkIds)||links.size!==r.linkIds.length||
        links.size!==new Set(r.linkIds).size||r.linkIds.some(k=>!links.has(k)))fail()
    const linkIds=r.linkIds.filter(k=>!removed.has(k))
    if(linkIds.length)kept.push({...r,linkIds})
    else pruned.push(r.id)
  }
  if(legacy||extensions.length){
    data.extra={...data.extra}
    if(legacy)data.extra.reroutes=kept
    if(extensions.length)data.extra.linkExtensions=extensions.filter(e=>!removed.has(e.id))
  }
  if(!legacy&&points.length)data.reroutes=kept
  return pruned
}

export function editGraph(original,op,allowed){
  if(!Array.isArray(original?.nodes))throw Error('结构调整需要画布或普通工作流 JSON，API 格式只支持参数编辑。')
  const ids=op.action==='group'||op.action==='remove'&&op.ids?op.ids:op.action==='connect'?[op.id,op.from]:[op.id]
  if(!Array.isArray(ids)||!ids.length||ids.length>100||ids.some(id=>!allowed.has(String(id))))throw Error('操作超出当前节点范围，请核对目标编号。')
  if(op.action!=='connect'&&new Set(ids.map(String)).size!==ids.length)throw Error('节点编号重复，请核对。')
  const parts=ids.map(id=>String(id).split(':'))
  const local=parts.map(v=>v.pop())
  const scope=parts[0]
  if(parts.some(v=>v.join(':')!==scope.join(':')))throw Error('不能跨越子图边界操作。')
  if(scope.length)return editNested(original,op,scope,local)
  return editFlat(original,op,ids)
}

function editNested(root,op,scope,ids){
  const defs=root.definitions?.subgraphs||[]
  let target=root,host
  for(const key of scope){
    host=target.nodes.find(n=>String(n.id)===key)
    const matches=defs.filter(d=>d.id===host?.type)
    if(!host||matches.length!==1||[root,...defs].flatMap(d=>d.nodes).filter(n=>n.type===host.type).length!==1)
      throw Error('子图不存在或被多处复用，不能安全修改。')
    target=matches[0]
  }
  if(!target.inputNode||!target.outputNode)throw Error('子图缺少边界定义。')
  if(!ids.every(id=>target.nodes.some(n=>String(n.id)===id)))throw Error('只能调整同一子图内的普通节点。')
  const boundary=new Set([String(target.inputNode.id),String(target.outputNode.id)])
  if(op.action==='remove'&&(
      target.widgets?.some(w=>ids.includes(String(w.id)))||
      host.properties?.proxyWidgets?.some(pair=>ids.includes(String(pair[0])))||
      target.links.some(l=>[l.origin_id,l.target_id].some(v=>boundary.has(String(v)))&&
        [l.origin_id,l.target_id].some(v=>ids.includes(String(v))))))
    throw Error('该节点连到子图边界或已公开控件，请在子图内手动处理。')
  const ports=[
    {id:target.inputNode.id,outputs:(target.inputs||[]).map(p=>({...p,links:p.linkIds||[]}))},
    {id:target.outputNode.id,inputs:(target.outputs||[]).map(p=>({...p,link:p.linkIds?.[0]??null}))}
  ]
  if((target.outputs||[]).some(p=>p.linkIds?.length>1))throw Error('子图输出边界不明确。')
  const scoped={...target,nodes:[...target.nodes,...ports],state:{...target.state}}
  for(const kind of ['Node','Link','Group']){
    const key='last'+kind+'Id'
    scoped.state[key]=Math.max(root['last_'+kind.toLowerCase()+'_id']||0,root.state?.[key]||0,scoped.state[key]||0)
  }
  const result=editFlat(scoped,op,ids,boundary)
  const sub=result.data
  sub.nodes=sub.nodes.filter(n=>!boundary.has(String(n.id)))
  if(!sub.nodes.length)throw Error('不能删除子图内的全部节点。')
  const data={...root,definitions:{...root.definitions,subgraphs:defs.map(d=>d===target?sub:d)}}
  if(root.state)data.state={...root.state}
  for(const kind of ['Node','Link','Group']){
    const key='last'+kind+'Id',legacy='last_'+kind.toLowerCase()+'_id'
    if(sub.state[key]===scoped.state[key]){
      if(Object.hasOwn(target.state||{},key))sub.state[key]=target.state[key]
      else delete sub.state[key]
      continue
    }
    if(data.state)data.state[key]=sub.state[key]
    if(legacy in data)data[legacy]=sub.state[key]
  }
  const prefix=scope.join(':')+':'
  return {data,change:{...result.change,id:prefix+result.change.id,name:'子图 #'+scope.join(':')+' · '+result.change.name}}
}

function editFlat(original,op,ids,boundary=new Set()){
  const data={...original,nodes:original.nodes.map(n=>{
    const v={...n}
    if(n.inputs)v.inputs=n.inputs.map(i=>({...i}))
    if(n.outputs)v.outputs=n.outputs.map(o=>({...o}))
    return v
  }),links:[...original.links||[]]}
  if(data.state)data.state={...data.state}
  const {node,edges}=index(data)
  const ns=ids.map(node),n=ns[0],id=String(n.id)
  const detail=e=>'#'+e.a+'.'+e.out+' → #'+e.b+'.'+e.input+'（'+node(e.a).outputs[e.out].name+' → '+node(e.b).inputs[e.input].name+'）'
  let old='',value='',name=''
  const removed=new Set()
  const removeEdge=e=>{
    if(!e)throw Error('该输入没有连线。')
    if(boundary.has(e.a)||boundary.has(e.b))throw Error('不能断开子图边界连线。')
    removed.add(e.id)
    const input=node(e.b).inputs[e.input],output=node(e.a).outputs[e.out]
    output.links=output.links.filter(k=>k!==e.id)
    input.link=null
  }
  const next=kind=>{
    const list=kind==='node'?data.nodes:kind==='group'?data.groups||[]:data.links
    const key='last'+kind[0].toUpperCase()+kind.slice(1)+'Id', legacy='last_'+kind+'_id'
    const k=1+Math.max(0,...list.map(x=>Number(x.id??x[0])||0),data.state?.[key]||0,data[legacy]||0)
    if(!Number.isSafeInteger(k))throw Error('无法生成唯一编号。')
    if(data.state)data.state[key]=k
    if(legacy in data||(!data.state&&kind!=='group'))data[legacy]=k
    return k
  }
  switch(op.action){
    case 'connect':{
      const a=ns[1],outIndex=port(a,'outputs',op.out),inIndex=port(n,'inputs',op.input)
      const out=a.outputs[outIndex],input=n.inputs[inIndex]
      if(input.link!=null)throw Error('输入已有连线，请先单独预览断开操作。')
      if(!out.type||!input.type||![out.type,input.type].includes('*')&&out.type!==input.type)
        throw Error('端口类型不兼容，不能连接。')
      const reachable=new Set([id])
      for(const k of reachable)for(const e of edges.values())if(e.a===k)reachable.add(e.b)
      if(reachable.has(String(a.id)))throw Error('连接将形成循环。')
      const key=next('link')
      const type=out.type==='*'?input.type:out.type
      const modern=data.links.length?!Array.isArray(data.links[0]):Number(data.version)>=1
      data.links.push(modern?{id:key,origin_id:a.id,origin_slot:outIndex,target_id:n.id,target_slot:inIndex,type}:[key,a.id,outIndex,n.id,inIndex,type])
      input.link=key
      out.links=[...(out.links||[]),key]
      name='连接';old='端口未连接';value=detail({a:a.id,out:outIndex,b:id,input:inIndex})+' · '+type
      break
    }
    case 'disconnect':{
      const e=edges.get(n.inputs[port(n,'inputs',op.input)].link)
      removeEdge(e)
      name='断开';old=detail(e);value='输入未连接'
      break
    }
    case 'remove':{
      const removing=new Set(ids.map(String))
      const affected=[...edges.values()].filter(e=>removing.has(e.a)||removing.has(e.b))
      if(removing.size>=data.nodes.length-boundary.size)throw Error('无法删除全部节点。')
      old=[...ns.map(v=>'#'+v.id+' '+v.type),...affected.map(detail)].join('\n')
      for(const e of affected)removeEdge(e)
      data.nodes=data.nodes.filter(x=>!removing.has(String(x.id)))
      name='删除节点';value='删除 '+ns.map(v=>'#'+v.id).join('、')+' 及 '+affected.length+' 条连线'
      break
    }
    case 'group':
    case 'note':{
      if(typeof op.text!=='string'||!op.text.trim()||op.text.length>(op.action==='note'?4000:100))throw Error('文字为空或过长。')
      const x=Math.min(...ns.map(o=>o.pos?.[0])),y=Math.min(...ns.map(o=>o.pos?.[1]))
      const r=Math.max(...ns.map(o=>o.pos?.[0]+(o.size?.[0]??220))),b=Math.max(...ns.map(o=>o.pos?.[1]+(o.size?.[1]??100)))
      if(![x,y,r,b].every(Number.isFinite))throw Error('无法确定节点位置。')
      old=ns.map(o=>'#'+o.id).join('、');value=op.text
      if(op.action==='group'){
        name='新建分组'
        data.groups=[...data.groups||[],{id:next('group'),title:op.text,bounding:[x-24,y-70,r-x+48,b-y+94],color:'#38796e',font_size:24,flags:{}}]
      }else{
        name='新建注释'
        data.nodes.push({id:next('node'),type:'Note',pos:[r+36,y],size:[280,150],flags:{},order:data.nodes.length,mode:0,inputs:[],outputs:[],properties:{},widgets_values:[op.text]})
      }
      break
    }
    default:throw Error('未知的工作流操作。')
  }
  if(removed.size||op.action==='connect'||op.action==='remove'){
    const pruned=updateRoutes(data,removed)
    if(pruned.length)value+='\n同时移除无连线的重路由点 '+pruned.map(k=>'#'+k).join('、')
    if(removed.size)data.links=data.links.filter(l=>!removed.has(l.id??l[0]))
    if(removed.size)updateRoutes(data,new Set())
  }
  index(data)
  return {data,change:{id,name,old,value}}
}
