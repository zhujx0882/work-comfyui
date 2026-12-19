// Isolated extension and synthetic RunningHub pages. No live network or user data.
import {chromium} from 'playwright'
import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {crc32} from 'node:zlib'
const ext=resolve(process.env.EXTENSION_PATH||'Chrome扩展')
export async function fixture({syncImage=false,writer=false,hosted=false,hostedImage=false,boardGraph=null,withStandard=false,originalRoute}={}){
 const c=await chromium.launchPersistentContext('',{channel:'chromium',headless:true,args:['--disable-extensions-except='+ext,'--load-extension='+ext,'--disable-background-networking']})
try{
 const worker=c.serviceWorkers()[0]||await c.waitForEvent('serviceworker',{timeout:12000})
 const id=new URL(worker.url()).hostname
 const node=(class_type,inputs)=>({class_type,inputs})
 const simple={
  1:node('CheckpointLoaderSimple',{ckpt_name:'stub'}),
  2:node('EmptyLatentImage',{width:16,height:16,batch_size:1}),
  3:node('KSampler',{steps:8,seed:1,model:['1',0],positive:['10',0],negative:['11',0],latent_image:['2',0]}),
  4:node('VAEDecode',{samples:['3',0],vae:['1',2]}),
  5:node('SaveImage',{images:['4',0]}),
  10:node('CLIPTextEncode',{clip:['1',1],text:'private-positive'}),
  11:node('CLIPTextEncode',{clip:['1',1],text:'negative'})
 }
 const output=boardGraph||simple
 const original=readFileSync(ext+'/icon16.png')
 function png(source=original,graph=output){
  const bytes=Buffer.from('tEXtprompt\0'+JSON.stringify(graph))
  const chunk=Buffer.alloc(bytes.length+8)
  chunk.writeUInt32BE(bytes.length-4)
  bytes.copy(chunk,4)
  chunk.writeUInt32BE(crc32(bytes),bytes.length+4)
  return Buffer.concat([source.subarray(0,-12),chunk,source.subarray(-12)])
 }
 const errors=[]
 let requests=0
 await c.route('**/*',async route=>{
  const url=new URL(route.request().url())
  if(url.protocol==='chrome-extension:')return route.continue()
  if((hosted||hostedImage)&&url.href==='https://www.runninghub.cn/workflow/1110000000000000001')return route.fulfill({contentType:'text/html',body:'<title>QA</title>'})
  if(url.origin==='https://fixture.runninghub.cn'){
   if(['/workflow/image','/workflow/video','/workflow/writer'].includes(url.pathname))return route.fulfill({contentType:'text/html',body:'<title>QA</title>'})
   if(url.pathname==='/view'&&url.searchParams.get('filename')==='test.png'&&url.searchParams.get('type')==='output'){
    const page=route.request().frame().page()
    const graph=page===standard?simple:output
    if(syncImage)Object.assign(graph,await page.evaluate(async()=>(await window.app.graphToPrompt()).output))
    requests++
    // Follow the requested latent size in aspect-ratio tests. Use a real
    // resized PNG rather than weakening width or execution-graph checks.
    const {width,height}=graph[boardGraph&&page!==standard?990:2].inputs
    const source=syncImage&&(width!==16||height!==16)?Buffer.from(await a.evaluate(([width,height])=>{
      const image=document.createElement('canvas')
      image.width=width;image.height=height
      const ctx=image.getContext('2d')
      ctx.fillStyle='#347858';ctx.fillRect(0,0,width,height)
      return image.toDataURL().split(',')[1]
    },[width,height]),'base64'):original
    const body=png(source,graph)
    if(originalRoute)return originalRoute(route,page,body)
    return route.fulfill({contentType:'image/png',body})
   }
  }
  errors.push(url.pathname)
  return route.abort()
 })
 const a=await c.newPage(),b=await c.newPage(),p=await c.newPage()
 for(const tab of [a,b,p])tab.on('pageerror',e=>errors.push(e.message))
 await a.goto(hostedImage?'https://www.runninghub.cn/workflow/1110000000000000001':'https://fixture.runninghub.cn/workflow/image')
 await b.goto(hosted?'https://www.runninghub.cn/workflow/1110000000000000001':'https://fixture.runninghub.cn/workflow/video')
 const standard=withStandard?await c.newPage():null
 if(standard){
  await standard.goto(a.url())
  await standard.evaluate(()=>{history.replaceState({},'','/workflow/standard');document.title='图像全能工作流'})
 }
 const setupImage=output=>{
  const api=new EventTarget()
  api.apiURL=v=>v
  window.calls=0
  window.app={api,graph:{_nodes:Object.entries(output).map(([id,n])=>({id:Number(id),type:n.class_type,widgets:Object.entries(n.inputs).filter(([,v])=>!Array.isArray(v)).map(([name,value])=>({name,value}))}))},
   graphToPrompt:async()=>{
    for(const n of window.app.graph._nodes)for(const w of n.widgets)output[n.id].inputs[w.name]=w.value
    return {output}
   },
   queuePrompt:async()=>{
    const prompt_id=(location.pathname==='/workflow/standard'?'930000000000000000':'900000000000000000')+(++window.calls)
    const emit=(k,d)=>api.dispatchEvent(new CustomEvent(k,{detail:{prompt_id,...d}}))
    const save=output[988]?'988':'5'
    emit('executed',{node:save,prompt_id:'other',output:{images:[{filename:'foreign.png',type:'output'}]}})
    if(!window.missing)emit('executed',{node:save,output:{images:[{filename:'test.png',type:'output'}]}})
    emit('execution_success',{})
    return {prompt_id}
   }}
  const g=window.app.graph
  let link=0
  g.links={}
  for(const n of g._nodes){
    if(n.type==='LoadImage'){
      window.uploads=0
      n.onDragDrop=async e=>{
        window.uploads++
        n.widgets.find(w=>w.name==='image').value=e.dataTransfer.files[0].name
        return true
      }
    }
    n.inputs=[]
    for(const [name,val] of Object.entries(output[n.id].inputs))if(Array.isArray(val)){
      g.links[++link]={origin_id:Number(val[0]),origin_slot:val[1]}
      n.inputs.push({name,link})
    }
  }
 }
 await a.evaluate(setupImage,output)
 if(standard)await standard.evaluate(setupImage,simple)
 await b.evaluate(()=>{
  window.uploads=window.calls=0
  const api=new EventTarget()
  const image={name:'image',value:'example.png'}
  const media={name:'media_state',type:'hidden',value:'{"images":[]}'}
  const gen={id:6,type:'MiniMaxH3Easy',inputs:[{name:'media',link:1}],widgets:[{name:'prompt',value:'镜头缓慢推进，主体保持一致，动作自然连贯。'},{name:'seconds',value:5},{name:'resolution',value:'480P'}]}
  window.app={api,graph:{links:{1:{origin_id:5,origin_slot:0},2:{origin_id:9,origin_slot:0},3:{origin_id:6,origin_slot:0}},_nodes:[
   {id:4,type:'LoadImage',widgets:[image],onDragDrop:async e=>{
    window.uploads++
    const file=e.dataTransfer.files[0]
    const hash=new Uint8Array(await crypto.subtle.digest('SHA-256',await file.arrayBuffer()))
    image.value=Array.from(hash,b=>b.toString(16).padStart(2,'0')).join('')+'.png'
    return true
   }},
   {id:5,type:'MiniMaxH3EasyMediaLoader',widgets:[media]},gen,{id:8,type:'SaveVideo',inputs:[{name:'video',link:2}],widgets:[]},{id:9,type:'CreateVideo',inputs:[{name:'images',link:3}],widgets:[]}
  ]},graphToPrompt:async()=>({output:{
   5:{class_type:'MiniMaxH3EasyMediaLoader',inputs:{media_state:media.value}},
   6:{class_type:'MiniMaxH3Easy',inputs:{mode:'reference',h3_bundle:['7',0],media:['5',0],...Object.fromEntries(gen.widgets.map(w=>[w.name,w.value]))}},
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
 let writerTab
 if(writer){
  writerTab=await c.newPage()
  await writerTab.goto('https://fixture.runninghub.cn/workflow/writer')
  await writerTab.evaluate(()=>{
   document.title='写作助手'
   window.calls=0
   window.app={graph:{_nodes:[{id:2,type:'MiniMaxH3Easy',inputs:[],widgets:[
     {name:'prompt',value:'自然光'},{name:'prompt_optimizer_api_key',value:'do-not-forward'}
   ]}]},queuePrompt:()=>{window.calls++}}
  })
  await p.goto('chrome-extension://'+id+'/manual.html?full=1')
  await p.evaluate(async()=>{
    const {saveConnection}=await import('./connection.js')
    await saveConnection({key:'isolated-only',remember:true})
  })
  if(writer==='auto'){
    // Existing downstream tests accept ONLY the writer request. They must
    // still interact explicitly with every generation and planning dialog.
    await p.addInitScript(()=>{
     const original=window.fetch
     window.fetch=(url,options)=>{
      if(url==='https://api.deepseek.com/chat/completions'){
        const body=JSON.parse(options.body)
        if(body.messages[0].content.startsWith('你是写作助手')){
          const {rows}=JSON.parse(body.messages[1].content)
          for(const row of rows){
            delete row.seconds
            for(const k of ['image','video','negative'])if(row[k])row[k]+='，细节清晰'
          }
          return Promise.resolve(Response.json({choices:[{message:{content:JSON.stringify({rows})}}]}))
        }
      }
      return original(url,options)
     }
     new MutationObserver(()=>document.querySelector('#writerReview[open] #polish')?.click())
       .observe(document,{subtree:true,attributes:true,attributeFilter:['open']})
    })
  }
 }
 const copyImage=async path=>{
   const page=await c.newPage()
   await page.goto(a.url())
   await page.evaluate(path=>{history.replaceState({},'',path);document.title='图像全能工作流'},path)
   await page.evaluate(setupImage,simple)
   return page
 }
 return {a,b,c,p,id,worker,setupImage,writerTab,standard,output,png,errors,copyImage,requests:()=>requests}
 }catch(e){await c.close();throw e}
}
