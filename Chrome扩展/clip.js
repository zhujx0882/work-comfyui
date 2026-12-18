// Fetch only the one completed file belonging to this workflow and receipt.
// Never click download, replay a queue request, or save media addresses.
import {checkPage,dispatch,handoffKey} from './bridge.js'

const origin='https://rh-images-tos.xiaoyaoyou.com'

// Runs in the top document's isolated world. The editor lives in a subframe.
function taskMedia(page,id,png){
  if(location.href!==page||!/^\/workflow\/[\w-]+\/?$/.test(location.pathname))return null
  const visible=e=>e.getClientRects().length>0
  const cards=[...document.querySelectorAll('.history-item')].filter(el=>visible(el)&&
    [...el.querySelectorAll('.history-id')].some(x=>visible(x)&&x.innerText.trim().match(/^task\s*id\s*[:：]\s*(\d{15,24})$/i)?.[1]===id))
  if(cards.length>1)return false
  if(!cards.length)return null
  const card=cards[0],text=card.innerText
  if((text.match(/task\s*id\s*[:：]/ig)||[]).length!==1||!/运行时长/.test(text)||!text.includes('下载')||
     /任务失败|已取消|已中断|生成中|排队中/.test(text))return null
  if(png){
    const images=[...card.querySelectorAll('img.history-medium')].filter(visible)
    if(images.length>1||card.querySelector('.rh-video-cover'))return false
    return images[0]?.src||null
  }
  const covers=[...card.querySelectorAll('.rh-video-cover')].filter(visible)
  if(covers.length!==1)return null
  const imgs=[...covers[0].querySelectorAll('img')].filter(e=>visible(e)&&e.src.startsWith('https://'))
  return imgs.length===1?imgs[0].src:null
}

export function mediaURL(src){
  if(typeof src!=='string'||src.length>1024)return null
  const path=src.slice(origin.length).split('?')[0]
  if(!src.startsWith(origin+'/')||!/^\/(?:[\w-]+\/){1,6}[\w.-]+\.mp4$/i.test(path))return null
  if(!/^\?x-tos-process=video\/snapshot,t_0,f_jpg,w_\d{1,4}$/.test(src.slice(origin.length+path.length)))return null
  return origin+path
}
export function pngURL(src){
  if(typeof src!=='string'||src.length>1024||!src.startsWith(origin+'/'))return null
  return /^\/(?:[\w-]+\/){1,6}[\w.-]+\.png$/i.test(src.slice(origin.length))?src:null
}
async function source(t,id,png){
  if(!/^\d{15,24}$/.test(id))return null
  await checkPage(t)
  const [result]=await chrome.scripting.executeScript({target:{tabId:t.tabId,frameIds:[0]},func:taskMedia,args:[t.url,id,png]})
  if(result?.result===false)return {ambiguous:true}
  const url=png?pngURL(result?.result):mediaURL(result?.result)
  return url&&result.documentId?{url,doc:result.documentId}:null
}
// An editor can display a stale live timer well after the platform
// completes. Check the exact same hosted workflow, never a similar name.
async function locate(t,id,png){
  const own=await source(t,id,png)
  if(own)return own.ambiguous?null:{t,card:own}
  const key=handoffKey(t)
  if(!key||!t.embedded)return null
  const tabs=await chrome.tabs.query({url:['https://*.runninghub.cn/workflow/*','https://*.runninghub.ai/workflow/*']})
  let found
  for(const p of tabs){
    if(!p.url||p.id===t.tabId||p.discarded||handoffKey(p)!==key)continue
    const peer={tabId:p.id,url:p.url}
    const card=await source(peer,id,png).catch(()=>null)
    if(!card)continue
    if(card.ambiguous||found&&found.card.url!==card.url)return null
    found={t:peer,card}
  }
  return found
}
async function fromCard(original,id,signal,status,png=false){
  const limit=(png?18:128)*1024*1024
  const found=await locate(original,id,png)
  if(!found)return null
  const {t,card}=found
  if(t.tabId!==original.tabId)status('原页结果滞后，正在从同工作流其他页取回任务 '+id)
  const controller=new AbortController()
  const abort=()=>controller.abort()
  signal?.throwIfAborted()
  signal?.addEventListener('abort',abort,{once:true})
  const timer=setTimeout(abort,45000)
  let file
  try{
    const res=await fetch(card.url,{signal:controller.signal,redirect:'error',credentials:'omit',
      referrerPolicy:'no-referrer',cache:'no-store'})
    if(res.status!==200||!res.body||res.url!==card.url)return null
    const length=Number(res.headers.get('content-length'))
    if(length>limit)return null
    const reader=res.body.getReader(),parts=[]
    let size=0
    while(true){
      const {done,value}=await reader.read()
      if(done)break
      size+=value.byteLength
      if(size>limit)return null
      parts.push(value)
    }
    if(!size||length&&length!==size)return null
    file=new File(parts,'RunningHub-'+id+(png?'.png':'.mp4'),{type:png?'image/png':'video/mp4'})
    if(png){
      const bytes=new Uint8Array(await file.slice(0,8).arrayBuffer())
      if(![137,80,78,71,13,10,26,10].every((v,i)=>bytes[i]===v))return null
    }else if(await file.slice(4,8).text()!=='ftyp')return null
  }catch{
    signal?.throwIfAborted()
    return null
  }finally{
    clearTimeout(timer)
    signal?.removeEventListener('abort',abort)
    controller.abort()
  }
  const after=await source(t,id,png)
  if(after?.doc!==card.doc||after.url!==card.url)throw Error('读取期间任务卡或文件已变化，未采用结果。')
  return file
}
async function sameJob(t,done){
  const s=await dispatch(t,{task:'status'})
  if(!s.confirmed||s.ticket!==done.ticket||s.id!==done.id||s.waiting||s.active||s.phase!=='执行完成')
    throw Error('原页回执已变化，未采用结果。')
}
// One temporary page per stalled retrieval. Never refresh the document
// holding the receipt, and relinquish the new page if the user visits it.
export async function resultPage(t){
  const url=handoffKey(t).replace(/^handoff:/,'')
  if(!t.embedded||!/^https:\/\/www\.runninghub\.cn\/workflow\/\d{15,24}$/.test(url))return
  await checkPage(t)
  const original=await chrome.tabs.get(t.tabId)
  const tab=await chrome.tabs.create({url,windowId:original.windowId,active:false})
  let touched=false,expanded=false
  const activate=info=>{if(info.tabId===tab.id)touched=true}
  const changed=(id,change)=>{if(id===tab.id&&change.url&&change.url!==url)touched=true}
  chrome.tabs.onActivated.addListener(activate)
  chrome.tabs.onUpdated.addListener(changed)
  async function owned(){
    const now=await chrome.tabs.get(tab.id).catch(()=>null)
    return !touched&&now&&!now.active&&!now.pinned&&now.url===url&&now.windowId===original.windowId
  }
  return {
    async reveal(){
      if(expanded||!await owned())return
      const [state]=await chrome.scripting.executeScript({target:{tabId:tab.id,frameIds:[0]},args:[url],func:page=>{
        if(location.href!==page)return false
        const labels=[...document.querySelectorAll('.hide-btn .hide-btn-text')].filter(e=>e.innerText.trim()==='任务列表')
        const title=document.querySelector('.result-title')
        if(labels.length!==1||!title?.getClientRects().length||!labels[0].getClientRects().length)return false
        if(title.getBoundingClientRect().left>=innerWidth)labels[0].click()
        return true
      }})
      expanded=!!state?.result
    },
    async close(){
      try{if(await owned())await chrome.tabs.remove(tab.id)}
      finally{chrome.tabs.onActivated.removeListener(activate);chrome.tabs.onUpdated.removeListener(changed)}
    }
  }
}

