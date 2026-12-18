// Simulate a professional-mode attachment. No real reference files or API calls.
import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
const {c,p,a,b,id,errors}=await fixture({writer:'auto'})
const ext='chrome-extension://'+id+'/'
const idle=()=>p.waitForFunction(()=>!document.querySelector('main').inert&&!document.querySelector('#composer').inert)
const click=async s=>{await p.click(s);await idle()}
try{
 p.setDefaultTimeout(10000)
 let calls=0
 await p.route('https://api.deepseek.com/**',r=>{calls++;return r.abort()})
 await b.evaluate(()=>window.app.graph._nodes.find(n=>n.id===6).widgets.push({name:'aspect_ratio',value:'16:9'}))
 const panel=async()=>{
  await p.goto(ext+'panel.html')
  await p.waitForSelector('#tabs input')
  await idle()
 }
 await panel()
 const picture={name:'local-test.jpg',mimeType:'image/jpeg',buffer:Buffer.from(await p.evaluate(async()=>{
  const c=document.createElement('canvas')
  c.width=1357;c.height=1738
  c.getContext('2d').fillRect(0,0,c.width,c.height)
  return Array.from(new Uint8Array(await (await new Promise(r=>c.toBlob(r,'image/jpeg'))).arrayBuffer()))
 }))}
 const idea='生成小船穿过山谷，和小鸟相遇的视频，30秒，720P，电影级运镜，注意分镜设计合理'
 const attach=async files=>{
  await p.setInputFiles('#attachmentFiles',files)
  await p.waitForSelector('#attachmentList button')
  await idle()
 }
 await p.fill('#instruction',idea)
 await attach(picture)
 await p.click('#autoCanvas')
 await p.waitForSelector('#longSetup:not([hidden])')
 await idle()
 assert.equal(await p.inputValue('#longIdea'),idea)
 assert.equal(await p.inputValue('#brain'),'ai')
 assert.equal(await p.inputValue('#totalSeconds'),'30')
 assert.equal(await p.inputValue('#longQuality'),'720P')
 assert.equal(await p.evaluate(()=>sessionStorage.getItem('autoCanvas')),null)
 assert.deepEqual(await p.locator('#longReference').evaluate(async el=>{
  await el.decode()
  return [el.naturalWidth,el.naturalHeight,(await (await fetch(el.src)).blob()).type]
 }),[1357,1738,'image/png'])
 await click('#longBuild')
 assert.equal(await p.locator('#longShots details').count(),3)
 assert.equal(await p.locator('#longRoutes select').count(),1)
 assert.ok(await p.isEnabled('#longStart'),await p.innerText('#longRoutes'))
 await p.click('#longStart')
 await p.waitForSelector('#review[open]')
 assert.match(await p.innerText('#details'),/0 图、3 视频/)
 assert.match(await p.innerText('#details'),/小船穿过山谷/)
 assert.match(await p.innerText('#details'),/小鸟相遇/)
 await click('#review [value=cancel]')
 assert.equal(await a.evaluate(()=>window.calls),0)
 assert.deepEqual(await b.evaluate(()=>[window.uploads,window.calls]),[0,0])
 assert.equal(calls,0)
 console.log('PASS • professional JPEG to PNG, 30s story, automatic video-only selection, cancel without model, upload or submission')
 await panel()
 await p.fill('#instruction',idea)
 for(const [files,reason] of [[[picture,picture],/一张参考图/],[[{name:'script.txt',mimeType:'text/plain',buffer:Buffer.from('sample')}],/文档附件/]]){
  await attach(files)
  await click('#autoCanvas')
  assert.match(await p.innerText('#notice'),reason)
  assert.equal(await p.locator('#attachmentList button').count(),files.length)
  assert.equal(await p.inputValue('#instruction'),idea)
  await click('#clearAttachments')
 }
 await p.fill('#instruction','文'.repeat(5001))
 await click('#autoCanvas')
 assert.match(await p.innerText('#notice'),/5001 字/)
 assert.equal(await p.evaluate(()=>sessionStorage.getItem('autoCanvas')),null)
 console.log('PASS • separate errors for multiple images, documents and long text, preserving attachments')
 await p.evaluate(()=>sessionStorage.setItem('autoCanvas',JSON.stringify({idea:'30 秒视频',picture:'https://invalid.invalid/'})))
 await p.goto(ext+'studio.html#auto')
 await p.waitForFunction(()=>document.querySelector('#message').innerText.includes('参考图读取失败'))
 assert.equal(await p.inputValue('#idea'),'30 秒视频')
 assert.equal(await p.evaluate(()=>sessionStorage.getItem('autoCanvas')),null)
 assert.ok(await p.isHidden('#longSetup')&&await p.isHidden('#review'))
 assert.equal(calls,0)
 assert.deepEqual(errors,[])
 console.log('PASS • invalid transfer stops planning, clears temporary reference and keeps text')
}finally{await c.close()}
