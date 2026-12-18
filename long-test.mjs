import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
import {splitDuration,longDraft,estimate} from './Chrome扩展/long.js'
for(const n of [11,60,61,120,240,599,600]){
 const parts=splitDuration(n)
 assert.equal(parts.reduce((a,b)=>a+b,0),n)
 assert.equal(parts.length,Math.ceil(n/10))
 assert.ok(parts.every(s=>s>0&&s<=10))
}
for(const x of [-5,0,10.5,601])assert.throws(()=>splitDuration(x))
for(const [mode,images] of [['story',23],['continuous',0],['mixed',7]]){
 const shots=longDraft('晨雾。红舟。',240,mode,true)
 assert.equal(shots[0].source,'ref')
 assert.deepEqual(estimate(shots,2,.5),{images,videos:24,seconds:240,amount:120+images*2})
}
console.log('PASS • 60/120/240/600s timelines, non-round tails, mode counts and estimates')
const {c,b,a,p,id,png,errors,worker}=await fixture({syncImage:true})
const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
const click=async s=>{await p.click(s);await idle()}
const message=()=>p.innerText('#message')
const counts=async()=>[await a.evaluate(()=>window.calls),...await b.evaluate(()=>[window.uploads,window.calls])]
const open=async()=>{
 await p.goto('chrome-extension://'+id+'/studio.html')
 await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
 await p.selectOption('#brain','local')
}
try{
 p.setDefaultTimeout(45000)
 await b.evaluate(()=>{
  const api=window.app.api
  api.apiURL=s=>s
  const gen=window.app.graph._nodes.find(n=>n.id===6)
  gen.widgets.push({name:'aspect_ratio',value:'16:9'})
  window.refs=[]
  window.app.queuePrompt=async()=>{
   const task='910000000000000000'+(++window.calls)
   const seconds=gen.widgets.find(w=>w.name==='seconds').value
   const emit=(prompt_id,name)=>api.dispatchEvent(new CustomEvent('executed',{detail:{node:'8',prompt_id,
    output:{videos:[{filename:name,type:'output'}]}}}))
   window.refs.push(window.app.graph._nodes[0].widgets[0].value)
   emit('foreign','foreign.webm')
   if(!window.missing)emit(task,seconds+'.webm')
   api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id:task}}))
   return {prompt_id:task}
  }
 })
 await open()
 await p.setViewportSize({width:370,height:850})
 await p.setInputFiles('#file',{name:'ref.png',mimeType:'image/png',buffer:png()});await idle()
 await p.fill('#idea','参考图生成 240 秒 16:9 720P 视频，镜头缓慢推近')
 await click('#go')
 assert.ok(await p.isVisible('#longSetup'),await message())
 assert.equal(await p.inputValue('#totalSeconds'),'240')
 if(process.env.LONG_OUT)await p.screenshot({path:process.env.LONG_OUT+'/long-setup.png'})
 await click('#longBuild')
 assert.equal(await p.locator('#longShots details').count(),24,await message())
 assert.match(await p.innerText('#longBill'),/0 图、24 视频/)
 assert.equal(await p.locator('#longRoutes select').count(),1)
 assert.ok(await p.isEnabled('#longStart'),await p.innerText('#longRoutes'))
 assert.ok(await p.evaluate(()=>document.body.scrollWidth<=innerWidth))
 await p.click('#longStart')
 await click('#review [value=cancel]')
 assert.deepEqual(await counts(),[0,0,0])
 console.log('PASS • user PNG retained, video-only 24 segment preview, cancellation and narrow sidebar')
 await p.click('#longRedraft')
 await click('#approve')
 await p.fill('#totalSeconds','11')
 await p.fill('#longTitle','fixture 11')
 await click('#longBuild')
 await p.locator('#longShots details').first().locator('input:not([type=file])').fill('开场')
 if(process.env.LONG_OUT)await p.screenshot({path:process.env.LONG_OUT+'/long-plan.png'})
 const videos=await p.evaluate(async()=>Promise.all([10,1].map(async seconds=>{
  const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d')
  canvas.width=320;canvas.height=180
  const stream=canvas.captureStream(15),rec=new MediaRecorder(stream,{mimeType:'video/webm;codecs=vp8'})
  const chunks=[]
  rec.ondataavailable=e=>chunks.push(e.data)
  const done=new Promise(resolve=>rec.onstop=resolve)
  rec.start()
  const start=performance.now()
  while(performance.now()-start<seconds*1000+50){
   ctx.fillStyle='rgb(50,'+Math.round(30+205*((performance.now()-start)/1000/seconds))+',120)'
   ctx.fillRect(0,0,320,180)
   await new Promise(r=>setTimeout(r,50))
  }
  rec.stop();await done;stream.getTracks().forEach(t=>t.stop())
  return Array.from(new Uint8Array(await new Blob(chunks).arrayBuffer()))
 })))
 const downloads=[]
 await b.route('**/view?*',async r=>{
  const name=new URL(r.request().url()).searchParams.get('filename')
  downloads.push(name)
  return r.fulfill({contentType:'video/webm',body:Buffer.from(videos[name==='10.webm'?0:1])})
 })
 const run=async()=>{
  await p.click('#longStart')
  await p.waitForFunction(()=>document.querySelector('#review').open||!document.querySelector('#composer').inert)
  assert.ok(await p.isVisible('#review'),await message())
  await click('#approve')
 }
 await run()
 assert.deepEqual(await counts(),[0,2,2],await message())
 assert.deepEqual(downloads,['10.webm','1.webm'])
 assert.equal(await b.evaluate(()=>new Set(window.refs).size),2)
 assert.ok(await p.isVisible('#longResult video'),await message())
 assert.ok(await p.evaluate(()=>Math.abs(document.querySelector('#longResult video').duration-11)<.8))
 assert.ok(await p.isDisabled('#longStart'))
 assert.deepEqual(await worker.evaluate(()=>chrome.storage.local.get('studioPending')),{})
 console.log('PASS • exact task and video node, native PNG tail relay and decoded 11s local assembly')
 await open()
 await click('[data-kind=projects]')
 const saved=p.locator('#saved article').filter({hasText:'fixture 11'})
 await saved.getByText('打开长视频').click();await idle()
 assert.equal(await p.locator('#longShots details').count(),2)
 assert.ok(await p.isDisabled('#longStart'))
 const last=p.locator('#longShots details').last()
 await last.locator('summary').click()
 await last.getByText('重做本段').click()
 await click('#approve')
 await p.uncheck('#longAuto')
 await b.evaluate(()=>window.missing=true)
 await run()
 assert.equal(await p.isDisabled('#longStart'),true)
 assert.match(await p.innerText('#longShots'),/待导入短片/)
 assert.deepEqual(await counts(),[0,2,3])
 await open();await click('[data-kind=projects]')
 await saved.getByText('打开长视频').click();await idle()
 assert.equal(await p.isDisabled('#longStart'),true)
 assert.match(await p.innerText('#longShots'),/9100000000000000003/)
 await last.locator('input[type=file]').setInputFiles({name:'clip.webm',mimeType:'video/webm',buffer:Buffer.from(videos[1])})
 await click('#approve')
 assert.ok(await p.isEnabled('#longCompose'),await message())
 assert.deepEqual(await counts(),[0,2,3])
 console.log('PASS • persistent completed shots, single redo, missing file stops, reload and manual recovery without extra charge')
 // A new project without a supplied PNG must create a fresh image.
 await open()
 await p.fill('#idea','混合拍摄，生成 120 秒 16:9 视频，文案：小船靠岸。')
 await click('#go')
 assert.equal(await p.inputValue('#totalSeconds'),'120')
 assert.equal(await p.inputValue('#longMode'),'mixed')
 await click('#longBuild')
 assert.match(await p.innerText('#longBill'),/4 图、12 视频/)
 assert.equal(await p.locator('#longRoutes select').count(),2)
 await p.click('#longRedraft');await click('#approve')
 await p.selectOption('#longMode','story')
 await p.fill('#totalSeconds','1')
 await p.fill('#longTitle','New image')
 await click('#longBuild')
 await p.uncheck('#longAuto')
 await b.evaluate(()=>window.missing=false)
 await run()
 assert.deepEqual(await counts(),[1,3,4],await message())
 assert.ok(await p.isEnabled('#longCompose'),await message())
 const pair=await worker.evaluate(async()=>(await chrome.storage.local.get('studioLog')).studioLog.slice(0,2))
 assert.equal(pair[0].sourcePNG.task,pair[1].task)
 const conflict=await p.evaluate(async()=>{
  const {saveLong,allItems}=await import('./library.js')
  const original=(await allItems()).find(x=>x.title==='New image')
  const stale=structuredClone(original)
  await saveLong(original)
  try{await saveLong(stale);return false}catch(e){return /其他侧栏/.test(e.message)}
 })
 assert.ok(conflict)
 console.log('PASS • mixed 120s script, new image to video with matched receipt and stale project rejection')
 await open()
 await worker.evaluate(()=>chrome.storage.session.set({key:'isolated-only'}))
 let requests=0
 await p.route('https://api.deepseek.com/chat/completions',r=>{
  const body=r.request().postDataJSON()
  assert.doesNotMatch(JSON.stringify(body),/fixture\.runninghub|private-positive|data:image/)
  requests++
  const shots=Array.from({length:12},(_,i)=>({scene:'第 '+requests+' 批，镜头 '+(i+1),motion:'向前移动',caption:'字幕 '+i,seconds:8}))
  return r.fulfill({json:{choices:[{message:{content:JSON.stringify({shots})}}]}})
 })
 await p.fill('#idea','制作 4 分钟的智能分镜视频。文案：红舟穿过湖面。')
 await click('#go')
 assert.equal(await p.inputValue('#totalSeconds'),'240')
 await p.click('#longAI')
 await p.click('#review [value=cancel]');await idle()
 assert.equal(requests,0)
 await p.click('#longAI')
 await p.click('#approve');await click('#approve')
 assert.equal(requests,2)
 assert.equal(await p.locator('#longShots details').count(),24,await message())
 assert.match(await p.locator('#longShots details').last().locator('textarea').first().inputValue(),/第 2 批/)
 assert.match(await p.innerText('#longBill'),/24 图、24 视频/)
 assert.deepEqual(await counts(),[1,3,4])
 console.log('PASS • explicit per-batch AI consent, 4 minute script, actual seconds and route kept local')
 if(process.env.LONG_60){
  await p.bringToFront()
  const report=await p.evaluate(async data=>{
   const {compose,sample}=await import('./film.js')
   const file=new File([Uint8Array.from(data)],'source.webm',{type:'video/webm'})
   const clips=Array.from({length:6},(_,i)=>({file,start:0,end:10,caption:'镜头 '+(i+1)}))
   const blob=await compose({clips,ratio:'16:9',canvas:document.createElement('canvas'),progress:()=>{},signal:new AbortController().signal})
   const r=await sample(blob,19)
   return {duration:r.duration,width:r.width,height:r.height,changes:r.changes}
  },videos[0])
  console.log('60s decoded',report)
  assert.ok(Math.abs(report.duration-60)<1&&report.width===1280&&report.height===720&&report.changes>5)
  console.log('PASS • six captioned segments composed and decoded at 720p')
 }
 assert.deepEqual(errors,[])
}finally{await c.close()}
