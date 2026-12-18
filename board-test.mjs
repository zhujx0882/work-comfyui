import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {fixture} from './fixture.mjs'
import {storySpec,filmIntent,referenceStory} from './Chrome扩展/director.js'
import {characterRule,suggestedCast} from './Chrome扩展/character.js'
import {validate} from './Chrome扩展/plan.js'
import {longDraft,estimate} from './Chrome扩展/long.js'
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
const brief='生成4名女子不同衣服的标准图，分镜图，注意人物的一致性，城市极限运动。起跑。穿越障碍。冲线获胜。下雨。进入市场。30秒，720P，电影级运镜'
assert.ok(filmIntent(brief)&&referenceStory(brief,null))
assert.equal(suggestedCast('4个女子，不同衣服，红色夹克和黑色风衣'),'')
assert.equal(suggestedCast('4个女子，不同衣服').split('。').length,4)
assert.equal(referenceStory('同一人物，分镜图，一镜到底',null),false)
for(const total of [30,60,120,240]){
  const shots=longDraft(brief.replace('30秒',total+'秒'),total,'reference',null)
  assert.equal(shots.length,total/5)
  assert.ok(shots.every(s=>s.seconds===5&&s.source==='fresh'))
  assert.equal(estimate(shots,1,1,true).images,1+total/5)
}
assert.throws(()=>validate([{id:'6',type:'MiniMaxH3Easy',fields:[{name:'seconds',value:5}]}],
  {changes:[{id:'6',name:'seconds',value:30}]}),/单镜/)
