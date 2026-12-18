import {intentOf,routePlan} from './route.js'
import {handoffKey} from './bridge.js'
import {parseMedia} from './media.js'
import {videoPlan} from './chain.js'
import {field,named} from './engine.js'

export const titles={image:'文生图',video:'图生视频',both:'先出图再做视频',story:'分镜出图',imitate:'视频模仿'}
export const presets={自然:'',写实:'自然光，真实材质，纪实摄影',电影:'电影镜头，细腻光影，浅景深',产品:'商业产品摄影，干净背景，轮廓光',国风:'东方美学，水墨晕染，留白',动漫:'手绘动画，清晰线稿，细腻色彩'}
const sec=s=>Number(s.match(/(\d+)\s*(?:秒|s\b)/i)?.[1]||0)
export function draft(text,mode,previous={},fileType=''){
  const s=text.trim()
  const res=s.match(/\b(480|720)p/i)?.[1]||s.match(/(480|720)p/i)?.[1]
  const ratio=s.match(/9:16|16:9|1:1/)?.[0]||(/竖屏|竖版/.test(s)?'9:16':/横屏|横版/.test(s)?'16:9':'')
  const duration=sec(s)
  const kind=mode||intentOf(s)||(fileType==='video'?'imitate':fileType==='image'?'video':null)
  const follow=previous.scene&&/^(改成|沿用|把刚才|换成|更|保持|再|只改|用刚才|镜头)/.test(s)
  const scene=(follow?previous.scene+'，':'')+s.replace(/(?:[,，。 ]*(?:然后|再|并|接着)?(?:做成|制成|转为|转成|生成)?\s*\d+\s*秒(?:的)?(?:视频|短片|动画)).*$/,'').replace(/^(?:请|帮我)?(?:生成|制作|画)(?:一张|一幅|\d+张)?/,'').trim()
  const motion=s.split(/[，。；,;\n]/).filter(x=>/运镜|镜头|推进|移动|起伏|转动|缓慢|漂浮|流动|驶过|平移/.test(x)).join('，')
  const hint=Object.keys(presets).find(k=>s.includes(k))
  const count=Number(s.match(/(\d+)\s*(?:张|条|组|个镜头)/)?.[1]||1)
  return {kind,scene:scene||previous.scene||'',motion:motion||(kind==='video'?s:'镜头缓慢推进，主体保持一致，动作自然连贯。'),
    negative:previous.negative||'',style:hint||previous.style||'自然',ratio:ratio||previous.ratio||'',
    quality:res?res+'P':previous.quality||'',seconds:duration||previous.seconds||'',count}
}
export function prepare(live,kind,preferred={},transfer=kind==='both',referenceBoard=false,plannedSeconds){
  const route=routePlan(live,titles[kind],referenceBoard)
  return route.stages.map(step=>{
    const choices=step.options.map(o=>{
      const t=live[o.index],key=handoffKey(t)
      const why=[]
      if(!t.snap.capabilities.run||!t.snap.capabilities.events||!t.snap.capabilities.prompt)why.push('缺少运行或反馈接口')
      if(step.kind==='image'&&(!named(t,'SaveImage').length||!named(t,'CLIPTextEncode').some(n=>n.id===o.focus)))
        why.push('需要标准单图输出。写作节点可在专业模式核对。')
      let rank=o.rank
      if(step.kind==='video'){
        try{
          const plan=videoPlan(t.snap.nodes,plannedSeconds)
          // For a new PNG, favor an empty destination over overwriting a reference.
          if(transfer)rank=parseMedia(plan.raw).images.length?1:0
        }catch(e){why.push(e.message)}
      }
      return {...o,t,key,plannedSeconds,kind:step.kind,referenceBoard:o.kind==='board',why,rank:rank+(why.length?100:0)-(preferred[step.kind]===key?0.25:0)}
    }).sort((a,b)=>a.rank-b.rank||Number(b.t.active)-Number(a.t.active))
    const seen=new Set()
    for(const option of choices){
      option.duplicate=seen.has(option.key)
      seen.add(option.key)
    }
    return {kind:step.kind,choices}
  })
}
// A tab ID can survive an in-page change to another workflow. On recovery
// prefer the original tab only within the original origin + workflow path.
export function routeMatch(choices,destination){
  if(!destination)return {index:choices.length?0:-1}
  const matches=choices.filter(c=>destination.key&&c.key===destination.key)
  const exact=matches.filter(c=>c.t.tabId===destination.tabId)
  // Keep an explicitly selected tab, even when it needs attention. Never
  // route around a busy target or a receipt by picking an arbitrary peer.
  if(exact.length===1)return {index:choices.indexOf(exact[0])}
  const ready=matches.filter(c=>!c.why?.length&&!c.deferred)
  if(ready.length===1){
    const item=ready[0]
    const notice=destination.tabId!=null?'已自动重连同一工作流 · 标签 '+String(item.t.tabId).slice(-5):''
    return {index:choices.indexOf(item),notice}
  }
  const warning=ready.length>1?'原定工作流有 '+ready.length+' 个可用页面，请选择标签页。':
    matches.some(c=>c.deferred)?'原定工作流有待核对的任务，请先核对回执。':
    matches.length?'原定工作流暂无可用页面。'+(matches[0].why?.[0]||'请检查画布。'):
    '原定工作流未连接，请重新打开并刷新画布。'
  return {index:-1,warning}
}
export function routeIndex(choices,destination){
  return routeMatch(choices,destination).index
}
export function defaultsFor(item){
  const n=item.t.snap.nodes.find(n=>n.id===item.focus)
  const get=k=>field(n,k)?.value
  return item.kind==='image'?{scene:get('text')}:{motion:get('prompt'),quality:get('resolution'),seconds:get('seconds'),ratio:get('aspect_ratio')}
}
export const secret=s=>/sk-[a-z0-9_-]{12,}|bearer\s+\S+|-----BEGIN .*PRIVATE KEY|(?:password|api[_ -]?key|access[_ -]?token)\s*[:=]/i.test(s)
export function shotList(scene,seconds=15){
  const count=Math.min(24,Math.max(1,Math.ceil(seconds/5)))
  const lines=scene.split(/[\n。；]+/).map(x=>x.trim()).filter(Boolean)
  const group=i=>lines.length<count?lines[i%lines.length]:lines.slice(Math.floor(i*lines.length/count),Math.floor((i+1)*lines.length/count)).join('。')
  return Array.from({length:count},(_,i)=>({
    scene:(group(i)||scene)+'，'+(i===0?'全景交代环境':i===count-1?'远景收束':'中近景突出细节'),
    motion:['缓慢推进，保持主体位置','跟随主体平移','镜头缓慢拉远'][i%3],seconds:Math.min(5,seconds-i*5),caption:''}))
}
export function validateCreative(raw){
  const clean=(s,max=1600)=>typeof s==='string'&&!secret(s)?s.slice(0,max).trim():''
  const shots=Array.isArray(raw?.shots)?raw.shots.slice(0,24).map(s=>({
    scene:clean(s?.scene),motion:clean(s?.motion),caption:clean(s?.caption,140),
    seconds:Number.isInteger(s?.seconds)&&s.seconds>=1&&s.seconds<=10?s.seconds:5})).filter(s=>s.scene):[]
  const scene=clean(raw?.scene),motion=clean(raw?.motion),negative=clean(raw?.negative)
  if(!scene&&!motion&&!shots.length&&!clean(raw?.review))throw Error('没有取得有效的创作草稿。')
  return {scene,motion,negative,shots,review:clean(raw.review,500)}
}

