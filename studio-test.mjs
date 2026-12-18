import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {fixture} from './fixture.mjs'
const {a,b,c,p,id,errors,png,worker}=await fixture({syncImage:true,writer:'auto'})
const counts=async()=>[await a.evaluate(()=>window.calls),...await b.evaluate(()=>[window.uploads,window.calls])]
const message=()=>p.innerText('#message')
const ready=async()=>{
 await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
 await p.selectOption('#brain','local')
}
const idle=async()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
const submit=async(ok=true)=>{
 await p.click('#start')
 await p.click(ok?'#approve':'#review [value=cancel]')
 await idle()
}
try{
 p.setDefaultTimeout(5000)
 await p.goto('chrome-extension://'+id+'/studio.html')
 await ready()
 for(const [width,height] of [[320,550],[360,780],[450,950]]){
  await p.setViewportSize({width,height})
  assert.equal(await p.evaluate(()=>document.body.scrollWidth<=innerWidth&&document.querySelector('footer').getBoundingClientRect().bottom<=innerHeight+1),true)
  if(process.env.STUDIO_OUT&&width===360)await p.screenshot({path:process.env.STUDIO_OUT+'/studio.png'})
 }
 await p.fill('#idea','private-positive')
 await p.click('[data-kind=both]');await idle()
 assert.equal(await p.locator('#steps select').count(),2)
 assert.equal(await p.inputValue('#strategy'),'review')
 if(process.env.STUDIO_OUT)await p.screenshot({path:process.env.STUDIO_OUT+'/plan.png'})
 await submit(false)
 assert.deepEqual(await counts(),[0,0,0])
 await submit()
 assert.deepEqual(await counts(),[1,0,0],await message())
 await p.locator('#results button').first().click();await idle()
 await submit()
 assert.deepEqual(await counts(),[1,1,1],await message())
 console.log('PASS • compact studio, cancel, review image, explicit PNG transfer to video')
 await p.reload();await ready()
 await p.click('[data-kind=both]');await idle()
 await p.selectOption('#strategy','auto')
 await p.fill('#scene','private-positive') // Same source, same optimized PNG as the reviewed run.
 await p.fill('#motion','主体保持一致，镜头平稳推进')
 await submit()
 assert.deepEqual(await counts(),[2,1,2],await message())
 assert.equal(await b.evaluate(()=>window.app.graph._nodes.find(n=>n.id===6).widgets[0].value),'主体保持一致，镜头平稳推进，细节清晰')
 console.log('PASS • approved automatic relay and verified motion write, no repeated upload')
 const logs=await worker.evaluate(async()=>(await chrome.storage.local.get('studioLog')).studioLog)
 const videos=logs.filter(r=>r.kind==='video')
 const digest=createHash('sha256').update(png()).digest('hex')
 assert.deepEqual(videos.map(r=>[r.task,r.sourcePNG]),[
  ['9100000000000000002',{digest,task:'9000000000000000002'}],
  ['9100000000000000001',{digest,task:'9000000000000000001'}]
 ])
 assert.ok(logs.filter(r=>r.kind==='image').every(r=>!r.sourcePNG))
 await p.reload();await ready()
 await p.click('[data-kind=projects]');await idle()
 const receipt=p.locator('#log .sourcePNG').first()
 assert.match(await receipt.innerText(),/9000000000000000002/)
 const verifyFile=async buffer=>{
  await receipt.locator('input[type=file]').setInputFiles({name:'source.png',mimeType:'image/png',buffer})
  await idle()
  return receipt.innerText()
 }
 const other=Buffer.from(png());other[64]^=1
 assert.match(await verifyFile(other),/不一致/)
 assert.match(await verifyFile(png()),/完全一致/)
 assert.deepEqual(await counts(),[2,1,2])
 assert.deepEqual(await worker.evaluate(async()=>(await chrome.storage.local.get('studioLog')).studioLog),logs)
 console.log('PASS • source PNG receipt for both reviewed and automatic transfer, local comparison leaves ledger and queue unchanged')
 await p.reload();await ready()
 await p.click('[data-kind=both]');await idle()
 await p.fill('#scene','private-positive')
 await a.evaluate(()=>window.missing=true)
 await submit()
 assert.deepEqual(await counts(),[3,1,2])
 // Reuse the same tab for another editor with an identical title and graph.
 const videoPath=path=>b.evaluate(path=>history.pushState({},'',path),path)
 await videoPath('/workflow/other')
 await p.reload();await ready()
 await p.waitForSelector('#alert input:not([type=file])')
 await p.click('[data-kind=image]');await idle()
 assert.equal(await p.innerText('#start'),'优化并预览')
 await p.click('#start');await p.waitForSelector('#review[open]')
 assert.match(await p.innerText('#dialogTitle'),/仅预览/)
 assert.doesNotMatch(await p.innerText('#details'),/可能消耗 RunningHub 积分/)
 assert.equal(await p.innerText('#approve'),'核对旧任务')
 await p.click('#approve');await idle()
 assert.equal(await p.evaluate(()=>document.activeElement.id),'alert')
 assert.match(await message(),/待核对/)
 assert.equal(await p.isVisible('#alert'),true)
 assert.deepEqual(await counts(),[3,1,2])
 const attach=buffer=>p.locator('#alert input[type=file]').setInputFiles({name:'receipt.png',mimeType:'image/png',buffer})
 await attach(Buffer.from('invalid'));await idle()
 assert.equal(await p.isVisible('#alert'),true)
 await attach(png());await p.click('#approve');await idle()
 assert.equal(await p.isVisible('#alert'),false)
 assert.equal(await p.locator('#steps select').count(),1)
 assert.equal(await p.isDisabled('#start'),true,'a different workflow must not inherit the recovered image')
 assert.equal(await p.inputValue('#steps select'),'')
 assert.match(await p.innerText('#steps'),/原定工作流/)
 await p.click('#scan');await idle()
 assert.equal(await p.isDisabled('#start'),true)
 await videoPath('/workflow/video')
 await p.click('#scan');await idle()
 assert.equal(await p.isDisabled('#start'),false)
 assert.equal(await p.inputValue('#steps select'),'0')
 await videoPath('/workflow/other')
 await p.click('#scan');await idle()
 assert.equal(await p.isDisabled('#start'),true,'a reused tab ID does not prove workflow identity')
 await p.click('#steps .pickerSummary')
 await p.click('#steps .pickerChoice')
 assert.equal(await p.isDisabled('#start'),false)
 await submit(false)
 await p.reload();await ready()
 await p.click('[data-kind=projects]');await idle()
 await p.locator('#gallery button').first().click();await idle()
 assert.equal(await p.isDisabled('#start'),true,'gallery must retain the original destination')
 await p.click('#edit')
 await p.click('#go');await idle()
 assert.equal(await p.isDisabled('#start'),true,'editing the motion must preserve the image binding')
 await videoPath('/workflow/video')
 assert.deepEqual(await counts(),[3,1,2])
 console.log('PASS • recovered destination, same-tab workflow switch, explicit retarget and cancel')
 assert.deepEqual(errors,[])
 console.log('PASS • pending record survives reload, duplicate blocked, original proof, resume without rerun')

 await a.evaluate(()=>window.missing=false)
 await p.reload();await ready()
 await p.fill('#idea','生成2张湖面风景')
 await p.click('#go');await idle()
 assert.equal(await p.inputValue('#count'),'2')
 await p.click('#more summary')
 await p.fill('#variants','日出')
 await submit()
 assert.deepEqual(await counts(),[5,1,2],await message())
 assert.equal(await a.evaluate(()=>window.app.graph._nodes.find(n=>n.id===10).widgets[0].value),'湖面风景，细节清晰')
 console.log('PASS • batch seeds, variant and return to base prompt')
 await p.reload();await ready()
 await p.fill('#idea','生成一张白色风帆')
 await p.click('#go');await idle()
 await p.selectOption('#strategy','manual')
 await submit()
 assert.deepEqual(await counts(),[5,1,2])
 assert.equal(await a.evaluate(()=>window.app.graph._nodes.find(n=>n.id===10).widgets[0].value),'白色风帆，细节清晰')
 await a.evaluate(()=>{
  const run=window.app.queuePrompt
  window.app.queuePrompt=async()=>{await run();return true}
 })
 const stamp=new Date(Date.now()+8*3600*1000).toISOString().slice(0,19).replace('T',' ')
 const card=(id,title='QA')=>'<div class="history-item"><div class="history-name__title">'+title+'</div><div class="history-create-time">'+stamp+'</div>taskid: '+id+' 生成中</div>'
 await a.evaluate(html=>document.body.innerHTML=html,'任务列表<div class="workflow-title"><div class="title"><div class="show"><p>QA</p></div></div></div><div class="history-list">'+card('9000000000000000005')+'</div>')
 await p.selectOption('#strategy','review')
 await p.click('#start');await p.click('#approve')
 await p.waitForFunction(()=>document.querySelector('#stage').textContent.includes('未返回任务编号'))
 const alarm=await worker.evaluate(()=>chrome.alarms.get('studioWatch'))
 assert.equal(alarm.periodInMinutes,1)
 await p.reload();await ready()
 await a.evaluate(html=>document.querySelector('.history-list').insertAdjacentHTML('beforeend',html),card('9000000000000000006')+card('9000000000000000007','Other'))
 await p.evaluate(async()=>{const m=await import('./recovery.js');await m.inspectPending()})
 await p.waitForFunction(()=>document.querySelector('#alert').textContent.includes('9000000000000000006'))
 assert.doesNotMatch(await p.innerText('#alert'),/900000000000000000[57]/)
 assert.deepEqual(await counts(),[6,1,2])
 p.once('dialog',d=>d.accept('9000000000000000006'))
 await p.getByText('读取原页回执与结果').click();await idle()
 assert.equal(await p.isVisible('#alert'),false,await message())
 assert.deepEqual(await counts(),[6,1,2])
 assert.equal(await worker.evaluate(()=>chrome.alarms.get('studioWatch')),undefined)
 assert.equal(await p.locator('#steps select').count(),1)
 console.log('PASS • parameter only, read-only alarm, exclude old and foreign cards, recover on user matched event')
 await p.reload();await ready()
 let plans=0
 await p.route('https://api.deepseek.com/chat/completions',r=>{
  const body=r.request().postDataJSON()
  assert.match(body.messages[0].content,/创作助手/)
  assert.doesNotMatch(JSON.stringify(body),/白色风帆|private-positive|fixture\.runninghub/)
  plans++
  return r.fulfill({json:{choices:[{message:{content:JSON.stringify({scene:'金色阳光',motion:'运镜',op:{action:'delete'}})}}]}})
 })
 await worker.evaluate(()=>chrome.storage.session.set({key:'isolated-only'}))
 await p.selectOption('#brain','ai')
 await p.fill('#idea','生成一张山谷的照片')
 await p.click('#go');await p.click('#review [value=cancel]');await idle()
 assert.equal(plans,0)
 await p.click('#go');await p.click('#approve');await idle()
 assert.equal(await p.inputValue('#scene'),'金色阳光',await message())
 assert.equal(plans,1)
 assert.deepEqual(await counts(),[6,1,2])
 assert.deepEqual(errors,[])
 console.log('PASS • mocked creative planning consent, data minimization, ignore unexpected operations')

 // A queue acknowledgement arrives after the controller has been closed.
 // A same-title concurrent task must not take the place of the exact receipt.
 await p.reload();await ready()
 await a.evaluate(()=>{
  window.app.queuePrompt=()=>new Promise(resolve=>{
   window.calls++
   window.acknowledge=()=>{
    const prompt_id='9000000000000000008'
    window.app.api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id}}))
    resolve({prompt_id})
   }
  })
 })
 await p.click('[data-kind=image]');await idle()
 await p.click('#start');await p.click('#approve')
 await p.waitForFunction(()=>document.querySelector('#stage').textContent.includes('等待页面回执'))
 await p.reload();await ready()
 await p.waitForSelector('#alert input:not([type=file])')
 await p.fill('#alert input:not([type=file])','9000000000000000009')
 await a.evaluate(html=>{
  document.querySelector('.history-list').insertAdjacentHTML('beforeend',html)
  window.acknowledge()
 },card('9000000000000000009')+card('9000000000000000008'))
 const inspect=async()=>p.evaluate(async()=>{
  const m=await import('./recovery.js')
  await m.inspectPending()
  return {record:await m.pending(),evidence:(await chrome.storage.session.get('studioEvidence')).studioEvidence}
 })
 const watch=await worker.evaluate(async()=>(await chrome.storage.session.get('studioWatch')).studioWatch)
 await worker.evaluate(w=>chrome.storage.session.set({studioWatch:{...w,ticket:'wrong'}}),watch)
 assert.equal((await inspect()).record.task,undefined)
 await worker.evaluate(w=>chrome.storage.session.set({studioWatch:w}),watch)
 const observed=await inspect()
 assert.equal(observed.record.task,'9000000000000000008')
 assert.deepEqual(observed.evidence.cards.map(c=>c.id),[observed.record.task])
 await p.waitForFunction(()=>document.querySelector('#alert input[readonly]')?.value==='9000000000000000008')
 assert.deepEqual(await counts(),[7,1,2])
 assert.equal(await p.locator('#alert h2').count(),1)
 await a.close()
 await inspect()
 await worker.evaluate(()=>chrome.storage.session.clear())
 await p.reload();await ready()
 await p.waitForSelector('#alert input[readonly]')
 assert.equal(await p.inputValue('#alert input[readonly]'),'9000000000000000008')
 assert.match(await p.innerText('#alert'),/平台执行完成/)
 assert.deepEqual(errors,[])
 console.log('PASS • delayed exact receipt survives source closure and session loss, concurrent card excluded')

} catch(e){
 console.error(errors,await message(),(await p.innerText('body')).slice(0,520))
 throw e
} finally {await c.close()}

