// Only a newly opened, unfiltered first page may prove absence. A known
// completed ID can also be corroborated by a visible matching receipt.
// No API credentials, prompts, prices or unrelated task numbers leave the page.
export function billSnapshot(workflow,anchor,since,failed=[],expected=null,anchorWorkflow=workflow){
  if(location.href!=='https://www.runninghub.cn/call-api/bill-task'||document.readyState!=='complete')return null
  const visible=node=>node.getClientRects().length&&getComputedStyle(node).visibility!=='hidden'
  const text=document.body.innerText
  if(/响应失败|返回失败|请求失败|加载失败|网络异常|请求超时|Failed to fetch/i.test(text))return {unavailable:true}
  if(!/^\d{15,24}$/.test(workflow)||!/^\d{15,24}$/.test(anchor)||!Number.isFinite(since)||
    /响应失败|返回失败|请求失败|加载失败|网络异常|重新加载|请求超时|暂无数据/.test(text)||
    [...document.querySelectorAll('[aria-busy=true],.ant-spin-spinning,[role=alert]')].some(visible)||
    !['全部状态','全部来源','请选择密钥','任务ID','发起时间','任务名称'].every(s=>text.includes(s)))return null
  if(expected?.completed){
    if(anchor!==expected.id)return {busy:true}
    const rows=[...document.querySelectorAll('table tbody tr')].filter(row=>visible(row)&&
      row.cells[0]?.innerText.trim()===anchor)
    if(rows.length!==1)return rows.length?{busy:true}:null
    const [,stamp,title,state]=rows[0].cells
    const links=[...title?.querySelectorAll('a')||[]].filter(visible)
    const time=stamp?.innerText.trim()||''
    const started=Date.parse(time.replace(' ','T')+'+08:00')
    if(!/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$/.test(time)||!Number.isFinite(started)||
       started<since-60000||started>Math.min(since+120000,Date.now()+60000)||
       links.length!==1||links[0].href.split(/[?#]/)[0]!==location.origin+'/post/'+workflow||
       state?.innerText.trim()!=='成功')return {busy:true}
    return {clear:true}
  }
  const inputs=[...document.querySelectorAll('input')].filter(visible)
  const query=inputs.filter(el=>el.placeholder==='输入任务 ID 或任务名称')
  const dates=inputs.filter(el=>el.placeholder==='日期范围').map(el=>el.value)
  const day=ms=>new Date(ms+8*3600000).toISOString().slice(0,10)
  if(query.length!==1||query[0].value||dates.length!==2||dates.some(s=>!/^\d{4}-\d\d-\d\d$/.test(s))||
     dates[0]>day(since)||dates[1]<day(Date.now()))return null
  const tables=[...document.querySelectorAll('table')].filter(el=>visible(el)&&el.querySelector('tbody tr td'))
  if(tables.length!==1)return null
  const rows=[...tables[0].querySelectorAll('tbody tr')].filter(r=>visible(r)&&r.innerText.trim())
  const count=Number(text.match(/共\s*(\d+)\s*条记录/)?.[1])
  const size=Number(text.match(/(\d+)\s*条\s*\/\s*页/)?.[1])
  // A complete small ledger is also safe without a pagination control.
  if(!rows.length||!count||rows.length!==count&&(!size||rows.length!==size||count<size||
    ![...document.querySelectorAll('button[disabled],li[aria-disabled=true]')].some(b=>visible(b)&&
      [b.title,b.getAttribute('aria-label'),b.parentElement?.title].includes('上一页'))))return null
  // Only explicitly identified, uncharged failures can be excluded.
  const outstanding=new Set(failed)
  let amountColumn=7
  if(failed.length){
    const headers=[...document.querySelectorAll('thead th')].filter(visible).map(c=>c.innerText.trim())
    if(headers[7]==='RH币')amountColumn=8
    if(headers[6]!=='积分'||!/^优惠后金额/.test(headers[amountColumn])||outstanding.size!==failed.length)return {busy:true}
  }
  let prev=Infinity,matched=false,found=false
  const ids=new Set()
  for(const row of rows){
    const cells=[...row.cells].map(c=>c.innerText.trim())
    const [id,stamp,,state]=cells
    if(!/^\d{15,24}$/.test(id)||ids.has(id)||!/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$/.test(stamp))return null
    ids.add(id)
    const time=Date.parse(stamp.replace(' ','T')+'+08:00')
    if(!Number.isFinite(time)||time>prev)return null
    prev=time
    const sameWorkflow=[...row.cells[2].querySelectorAll('a')].some(a=>
      visible(a)&&a.href.split(/[?#]/)[0]===location.origin+'/post/'+workflow)
    if(expected&&id===expected.id){
      if(!sameWorkflow||time<expected.time-60000||time>Date.now()+60000||
         !/^(成功|失败|运行中|排队中|执行中|生成中|等待中|处理中)$/.test(state))return {busy:true}
      found=true
      continue
    }
    if(outstanding.delete(id)){
      const zero=v=>/^[¥￥]?\s*0(?:\.0+)?(?:元|积分)?$/.test(v)
      if(!sameWorkflow||time<since-60000||!/^(?:任务|生成|运行|执行)?失败$/.test(state)||
         !zero(cells[6])||!zero(cells[amountColumn])||amountColumn===8&&!zero(cells[7]))return {busy:true}
      continue
    }
    // Only the exact pre-existing, verified project output may precede a
    // fast handoff by less than a minute. New or in-flight rows still block.
    if(id===anchor){
      const links=[...row.cells[2].querySelectorAll('a')].filter(visible)
      if(state!=='成功'||time>since||!/^\d{15,24}$/.test(anchorWorkflow)||
         links.length!==1||links[0].href.split(/[?#]/)[0]!==location.origin+'/post/'+anchorWorkflow)return {busy:true}
      matched=true
      continue
    }
    if(time>=since-60000||/排队|运行中|生成中|等待中|处理中/.test(state))return {busy:true}
  }
  if(outstanding.size||expected&&!found)return {busy:true}
  return matched?{clear:true}:null
}

export const billUrl='https://www.runninghub.cn/call-api/bill-task'
export async function verifyBill(workflow,anchor,since,check,status,failed=[],anchorWorkflow=workflow,signal){
  for(let n=1;n<=3;n++){
    check()
    const result=await readNewBill(workflow,anchor,since,check,failed,null,90000,anchorWorkflow)
    if(result!==null)return result
    if(n<3){
      status('账单暂不可读，准备第 '+(n+1)+' / 3 次查询。尚未补发。')
      for(let step=0;step<8*n;step++){
        check()
        await new Promise(ok=>setTimeout(ok,250))
      }
    }
  }
  if(signal)return null
  throw Error('账单连续三次不可读，未补发。请保留原页及待核对记录。')
}
// A bill can corroborate a single event even when the editor's list is stale.
// This positive check is separate from authorization to submit again.
export async function matchBill(workflow,anchor,since,check,failed,id,time,anchorWorkflow=workflow){
  return await readNewBill(workflow,anchor,since,check,failed,{id,time},25000,anchorWorkflow)===true
}
// A terminal check is positive evidence for exactly one known task. It
// never authorizes generation or treats an absent row as a failed request.
export async function completedBill(workflow,id,since,check){
  const expected={id,completed:true}
  for(const tab of await chrome.tabs.query({url:billUrl})){
    if(tab.discarded||tab.status!=='complete')continue
    check()
    const [row]=await chrome.scripting.executeScript({target:{tabId:tab.id,frameIds:[0]},
      func:billSnapshot,args:[workflow,id,since,[],expected]}).catch(()=>[])
    if(row?.result?.clear)return true
    if(row?.result?.busy)break
  }
  return await readNewBill(workflow,id,since,check,[],expected,30000)===true
}
async function readNewBill(workflow,anchor,since,check,failed,expected=null,timeout=90000,anchorWorkflow=workflow){
  const tab=await chrome.tabs.create({url:billUrl,active:false})
  let doc
  try{
    const until=Date.now()+timeout
    let first=0
    while(Date.now()<until){
      check()
      const current=await chrome.tabs.get(tab.id)
      if(current.active||current.discarded||current.url&&current.url!==billUrl&&current.url!=='about:blank')return false
      if(current.status==='complete'&&current.url===billUrl){
        const [page]=await chrome.scripting.executeScript({target:{tabId:tab.id,frameIds:[0]},
          func:billSnapshot,args:[workflow,anchor,since,failed,expected,anchorWorkflow]})
        if(!page?.documentId||doc&&doc!==page.documentId)return false
        doc=page.documentId
        if(page.result?.busy)return false
        if(page.result?.unavailable)return null
        if(!page.result?.clear)first=0
        else if(!first)first=Date.now()
        else if(Date.now()-first>=2000)return true
      }
      await new Promise(ok=>setTimeout(ok,1000))
    }
    return null
  }finally{
    const current=await chrome.tabs.get(tab.id).catch(()=>null)
    if(current&&!current.active&&current.url===billUrl)await chrome.tabs.remove(tab.id).catch(()=>{})
  }
}