// Only interpret directions before a marked script. Dialogue in the copy
// must never add a video stage or change the requested budget.
export function storySpec(text){
  const parts=text.split(/(?:文案|脚本|旁白|原文)\s*[:：]/)
  const request=parts.shift().trim()
  const copy=parts.join('。').trim()
  const digit=x=>'零一二三四五六七八九'.indexOf(x.replace('两','二'))
  const s=request.replace(/\s+/g,'').replace(/[一二两三四五六七八九十]+(?=个?(?:分镜|镜|秒))/g,x=>{
    const [tens,ones]=x.split('十')
    return String(ones===undefined?digit(x):(tens?digit(tens):1)*10+digit(ones))
  })
  const count=s.match(/(\d+)个?(?:分镜|镜头|镜)/)
  const per=s.match(/每(?:个)?(?:分镜|镜头|镜)(?:时长|约|为)?(\d+)秒/)
  const total=sec(s.replace(per?.[0]||'',''))
  const video=(/视频|短片|动画|动起来|成片|宣传片|广告片/.test(s)||total&&/分镜/.test(s)&&/运镜|720P|480P/i.test(s))&&!/视频封面|视频海报/.test(s)
  const image=/出图|生图|画图|生成.*(?:图|照片)|配图|绘制/.test(s)
  const excluded=/不要|不用|无需|不需要|别做|只做分镜|只要分镜|或者|还是|仅解释/.test(s)
  const output=excluded?'':video?'both':image?'image':''
  const explicit=!!count||!!per||/分镜|故事板/.test(s)||video&&(/文案|剧本|脚本|旁白/.test(s)||!!copy)&&!image&&!/这张图|参考图|上一张|图生视频/.test(s)
  return {request,copy,output,explicit,count:count?Number(count[1]):null,per:per?Number(per[1]):null,total}
}
// Route film requests before the professional editor fans out per tab.
export function filmIntent(text){
  const spec=storySpec(text),s=spec.request
  if(spec.output!=='both'||/^(?:(?:请|帮我|麻烦)\s*)*(?:解释|分析|检查|为什么|如何|怎么|只改|仅改|只修改|仅修改)|#\d+|(?:设置|修改|调整).{0,6}(?:参数|秒数|时长)|视频模仿|复刻视频|提取分镜/.test(s))return false
  const duration=(Number(s.match(/(\d+)\s*分钟/)?.[1])||0)*60+(spec.total||spec.count*spec.per)
  return duration>10||!!(duration&&spec.explicit&&/分镜图|标准图|参考分镜|逐镜重绘/.test(s))
}
export function referenceStory(idea,ref){
  const s=storySpec(idea).request
  if(/不要分镜|不用分镜|一镜到底|尾帧续拍|连续拍摄|独立分镜/.test(s))return false
  const board=/分镜图|参考分镜|逐镜重绘/.test(s)
  return ref?board:/参考分镜|逐镜重绘/.test(s)||/标准图|角色设定图|定妆照|人物设定图/.test(s)&&/分镜|逐镜/.test(s)||
    board&&/人物.{0,5}一致|角色.{0,5}一致|固定人物|固定角色/.test(s)
}
export function storyShots(spec,scene,generated=[]){
  const {copy,count,per,total}=spec
  const n=count??(total?Math.ceil(total/(per??5)):generated.length||3)
  const duration=total||(per?n*per:0)
  if(!Number.isInteger(n)||n<1||n>24||duration>120)throw Error('请拆分为每组 1 至 24 镜、总长不超过 120 秒。')
  if(per!==null&&(per<1||per>10||total&&total!==n*per)||duration&&(duration<n||duration>10*n))
    throw Error('镜头数量和时长不匹配。每镜可用 1 至 10 秒，请核对总时长。')
  if(generated.length&&n!==generated.length&&(count!==null||total&&per!==null))
    throw Error('规划返回了 '+generated.length+' 镜，要求为 '+n+' 镜。请重新规划或切换本地规划。')
  const shots=generated.length?generated:shotList(copy||scene,n*5)
  const size=shots.length
  if(duration&&(duration<size||duration>10*size))throw Error('分镜数量与总时长不符，请调整需求。')
  return shots.map((shot,i)=>({...shot,seconds:duration?Math.floor(duration/size)+Number(i<duration%size):shot.seconds}))
}

// A pair must work together. Score whole routes before binding tab IDs.
export function bestRoute(stages){
  const [first,second]=stages
  const good=s=>s.choices.filter(o=>!o.why.length)
  if(!first)return []
  if(!second)return [good(first).sort((a,b)=>a.rank-b.rank)[0]]
  let score=Infinity,best=[]
  for(const a of good(first))for(const b of good(second)){
    if(a.key===b.key||new URL(a.t.url).origin!==new URL(b.t.url).origin)continue
    if(a.rank+b.rank<score){
      best=[a,b]
      score=a.rank+b.rank
    }
  }
  return best
}
