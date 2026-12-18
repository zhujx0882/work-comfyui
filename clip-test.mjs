// Real MP4 decoding, upload and task cards, all network and generation simulated.
import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
import {mediaURL,pngURL} from './Chrome扩展/clip.js'
const cdn='https://rh-images-tos.xiaoyaoyou.com'
const original=cdn+'/fixture/output/1.png'
assert.equal(pngURL(original),original)
for(const bad of [original+'?preview=1',original.replace('.png','.jpg'),cdn+'.invalid/a/1.png',cdn+'/../a.png',cdn+'/a/%20.png',original+'#fragment'])assert.equal(pngURL(bad),null)
const path='/fixture/output/1.mp4'
const thumb='?x-tos-process=video/snapshot,t_0,f_jpg,w_512'
assert.equal(mediaURL(cdn+path+thumb),cdn+path)
for(const value of [cdn+'.invalid'+path+thumb,cdn+path,cdn+path+thumb+'&a=b',cdn+'/../video.mp4'+thumb,cdn+'/a/%2e.mp4'+thumb,'http://rh-images-tos.xiaoyaoyou.com'+path+thumb])assert.equal(mediaURL(value),null)
console.log('PASS • exact media origin, plain MP4 and snapshot-only query required')
const {c,p,a,b,id,errors,png,worker}=await fixture({writer:'auto'})
try{
 p.setDefaultTimeout(35000)
 const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
 await b.evaluate(async()=>{
   const f=document.createElement('iframe')
   f.src='/workflow/image'
   const ready=new Promise(ok=>f.onload=ok)
   document.body.append(f);await ready
   window.editor=f.contentWindow
   window.editor.app=window.app;delete window.app
   window.editor.app.graph._nodes.find(n=>n.id===6).widgets.push({name:'aspect_ratio',value:'16:9'})
 })
 await p.goto('chrome-extension://'+id+'/studio.html')
 await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
 await p.selectOption('#brain','local')
 await p.setInputFiles('#file',{name:'ref.png',mimeType:'image/png',buffer:png()});await idle()
 await p.fill('#idea','参考图生成 60 秒 16:9 720P 视频，清晨镜头缓慢推进')
 await p.click('#go');await idle();await p.click('#longBuild');await idle()
 assert.ok(await p.isEnabled('#longStart'),await p.innerText('#longGuide'))
 await p.uncheck('#longAuto')
 const bytes=Buffer.from(await p.evaluate(async()=>{
   const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d')
   canvas.width=320;canvas.height=180
   const stream=canvas.captureStream(15)
   const r=new MediaRecorder(stream,{mimeType:'video/mp4;codecs=avc1.42E01F'})
   const parts=[]
   r.ondataavailable=e=>parts.push(e.data)
   const done=new Promise(ok=>r.onstop=ok)
   r.start()
   const start=performance.now()
   while(performance.now()-start<10050){
     ctx.fillStyle='rgb(40,'+Math.round(30+200*((performance.now()-start)/10000))+',130)'
     ctx.fillRect(0,0,320,180)
     await new Promise(ok=>setTimeout(ok,50))
   }
   r.stop();await done;stream.getTracks().forEach(t=>t.stop())
   return Array.from(new Uint8Array(await new Blob(parts).arrayBuffer()))
 }))
 const reads=[],views=[]
 await c.route(cdn+'/**',async route=>{
   const url=new URL(route.request().url())
   if(url.search)return route.fulfill({contentType:'image/png',body:png()})
   if(process.env.CLIP_DEBUG)console.log(url.pathname)
   reads.push(url.pathname)
   if(url.pathname.endsWith('/7.mp4'))return route.abort('failed')
   if(url.pathname.endsWith('/2.mp4')&&reads.length===2)return route.fulfill({status:503})
   if(url.pathname.endsWith('/4.mp4'))return route.fulfill({contentType:'text/html',body:'bad content'})
   return route.fulfill({contentType:'video/mp4',body:bytes})
 })
 await b.route('**/view?*',r=>{
   const name=new URL(r.request().url()).searchParams.get('filename')
   if(process.env.CLIP_DEBUG)console.log('view',name)
   views.push(name)
   if(name==='4.mp4'||name==='3.mp4')return r.fulfill({contentType:'video/mp4',body:bytes})
   return r.fulfill({status:503})
 })
 await b.evaluate(({cdn,thumb})=>{
   const api=window.editor.app.api
   api.apiURL=x=>x
   document.body.insertAdjacentHTML('beforeend','<div class="workflow-title"><div class="title"><div class="show"><p>Video</p></div></div></div><div>任务列表</div><div class="history-list"></div>')
   const loader=window.editor.app.graph._nodes.find(n=>n.type==='LoadImage')
   const original=loader.onDragDrop
   window.handoffs=[]
   loader.onDragDrop=async e=>{
     window.handoffs.push(e.dataTransfer.files[0].name)
     if(window.handoffs.length===1)throw new TypeError('Failed to fetch')
     if(window.handoffs.length===3){
       const error=document.createElement('li')
       error.textContent='Upload failed: Failed to fetch'
       window.editor.document.body.append(error)
       return true
     }
     return original(e)
   }
   window.editor.app.queuePrompt=async()=>{
     const i=++window.calls,prompt_id='920000000000000000'+i
     const stamp=new Date(Date.now()+8*3600000).toISOString().slice(0,19).replace('T',' ')
     const card=(id,n)=>'<div class="history-item"><p class="history-name__title">Video</p><p class="history-create-time">'+stamp+'</p><div class="history-id">taskid: '+id+'</div>运行时长: 02:38 下载<div class="rh-video-cover"><img width="20" height="15" src="'+cdn+'/fixture/output/'+n+'.mp4'+thumb+'"></div></div>'
     document.querySelector('.history-list').innerHTML=card('9300000000000000099',99)+(i===6?'生成中':card(prompt_id,i))+(i===3?card(prompt_id,88):'')
     window.editor.app.graph._nodes.find(n=>n.id===6).pos=[10+i,10+i]
     api.dispatchEvent(new CustomEvent('executed',{detail:{node:'8',prompt_id,output:{videos:[{filename:i+'.mp4',type:'output'}]}}}))
     api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id}}))
     // An accepted queue request with no ID requires both the unique
     // new task card and the execution event on this same ticket.
     return i===5?true:{prompt_id}
   }
 },{cdn,thumb})
 if(process.env.CLIP_DEBUG){
   p.on('console',m=>console.log(m.text().slice(0,138)))
   await p.evaluate(()=>new MutationObserver(()=>console.log(document.querySelector('#message').innerText)).observe(document.querySelector('#message'),{subtree:true,childList:true}))
   console.log({size:bytes.length,type:bytes.slice(4,8).toString(),errors})
 }
 // The active page still shows the timer for clip #6, while another
 // editor of the same workflow already displays the correct history card.
 const peer=await c.newPage()
 await peer.goto(b.url())
 await peer.evaluate(({cdn,thumb})=>{
   document.body.innerHTML='<div class="history-item"><div class="history-id">taskid: 9200000000000000006</div>运行时长: 02:38 下载<div class="rh-video-cover"><img width="20" height="15" src="'+cdn+'/fixture/output/6.mp4'+thumb+'"></div></div>'
 },{cdn,thumb})
 await p.bringToFront()
 await p.click('#longStart');await p.click('#approve')
 await idle()
 await peer.close()
 assert.match(await p.innerText('#longInfo'),/完成 6 \/ 6/,await p.innerText('#message')+' '+JSON.stringify({reads,views,errors}))
 assert.deepEqual(reads.map(x=>x.split('/').at(-1)),['1.mp4','2.mp4','2.mp4','4.mp4','5.mp4','6.mp4'])
 assert.deepEqual(views,['2.mp4','3.mp4','4.mp4'])
 assert.equal(await b.evaluate(()=>window.calls),6)
 const names=await b.evaluate(()=>window.handoffs)
 assert.equal(names[0],names[1])
 assert.equal(names[2],names[3])
 assert.ok(names[3]&&names[0]!==names[3])
 console.log('PASS • stale original timer uses exact same-workflow sibling card and matching original event')
 console.log('PASS • thrown upload failure and fresh UI network notice retry only the same PNG before queueing')
 assert.equal(await a.evaluate(()=>window.calls),0)
 assert.deepEqual(errors,[])
 assert.equal((await worker.evaluate(async()=>(await chrome.storage.local.get('studioLog')).studioLog)).length,6)
 assert.equal(await p.evaluate(async()=> (await (await import('./library.js')).allItems()).find(e=>e.type==='long').shots.filter(s=>s.file&&s.state==='done').length),6)
 console.log('PASS • six confirmed shots, one batch, same-ID retry, duplicate and HTML fallback, six stored clips without resubmission')
 // Lose the last shot's read after a user-initiated redo. Stop during
 // backoff, then recover a ready copy from the same task with no extra queue.
 const last=p.locator('#longShots details').last()
 await last.locator('summary').click()
 await last.getByText('重做本段').click()
 await p.click('#approve');await idle()
 await p.click('#longStart');await p.click('#approve')
 await p.waitForFunction(()=>document.querySelector('#message').innerText.includes('次取回重试'))
 await p.click('#longStop');await idle()
 assert.match(await p.innerText('#longInfo'),/完成 5 \/ 6/)
 assert.equal(await b.evaluate(()=>window.calls),7)
 assert.deepEqual(await worker.evaluate(()=>chrome.storage.local.get('studioPending')),{})
 await c.route(cdn+'/fixture/output/7.mp4',r=>r.fulfill({contentType:'video/mp4',body:bytes}))
 await last.getByText('从原页取回短片').click()
 await p.waitForSelector('#review[open]')
 assert.equal(await p.locator('#details img').count(),5)
 await p.click('#approve');await idle()
 assert.match(await p.innerText('#longInfo'),/完成 6 \/ 6/)
 assert.equal(await b.evaluate(()=>window.calls),7)
 assert.deepEqual(errors,[])
 console.log('PASS • stop interrupts read backoff, same archived task restored from MP4 card without a queue request')
}finally{await c.close()}
