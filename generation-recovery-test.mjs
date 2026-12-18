// Offline extension tests. The only two tabs are simulated workflows.
import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
import {shotPrompt,longDraft} from './Chrome扩展/long.js'
const example={scene:'清晨森林中的舞者和松鼠',motion:'低角度推近，抬手旋转',caption:'字幕不进提示词'}
const board=longDraft('60 秒视频',60,'continuous',true,Array(6).fill(example))
assert.deepEqual(board.map(s=>s.source),['ref','tail','tail','tail','tail','tail'])
for(const s of board)assert.equal(shotPrompt(s),example.scene+'。'+example.motion)
assert.equal(shotPrompt({scene:'森林',motion:'森林，缓慢推近'}),'森林，缓慢推近')
const {c,b,a,p,id,png,errors,worker}=await fixture({writer:'auto'})
try{
 p.setDefaultTimeout(12000)
 const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
 const click=async s=>{await p.click(s);await idle()}
 const open=async()=>{
  await p.goto('chrome-extension://'+id+'/studio.html')
  await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
  await p.selectOption('#brain','local')
 }
 const pending=()=>worker.evaluate(async()=>(await chrome.storage.local.get('studioPending')).studioPending)
 const calls=()=>b.evaluate(()=>window.calls)
 const load=async()=>{
  await open();await click('[data-kind=projects]')
  await p.locator('#saved article').getByText('打开长视频').click();await idle()
 }
 await b.evaluate(()=>{
  const gen=window.app.graph._nodes.find(n=>n.id===6)
  gen.widgets.push({name:'aspect_ratio',value:'16:9'})
  window.app.queuePrompt=async()=>{
   window.calls++
   window.submitted=gen.widgets.find(w=>w.name==='prompt').value
   throw new Error('Failed to fetch private-fixture-text')
  }
 })
 await open()
 await p.setInputFiles('#file',{name:'ref.png',mimeType:'image/png',buffer:png()});await idle()
 await p.fill('#idea','参考图生成 60 秒 16:9 720P 视频，清晨森林起舞')
 await click('#go');await click('#longBuild')
 const first=p.locator('#longShots details').first()
 await first.locator('textarea').first().fill(example.scene)
 await first.locator('textarea').last().fill(example.motion)
 await first.locator('input:not([type=file])').fill(example.caption)
 await p.click('#longStart')
 await p.waitForSelector('#review[open]')
 assert.ok((await p.innerText('#details')).includes(shotPrompt(example)))
 await p.click('#approve')
 await p.waitForFunction(()=>document.querySelector('#message').innerText.includes('排队连接异常'))
 assert.equal(await b.evaluate(()=>window.submitted),shotPrompt(example)+'，细节清晰')
 const record=await pending()
 assert.ok(record.watch.ticket)
 assert.ok(!JSON.stringify(record).includes('private-fixture-text'))
 assert.equal(await calls(),1)
 console.log('PASS • six-shot reference plan preserves scene and motion end to end, network failure redacted')
 // Lose the panel and session while the original workflow is still open.
 await worker.evaluate(()=>chrome.storage.session.clear())
 await load()
 assert.equal(await p.getByText('读取原页回执与结果').count(),1)
 assert.ok(await p.isDisabled('#longStart'))
 assert.ok(await p.isHidden('#longStart'))
 assert.equal(await p.innerText('#longResolve'),'核对第 1 段回执')
 await p.click('#longResolve');await click('#keepPrior')
 assert.equal(await p.evaluate(()=>document.activeElement.id),'alert')
 const reset=p.getByText('账单确认未受理，恢复预览')
 await reset.click();await click('#review [value=cancel]')
 assert.equal((await pending()).id,record.id)
 // Simulate a v0.20.5 record. It kept tab and time, but lost the session ticket.
 await worker.evaluate(async()=>{
  const {studioPending}=await chrome.storage.local.get('studioPending')
  delete studioPending.watch
  await chrome.storage.local.set({studioPending})
 })
 await load()
 assert.equal(await p.getByText('读取原页回执与结果').count(),1)
 await reset.click();await click('#approve')
 assert.equal(await pending(),undefined,await p.innerText('#message'))
 assert.ok(await p.isEnabled('#longStart'),await p.innerText('#message'))
 assert.equal(await calls(),1)
 await load()
 assert.equal(await first.locator('textarea').first().inputValue(),example.scene)
 assert.equal(await first.locator('textarea').last().inputValue(),example.motion)
 assert.ok(await p.isEnabled('#longStart'))
 assert.equal(await p.locator('#longShots details').count(),6)
 console.log('PASS • lost session, cancellation, verified return to preview and reopening preserve all six shots without requeue')
 await p.click('#longStart');await p.click('#approve')
 await p.waitForFunction(()=>document.querySelector('#message').innerText.includes('排队连接异常'))
 await load()
 await p.click('#longResolve')
 assert.match(await p.innerText('#priorDetails'),/本次将预览第 1 段/)
 await p.click('#forcePrior')
 await p.waitForSelector('#review[open]')
 assert.match(await p.innerText('#dialogTitle'),/第 1 段/)
 assert.doesNotMatch(await p.innerText('#details'),/第 2 段/)
 assert.equal(await pending(),undefined)
 assert.equal(await calls(),2)
 await p.click('#approve')
 await p.waitForFunction(()=>document.querySelector('#message').innerText.includes('排队连接异常'))
 assert.equal(await calls(),3)
 assert.notEqual((await pending()).id,record.id)
 console.log('PASS • force on original project retries only the affected shot once after final confirmation')
 await load()
 await p.click('#longResolve')
 await b.evaluate(()=>window.app.api.dispatchEvent(new CustomEvent('execution_start',{detail:{prompt_id:'9100000000000000123'}})))
 await click('#forcePrior')
 assert.match(await p.innerText('#message'),/执行事件/)
 assert.ok(await pending())
 await reset.click();await click('#approve')
 assert.match(await p.innerText('#message'),/执行事件/)
 assert.ok(await pending())
 assert.equal(await calls(),3)
 assert.equal(await a.evaluate(()=>window.calls),0)
 assert.deepEqual(errors,[])
 console.log('PASS • delayed execution event blocks reset even when confirmation was already open')
}finally{await c.close()}

