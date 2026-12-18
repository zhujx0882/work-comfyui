// The H3 handoff accepts a single PNG. Keep identity text separate from the
// choice of the actual starting image. Never imply simultaneous conditioning.
export function defaultMode(idea){
  if(/混合模式|混合拍摄/.test(idea))return 'mixed'
  if(/连续拍摄|一镜到底|尾帧续拍|不要分镜/.test(idea))return 'continuous'
  if(!/不同人物|不同角色|更换人物|更换角色|无人出镜|无人场景|不要人物|不含人物|无人物|不需要人物/.test(idea)&&
    /人物一致|同一(?:个|位)?(?:人|角色|演员|模特)|人物|角色一致|固定角色|女主|男主|女孩|男孩|女子|男子|少女|少年|女演员|男演员|小姑娘|小女孩|人像|模特/.test(idea))return 'character'
  return /混合/.test(idea)?'mixed':/智能分镜|独立分镜/.test(idea)?'story':'continuous'
}
const castMatch=text=>text.split(/(?:文案|脚本|旁白|原文)\s*[:：]/)[0].match(/([2-9]|[二两三四五六七八九])\s*[个位名]?\s*(?:美女|女子|女性|男子|男性|女孩|男孩|运动员|选手|角色|演员|模特|人物|人)/)
// Offer a visible, editable cast list only when the brief leaves clothing open.
export function suggestedCast(text){
  const cast=castMatch(text)
  if(!cast||!/不同(?:的)?(?:衣服|服装|穿搭|着装)|服装各异|穿着各异/.test(text)||
    /[红黄蓝绿紫橙灰白黑粉棕金银]|短发|长发|马尾|卷发|发型|外套|夹克|衬衫|裙子|制服/.test(text))return ''
  const count=Number(cast[1])||'零一二三四五六七八九'.indexOf(cast[1].replace('两','二'))
  return ['红色夹克，黑色高马尾','蓝色上衣，棕色短发','黄色外套，黑色双辫','紫色上衣，棕色卷发','白色外套，黑色短发','绿色背心，棕色长辫','橙色上衣，金色短发','灰色夹克，黑色卷发','粉色外套，棕色低马尾']
    .slice(0,count).map((v,i)=>String.fromCharCode(65+i)+'号穿'+v).join('。')
}
export function characterRule(project){
  if(!['character','reference'].includes(project.mode))return ''
  const description=project.character?.trim().replace(/[。！？]+$/,'')
  const cast=castMatch(project.idea||project.goal||'')
  if(cast)return '全片固定'+cast[1]+'位不同角色，各自保持五官、发型和服装一致，不互换身份，按各镜需要出场。'+(description?description+'。':'')
  return '全片保持同一人物的五官、脸型、发型、服装与配饰一致。'+(description?description+'。':'')
}
export function pinRule(project,text){
  const rule=characterRule(project)
  return rule&&!text.startsWith(rule)?rule+text:text
}
export function fixedRows(project,rows){
  return rows.map(row=>{
    const copy={...row}
    for(const key of ['image','video'])if(copy[key])copy[key]=pinRule(project,copy[key])
    return copy
  })
}
export function firstImage(project){
  const opening=project.shots[0]
  return project.ref||opening?.png||(opening?.source==='board'?opening.board:undefined)
}
export function startImage(project,shot){
  if(shot.png)return shot.png
  if(shot.source==='board')return shot.board
  if(shot.source==='anchor')return firstImage(project)
  if(shot.source==='ref')return project.ref
}
export function imageTask(project,shot){
  if(shot.png)return shot.imageTask
  if(shot.source==='ref')return project.refTask
  if(shot.source==='anchor')return project.ref?project.refTask:project.shots[0]?.imageTask
}
export function orderedFiles(files,count){
  if(!count||files.length!==count)throw Error('请为本次选择的 '+count+' 段各选一张图片。')
  if(files.reduce((sum,f)=>sum+f.size,0)>128*1024*1024)throw Error('本次图片合计超过 128 MiB，请分段导入。')
  const sorted=files.slice().sort((a,b)=>a.name.localeCompare(b.name,'zh-CN',{numeric:true,sensitivity:'base'}))
  if(sorted.some((file,i)=>i&&!file.name.localeCompare(sorted[i-1].name,'zh-CN',{numeric:true,sensitivity:'base'})))
    throw Error('有重名或编号等价的图片，请按镜头明确编号。')
  return sorted
}
export async function boardPNG(file){
  if(!file.size||file.size>18*1024*1024)throw Error('每张分镜图须为 18 MiB 以内的图片。')
  const sig=String.fromCharCode(...new Uint8Array(await file.slice(0,12).arrayBuffer()))
  if(!sig.startsWith('\x89PNG\r\n\x1a\n')&&!sig.startsWith('\xff\xd8\xff')&&
    !(sig.startsWith('RIFF')&&sig.slice(8)==='WEBP'))throw Error('分镜图仅支持 PNG、JPEG 或 WebP。')
  const bitmap=await createImageBitmap(file).catch(()=>null)
  if(!bitmap)throw Error('分镜图无法解码，请重新选择。')
  try{
    const {width,height}=bitmap
    if(width*height>16777216||Math.max(width,height)>8192)throw Error('分镜图尺寸过大，请先缩小。')
    // Re-encode locally to omit embedded workflow text and file metadata.
    const canvas=document.createElement('canvas')
    canvas.width=width;canvas.height=height
    canvas.getContext('2d').drawImage(bitmap,0,0)
    const png=await new Promise(ok=>canvas.toBlob(ok,'image/png'))
    if(!png||png.size>18*1024*1024)throw Error('转换后的分镜图过大或格式错误。')
    return {png,width,height}
  }finally{bitmap.close()}
}
