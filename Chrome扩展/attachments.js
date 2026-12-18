// Local-only preparation for one planning request. Never persist File objects,
// original image bytes, file names or file paths in the request or storage.
const maxFiles=4
const maxText=60000
const secret=/(?:\bsk-[a-z0-9_-]{12,}|\bBearer\s+[a-z0-9._~-]{10,}|-----BEGIN [\w ]*PRIVATE KEY-----|(?:api[_ -]?key|access[_ -]?token|password|secret[_ -]?key)["']?\s*[:=]\s*["']?[^"'\s,}\]]{4,})/i

async function readPicture(file){
  if(file.size>10*1024*1024)throw Error('单张图片不能超过 10 MB。')
  const header=new Uint8Array(await file.slice(0,12).arrayBuffer())
  const sig=String.fromCharCode(...header)
  if(!sig.startsWith('\x89PNG\r\n\x1a\n')&&!sig.startsWith('\xff\xd8\xff')&&
     !(sig.startsWith('RIFF')&&sig.slice(8)==='WEBP'))
    throw Error('图片内容不是 PNG、JPEG 或 WebP。')
  // Re-encode pixels to omit EXIF and embedded ComfyUI prompt/workflow chunks.
  const bitmap=await createImageBitmap(file).catch(()=>null)
  if(!bitmap)throw Error('图片解码失败，请检查文件。')
  try{
    const scale=Math.min(1,2048/Math.max(bitmap.width,bitmap.height))
    const canvas=document.createElement('canvas')
    canvas.width=Math.max(1,Math.round(bitmap.width*scale))
    canvas.height=Math.max(1,Math.round(bitmap.height*scale))
    const ctx=canvas.getContext('2d')
    ctx.fillStyle='#fff'
    ctx.fillRect(0,0,canvas.width,canvas.height)
    ctx.drawImage(bitmap,0,0,canvas.width,canvas.height)
    const url=canvas.toDataURL('image/jpeg',0.92)
    if(!url.startsWith('data:image/jpeg;base64,'))throw Error('图片转换失败。')
    return {url,width:canvas.width,height:canvas.height}
  }finally{bitmap.close()}
}

async function readText(file,format){
  if(file.size>512*1024)throw Error('单个文本文件不能超过 512 KB。')
  const bytes=await file.arrayBuffer()
  let text
  try{text=new TextDecoder('utf-8',{fatal:true}).decode(bytes)}
  catch{throw Error('请使用 UTF-8 编码的文本文件。')}
  if(!text.trim()||/[\x00-\x08\x0e-\x1f]/.test(text))throw Error('文本为空或含有二进制数据。')
  if(secret.test(text))throw Error('附件疑似包含凭据，请删除敏感内容后再添加。')
  return {format,text}
}

export async function addFiles(existing,files){
  if(!files.length)throw Error('请选择本地图片或文本文件。')
  if(files.length+existing.length>maxFiles)throw Error('每次最多添加 4 个附件。')
  const next=[...existing]
  for(const file of files){
    const ext=file.name.split('.').pop().toLowerCase()
    let item
    if(['png','jpg','jpeg','webp'].includes(ext)||/^image\/(png|jpeg|webp)$/i.test(file.type))
      item=await readPicture(file)
    else if(['txt','md','json','log','csv'].includes(ext))item=await readText(file,ext)
    else throw Error('请选择 PNG、JPG、WebP、TXT、MD、JSON、LOG 或 CSV 文件。')
    next.push({...item,name:file.name})
    if(next.reduce((n,a)=>n+(a.text?.length||0),0)>maxText)throw Error('附件文字合计不能超过 6 万字符，请拆分文件。')
    if(next.reduce((n,a)=>n+(a.url?.length||0),0)>12*1024*1024)throw Error('处理后图片过大，请减少图片数量或缩小尺寸。')
  }
  return next
}

export function attachedData(items){
  return items.map(({format,text,width,height},i)=>text?
    {index:i+1,format,text}:{index:i+1,format:'image',width,height})
}
