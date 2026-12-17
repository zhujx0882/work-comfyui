import assert from 'node:assert/strict'
import {canvas} from './canvas.js'
import {localPlan,validate,payload} from './plan.js'
import {fileGraph} from './file.js'
import {runInNewContext} from 'node:vm'
const make=(steps)=>({id:3,type:'KSampler',widgets:[
 {name:'steps',value:steps,options:{min:1,max:100}},
 {name:'cfg',value:7},{name:'api_key',value:'private'},
 {name:'seed',value:123},{name:'test',value:'sk-'+'x'.repeat(32)}],inputs:[{name:'seed',link:1}]})
function frame(steps,host='www.runninghub.cn'){
 const a={graph:{_nodes:[make(steps)]},canvas:{graph:{},selected_nodes:{3:true}}}
 const world={window:{comfyAPI:{app:{app:a}}},location:{protocol:'https:',hostname:host},document:{title:'test',querySelectorAll:()=>[]},crypto,setTimeout}
 return {a,invoke:runInNewContext('('+canvas.toString()+')',world)}
}
const A=frame(20),B=frame(32,'editor.runninghub.ai')
const read=async f=>JSON.parse(JSON.stringify(await f.invoke()))
const a=await read(A),b=await read(B)
assert.deepEqual(a.selected,['3'])
assert.deepEqual(a.nodes[0].fields.map(f=>f.name),['steps','cfg'])
assert(!payload(a.nodes,'hi').includes('private'))
assert.equal(await read(frame(3,'runninghub.cn.example.com')),null)
const plan=s=>({token:s.token,changes:validate(s.nodes,localPlan(s.nodes,'把步数改为 28\n#3 cfg=6.5'))})
const p=plan(a),q=plan(b)
assert.throws(()=>validate(a.nodes,localPlan(a.nodes,'步数=101')))
assert.throws(()=>localPlan([...a.nodes,...b.nodes],'步数=22'))
assert((await B.invoke(p)).error)
assert((await A.invoke(p)).ok)
assert.equal((await read(B)).nodes[0].fields[0].value,32)
assert((await B.invoke(q)).ok)
const reverse=p=>({...p,changes:p.changes.map(c=>({...c,value:c.old,old:c.value}))})
assert((await A.invoke(reverse(p))).ok)
assert.equal((await read(A)).nodes[0].fields[0].value,20)
assert.equal((await read(B)).nodes[0].fields[0].value,28)
B.a.graph._nodes[0].widgets[0].value=44
assert((await B.invoke(reverse(q))).error)
assert.equal(B.a.graph._nodes[0].widgets[0].value,44)
A.a.graph._nodes[0].widgets[1].callback=v=>{if(v===6.5)throw Error('rejected')}
assert((await A.invoke(p)).error)
assert.equal((await read(A)).nodes[0].fields[0].value,20)
A.a.graph._nodes[0]=make(20)
assert((await A.invoke(p)).error)
console.log('PASS • two independent documents, duplicate node IDs, stale writes, rollback, undo, field filtering')
for (const source of [{nodes:[{id:6,type:'CLIPTextEncode',widgets_values:['日落']}],links:[]},{6:{class_type:'CLIPTextEncode',inputs:{text:'日落'}}}]){
 const f=fileGraph(source,'test')
 const s=await canvas({},f)
 const changes=validate(s.nodes,localPlan(s.nodes,'#6 提示词=大海'))
 assert((await canvas({changes,token:s.token},f)).ok)
 assert(JSON.stringify(source).includes('大海'))
}
console.log('PASS • workflow and API JSON round trip')
