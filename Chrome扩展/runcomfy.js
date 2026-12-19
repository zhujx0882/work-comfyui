// The catalogue and My Assets are not canvases. Machine addresses are scoped
// to one session and must not be used as persistent workflow identifiers.
export const runComfyAccess={origins:['https://*.runcomfy.com/*']}
export function machinePage(url){
  try{
    const u=new URL(url)
    return u.protocol==='https:'&&!u.port&&!u.username&&!u.password&&(
      /^[a-z0-9][a-z0-9-]*-comfyui\.runcomfy\.com$/i.test(u.hostname)||
      u.hostname==='www.runcomfy.com'&&/^\/comfyui\/[\w-]+\/servers\/[\w-]+\/?$/.test(u.pathname))
  }catch{return false}
}
export function machineInfo(t){
  const id=String(t.id).slice(-5)
  const title=t.title?.trim()||''
  const name=title&&!/runcomfy\.com|https?:/i.test(title)?title:'RunComfy 画布'
  const detail='标签 '+id+' · '+(new URL(t.url).hostname==='www.runcomfy.com'?'机器主页':'直连编辑器')
  return {name,detail,search:name+' '+detail}
}
export function migrationHint(snap){
  const has=re=>snap.nodes.some(n=>re.test(n.type))
  if(snap.nodes.length===1&&has(/^MiniMaxH3Easy$/))return '写作助手仅供参考，没有独立输出。请在目标画布使用 DeepSeek 优化。'
  const hints=[]
  if(has(/Gemini|XuanXuan/))hints.push('视频模仿依赖自定义节点、源视频和外部模型服务，请先核对授权与费用。')
  if(has(/H3/))hints.push('请在机器上核对 H3 节点、模型与输入素材，原平台的服务不会随文件迁移。')
  if(has(/^CheckpointLoaderSimple$/))hints.push('请先确认机器提供所选 checkpoint。')
  if(has(/^LoadImage$/))hints.push('请检查参考图，替换示例素材。')
  if(has(/^SaveImage$/)&&has(/^VAEEncode$/))hints.push('参考分镜需先准备人物标准图。')
  return hints.join('')
}
