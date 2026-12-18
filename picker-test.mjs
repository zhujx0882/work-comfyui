import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
import {displayName,pageInfo} from './Chrome扩展/picker.js'

assert.equal(displayName('创作/智驾验证-写作助手.json'),'创作/写作助手.json')
assert.equal(displayName('我的智驾验证-样片'),'我的智驾验证-样片')
assert.equal(displayName('智驾验证-'),'智驾验证-')
assert.equal(pageInfo({id:1,url:'https://fixture.runninghub.cn/workflow/56789',title:'RunningHub'}).name,'工作流 56789')
const {a,b,c,p,id,errors}=await fixture()
const image='图像全能工作流',video='AI视频生成工作流'
const long='组合-图转视频同步版 · 海边日落与远处的独木舟 CinematicSunsetOverThePacificOcean-竖屏终版'
const out=process.env.PICKER_OUT
const shot=async name=>{if(out)await p.screenshot({path:out+'/'+name+'.png'})}
const check=async()=>{
 for(const width of [300,320,360,460,350]){
  await p.setViewportSize({width,height:780})
  const clipped=await p.evaluate(()=>[document.body,...document.querySelectorAll('.pickerName,.pickerDetail,.canvasRow,.pickerChoice,#tabs,#canvasSummary')]
   .filter(el=>el.clientWidth&&el.scrollWidth>el.clientWidth+1).map(el=>el.className||el.id||el.tagName))
  assert.deepEqual(clipped,[],width+'px')
 }
}
try{
 p.setDefaultTimeout(5000)
 const imagePath='/workflow/1000000000000150876'
 await a.evaluate(([path,name])=>{history.replaceState({},'',path);document.title=name},[imagePath,image])
 await b.evaluate(name=>{history.replaceState({},'','/workflow/1000000000000682135');document.title=name},video)
 const graph=await a.evaluate(()=>window.app.graph)
 const extra=async(path,title)=>{
  const t=await c.newPage()
  await t.goto(new URL('/workflow/image',a.url()).href)
  await t.evaluate(({path,title,graph})=>{
   history.replaceState({},'',path)
   document.title=title
   window.app={graph,api:new EventTarget(),queuePrompt:async()=>{throw Error('unexpected')},graphToPrompt:async()=>({output:{}})}
  },{path,title,graph})
  return t
 }
 const d=await extra('/workflow/1234567890123456789',long)
 await extra(imagePath,'智驾验证-'+image)
 await extra('/workspace','我的工作台')
 await a.bringToFront()
 const ext='chrome-extension://'+id+'/'
 await p.goto(ext+'panel.html')
 await p.waitForSelector('#tabs input')
 const rows=p.locator('#tabs .canvasRow:visible')
 const picked=p.locator('#tabs input:checked')
 const search=q=>p.fill('#canvasSearch',q)
 assert.equal(await rows.count(),4)
 assert.equal(await rows.getByText(image,{exact:true}).count(),2)
 assert.equal(await rows.getByText('重复页').count(),2)
 assert.equal(await rows.locator('.canvasTag.active:visible').count(),1)
 assert.equal(await picked.count(),1)
 await check()
 await shot('canvas-picker')
 await search('1234567890123456789')
 assert.equal(await rows.count(),1)
 assert.equal(await rows.locator('.pickerName').innerText(),long)
 await rows.locator('label').click()
 assert.equal(await picked.count(),2)
 await search('ＡＩ 视频')
 assert.equal(await rows.count(),1)
 assert.match(await p.innerText('#canvasHint'),/2 个/)
 await p.click('[data-filter=picked]')
 assert.equal(await rows.count(),2)
 assert.equal(await p.inputValue('#canvasSearch'),'')
 await p.click('#canvasFold')
 assert.ok((await p.innerText('#canvasSummary')).includes(long))
 await check()
 await p.click('#canvasFold')
 await p.click('[data-filter=all]')
 assert.equal(await rows.count(),5)
 await d.evaluate(()=>document.title='写作助手')
 await rows.getByText('写作助手').waitFor()
 assert.equal(await picked.count(),2)
 await d.evaluate(name=>document.title=name,long)
 await rows.getByText(long).waitFor()
 console.log('PASS • full names, stale titles, duplicate tabs, selection, filters and wrapping')

 await p.goto(ext+'studio.html')
 await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
 await p.click('[data-kind=image]')
 const pick=p.locator('#steps .fullPicker').first()
 await pick.locator('summary').click()
 const filter=pick.locator('.pickerSearch')
 await pick.locator('.pickerChoice').first().waitFor()
 assert.equal(await pick.locator('.pickerChoice').getByText(image,{exact:true}).count(),2)
 assert.doesNotMatch(await pick.innerText(),/智驾验证/)
 await check()
 await shot('studio-choice')
 await filter.fill('竖屏 456789')
 assert.equal(await pick.locator('.pickerChoice').count(),1)
 await filter.press('ArrowDown')
 await p.keyboard.press('Enter')
 await pick.locator('summary').getByText(long).waitFor()
 assert.equal(await filter.isVisible(),false)
 await check()
 await pick.locator('summary').click()
 await filter.fill('没有这一条')
 await pick.locator('.pickerNone').waitFor()
 await filter.press('Escape')
 assert.ok((await pick.locator('summary').innerText()).includes(long))
 assert.deepEqual(errors,[])
 assert.deepEqual(await Promise.all([a,b].map(t=>t.evaluate(()=>window.calls))),[0,0])
 console.log('PASS • searchable studio dropdown, keyboard selection, no generation')
}finally{await c.close()}
