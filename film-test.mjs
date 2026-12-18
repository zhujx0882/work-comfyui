// The optional test clip stays on this machine. All browser traffic is mocked.
import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
import {resolve} from 'node:path'
const {c,p,id,errors}=await fixture()
try{
 p.setDefaultTimeout(15000)
 await p.goto('chrome-extension://'+id+'/studio.html')
 await p.waitForSelector('#shortcuts button')
 await p.selectOption('#brain','local')
 await p.fill('#idea','把产品广告拆成 15 秒分镜')
 await p.click('#go')
 await p.waitForSelector('#shots article')
 assert.equal(await p.locator('#shots article').count(),3)
 p.once('dialog',d=>d.accept('组合测试'))
 await p.click('#saveBoard')
 await p.waitForFunction(()=>document.querySelector('#message').textContent.includes('已保存'))
 await p.click('#board .back')
 await p.click('[data-kind=projects]')
 await p.click('#saved button')
 assert.equal(await p.locator('#shots article').count(),3)
 console.log('PASS • storyboard draft, save, reopen from IndexedDB')
 const file=process.env.TEST_CLIP?resolve(process.env.TEST_CLIP):{name:'sample.webm',mimeType:'video/webm',buffer:Buffer.from(await p.evaluate(async()=>{
  const c=document.createElement('canvas'),ctx=c.getContext('2d')
  const s=c.captureStream(24)
  const r=new MediaRecorder(s,{mimeType:'video/webm;codecs=vp8'})
  const chunks=[]
  r.ondataavailable=e=>chunks.push(e.data)
  const done=new Promise(res=>r.onstop=res)
  r.start()
  for(let i=0;i<22;i++){
   ctx.fillStyle='rgb(10,'+(10+10*i)+',90)'
   ctx.fillRect(0,0,300,150)
   await new Promise(res=>setTimeout(res,50))
  }
  r.stop();await done;s.getTracks().forEach(t=>t.stop())
  return Array.from(new Uint8Array(await new Blob(chunks).arrayBuffer()))
 }))}
 const idle=async()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
 await p.click('#board .back')
 await p.setInputFiles('#file',file);await idle()
 await p.click('#go');await idle()
 assert.equal(await p.locator('#frames img').count(),6,await p.innerText('#message'))
 await p.setInputFiles('#clips',[file,file]);await idle()
 assert.equal(await p.locator('#timeline article').count(),2)
 for(const article of await p.locator('#timeline article').all()){
  await article.locator('input').nth(1).fill('0.55')
  await article.locator('input').nth(2).fill('第一幕')
 }
 const wav=Buffer.alloc(44+32000)
 wav.write('RIFF');wav.writeUInt32LE(wav.length-8,4);wav.write('WAVEfmt ',8);wav.writeUInt32LE(16,16)
 wav.writeUInt16LE(1,20);wav.writeUInt16LE(1,22);wav.writeUInt32LE(16000,24);wav.writeUInt32LE(32000,28)
 wav.writeUInt16LE(2,32);wav.writeUInt16LE(16,34);wav.write('data',36);wav.writeUInt32LE(32000,40)
 for(let i=0;i<16000;i++)wav.writeInt16LE(Math.floor(6000*Math.sin(i*.2)),44+2*i)
 await p.setInputFiles('#voice',{name:'test.wav',mimeType:'audio/wav',buffer:wav})
 await p.click('#render');await idle()
 assert.equal(await p.isVisible('#movie video'),true,await p.innerText('#message'))
 const report=await p.evaluate(async()=>{
  const {sample}=await import('./film.js')
  const f=await (await fetch(document.querySelector('#movie video').src)).blob()
  const result=await sample(f,4)
  return [f.type,result.summary,result.duration]
 })
 assert.match(report[1],/720×1280/)
 assert.ok(report[2]>.8&&report[2]<1.7)
 if(process.env.STUDIO_OUT){
  const download=p.waitForEvent('download')
  await p.click('#movie button')
  const result=await download
  await result.saveAs(resolve(process.env.STUDIO_OUT,'test-cut.'+result.suggestedFilename().split('.').pop()))
 }
 assert.deepEqual(errors,[])
 console.log('PASS • local frame sampling, clip trim, caption, voice mix and decoded export',report.join(' '))
}finally{await c.close()}
