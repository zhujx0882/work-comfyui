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
