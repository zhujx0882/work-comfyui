// An isolated local page, synthetic media, no extension or live user account.
import assert from 'node:assert/strict'
import {chromium} from 'playwright'
import {readFileSync} from 'node:fs'
const browser=await chromium.launch({channel:'chromium',headless:true})
try{
  const page=await browser.newPage()
  const errors=[],requests=[]
  page.on('pageerror',e=>errors.push(e.message))
  await page.route(/^https?:/,r=>{requests.push(r.request().url());return r.abort()})
  await page.goto(new URL('./人物连续性复核.html',import.meta.url).href)
  page.setDefaultTimeout(10000)
  const media=await page.evaluate(async()=>{
    const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d')
    canvas.width=160;canvas.height=90
    const stream=canvas.captureStream(24)
    const recorder=new MediaRecorder(stream,{mimeType:'video/mp4;codecs=avc1.42E01F'})
    const parts=[]
    recorder.ondataavailable=e=>parts.push(e.data)
    const done=new Promise(ok=>recorder.onstop=ok)
    recorder.start()
    const start=performance.now()
    while(performance.now()-start<1400){
      const time=performance.now()-start
      ctx.fillStyle=time<300?'#f00':time<700?'#0f0':time<1100?'#00f':'#000'
      ctx.fillRect(0,0,160,90)
      await new Promise(ok=>setTimeout(ok,30))
    }
    recorder.stop();await done
    stream.getTracks().forEach(t=>t.stop())
    return Array.from(new Uint8Array(await new Blob(parts).arrayBuffer()))
  })
  const clip=n=>({name:'shot-'+n+'.mp4',mimeType:'video/mp4',buffer:Buffer.from(media)})
  const load=async files=>{
    await page.setInputFiles('#clips',files)
    await page.click('#run')
    await page.waitForFunction(()=>!document.querySelector('#run').disabled)
  }
  await page.fill('#cut','1')
  await load([clip(10),clip(2)])
  assert.match(await page.innerText('#status'),/已读取 2 段/)
  assert.match(await page.locator('section h2').first().innerText(),/shot-2.mp4/)
  const pixels=await page.locator('.grid canvas').evaluateAll(list=>list.map(c=>{
    const rgb=Array.from(c.getContext('2d').getImageData(40,40,1,1).data).slice(0,3)
    return Math.max(...rgb)>200?rgb.indexOf(Math.max(...rgb)):-1
  }))
  assert.deepEqual(pixels,[0,1,2,0,1,2])
  await page.getByText('对照上段交接帧').click()
  assert.match(await page.innerText('#left'),/第 1 段 · 交接帧 0.99/)
  assert.match(await page.innerText('#right'),/第 2 段 · 首帧/)
  await page.click('#base canvas')
  assert.equal(await page.locator('.zoom').count(),1)
  await page.click('#close')
  console.log('PASS • natural order, first/middle/cut minus 10ms, padding excluded, adjacent review and independent zoom')
  await page.locator('select').last().selectOption({index:2})
  assert.match(await page.innerText('#summary'),/第 2 段/)
  await page.locator('select').first().selectOption({index:3})
  assert.match(await page.innerText('#summary'),/第 1 段/)
  await page.setViewportSize({width:375,height:730})
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  await page.setInputFiles('#ref',{name:'ref.png',mimeType:'image/png',buffer:readFileSync('Chrome扩展/icon48.png')})
  await load([clip(1),{...clip(2),buffer:Buffer.from('invalid')},clip(3)])
  assert.match(await page.innerText('#status'),/未能解码/)
  assert.equal(await page.getByText('对照上段交接帧').count(),0)
  await page.locator('.grid button').last().click()
  assert.equal(await page.innerText('#left'),'人物原图')
  await page.click('#close')
  await page.fill('#cut','10')
  await load([clip(1)])
  assert.match(await page.innerText('#rows'),/片长不足/)
  await page.click('#clear')
  assert.equal(await page.locator('canvas').count(),0)
  assert.deepEqual(requests,[])
  assert.deepEqual(errors,[])
  console.log('PASS • narrow screen, reference comparison, first flag, corrupt/short input, clear, no network')
}finally{await browser.close()}
