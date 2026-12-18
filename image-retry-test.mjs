// Isolated first-shot image with a verified character still from another workflow.
import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
import {billUrl} from './Chrome扩展/billing.js'
const {c,a,p,id,png,errors}=await fixture({hostedImage:true})
const previous='2111111111111111111',anchor='9222222222222222222'
const day=new Date(Date.now()+8*3600000).toISOString().slice(0,10)
const stamp=new Date(Date.now()+8*3600000-20000).toISOString().slice(0,19).replace('T',' ')
let mode,bills
try{
  await a.route('**/view?*',r=>r.fulfill({contentType:'image/png',body:png()}))
  await c.route(billUrl,async r=>{
    ++bills
    if(mode==='offline'&&bills<=3)return r.fulfill({contentType:'text/html; charset=utf-8',body:'响应失败，请稍后重试'})
    if(mode==='late')await a.evaluate(()=>window.app.api.dispatchEvent(new CustomEvent('execution_start',{detail:{prompt_id:'9444444444444444444'}})))
    const workflow=mode==='wrong'?'2111111111111111112':previous
    const extra=mode==='new'?'<tr><td>9333333333333333333</td><td>'+stamp+'</td><td>Board</td><td>运行中</td></tr>':''
    return r.fulfill({contentType:'text/html; charset=utf-8',body:'<input placeholder="日期范围" value="'+stamp.slice(0,10)+'"><input placeholder="日期范围" value="'+day+'"><input placeholder="输入任务 ID 或任务名称">全部状态 全部来源 请选择密钥 任务ID 发起时间 任务名称 共 '+(extra?2:1)+' 条记录<table><tbody>'+extra+'<tr><td>'+anchor+'</td><td>'+stamp+'</td><td><a href="/post/'+workflow+'">Cast</a></td><td>成功</td></tr></tbody></table>'})
  })
  await a.evaluate(({anchor,stamp})=>{
    document.body.innerHTML='<div class="workflow-title"><div class="title"><div class="show"><p>Board</p></div></div></div>任务列表<div class="history-list"><div class="history-item"><p class="history-name__title">Cast</p><p class="history-create-time">'+stamp+'</p><div class="history-id">taskid: '+anchor+'</div>运行时长: 00:16 下载</div></div>'
    const success=window.app.queuePrompt
    window.app.queuePrompt=async()=>{if(!window.calls){window.calls++;return undefined}return success()}
  },{anchor,stamp})
  await p.goto('chrome-extension://'+id+'/studio.html')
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
    const defer=window.setTimeout
    window.setTimeout=(f,ms,...args)=>defer(f,[30000,250,1800].includes(ms)?20:ms,...args)
  })
  for(mode of ['offline','wrong','new','late']){
    bills=0
    await a.evaluate(()=>window.calls=0)
    const result=await p.evaluate(async ({anchor,previous})=>{
      const {scan,imageStage}=await import('./engine.js')
      const {handoffKey,dispatch}=await import('./bridge.js')
      const {pending,archive,retryBasis}=await import('./recovery.js')
      const t=(await scan()).live.find(t=>t.url.startsWith('https://www.'))
      t.embedded=true
      const shot={index:1,total:12},project='fixture'
      const from=handoffKey(t),to='handoff:https://www.runninghub.cn/workflow/3333333333333333333'
      const upstream=[anchor],log={kind:'image',project,task:anchor,id:'cast',shot:{...shot,standard:true},
        from:'handoff:https://www.runninghub.cn/workflow/'+previous,time:Date.now()-20000,result:'已核实 PNG'}
      await chrome.storage.local.set({studioLog:[log]})
      const page={items:[{id:anchor,named:true,stamp:'ok',phase:'结果可下载'}]}
      if(await retryBasis({project:'other',shot,time:Date.now()},page,upstream))throw Error('foreign project accepted')
      const logs=[],now=Date.now
      let reserved=0,offset=0
      Date.now=()=>now()+offset
      try{
        const result=await imageStage({kind:'image',t,focus:'10'},{from,to,project,shot},{
          check(){},signal:AbortSignal.timeout(20000),confirmReceipt:async()=>true,upstream,
          reserveRetry:async(r,n)=>{if(r.kind!=='image'||n!==++reserved)throw Error('bad reservation')},
          status:m=>{logs.push(m);if(m.includes('秒后核对账单'))offset+=121000}
        })
        return {size:result.file.size,task:result.record.task,reserved,logs}
      }catch(e){return {error:e.message,logs,reserved}}
      finally{
        Date.now=now
        const state=await dispatch(t,{task:'status'})
        if(state.waiting)await dispatch(t,{task:'release',ticket:state.ticket})
        const rec=await pending()
        if(rec)await archive(rec,'模拟测试清理')
      }
    },{anchor,previous})
    assert.ok(result.logs.some(m=>/1[12]\d 秒后核对账单/.test(m)),JSON.stringify(result))
    if(mode==='offline'){
      assert.ok(result.size>0&&result.task==='9000000000000000002',JSON.stringify(result))
      assert.equal(bills,4)
      assert.equal(result.reserved,1)
      assert.ok(result.logs.some(m=>m.includes('30 秒后继续核对')))
    }else{
      assert.match(result.error,mode==='late'?/出现回执/:/账单有新任务/,JSON.stringify(result))
      assert.equal(result.reserved,0)
    }
    assert.equal(await a.evaluate(()=>window.calls),1+result.reserved)
    console.log('PASS • first still with cross-workflow verified portrait,',mode,'reservations',result.reserved)
  }
  assert.deepEqual(errors,[])
}finally{await c.close()}
