import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {fixture} from './fixture.mjs'
import {storySpec} from './Chrome扩展/director.js'
import {characterRule} from './Chrome扩展/character.js'
import {longDraft} from './Chrome扩展/long.js'
const idea='4名选手，分镜图，城市比赛。雨中收场。30秒，720P，电影级运镜'
assert.equal(storySpec(idea).output,'both')
assert.equal(longDraft(idea,30,'reference',true).length,6)
assert.match(characterRule({mode:'reference',idea}),/4位不同角色/)
const graph=JSON.parse(readFileSync('templates/AI影视分镜出图-智驾参考版.json'))
const boardGraph={}
assert.equal(graph.nodes.length,13)
assert.equal(graph.links.length,17)
for(const n of graph.nodes){
  assert.equal(n.properties.cnr_id,'comfy-core')
  const inputs={...n.widgets_values_named}
  for(const [i,port] of n.inputs.entries())if(port.link){
    const link=graph.links.find(l=>l[0]===port.link)
    assert.equal(link[3],n.id)
    assert.equal(link[4],i)
    assert.equal(link[5],port.type)
    const out=graph.nodes.find(x=>x.id===link[1]).outputs[link[2]]
    assert.equal(out.type,port.type)
    assert.ok(out.links.includes(port.link))
    inputs[port.name]=[String(link[1]),link[2]]
  }
  boardGraph[n.id]={class_type:n.type,inputs}
}
console.log('PASS • reference board with 13 core nodes, 17 typed edges and six shots in 30 seconds')
for(const interrupt of [false,true]){
const {c,b,a,p,id,errors,png}=await fixture({writer:'auto',syncImage:true,boardGraph:structuredClone(boardGraph)})
try{
  const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
  const click=async s=>{await p.click(s);await idle()}
  const message=()=>p.innerText('#message')
  p.setDefaultTimeout(15000)
  await b.evaluate(()=>{
    const app=window.app,gen=app.graph._nodes.find(n=>n.id===6)
    gen.widgets.push({name:'aspect_ratio',value:'16:9'})
    app.api.apiURL=x=>x
    window.submitted=[]
    app.queuePrompt=async()=>{
      const prompt_id='920000000000000000'+(++window.calls)
      window.submitted.push([gen.widgets.find(w=>w.name==='prompt').value,JSON.parse(app.graph._nodes.find(n=>n.id===5).widgets[0].value).images[0].filename])
      app.api.dispatchEvent(new CustomEvent('executed',{detail:{node:'8',prompt_id,output:{videos:[{filename:'clip.webm',type:'output'}]}}}))
      app.api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id}}))
      return {prompt_id}
    }
  })
  await p.goto('chrome-extension://'+id+'/studio.html')
  await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
  await p.selectOption('#brain','local')
  await p.setViewportSize({width:330,height:820})
  const ref={name:'hero.png',mimeType:'image/png',buffer:png()}
  await p.setInputFiles('#file',ref);await idle()
  await p.fill('#idea','4名选手，分镜图，城市比赛。雨中收场。制作2个分镜，每镜2秒，生成4秒视频')
  await click('#go')
  assert.equal(await p.inputValue('#longMode'),'reference',await message())
  assert.equal(await p.inputValue('#totalSeconds'),'4')
  await p.fill('#characterText','红衣甲，蓝衣乙，黑衣丙，黄衣丁')
  await click('#longBuild')
  assert.deepEqual(await p.locator('#longShots select').evaluateAll(es=>es.map(e=>e.value)),['fresh','fresh'])
  assert.equal(await p.isEnabled('#longStart'),true,await p.innerText('#longRoutes')+await message())
  assert.match(await p.innerText('#longBill'),/2 图、2 视频/)
  const routes=await p.evaluate(async()=>{
    const {scan,preflight}=await import('./engine.js')
    const {prepare}=await import('./director.js')
    const {live}=await scan()
    const [ref]=prepare(live,'both',{},true,true)[0].choices
    await preflight(ref)
    let denied=false
    try{await preflight({...ref,referenceBoard:false})}catch{denied=true}
    return [prepare(live,'image')[0].choices.length,denied]
  })
  assert.deepEqual(routes,[0,true])
  await p.click('#longStart');await p.waitForSelector('#review[open]')
  assert.match(await p.innerText('#details'),/同一张参考图/)
  assert.match(await p.innerText('#details'),/4位不同角色/)
  await click('#review [value=cancel]')
  assert.equal(await a.evaluate(()=>window.uploads+window.calls),0)
  if(!interrupt)console.log('PASS • separate image and video budgets, multi-person labels and cancel before upload')
  const bytes=await p.evaluate(async()=>{
    const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d')
    canvas.width=320;canvas.height=180
    const stream=canvas.captureStream(15),r=new MediaRecorder(stream,{mimeType:'video/webm;codecs=vp8'})
    const data=[]
    r.ondataavailable=e=>data.push(e.data)
    const done=new Promise(resolve=>r.onstop=resolve)
    r.start()
    const start=performance.now()
    while(performance.now()-start<2050){
      ctx.fillStyle='rgb(40,'+Math.round(25+(performance.now()-start)/10)+',140)'
      ctx.fillRect(0,0,320,180)
      await new Promise(ok=>setTimeout(ok,45))
    }
    r.stop();await done;stream.getTracks().forEach(t=>t.stop())
    return Array.from(new Uint8Array(await new Blob(data).arrayBuffer()))
  })
  await b.route('**/view?*',r=>r.fulfill({contentType:'video/webm',body:Buffer.from(bytes)}))
  await p.uncheck('#longAuto')
  // Reject the first video upload after a paid image has been verified.
  // The next attempt must resume from that exact file, even after a reload.
  if(interrupt)await b.evaluate(()=>{
    const loader=window.app.graph._nodes.find(n=>n.type==='LoadImage')
    const accept=loader.onDragDrop
    loader.onDragDrop=async()=>{
      loader.onDragDrop=accept
      return false
    }
  })
  await p.click('#longStart');await click('#approve')
  let first
  if(interrupt){
    assert.match(await message(),/拒绝拖入素材/)
    assert.equal(await a.evaluate(()=>window.calls),1)
    assert.equal(await b.evaluate(()=>window.calls),0)
    const checkpoint=()=>p.evaluate(async()=>{
      const {allItems}=await import('./library.js')
      const {pngDigest}=await import('./media.js')
      const project=(await allItems(true)).find(x=>x.type==='long')
      const [one,two]=project.shots
      return {id:project.id,mode:project.mode,states:[one.state,two.state],
        task:one.imageTask,name:await pngDigest(one.png)+'.png',ref:await pngDigest(project.ref)}
    })
    first=await checkpoint()
    assert.deepEqual(first.states,['ready','waiting'])
    assert.equal(first.mode,'reference')
    assert.equal(first.task,'9000000000000000001')
    assert.notEqual(first.name,first.ref+'.png')
    await p.reload()
    await p.click('#recent')
    await p.getByText('继续项目',{exact:true}).click();await idle()
    assert.deepEqual(await checkpoint(),first)
    assert.match(await p.innerText('#longBill'),/1 图、2 视频/)
    await p.click('#longStart');await p.waitForSelector('#review[open]')
    assert.match(await p.innerText('#details'),/沿用已核实原图/)
    await click('#review [value=cancel]')
    assert.equal(await a.evaluate(()=>window.calls),1)
    assert.equal(await b.evaluate(()=>window.calls+window.uploads),0)
    await p.click('#longStart');await click('#approve')
  }
  assert.match(await p.innerText('#longInfo'),/完成 2 \/ 2/,await message())

  assert.equal(await a.evaluate(()=>window.calls),2)
  assert.equal(await a.evaluate(()=>window.uploads),1)
  const submitted=await b.evaluate(()=>window.submitted)
  assert.equal(submitted.length,2)
  if(interrupt){
    assert.equal(submitted[0][1],first.name)
    const source=await p.evaluate(async studioProject=>{
      const {studioLog}=await chrome.storage.local.get('studioLog')
      return studioLog.find(r=>r.kind==='video'&&r.project===studioProject&&r.shot.index===1)?.sourcePNG
    },first.id)
    assert.deepEqual(source,{task:first.task,digest:first.name.slice(0,-4)})
  }
  assert.notEqual(submitted[0][1],submitted[1][1])
  assert.ok(submitted.every(([text])=>text.includes('红衣甲')))
  assert.deepEqual(errors,[])
  console.log(interrupt?'PASS • interrupted board restored from history, exact PNG digest and image receipt, no duplicate submission':
    'PASS • single source uploaded once, two independently verified PNGs handed to two video tasks')
}finally{await c.close()}
}

