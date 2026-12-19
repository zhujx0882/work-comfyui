// Runs in the selected document. Only proposed values cross into the page.
// The offline editor supplies a local graph with the same widget interface.
export async function canvas(request = {}, offline = null) {
  let unlock,queueEntered=false
  try {
    // Executed in every accessible frame. Require the selected platform even
    // when an unrelated editor is embedded inside a supported page.
    const rc=!offline&&request.runComfy===true
    if(!offline&&(location.protocol!=='https:'||(rc
      ? location.port||!/^[a-z0-9][a-z0-9-]*-comfyui\.runcomfy\.com$/i.test(location.hostname)
      : !/(^|\.)runninghub\.(cn|ai)$/i.test(location.hostname))))return null
    const jsonWire=typeof request.structureJSON==='string'
    if(jsonWire)request=JSON.parse(request.structureJSON)
    const surfaces=offline?[]:Array.from(document.querySelectorAll('canvas'))
    const rhEditor=!offline && surfaces.some(c=>c.id==='graph-canvas')
    const apps = offline ? [offline] : [
      window.comfyAPI?.app?.app, window.comfyAPI?.app, window.app, window.comfyApp,
      window.rgthree?.app, window.comfyAPI?.litegraph?.LGraphCanvas?.active_canvas,
      window.LGraphCanvas?.active_canvas, window.LiteGraph?.LGraphCanvas?.active_canvas,
      ...surfaces.flatMap(c => [c.data,c.graphcanvas,c.graphCanvas,c.__graphcanvas])
    ]
    const candidates=apps.filter(a=>Array.isArray(a?.graph?._nodes))
    const graphs=new Set(candidates.filter(a=>a.graph._nodes.length).map(a=>a.graph))
    if(graphs.size>1)throw Error('同一个页面检测到多个画布，请先单独打开目标工作流。')
    const app=candidates.find(a=>graphs.has(a.graph))
    if(!app)return {empty:candidates.length>0,surfaces:surfaces.length,rhEditor,
      editorFrame:!offline&&/^\/comfyui(?:\.html|\/|$)/i.test(location.pathname)}
    const graph = app.graph
    const view = app.canvas?.graph?._nodes && app.canvas.graph!==graph
      ? (graph.list_of_graphcanvas?.[0] || app)
      : (app.canvas?.graph ? app.canvas : graph.list_of_graphcanvas?.[0] || app)
    const identity = Symbol.for('rh.workflow.assist.identities.v1')
    const host = request.inspect ? {} : (offline || window)
    if (!host[identity]) Object.defineProperty(host, identity, {value:new WeakMap()})
    const ids = host[identity]
    function tag(item) {
      if (!ids.has(item)) ids.set(item,crypto.randomUUID())
      return ids.get(item)
    }
    const store=app.extensionManager?.workflow||app.workflowManager
    const current=()=>store?.activeWorkflow
    const flow=current()
    const fingerprint=()=>JSON.stringify([tag(app.graph),current()?.path||current()?.name||'',
      current()&&typeof current()==='object'?tag(current()):'',offline?'':location.pathname,
      app.graph._nodes.map(n=>String(n.id)+':'+tag(n)).sort()])
    const token=fingerprint()
    const slot=Symbol.for('rh.workflow.assist.execution.v3')
    const api=offline?null:app.api||window.comfyAPI?.api?.api||window.api
    const activeJob=offline?null:window[slot]
    if(request.task==='status' && token===request.token && activeJob?.graph===graph && activeJob.api===api && activeJob.flow===flow)
      return activeJob.status()
    if(request.task==='original'||request.task==='clip'){
      const video=request.task==='clip'
      const j=activeJob
      if(token!==request.token||j?.graph!==graph||j.api!==api||j.flow!==flow||!j.confirmed||
        j.ticket!==request.ticket||j.id!==request.id||!j.terminal||j.phase!=='执行完成'||j.picture?.node!==request.node||!!j.video!==video)
        throw Error(video?'未收到该视频任务的唯一原件，请按任务号导入短片。':'未收到已确认任务的唯一 SaveImage 原件，请到网页核对原图。')
      const {filename,subfolder}=j.picture
      const params=new URLSearchParams({filename,subfolder,type:'output'})
      const url=new URL(api.apiURL('/view?'+params),location.href)
      if(url.origin!==location.origin||!url.pathname.endsWith('/view')||url.username||url.password)throw Error(video?'视频地址不在当前编辑器，请按任务号下载后导入。':'原图地址不在当前编辑器。')
      const unavailable=()=>{
        if(video)return {ok:true,retryClip:true,notice:'平台已完成，视频暂时无法读取。请保留原页，按任务号取回，勿重复生成。'}
        if(request.retryPNG)return {ok:true,retryPNG:true}
        throw Error('任务已完成，暂时无法读取原图。请保留原页，勿重新生成。')
      }
      let res
      try{res=await fetch(url,{redirect:'error',cache:'no-store',signal:AbortSignal.timeout(video?20000:30000)})}
      catch{return unavailable()}
      if([404,408,425,429].includes(res.status)||res.status>=500||!res.body&&(res.ok||video))return unavailable()
      if(!res.ok||!res.body)throw Error(video?'平台已完成，视频读取失败（HTTP '+res.status+'）。请按任务号下载并导入，勿重做。':'无法读取平台原图。')
      const reader=res.body.getReader(),parts=[]
      let size=0
      while(true){
        let chunk
        try{chunk=await reader.read()}catch{return unavailable()}
        const {done,value}=chunk
        if(done)break
        size+=value.length
        if(size>(video?32:18)*1024*1024){await reader.cancel();throw Error(video?'视频超过 32 MiB，请手动导入。':'原图超过 18 MiB。')}
        parts.push(value)
      }
      if(!size||Number(res.headers.get('content-length'))>size)return unavailable()
      if(video){
        const body=new Blob(parts)
        const bytes=new Uint8Array(await body.slice(0,12).arrayBuffer())
        if(/\.webm$/i.test(filename)?![26,69,223,163].every((b,i)=>bytes[i]===b):
          String.fromCharCode(...bytes.slice(4,8))!=='ftyp')return unavailable()
      }
      if(j!==window[slot]||j.ticket!==request.ticket||fingerprint()!==token)throw Error('取图期间页面或任务已更换。')
      const encoded=await new Promise((resolve,reject)=>{
        const r=new FileReader()
        r.onload=()=>resolve(r.result.split(',')[1])
        r.onerror=()=>reject(Error('无法读取原图。'))
        r.readAsDataURL(new Blob(parts))
      })
      return {ok:true,encoded,...(video?{webm:/\.webm$/i.test(filename)}:{})}
    }
    const secret = /api.?key|secret|password|passphrase|access.?key|token|authorization|cookie|密钥|密码|令牌|凭证/i
    const valueOK = v => typeof v === 'boolean' ||
      (typeof v === 'number' && Number.isFinite(v) && Math.abs(v)<=Number.MAX_SAFE_INTEGER) ||
      (typeof v === 'string' && v.length<=16000 && !/sk-[a-z0-9_-]{14,}|^data:|bearer\s+\S+|https?:\/\/\S+[?&](?:token|key|signature)=/i.test(v))
    const text = v => secret.test(String(v)) || !valueOK(String(v)) ? '…' : String(v).slice(0,160)
    const refs = new Map()
    const readSelection=()=>{
      const selection=view.selected_nodes??view.selectedItems
      if(selection instanceof Map)return [...selection.keys()].map(k=>String(k?.id??k))
      if(selection instanceof Set)return [...selection].filter(n=>graph._nodes.includes(n)||typeof n!=='object').map(n=>String(n?.id??n))
      return Object.keys(selection||{})
    }
    const selected=readSelection()
    // H3 replaces the original multiline editor with a structured overlay.
    // Only a single, literal text part can be mirrored without losing references.
    const h3Doc=n=>n.properties?.minimax_h3_prompt_reference_doc
    const plainDoc=(doc,value)=>doc?.version===1&&doc.text===value&&Array.isArray(doc.parts)&&
      doc.parts.length===1&&doc.parts[0]?.type==='text'&&doc.parts[0].text===value
    // H3's visible contenteditable can own the draft used by serializeValue.
    // Bind by widget element first. Legacy Comfy DOM widgets may live in a
    // separate layer. Never choose between nodes by matching prompt text alone.
    const overlaySelector='.h3-prompt-editor-wrap .h3-prompt-editor'
    function overlayFor(n){
      const owned=new Set()
      for(const w of n.widgets||[]){
        for(const root of [w?.element,w?.inputEl]){
          if(root?.matches?.(overlaySelector))owned.add(root)
          for(const child of root?.querySelectorAll?.(overlaySelector)||[])owned.add(child)
        }
      }
      if(owned.size===1)return [...owned][0]
      const all=document.querySelectorAll(overlaySelector)
      if(!owned.size&&!all.length)return null
      if(!owned.size&&all.length===1&&graph._nodes.filter(x=>x.type==='MiniMaxH3Easy').length===1&&h3Doc(n)!=null)
        return all[0]
      throw Error('存在多个 H3 提示词编辑器，无法确定对应节点。请单独打开目标工作流。')
    }
    function overlayText(el){
      if(el.getAttribute('contenteditable')!=='true'||el.getAttribute('aria-readonly')==='true'||
         el.getAttribute('aria-disabled')==='true'||el.getAttribute('aria-busy')==='true'||
         el.closest('[inert]'))throw Error('H3 编辑框只读或正在更新，请稍后刷新画布。')
      if([...el.childNodes].some(c=>c.nodeType!==3&&c.nodeName!=='BR'))
        throw Error('H3 编辑框包含格式或素材引用，请先在页面核对。')
      return [...el.childNodes].map(c=>c.nodeName==='BR'?'\n':c.data).join('')
    }
    const nodes = graph._nodes.map(n => {
      const id=String(n.id), fields=[], inputs=[]
      const layout=offline?n.layout:n
      const meta=[]
      function control(name,read,write,config={}){
        const value=read()
        if(!valueOK(value))return
        const field={name,value,meta:true,...config}
        meta.push(field)
        refs.set(JSON.stringify([id,name]),{n,w:{get value(){return read()},set value(next){write(next)}},field})
      }
      if(layout && !request.inspect){
        const put=(k,v)=>{if(v==null)delete layout[k];else layout[k]=v}
        if(!secret.test(layout.title||'') && (layout.title||'').length<=160)
          control('@标题',()=>layout.title??'',v=>put('title',v||undefined),{maxLength:160})
        const modes={0:'正常',2:'静音',4:'旁路'}
        if(modes[layout.mode??0])
          control('@模式',()=>modes[layout.mode??0],v=>put('mode',v==='旁路'?4:v==='静音'?2:0),{choices:Object.values(modes)})
        for(const [i,k] of ['@X','@Y'].entries()){
          if(Number.isFinite(layout.pos?.[i]))control(k,()=>layout.pos[i],v=>{layout.pos[i]=v},{min:-1000000,max:1000000})
        }
        const palette={默认:['',''],红:['#322','#533'],棕:['#332922','#593930'],绿:['#232','#353'],蓝:['#223','#335'],紫:['#323','#535'],黄:['#432','#653']}
        const colors=()=>[layout.color||'',layout.bgcolor||'']
        const key=()=>Object.keys(palette).find(k=>palette[k][0]===colors()[0] && palette[k][1]===colors()[1]) || colors().join('/')
        const validColor=s=>/^#[0-9a-f]{3,8}$/i.test(s)||s===''
        if(colors().every(validColor))control('@配色',key,v=>{
          const pair=Object.hasOwn(palette,v)?palette[v]:v.split('/')
          if(pair.length!==2||!pair.every(validColor))throw Error('配色不可用。')
          put('color',pair[0]||undefined);put('bgcolor',pair[1]||undefined)
        },{choices:[...new Set([...Object.keys(palette),key()])]})
      }
      for (const i of n.inputs || []) {
        if (i?.link == null) continue
        const l = graph.links?.get?.(i.link) ?? graph.links?.[i.link]
        inputs.push({name:text(i.name),from:String(l?.origin_id ?? '?'),slot:l?.origin_slot??l?.slot??null})
      }
      const h3=!offline&&n.type==='MiniMaxH3Easy'
      let promptIssue='',overlay=null
      if(h3){
        const prompts=(n.widgets||[]).filter(w=>w?.name==='prompt')
        const w=prompts[0]
        if(inputs.some(i=>i.name==='prompt'))promptIssue='提示词由上游节点输入，请核对连接。'
        else if(!w)promptIssue='未找到原始提示词控件，请检查 H3 节点是否加载完整。'
        else if(prompts.length!==1)promptIssue='有多个同名提示词控件，无法安全选择。'
        else if(typeof w.value!=='string'||!valueOK(w.value))promptIssue='原始提示词不是可编辑的普通文本，或内容过长、含密钥。'
        else if(h3Doc(n)!=null&&!plainDoc(h3Doc(n),w.value))promptIssue='提示词包含素材引用或结构化内容与原文不一致，请在 H3 核对原始提示词。'
        else if(w.disabled||w.options?.readOnly||w.options?.serialize===false)promptIssue='原始提示词控件只读、已禁用或不参与提交。'
        if(!promptIssue){
          try{
            overlay=overlayFor(n)
            if(overlay&&overlayText(overlay)!==w.value)promptIssue='H3 编辑框和原始提示词不同，请先完成页面编辑并刷新画布。'
          }catch(e){promptIssue=e.message}
        }
      }
      for (const w of n.widgets || []) {
        const name=w?.name
        const h3Text=h3&&name==='prompt'
        if(h3Text&&promptIssue)continue
        const original=h3Text&&(/hidden/i.test(w.type)||/converted-widget/i.test(w.type)&&plainDoc(h3Doc(n),w.value))
        if (!name || typeof name !== 'string' || name.startsWith('@') || secret.test(name) || name.length>120 ||
            /button|password|upload/i.test(w.type) || (!original&&(/converted-widget/i.test(w.type)||/hidden/i.test(w.type)&&name!=='media_state')) ||
            w.disabled || w.options?.serialize===false || w.options?.readOnly ||
            inputs.some(i=>i.name===name) || n.widgets.filter(z=>z?.name===name).length!==1) continue
        const value=w.value
        if (!valueOK(value)) continue
        const opts=w.options || {}
        const choices=Array.isArray(opts.values) ? opts.values.filter(valueOK) : null
        if (choices && !choices.includes(value)) continue
        if (!choices && /combo/i.test(w.type)) continue
        const field={name,value,choices:choices?.slice(0,500) ?? null,
          min:Number.isFinite(opts.min)?opts.min:null,max:Number.isFinite(opts.max)?opts.max:null,
          int:opts.precision===0 || /^(?:width|height|seed|noise_seed|steps|batch_size|start_at_step|end_at_step)$/i.test(name)}
        if (field.choices && !field.choices.includes(value)) field.choices.push(value)
        if(typeof value==='string'&&name==='media_state')field.media='list'
        if(typeof value==='string'&&/^(image|video|audio)$/.test(name)&&/load|input/i.test(n.type)){
          field.media=name
          field.drop=!offline&&typeof n.onDragDrop==='function'
        }
        fields.push(field)
        refs.set(JSON.stringify([id,name]),{n,w,field,h3Text,overlay:h3Text?overlay:null})
      }
      const ports=items=>(items||[]).map((slot,i)=>({i,name:text(slot.name),type:text(slot.type)}))
      return {id,...(promptIssue?{promptIssue}:{}),type:text(n.type || ''),title:text(layout?.title || n.title || n.type || id),fields,inputs,meta,
        ports:{in:ports(n.inputs),out:ports(layout?.outputs || n.outputs)}}
    })
    if(new Set(nodes.map(n=>n.id)).size!==nodes.length)throw Error('画布存在重复的节点编号，无法安全定位。')
    const capabilities={run:!offline&&typeof app.queuePrompt==='function',events:typeof api?.addEventListener==='function',
      prompt:!offline&&typeof app.graphToPrompt==='function',
      workflows:!offline&&!!store&&typeof app.loadGraphData==='function'&&
        !!(store.persistedWorkflows||store.workflows||store.syncWorkflows),
      media:nodes.flatMap(n=>n.fields).filter(f=>f.media).length,drop:nodes.flatMap(n=>n.fields).filter(f=>f.drop).length,
      stop:typeof api?.interrupt==='function'&&api.interrupt.length>=1,export:typeof graph.serialize==='function',structure:typeof graph.configure==='function'}
    if(rc){
      const registry=window.LiteGraph?.registered_node_types??window.comfyAPI?.litegraph?.LiteGraph?.registered_node_types
      const registered=registry&&Object.keys(registry).length>0
      const missing=graph._nodes.filter(n=>n.has_errors||n.is_missing||n.type==='Unknown'||registered&&!Object.hasOwn(registry,n.type))
      const unmatched=graph._nodes.filter(n=>n.widgets?.some(w=>/^(ckpt_name|unet_name|lora_name|vae_name|clip_name|image|video)$/.test(w.name)&&Array.isArray(w.options?.values)&&!w.options.values.includes(w.value)))
      capabilities.missing=missing.length
      capabilities.unmatched=unmatched.length
      if(!capabilities.prompt)capabilities.run=false
      if(missing.length||unmatched.length){
        capabilities.run=false
        if(request.task==='run')throw Error('机器上有异常节点或未匹配的模型、素材，请在画布修复后重新读取。')
      }
    }
    if(request.inspect)return {rhEditor,capabilities,nodes:nodes.map(n=>({fields:n.fields.map(f=>({name:f.name}))}))}
    const snapshot={token,nodes,selected,rhEditor,capabilities,name:text(offline?.name || flow?.key || flow?.name || document.title || 'ComfyUI')}
    if (!request.changes && !request.select && !request.structure && !request.task && !request.upload && !request.workflow && !request.diagnosis) return snapshot
    if (token!==request.token) throw Error('工作流已切换或节点有变化，请重新读取。')
    const writing=request.workflow==='open'||['run','review'].includes(request.task)||request.changes||request.structure==='replace'||request.upload
    if(writing&&!offline){
      const lock=Symbol.for('rh.workflow.assist.writing.v1')
      if(window[lock])throw Error('另一个面板正在操作此页，请稍后重新读取。')
      window[lock]=true
      unlock=()=>{delete window[lock]}
      if(activeJob?.sending||activeJob?.waiting||activeJob?.active)throw Error('页面有任务执行中或等待回执，请先核对执行状态。')
    }
    if(request.workflow){
      if(!capabilities.workflows)throw Error('本页未提供工作流列表，请改用已打开的标签页。')
      const unwrap=v=>Array.isArray(v)?v:Array.isArray(v?.value)?v.value:null
      const saved=()=> (unwrap(store.persistedWorkflows)??unwrap(store.workflows)??[]).filter(w=>
        w&&!w.isTemporary&&typeof w.load==='function'&&typeof w.path==='string'&&
        /^workflows\/.+/.test(w.path)&&valueOK(w.path)&&!secret.test(w.path))
      const check=()=>{
        if(fingerprint()!==token||current()!==flow)throw Error('当前工作流已变化，请重新读取。')
      }
      if(request.workflow==='list'){
        if(request.sync&&typeof store.syncWorkflows==='function')await store.syncWorkflows()
        check()
        return {ok:true,paths:saved().map(w=>w.path),current:flow?.path||'',modified:flow?.isModified,
          save:typeof store.saveWorkflow==='function'&&!flow?.isTemporary,sync:typeof store.syncWorkflows==='function'}
      }
      if(request.workflow!=='open')throw Error('未知工作流操作。')
      const exact=()=>saved().filter(w=>w.path===request.path)
      const matches=exact()
      if(matches.length!==1)throw Error('目标已变化或路径重复，请刷新工作流列表。')
      const target=matches[0]
      if(flow?.path===target.path)throw Error('已是当前工作流。')
      if(!flow||typeof flow.isModified!=='boolean')throw Error('无法核对当前画布保存状态，请从网页手动切换。')
      if(flow.isModified&&(!request.save||flow.isTemporary||typeof store.saveWorkflow!=='function'))
        throw Error('当前工作流有未保存的修改，请先在网页保存再切换。')
      const loaded=await target.load()
      const state=loaded?.activeState??loaded?.initialState
      if(!Array.isArray(state?.nodes)||!state.nodes.length)throw Error('目标工作流没有可读取的节点，未切换。')
      const data=JSON.parse(JSON.stringify(state))
      const expected=JSON.stringify(data.nodes.map(n=>[String(n.id),n.type]).sort())
      check()
      if(exact().length!==1||exact()[0]!==target)throw Error('目标已变化，请刷新工作流列表。')
      if(flow.isModified){
        if(!request.save||flow.isTemporary||!store.saveWorkflow)throw Error('当前画布刚被修改，请手动保存。')
        const ok=await store.saveWorkflow(flow)
        check()
        if(ok===false||flow.isModified!==false)throw Error('页面未确认保存，已停止切换。')
      }
      if(flow.isModified!==false||exact().length!==1||exact()[0]!==target)throw Error('保存状态或目标变化，已停止切换。')
      const ok=await app.loadGraphData(data,true,true,target)
      const actual=JSON.stringify((app.graph?._nodes||[]).map(n=>[String(n.id),n.type]).sort())
      if(ok===false||current()?.path!==request.path||actual!==expected)
        throw Error('无法核实切换后的路径或节点，请检查网页并重新读取。')
      return {ok:true,path:request.path,count:app.graph._nodes.length,token:fingerprint()}
    }
    // Compare the prompt the page prepares with the values that are visible.
    // Never bypass the host's normal submission path or return the full prompt.
    // MiniMax H3 Easy's graphToPrompt hook serializes a few localized
    // options as fixed machine values. Only accept known ordered pairs.
    function h3Option(node,key,display,saved){
      if(node.type!=='MiniMaxH3Easy')return false
      return (key==='mode'&&((display==='参考生视频'&&saved==='reference')||
        (display==='图生或首尾帧'&&saved==='image')))||
        (key==='keyframe_role'&&display==='首帧优先'&&saved==='first')||
        (key==='ref_image_size'&&display==='1K 面积（约1MP）'&&saved==='1k')
    }
    // Opt-in single-image flow. Bind the confirmation to this exact execution
    // graph, allowing only the positive text to change during planning.
    async function singleImage(output,byId,id){
      const fail=()=>{throw Error('单图模式只支持标准单张文生图。请核对正向 CLIP、模型、采样器、尺寸和输出。')}
      const unique=type=>{
        const keys=Object.keys(output).filter(k=>output[k].class_type===type)
        if(keys.length!==1)fail()
        return keys[0]
      }
      const edge=(k,name,source,slot=0)=>{
        const ref=output[k]?.inputs?.[name]
        if(!Array.isArray(ref)||ref.length!==2||String(ref[0])!==source||ref[1]!==slot)fail()
      }
      const board=request.referenceBoard===true
      const model=unique('CheckpointLoaderSimple'),latent=unique(board?'VAEEncode':'EmptyLatentImage')
      const save=unique('SaveImage'),decode=unique('VAEDecode')
      const advanced=Object.values(output).some(n=>n.class_type==='SamplerCustomAdvanced')
      const sampler=unique(advanced?'SamplerCustomAdvanced':'KSampler')
      const guider=advanced?unique('CFGGuider'):sampler
      const schedule=advanced?unique('BasicScheduler'):sampler
      const clips=Object.keys(output).filter(k=>output[k].class_type==='CLIPTextEncode')
      if(clips.length!==2||!clips.includes(id)||Object.keys(output).length!==(advanced?11:7)+(board?2:0))fail()
      if(typeof output[model].inputs.ckpt_name!=='string')fail()
      for(const k of clips)edge(k,'clip',model,1)
      const text=output[id].inputs.text
      if(typeof text!=='string'||byId.get(id)?.widgets?.find(w=>w.name==='text')?.value!==text)fail()
      edge(guider,'positive',id)
      edge(guider,'negative',clips.find(k=>k!==id))
      edge(guider,'model',model)
      if(advanced){
        edge(sampler,'guider',guider)
        edge(sampler,'sigmas',schedule)
        edge(sampler,'sampler',unique('KSamplerSelect'))
        edge(sampler,'noise',unique('RandomNoise'))
        edge(schedule,'model',model)
      }
      edge(sampler,'latent_image',latent)
      edge(decode,'samples',sampler)
      edge(decode,'vae',model,2)
      edge(save,'images',decode)
      let size=latent
      if(board){
        const load=unique('LoadImage')
        size=unique('ImageScale')
        edge(latent,'pixels',size)
        edge(latent,'vae',model,2)
        edge(size,'image',load)
        const path=output[load].inputs.image
        const denoise=output[schedule].inputs.denoise
        if(typeof path!=='string'||byId.get(load)?.widgets?.find(w=>w.name==='image')?.value!==path||
           typeof denoise!=='number'||!(denoise>0&&denoise<1)||output[size].inputs.crop!=='center')fail()
        if(request.task==='run'&&(!request.chain||!/^[a-f0-9]{64}\.png$/.test(path)||path!==request.boardName))
          throw Error('分镜参考图与本次确认不一致，未提交。')
      }
      const {width,height}=output[size].inputs
      const batch_size=board?1:output[latent].inputs.batch_size
      const {steps}=output[schedule].inputs
      if(batch_size!==1||![width,height,steps].every(x=>Number.isInteger(x)&&x>0)||
        width>2048||height>2048||width*height>1048576||steps>40)fail()
      const signature=Object.keys(output).sort().map(k=>{
        const {class_type,inputs}=output[k]
        return [k,class_type,k===id?{...inputs,text:''}:inputs]
      })
      const bytes=new TextEncoder().encode(JSON.stringify(signature))
      const hash=[...new Uint8Array(await crypto.subtle.digest('SHA-256',bytes))].join('-')
      if(request.task==='run'&&(hash!==request.single.hash||!text.trim()||text!==request.single.text))
        throw Error('单图提交前工作流或提示词有变化，已阻止提交。')
      if(request.chain){
        if(typeof api?.apiURL!=='function')throw Error('图片页未提供原图读取接口。')
        const canonical=Object.keys(output).sort().map(k=>[k,output[k].class_type,Object.entries(output[k].inputs).sort(([a],[b])=>a<b?-1:a>b?1:0)])
        const proof=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify(canonical))))).join('-')
        return {hash,width,height,steps,save,proof}
      }
      return {hash,width,height,steps}
    }
    async function reviewPrompt(entries){
      if(!capabilities.prompt)return null
      const built=await app.graphToPrompt()
      if(fingerprint()!==token)throw Error('构建提交图时画布已切换，请重新读取。')
      const output=built?.output
      if(!output||typeof output!=='object'||Array.isArray(output))throw Error('网页未返回有效提交图。')
      const mismatches=[],mapped=[],warnings=[],blockers=[],count=Object.keys(output).length
      if(request.videoSave){
        const save=output[request.videoSave]
        const resolve=v=>Array.isArray(v)&&v.length===2&&Number.isInteger(v[1])&&v[1]>=0&&Object.hasOwn(output,v[0])?output[v[0]]:null
        const create=resolve(save?.inputs?.video)
        const seen=new Set()
        function reachesGenerator(node){
          if(!node||seen.has(node))return false
          seen.add(node)
          return node.class_type==='MiniMaxH3Easy'||Object.values(node.inputs||{}).some(v=>reachesGenerator(resolve(v)))
        }
        const saves=Object.values(output).filter(n=>/^Save/.test(n?.class_type))
        if(saves.length!==1||save?.class_type!=='SaveVideo'||create?.class_type!=='CreateVideo'||
            !reachesGenerator(resolve(create.inputs?.images)))blockers.push('H3 未连到唯一的视频保存节点')
      }
      if(request.boundMedia){
        const id=request.boundMedia,loader=output[id]
        const generators=Object.values(output).filter(n=>n?.class_type==='MiniMaxH3Easy')
        const input=generators[0]?.inputs
        const media=input?.media
        if(loader?.class_type!=='MiniMaxH3EasyMediaLoader'||typeof loader.inputs?.media_state!=='string'||
           generators.length!==1||!['reference','参考生视频'].includes(input?.mode)||
           !Array.isArray(media)||media.length!==2||String(media[0])!==id||media[1]!==0)
          blockers.push('请核对唯一 H3 参考生视频节点与 #'+id+' 媒体列表的连接')
      }
      for(const n of graph._nodes){
        const inputs=output[String(n.id)]?.inputs
        if(n.type==='LoadVideo'&&inputs&&!inputs.file&&!inputs.video)
          warnings.push('#'+n.id+' 未发现视频文件')
        if(n.type==='MiniMaxH3Easy'&&inputs&&!inputs.h3_bundle)
          warnings.push('#'+n.id+' 未发现 H3 模型输入')
      }
      // Check the actual execution graph, even for widgets filtered out of the
      // editable snapshot or inside a subgraph. Never send model names back.
      const byId=new Map(graph._nodes.map(n=>[String(n.id),n]))
      const placeholder=key=>/^UNKNOWN(?:_\d+)?$/i.test(key)
      const selfLift=Object.values(output).some(n=>n?.class_type==='SelfLiftAvatarH3Sampler')
      for(const [id,node] of Object.entries(output)){
        const inputs=node?.inputs||{}
        const label='#'+text(id)
        const live=byId.get(id)
        if(Object.keys(inputs).some(placeholder)||live?.widgets?.some(w=>placeholder(w?.name)))
          blockers.push(label+' 含 UNKNOWN 占位参数，请检查缺失节点')
        if(node?.class_type==='SelfLiftAvatarH3Sampler'){
          // The server validates this enum even while its control is hidden.
          const key='highres_tiling_mode'
          const widget=live?.widgets?.find(w=>w.name===key)
          const mode=inputs[key]
          if((Object.hasOwn(inputs,key)||widget)&&
            (!String(mode??'').trim()||Array.isArray(widget?.options?.values)&&!widget.options.values.includes(mode)))
            blockers.push(label+' 请展开 highres_tiling，选择有效的 highres_tiling_mode（如 Global stream）')
        }
        if(node?.class_type==='MiniMaxH3Easy'&&['reference','参考生视频','image','图生或首尾帧'].includes(inputs.mode)){
          // Inspect only this generator's connected loader. Other H3 loaders
          // in a combined graph may intentionally have no local media.
          const source=v=>Array.isArray(v)&&v.length===2&&Number.isInteger(v[1])&&v[1]>=0&&
            Object.hasOwn(output,v[0])?output[v[0]]:null
          const loader=source(inputs.media)
          const missing=v=>v==null||(typeof v==='string'&&/^(?:无|未选择|none|null|undefined)?$/i.test(v.trim()))
          const model=source(inputs.h3_bundle)
          const ref=['reference','参考生视频'].includes(inputs.mode)
          const field=ref?'ref2va_model':'fl2va_model'
          const chosen=v=>source(v)||(typeof v==='string'&&!missing(v))
          if(!model||model.class_type==='MiniMaxH3EasyLoader'&&!chosen(model.inputs?.[field]))
            blockers.push(label+' 未连接或未选择对应模式的 H3 模型')
          if(model?.class_type==='MiniMaxH3EasyLoader'){
            const settings=model.inputs||{}
            const modelId='#'+text(inputs.h3_bundle[0])
            for(const key of ['text_encoder','video_vae','audio_vae']){
              if(!Object.hasOwn(settings,key))continue
              const value=settings[key]
              if(!chosen(value)||typeof value==='string'&&
                /(?:^|[\\/])(?:Anima-3\.8B-expanded_adapter|ace_1\.5_vae)\.safetensors$/i.test(value.trim()))
                blockers.push(modelId+' 请检查 H3 的 '+key+'，当前为空或不兼容的默认值')
            }
          }
          // A graph may have valid IMAGE wiring while LoadImage still
          // carries ComfyUI's default example. Never expose the media path.
          if(loader?.class_type==='MiniMaxH3EasyMediaLoader'){
            for(const [key,link] of Object.entries(loader.inputs||{})){
              if(!/^images(?:_[2-9])?$/.test(key))continue
              // This hosted loader advertises IMAGE sockets but rejects the
              // keyword at runtime. Only block the observed SelfLift family.
              if(source(link)){
                const message='#'+text(inputs.media[0])+' 的 '+key+' 直连可能被 H3 后端拒绝。请断开该线并使用媒体加载器的“上传媒体”'
                if(selfLift&&key==='images')blockers.push(message)
                else warnings.push(message)
              }
              const origin=source(link)
              if(origin?.class_type!=='LoadImage')continue
              const file=origin.inputs?.image
              const imageId='#'+text(link[0])
              if(link[1]!==0||(!source(file)&&(typeof file!=='string'||missing(file)||
                /^example\.png(?: \[input\])?$/i.test(file.trim()))))
                blockers.push(imageId+' 请先上传或选择实际参考图')
            }
          }
          if(!loader)blockers.push(label+' 未连接参考素材')
          else if(loader.class_type==='MiniMaxH3EasyMediaLoader'){
            const media=loader.inputs||{}
            const linked=Object.entries(media).some(([k,v])=>/^images(?:_[2-9])?$/.test(k)&&source(v))
            if(!linked){
              let list=media.media_state
              if(typeof list==='string'&&list.trim()){
                try{list=JSON.parse(list)}catch{list=false}
              }
              const kinds=ref?['images','videos']:['images']
              const present=kinds.some(k=>Array.isArray(list?.[k])&&list[k].some(v=>{
                const file=typeof v==='string'?v:v?.filename
                return typeof file==='string'&&!missing(file)
              }))
              if(!present){
                const unknown=!missing(list)&&(!list||typeof list!=='object'||Array.isArray(list)||
                  kinds.some(k=>list[k]!=null&&(!Array.isArray(list[k])||list[k].length)))
                const reason=unknown?' 无法核对参考素材，请检查加载节点':ref?' 缺少参考图或参考视频':' 缺少首尾帧图片'
                blockers.push(label+reason+' #'+text(inputs.media[0]))
              }
            }
          }else warnings.push(label+' 自定义参考素材来源需人工核对')
        }
        if(node?.class_type==='CheckpointLoaderSimple'){
          const ckpt=inputs.ckpt_name
          const linked=Array.isArray(ckpt)&&ckpt.length===2&&Object.hasOwn(output,ckpt[0])&&Number.isInteger(ckpt[1])&&ckpt[1]>=0
          if(!linked&&(typeof ckpt!=='string'||/^(?:none|null|undefined)?$/i.test(ckpt.trim())))
            blockers.push(label+' 未选择基础模型')
        }
      }
      let compared=0,skipped=0
      for(const {n,field,w} of entries){
        if(field.meta)continue
        const inputs=output[String(n.id)]?.inputs
        if((request.videoSave||request.changes||inputs)&&n.type==='MiniMaxH3Easy'&&field.name==='prompt'&&
          (output[String(n.id)]?.class_type!=='MiniMaxH3Easy'||typeof inputs?.prompt!=='string')){
          mismatches.push('#'+n.id+' 缺少可核对的 H3 提示词')
          continue
        }
        if(!inputs||!Object.hasOwn(inputs,field.name)||Array.isArray(inputs[field.name])){skipped++;continue}
        compared++
        if(w.value===inputs[field.name])continue
        const normalized=output[String(n.id)].class_type==='MiniMaxH3Easy'&&
          h3Option(n,field.name,w.value,inputs[field.name])
        if(normalized)mapped.push('#'+n.id+' '+field.name+' → '+inputs[field.name])
        else mismatches.push('#'+n.id+' '+field.name)
      }
      let positive=null
      if(request.identify&&request.task==='review'){
        const guides=Object.values(output).filter(n=>['CFGGuider','KSampler'].includes(n?.class_type))
        const source=guides[0]?.inputs?.positive
        if(guides.length!==1||!Array.isArray(source)||source[1]!==0)throw Error('找不到唯一的正向连接，请手动检查提交图。')
        positive=String(source[0])
      }
      const image=positive||request.single?await singleImage(output,byId,positive||request.single.id):null
      return {count,compared,skipped,mismatches,mapped,warnings,blockers,image,positive}
    }
    // Bind recovery to the submitted topology, even after a fresh read.
    // Retain no text fields or raw error messages in this comparison.
    const recoveryKey=()=>JSON.stringify([token,nodes.map(n=>[n.id,n.type,n.inputs,
      n.meta.find(f=>f.name==='@模式')?.value,n.fields.find(f=>f.name==='batch_size'&&typeof f.value==='number')?.value,
      n.fields.find(f=>f.name==='highres_tiling'&&typeof f.value==='boolean')?.value])])
    if(request.diagnosis){
      const d=request.diagnosis
      if(!activeJob?.confirmed||!activeJob.terminal||!activeJob.failure||activeJob.api!==api||
         activeJob.ticket!==d.ticket||activeJob.id!==d.id||activeJob.runKey!==recoveryKey()||
         activeJob.failure.node!==d.node||activeJob.failure.kind!==d.kind)
        throw Error('失败回执或画布已变化，请刷新状态并重新核对。')
    }
    if(request.handoff||request.diagnosis||request.task==='review'||request.task==='run'){
      if(offline)throw Error('工作流文件不支持运行。')
      const current=nodes.map(n=>[n.id,n.type,n.fields.map(f=>[f.name,f.value]),n.meta.map(f=>[f.name,f.value]),n.inputs.map(i=>[i.name,i.from,i.slot])])
      if(request.expected!==JSON.stringify(current))throw Error('画布参数或连线已变化，请重新读取后再操作。')
      if(request.diagnosis&&!request.changes&&!request.select)return {ok:true}
    }
    if(request.task==='review'||request.task==='run'){
      const report=await reviewPrompt(refs.values())
      if(request.task==='run'&&request.chain&&(!request.single||report?.image?.proof!==request.chain.proof||report.image.save!==request.chain.save))
        throw Error('单图执行参数有变化，请重新核对。')
      if(request.boundMedia&&!report)throw Error('本页无法核对交接素材，已停止提交。')
      if((request.single||request.identify)&&(!report?.image||report.mismatches.length||report.blockers.length||report.warnings.length))
        throw Error('单图检查未通过，请先核对提交图。')
      if(request.task==='review'){
        if(!report)throw Error('此页未开放提交图接口。')
        return {ok:true,...report}
      }
      if(report&&!report.count)throw Error('提交图为空，未运行。')
      if(report?.blockers.length)throw Error('已阻止提交。'+report.blockers.slice(0,6).join('、'))
      if(report?.mismatches.length)throw Error('提交值与界面不同，未运行。请核对 '+report.mismatches.slice(0,6).join('、'))
      if(fingerprint()!==token||[...refs.values()].some(({w,field})=>w.value!==field.value))
        throw Error('运行检查期间参数有变化，未提交。请重新读取。')
    }
    if(request.task){
      if(offline)throw Error('工作流文件不支持运行。')
      let job=window[slot]
      // An editor can outlive an extension reload. Refresh obsolete listeners
      // only when starting a new, unlocked job. Never discard pending tickets.
      const obsolete=request.task==='run'&&job&&job.version!==9&&!job.active&&!job.waiting&&!job.sending
      if(!job||obsolete||job.graph!==graph||job.api!==api||job.flow!==flow){
        if(request.task!=='status'&&request.task!=='run')throw Error('执行环境已变更。')
        job?.clear?.()
        const listeners=[]
        // Until the queue response supplies an ID, keep events separate by prompt.
        // A start event alone never grants permission to interrupt a job.
        const validId=v=>typeof v==='string'&&/^[\w.:_-]{1,180}$/.test(v)?v:''
        // Only pass the category to the extension. Never forward server error text.
        const blocked=/余额不足|积分不足|算力不足|不足以支付|欠费|无权限|登录失效|请先登录|鉴权失败|参数错误|参数无效|模型不存在|缺少模型|模型缺失|审核不通过|违规|已取消|已中断|insufficient (balance|credits)|invalid (input|parameter|model)|unauthorized|forbidden|cancelled|interrupted|missing required|model not found/i
        const transient=/返回失败|响应失败|请求失败|提交失败|网络异常|网络错误|网络连接|超时|failed to fetch|network(?:error| error)|timed? ?out|connection (reset|refused)|bad gateway|service unavailable/i
        const candidates=new Map()
        const empty=()=>({id:'',phase:'尚未提交任务',time:0,active:false,waiting:false,stopping:false,
          sending:false,confirmed:false,ambiguous:false,ticket:'',terminal:false,failure:null,picture:undefined})
        job={version:9,api,graph,flow,...empty(),
          status(){
            const {phase,time,active,id,stopping,confirmed,ticket,sending,waiting,failure}=this
            return {ok:true,phase,time,active,id,stopping,confirmed,ticket,sending,waiting:waiting||sending,failure,ambiguous:this.ambiguous,
              candidates:waiting&&!sending&&!id?[...candidates.values()].map(({id,phase})=>({id,phase})):[]}
          },
          begin(){
            candidates.clear()
            Object.assign(this,empty(),{ticket:crypto.randomUUID(),sending:true,waiting:true,time:Date.now(),phase:'已调用编辑器排队，等待页面回执，平台受理待确认'})
          },
          bind(id){
            if(!validId(id))throw Error('缺少有效任务编号。')
            Object.assign(this,{id,confirmed:true,phase:'已排队，等待执行'},candidates.get(id))
            candidates.clear()
          },
          async submit(runKey,saveNode,video){
            this.video=video
            this.begin()
            this.runKey=runKey
            this.saveNode=saveNode
            let result
            try{result=await app.queuePrompt(0,1)}catch(e){
              const hint=/timeout|timed out|超时/i.test(e?.name+' '+e?.message)?'排队请求超时':
                /fetch|network|offline|网络/i.test(e?.message)?(/Failed to fetch/i.test(e?.message)?'排队连接异常（Failed to fetch）':'排队连接异常'):'排队接口异常'
              if(blocked.test(e?.message)){
                this.ambiguous=true
                this.phase='提交被拒绝，请核对余额、权限、参数及模型。'
                return
              }
              this.phase=hint+'，受理状态未知，请核对任务和账单。'
              return
            }finally{this.sending=false}
            // Accept only unambiguous string IDs from the queue response.
            // A numeric 19-digit ID would already have lost precision.
            const ids=new Set([result,result?.data].flatMap(r=>[validId(r?.prompt_id),validId(r?.promptId),
              ...[r?.taskId,r?.task_id].map(v=>typeof v==='string'&&/^\d{15,24}$/.test(v)?v:'')]).filter(Boolean))
            const id=ids.size===1?[...ids][0]:''
            // Conflicting or rounded IDs can still represent a paid job.
            // Keep them out of the automatic retry path, even on an error.
            const reason=[result,result?.data].flatMap(r=>[r,r?.error,r?.message,r?.msg,r?.error?.message])
              .filter(v=>typeof v==='string').map(v=>v.slice(0,2048)).join(' ')
            const rejected=blocked.test(reason)
            this.ambiguous=rejected||[result,result?.data].some(r=>
              typeof r==='number'||typeof r==='string'&&r.length>0&&(!transient.test(r)||/\d{15,}/.test(r))||
              [r?.prompt_id,r?.promptId,r?.task_id,r?.taskId].some(v=>v!=null&&v!==''))
            // Some frontends return false even after POST /prompt was accepted.
            // Preserve any early events and prevent an unconfirmed resubmission.
            if(ids.size>1)this.phase='排队返回的编号不一致，请对照平台账单。'
            else if(id&&!result?.error)this.bind(id)
            else if(rejected)this.phase='提交被拒绝，请核对余额、权限、参数及模型。'
            else if(transient.test(reason))this.phase='排队返回失败，受理状态待核对。'
            else if(result===false||result?.error)this.phase='编辑器返回'+(result===false?' false':'错误')+'，提交结果待核对，请先查网页任务列表，勿重复提交。'
            else this.phase=(result===true?'编辑器返回 true':result==null?'编辑器返回空值':'排队返回格式未识别')+'，页面未返回任务编号，请对照网页任务列表核对回执。'
          },
          match(id,ticket){
            if(!this.waiting||this.sending||this.id||ticket!==this.ticket||!candidates.has(id))throw Error('目标回执已变化，请刷新状态。')
            this.bind(id)
          },
          release(ticket){
            if(!ticket||ticket!==this.ticket||this.sending||!(this.waiting||this.active))throw Error('任务状态已变化，请刷新状态。')
            candidates.clear()
            Object.assign(this,empty(),{phase:'已结束本次跟踪，未向页面发送中断或重试。',time:Date.now()})
          },
          clear(){for(const [k,h] of listeners)api?.removeEventListener?.(k,h)}
        }
        window[slot]=job
        if(capabilities.events)for(const k of ['execution_start','executing','progress','executed','execution_success','execution_error','execution_interrupted']){
          const h=e=>{
            const d=e?.detail||{},id=validId(d.prompt_id)
            if(!id||!job.ticket||job.terminal||(!job.waiting&&!job.active)||(job.id&&job.id!==id))return
            const s=job.confirmed?job:candidates.get(id)||{id,active:false,waiting:true}
            if(s.terminal||s.stopping&&['execution_start','executing','progress'].includes(k))return
            if(k==='executed'){
              const files=job.video?['videos','gifs','images'].flatMap(key=>Array.isArray(d.output?.[key])?d.output[key]:[]):d.output?.images
              if(!job.saveNode||String(d.node)!==job.saveNode||!Array.isArray(files))return
              const file=files[0],name=file?.filename,folder=file?.subfolder??''
              const clean=x=>typeof x==='string'&&x.length<512&&!/[\\:%?#\x00-\x1f]/.test(x)&&!x.split('/').some(p=>!p||p==='.'||p==='..')
              const valid=files.length===1&&file?.type==='output'&&clean(name)&&!name.includes('/')&&(job.video?/\.(mp4|webm)$/i:/\.png$/i).test(name)&&
                (folder===''||clean(folder))
              s.picture=valid&&s.picture===undefined?{node:job.saveNode,filename:name,subfolder:folder}:null
              if(!job.confirmed){
                candidates.set(id,s)
                if(candidates.size>20)candidates.delete(candidates.keys().next().value)
              }
              return
            }
            if(k==='execution_start'){
              if(s.active)return
              s.phase='正在执行'
            }else if(k==='executing'){
              if(d.node==null)return
              s.phase='执行节点 #'+text(d.node)
            }else if(k==='progress'){
              if(!Number.isFinite(d.value)||!Number.isFinite(d.max)||d.max<=0||d.value<0||d.value>d.max)return
              s.phase='当前节点 '+Math.round(d.value*100/d.max)+'%'
            }else{
              s.terminal=true
              s.stopping=false
              if(k==='execution_success')s.phase='执行完成'
              if(k==='execution_interrupted')s.phase='已中断'
              if(k==='execution_error'){
                // Keep raw exceptions (paths, prompts or keys) inside the page.
                const reason=[d.exception_type,d.exception_message,d.message].filter(v=>typeof v==='string').map(v=>v.slice(0,2048)).join(' ')
                const [kind,message]=/unsupported H3 block patch/i.test(reason)?['h3patch','H3 全局分块与模型补丁不兼容']:
                  /MiniMaxH3EasyMediaLoader.*unexpected keyword argument ['"]images['"]/i.test(reason)?['h3media','H3 媒体加载器拒绝 images 直连']:
                  /OutOfMemoryError|out of memory|显存不足|显存溢出/i.test(reason)?['memory','内存或显存不足']:
                  /FileNotFoundError|no such file|file not found|找不到文件/i.test(reason)?['file','找不到文件']:
                  /shape mismatch|shapes cannot be multiplied|size mismatch|尺寸不匹配/i.test(reason)?['shape','输入尺寸或模型不匹配']:
                  /missing required input|required input is missing|缺少必需输入/i.test(reason)?['input','缺少必需输入']:
                  !blocked.test(reason)&&transient.test(reason)?['network','网络或响应失败']:
                  ['other','请在网页查看错误详情']
                const node=String(d.node_id??'')
                s.failure={node:/^\d{1,16}$/.test(node)?node:'?',kind}
                s.phase='节点 #'+s.failure.node+' 失败 · '+message
              }
            }
            s.active=!s.terminal
            s.waiting=false
            s.time=Date.now()
            if(!job.confirmed){
              candidates.set(id,s)
              if(candidates.size>20)candidates.delete(candidates.keys().next().value)
            }
          }
          api.addEventListener(k,h);listeners.push([k,h])
        }
      }
      if(request.task==='status')return job.status()
      if(request.task==='finishVideoWatch'){
        // Settle only this extension's local watcher, never send a ComfyUI event.
        if(!job.video||!job.confirmed||job.id!==request.id||job.ticket!==request.ticket||
          job.sending||job.stopping||job.failure||job.saveNode!==request.node||
          job.terminal&&job.phase!=='执行完成')throw Error('视频任务或回执已变化，未更改跟踪。')
        if(!job.terminal)Object.assign(job,{waiting:false,active:false,terminal:true,phase:'执行完成',time:Date.now()})
        return job.status()
      }
      if(request.task==='match'){job.match(request.id,request.ticket);return job.status()}
      if(request.task==='release'){
        if(request.ifNoEvidence){
          const s=job.status()
          if(s.active||s.sending||s.confirmed||s.id||s.candidates.length)
            throw Error('刚收到执行事件，请重新核对。')
        }
        job.release(request.ticket)
        return job.status()
      }
      if(request.task==='stop'){
        if(!capabilities.stop||!job.confirmed||!job.active||!job.id||request.id!==job.id||request.ticket!==job.ticket||job.stopping)throw Error('目标任务已变化、编号未核实或已请求中断。')
        job.stopping=true
        job.phase='已请求中断，等待回执'
        try{await api.interrupt(job.id)}catch{
          if(job.active&&job.id===request.id)job.phase='中断状态未知，请检查网页任务列表。'
        }
        return job.status()
      }
      if(request.task!=='run'||!capabilities.run||!capabilities.events)throw Error('页面未开放完整提交与事件接口。')
      if(app.processingQueue)throw Error('网页已有提交请求正在处理，请稍后核对任务列表。')
      if(job.active||job.sending||job.waiting)throw Error('已有任务或请求等待确认，未重复提交。')
      if(navigator.onLine===false)throw Error('当前编辑器已离线，未提交生成。')
      const runKey=recoveryKey()
      queueEntered=true
      await Promise.race([job.submit(runKey,request.chain?.save||request.videoSave,!!request.videoSave),new Promise(resolve=>setTimeout(resolve,2500))])
      return job.status()
    }
    if(request.upload){
      const {id,name,old,filename,mime,encoded}=request.upload
      const ref=refs.get(JSON.stringify([id,name]))
      if(!ref?.field.drop||ref.w.value!==old)throw Error('加载节点或素材已变化，请重新读取。')
      if(!mime.startsWith(name+'/')||!/^(image\/(png|jpeg|webp|gif)|video\/(mp4|webm|quicktime)|audio\/(mpeg|wav|x-wav|ogg|mp4|flac))$/.test(mime)||
          !filename||/[\\/\x00-\x1f]/.test(filename)||!encoded||encoded.length>24*1024*1024)throw Error('不支持该素材格式或文件过大。')
      const data=new DataTransfer()
      const bytes=Uint8Array.from(atob(encoded),c=>c.charCodeAt(0))
      data.items.add(new File([bytes],filename,{type:mime}))
      const event=new DragEvent('drop',{dataTransfer:data,cancelable:true})
      // Only hand the file to this loader. A generic canvas drop may replace an entire workflow.
      const batch=request.upload.batch===true
      // A failure in onDragDrop is before any queue request. Only signal a
      // retry after the loader has settled, with a verified unchanged field.
      const network=/Upload failed: (?:Failed to fetch|NetworkError|network request failed)/i
      const notices=()=>[...document.querySelectorAll('[role=alert],[role=status],[data-sonner-toast],.p-toast-message,li')].filter(x=>x.getClientRects().length&&network.test(x.innerText))
      const oldNotices=batch?new Set(notices()):null
      let timer
      const expired='页面没有确认素材变更。请在网页核对上传状态，勿重复提交。'
      try{
        const result=await Promise.race([ref.n.onDragDrop(event),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error(expired)),batch?120000:45000)})])
        if(result===false&&!(batch&&notices().some(x=>!oldNotices.has(x))))throw Error('页面拒绝拖入素材。')
      }catch(e){
        if(batch&&ref.w.value===old&&/^(Failed to fetch|NetworkError when attempting to fetch resource\.?|Network request failed)$/i.test(e?.message))
          return {ok:true,uploadFailed:true}
        throw e
      }finally{clearTimeout(timer)}
      for(let i=0;i<80 && ref.w.value===old;i++){
        await new Promise(r=>setTimeout(r,125))
        if(batch&&ref.w.value===old&&i%8===7&&notices().some(x=>!oldNotices.has(x)))
          return {ok:true,uploadFailed:true}
      }
      if(!graph._nodes.includes(ref.n)||!ref.n.widgets.includes(ref.w)||ref.w.value===old||!valueOK(ref.w.value)||!ref.w.value)throw Error(expired)
      return {ok:true,value:ref.w.value}
    }
    if(request.structure){
      if(typeof graph.serialize!=='function')throw Error('当前画布未开放工作流导出。')
      const capture=()=>JSON.parse(JSON.stringify(graph.serialize()))
      const before=capture()
      const response=data=>jsonWire?{ok:true,json:JSON.stringify(data)}:{ok:true,data}
      if(request.structure==='read')return response(before)
      if(request.structure!=='replace'||typeof graph.configure!=='function')throw Error('当前版本只支持结构预览。')
      // Chrome can reorder dictionary keys when crossing the extension boundary.
      const canonical=obj=>JSON.stringify(obj,(_,v)=>v && typeof v==='object' && !Array.isArray(v)
        ? Object.fromEntries(Object.keys(v).sort().map(k=>[k,v[k]])) : v)
      if(canonical(before)!==canonical(request.before))throw Error('画布有变化，已停止结构操作，请重新预览。')
      const verify=g=>canonical({
        nodes:g.nodes.map(n=>[n.id,n.type,n.mode??0,n.widgets_values??[]]).sort(),
        links:g.links.map(l=>Array.isArray(l)?l.slice(0,6):[l.id,l.origin_id,l.origin_slot,l.target_id,l.target_slot,l.type,l.parentId]).sort(),
        routes:(g.reroutes||g.extra?.reroutes||[]).map(r=>[r.id,r.parentId,r.pos,[...r.linkIds].sort()]).sort(),
        extensions:(g.extra?.linkExtensions||[]).map(e=>[e.id,e.parentId]).sort(),
        subgraphs:g.definitions?.subgraphs||[],
        groups:(g.groups||[]).map(g=>g.title).sort()
      })
      const replace=async data=>{
        const expected=verify(data)
        const missing=await graph.configure(JSON.parse(JSON.stringify(data)))
        if(missing===true || verify(capture())!==expected)throw Error('节点、参数或连线校验失败。')
      }
      graph.beforeChange?.()
      try{
        await replace(request.after)
      }catch(e){
        try{await replace(before)}catch{throw Error('无法完整还原画布，请用操作前的备份恢复。')}
        throw Error('已恢复原结构。'+e.message)
      }finally{
        graph.afterChange?.()
        graph.setDirtyCanvas?.(true,true)
      }
      return response(capture())
    }
    if(request.select){
      const matches=graph._nodes.filter(n=>request.select.includes(String(n.id)))
      const select=view.selectItems??view.selectNodes
      if(!matches.length || matches.length!==request.select.length || typeof select!=='function')
        throw Error('当前页面不支持定位这些节点。')
      await select.call(view,matches,false)
      const actual=readSelection()
      if(fingerprint()!==token||actual.length!==matches.length||!request.select.every(id=>actual.includes(id)))
        throw Error('页面未选中全部指定节点，请重新读取。')
      view.centerOnNode?.(matches[0])
      view.setDirty?.(true,true)
      return {ok:true,selected:actual}
    }
    const seen=new Set()
    const jobs=request.changes.map(({id,name,old,value})=>{
      const key=JSON.stringify([id,name]), ref=refs.get(key)
      if (!ref || seen.has(key) || ref.w.value!==old) throw Error('#'+id+' '+name+' 已变化或不可编辑，请重新读取。')
      seen.add(key)
      const f=ref.field
      const restoringColor=request.undo && name==='@配色' && /^(#[a-f0-9]{3,8})?\/(#[a-f0-9]{3,8})?$/i.test(value)
      if (!valueOK(value) || typeof value!==typeof old || (f.maxLength && value.length>f.maxLength) || (f.choices && !f.choices.includes(value) && !restoringColor) ||
          (typeof value==='number' && ((f.int && !Number.isInteger(value)) ||
            (f.min!=null && value<f.min) || (f.max!=null && value>f.max)))) throw Error(name+' 的值不符合节点要求。')
      return {...ref,old,value,hadDoc:ref.h3Text&&h3Doc(ref.n)!=null}
    })
    if(request.testPrompt&&(!request.handoff||jobs.length!==1||!jobs[0].h3Text||!capabilities.prompt))
      throw Error('试写只支持一个可核对的 H3 提示词。')
    const nativeInput=w=>{
      const el=w.inputEl||w.element
      if(/^(TEXTAREA|INPUT)$/.test(el?.tagName))return el
      const fields=el?.querySelectorAll?.('textarea')
      return fields?.length===1?fields[0]:null
    }
    function promptMatches(j,value){
      if(!j.h3Text)return true
      const doc=h3Doc(j.n),el=nativeInput(j.w)
      try{
        const overlay=overlayFor(j.n)
        return (doc==null?!j.hadDoc:plainDoc(doc,value))&&(!el||el.value===value)&&
          (overlay?overlayText(overlay)===value:!j.overlay)
      }catch{return false}
    }
    async function set(j,v) {
      const {n,w,h3Text}=j
      const before=w.value,el=h3Text?nativeInput(w):w.inputEl||w.element
      const doc=h3Text?h3Doc(n):null
      if(doc!=null&&!plainDoc(doc,before)&&!plainDoc(doc,v))throw Error('H3 提示词已在页面中修改，请重新读取。')
      if(h3Text&&el&&(el.value!==before&&el.value!==v||el.disabled||el.readOnly||el.type==='password'))
        throw Error('H3 原始输入框不可写或内容已变化，请核对。')
      if(h3Text){
        const box=overlayFor(n)
        if(j.overlay&&!box)throw Error('H3 编辑框已关闭，请重新读取。')
        if(box){
          const current=overlayText(box)
          if(current!==j.old&&current!==j.value)throw Error('H3 编辑框内容已变化，请核对。')
          if(current!==v){
            const event={bubbles:true,composed:true,inputType:'insertReplacementText',data:v}
            if(!box.dispatchEvent(new InputEvent('beforeinput',{...event,cancelable:true})))
              throw Error('H3 编辑器拒绝修改，请在页面核对提示词。')
            if(overlayFor(n)!==box||overlayText(box)!==current||fingerprint()!==token)
              throw Error('H3 编辑框已更换，请重新读取。')
            box.textContent=v
            box.dispatchEvent(new InputEvent('input',event))
          }
          j.overlay=box
        }
      }
      // H3 can update the native value without firing input. Detect a real
      // notification during assignment, rather than inferring it from equality.
      let notified=false
      const notice=()=>{if(el.value===v)notified=true}
      if(h3Text)el?.addEventListener?.('input',notice,true)
      try{
        if(!j.overlay||w.value!==v)w.value=v
        if (w._state && typeof w._state==='object' && 'value' in w._state) w._state.value=v
        if(typeof v==='string'&&/^(TEXTAREA|INPUT)$/.test(el?.tagName)&&(el.value!==v||h3Text&&!notified)){
          if(el.value!==v)el.value=v
          if(!notified)el.dispatchEvent(new Event('input',{bubbles:true}))
        }
      }finally{if(h3Text)el?.removeEventListener?.('input',notice,true)}
      if(doc!=null&&!j.overlay){
        const live=h3Doc(n)
        if(plainDoc(live,before)&&before!==v)live.text=live.parts[0].text=v
      }
      await w.callback?.(v,view,n,[0,0],undefined)
      if(!offline&&w.name==='media_state'){
        n.properties??={}
        n.properties.media_loader_state=v
        await n.__h3MediaLoaderWidget?.setValue?.(v)
      }
    }
    const done=[]
    const checked=Symbol('verified prompt test')
    graph.beforeChange?.()
    try {
      for (const j of jobs) {
        if (j.w.value!==j.old) throw Error(j.field.name+' 受其他参数影响，请分开调整。')
        done.push(j)
        await set(j,j.value)
      }
      const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms))
      if(!offline)await pause(100)
      if(!offline&&jobs.some(j=>!j.field.meta)){
        for(let pass=0;pass<3;pass++){
          if(fingerprint()!==token)throw Error('操作期间画布已切换。')
          const stale=[]
          for(const {w,n,field,value} of jobs){
            if(field.meta||typeof w.serializeValue!=='function')continue
            const saved=await w.serializeValue(n,n.widgets.indexOf(w))
            if(saved!==undefined&&saved!==value)stale.push('#'+n.id+' '+field.name)
          }
          const report=await reviewPrompt(jobs)
          for(const j of jobs){
            if(j.h3Text&&(j.w.value!==j.value||!promptMatches(j,j.value)))
              stale.push('#'+j.n.id+' H3 结构化提示词')
          }
          if(request.handoff&&report?.compared!==jobs.length)
            throw Error(jobs.some(j=>j.field.name==='media_state')?'提交图缺少媒体列表，无法确认原图交接。':'提交图缺少待核对的节点参数，已停止操作。')
          const bad=[...new Set([...stale,...(report?.mismatches||[])])]
          if(!bad.length)break
          if(pass===2)throw Error('节点显示值与提交值不一致，请检查 '+bad.join('、')+'。')
          await pause(150*(pass+1))
        }
      }
      if(fingerprint()!==token)throw Error('操作期间画布已切换。')
      for (const j of jobs) {
        if(!promptMatches(j,j.value))
          throw Error('H3 结构化提示词与提交值不一致。')
        if (j.w.value!==j.value || (!j.field.meta && !j.n.widgets.includes(j.w)) || !graph._nodes.includes(j.n))
          throw Error(j.field.name+' 未能保持新值。')
      }
      // A test uses the real write and verification path, then restores under
      // the same page lock, even if the side panel closes during the check.
      if(request.testPrompt)throw checked
    } catch(e) {
      let failed=false
      for (const j of done.reverse()) {
        try{
          if(fingerprint()!==token||!graph._nodes.includes(j.n)){failed=true;continue}
          if(j.w.value===j.old&&promptMatches(j,j.old))continue
          if(j.w.value!==j.value&&j.w.value!==j.old){failed=true;continue}
          await set(j,j.old)
        }catch{failed=true}
      }
      const prompts=done.filter(j=>j.h3Text)
      if(!failed&&prompts.length){
        try{
          if(request.testPrompt)await new Promise(resolve=>setTimeout(resolve,150))
          for(const {w,n,old} of prompts){
            if(typeof w.serializeValue!=='function')continue
            const restored=await w.serializeValue(n,n.widgets.indexOf(w))
            if(restored!==undefined&&restored!==old)failed=true
          }
          const report=await reviewPrompt(prompts)
          if(report?.compared!==prompts.length||report.mismatches.length)failed=true
        }catch{failed=true}
      }
      const incomplete=failed||done.some(j=>j.w.value!==j.old||!promptMatches(j,j.old))
      if(e===checked&&!incomplete)return {ok:true,restored:true}
      const reason=e===checked?'试写通过，但无法确认恢复。':e.message
      throw Error(reason+(incomplete?' 请检查画布，部分值可能未恢复。':' 已恢复原参数。'))
    } finally {
      graph.afterChange?.()
      graph.setDirtyCanvas?.(true,true)
      view.setDirty?.(true,true)
    }
    return {ok:true}
  } catch(e) { return {error:String(e.message || e),...(request?.task==='run'&&!queueEntered?{beforeQueue:true}:{})} }
  finally {unlock?.()}
}
