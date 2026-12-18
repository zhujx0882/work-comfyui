import assert from 'node:assert/strict'
import {routePlan,intentOf} from './Chrome扩展/route.js'
import {canvas} from './Chrome扩展/canvas.js'
import {fileGraph} from './Chrome扩展/file.js'

for(const [goal,intent] of [
  ['生成一张木舟照片，再做成 10 秒视频，不要字幕','both'],
  ['图生视频','video'],['把这张照片做成短片','video'],['视频模仿，拆出分镜','imitate'],
  ['生成一张视频封面','image'],['分镜出图','story'],['文生视频',''],
  ['别生成图片',''],['文生图还是图生视频',''],['#3 步数=12','']
])assert.equal(intentOf(goal),intent,goal)
const node=(class_type,inputs={})=>({class_type,inputs})
const image={
  1:node('CLIPTextEncode',{text:'private-positive'}),2:node('CLIPTextEncode',{text:'private-negative'}),
  3:node('EmptyLatentImage'),4:node('KSampler',{positive:['1',0],negative:['2',0],latent_image:['3',0]}),
  5:node('VAEDecode',{samples:['4',0]}),6:node('SaveImage',{images:['5',0]})
}
const video={
  7:node('LoadImage',{image:'private-file.png'}),
  8:node('MiniMaxH3EasyMediaLoader',{images:['7',0]}),
  9:node('MiniMaxH3Easy',{media:['8',0]}),
  10:node('CreateVideo',{images:['9',0]}),11:node('SaveVideo',{video:['10',0]})
}
const tab=async data=>({label:'same name',snap:await canvas({},fileGraph(data,'same name'))})
const connected=await tab({...image,...video,8:node('MiniMaxH3EasyMediaLoader',{images:['5',0]})})
const unsupported=await tab({...image,...video})
const missing=await tab({...video,7:node('LoadImage',{image:'example.png'})})
const a=await tab(image),b=await tab(video)
const muted=structuredClone(a)
muted.snap.nodes.find(n=>n.id==='6').meta=[{name:'@模式',value:'静音'}]
const cycle=await tab({...image,5:node('VAEDecode',{samples:['5',0]})})
const wrong=await tab({...video,10:node('CreateVideo',{audio:['9',0]})})
const source=[missing,a,b,connected,unsupported,muted,cycle,wrong,await tab(image)]
const before=JSON.stringify(source)
const plan=routePlan(source,'先出图再做视频')
assert.deepEqual(plan.stages[0].options.map(o=>[o.index,o.focus]),[[1,'1'],[8,'1']])
assert.deepEqual(plan.stages[1].options.map(o=>o.index),[2,0])
assert.match(plan.stages[1].options[1].hints.join(''),/替换/)
assert.deepEqual(plan.combined.options.map(o=>o.index),[3])
assert.equal(JSON.stringify(source),before)
assert.doesNotMatch(JSON.stringify(plan),/private-/)
console.log('PASS • local intent, live output paths, tied tabs, mixed graphs, missing media, disabled outputs, cycles and privacy')

const direct=await tab({...video,12:node('SelfLiftAvatarH3Sampler',{positive:['9',0]}),10:node('CreateVideo',{images:['12',0]})})
const native=await tab({...video,8:node('MiniMaxH3EasyMediaLoader',{media_state:JSON.stringify({images:[{filename:'private.png'}]})})})
const mediaPlan=routePlan([direct,native],'图生视频').stages[0].options
assert.deepEqual(mediaPlan.map(o=>o.index),[1,0])
assert.match(mediaPlan[0].hints.join(''),/媒体列表有 1 张图片/)
assert.match(mediaPlan[1].hints.join(''),/断开 #8.images/)
assert.doesNotMatch(JSON.stringify(mediaPlan),/private/)
console.log('PASS • prioritize internal H3 media and flag the incompatible direct input without leaking filenames')

const {draft,shotList,validateCreative,routeIndex}=await import('./Chrome扩展/director.js')
const task=draft('生成一张雪山湖畔的红舟照片，再做成 5 秒视频')
assert.equal(task.kind,'both')
assert.equal(task.scene,'雪山湖畔的红舟照片')
assert.equal(task.seconds,5)
assert.equal(draft('沿用上一张图，只改镜头，缓慢向右平移').kind,'video')
assert.equal(draft('制作10秒竖屏视频').ratio,'9:16')
assert.deepEqual(shotList('远山。湖面。小船',12).map(x=>x.seconds),[5,5,2])
assert.equal(validateCreative({review:'可用'}).review,'可用')
assert.throws(()=>validateCreative({op:{action:'delete'}}))
console.log('PASS • creative prompts, reuse, shot durations and structured response filtering')
const named={resolution:'480P',aspect_ratio:'16:9',seconds:5}
const n={id:13,type:'MiniMaxH3Easy',inputs:Object.keys(named).map(name=>({name,widget:{name}})),
 widgets_values:Object.values(named),widgets_values_named:named}
const sampler={id:14,type:'SelfLiftAvatarH3Sampler',inputs:[{name:'seed',widget:{name:'seed'}}],
 widgets_values:[1,'fixed'],widgets_values_named:{seed:1,control_after_generate:'fixed'}}
const graph=fileGraph({nodes:[n,sampler],links:[]},'test')
const {nodes,token}=await canvas({},graph)
assert.deepEqual(nodes[0].fields.map(f=>f.name),Object.keys(named))
assert.deepEqual(nodes[1].fields.map(f=>f.name),['seed'])
const change=await canvas({token,changes:[{id:'13',name:'seconds',old:5,value:10}]},graph)
assert.ok(change.ok,change.error)
assert.equal(named.seconds,10)
assert.equal(n.widgets_values[2],10)
named.seconds=6
const conflict=await tab({nodes:[n],links:[]})
assert.equal(conflict.snap.nodes[0].fields.some(f=>f.name==='seconds'),false)
console.log('PASS • H3 offline mirrored duration and sampler seed with conflict exclusion')

const routeChoice=(key,tabId)=>({key,t:{tabId}})
const original='handoff:https://fixture.runninghub.cn/workflow/video'
const otherSite=original.replace('.cn/','.ai/')
const picks=[routeChoice(otherSite,1),routeChoice(original,2),routeChoice(original,3)]
assert.equal(routeIndex(picks,{key:original,tabId:1}),-1)
assert.equal(routeIndex(picks,{key:original}),-1)
assert.equal(routeIndex(picks,{key:original,tabId:3}),2)
assert.equal(routeIndex(picks.slice(0,1),{key:original,tabId:1}),-1)
assert.equal(routeIndex(picks.slice(0,2),{key:original,tabId:1}),1)
assert.equal(routeIndex(picks),0)
console.log('PASS • preserve workflow identity across reordered tabs, duplicate destinations and domain changes')

const safe={...picks[1],why:[]},busy={...picks[2],why:['此页有未结束的请求']}
assert.equal(routeIndex([busy,safe],{key:original,tabId:1}),1)
assert.equal(routeIndex([busy,safe],{key:original,tabId:3}),0)
assert.equal(routeIndex([busy],{key:original,tabId:1}),-1)
assert.equal(routeIndex([{...safe,deferred:true}],{key:original,tabId:1}),-1)
assert.equal(routeIndex([{...safe,key:original+'-renamed'}],{key:original,tabId:2}),-1)
console.log('PASS • unique eligible same-key fallback only, no rerouting an existing busy target or a deferred receipt')
