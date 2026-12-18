// The visible editor, not the hidden widget, owns the serialized H3 draft.
import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
const {c,p,b,id,errors,png}=await fixture({writer:'auto'})
const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
const click=async s=>{await p.click(s);await idle()}
const message=()=>p.innerText('#message')
const state=()=>b.evaluate(()=>{
 const n=window.app.graph._nodes.find(n=>n.id===6)
 return [window.editor.textContent,n.widgets[0].value,n.properties.minimax_h3_prompt_reference_doc.text,window.uploads,window.calls]
})
const initial=['original','original','original',0,0]
try{
 p.setDefaultTimeout(8000)
 await b.evaluate(()=>{
  const app=window.app,n=app.graph._nodes.find(n=>n.id===6),w=n.widgets[0]
  n.widgets.push({name:'aspect_ratio',value:'16:9'})
  w.type='hidden'
  const wrap=document.createElement('div'),box=document.createElement('div')
  wrap.className='h3-prompt-editor-wrap h3-native-legacy-nodes'
  box.className='comfy-multiline-input h3-prompt-editor'
  box.contentEditable='true';box.setAttribute('role','textbox');box.setAttribute('aria-label','prompt')
  box.textContent=w.value='original'
  wrap.append(box);document.body.append(wrap)
  window.editor=box;window.seen=[]
  let draft='original'
  const sync=()=>{n.properties={minimax_h3_prompt_reference_doc:{version:1,text:draft,parts:[{type:'text',text:draft}]}}}
  sync()
  box.addEventListener('beforeinput',e=>{if(window.reject)e.preventDefault()})
  box.addEventListener('input',e=>{
   window.seen.push(box.textContent)
   if(!window.stale&&e.inputType==='insertReplacementText')draft=box.textContent
   sync()
  })
  w.serializeValue=()=>draft
  const build=app.graphToPrompt
  app.graphToPrompt=async()=>{
   sync()
   const result=await build()
   result.output[6].inputs.prompt=draft
   return result
  }
 })
 const open=async seconds=>{
  await p.goto('chrome-extension://'+id+'/studio.html')
  await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
  await p.selectOption('#brain','local')
  await p.setInputFiles('#file',{name:'reference.png',mimeType:'image/png',buffer:png()});await idle()
  await p.fill('#idea',seconds+' 秒视频，镜头平移')
  await click('#go')
 }
 await open(30)
 await click('#longBuild')
 assert.ok(await p.isEnabled('#longStart'),await message())
 const probe=async accept=>{
  await p.click('#longProbe')
  await p.waitForSelector('#review[open]')
  assert.match(await p.innerText('#dialogTitle'),/试写第 1 段/)
  await click(accept?'#approve':'#review [value=cancel]')
 }
 await probe(false)
 assert.deepEqual(await b.evaluate(()=>window.seen),[])
 await probe(true)
 assert.match(await message(),/试写通过/)
 assert.deepEqual(await state(),initial)
 const seen=await b.evaluate(()=>window.seen)
 assert.equal(seen.length,2)
 assert.match(seen[0],/镜头平移/)
 assert.equal(seen[1],'original')
 console.log('PASS • visible H3 editor, cancellation and verified write-restore without uploads or queue')
 await b.evaluate(()=>window.stale=true)
 await probe(true)
 assert.match(await message(),/不一致.*已恢复原参数/)
 assert.deepEqual(await state(),initial)
 await b.evaluate(()=>{window.stale=false;window.reject=true})
 await probe(true)
 assert.match(await message(),/拒绝修改/)
 assert.deepEqual(await state(),initial)
 console.log('PASS • refusal and stale serialized text stop before submission')
 for(const [key,reason] of [['multiple','多个 H3'],['readonly','只读'],['busy','正在更新'],['rich','素材引用'],['moved','原始提示词不同']]){
  await b.evaluate(key=>{
   const box=window.editor
   window.reject=false
   document.getElementById('other')?.remove()
   box.setAttribute('aria-readonly',String(key==='readonly'))
   box.setAttribute('aria-busy',String(key==='busy'))
   box.textContent=key==='moved'?'user edit':'original'
   if(key==='multiple'){
    const another=box.parentElement.cloneNode(true)
    another.id='other';document.body.append(another)
   }
   if(key==='rich')box.append(document.createElement('span'))
  },key)
  await click('#longScan')
  assert.ok(await p.isDisabled('#longStart'),key)
  assert.ok((await p.innerText('#longRoutes')).includes(reason),await p.innerText('#longRoutes'))
 }
 assert.deepEqual(await state(),['user edit',...initial.slice(1)])
 console.log('PASS • ambiguous, read-only, busy, reference and changed drafts blocked')
 await b.evaluate(()=>window.editor.textContent='original')
 await open(5)
 await p.click('#start');await click('#approve')
 assert.deepEqual(await state(),['镜头平移，细节清晰','镜头平移，细节清晰','镜头平移，细节清晰',1,1],await message())
 assert.deepEqual(errors,[])
 console.log('PASS • live editor, serialized text and execution agree before one simulated upload and queue')
}finally{await c.close()}
