import {parseMedia} from './media.js'
// Pure, local planner. Never use tab titles or prompt contents to infer graph capabilities.
const labels={image:'文生图',video:'图生视频',both:'先出图，再做视频',imitate:'视频模仿 · 提取分镜',story:'分镜出图'}
export function intentOf(text){
  const s=text.replace(/\s+/g,'')
  if(!s||/(?:不要|别|不用|不需要|无需|不想)(?:再|做|生成|画|制作|创建|出|转|图|文生|视频)|而非|不是|或者|还是|仅解释/.test(s))return ''
  if(/视频模仿|模仿.*视频|复刻.*视频|视频.*(?:复刻|拆解|拆成|提取分镜|转分镜)|(?:拆解|分析).*视频/.test(s))return 'imitate'
  if(/分镜|故事板/.test(s))return 'story'
  const reuse=/(刚才|刚刚|上次|上一|这|那).{0,5}(张|图|照片)|沿用.*(图|照片)/.test(s)
  if(reuse&&/视频|动起来|短片|镜头|运镜/.test(s)&&!/重新出图|再画一/.test(s))return 'video'
  const video=/视频|短片|动画|动起来|图生视频|图转视频/.test(s)
  const image=/文生图|生图|出图|画一|生成(?:一|\d+)?(?:张|幅)|生成(?:图片|照片|海报)|做一张|绘制/.test(s)
  if(image&&/视频封面|视频海报/.test(s))return 'image'
  if(video&&image)return 'both'
  if(video&&/文生视频|文字直接/.test(s))return ''
  if(video&&/图|照片|首帧|参考|画面|相片/.test(s))return 'video'
  if(video&&/\d+(?:秒|s)|广告片|宣传片/i.test(s)&&/制作|做|生成|创作/.test(s))return 'both'
  return image?'image':''
}
const field=(n,key)=>n?.fields.find(f=>f.name===key)
const empty=value=>!String(value??'').trim()||/^(?:none|null|无|unknown|example\.png)$/i.test(String(value).trim())
function inspect(nodes){
  const byId=new Map(nodes.map(n=>[n.id,n]))
  const enabled=n=>n&&!['静音','旁路'].includes(n.meta?.find(f=>f.name==='@模式')?.value)
  const input=(n,key)=>byId.get(n?.inputs.find(i=>i.name===key)?.from)
  // Only consider paths reaching an enabled save node. Follow bypasses for
  // topology, but never treat the bypassed node itself as a generator.
  function upstream(output){
    const stack=[output],seen=new Set(),result=[]
    while(stack.length){
      const n=stack.pop()
      if(!n||seen.has(n))continue
      seen.add(n)
      const mode=n.meta?.find(f=>f.name==='@模式')?.value
      if(mode==='静音')continue
      if(mode!=='旁路')result.push(n)
      for(const edge of n.inputs)stack.push(byId.get(edge.from))
    }
    return result
  }
  const routes=[]
  const add=(kind,out,focus,hints,rank=0)=>routes.push({kind,output:out.id,focus:focus?.id,hints,rank})
  const isImage=n=>['SaveImage','XuanXuanSaveImagePNG'].includes(n.type)
  const imageSaves=nodes.filter(n=>enabled(n)&&isImage(n))
  const videoSaves=nodes.filter(n=>enabled(n)&&n.type==='SaveVideo')
  const images=[]
  for(const out of imageSaves){
    const source=input(out,'images')||input(out,'图像')
    if(!enabled(source))continue
    const path=upstream(source)
    const find=type=>path.find(n=>n.type===type)
    const video=find('LoadVideo')
    const writer=find('MiniMaxH3EasyImagePromptWriterV3')
    if(video&&find('GeminiNode')){
      add('imitate',out,video,['在 #'+video.id+' 核实源视频。Gemini 节点可能需要单独授权或计费。','先试一条分镜。此链路输出图片，成片还需逐镜生成视频并剪辑。'])
      continue
    }
    if(writer&&find('XuanXuanPromptLineSplit')){
      add('story',out,writer,['先核对分镜提示词和循环次数，建议从一条开始。'])
      continue
    }
    if(video||find('MiniMaxH3Easy'))continue
    const sampler=path.find(n=>['KSampler','KSamplerAdvanced','SamplerCustomAdvanced'].includes(n.type))
    const positive=input(sampler?.type==='SamplerCustomAdvanced'?input(sampler,'guider'):sampler,'positive')
    const clip=positive?.type==='CLIPTextEncode'&&path.includes(positive)&&field(positive,'text')?positive:null
    const latent=input(sampler,'latent_image')
    // A reference board is never a plain text-to-image or professional single-image target.
    if(find('LoadImage')){
      const scale=input(latent,'pixels'),load=input(scale,'image')
      if(!videoSaves.length&&clip&&out.type==='SaveImage'&&latent?.type==='VAEEncode'&&
        scale?.type==='ImageScale'&&load?.type==='LoadImage'&&field(load,'image')?.drop&&
        [latent,scale,load].every(enabled)&&find('VAEDecode'))
        add('board',out,clip,['分镜参考版 · 每镜由同一张参考图重绘'])
      continue
    }
    if(!writer&&!(clip&&enabled(latent)&&['EmptyLatentImage','EmptySD3LatentImage'].includes(latent.type)&&find('VAEDecode')))continue
    const loader=find('CheckpointLoaderSimple')
    const missing=loader&&empty(field(loader,'ckpt_name')?.value)
    const hints=writer?['检查写作节点及自定义出图节点是否可用，红框或 UNKNOWN 需先处理。']:
      ['正向提示词 #'+clip.id+'。先核对分辨率和批量，再用单图检查确认能否生成。']
    if(missing)hints.unshift('请在 #'+loader.id+' 确认基础模型。')
    images.push({out,source,focus:writer||clip,hints,rank:writer?2:missing?1:0})
  }
  // A mixed graph may queue video even for an image-only instruction.
  if(!videoSaves.length)for(const i of images)add('image',i.out,i.focus,i.hints,i.rank)
  for(const out of videoSaves){
    const combine=input(out,'video')
    if(!enabled(combine)||combine.type!=='CreateVideo')continue
    const path=upstream(input(combine,'images'))
    const h3=path.filter(n=>n.type==='MiniMaxH3Easy')
    if(h3.length!==1)continue
    const gen=h3[0],media=input(gen,'media'),source=input(media,'images')
    if(!enabled(media)||media.type!=='MiniMaxH3EasyMediaLoader')continue
    const image=images.find(i=>i.source&&i.source===source&&enabled(source))
    const hints=['在 #'+gen.id+' 核对参考模式、时长、比例和帧率，并检查模型、编码器和 VAE。']
    const hosted=path.some(n=>n.type==='SelfLiftAvatarH3Sampler')
    if(hosted&&source)hints.unshift('此 H3 后端曾拒绝 images 直连。先断开 #'+media.id+'.images，在该节点点“上传媒体”并检查缩略图。')
    if(image){
      add('both',out,image.focus,[...image.hints,'图像 #'+source.id+' 已接至 #'+media.id+'。检查图像和视频两套提示词。',...hints],hosted?3:1)
    }else if(!imageSaves.length){
      if(!source){
        let count=0
        try{count=parseMedia(field(media,'media_state')?.value).images.filter(x=>!empty(x?.filename??x)).length}catch{}
        hints.unshift(count?'#'+media.id+' 媒体列表有 '+count+' 张图片，请核对启用数量、顺序和缩略图。':
          '未核实参考图。请在 #'+media.id+' 选择“上传媒体”并核对启用数量。')
        add('video',out,gen,hints,count===1?0:count?1:2)
        continue
      }
      if(hosted){
        add('video',out,gen,hints,3)
        continue
      }
      const loader=enabled(source)&&source.type==='LoadImage'
      const ready=loader&&!empty(field(source,'image')?.value)
      hints.unshift(loader?(ready?'核实 #'+source.id+' 的参考图，确认是目标素材。':'请先在 #'+source.id+' 替换空白或示例图片。'):
        '请核实 #'+media.id+' 的媒体列表和参考图连接，未检测到直连 LoadImage。')
      add('video',out,gen,hints,ready?0:loader?1:2)
    }
  }
  return routes
}

export function routePlan(targets,text,referenceBoard=false){
  const intent=intentOf(text)
  const options=targets.flatMap((t,index)=>inspect(t.snap.nodes).map(r=>({...r,index})))
  const step=kind=>({kind,label:labels[kind],options:options.filter(r=>r.kind===(referenceBoard&&kind==='image'?'board':kind)).sort((a,b)=>a.rank-b.rank)})
  const stages=intent==='both'?[step('image'),step('video')]:intent?[step(intent)]:[]
  const combined=intent==='both'?step('both'):null
  return {intent,label:labels[intent],stages,combined}
}
