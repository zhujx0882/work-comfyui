// Isolated Chromium with mocked host pages. No personal images or online tasks.
import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
const {b,c,p,id,errors,png}=await fixture({writer:'auto'})
const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
const read=()=>b.evaluate(()=>{
 const gen=window.app.graph._nodes.find(n=>n.id===6)
 const doc=gen.properties.minimax_h3_prompt_reference_doc
 return [gen.widgets[0].value,doc.text,doc.parts[0].text,window.uploads,window.calls]
})
try{
 p.setDefaultTimeout(6000)
 await b.evaluate(()=>{
  const gen=window.app.graph._nodes.find(n=>n.id===6)
  const w=gen.widgets[0]
  w.type='hidden'
  w.value='original'
  gen.widgets.push({name:'aspect_ratio',value:'9:16',type:'combo',options:{values:['9:16','16:9']}})
  gen.properties={minimax_h3_prompt_reference_doc:{version:1,text:w.value,parts:[{type:'text',text:w.value}]}}
  const build=window.app.graphToPrompt
  window.app.graphToPrompt=async()=>{
   const result=await build()
   const inputs=result.output[6].inputs
   inputs.prompt=window.stale?'original':gen.properties.minimax_h3_prompt_reference_doc.text
   return result
  }
 })
 await p.goto('chrome-extension://'+id+'/studio.html')
 await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
 await p.selectOption('#brain','local')
 await p.locator('#file').setInputFiles({name:'local.png',mimeType:'image/png',buffer:png()})
 await idle()
 await p.fill('#idea','16:9 720P 10秒，镜头平移')
 await p.click('#go');await idle()
 const preview=async()=>{
  assert.equal(await p.isEnabled('#start'),true,await p.innerText('#steps'))
  await p.click('#start')
 await p.waitForSelector('#review[open]')
  assert.match(await p.innerText('#details'),/镜头平移/)
  assert.match(await p.innerText('#details'),/16:9/)
 }
 await preview()
 await p.click('#review [value=cancel]');await idle()
 assert.deepEqual(await read(),['original','original','original',0,0])
 console.log('PASS • hidden H3 plain prompt, reference image, 16:9 720P 10s, cancel with zero writes')
 await b.evaluate(()=>window.stale=true)
 await preview();await p.click('#approve');await idle()
 assert.match(await p.innerText('#message'),/不一致/)
 assert.deepEqual(await read(),['original','original','original',0,0])
 // Replacing the native widget value can update the textarea immediately,
 // while the structured editor still rebuilds its document from a private draft.
 await b.evaluate(()=>{
  window.stale=false
  const gen=window.app.graph._nodes.find(n=>n.id===6)
  const w=gen.widgets[0],input=document.createElement('textarea')
  input.value=w.value;w.inputEl=input
  let draft=w.value
  window.notified=0
  const sync=()=>{gen.properties.minimax_h3_prompt_reference_doc={version:1,text:draft,parts:[{type:'text',text:draft}]}}
  input.addEventListener('input',()=>{window.notified++;if(!window.blocked)draft=input.value;sync()})
  Object.defineProperty(w,'value',{get:()=>input.value,set:v=>{input.value=v;sync()},configurable:true})
  const build=window.app.graphToPrompt
  window.app.graphToPrompt=async()=>{
   sync()
   const result=await build()
   result.output[6].inputs.prompt=w.value
   return result
  }
 })
 await p.click('#scan');await idle()
 await b.evaluate(()=>window.blocked=true)
 await preview();await p.click('#approve');await idle()
 assert.match(await p.innerText('#message'),/H3 结构化提示词.*已恢复原参数/)
 assert.deepEqual(await read(),['original','original','original',0,0])
 console.log('PASS • stale structured editor blocks upload and queue even if submission mirrors widget')
 await b.evaluate(()=>{window.blocked=false;window.notified=0})
 await p.click('#scan');await idle()
 await preview();await p.click('#approve');await idle()
 assert.deepEqual(await read(),['镜头平移，细节清晰','镜头平移，细节清晰','镜头平移，细节清晰',1,1],await p.innerText('#message'))
 assert.equal(await b.evaluate(()=>window.notified),1)
 console.log('PASS • widget setter updates textarea silently, input event synchronizes replacement document')
 console.log('PASS • stale execution rolls back, consistent plain mirrors submit once in fixture')
 for(const [key,reason] of [['rich','结构化'],['readonly','只读'],['linked','上游'],['duplicate','同名']]){
  await b.evaluate(key=>{
   const gen=window.app.graph._nodes.find(n=>n.id===6)
   const doc=gen.properties.minimax_h3_prompt_reference_doc
   doc.parts.length=1
   gen.widgets[0].options={readOnly:key==='readonly'}
   gen.inputs=gen.inputs.filter(i=>i.name!=='prompt')
   if(key==='rich')doc.parts.push({type:'ref'})
   if(key==='linked')gen.inputs.push({name:'prompt',link:1})
   if(key==='duplicate')gen.widgets.push({...gen.widgets[0]})
  },key)
  await p.click('#scan');await idle()
  assert.ok(await p.isDisabled('#start'))
  assert.ok((await p.innerText('#steps')).includes(reason),await p.innerText('#steps'))
 }
 assert.deepEqual(errors,[])
 console.log('PASS • rich text, readonly, wired and ambiguous H3 prompt remain protected')
}finally{await c.close()}