{
 const {c,b,p,id,errors}=await fixture({writer:'auto'})
 try{
  await p.goto('chrome-extension://'+id+'/studio.html')
  await b.evaluate(()=>{
   document.body.innerHTML='<div>任务列表</div><div id="notice">响应失败，请稍后重试</div>'
   window.app.graph._nodes.find(n=>n.id===5).widgets[0].value=JSON.stringify({images:[{filename:'example.png'}]})
   window.app.queuePrompt=async()=>{
    window.calls++
    const prompt_id='9100000000000000055'
    window.app.api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id}}))
    return {data:{taskId:prompt_id}}
   }
  })
  const submit=save=>p.evaluate(async save=>{
   const {scan,submit}=await import('./engine.js')
   const {handoffKey}=await import('./bridge.js')
   const {pending,archive}=await import('./recovery.js')
   const t=(await scan()).live.find(t=>t.url.endsWith('/video'))
   t.embedded=true
   let restored=false
   try{
    const {record}=await submit({kind:'video',t},{to:handoffKey(t),project:'test',shot:{index:1,total:6}},
     {videoSave:save},null,{check(){},status(){},beforeQueueStop:async()=>{restored=true}})
    await archive(record,'视频完成')
    return {id:record.task}
   }catch(e){return {error:e.message,pending:!!await pending(),restored}}
  },save)
  const offline=await submit('8')
  assert.match(offline.error,/网络响应失败/)
  assert.equal(offline.pending,false)
  await b.evaluate(()=>document.querySelector('#notice').remove())
  const invalid=await submit('7')
  assert.match(invalid.error,/已阻止提交/)
  assert.ok(!invalid.pending&&invalid.restored)
  assert.equal(await b.evaluate(()=>window.calls),0)
  assert.deepEqual(await submit('8'),{id:'9100000000000000055'})
  assert.equal(await b.evaluate(()=>window.calls),1)
  assert.deepEqual(errors,[])
  console.log('PASS • network warning and validation failure stop before queue, nested 19-digit receipt binds once')
 }finally{await c.close()}
}