// A manually matched event may have no downloadable original. The user
// must not lose the verified task number between matching and PNG recovery.
{
 const {a,b,c,p,id,errors,worker,png,output}=await fixture({syncImage:true,writer:'auto'})
 try{
  p.setDefaultTimeout(6000)
  const number='9000000000000000001'
  const open=async()=>{
   await p.goto('chrome-extension://'+id+'/studio.html')
   await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
  }
  const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
  await a.evaluate(()=>{
   window.missing=true
   const queue=window.app.queuePrompt
   window.app.queuePrompt=async()=>{await queue();return true}
  })
  await open()
  await p.click('[data-kind=both]');await idle()
  await p.click('#start');await p.click('#approve')
  await p.waitForFunction(()=>document.querySelector('#stage').textContent.includes('未返回任务编号'))
  await worker.evaluate(()=>chrome.alarms.clear('studioWatch'))
  await p.reload()
  await p.waitForSelector('#alert input:not([type=file])')
  const read=()=>p.getByText('读取原页回执与结果').click()
  const record=()=>worker.evaluate(async()=>(await chrome.storage.local.get('studioPending')).studioPending)
  p.once('dialog',d=>d.accept('9000000000000000123'))
  await read();await idle()
  assert.equal((await record()).task,undefined)
  p.once('dialog',d=>d.accept(number))
  await read();await idle()
  assert.match(await p.innerText('#message'),/SaveImage/)
  assert.equal((await record()).task,number,'persist the matched receipt before trying to fetch the missing PNG')
  assert.equal(await p.inputValue('#alert input[readonly]'),number)
  assert.equal(await a.evaluate(()=>window.calls),1)
  // With no /view download the simulated PNG must be constructed from the actual optimized graph.
  Object.assign(output,await a.evaluate(async()=>(await window.app.graphToPrompt()).output))
  await a.close()
  await worker.evaluate(()=>chrome.storage.session.clear())
  await p.reload()
  await p.waitForSelector('#alert input[readonly]')
  assert.equal(await p.inputValue('#alert input[readonly]'),number)
  await p.locator('#alert input[type=file]').setInputFiles({name:'source.png',mimeType:'image/png',buffer:png()})
  await p.click('#approve');await idle()
  assert.equal(await record(),undefined)
  assert.equal(await p.isVisible('#alert'),false)
  assert.equal(await p.locator('#steps select').count(),1)
  assert.deepEqual(await b.evaluate(()=>[window.uploads,window.calls]),[0,0])
  assert.deepEqual(errors,[])
  console.log('PASS • manual receipt persists through missing PNG and session loss, verified image resumes without upload or submission')

  // A lost video acknowledgement must retain the original image evidence
  // even when the sidebar and extension session are both gone.
  await b.evaluate(()=>{window.app.queuePrompt=async()=>{window.calls++;return true}})
  await p.fill('#motion','缓慢向前')
  await p.click('#start');await p.click('#approve')
  await p.waitForFunction(()=>document.querySelector('#stage').textContent.includes('未返回任务编号'))
  const pendingVideo=await record()
  assert.equal(pendingVideo.kind,'video')
  assert.equal(pendingVideo.task,undefined)
  assert.deepEqual(pendingVideo.sourcePNG,{digest:createHash('sha256').update(png()).digest('hex'),task:number})
  assert.doesNotMatch(JSON.stringify(pendingVideo),/source\.png|缓慢向前|private-positive|data:image/)
  await worker.evaluate(()=>chrome.storage.session.clear())
  await p.reload()
  const proof=p.locator('#alert .sourcePNG')
  await proof.waitFor()
  assert.ok((await proof.innerText()).includes(number))
  await proof.locator('input').setInputFiles({name:'compare.png',mimeType:'image/png',buffer:png()})
  await idle()
  assert.match(await proof.innerText(),/完全一致/)
  assert.match(await p.innerText('#alert h2'),/回执待核对/)
  assert.deepEqual(await record(),pendingVideo)
  assert.deepEqual(await b.evaluate(()=>[window.uploads,window.calls]),[1,1])
  assert.deepEqual(errors,[])
  console.log('PASS • lost video receipt preserves recovered PNG evidence across restart without confirming video or retrying')
 }finally{await c.close()}
}