// Never use the preview as proof. The caller must still compare the
// original PNG dimensions and the exact execution graph with the receipt.
export async function imageFromCard(t,done,signal,status){
  await sameJob(t,done)
  const file=await fromCard(t,done.id,signal,status,true)
  if(file)await sameJob(t,done)
  return file
}
export function delay(ms,signal){
  signal?.throwIfAborted()
  return new Promise((resolve,reject)=>{
    function abort(){clearTimeout(timer);reject(signal.reason)}
    const timer=setTimeout(()=>{signal?.removeEventListener('abort',abort);resolve()},ms)
    signal?.addEventListener('abort',abort,{once:true})
  })
}

// Keep retrying only a read of an already confirmed result while the same
// batch is open. A manual recovery outside the batch has a finite wait.
export async function videoFile(t,done,node,{signal,status=()=>{},check=()=>{},continuous=false}={}){
  if(!done?.confirmed||!done.ticket||!done.id||done.phase!=='执行完成')throw Error('缺少视频完成回执。')
  for(let attempt=0;;attempt++){
    check()
    await sameJob(t,done)
    const file=await fromCard(t,done.id,signal,status)
    check()
    if(file){
      await sameJob(t,done)
      return file
    }
    const result=await dispatch(t,{task:'clip',ticket:done.ticket,id:done.id,node})
    check()
    if(result.encoded){
      const type=result.webm?'video/webm':'video/mp4'
      return new File([Uint8Array.from(atob(result.encoded),c=>c.charCodeAt(0))],result.webm?'clip.webm':'clip.mp4',{type})
    }
    if(!result.retryClip||!continuous&&attempt>=1)throw Error(result.notice||'视频读取失败，请按原任务号导入，勿重做。')
    const seconds=[2,5,10,20][attempt]||30
    status('视频已生成，'+seconds+' 秒后第 '+(attempt+1)+' 次取回重试。不会重新生成。')
    await delay(seconds*1000,signal)
  }
}
