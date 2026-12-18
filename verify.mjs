import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {createHash} from 'node:crypto'
import {pngDigest,h3Reference} from './Chrome扩展/media.js'
import {canvas} from './Chrome扩展/canvas.js'
import {localPlan,validate,payload,failureAdvice} from './Chrome扩展/plan.js'
import {fileGraph} from './Chrome扩展/file.js'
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
const report=await A.invoke({inspect:true})
assert.deepEqual(JSON.parse(JSON.stringify(report.nodes)),[{fields:[{name:'steps'},{name:'cfg'}]}])
assert.equal(report.capabilities.run,false)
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
const sample={nodes:[{id:194,type:'inner',properties:{proxyWidgets:[['49','text']]},inputs:[{name:'text',link:null}]}],
 definitions:{subgraphs:[{id:'inner',inputNode:{id:-10},inputs:[{name:'text'}],
 nodes:[{id:49,type:'CLIPTextEncode',inputs:[{name:'text',link:68}],widgets_values:['海边']}],
 links:[{id:68,origin_id:-10,origin_slot:0}]}]}}
const fields=async data=>(await canvas({},fileGraph(data,'test'))).nodes.flatMap(n=>n.fields.map(f=>f.name))
assert.deepEqual(await fields(sample),['text'])
sample.nodes[0].inputs[0].link=2
assert.deepEqual(await fields(sample),[])
sample.nodes[0].inputs[0].link=null
sample.nodes.push({...sample.nodes[0],id:195})
assert.deepEqual(await fields(sample),[])
console.log('PASS • diagnostics redact values, subgraph links and shared definitions protected')

const sw=frame(24)
const start={path:'workflows/A.json',isModified:false}
const target={path:'workflows/B.json',async load(){return {activeState:{nodes:[{id:3,type:'KSampler'}]}}}}
const store={activeWorkflow:start,persistedWorkflows:[start,target]}
sw.a.extensionManager={workflow:store}
let loads=0
sw.a.loadGraphData=async()=>{loads++}
const original=await read(sw)
const open=()=>sw.invoke({workflow:'open',path:target.path,token:original.token,save:true})
let finish
target.load=()=>new Promise(r=>{finish=r})
const pending=open()
assert.match((await open()).error,/另一个面板/)
assert.match((await sw.invoke(plan(original))).error,/另一个面板/)
store.activeWorkflow={...start}
finish({activeState:{nodes:[{id:3,type:'KSampler'}]}})
assert.match((await pending).error,/当前工作流已变化/)
assert.equal(loads,0)
store.activeWorkflow=start
target.load=async()=>({initialState:{nodes:[{id:3,type:'KSampler'}]}})
start.isModified=true
store.saveWorkflow=async()=>false
assert.match((await open()).error,/未确认保存/)
assert.equal(loads,0)
start.isModified=false
store.persistedWorkflows.push({...target})
assert.match((await open()).error,/路径重复/)
assert.equal(loads,0)
console.log('PASS • concurrent panels, mid-load workflow swap, failed saves and duplicate paths')
const delayed=frame(20)
const s0=await read(delayed)
let calls=0
const widget=delayed.a.graph._nodes[0].widgets[0]
widget.serializeValue=async()=>++calls===1?20:widget.value
assert((await delayed.invoke(plan(s0))).ok)
assert(calls>=2)
console.log('PASS • delayed custom widget serialization settles before success')

{
  const meta=[{name:'@模式',value:'正常'}]
  const source={id:'2',type:'EmptyLatentImage',meta,inputs:[],fields:[{name:'batch_size',value:4}]}
  const sampler={id:'3',type:'KSampler',meta,inputs:[{name:'latent_image',from:'2',slot:0}]}
  const suggest=(nodes,kind='memory')=>failureAdvice(nodes,{node:'3',kind}).change
  assert.deepEqual(suggest([source,sampler]),{id:'2',name:'batch_size',value:1})
  assert(!suggest([source,sampler],'file'))
  assert(!suggest([source,sampler,{...sampler,id:'4'}]))
  assert(!suggest([{...source,type:'CustomLoader'},sampler]))
  assert(!suggest([{...source,meta:[{name:'@模式',value:'旁路'}]},sampler]))
  assert(!suggest([source,{...sampler,inputs:[]}]))
  for(const field of [{value:1},{value:4,min:2},{value:4,choices:[2,4]}])
    assert(!suggest([{...source,fields:[{name:'batch_size',...field}]},sampler]))
  console.log('PASS • memory advice skips shared, bypassed, unsupported or constrained sources')
}