// An identical local file has no proven link to a previous task. A reference
// already present on the canvas has no locally verified file at all.
{
 const {a,b,c,p,id,errors,worker,png}=await fixture({writer:'auto'})
 try{
  p.setDefaultTimeout(5000)
  const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
  const local=png()
  for(const upload of [true,false]){
   await p.goto('chrome-extension://'+id+'/studio.html')
   await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
   if(upload){
    await p.locator('#file').setInputFiles({name:'unrelated.png',mimeType:'image/png',buffer:local})
    await idle()
   }
   await p.selectOption('#brain','local')
   await p.click(upload?'#go':'[data-kind=video]');await idle()
   await p.fill('#motion','缓慢推进')
   await p.click('#start');await p.click('#approve');await idle()
   const entry=await worker.evaluate(async()=>(await chrome.storage.local.get('studioLog')).studioLog?.[0])
   assert.equal(entry?.kind,'video',await p.innerText('#message'))
   assert.deepEqual(entry.sourcePNG,upload?{digest:createHash('sha256').update(local).digest('hex')}:undefined)
  }
  assert.equal(await a.evaluate(()=>window.calls),0)
  assert.deepEqual(await b.evaluate(()=>[window.uploads,window.calls]),[1,2])
  assert.deepEqual(errors,[])
  console.log('PASS • local PNG has no inferred image task and existing canvas references receive no false proof')
 }finally{await c.close()}
}
