// Simulate a completed original in an embedded editor, with a stale task list.
// The only PNG comes from an independent same-workflow task page.
import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
const {c,p,a,id,errors,png,output}=await fixture({writer:true})
try{
  const url='https://www.runninghub.cn/workflow/2111222333444555666'
  const cdn='https://rh-images-tos.xiaoyaoyou.com/fixture/output/verified.png'
  let pages=0,files=0,reads=0
  const source=await c.newPage()
  await c.route(url,route=>{
    pages++
    return route.fulfill({contentType:'text/html; charset=utf-8',body:pages===1?
      '任务列表<div id="warning">响应失败</div><iframe src="'+a.url()+'"></iframe>':
      '<div class="hide-btn"><button class="hide-btn-text" onclick="document.querySelector(\'.history-item\').hidden=false">任务列表</button></div><div class="result-title" style="position:absolute;left:130vw">任务列表</div><div hidden class="history-item"><span class="history-id">taskid: 9000000000000000001</span>运行时长: 00:16 下载<img width="20" height="20" class="history-medium" src="'+cdn+'"></div>'})
  })
  await c.route(cdn,route=>{
    if(route.request().resourceType()==='fetch')files++
    return route.fulfill({contentType:'image/png',body:png(undefined,output)})
  })
  await source.goto(url)
  const frame=source.frames()[1]
  await frame.evaluate(graph=>{
    const api=new EventTarget()
    const links={}
    let k=0
    const nodes=Object.entries(graph).map(([id,n])=>({id:Number(id),type:n.class_type,inputs:Object.entries(n.inputs).filter(([,v])=>Array.isArray(v)).map(([name,v])=>{
      links[++k]={origin_id:Number(v[0]),origin_slot:v[1]}
      return {name,link:k}
    }),widgets:Object.entries(n.inputs).filter(([,v])=>!Array.isArray(v)).map(([name,value])=>({name,value}))}))
    api.apiURL=x=>x
    window.calls=0
    window.app={api,graph:{_nodes:nodes,links},graphToPrompt:async()=>({output:graph}),queuePrompt:async()=>{
      window.calls++
      const prompt_id='9000000000000000001'
      for(const [type,detail] of [['executed',{node:'5',output:{images:[{filename:'test.png',type:'output'}]}}],['execution_success',{}]])
        api.dispatchEvent(new CustomEvent(type,{detail:{prompt_id,...detail}}))
      return {prompt_id}
    }}
  },output)
  await source.route('**/view?*',r=>{reads++;return r.abort('failed')})
  await p.goto('chrome-extension://'+id+'/studio.html')
  await p.waitForFunction(()=>document.querySelector('#connect').innerText.includes('已连接'))
  // Attach the offline route before starting the background navigation.
  await p.exposeFunction('openTestResult',async()=>{
    const tab=await c.newPage()
    await tab.goto(url)
    await p.bringToFront()
  })
  await p.evaluate(()=>{
    chrome.tabs.create=async spec=>{
      const previous=await chrome.tabs.query({url:spec.url})
      await window.openTestResult()
      return (await chrome.tabs.query({url:spec.url})).find(t=>!previous.some(prev=>prev.id===t.id))
    }
  })
  const run=p.evaluate(async url=>{
    const {scan,imageStage}=await import('./engine.js')
    const {handoffKey}=await import('./bridge.js')
    const t=(await scan()).live.find(x=>x.url===url)
    const key=handoffKey(t),logs=[]
    const result=await imageStage({kind:'image',t,focus:'10'},{from:key,to:key,project:'test',shot:{standard:true,index:1,total:12}},
      {signal:AbortSignal.timeout(27000),check(){},status:msg=>{logs.push(msg);document.querySelector('#message').textContent=msg}})
    return {task:result.record.task,size:result.file.size,logs}
  },url)
  await p.waitForFunction(()=>document.querySelector('#message').innerText.includes('重新检查'),null,{timeout:4500})
  assert.equal(await frame.evaluate(()=>window.calls),0)
  await source.evaluate(()=>document.querySelector('#warning').remove())
  const result=await run
  assert.equal(result.task,'9000000000000000001')
  assert.ok(result.size>0)
  assert.equal(await frame.evaluate(()=>window.calls),1)
  assert.equal(pages,2)
  assert.equal(reads,2)
  assert.equal(files,1)
  assert.ok(result.logs.some(m=>m.includes('同工作流其他页')))
  assert.equal(c.pages().filter(t=>t.url()===url).length,1)
  assert.deepEqual(errors,[])
  console.log('PASS • offline preflight waits before submission, two failed original reads, one temporary tab, verified PNG, one simulated submission')
}finally{await c.close()}
