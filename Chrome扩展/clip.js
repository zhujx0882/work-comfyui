// Fetch only the one completed video belonging to this workflow and receipt.
// Never click download, replay a queue request, or save media addresses.
import {checkPage,dispatch,handoffKey} from './bridge.js'

const origin='https://rh-images-tos.xiaoyaoyou.com'
const limit=128*1024*1024

// Runs in the top document's isolated world. The editor lives in a subframe.
function taskVideo(page,id){
  if(location.href!==page||!/^\/workflow\/[\w-]+\/?$/.test(location.pathname))return null
  const visible=e=>e.getClientRects().length>0
  const cards=[...document.querySelectorAll('.history-item')].filter(el=>visible(el)&&
    [...el.querySelectorAll('.history-id')].some(x=>visible(x)&&x.innerText.trim().match(/^task\s*id\s*[:：]\s*(\d{15,24})$/i)?.[1]===id))
  if(cards.length>1)return false
  if(!cards.length)return null
  const card=cards[0],text=card.innerText
  if((text.match(/task\s*id\s*[:：]/ig)||[]).length!==1||!/运行时长/.test(text)||!text.includes('下载')||
     /任务失败|已取消|已中断|生成中|排队中/.test(text))return null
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
async function source(t,id){
  if(!/^\d{15,24}$/.test(id))return null
  await checkPage(t)
  const [result]=await chrome.scripting.executeScript({target:{tabId:t.tabId,frameIds:[0]},func:taskVideo,args:[t.url,id]})
  if(result?.result===false)return {ambiguous:true}
  const url=mediaURL(result?.result)
  return url&&result.documentId?{url,doc:result.documentId}:null
}
// An editor can display a stale live timer well after the platform
// completes. Check the exact same hosted workflow, never a similar name.
async function locate(t,id){
  const own=await source(t,id)
  if(own)return own.ambiguous?null:{t,card:own}
  const key=handoffKey(t)
  if(!key||!t.embedded)return null
  const tabs=await chrome.tabs.query({url:['https://*.runninghub.cn/workflow/*','https://*.runninghub.ai/workflow/*']})
  let found
  for(const p of tabs){
    if(!p.url||p.id===t.tabId||p.discarded||handoffKey(p)!==key)continue
    const peer={tabId:p.id,url:p.url}
    const card=await source(peer,id).catch(()=>null)
    if(!card)continue
    if(card.ambiguous||found&&found.card.url!==card.url)return null
    found={t:peer,card}
  }
  return found
}
async function fromCard(original,id,signal,status){
  const found=await locate(original,id)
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
    file=new File(parts,'RunningHub-'+id+'.mp4',{type:'video/mp4'})
    if(await file.slice(4,8).text()!=='ftyp')return null
  }catch{
    signal?.throwIfAborted()
    return null
  }finally{
    clearTimeout(timer)
    signal?.removeEventListener('abort',abort)
    controller.abort()
  }
  const after=await source(t,id)
  if(after?.doc!==card.doc||after.url!==card.url)throw Error('读取期间任务卡或视频已变化，未采用短片。')
  return file
}
async function sameJob(t,done){
  const s=await dispatch(t,{task:'status'})
  if(!s.confirmed||s.ticket!==done.ticket||s.id!==done.id||s.waiting||s.active||s.phase!=='执行完成')
    throw Error('原页回执已变化，未采用短片。')
}
function delay(ms,signal){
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
