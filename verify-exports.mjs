// Compare named API inputs with the editable fields in a matching workflow export.
// Only counts and node/field identifiers are printed. No writes, network or prompts.
import {readFileSync} from 'node:fs'
import {canvas} from './Chrome扩展/canvas.js'
import {fileGraph} from './Chrome扩展/file.js'
import assert from 'node:assert/strict'

const files=process.argv.slice(2)
if(!files.length)throw Error('请传入普通工作流文件名，同目录应有同名 _api.json')
const read=async file=>{
  const f=fileGraph(JSON.parse(readFileSync(file,'utf8')),'check')
  const {nodes,error}=await canvas({},f)
  assert(nodes,error)
  return nodes
}
for (const [i,filename] of files.entries()){
  const nodes=await read(filename)
  const api=await read(filename.replace(/\.json$/i,'_api.json'))
  let compared=0
  const bad=[]
  for(const n of nodes){
    const target=api.find(a=>a.id===n.id)
    if(!target)continue
    assert.equal(target.type,n.type,'节点类型不一致 #'+n.id)
    for(const field of n.fields){
      const other=target.fields.find(f=>f.name===field.name)
      if(!other)continue
      compared++
      if(!Object.is(field.value,other.value))bad.push('#'+n.id+' '+field.name)
    }
  }
  assert(compared>0,'找不到可交叉核对的同名字段')
  assert(!bad.length,'不一致字段 '+bad.join(', '))
  console.log('PASS • Pair '+(i+1)+' • '+nodes.length+' nodes, '+nodes.flatMap(n=>n.fields).length+' editable fields, '+compared+' matching API values')
}