{
  const n={id:'989',type:'SelfLiftAvatarH3Sampler',fields:[{name:'highres_tiling',value:true}],meta:[{name:'@模式',value:'正常'}]}
  const advise=n=>failureAdvice([n],{kind:'h3patch',node:'989'})
  assert.deepEqual(advise(n).change,{id:'989',name:'highres_tiling',value:false})
  assert(!advise({...n,fields:[{name:'highres_tiling',value:false}]}).change)
  assert(!advise({...n,type:'Unrelated'}).change)
  assert(!advise({...n,meta:[]}).change)
  console.log('PASS • H3 patch recovery only for enabled SelfLift samplers with tiling turned on')
}

{
  const png=readFileSync(new URL('./Chrome扩展/icon16.png',import.meta.url))
  const hash=await pngDigest(new File([png],'arbitrary-local-name.png'))
  assert.equal(hash,createHash('sha256').update(png).digest('hex'))
  await assert.rejects(pngDigest(new Blob([png.subarray(0,-1)])),/完整/)
  await assert.rejects(pngDigest({size:64*1024*1024+1}),/64 MiB/)
  const name=hash+'.png'
  const test=frame(20)
  const image={name:'image',value:name,options:{values:['other.png',name]}}
  const list={name:'media_state',type:'hidden',value:'{"images":[{"filename":"old.png"}],"videos":[],"audios":[]}'}
  const loader={id:5,type:'MiniMaxH3EasyMediaLoader',widgets:[list]}
  test.a.graph._nodes.push({id:4,type:'LoadImage',widgets:[image]},loader)
  const snap=await read(test)
  const resolve=nodes=>h3Reference(nodes,'5',hash)
  const ref=resolve(snap.nodes)
  assert.equal(ref.source,'4')
  assert.equal(JSON.parse(ref.value).images[0].filename,name)
  assert(!payload(snap.nodes,'test').includes(hash))
  assert.throws(()=>resolve(snap.nodes.slice(2)),/不匹配/)
  const request={handoff:true,token:snap.token,
    expected:JSON.stringify(snap.nodes.map(n=>[n.id,n.type,n.fields.map(f=>[f.name,f.value]),n.meta.map(f=>[f.name,f.value]),n.inputs.map(i=>[i.name,i.from,i.slot])])),
    changes:validate(snap.nodes,{changes:[{id:5,name:'media_state',value:ref.value}]})}
  image.value='other.png'
  const changed=await read(test)
  assert.throws(()=>resolve(changed.nodes),/不匹配/)
  assert.match((await test.invoke(request)).error,/已变化/)
  image.value=name
  const old=list.value
  test.a.graphToPrompt=async()=>({output:{4:{class_type:'LoadImage',inputs:{image:name}}}})
  assert.match((await test.invoke(request)).error,/缺少媒体列表.*已恢复/)
  assert.equal(list.value,old)
  test.a.graphToPrompt=async()=>({output:{5:{class_type:loader.type,inputs:{media_state:list.value}}}})
  assert.equal((await test.invoke(request)).ok,true)
  assert.equal(loader.properties.media_loader_state,ref.value)
  assert.equal(resolve((await read(test)).nodes).matched,true)
  assert.equal((await test.invoke(reverse({token:snap.token,changes:request.changes}))).ok,true)
  assert.equal(list.value,old)
  loader.inputs=[{name:'images',link:1}]
  const linked=await read(test)
  assert.throws(()=>resolve(linked.nodes),/外部连线/)
  assert.match((await test.invoke(request)).error,/已变化/)
  loader.inputs=[]
  for(const mixed of [{images:[name,name]},{videos:['clip.mp4']},{audios:['sound.wav']},{images:[{filename:name,enabled:false}]}]){
    list.value=JSON.stringify(mixed)
    const current=await read(test)
    assert.throws(()=>resolve(current.nodes),/多素材|附加设置/)
  }
  console.log('PASS • PNG digest, same-page H3 reference preview, stale graph refusal, prompt rollback, undo and mixed inputs')
}