// A matching title is insufficient. A stale page must not be reloaded, nor
// may the fallback send the user's draft to a model or start a task.
{
 const {a,b,c,p,id}=await fixture()
 try{
  await a.evaluate(()=>{document.title='图像全能工作流'})
  await b.evaluate(()=>{document.title='图像全能工作流'})
  const blocked=await c.newPage()
  await blocked.goto(a.url()+'?source=workspace')
  await blocked.evaluate(()=>{document.title='网络未就绪'})
  await blocked.bringToFront()
  await p.goto('chrome-extension://'+id+'/panel.html')
  await p.waitForSelector('#tabs input:checked')
  await p.fill('#instruction','保留我的分镜')
  const messages=[]
  p.on('dialog',async d=>{messages.push(d.message());await d.accept()})
  await p.click('#read')
  await p.waitForFunction(()=>document.querySelector('#status').innerText.includes('同一工作流已有可用页面'),null,{timeout:6000})
  assert.equal(messages.length,1)
  assert.match(await p.innerText('#status'),/7 个节点/)
  assert.equal(await p.inputValue('#instruction'),'保留我的分镜')
  assert.equal(await p.locator('#tabs input:checked').count(),1)
  assert.equal(await a.evaluate(()=>window.calls),0)
  assert.equal(await b.evaluate(()=>window.calls),0)
  assert.equal(await blocked.title(),'网络未就绪')
  console.log('PASS • unavailable page recovered via matching ID after confirmation, no refresh or generation')
 }finally{await c.close()}
}
