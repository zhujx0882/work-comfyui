import assert from 'node:assert/strict'
import {editGraph,parseOperation} from './Chrome扩展/structure.js'
import {fileGraph} from './Chrome扩展/file.js'
import {canvas} from './Chrome扩展/canvas.js'
const link=(id,a,b,parentId)=>({id,origin_id:a,target_id:b,origin_slot:0,target_slot:0,type:'IMAGE',...(parentId?{parentId}:{})})
const make=(id,input=null,outputs=[])=>({id,type:'Test',pos:[id*100,100],size:[120,100],inputs:[{name:'source image',type:'IMAGE',link:input}],outputs:[{name:'IMAGE',type:'IMAGE',links:outputs}]})
const original={
  version:1,state:{lastLinkId:3,lastNodeId:4},
  nodes:[make(1,null,[1,2]),make(2,1,[3]),make(3,2),make(4,3)],
  links:[link(1,1,2,102),link(2,1,3,101),link(3,2,4)],
  reroutes:[{id:101,pos:[50,0],linkIds:[1,2]},{id:102,pos:[75,0],linkIds:[1],parentId:101}]
}
const run=(g,text,ids=['1','2','3','4'])=>editGraph(g,parseOperation(text),new Set(ids))
const legacy={version:0.4,last_node_id:4,last_link_id:3,nodes:structuredClone(original.nodes),
  links:original.links.map(l=>[l.id,l.origin_id,0,l.target_id,0,l.type]),extra:{reroutes:original.reroutes,linkExtensions:[{id:1,parentId:102},{id:2,parentId:101}]}}
