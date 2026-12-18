import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'

const {b,c,p,id,errors}=await fixture()
try{
 await p.goto('chrome-extension://'+id+'/studio.html')
 await b.evaluate(()=>{
  document.body.innerHTML='<div class="workflow-title"><div class="title"><div class="show"><p>Video</p></div></div></div>'+
   '<div class="workflow-result-wrap">任务列表<div class="list-wrap"></div></div>'
  window.app.graph._nodes.find(n=>n.id===5).widgets[0].value=JSON.stringify({images:[{filename:'example.png'}]})
  window.app.queuePrompt=async()=>{
   const prompt_id='910000000000000000'+(++window.calls)
   document.querySelector('.list-wrap').insertAdjacentHTML('beforeend',
    '<div class="rh-task-item"><p class="history-name__title">Video</p>'+
    '<div class="rh-task-id">taskid: '+prompt_id+'</div><div class="rh-task-status">生成中 01:02</div></div>')
   window.app.api.dispatchEvent(new CustomEvent('execution_success',{detail:{prompt_id}}))
   return true
  }
 })
 const exercise=accept=>p.evaluate(async accept=>{
  const {scan,submit}=await import('./engine.js')
  const {handoffKey}=await import('./bridge.js')
  const {archive,findCards,pending}=await import('./recovery.js')
  const t=(await scan()).live.find(x=>x.url.endsWith('/video'))
  t.embedded=true
  const to=handoffKey(t),prompts=[]
  const options={check(){},status(){},confirmReceipt:async(card,record)=>{
   prompts.push([card.id,card.live,(await findCards(record)).map(x=>x.id),
    (await findCards({...record,id:'unrelated'})).length,(await findCards({...record,time:Date.now()-1300000})).length])
   return accept
  }}
  try{
   const {record}=await submit({t,kind:'video'},{to,from:to,project:'mock'},{videoSave:'8'},null,options)
   await archive(record,'视频完成')
   return {prompts,task:record.task}
  }catch(e){return {prompts,error:e.message,task:(await pending())?.task}}
 },accept)
 const yes=await exercise(true)
 const task='9100000000000000001'
 assert.deepEqual(yes,{prompts:[[task,true,[task],0,0]],task})
 const no=await exercise(false)
 assert.match(no.error,/未确认回执/)
 assert.equal(no.task,undefined)
 const second='9100000000000000002'
 assert.deepEqual(no.prompts,[[second,true,[second],0,0]])
 assert.equal(await b.evaluate(()=>window.calls),2)
 assert.deepEqual(errors,[])
 console.log('PASS • live cards need original watched tab, recent submission, unique event and confirmation, no retry on cancellation')
}finally{await c.close()}
