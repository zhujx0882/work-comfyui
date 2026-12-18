// Replay top-level H3 inputs from a RunningHub UI export. No site calls or execution.
import {readFileSync} from 'node:fs'
import {createHash} from 'node:crypto'
import {runInNewContext} from 'node:vm'
import assert from 'node:assert/strict'
import {canvas} from './Chrome扩展/canvas.js'

const [file,image,option]=process.argv.slice(2)
const chain=option==='--chain'
const bound=option==='--bound'||chain
if(bound)assert(image,'--bound 需要原图')
assert(file,'node verify-h3.mjs 工作流.json [参考图.png]')
const graph=JSON.parse(readFileSync(file,'utf8'))
const active=graph.nodes.filter(n=>!n.mode)
const output=Object.create(null)
for(const n of active){
  assert(Number.isSafeInteger(n.id)&&!output[n.id],'节点编号缺失或重复')
  output[n.id]={class_type:n.type,inputs:{...n.widgets_values_named}}
}
const links=new Map(graph.links.map(l=>Array.isArray(l)?[l[0],l]:[l.id,[l.id,l.origin_id,l.origin_slot,l.target_id,l.target_slot]]))
assert.equal(links.size,graph.links.length,'连线重复')
const generated=[]
for(const n of active){
  if(!chain&&!['MiniMaxH3Easy','MiniMaxH3EasyMediaLoader','MiniMaxH3EasyLoader','LoadImage'].includes(n.type))continue
  const {inputs}=output[n.id]
  for(const [index,port] of (n.inputs||[]).entries()){
    if(port.link==null)continue
    const [,src,slot,dest,to]=links.get(port.link)||[]
    if(chain&&!output[src]&&graph.nodes.find(x=>x.id===src)?.mode===4)continue
    assert(dest===n.id&&index===to&&output[src]&&Number.isSafeInteger(slot)&&slot>=0,'无法还原连线或跨越旁路 #'+n.id)
    inputs[port.name]=[String(src),slot]
  }
  if(n.type==='MiniMaxH3Easy'){
    assert(['参考生视频','reference','image','图生或首尾帧'].includes(inputs.mode),'不支持的模式或缺少具名字段')
    generated.push(n)
  }
}
assert(generated.length,'未发现可核对的顶层 H3 生成节点')
const app={graph:{_nodes:generated.map(({id,type})=>({id,type,inputs:[],widgets:[]}))},
  api:new EventTarget(),graphToPrompt:async()=>({output})}
const invoke=runInNewContext('('+canvas.toString()+')',{window:{app},crypto,location:{
  protocol:'https:',hostname:'www.runninghub.cn',pathname:'/comfyui/'},document:{querySelectorAll:()=>[]}})
const {nodes,token}=await invoke()
const expected=JSON.stringify(nodes.map(n=>[n.id,n.type,[],n.meta.map(f=>[f.name,f.value]),[]]))
const boundMedia=bound?String(output[generated[0].id].inputs.media?.[0]):undefined
const videoSave=chain?String(active.find(n=>n.type==='SaveVideo')?.id):undefined
const review=await invoke({task:'review',token,expected,boundMedia,videoSave})
assert(review.ok,'无法模拟核对提交图')
if(image){
  assert(generated.length===1,'仅为单个 H3 节点比对参考图')
  const source=(link,type)=>{
    const node=Array.isArray(link)&&link[1]===0&&output[link[0]]
    assert(node&&node.class_type===type,'需直连 '+type)
    return node.inputs
  }
  const media=source(output[generated[0].id].inputs.media,'MiniMaxH3EasyMediaLoader')
  const hash=createHash('sha256').update(readFileSync(image)).digest('hex')
  if(bound){
    const {h3Reference}=await import('./Chrome扩展/media.js')
    const target={id:boundMedia,type:'MiniMaxH3EasyMediaLoader',
      inputs:active.find(n=>String(n.id)===boundMedia).inputs.filter(i=>i.link!=null),
      fields:[{name:'media_state',media:'list',value:media.media_state}]}
    assert(h3Reference([target],boundMedia,hash).matched,'目标节点缺少匹配的原图')
  }
  const list=typeof media.media_state==='string'?JSON.parse(media.media_state||'{}'):media.media_state
  const files=(list?.images??[]).map(item=>typeof item==='string'?item:item?.filename)
  for(const [key,link] of Object.entries(media))if(/^images(?:_[2-9])?$/.test(key))
    files.push(source(link,'LoadImage').image)
  assert(files.length===1&&!(list?.videos?.length),'需要唯一参考图片，不可混合其他图片或视频')
  assert(typeof files[0]==='string'&&files[0].split('.')[0]===hash,'云端图片名与本地文件 SHA-256 不匹配')
}
console.log(JSON.stringify({offline:true,generators:generated.length,matchedImage:Boolean(image),blockers:review.blockers}))
if(review.blockers.length)process.exitCode=1
