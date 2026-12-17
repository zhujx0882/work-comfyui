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
