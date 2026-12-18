// Isolated extension and synthetic RunningHub pages. No live network or user data.
import {chromium} from 'playwright'
import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {crc32} from 'node:zlib'
import assert from 'node:assert/strict'
const ext=resolve(process.env.EXTENSION_PATH||'Chrome扩展')
const c=await chromium.launchPersistentContext('',{channel:'chromium',headless:true,args:['--disable-extensions-except='+ext,'--load-extension='+ext,'--disable-background-networking']})
try{
 const worker=c.serviceWorkers()[0]||await c.waitForEvent('serviceworker',{timeout:12000})
 const id=new URL(worker.url()).hostname
 const node=(class_type,inputs)=>({class_type,inputs})
 const output={
  1:node('CheckpointLoaderSimple',{ckpt_name:'stub'}),
  2:node('EmptyLatentImage',{width:16,height:16,batch_size:1}),
  3:node('KSampler',{steps:8,model:['1',0],positive:['10',0],negative:['11',0],latent_image:['2',0]}),
  4:node('VAEDecode',{samples:['3',0],vae:['1',2]}),
  5:node('SaveImage',{images:['4',0]}),
  10:node('CLIPTextEncode',{clip:['1',1],text:'private-positive'}),
  11:node('CLIPTextEncode',{clip:['1',1],text:'negative'})
 }
 const original=readFileSync(ext+'/icon16.png')
 function png(){
  const bytes=Buffer.from('tEXtprompt\0'+JSON.stringify(output))
  const chunk=Buffer.alloc(bytes.length+8)
  chunk.writeUInt32BE(bytes.length-4)
  bytes.copy(chunk,4)
  chunk.writeUInt32BE(crc32(bytes),bytes.length+4)
  return Buffer.concat([original.subarray(0,-12),chunk,original.subarray(-12)])
 }
 const errors=[]
 let requests=0
 await c.route('**/*',route=>{
  const url=new URL(route.request().url())
  if(url.protocol==='chrome-extension:')return route.continue()
  if(url.origin==='https://fixture.runninghub.cn'){
   if(['/workflow/image','/workflow/video'].includes(url.pathname))return route.fulfill({contentType:'text/html',body:'<title>QA</title>'})
   if(url.pathname==='/view'&&url.searchParams.get('filename')==='test.png'&&url.searchParams.get('type')==='output'){
    requests++
    return route.fulfill({contentType:'image/png',body:png()})
   }
  }
  errors.push(url.pathname)
  return route.abort()
 })
 const a=await c.newPage(),b=await c.newPage(),p=await c.newPage()
 for(const tab of [a,b,p])tab.on('pageerror',e=>errors.push(e.message))
 await a.goto('https://fixture.runninghub.cn/workflow/image')
 await b.goto('https://fixture.runninghub.cn/workflow/video')
 await a.evaluate(output=>{
  const api=new EventTarget()
  api.apiURL=v=>v
  window.calls=0
  window.app={api,graph:{_nodes:Object.entries(output).map(([id,n])=>({id:Number(id),type:n.class_type,widgets:Object.entries(n.inputs).filter(([,v])=>!Array.isArray(v)).map(([name,value])=>({name,value}))}))},
   graphToPrompt:async()=>({output}),
   queuePrompt:async()=>{
    const prompt_id='900000000000000000'+(++window.calls)
    const emit=(k,d)=>api.dispatchEvent(new CustomEvent(k,{detail:{prompt_id,...d}}))
    emit('executed',{node:'5',prompt_id:'other',output:{images:[{filename:'foreign.png',type:'output'}]}})
    if(!window.missing)emit('executed',{node:'5',output:{images:[{filename:'test.png',type:'output'}]}})
    emit('execution_success',{})
    return {prompt_id}
   }}
 },output)
 await b.evaluate(()=>{
  window.uploads=window.calls=0
  const api=new EventTarget()
  const image={name:'image',value:'example.png'}
  const media={name:'media_state',type:'hidden',value:'{"images":[]}'}
  const gen={id:6,type:'MiniMaxH3Easy',inputs:[{name:'media',link:1}],widgets:[{name:'seconds',value:5},{name:'resolution',value:'480P'}]}
  window.app={api,graph:{links:{1:{origin_id:5,origin_slot:0}},_nodes:[
   {id:4,type:'LoadImage',widgets:[image],onDragDrop:async e=>{
    window.uploads++
    const file=e.dataTransfer.files[0]
    const hash=new Uint8Array(await crypto.subtle.digest('SHA-256',await file.arrayBuffer()))
    image.value=Array.from(hash,b=>b.toString(16).padStart(2,'0')).join('')+'.png'
    return true
   }},
   {id:5,type:'MiniMaxH3EasyMediaLoader',widgets:[media]},gen,{id:8,type:'SaveVideo',widgets:[]}
  ]},graphToPrompt:async()=>({output:{
   5:{class_type:'MiniMaxH3EasyMediaLoader',inputs:{media_state:media.value}},
   6:{class_type:'MiniMaxH3Easy',inputs:{mode:'reference',h3_bundle:['7',0],media:['5',0],seconds:5,resolution:'480P'}},
   7:{class_type:'MiniMaxH3EasyLoader',inputs:{ref2va_model:'stub'}},
   8:{class_type:'SaveVideo',inputs:{video:['9',0]}},
   9:{class_type:'CreateVideo',inputs:{images:['6',0]}}
  }}),queuePrompt:async()=>{
   const prompt_id='910000000000000000'+(++window.calls)
   if(JSON.parse(media.value).images[0]?.filename!==image.value)throw Error('wrong media')
   api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id}}))
   return {prompt_id}
  }}
 })
 await p.goto('chrome-extension://'+id+'/panel.html')
 p.setDefaultTimeout(5000)
 const click=async selector=>{await p.click(selector);await p.waitForFunction(()=>!document.querySelector('main').inert)}
 const run=async yes=>{p.once('dialog',d=>yes?d.accept():d.dismiss());await click('#startChain')}
 const clear=async()=>{p.once('dialog',d=>d.accept());await click('#clearChain')}
 const counts=async()=>[await a.evaluate(()=>window.calls),...await b.evaluate(()=>[window.uploads,window.calls])]
 await p.waitForSelector('#tabs input')
 for(const box of await p.locator('#tabs input').all())await box.check()
 await click('#read')
 await run(false)
 assert.deepEqual(await counts(),[0,0,0])
 await run(true)
 assert.deepEqual(await counts(),[1,1,1],await p.innerText('#notice'))
 assert.match(await p.innerText('#chainInfo'),/两页执行完成.*9000000000000000001.*9100000000000000001/)
 assert.doesNotMatch(await p.evaluate(async()=>JSON.stringify(await chrome.storage.session.get(null))),/private-positive|base64|test\.png/)
 await click('#startChain')
 assert.deepEqual(await counts(),[1,1,1])
 console.log('PASS • isolated two-page image to video, original PNG proof, single upload, confirmed IDs and duplicate protection')
 await clear()
 await run(true)
 assert.deepEqual(await counts(),[2,1,2],await p.innerText('#notice'))
 await clear()
 output[10].inputs.text='different'
 await run(true)
 assert.deepEqual(await counts(),[3,1,2])
 assert.match(await p.innerText('#notice'),/执行图/)
 await clear()
 await a.evaluate(()=>window.missing=true)
 await run(true)
 assert.deepEqual(await counts(),[4,1,2])
 assert.match(await p.innerText('#notice'),/原件/)
 assert.equal(requests,3)
 assert.deepEqual(errors,[])
 console.log('PASS • skip identical upload, reject wrong prompt, missing artifact and unrelated completion')
}finally{await c.close()}