console.log('PASS • standard portrait budget for 30–240s, editable cast defaults and whole-film H3 parameter protection')
assert.ok(filmIntent('生成2分钟视频，人物标准图和分镜图'))
for(const cmd of ['解释30秒视频的分镜','只改视频时长为30秒','#978 seconds=30','生成一张标准图','把步数改为30'])assert.equal(filmIntent(cmd),false)
// Real sidebar, 60 seconds with a cast sheet, reordered replies and partial repair.
{
 const {c,p,a,b,id,errors,standard,writerTab,copyImage}=await fixture({writer:true,boardGraph:structuredClone(boardGraph),withStandard:true})
 try{
  p.setDefaultTimeout(7000)
  const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
  const click=async s=>{await p.click(s);await idle()}
  const calls=[]
  await b.evaluate(()=>window.app.graph._nodes.find(n=>n.id===6).widgets.push({name:'aspect_ratio',value:'16:9'}))
  await p.route('https://api.deepseek.com/chat/completions',async r=>{
    const {messages}=r.request().postDataJSON()
    const {rows}=JSON.parse(messages[1].content)
    calls.push(rows.map(x=>x.id))
    const result=rows.map(({id,image,video,seconds})=>id==='standard'?{id,image:'定妆改写'+image}:
      {id:Number(id),seconds,image:'画面改写'+id+'·'+image,video:'运镜改写'+id+'·'+video}).reverse()
    if(calls.length===2)delete result.find(x=>x.id===4).video
    if([4,5].includes(calls.length))result.splice(result.findIndex(x=>x.id===9),1)
    await r.fulfill({json:{choices:[{message:{content:JSON.stringify({rows:result})}}]}})
  })
  await p.goto('chrome-extension://'+id+'/studio.html')
  await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
  await p.selectOption('#brain','local')
  await p.fill('#idea',brief.replace('30秒','60秒'))
  await click('#go');await click('#longBuild')
  assert.match(await p.innerText('#longBill'),/13 图、12 视频/)
  await p.click('#longStart')
  await p.waitForSelector('#writerReview[open]')
  assert.match(await p.innerText('#writerNote'),/3 次请求/)
  assert.match(await p.innerText('#writerRepairLimit'),/最多 6 次/)
  assert.equal(await p.isChecked('#writerRepair'),false)
  await p.check('#writerRepair');await click('#polish')
  assert.match(await p.innerText('#message'),/第 9 项缺失/)
  assert.deepEqual(calls,[['standard'],['1','2','3','4','5','6'],['4'],['7','8','9','10','11','12'],['9']])
  await p.click('#longStart')
  await p.waitForSelector('#writerReview[open]')
  assert.equal(await p.isChecked('#writerRepair'),false)
  assert.match(await p.textContent('#writerText'),/第 9 项/)
  assert.doesNotMatch(await p.textContent('#writerText'),/第 (?:8|10) 项/)
  await p.click('#polish');await p.waitForSelector('#review[open]')
  const details=await p.innerText('#details')
  assert.match(details,/定妆改写/)
  assert.deepEqual([...details.matchAll(/运镜改写(\d+)·/g)].map(x=>+x[1]),Array.from({length:12},(_,i)=>i+1))
  assert.equal(calls.length,6)
  assert.deepEqual(calls.at(-1),['9'])
  await click('#review [value=cancel]')
  for(const page of [a,b,standard,writerTab])assert.equal(await page.evaluate(()=>window.calls+(window.uploads||0)),0)
  assert.deepEqual(errors,[])
  console.log('PASS • 60s twelve-shot preview, separate cast, one bounded opt-in repair per batch, only shot 9 on resume, no uploads or submissions')
  const primary=await copyImage('/workflow/standard?source=workspace')
  const other=await copyImage('/workflow/standard')
  const namesake=await copyImage('/workflow/different')
  await standard.close()
  await p.waitForFunction(()=>document.querySelector('#longGuide').innerText.includes('2 个可用页面'))
  await idle()
  assert.ok(await p.isDisabled('#longStart'))
  await p.click('#longPick')
  await p.waitForSelector('#longRoutes .fullPicker[open]')
  await p.keyboard.press('Escape')
  await other.close()
  await p.waitForFunction(()=>document.querySelector('#longReconnect').innerText.includes('人物标准图 已自动重连'))
  await idle()
  assert.ok(await p.isEnabled('#longStart'))
  assert.match(await p.innerText('#longInfo'),/60 秒.*0 \/ 12/)
  await primary.close()
  await p.waitForFunction(()=>document.querySelector('#longGuide').innerText.includes('原定工作流未连接'))
  await idle()
  assert.ok(await p.isDisabled('#longStart'))
  assert.ok(await p.isVisible('#longRescan'))
  const recovered=await copyImage('/workflow/standard')
  await p.waitForFunction(()=>!document.querySelector('#longStart').disabled)
  await idle()
  assert.match(await p.innerText('#longReconnect'),/人物标准图 已自动重连/)
  assert.equal(calls.length,6)
  for(const tab of [a,b,namesake,recovered,writerTab])assert.equal(await tab.evaluate(()=>window.calls+(window.uploads||0)),0)
  assert.deepEqual(errors,[])
  console.log('PASS • ambiguous duplicate requests a choice, one remaining page reconnects, namesake blocked, reopening restores 12-shot draft without API or queue')

 }finally{await c.close()}
}

