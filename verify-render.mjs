// Offline regression for an actual single-image PNG and matching workflow.
// Only emits counts, dimensions and numerical node IDs. No page or API calls.
import {readFileSync,statSync} from 'node:fs'
import {crc32} from 'node:zlib'
import {runInNewContext} from 'node:vm'
import {isDeepStrictEqual} from 'node:util'
import {checkOriginal} from './Chrome扩展/chain.js'
import {canvas} from './Chrome扩展/canvas.js'

function check(ok,message){if(!ok)throw Error(message)}
function parse(raw){
  try{return JSON.parse(raw,(_,v)=>{
    if(Number.isInteger(v)&&!Number.isSafeInteger(v))throw Error()
    return v
  })}catch{throw Error('JSON 无效或含超出安全精度的数值')}
}
function extract(file){
  check(statSync(file).size<=64*1024*1024,'PNG 超过 64 MiB')
  const buf=readFileSync(file)
  check(buf.subarray(0,8).toString('hex')==='89504e470d0a1a0a','需要原始 PNG')
  let i=8,width,height,output,end=false,data=false
  while(i+12<=buf.length){
    const size=buf.readUInt32BE(i),next=i+size+12,type=buf.toString('ascii',i+4,i+8)
    check(next<=buf.length&&buf.readUInt32BE(next-4)===crc32(buf.subarray(i+4,next-4)),'PNG 数据损坏')
    const bytes=buf.subarray(i+8,next-4)
    if(i===8){
      check(type==='IHDR'&&size===13,'PNG 头无效')
      width=bytes.readUInt32BE(0);height=bytes.readUInt32BE(4)
    }
    if(type==='tEXt'&&bytes.subarray(0,7).equals(Buffer.from('prompt\0'))){
      check(!output&&size<=4*1024*1024,'重复或过大的执行图')
      output=parse(bytes.toString('utf8',7))
      check(output&&typeof output==='object'&&!Array.isArray(output),'执行图格式不符')
    }
    i=next
    if(type==='IDAT'&&size)data=true
    if(type==='IEND'){end=size===0;break}
  }
  check(end&&data&&i===buf.length,'PNG 未完整结束')
  check(output,'PNG 没有未压缩的 prompt 元数据，请使用平台原图')
  return {width,height,output}
}
async function verify(image,workflow){
  check(image&&workflow,'用法 node verify-render.mjs result.png workflow.json')
  const {width,height,output}=extract(image)
  check(statSync(workflow).size<=8*1024*1024,'工作流过大')
  const wf=parse(readFileSync(workflow,'utf8'))
  check([7,11].includes(wf.nodes?.length)&&Array.isArray(wf.links),'仅验证标准 7 或 11 节点单图副本')
  const ref=new Map(wf.nodes.map(n=>[String(n.id),n]))
  check(ref.size===wf.nodes.length&&ref.size===Object.keys(output).length,'节点数量不一致')
  const links=new Map(wf.links.map(l=>[l[0],l]))
  check(links.size===wf.links.length,'重复连线编号')
  const used=new Set()
  let fields=0
  for(const [id,node] of Object.entries(output)){
    const n=ref.get(id)
    check(/^\d+$/.test(id)&&n&&n.type===node.class_type&&!(n.mode??0),'节点类型或模式不同')
    const names=new Set()
    for(const [key,value] of Object.entries(node.inputs)){
      names.add(key)
      if(Array.isArray(value)){
        const slot=n.inputs.findIndex(i=>i.name===key)
        const link=links.get(n.inputs[slot]?.link)
        check(link&&!used.has(link[0])&&String(link[3])===id&&link[4]===slot&&
          isDeepStrictEqual(value,[String(link[1]),link[2]])&&
          ref.get(String(link[1]))?.outputs[link[2]]?.links?.includes(link[0]),'连线不符 #'+id)
        used.add(link[0])
      }else{
        check(Object.hasOwn(n.widgets_values_named||{},key)&&Object.is(n.widgets_values_named[key],value),'输入值不同或缺少具名字段 #'+id)
        fields++
      }
    }
    for(const input of n.inputs)if(input.link!=null||input.widget)
      check(names.has(input.name),'执行图缺少输入 #'+id)
  }
  check(used.size===links.size,'存在未核对的连线')
  const graph={_nodes:Object.entries(output).map(([id,n])=>({id:Number(id),type:n.class_type,inputs:[],
    widgets:Object.entries(n.inputs).filter(([,v])=>!Array.isArray(v)).map(([name,value])=>({name,value}))}))}
  const app={graph,api:{apiURL:path=>path},graphToPrompt:async()=>({output})}
  const inspect=runInNewContext('('+canvas.toString()+')',{window:{app},crypto,TextEncoder,
    location:{protocol:'https:',hostname:'www.runninghub.cn',pathname:'/comfyui/'},document:{querySelectorAll:()=>[]}})
  const {nodes,token}=await inspect()
  const expected=JSON.stringify(nodes.map(n=>[n.id,n.type,n.fields.map(f=>[f.name,f.value]),n.meta.map(f=>[f.name,f.value]),[]]))
  const review=await inspect({task:'review',token,expected,identify:true,chain:true})
  check(review.ok&&review.image,'不符合单图运行条件')
  check(width===review.image.width&&height===review.image.height,'图片尺寸与执行图不同')
  await checkOriginal(new Blob([readFileSync(image)]),review.image)
  console.log('PASS · '+width+'×'+height+' · '+ref.size+' 节点 · '+links.size+' 连线 · '+fields+' 个输入值 · 正向 #'+review.positive+' · '+review.image.steps+' 步')
}
verify(...process.argv.slice(2)).catch(e=>{
  console.error(e.name==='Error'&&!e.code?e.message:'无法读取文件或结构不符合要求')
  process.exitCode=1
})
