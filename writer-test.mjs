// Real extension code, synthetic canvas, fake model endpoint, no live account.
import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
import {validateWritten,writerReference} from './Chrome扩展/writer.js'
const reference=(value,promptIssue='')=>writerReference({type:'MiniMaxH3Easy',promptIssue,fields:[
 {name:'prompt',value},{name:'prompt_optimizer_scene_guide',value:'private-guide'}
]})
for(const text of [undefined,null,0,'','  ',' Prompt... ','PROMPT…','x'.repeat(3001),'password=invalid']){
 const result=reference(text)
 assert.equal(result.profile,undefined)
 assert.doesNotMatch(JSON.stringify(result),/private-guide|invalid/)
}
assert.equal(reference('文字存在','不一致').profile,undefined)
assert.equal(reference('日出').profile.guide,'private-guide')
console.log('PASS • absent, placeholder, unsafe and ambiguous references contribute no H3 data')
const rows=[{id:'1',image:'山峰',negative:'大雾'},{id:'2',video:'近景',seconds:5}]
const valid=[{id:'1',image:'积雪山峰',negative:'浓密的大雾'},{id:'2',video:'缓慢推进至近景'}]
assert.deepEqual(validateWritten(rows,{rows:valid}),valid)
assert.deepEqual(validateWritten(rows,{rows:[{...valid[1],id:2,seconds:5},valid[0]]}),valid)
assert.throws(()=>validateWritten(rows,{rows:[valid[1]]}),/第 1 项缺失/)
assert.throws(()=>validateWritten(rows,{rows:[valid[0],{...valid[1],video:'近景'}]}),/第 2 项视频未有效改写/)
for(const bad of [[valid[0]],[valid[0],valid[0]],[valid[0],{...valid[1],id:'3'}],[valid[0],{...valid[1],seconds:6}],[{id:'1',image:'山'},valid[1]],
  ...['',null,'近景','<填入优化后的video>','sk-'+'a'.repeat(26),'https://example.invalid','a'.repeat(5001)].map(video=>[valid[0],{id:'2',video}])]){
 assert.throws(()=>validateWritten(rows,{rows:bad}))
}
assert.throws(()=>validateWritten(rows,{rows:valid,submit:true}))
console.log('PASS • required fields, unchanged replies, safe ID matching, duplicate IDs, injection and secret rejection')
const {a,b,c,p,id,errors,writerTab:w,png}=await fixture({writer:true,syncImage:true})
try{
 p.setDefaultTimeout(6000)
 const idle=()=>p.waitForFunction(()=>!document.querySelector('#composer').inert)
 const click=async s=>{await p.click(s);await idle()}
 const open=async()=>{
   await p.goto('chrome-extension://'+id+'/studio.html')
   await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
   await p.selectOption('#brain','local')
 }
 const counts=async()=>[await a.evaluate(()=>window.calls),...await b.evaluate(()=>[window.calls,window.uploads]),await w.evaluate(()=>window.calls)]
 const calls=[]
 let failAt=0
 await p.route('https://api.deepseek.com/chat/completions',async r=>{
   const body=r.request().postDataJSON()
   const data=JSON.parse(body.messages[1].content)
   calls.push(data)
   const result=data.rows.map(({seconds,id,...fields})=>({id,...Object.fromEntries(Object.entries(fields).map(([k,v])=>[k,'优化'+id+'·'+v]))}))
   if(failAt===calls.length)result.pop()
   await r.fulfill({json:{choices:[{message:{content:JSON.stringify({rows:result})}}]}})
 })
 await open()
 await p.fill('#idea','生成一张秋日山景，再做成 5 秒视频')
 await click('#go')
 assert.match(await p.innerText('#writerStage'),/已选标签.*H3 #2/)
 await p.selectOption('#strategy','auto')
 await p.click('#more summary')
 await p.fill('#negative','噪点')
 await p.fill('#continuity','同一人物')
 await p.click('#start')
 await click('#writerReview [value=cancel]')
 assert.equal(calls.length,0)
 await p.click('#start');await p.click('#polish');await p.waitForSelector('#review[open]')
 assert.equal(calls.length,1)
 assert.equal(calls[0].profile.style,'自然光')
 assert.ok(calls[0].rows[0].image.includes('同一人物')&&calls[0].rows[0].video.includes('同一人物'))
 assert.equal(calls[0].rows[0].negative,'噪点')
 assert.doesNotMatch(JSON.stringify(calls),/do-not-forward|private-positive|isolated-only|fixture\.runninghub|data:image/)
 assert.match(await p.innerText('#details'),/优化1·噪点/)
 await click('#review [value=cancel]')
 assert.deepEqual(await counts(),[0,0,0,0])
 await p.click('#start');await p.waitForSelector('#review[open]')
 assert.equal(calls.length,1)
 await w.evaluate(()=>window.app.graph._nodes[0].widgets[0].value='明亮')
 await click('#approve')
 assert.deepEqual(await counts(),[0,0,0,0])
 assert.match(await p.innerText('#message'),/画布已变动/)
 console.log('PASS • writer selected, consent, style and negative prompts, isolated data, cache, changed canvas blocks both stages')
 await click('#scan')
 await p.fill('#motion','缓慢向前推进')
 await p.click('#start');await p.click('#polish');await click('#approve')
 assert.deepEqual(await counts(),[1,1,1,0],await p.innerText('#message'))
 const input=calls.at(-1).rows[0]
 assert.deepEqual(await a.evaluate(()=>window.app.graph._nodes.filter(n=>n.type==='CLIPTextEncode').map(n=>n.widgets[0].value)),['优化1·'+input.image,'优化1·噪点'])
 assert.equal(await b.evaluate(()=>window.app.graph._nodes.find(n=>n.id===6).widgets[0].value),'优化1·'+input.video)
 assert.equal(await w.evaluate(()=>window.app.graph._nodes[0].widgets[0].value),'明亮')
 console.log('PASS • both downstream canvases consume exact approved prompts, writer canvas stays read-only')
 await open()
 await p.setInputFiles('#file',{name:'ref.png',mimeType:'image/png',buffer:png()});await idle()
 await p.fill('#idea','参考图生成 70 秒视频，森林里起舞，镜头缓慢拉远')
 await click('#go');await click('#longBuild')
 await b.evaluate(()=>window.app.graph._nodes.find(n=>n.id===6).widgets.push({name:'aspect_ratio',value:'16:9'}))
 await click('#longScan')
 const before=calls.length
 failAt=before+2
 await p.click('#longStart');await click('#polish')
 assert.match(await p.innerText('#message'),/第 2 \/ 2 批.*第 7 项缺失/)
 assert.deepEqual(calls.slice(before).map(x=>x.rows.length),[6,1])
 assert.deepEqual(await counts(),[1,1,1,0])
 await p.click('#longStart');await p.waitForSelector('#writerReview[open]')
 assert.match(await p.innerText('#writerNote'),/1 次请求/)
 await p.click('#polish');await p.waitForSelector('#review[open]')
 assert.equal(calls.length,before+3)
 assert.ok((await p.innerText('#details')).includes('优化7·'))
 await click('#review [value=cancel]')
 assert.deepEqual(await counts(),[1,1,1,0])
 console.log('PASS • seven segments optimized before generation, incomplete second batch stops, first group reused after manual retry')
 await w.evaluate(()=>document.title='别的工作流')
 await click('#longStart')
 assert.match(await p.innerText('#message'),/写作助手/)
 assert.equal(calls.length,before+3)
 assert.deepEqual(await counts(),[1,1,1,0])
 assert.deepEqual(errors,[])
 console.log('PASS • renaming a selected writer prevents reuse and additional requests')
 // Simulate the site's card revealing the previously unavailable editor.
 const workspaceURL='https://www.runninghub.cn/workspace'
 await c.route(workspaceURL,r=>r.fulfill({contentType:'text/html',body:'<meta charset=utf-8><div class="workflow-cards"><div class="workflow-card"><div class="card-content"><div class="card-info"><div class="card-title-row"><div class="card-title" title="写作助手">写作助手</div></div><span class="card-time">2026</span></div></div></div></div>'}))
 const workspace=await c.newPage()
 await workspace.goto(workspaceURL)
 let opened=0
 await workspace.exposeFunction('openFakeWriter',()=>{opened++;return w.evaluate(()=>document.title='写作助手')})
 await workspace.evaluate(()=>document.querySelector('.card-title').onclick=()=>window.openFakeWriter())
 await open()
 await p.fill('#idea','生成一张星空图')
 await click('#go')
 await p.click('#start')
 await p.waitForSelector('#writerReview[open]')
 assert.equal(opened,1)
 await click('#writerReview [value=cancel]')
 await b.evaluate(()=>document.title='写作助手')
 await click('#start')
 assert.match(await p.innerText('#message'),/多个同名标签/)
 assert.equal(calls.length,before+3)
 assert.deepEqual(await counts(),[1,1,1,0])
 assert.deepEqual(errors,[])
 console.log('PASS • unique workspace card selected automatically on preview, conflicting editor titles block sending')
 // A writer with an actual placeholder and a valid guide must forward neither.
 await b.evaluate(()=>document.title='QA')
 await w.evaluate(()=>{
   const n=window.app.graph._nodes[0]
   n.widgets[0].value='Prompt...'
   n.widgets.push({name:'prompt_optimizer_scene_guide',value:'private-guide'})
 })
 await click('#scan')
 await p.click('#start')
 await p.waitForSelector('#writerReview[open]')
 assert.match(await p.innerText('#writerNote'),/未填写风格参考/)
 assert.doesNotMatch(await p.textContent('#writerText'),/private-guide|Prompt\.\.\./)
 await p.click('#polish');await p.waitForSelector('#review[open]')
 assert.ok(!('profile' in calls.at(-1)))
 const beforeModelChange=calls.length
 await p.evaluate(async()=>{const {saveConnection}=await import('./connection.js');await saveConnection({remember:true,model:'deepseek-v4-pro'})})
 await click('#approve')
 assert.match(await p.innerText('#message'),/DeepSeek 设置已改变/)
 assert.equal(calls.length,beforeModelChange)
 assert.deepEqual(await counts(),[1,1,1,0])
 assert.deepEqual(errors,[])
 console.log('PASS • visible placeholder omitted and changing models after draft approval blocks all writes')
}finally{await c.close()}