for(const scenario of ['normal','interrupt','standard']){
const interrupt=scenario==='interrupt',withStandard=scenario==='standard'
let cardPng,cardGets=0
const cardUrl='https://rh-images-tos.xiaoyaoyou.com/fixture/output/board.png'
const originalRoute=scenario!=='normal'?undefined:async(route,page,body)=>{
  if(cardPng)return route.fulfill({contentType:'image/png',body})
  cardPng=body
  await page.evaluate(url=>{
    document.body.innerHTML='<div class="history-item"><span class="history-id">taskid: 9000000000000000001</span> 运行时长: 00:16 下载<img class="history-medium" width="32" height="32"></div>'
    document.querySelector('img').src=url
  },cardUrl)
  return route.abort('failed')
}
const {c,b,a,p,id,errors,png,standard,writerTab}=await fixture({writer:'auto',syncImage:true,boardGraph:structuredClone(boardGraph),withStandard,originalRoute})
await c.route(cardUrl,route=>{
  if(route.request().resourceType()==='fetch')cardGets++
  return route.fulfill({contentType:'image/png',body:cardPng})
})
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
  if(withStandard){
    await b.evaluate(()=>{window.app.graph._nodes.find(n=>n.id===6).widgets.find(w=>w.name==='seconds').value=30})
    await writerTab.bringToFront()
    await p.goto('chrome-extension://'+id+'/panel.html')
    await p.waitForSelector('#tabs input:checked')
    await p.click('#read')
    await p.waitForFunction(()=>document.querySelector('#notice').innerText.includes('成功读取'))
    assert.match(await p.innerText('#tasks'),/写作助手只读/)
    assert.equal(await p.getByText('运行一次',{exact:true}).count(),0)
    await p.fill('#instruction',brief)
    assert.match(await p.innerText('#generate'),/规划整片/)
    await p.click('#generate')
    await p.waitForSelector('#longSetup:not([hidden])')
    assert.equal(await p.inputValue('#longIdea'),brief)
    assert.equal(await p.inputValue('#totalSeconds'),'30')
    assert.equal(await p.inputValue('#longQuality'),'720P')
    assert.match(await p.inputValue('#characterText'),/A号穿红色.*D号穿紫色/)
  }else{
    await p.goto('chrome-extension://'+id+'/studio.html')
    await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
    await p.selectOption('#brain','local')
    await p.setViewportSize({width:330,height:820})
    const ref={name:'hero.png',mimeType:'image/png',buffer:png()}
    await p.setInputFiles('#file',ref);await idle()
    await p.fill('#idea','4名选手，分镜图，城市比赛。雨中收场。制作2个分镜，每镜2秒，生成4秒视频')
    await click('#go')
    assert.equal(await p.inputValue('#totalSeconds'),'4')
  }
  assert.equal(await p.inputValue('#longMode'),'reference',await message())
  await p.fill('#characterText','红衣甲，蓝衣乙，黑衣丙，黄衣丁')
  await click('#longBuild')
  assert.deepEqual(await p.locator('#longShots select').evaluateAll(es=>es.map(e=>e.value)),Array(withStandard?6:2).fill('fresh'))
  assert.equal(await p.isEnabled('#longStart'),true,await p.innerText('#longRoutes')+await message())
  assert.match(await p.innerText('#longBill'),withStandard?/7 图、6 视频/:/2 图、2 视频/)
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
  assert.deepEqual(routes,[Number(withStandard),true])
  await p.click('#longStart');await p.waitForSelector('#review[open]')
  assert.match(await p.innerText('#details'),/同一张参考图/)
  assert.match(await p.innerText('#details'),/4位不同角色/)
  await click('#review [value=cancel]')
  assert.equal(await a.evaluate(()=>window.uploads+window.calls),0)
  if(withStandard){
    assert.equal(await standard.evaluate(()=>window.calls),0)
    assert.equal(await b.evaluate(()=>window.app.graph._nodes.find(n=>n.id===6).widgets.find(w=>w.name==='seconds').value),30)
  }
  if(!interrupt&&!withStandard)console.log('PASS • separate image and video budgets, multi-person labels and cancel before upload')
  const bytes=await p.evaluate(async duration=>{
    const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d')
    canvas.width=320;canvas.height=180
    const stream=canvas.captureStream(15),r=new MediaRecorder(stream,{mimeType:'video/webm;codecs=vp8'})
    const data=[]
    r.ondataavailable=e=>data.push(e.data)
    const done=new Promise(resolve=>r.onstop=resolve)
    r.start()
    const start=performance.now()
    while(performance.now()-start<duration){
      ctx.fillStyle='rgb(40,'+Math.round(25+(performance.now()-start)/10)+',140)'
      ctx.fillRect(0,0,320,180)
      await new Promise(ok=>setTimeout(ok,45))
    }
    r.stop();await done;stream.getTracks().forEach(t=>t.stop())
    return Array.from(new Uint8Array(await new Blob(data).arrayBuffer()))
  },withStandard?5050:2050)
  await b.route('**/view?*',r=>r.fulfill({contentType:'video/webm',body:Buffer.from(bytes)}))
  await p.uncheck('#longAuto')
  let pngReads=0
  if(withStandard){
    await standard.route('**/view?*',async route=>{
      pngReads++
      if(pngReads===1)return route.abort('failed')
      if(pngReads===2)return route.fulfill({status:503,body:'busy'})
      return route.fallback()
    })
  }
  if(scenario==='normal')await a.evaluate(()=>{
    const loader=window.app.graph._nodes.find(n=>n.type==='LoadImage')
    const accept=loader.onDragDrop
    loader.onDragDrop=async()=>{
      loader.onDragDrop=accept
      window.recoveredUpload=true
      throw TypeError('Failed to fetch')
    }
  })
  // Reject the first video upload after a paid image has been verified.
  // The next attempt must resume from that exact file, even after a reload.
  if(interrupt||withStandard)await (withStandard?a:b).evaluate(()=>{
    const loader=window.app.graph._nodes.find(n=>n.type==='LoadImage')
    const accept=loader.onDragDrop
    loader.onDragDrop=async()=>{
      loader.onDragDrop=accept
      return false
    }
  })
  await p.click('#longStart');await click('#approve')
  let first
  if(scenario==='normal'){
    assert.equal(await a.evaluate(()=>window.recoveredUpload),true)
    assert.equal(cardGets,1,await message())
    console.log('PASS • transient board upload recovered, exact PNG from same-task result card used after editor fetch failure')
  }
  if(withStandard){
    assert.equal(pngReads,3,await message())
    console.log('PASS • portrait download survives fetch failure and HTTP 503, one submission, verified original retained')
    assert.match(await message(),/拒绝拖入素材/)
    assert.equal(await standard.evaluate(()=>window.calls),1)
    assert.equal(await a.evaluate(()=>window.calls),0)
    assert.equal(await b.evaluate(()=>window.calls),0)
    assert.equal(await b.evaluate(()=>window.app.graph._nodes.find(n=>n.id===6).widgets.find(w=>w.name==='seconds').value),30)
    await p.reload()
    await p.click('#recent')
    await p.getByText('继续项目',{exact:true}).click();await idle()
    assert.match(await p.innerText('#longBill'),/6 图、6 视频/)
    assert.equal(await p.isVisible('#downloadStandard'),true)
    assert.doesNotMatch(await p.innerText('#longRoutes'),/人物标准图/)
    await p.click('#longStart');await p.waitForSelector('#review[open]')
    assert.equal(await p.locator('#details img').count(),1)
    await click('#approve')
    console.log('PASS • failed standard upload resumed after reload, one verified cast image reused with reduced budget')
    assert.match(await p.innerText('#longInfo'),/完成 6 \/ 6/,await message())
    const stored=await p.evaluate(async()=>{
      const {allItems}=await import('./library.js')
      const {pngDigest}=await import('./media.js')
      const proj=(await allItems(true)).find(x=>x.type==='long')
      const {studioLog}=await chrome.storage.local.get('studioLog')
      return {ref:await pngDigest(proj.ref)+'.png',task:proj.refTask,first:proj.shots[0].imageTask,
        images:await Promise.all(proj.shots.map(async s=>await pngDigest(s.png)+'.png')),
        standardCount:studioLog.filter(r=>r.shot?.standard).length}
    })
    assert.equal(stored.standardCount,1)
    assert.equal(stored.task,'9300000000000000001')
    assert.notEqual(stored.first,stored.task)
    assert.equal(await standard.evaluate(()=>window.calls),1)
    assert.equal(await a.evaluate(()=>window.uploads),1)
    assert.equal(await a.evaluate(()=>window.app.graph._nodes.find(n=>n.type==='LoadImage').widgets[0].value),stored.ref)
    assert.equal(await a.evaluate(()=>window.calls),6)
    assert.equal(await b.evaluate(()=>window.calls),6)
    assert.equal(await b.evaluate(()=>window.app.graph._nodes.find(n=>n.id===6).widgets.find(w=>w.name==='seconds').value),5)
    assert.deepEqual(await b.evaluate(()=>window.submitted.map(x=>x[1])),stored.images)
    assert.equal(new Set(stored.images).size,6)
    assert.equal(await writerTab.evaluate(()=>window.calls),0)
    assert.deepEqual(errors,[])
    console.log('PASS • professional Send to 30s story, one cast portrait, six separate stills, six 5s videos, old 30s corrected, writer read-only')
    continue
  }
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

// Simulate two real-length IDs that would collide if coerced to JS numbers.
// A checked tab may still be initializing when the user presses Send.
{
 const {a,b,c,p,id,errors}=await fixture()
 try{
  const flow='1000000000000000001',other='1000000000000000002'
  assert.equal(Number(flow),Number(other))
  const setPage=(tab,path)=>tab.evaluate(path=>{
    history.replaceState({},'',path)
    document.title='图像全能工作流'
  },'/workflow/'+path)
  await setPage(a,other)
  await setPage(b,flow+'?source=workspace')
  await b.evaluate(()=>{
    window.savedApp=window.app
    window.app={graph:{_nodes:[]}}
    window.draft='未保存的画布草稿'
  })
  const open=async()=>{
    await b.bringToFront()
    await p.goto('chrome-extension://'+id+'/panel.html')
    await p.waitForSelector('#tabs input:checked')
    await p.fill('#instruction','把步数改为 28')
  }
  const picked=()=>p.locator('#tabs input:checked').getAttribute('aria-describedby')
  const click=async selector=>{
    await p.click(selector)
    await p.waitForFunction(()=>!document.querySelector('main').inert,null,{timeout:7500})
  }
  const dialogs=[]
  let accept=false
  p.on('dialog',async d=>{
    dialogs.push(d.message())
    if(accept&&d.message().includes('改选并只读检查'))await d.accept()
    else await d.dismiss()
  })
  await open()
  const initial=await picked()
  const steps=()=>a.evaluate(()=>window.app.graph._nodes.find(n=>n.id===3).widgets.find(w=>w.name==='steps').value)
  assert.equal(await steps(),8)
  assert.equal(await p.getAttribute('#ai','aria-pressed'),'true')
  await click('#generate')
  assert.match(await p.innerText('#status'),/画布没有节点/)
  assert.match(await p.innerText('#notice'),/未发送指令/)
  assert.equal(await picked(),initial)
  assert.equal(dialogs.length,0)
  console.log('PASS • same title and numerically colliding 19-digit workflow IDs cannot substitute for each other')

  await setPage(a,flow+'/')
  await open()
  await click('#generate')
  assert.equal(dialogs.length,1)
  assert.match(dialogs[0],/改选并只读检查/)
  assert.equal(await picked(),initial)
  assert.match(await p.innerText('#notice'),/未发送指令/)
  accept=true
  await click('#generate')
  assert.equal(dialogs.length,2)
  assert.equal(await p.locator('#tabs input:checked').count(),1)
  assert.notEqual(await picked(),initial)
  assert.match(await p.innerText('#status'),/7 个节点/)
  assert.equal(await steps(),8)
  assert.match(await p.innerText('#notice'),/请先核对标签.*尚未发送指令/)
  assert.equal(await p.isVisible('#preview'),false)
  assert.equal(await p.isVisible('#settings'),false)
  assert.equal(await p.inputValue('#instruction'),'把步数改为 28')
  assert.equal(await b.evaluate(()=>window.draft),'未保存的画布草稿')
  console.log('PASS • cancelling preserves the active tab, accepting during Send stops before model access and edits')

  // The original page becomes readable on the second probe. It wins over
  // an already usable duplicate, without a refresh or a second user click.
  await open()
  await b.evaluate(()=>{
    const empty=window.app
    window.probes=0
    Object.defineProperty(window,'app',{configurable:true,get(){
      return ++window.probes===1?empty:window.savedApp
    }})
  })
  await click('#read')
  assert.ok(await b.evaluate(()=>window.probes>=2))
  assert.match(await p.innerText('#notice'),/成功读取 1 \/ 1/)
  assert.equal(await picked(),initial)
  assert.equal(dialogs.length,2)
  assert.equal(await a.evaluate(()=>window.calls),0)
  assert.equal(await b.evaluate(()=>window.calls),0)
  assert.deepEqual(errors,[])
  console.log('PASS • delayed graph ready on retry stays on the original page, no reload, queue or network')
 }finally{await c.close()}
}
