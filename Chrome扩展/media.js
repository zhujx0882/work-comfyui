// References are local to one document. Never use a name from another tab as proof of availability.
export const mediaTypes={image:'图片',video:'视频',audio:'音频'}
export function validName(v){
  return typeof v==='string'&&v.trim()===v&&v.length>0&&v.length<=512&&
    !/[\\:?#\x00-\x1f]/.test(v)&&!v.split('/').some(k=>!k||k==='.'||k==='..')&&!/%(?:2e|2f|5c)/i.test(v)
}
export function parseMedia(raw){
  let data
  try{data=JSON.parse(raw||'{}')}catch{}
  if(!data||typeof data!=='object'||Array.isArray(data))throw Error('素材列表格式无法识别。')
  for(const kind of Object.keys(mediaTypes)){
    const items=data[kind+'s']??=[]
    if(!Array.isArray(items)||items.some(x=>!validName(typeof x==='string'?x:x?.filename)))throw Error('素材名称不符合相对路径格式。')
  }
  return data
}
export function collectMedia(nodes,kind){
  const names=new Set()
  for(const n of nodes)for(const f of n.fields){
    if(f.media===kind)for(const name of [f.value,...(f.choices||[])])if(validName(name))names.add(name)
    if(f.media==='list'){
      try{for(const entry of parseMedia(f.value)[kind+'s'])names.add(entry.filename??entry)}catch{}
    }
  }
  return [...names]
}
export function mediaValue(raw,kind,action,names,available){
  if(!Object.hasOwn(mediaTypes,kind)||!['append','replace','clear'].includes(action))throw Error('无法识别素材操作。')
  if(action==='clear')names=[]
  else if(!names.length||names.some(v=>!validName(v)||!available.includes(v)))throw Error('请选择本画布已有的素材。')
  const data=parseMedia(raw)
  const items=data[kind+'s']=action==='append'?data[kind+'s']:[]
  const known=new Set(items.map(e=>e.filename??e))
  for(const filename of new Set(names))if(!known.has(filename))items.push({filename})
  return JSON.stringify(data)
}

// Hash locally. Neither the file nor its client-side name leaves the panel.
export async function pngDigest(file){
  if(!file?.size||file.size>64*1024*1024)throw Error('请选取不超过 64 MiB 的 PNG 原图。')
  const data=await file.arrayBuffer()
  const bytes=new Uint8Array(data)
  if(bytes.length<57||![137,80,78,71,13,10,26,10].every((v,i)=>bytes[i]===v)||
      ![0,0,0,0,73,69,78,68,174,66,96,130].every((v,i)=>bytes[bytes.length-12+i]===v))
    throw Error('需要完整的 PNG 文件，请下载原图。')
  const hash=await crypto.subtle.digest('SHA-256',data)
  return Array.from(new Uint8Array(hash),b=>b.toString(16).padStart(2,'0')).join('')
}

// Only reuse a current reference from this document. A digest is not a
// remote asset handle and must never be used to manufacture a new one.
export function h3Reference(nodes,id,digest,allowMissing=false){
  const target=nodes.find(n=>n.id===id&&n.type==='MiniMaxH3EasyMediaLoader')
  const field=target?.fields.find(f=>f.name==='media_state'&&f.media==='list')
  if(!field||!/^[a-f0-9]{64}$/.test(digest))throw Error('无法核对目标媒体列表。')
  if(target.inputs.length)throw Error('媒体加载器仍有外部连线，请先核对并断开直连。')
  const data=parseMedia(field.value)
  if(data.images.length>1||data.videos.length||data.audios.length)
    throw Error('检测到多素材，请手动核对顺序和启用状态。')
  const entry=data.images[0]
  if(entry&&typeof entry!=='string'&&Object.keys(entry).some(k=>k!=='filename'))
    throw Error('图片含附加设置，请手动核对启用状态。')
  const matches=name=>name===digest+'.png'
  if(matches(entry?.filename??entry))return {matched:true}
  const source=nodes.find(n=>n.type==='LoadImage'&&n.fields.some(f=>
    f.media==='image'&&f.name==='image'&&matches(f.value)))
  if(!source&&allowMissing)return null
  if(!source)throw Error('原图与本页当前引用不匹配。请在目标页上传原图，重新读取后再核对。')
  const filename=source.fields.find(f=>f.name==='image').value
  data.images=[{filename}]
  return {matched:false,source:source.id,value:JSON.stringify(data)}
}
