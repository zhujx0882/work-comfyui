import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {fixture} from './fixture.mjs'
import {defaultMode,characterRule,firstImage,fixedRows,startImage,imageTask,orderedFiles} from './Chrome扩展/character.js'
import {longDraft,estimate} from './Chrome扩展/long.js'
const idea='同一位女子与小鹿，做6个分镜，每镜2秒，生成12秒视频'
assert.equal(defaultMode(idea),'character')
assert.equal(defaultMode('女子连续拍摄'),'continuous')
assert.equal(defaultMode('不要人物，风景'),'continuous')
const shots=longDraft(idea,12,'character',null)
assert.deepEqual(shots.map(s=>s.source),['fresh',...Array(5).fill('anchor')])
assert.deepEqual(shots.map(s=>s.seconds),Array(6).fill(2))
assert.equal(estimate(shots,1,1).images,1)
assert.throws(()=>longDraft(idea,60,'character',null),/数量与总时长/)
const test={mode:'character',shots,character:'白裙，短发'}
const locked=fixedRows(test,[{video:'动作',image:'画面'}])
assert.ok(locked[0].video.startsWith(characterRule(test))&&locked[0].image.includes('白裙'))
assert.deepEqual(fixedRows(test,locked),locked)
Object.assign(shots[0],{png:'first PNG',imageTask:'task1'})
assert.equal(firstImage(test),'first PNG')
assert.equal(startImage(test,shots[4]),'first PNG')
assert.equal(imageTask(test,shots[4]),'task1')
assert.throws(()=>orderedFiles([{name:'1.png'},{name:'01.png'}],2),/编号/)
console.log('PASS • explicit shot length, character prompt protected, original source and receipt retained')
const {c,b,a,p,id,errors,png,worker}=await fixture({writer:'auto',syncImage:true})
try{
  const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
  const click=async s=>{await p.click(s);await idle()}
  const message=()=>p.innerText('#message')
  p.setDefaultTimeout(15000)
  await b.evaluate(()=>{
    const app=window.app,gen=app.graph._nodes.find(n=>n.id===6)
    gen.widgets.push({name:'aspect_ratio',value:'16:9'})
    app.api.apiURL=x=>x
    window.submitted=[]
    app.queuePrompt=async()=>{
      const prompt_id='920000000000000000'+(++window.calls)
      window.submitted.push([gen.widgets.find(w=>w.name==='prompt').value,JSON.parse(app.graph._nodes.find(n=>n.id===5).widgets[0].value).images[0].filename])
      app.api.dispatchEvent(new CustomEvent('executed',{detail:{node:'8',prompt_id,output:{videos:[{filename:'clip.webm',type:'output'}]}}}))
      app.api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id}}))
      return {prompt_id}
    }
  })
  await p.goto('chrome-extension://'+id+'/studio.html')
  await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
  await p.selectOption('#brain','local')
  await p.setViewportSize({width:330,height:820})
  const ref={name:'hero.png',mimeType:'image/png',buffer:png()}
  await p.setInputFiles('#file',ref);await idle()
  await p.fill('#idea',idea)
  await click('#go')
  assert.equal(await p.inputValue('#longMode'),'character',await message())
  await p.fill('#characterText','齐肩黑发，浅蓝连衣裙')
  await click('#longBuild')
  assert.equal(await p.locator('#longShots details').count(),6,await message())
  assert.deepEqual(await p.locator('#longShots select').evaluateAll(es=>es.map(e=>e.value)),Array(6).fill('ref'))
  assert.equal(await p.evaluate(()=>document.querySelector('main').scrollWidth>document.querySelector('main').clientWidth),false)
  await p.setInputFiles('#castFiles',[ref]);await idle()
  assert.match(await message(),/各选一张/)
  const board={...ref,buffer:readFileSync('Chrome扩展/icon48.png')}
  const files=[10,5,4,3,2,1].map(i=>({...board,name:i+'.png'}))
  await p.setInputFiles('#castFiles',[...files.slice(0,5),{...files[5],buffer:Buffer.from('bad image')}]);await idle()
  assert.match(await message(),/仅支持/)
  assert.deepEqual(await p.locator('#longShots select').evaluateAll(es=>es.map(e=>e.value)),Array(6).fill('ref'))
  await p.setInputFiles('#castFiles',files)
  await p.waitForSelector('#review[open]')
  assert.match(await p.innerText('#details'),/第 6 段 · 10.png/)
  assert.match(await p.innerText('#details'),/与第 1 段相同/)
  await click('#review [value=cancel]')
  assert.deepEqual(await p.locator('#longShots select').evaluateAll(es=>es.map(e=>e.value)),Array(6).fill('ref'))
  await p.setInputFiles('#longShots details:nth-child(2) input[accept^="image"]',board)
  await p.waitForSelector('#review[open]')
  await click('#approve')
  assert.equal(await p.locator('#longShots select').nth(1).inputValue(),'board',await message())
  await p.click('#castExport');await p.waitForSelector('#review[open]')
  assert.match(await p.innerText('#details'),/第 6 段 · .*浅蓝连衣裙/)
  await click('#review [value=cancel]')
  if(process.env.CAST_OUT)await p.screenshot({path:process.env.CAST_OUT})
  await p.click('#longStart');await p.waitForSelector('#review[open]')
  assert.equal((await p.innerText('#details')).split('浅蓝连衣裙').length,7)
  assert.equal(await p.locator('#details img').count(),2)
  await click('#review [value=cancel]')
  assert.equal(await b.evaluate(()=>window.uploads+window.calls),0)
  console.log('PASS • six-shot sidebar, sorted import, cancel, individual override, matching visual review, no writes')
  const bytes=await p.evaluate(async()=>{
    const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d')
    canvas.width=320;canvas.height=180
    const stream=canvas.captureStream(15),r=new MediaRecorder(stream,{mimeType:'video/webm;codecs=vp8'})
    const data=[]
    r.ondataavailable=e=>data.push(e.data)
    const done=new Promise(resolve=>r.onstop=resolve)
    r.start()
    const start=performance.now()
    while(performance.now()-start<2050){
      ctx.fillStyle='rgb(40,'+Math.round(25+(performance.now()-start)/10)+',140)'
      ctx.fillRect(0,0,320,180)
      await new Promise(ok=>setTimeout(ok,45))
    }
    r.stop();await done;stream.getTracks().forEach(t=>t.stop())
    return Array.from(new Uint8Array(await new Blob(data).arrayBuffer()))
  })
  await b.route('**/view?*',r=>r.fulfill({contentType:'video/webm',body:Buffer.from(bytes)}))
  await p.uncheck('#longAuto')
  await p.click('#longStart');await click('#approve')
  assert.match(await p.innerText('#longInfo'),/完成 6 \/ 6/,await message())
  const entries=await b.evaluate(()=>window.submitted)
  assert.equal(entries.length,6)
  assert.ok(entries.every(([s])=>s.includes('浅蓝连衣裙')))
  assert.notEqual(entries[0][1],entries[1][1])
  assert.ok(entries.slice(2).every(([,name])=>name===entries[0][1]))
  assert.equal(await a.evaluate(()=>window.calls),0)
  await p.click('#castCompare')
  await p.waitForSelector('#review[open]')
  assert.equal(await p.locator('#details img').count(),19)
  await click('#approve')
  await p.reload();await p.waitForSelector('#recent');await p.click('#recent')
  await p.getByText('继续项目',{exact:true}).first().click();await idle()
  assert.match(await p.innerText('#longInfo'),/完成 6 \/ 6/)
  assert.equal(await p.inputValue('#castText'),'齐肩黑发，浅蓝连衣裙')
  assert.equal(await b.evaluate(()=>window.calls),6)
  assert.deepEqual(errors,[])
  console.log('PASS • six simulated video submissions use correct PNGs, 18 decoded frames, reference and history restored')
  await p.reload()
  await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
  await p.selectOption('#brain','local')
  await p.fill('#idea','同一位女子，制作2个分镜，每镜2秒，生成4秒视频')
  await click('#newLong')
  await p.fill('#totalSeconds','4')
  await click('#longBuild')
  assert.match(await p.innerText('#longBill'),/1 图、2 视频/,await message())
  await p.uncheck('#longAuto')
  await p.click('#longStart');await click('#approve')
  assert.match(await p.innerText('#longInfo'),/完成 2 \/ 2/,await message())
  assert.equal(await a.evaluate(()=>window.calls),1)
  const last=await worker.evaluate(async()=>(await chrome.storage.local.get('studioLog')).studioLog.slice(0,3))
  assert.ok(last[2].task&&last[0].sourcePNG.task===last[2].task&&last[1].sourcePNG.task===last[2].task)
  assert.equal(last[0].sourcePNG.digest,last[1].sourcePNG.digest)
  assert.deepEqual(errors,[])
  console.log('PASS • no reference generates one still, both video receipts point to the same original task and PNG')
  const oldId=await p.evaluate(async()=>{
    const {allItems,saveLong}=await import('./library.js')
    const base=(await allItems()).find(x=>x.shots.length===6)
    const list=base.shots
    Object.assign(base,{mode:'continuous',id:crypto.randomUUID(),rev:0,title:'旧项目回归',time:Date.now()})
    delete base.character
    for(const i of [4,5]){
      const {scene,motion,seconds,caption}=list[i]
      list[i]={scene,motion,seconds,caption,source:'tail',state:'waiting'}
    }
    Object.assign(list[4],{state:'video',receipt:'watched'})
    await saveLong(base)
    return base.id
  })
  await p.reload();await p.waitForSelector('#recent');await p.click('#recent')
  await p.locator('#conversations input').fill('旧项目回归')
  await p.getByText('继续项目',{exact:true}).first().click();await idle()
  await p.click('#castTitle');await p.click('#castApply');await click('#approve')
  const current=await p.evaluate(async key=>{
    const {getItem}=await import('./library.js')
    const x=await getItem(key)
    return [x.mode,x.shots.filter(s=>s.file).length,x.shots[4].receipt,x.shots[4].source,x.shots[5].source]
  },oldId)
  assert.deepEqual(current,['character',4,'watched','tail','ref'])
  assert.equal(await b.evaluate(()=>window.calls),8)
  assert.deepEqual(errors,[])
  console.log('PASS • switch only waiting shots in a legacy project, four clips and fifth pending receipt retained')
}finally{await c.close()}