for(const g of [original,legacy]){
  const before=structuredClone(g)
  const {data,change}=run(g,'断开 #2.source image')
  const points=data.reroutes||data.extra.reroutes
  assert.deepEqual(points,[{id:101,pos:[50,0],linkIds:[2]}])
  assert.match(change.value,/#102/)
  if(g===legacy)assert.deepEqual(data.extra.linkExtensions,[{id:2,parentId:101}])
  const connected=run(data,'连接 #1.image → #2.source image').data
  assert.equal(connected.nodes[1].inputs[0].link,4)
  assert.equal(connected.links.length,3)
  const batch=run(g,'删除 #1， #2')
  assert.equal(batch.data.nodes.length,2)
  assert.equal(batch.data.links.length,0)
  assert.equal((batch.data.reroutes||batch.data.extra.reroutes).length,0)
  assert.match(batch.change.value,/3 条连线/)
  assert.equal(batch.change.old.split('→').length-1,6)
  assert(batch.data.nodes.every(n=>n.inputs[0].link===null))
  assert.throws(()=>run(g,'删除 #1,#2',['1']),/范围/)
  assert.throws(()=>run(g,'删除 #1,#1'),/重复/)
  assert.throws(()=>run(g,'删除 #1,#2,#3,#4'),/全部/)
  assert.throws(()=>run(g,'连接 #2.IMAGE → #1.source image'),/循环/)
  assert.throws(()=>run(g,'连接 #1.IMAGE → #2.source image'),/已有连线/)
  const duplicate=structuredClone(data)
  duplicate.nodes[0].outputs.push({name:'IMAGE',type:'IMAGE',links:[]})
  assert.throws(()=>run(duplicate,'连接 #1.IMAGE → #2.0'),/重名/)
  assert.equal(run(duplicate,'连接 #1.1 → #2.0').data.links.length,3)
  assert.deepEqual(g,before)
}
const bad=structuredClone(original)
bad.reroutes[0].parentId=102
assert.throws(()=>run(bad,'删除 #2'),/不一致/)
const broken=structuredClone(original)
broken.reroutes[0].linkIds=[]
assert.throws(()=>run(broken,'断开 #2.0'),/不一致/)
const floating={...original,nodes:[...original.nodes,make(5)],floatingLinks:[{origin_id:5}]}
assert.throws(()=>run(floating,'删除 #5',['5']),/悬空/)
assert.throws(()=>run({...original,extra:legacy.extra},'删除 #2'),/两套/)
console.log('PASS • version 0.4/1 links, shared reroutes, named ports, batch deletion, ambiguity, scope, cycles and malformed graphs')

const sub={...structuredClone(original),id:'unique',inputNode:{id:-10},outputNode:{id:-20},
  inputs:[{name:'external',linkIds:[5]}],outputs:[{name:'out',linkIds:[6]}]}
sub.nodes[0].inputs[0].link=5
sub.nodes[3].outputs[0].links=[6]
sub.links.push(link(5,-10,1),link(6,4,-20))
sub.state.lastLinkId=6
const root={version:.4,last_node_id:100,last_link_id:7,nodes:[{id:100,type:'unique'}],links:[],definitions:{subgraphs:[sub]}}
const initial=structuredClone(root)
const allowed=(await canvas({},fileGraph(root,'test'))).nodes.map(n=>n.id)
const cut=run(root,'断开 #100:2.source image',allowed).data
assert.deepEqual(cut.definitions.subgraphs[0].state,sub.state)
const restored=run(cut,'连接 #100:1.IMAGE → #100:2.source image',allowed).data
assert.equal(restored.last_link_id,8)
assert.deepEqual(restored.definitions.subgraphs[0].state,{...sub.state,lastLinkId:8})
assert.equal(restored.definitions.subgraphs[0].nodes[1].inputs[0].link,8)
assert.equal(restored.definitions.subgraphs[0].links.length,5)
assert.deepEqual(restored.definitions.subgraphs[0].inputs,sub.inputs)
assert.deepEqual(restored.definitions.subgraphs[0].outputs,sub.outputs)
assert.throws(()=>run(root,'断开 #100:1.0',allowed),/边界/)
assert.throws(()=>run(root,'删除 #100:4',allowed),/边界/)
assert.throws(()=>run(root,'连接 #100:1.0 → #100.0',allowed),/跨越/)
assert.throws(()=>run({...root,nodes:[...root.nodes,{id:101,type:'unique'}]},'删除 #100:3',allowed),/复用/)
assert.deepEqual(root,initial)
console.log('PASS • unique subgraph edits, counter synchronization and shared/boundary protections')

const demo={nodes:[
  {id:1,type:'BasicScheduler',widgets_values:['simple',6,1],widgets_values_named:{scheduler:'simple',steps:6,denoise:1}},
  {id:2,type:'MiniMaxH3Easy',inputs:[{name:'prompt',widget:{name:'prompt'},link:null}],
    widgets_values:['example'],widgets_values_named:{prompt:'example'},
    properties:{minimax_h3_prompt_reference_doc:{version:1,text:'example',parts:[{type:'text',text:'example'}]}}}
],links:[]}
const offline=fileGraph(demo,'fixture')
const widgets=offline.graph._nodes.map(n=>n.widgets)
widgets[0].find(w=>w.name==='steps').value=8
assert.equal(demo.nodes[0].widgets_values_named.steps,8)
assert.equal(demo.nodes[0].widgets_values[1],8)
widgets[1][0].value='changed'
const custom=demo.nodes[1],doc=custom.properties.minimax_h3_prompt_reference_doc
assert.deepEqual([custom.widgets_values[0],custom.widgets_values_named.prompt,doc.text,doc.parts[0].text],Array(4).fill('changed'))
doc.parts[0].type='dialogue'
demo.nodes[0].widgets_values_named.steps=9
const conflict=fileGraph(demo,'fixture').graph._nodes
assert(!conflict[0].widgets.some(w=>w.name==='steps'))
assert(!conflict[1].widgets.length)
assert.throws(()=>{widgets[0].find(w=>w.name==='steps').value=22},/不同记录/)
console.log('PASS • synchronized positional and named fields, protected rich prompts and conflicting records')

// Read-only submission graph checks must not accept unrelated labels, wrong
// class types, or expose arbitrary prompt values in the diagnostics.
import {runInNewContext} from 'node:vm'
async function checkEnum(type,key,label,saved,outputType=type){
  const n={id:5,type,inputs:[],widgets:[{name:key,value:label}]}
  const app={graph:{_nodes:[n]},graphToPrompt:async()=>({output:{5:{class_type:outputType,inputs:{[key]:saved}}}})}
  const inspect=runInNewContext('('+canvas.toString()+')',{window:{app},crypto,location:{protocol:'https:',hostname:'www.runninghub.cn',pathname:'/comfyui/'},document:{querySelectorAll:()=>[]}})
  const {nodes,token}=await inspect()
  const expected=JSON.stringify(nodes.map(n=>[n.id,n.type,n.fields.map(f=>[f.name,f.value]),n.meta.map(f=>[f.name,f.value]),[]]))
  const review=await inspect({task:'review',token,expected})
  assert(review.ok,review.error)
  return review
}
const h3='MiniMaxH3Easy'
for(const [key,label,value] of [['mode','参考生视频','reference'],['mode','图生或首尾帧','image'],['keyframe_role','首帧优先','first'],['ref_image_size','1K 面积（约1MP）','1k']]){
  const r=await checkEnum(h3,key,label,value)
  assert.equal(r.mapped.length,1)
  assert.equal(r.warnings.length,1)
  assert.equal(r.mismatches.length,0)
  for(const bad of [await checkEnum(h3,key,label,'unexpected-value'),await checkEnum('Other',key,label,value),await checkEnum(h3,key,label,value,'Other')]){
    assert.equal(bad.mismatches.length,1)
    assert.equal(bad.mapped.length,0)
    assert(!JSON.stringify(bad).includes('unexpected-value'))
  }
}
assert.equal((await checkEnum('LoadVideo','file','','')).warnings.length,1)
console.log('PASS • MiniMax H3 exact option mapping, wrong values, unrelated types and missing inputs')

for(const [type,key,value] of [
  ['CheckpointLoaderSimple','ckpt_name',null],['CheckpointLoaderSimple','ckpt_name','  '],
  ['CheckpointLoaderSimple','ckpt_name','None'],['CheckpointLoaderSimple','ckpt_name',['absent',0]],
  ['Writer','UNKNOWN','sensitive example'],['Save','UNKNOWN_1',true]
]){
  let calls=0
  const n={id:99,type,inputs:[],widgets:[]}
  const app={graph:{_nodes:[n]},queuePrompt:async()=>{calls++},api:new EventTarget(),
    graphToPrompt:async()=>({output:{99:{class_type:type,inputs:{[key]:value}}}})}
  const invoke=runInNewContext('('+canvas.toString()+')',{window:{app},crypto,location:{protocol:'https:',hostname:'www.runninghub.cn',pathname:'/comfyui/'},document:{querySelectorAll:()=>[]}})
  const {nodes,token}=await invoke()
  const expected=JSON.stringify(nodes.map(n=>[n.id,n.type,[],n.meta.map(f=>[f.name,f.value]),[]]))
  const report=await invoke({task:'review',token,expected})
  assert.equal(report.blockers.length,1)
  assert(!JSON.stringify(report).includes('sensitive example'))
  assert.match((await invoke({task:'run',token,expected})).error,/已阻止提交/)
  assert.equal(calls,0)
}
assert.equal((await checkEnum('CheckpointLoaderSimple','ckpt_name','good','good')).blockers.length,0)
assert.equal((await checkEnum('Writer','text','UNKNOWN','UNKNOWN')).blockers.length,0)
console.log('PASS • missing checkpoints and UNKNOWN widget names block queueing without disclosing values')

// A local H3 mock with an unrelated media loader to catch graph-wide guesses.
async function videoCheck(media,mode='reference',models={ref2va_model:'r',fl2va_model:'i'},origin={class_type:'VAEDecode',inputs:{}},sampler){
  let calls=0
  const output={
    1:{class_type:'MiniMaxH3EasyLoader',inputs:models},
    2:{class_type:h3,inputs:{mode,h3_bundle:['1',0],media:['3',0]}},
    3:{class_type:'MiniMaxH3EasyMediaLoader',inputs:media},
    4:{class_type:'MiniMaxH3EasyMediaLoader',inputs:{media_state:'{"images":["unrelated.png"]}'}},
    5:origin,
    ...(sampler?{989:{class_type:'SelfLiftAvatarH3Sampler',inputs:sampler}}:{})
  }
  const app={graph:{_nodes:[{id:2,type:h3,inputs:[],widgets:[]}]},api:new EventTarget(),
    graphToPrompt:async()=>({output}),queuePrompt:async()=>{calls++}}
  const invoke=runInNewContext('('+canvas.toString()+')',{window:{app},crypto,location:{protocol:'https:',hostname:'www.runninghub.cn',pathname:'/comfyui/'},document:{querySelectorAll:()=>[]}})
  const {nodes,token}=await invoke()
  const expected=JSON.stringify(nodes.map(n=>[n.id,n.type,[],n.meta.map(f=>[f.name,f.value]),[]]))
  const review=await invoke({task:'review',token,expected})
  assert(review.ok,review.error)
  assert(!JSON.stringify(review).includes('private'))
  if(review.blockers.length)assert.match((await invoke({task:'run',token,expected})).error,/已阻止提交/)
  assert.equal(calls,0)
  return review.blockers.join(',')
}
const emptyMedia={media_state:'{"images":[],"audios":[],"videos":[]}'}
assert.match(await videoCheck(emptyMedia),/缺少参考图.*#3/)
assert.match(await videoCheck({...emptyMedia,images:['missing',0]}),/缺少参考图/)
assert.match(await videoCheck({media_state:'private'}),/无法核对/)
assert.match(await videoCheck({media_state:{videos:['private.mp4']}},'image'),/缺少首尾帧/)
assert.equal(await videoCheck({media_state:{videos:['private.mp4']}}),'')
assert.equal(await videoCheck({media_state:'{"images":[{"filename":"private.png"}]}'}),'')
assert.equal(await videoCheck({...emptyMedia,images:['5',0]}),'')
assert.equal(await videoCheck({...emptyMedia,images_9:['5',0]},'图生或首尾帧'),'')
assert.match(await videoCheck({...emptyMedia,images:['5',0]},'参考生视频',{ref2va_model:'None'}),/H3 模型/)
assert.equal(await videoCheck(emptyMedia,'text'),'')
console.log('PASS • H3 reference media, connected image source, missing model, empty and malformed lists, no queue')

for(const image of [null,'','None','example.png','example.png [input]','private.png']){
  const r=await videoCheck({...emptyMedia,images:['5',0]},'reference',undefined,{class_type:'LoadImage',inputs:{image}})
  if(image==='private.png')assert.equal(r,'')
  else assert.match(r,/#5 请先上传/)
}
assert.match(await videoCheck({images:['5',1]},'reference',undefined,{class_type:'LoadImage',inputs:{image:'private.png'}}),/#5 请先上传/)
console.log('PASS • H3 direct LoadImage placeholder and mask protection')
const linkedImage={images:['5',0]}
for(const missing of ['无','未选择','None',null,[],['absent',0],false]){
  assert.match(await videoCheck(linkedImage,'reference',{ref2va_model:missing}),/H3 模型/)
}
const badDefaults={ref2va_model:'private',fl2va_model:'无',text_encoder:'Anima-3.8B-expanded_adapter.safetensors',video_vae:'ace_1.5_vae.safetensors',audio_vae:'ace_1.5_vae.safetensors'}
assert.match(await videoCheck(linkedImage,'reference',badDefaults),/text_encoder.*video_vae.*audio_vae/)
assert.equal(await videoCheck(linkedImage,'reference',{ref2va_model:'r',fl2va_model:'无'}),'')
assert.match(await videoCheck(linkedImage,'image',{ref2va_model:'r',fl2va_model:'无'}),/H3 模型/)
console.log('PASS • localized unset choices, mode-specific H3 weights, incompatible encoder and VAE defaults')

const builtIn={media_state:'{"images":[{"filename":"private.png"}]}'}
const h3Check=(media,mode)=>videoCheck(media,'reference',undefined,undefined,{highres_tiling:false,highres_tiling_mode:mode})
assert.match(await h3Check(builtIn,''),/#989 .*highres_tiling_mode/)
assert.match(await h3Check(linkedImage,'global_stream'),/#3 .*images .*上传媒体/)
assert.match(await h3Check({...builtIn,...linkedImage},'global_stream'),/#3 .*上传媒体/)
assert.equal(await h3Check(builtIn,'global_stream'),'')
console.log('PASS • reject empty hidden tiling mode and incompatible SelfLift direct images before queueing')
