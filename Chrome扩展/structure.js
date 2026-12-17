// Pure, copy-on-write edit of a ComfyUI workflow (0.4 tuple links or 1.0 object links).
// AI output can only specify the operations below. It never supplies a replacement graph.
function index(data){
  if(!Array.isArray(data?.nodes)||!Array.isArray(data.links))throw Error('结构编辑需要完整的 ComfyUI 工作流文件。')
  const map=new Map(data.nodes.map(n=>[String(n.id),n]))
  if(map.size!==data.nodes.length)throw Error('存在重复节点 ID。')
  const node=id=>{
    const n=map.get(String(id))
    if(!n)throw Error('未找到顶层节点 #'+id)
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

export function parseOperation(text){
  const line=text.trim()
  let m=line.match(/^连接\s*#?([\w-]+)[.:：](\d+)\s*(?:->|→|到)\s*#?([\w-]+)[.:：](\d+)$/)
  if(m)return {action:'connect',from:m[1],out:+m[2],id:m[3],input:+m[4]}
  m=line.match(/^断开\s*#?([\w-]+)[.:：](\d+)$/)
  if(m)return {action:'disconnect',id:m[1],input:+m[2]}
  m=line.match(/^删除(?:节点)?\s*#?([\w-]+)$/)
  if(m)return {action:'remove',id:m[1]}
  m=line.match(/^注释\s*#?([\w-]+)\s+([\s\S]+)$/)
  if(m)return {action:'note',id:m[1],text:m[2]}
  m=line.match(/^分组\s*([#\w,，-]+)\s+(.+)$/)
  if(m)return {action:'group',ids:m[1].replaceAll('#','').split(/[,，]/),text:m[2]}
  return null
}

export function editGraph(original,op,allowed){
  if(!Array.isArray(original?.nodes))throw Error('结构调整需要画布或普通工作流 JSON，API 格式只支持参数编辑。')
  const data={...original,nodes:original.nodes.map(n=>{
    const v={...n}
    if(n.inputs)v.inputs=n.inputs.map(i=>({...i}))
    if(n.outputs)v.outputs=n.outputs.map(o=>({...o}))
    return v
  }),links:[...original.links||[]]}
  if(data.state)data.state={...data.state}
  const {node,edges}=index(data)
  const ids=op.action==='group'?op.ids:op.action==='connect'?[op.id,op.from]:[op.id]
  if(!Array.isArray(ids)||!ids.length||ids.length>100||ids.some(id=>!allowed.has(String(id))))throw Error('操作超出当前节点范围，请核对目标编号。')
  const ns=ids.map(node),n=ns[0],id=String(n.id)
  const detail=e=>'#'+e.a+'.'+e.out+' → #'+e.b+'.'+e.input
  let old='',value='',name=''
  const removeEdge=e=>{
    if(!e)throw Error('该输入没有连线。')
    const input=node(e.b).inputs[e.input],output=node(e.a).outputs[e.out]
    output.links=output.links.filter(k=>k!==e.id)
    input.link=null
    data.links=data.links.filter(l=>(l.id??l[0])!==e.id)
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
  const safeSlot=i=>Number.isSafeInteger(i)&&i>=0
  if(['connect','disconnect','remove'].includes(op.action) && (data.reroutes?.length || data.extra?.reroutes?.length))
    throw Error('包含重路由点，暂不自动修改拓扑。')
  switch(op.action){
    case 'connect':{
      const a=ns[1],out=a.outputs?.[op.out],input=n.inputs?.[op.input]
      if(!safeSlot(op.input)||!safeSlot(op.out)||!out||!input)throw Error('找不到指定端口，端口从 0 开始。')
      if(input.link!=null)throw Error('输入已有连线，请先单独预览断开操作。')
      if(!out.type||!input.type||![out.type,input.type].includes('*')&&out.type!==input.type)
        throw Error('端口类型不兼容，不能连接。')
      const reachable=new Set([id])
      for(const k of reachable)for(const e of edges.values())if(e.a===k)reachable.add(e.b)
      if(reachable.has(String(a.id)))throw Error('连接将形成循环。')
      const key=next('link')
      const type=out.type==='*'?input.type:out.type
      const modern=data.links.length?!Array.isArray(data.links[0]):Number(data.version)>=1
      data.links.push(modern?{id:key,origin_id:a.id,origin_slot:op.out,target_id:n.id,target_slot:op.input,type}:[key,a.id,op.out,n.id,op.input,type])
      input.link=key
      out.links=[...(out.links||[]),key]
      name='连接';old='端口未连接';value=detail({a:a.id,out:op.out,b:id,input:op.input})+' · '+type
      break
    }
    case 'disconnect':{
      if(!safeSlot(op.input))throw Error('输入端口需为非负整数。')
      const e=edges.get(n.inputs?.[op.input]?.link)
      removeEdge(e)
      name='断开';old=detail(e);value='输入未连接'
      break
    }
    case 'remove':{
      const affected=[...edges.values()].filter(e=>e.a===id||e.b===id)
      if(data.nodes.length===1)throw Error('无法删除最后一个节点。')
      for(const e of affected)removeEdge(e)
      data.nodes=data.nodes.filter(x=>x!==n)
      name='删除节点';old=[n.type,...affected.map(detail)].join('\n');value='删除 #'+id+' 及 '+affected.length+' 条连线'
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
  index(data)
  return {data,change:{id,name,old,value}}
}
