import {pngDigest,h3Reference,parseMedia} from './media.js'

const fail=message=>{throw Error(message)}
const field=(n,name)=>n.fields.find(f=>f.name===name)
const only=(nodes,type)=>{
  const matches=nodes.filter(n=>n.type===type)
  if(matches.length!==1)fail('需要唯一的 '+type+' 节点。')
  return matches[0]
}

// No task names, timestamps or previews are accepted as proof of the original.
export async function checkOriginal(file,image){
  const digest=await pngDigest(file)
  const data=new Uint8Array(await file.arrayBuffer()),view=new DataView(data.buffer)
  const bad=()=>fail('原图的尺寸或执行图与本次单图请求不一致。')
  if(view.getUint32(16)!==image.width||view.getUint32(20)!==image.height)bad()
  let output
  for(let i=8;i+12<=data.length;){
    const size=view.getUint32(i),end=i+12+size
    if(end>data.length)bad()
    if(view.getUint32(i+4)===0x74455874&&size>=7&&
        [112,114,111,109,112,116,0].every((b,k)=>data[i+8+k]===b)){
      if(output||size>4*1024*1024)bad()
      try{output=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(data.subarray(i+15,end-4)))}catch{bad()}
    }
    i=end
  }
  if(!output||typeof output!=='object'||Array.isArray(output))bad()
  const canonical=Object.keys(output).sort().map(k=>[k,output[k]?.class_type,
    Object.entries(output[k]?.inputs||{}).sort(([a],[b])=>a<b?-1:a>b?1:0)])
  const proof=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify(canonical))))).join('-')
  if(proof!==image.proof)bad()
  return digest
}

export function pairFor(targets){
  if(targets.length!==2||targets.some(t=>t.file))return null
  const video=targets.filter(t=>t.snap.nodes.some(n=>n.type==='MiniMaxH3Easy'))
  if(video.length!==1)return null
  const source=targets.find(t=>t!==video[0])
  return source.snap.nodes.some(n=>n.type==='SaveImage')?{source,video:video[0]}:null
}

export function videoPlan(nodes,plannedSeconds){
  const gen=only(nodes,'MiniMaxH3Easy'),media=only(nodes,'MiniMaxH3EasyMediaLoader')
  const load=only(nodes,'LoadImage'),save=only(nodes,'SaveVideo')
  const upload=field(load,'image')
  if(!upload?.drop||nodes.some(n=>n.inputs.some(i=>i.from===load.id)))
    fail('视频页需要一个支持上传且未连线的 LoadImage 中转节点。')
  if(media.inputs.length||!gen.inputs.some(i=>i.name==='media'&&i.from===media.id&&i.slot===0))
    fail('请断开媒体加载器的图片直连，并检查它与 H3 的连线。')
  const list=field(media,'media_state')
  if(!list||list.media!=='list')fail('无法读取媒体列表。')
  const {images,audios,videos}=parseMedia(list.value)
  if(images.length>1||audios.length||videos.length||images.some(x=>typeof x==='object'&&Object.keys(x).some(k=>k!=='filename')))
    fail('仅支持没有附加设置的单张参考图。')
  // Before a confirmed long plan writes its first shot, the old draft may
  // still hold a whole-film duration. All queue-time checks use live values.
  const current=Number(field(gen,'seconds')?.value)
  const seconds=current>10&&Number.isInteger(plannedSeconds)?plannedSeconds:current,resolution=field(gen,'resolution')?.value
  if(!Number.isFinite(seconds)||seconds<1||seconds>10||!['480P','720P'].includes(resolution))
    fail('请先设置 480P 或 720P，时长 1 至 10 秒。')
  return {media:media.id,load:load.id,save:save.id,seconds,resolution,old:upload.value,raw:list.value}
}

// Each stage has exactly one dispatch. Poll for evidence only, never queue again.
export async function waitForTask(initial,status,report,check,timeout=20*60*1000,delay=1800){
  const until=Date.now()+timeout
  let s=initial
  while(true){
    check()
    if(!initial.ticket||s.ticket!==initial.ticket)fail('任务跟踪已变化，请先核对网页。')
    report(s)
    if(s.confirmed&&s.id&&!s.active&&!s.waiting){
      if(s.phase!=='执行完成')fail(s.phase||'平台没有确认任务成功。')
      return s
    }
    if(!s.confirmed&&!s.sending&&s.waiting&&!s.trackingCard&&Date.now()>until-timeout+45000)
      fail(s.candidates?.length?'原页收到执行事件，但无法确认归属。请从账单核对编号后读取原页回执，勿重复提交。':
        (s.phase||'未取得确定的任务编号')+' 未收到本次执行事件。请先查账单，勿重复提交。')
    if(Date.now()>=until)fail('等待超时，任务可能仍在平台运行。')
    await new Promise(resolve=>setTimeout(resolve,delay))
    check()
    s=await status()
  }
}

export async function transferOriginal({digest,encoded,video,plan,read,upload,write,check}){
  const getRef=nodes=>{
    return h3Reference(nodes,plan.media,digest,true)
  }
  check()
  let snap=await read()
  let ref=getRef(snap.nodes)
  if(!ref){
    check()
    const filename=digest+'.png'
    const response=await upload({id:plan.load,name:'image',old:plan.old,filename,mime:'image/png',encoded})
    if(response.value!==filename)fail('上传返回的文件名与 PNG 摘要不同，请核对网页，勿重复上传。')
    snap=await read(filename)
    ref=getRef(snap.nodes)
    if(!ref)fail('无法核实上传的原图，已停止。')
  }
  video.snap=snap
  check()
  if(!ref.matched)await write({id:plan.media,name:'media_state',old:plan.raw,value:ref.value})
  const after=await read()
  if(!getRef(after.nodes)?.matched)fail('媒体列表回读不一致，未提交视频。')
  video.snap=after
}
