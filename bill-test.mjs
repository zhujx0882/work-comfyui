import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
import {billUrl} from './Chrome扩展/billing.js'
const anchor='9110000000000000001',workflow='1110000000000000001'
const {c,b,p,id,errors}=await fixture({hosted:true})
try{
  if(process.env.BILL_DEBUG){
    c.on('page',q=>{console.log('new tab');q.on('console',m=>console.log(m.text().slice(0,120)))})
    p.on('console',m=>console.log('controller',m.text()))
  }
  const day=new Date(Date.now()+8*3600000).toISOString().slice(0,10)
  const stamp=new Date(Date.now()+8*3600000-600000).toISOString().slice(0,19).replace('T',' ')
  let mode='clear',bills=0
  await c.route(billUrl,async r=>{
    bills++
    if(mode==='empty')await b.evaluate(()=>document.querySelector('.history-list').replaceChildren())
    if(mode==='late')await b.evaluate(()=>window.app.api.dispatchEvent(new CustomEvent('execution_start',{detail:{prompt_id:'9100000000000000011'}})))
    const row='<tr><td>'+anchor+'</td><td>'+stamp+'</td><td><a href="/post/'+workflow+'">Video</a></td><td>'+(mode==='busy'?'运行中':'成功')+'</td></tr>'
    return r.fulfill({contentType:'text/html; charset=utf-8',body:'<input placeholder="日期范围" value="'+stamp.slice(0,10)+'"><input placeholder="日期范围" value="'+day+'"><input placeholder="输入任务 ID 或任务名称">全部状态 全部来源 请选择密钥 共 1 条记录<table><thead><tr><th>任务ID</th><th>发起时间</th><th>任务名称</th><th>状态</th></tr></thead><tbody>'+row+'</tbody></table>'})
  })
  await b.evaluate(({anchor,stamp})=>{
    document.body.innerHTML='<div class="workflow-title"><div class="title"><div class="show"><p>Video</p></div></div></div>任务列表<div class="history-list"><div class="history-item"><p class="history-name__title">Video</p><p class="history-create-time">'+stamp+'</p><div class="history-id">taskid: '+anchor+'</div>运行时长: 02:38 下载</div></div>'
    window.app.graph._nodes.find(n=>n.id===5).widgets[0].value=JSON.stringify({images:[{filename:'example.png'}]})
    window.app.queuePrompt=async()=>{
      if(++window.calls===1)return true
      const prompt_id='9100000000000000002'
      window.app.api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id}}))
      return {prompt_id}
    }
  },{anchor,stamp})
  await p.goto('chrome-extension://'+id+'/studio.html')
  // Route the new tab in Playwright before navigating. Chrome can start
  // extension-created background tabs before the offline router attaches.
  await p.exposeFunction('openTestBill',async()=>{
    const tab=await c.newPage()
    await tab.goto(billUrl)
    await p.bringToFront()
  })
  await p.evaluate(()=>{
    chrome.tabs.create=async spec=>{
      await window.openTestBill()
      return (await chrome.tabs.query({url:spec.url}))[0]
    }
  })
  const run=()=>p.evaluate(async anchor=>{
    const {scan,submit}=await import('./engine.js')
    const {handoffKey,dispatch}=await import('./bridge.js')
    const {pending,archive}=await import('./recovery.js')
    const t=(await scan()).live.find(x=>x.url.startsWith('https://www.'))
    t.embedded=true
    const to=handoffKey(t),messages=[]
    const now=Date.now
    let reserved=0
    const opts={check(){},status(s){
      messages.push(s)
      if(s.includes('秒后核对账单'))Date.now=()=>now()+181000
    },onVideo(){},retryAnchor:anchor,reserveRetry:()=>{reserved++},confirmReceipt:async()=>true}
    try{
      const {record}=await submit({t,kind:'video'},{to,from:to,project:'mock',shot:{index:2,total:6}},{videoSave:'8',boundMedia:'5'},null,opts)
      await archive(record,'视频完成')
      return {reserved,task:record.task,replaced:!!record.replaces,messages}
    }catch(e){
      const rec=await pending()
      const state=await dispatch(t,{task:'status'})
      if(state.waiting)await dispatch(t,{task:'release',ticket:state.ticket})
      if(rec)await archive(rec,'仅清理模拟测试')
      return {reserved,error:e.message,messages}
    }finally{Date.now=now}
  },anchor)
  for(const variant of ['clear','busy','late','empty']){
    mode=variant
    await b.evaluate(()=>window.calls=0)
    const result=await run()
    assert.ok(result.messages.some(s=>s.includes('秒后核对账单')),JSON.stringify(result))
    if(mode==='clear'){
      assert.equal(result.task,'9100000000000000002',JSON.stringify(result))
      assert.ok(result.replaced)
      assert.equal(result.reserved,1)
    }else{
      assert.match(result.error,mode==='busy'?/账单有新任务/:mode==='empty'?/列表未读全/:/出现回执/)
      assert.equal(result.reserved,0)
    }
    assert.equal(await b.evaluate(()=>window.calls),mode==='clear'?2:1)
    console.log('PASS • verified retry guard',mode)
  }
  assert.equal(bills,4)
  for(const reply of [{taskId:9110000000000000001},{prompt_id:'old',data:{taskId:anchor}}]){
    await b.evaluate(reply=>{window.app.queuePrompt=async()=>reply},reply)
    const ambiguous=await p.evaluate(async()=>{
      const {scan}=await import('./engine.js')
      const {dispatch,expectedGraph}=await import('./bridge.js')
      const t=(await scan()).live.find(x=>x.url.startsWith('https://www.'))
      const s=await dispatch(t,{task:'run',expected:expectedGraph(t),videoSave:'8',boundMedia:'5'})
      await dispatch(t,{task:'release',ticket:s.ticket})
      return s.ambiguous&&!s.confirmed
    })
    assert.equal(ambiguous,true)
  }
  console.log('PASS • rounded and conflicting task IDs cannot trigger automatic resubmission')
  assert.deepEqual(errors,[])
}finally{await c.close()}

const {checkNextShot}=await import('./Chrome扩展/engine.js')
const a={token:'same',nodes:[{id:'989',type:'SelfLiftAvatarH3Sampler',inputs:[],meta:[{name:'@X',value:100},{name:'@模式',value:'正常'}],
 fields:[{name:'seed',value:1},{name:'control_after_generate',value:'randomize'},{name:'model',value:'private-example'}]}]}
const moved=structuredClone(a)
moved.nodes[0].meta[0].value=200
moved.nodes[0].fields[0].value=2
checkNextShot(a,moved)
for(const change of [n=>n.inputs.push({name:'test'}),n=>n.meta[1].value='旁路',n=>n.fields[2].value='other']){
 const copy=structuredClone(moved)
 change(copy.nodes[0])
 assert.throws(()=>checkNextShot(a,copy),e=>e.message.includes('#989')&&!e.message.includes('private-example'))
}
a.nodes[0].fields[1].value=moved.nodes[0].fields[1].value='fixed'
assert.throws(()=>checkNextShot(a,moved),/seed/)
console.log('PASS • layout and auto-seed drift accepted, model, fixed seed, mode and connection changes blocked')
