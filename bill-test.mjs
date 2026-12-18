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
    if(mode==='reconnect'&&bills===1)return r.fulfill({contentType:'text/html; charset=utf-8',body:'响应失败，请稍后重试'})
    if(mode==='empty')await b.evaluate(()=>document.querySelector('.history-list').replaceChildren())
    if(mode==='late')await b.evaluate(()=>window.app.api.dispatchEvent(new CustomEvent('execution_start',{detail:{prompt_id:'9100000000000000011'}})))
    const time=new Date(Date.now()+8*3600000).toISOString().slice(0,19).replace('T',' ')
    const extra=['terminal','paid','event','stuck','wrong'].includes(mode)?
      '<tr><td>9100000000000000017</td><td>'+time+'</td><td><a href="/post/'+workflow+'">Video</a></td><td>'+(['event','stuck'].includes(mode)?'成功':'失败')+'</td><td>01:37</td><td>01:37</td><td>'+(mode==='paid'?'16.49':'0.00')+'</td><td>0</td></tr>':''
    const row='<tr><td>'+anchor+'</td><td>'+stamp+'</td><td><a href="/post/'+workflow+'">Video</a></td><td>'+(mode==='busy'?'运行中':'成功')+'</td></tr>'
    return r.fulfill({contentType:'text/html; charset=utf-8',body:'<input placeholder="日期范围" value="'+stamp.slice(0,10)+'"><input placeholder="日期范围" value="'+day+'"><input placeholder="输入任务 ID 或任务名称">全部状态 全部来源 请选择密钥 共 '+(extra?2:1)+' 条记录<table><thead><tr><th>任务ID</th><th>发起时间</th><th>任务名称</th><th>状态</th><th>时长</th><th>计费时长</th><th>积分</th><th>优惠后金额(￥)</th></tr></thead></table><table><tbody>'+extra+row+'</tbody></table>'})
  })
  await b.evaluate(({anchor,stamp})=>{
    document.body.innerHTML='<div class="workflow-title"><div class="title"><div class="show"><p>Video</p></div></div></div>任务列表<div class="history-list"><div class="history-item"><p class="history-name__title">Video</p><p class="history-create-time">'+stamp+'</p><div class="history-id">taskid: '+anchor+'</div>运行时长: 02:38 下载</div></div>'
    window.app.graph._nodes.find(n=>n.id===5).widgets[0].value=JSON.stringify({images:[{filename:'example.png'}]})
    window.app.queuePrompt=async()=>{
      const n=++window.calls
      if(window.mode==='limit'||window.mode==='recover'){
        if(n===1)throw TypeError('Failed to fetch secret-sample')
        if(n===2)return false
        if(n===3)return {error:'返回失败'}
        if(window.mode==='limit')return undefined
      }else if(n===1){
        const prompt_id='9100000000000000017'
        if(window.mode==='event'){
          window.app.api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id}}))
          return null
        }
        if(['terminal','paid','stuck','wrong'].includes(window.mode)){
          const card=document.querySelector('.history-item').cloneNode(true)
          card.id='failure'
          card.querySelector('.history-create-time').textContent=new Date(Date.now()+8*3600000).toISOString().slice(0,19).replace('T',' ')
          card.querySelector('.history-id').textContent='taskid: '+prompt_id
          card.lastChild.textContent='任务失败'
          document.querySelector('.history-list').prepend(card)
          if(['stuck','wrong'].includes(window.mode)){
            card.lastChild.textContent='运行时长: 01:11 下载'
            window.app.api.dispatchEvent(new CustomEvent('progress',{detail:{prompt_id,value:67,max:100}}))
            return {prompt_id}
          }
          window.app.api.dispatchEvent(new CustomEvent('execution_error',{detail:{prompt_id,message:'返回失败 secret-sample'}}))
          return {prompt_id}
        }
        if(window.mode==='reconnect')return '响应失败，请稍后重试'
        if(window.mode==='resume')throw new Error('timeout')
        return true
      }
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
      const previous=await chrome.tabs.query({url:spec.url})
      await window.openTestBill()
      return (await chrome.tabs.query({url:spec.url})).find(t=>!previous.some(prev=>prev.id===t.id))
    }
  })
  const run=()=>p.evaluate(async ({anchor,mode})=>{
    const {scan,submit}=await import('./engine.js')
    const {handoffKey,dispatch}=await import('./bridge.js')
    const {pending,archive}=await import('./recovery.js')
    const t=(await scan()).live.find(x=>x.url.startsWith('https://www.'))
    t.embedded=true
    const to=handoffKey(t),messages=[]
    const now=Date.now
    let reserved=mode==='resume'?2:0,offset=0
    Date.now=()=>now()+offset
    const opts={check(){},status(s){
      messages.push(s)
      if(s.includes('当前节点 67%'))offset+=mode==='wrong'&&offset?1300000:35000
      if(s.includes('等待对应任务卡或账单'))offset+=50000
      if(s.includes('秒后核对账单'))offset+=120001
    },onVideo(){},retryAnchor:anchor,retryCount:reserved,reserveRetry:(record,n)=>{
      if(++reserved!==n||record.firstAttempt>now()+5000)throw Error('unexpected retry')
    },confirmReceipt:async()=>true}
    try{
      const {record}=await submit({t,kind:'video'},{to,from:to,project:'mock',shot:{index:2,total:6}},{videoSave:'8',boundMedia:'5'},null,opts)
      await archive(record,'视频完成')
      return {reserved,task:record.task,replaced:!!record.replaces,messages}
    }catch(e){
      const rec=await pending()
      const state=await dispatch(t,{task:'status'})
      if(state.waiting||state.active)await dispatch(t,{task:'release',ticket:state.ticket})
      if(rec)await archive(rec,'仅清理模拟测试')
      return {reserved,error:e.message,messages}
    }finally{Date.now=now}
  },{anchor,mode})
  for(const variant of ['stuck','wrong','terminal','paid','event','clear','busy','late','limit','recover','reconnect','resume','empty']){
    if(process.env.STUCK_ONLY&&!['stuck','wrong'].includes(variant))continue
    mode=variant
    bills=0
    await b.evaluate(mode=>{document.getElementById('failure')?.remove();window.mode=mode;window.calls=0},mode)
    const result=await run()
    const waits=result.messages.map(s=>s.match(/(\d+) 秒后核对账单/)).filter(Boolean)
    if(['stuck','wrong'].includes(mode)){
      assert.equal(result.reserved,0)
      assert.equal(await b.evaluate(()=>window.calls),1)
      assert.equal(bills,1,JSON.stringify(result))
      if(mode==='stuck')assert.equal(result.task,'9100000000000000017',JSON.stringify(result))
      else assert.match(result.error,/等待超时/)
      console.log('PASS • stale 67% progress with exact card and '+(mode==='stuck'?'successful bill continues':'failed bill stays blocked'))
      continue
    }
    if(mode==='event'){
      assert.equal(result.task,'9100000000000000017',JSON.stringify(result))
      assert.equal(result.reserved,0)
      assert.equal(await b.evaluate(()=>window.calls),1)
      assert.equal(bills,1)
      console.log('PASS • execution event with a stale task list matches exact bill without resubmitting')
      continue
    }
    assert.ok(waits.length&&waits.every(m=>Number(m[1])>=110&&Number(m[1])<=120),JSON.stringify(result))
    assert.doesNotMatch(JSON.stringify(result),/secret-sample/)
    if(['clear','recover','reconnect','resume','terminal'].includes(mode)){
      assert.equal(result.task,'9100000000000000002',JSON.stringify(result))
      assert.ok(result.replaced)
      assert.equal(result.reserved,['resume','recover'].includes(mode)?3:1)
    }else if(mode==='limit'){
      assert.match(result.error,/已达到 3 次补发上限/)
      assert.equal(result.reserved,3)
    }else{
      assert.match(result.error,['busy','paid'].includes(mode)?/账单有新任务/:mode==='empty'?/列表未读全|列表为空/:/出现回执/)
      assert.equal(result.reserved,0)
    }
    assert.equal(await b.evaluate(()=>window.calls),1+result.reserved-(mode==='resume'?2:0))
    assert.equal(bills,({limit:4,recover:3,reconnect:2})[mode]||1)
    console.log('PASS • verified retry guard',mode)
  }
  // Already-open bills are positive evidence only. Never use a stale absence.
  mode='stuck'
  const existing=await c.newPage()
  await existing.goto(billUrl)
  await p.bringToFront()
  const reads=bills
  const verified=await p.evaluate(async workflow=>{
    const {completedBill}=await import('./billing.js')
    const now=Date.now()
    return [
      await completedBill(workflow,'9100000000000000017',now,()=>{}),
      await completedBill('1110000000000000009','9100000000000000017',now,()=>{}),
      await completedBill(workflow,'9100000000000000017',now-600000,()=>{})
    ]
  },workflow)
  assert.deepEqual(verified,[true,false,false])
  assert.equal(bills-reads,2)
  mode='terminal'
  await existing.reload()
  const checkCharges=()=>p.evaluate(async ({workflow,anchor})=>{
    const {billUrl,billSnapshot}=await import('./billing.js')
    const [tab]=await chrome.tabs.query({url:billUrl})
    const [entry]=await chrome.scripting.executeScript({target:{tabId:tab.id},func:billSnapshot,
      args:[workflow,anchor,Date.now()-5000,['9100000000000000017']]})
    return entry.result
  },{workflow,anchor})
  assert.deepEqual(await checkCharges(),{clear:true})
  await existing.evaluate(()=>{
    document.querySelector('thead tr').cells[7].insertAdjacentHTML('beforebegin','<th>RH币</th>')
    document.querySelector('tbody tr').insertCell(7).innerText='1.0'
  })
  assert.deepEqual(await checkCharges(),{busy:true})
  await existing.evaluate(()=>document.querySelector('tbody tr').cells[7].innerText='0.00')
  assert.deepEqual(await checkCharges(),{clear:true})
  await existing.evaluate(()=>document.querySelector('tbody tr').cells[8].innerText='1')
  assert.deepEqual(await checkCharges(),{busy:true})
  console.log('PASS • failure must show zero points, RH coins and discounted amount')
  await existing.close()
  console.log('PASS • existing successful bill accepted only for same workflow, exact ID and start window')
  for(const reply of [{error:'余额不足'},{message:'返回失败，参数无效'},{taskId:9110000000000000001},{prompt_id:'old',data:{taskId:anchor}}]){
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

const {usedRetries}=await import('./Chrome扩展/recovery.js')
assert.deepEqual([{}, {retryOf:'old'}, {retryCount:2}, {retryCount:-1}, {retryCount:4}].map(usedRetries),[0,1,2,3,3])
