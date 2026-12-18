// Only inspect the visible first page in a newly opened, unfiltered bill tab.
// No API credentials, prompts, prices or unrelated task numbers leave the page.
export function billSnapshot(workflow,anchor,since){
  if(location.href!=='https://www.runninghub.cn/call-api/bill-task'||document.readyState!=='complete')return null
  const visible=node=>node.getClientRects().length&&getComputedStyle(node).visibility!=='hidden'
  const text=document.body.innerText
  if(!/^\d{15,24}$/.test(workflow)||!/^\d{15,24}$/.test(anchor)||!Number.isFinite(since)||
    /响应失败|加载失败|网络异常|重新加载|请求超时|暂无数据/.test(text)||
    [...document.querySelectorAll('[aria-busy=true],.ant-spin-spinning,[role=alert]')].some(visible)||
    !['全部状态','全部来源','请选择密钥','任务ID','发起时间','任务名称'].every(s=>text.includes(s)))return null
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
  let prev=Infinity,matched=false
  const ids=new Set()
  for(const row of rows){
    const cells=[...row.cells].map(c=>c.innerText.trim())
    const [id,stamp,,state]=cells
    if(!/^\d{15,24}$/.test(id)||ids.has(id)||!/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$/.test(stamp))return null
    ids.add(id)
    const time=Date.parse(stamp.replace(' ','T')+'+08:00')
    if(!Number.isFinite(time)||time>prev)return null
    prev=time
    if(time>=since-60000||/排队|运行中|生成中|等待中|处理中/.test(state))return {busy:true}
    if(id===anchor&&state==='成功'&&[...row.cells[2].querySelectorAll('a')].some(a=>
      visible(a)&&a.href.split(/[?#]/)[0]===location.origin+'/post/'+workflow))matched=true
  }
  return matched?{clear:true}:null
}

export const billUrl='https://www.runninghub.cn/call-api/bill-task'
export async function verifyBill(workflow,anchor,since,check){
  const tab=await chrome.tabs.create({url:billUrl,active:false})
  let doc
  try{
    const until=Date.now()+90000
    let first=0
    while(Date.now()<until){
      check()
      const current=await chrome.tabs.get(tab.id)
      if(current.active||current.discarded||current.url&&current.url!==billUrl)break
      if(current.status==='complete'&&current.url===billUrl){
        const [page]=await chrome.scripting.executeScript({target:{tabId:tab.id,frameIds:[0]},
          func:billSnapshot,args:[workflow,anchor,since]})
        if(!page?.documentId||doc&&doc!==page.documentId)break
        doc=page.documentId
        if(page.result?.busy)return false
        if(!page.result?.clear)first=0
        else if(!first)first=Date.now()
        else if(Date.now()-first>=2000)return true
      }
      await new Promise(ok=>setTimeout(ok,1000))
    }
    return false
  }finally{
    const current=await chrome.tabs.get(tab.id).catch(()=>null)
    if(current&&!current.active&&current.url===billUrl)await chrome.tabs.remove(tab.id).catch(()=>{})
  }
}
