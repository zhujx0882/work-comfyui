// Runs in the selected document. Only proposed values cross into the page.
// The offline editor supplies a local graph with the same widget interface.
export async function canvas(request = {}, offline = null) {
  try {
    if (!offline && (location.protocol !== 'https:' || !/(^|\.)runninghub\.(cn|ai)$/i.test(location.hostname))) return null
    const surfaces=offline?[]:Array.from(document.querySelectorAll('canvas'))
    const rhEditor=!offline && surfaces.some(c=>c.id==='graph-canvas')
    const apps = offline ? [offline] : [
      window.comfyAPI?.app?.app, window.comfyAPI?.app, window.app, window.comfyApp,
      window.LGraphCanvas?.active_canvas, window.LiteGraph?.LGraphCanvas?.active_canvas,
      ...surfaces.flatMap(c => [c.data,c.graphcanvas,c.graphCanvas,c.__graphcanvas])
    ]
    const candidates=apps.filter(a=>Array.isArray(a?.graph?._nodes))
    const graphs=new Set(candidates.filter(a=>a.graph._nodes.length).map(a=>a.graph))
    if(graphs.size>1)throw Error('同一个页面检测到多个画布，请先单独打开目标工作流。')
    const app=candidates.find(a=>graphs.has(a.graph))
    if(!app)return {empty:candidates.length>0,surfaces:surfaces.length,rhEditor}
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
    const flow = app.extensionManager?.workflow?.activeWorkflow || app.workflowManager?.activeWorkflow
    const token = [tag(graph), flow?.path || flow?.name || '', ...graph._nodes.map(n=>String(n.id)+':'+tag(n)).sort()].join('|')
    const slot=Symbol.for('rh.workflow.assist.execution.v3')
    const api=offline?null:app.api||window.comfyAPI?.api?.api||window.api
    const activeJob=offline?null:window[slot]
    if(request.task==='status' && token===request.token && activeJob?.graph===graph && activeJob.api===api && activeJob.flow===flow)
      return activeJob.status()
    const secret = /api.?key|secret|password|passphrase|access.?key|token|authorization|cookie|密钥|密码|令牌|凭证/i
    const valueOK = v => typeof v === 'boolean' ||
      (typeof v === 'number' && Number.isFinite(v) && Math.abs(v)<=Number.MAX_SAFE_INTEGER) ||
      (typeof v === 'string' && v.length<=16000 && !/sk-[a-z0-9_-]{14,}|^data:|bearer\s+\S+|https?:\/\/\S+[?&](?:token|key|signature)=/i.test(v))
    const text = v => secret.test(String(v)) || !valueOK(String(v)) ? '…' : String(v).slice(0,160)
    const refs = new Map()
    const selection=view.selected_nodes
    const selected = selection instanceof Map ? [...selection.keys()].map(String)
      : selection instanceof Set ? [...selection].map(n=>String(n?.id ?? n))
      : Object.keys(selection || {})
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
      for (const w of n.widgets || []) {
        const name=w?.name
        if (!name || typeof name !== 'string' || name.startsWith('@') || secret.test(name) || name.length>120 ||
            /button|converted-widget|password|upload/i.test(w.type) || (/hidden/i.test(w.type)&&name!=='media_state') ||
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
        refs.set(JSON.stringify([id,name]),{n,w,field})
      }
      const ports=items=>(items||[]).map((slot,i)=>({i,name:text(slot.name),type:text(slot.type)}))
      return {id,type:text(n.type || ''),title:text(layout?.title || n.title || n.type || id),fields,inputs,meta,
        ports:{in:ports(n.inputs),out:ports(layout?.outputs || n.outputs)}}
    })
    if(new Set(nodes.map(n=>n.id)).size!==nodes.length)throw Error('画布存在重复的节点编号，无法安全定位。')
    const capabilities={run:!offline&&typeof app.queuePrompt==='function',events:typeof api?.addEventListener==='function',
      media:nodes.flatMap(n=>n.fields).filter(f=>f.media).length,drop:nodes.flatMap(n=>n.fields).filter(f=>f.drop).length,
      stop:typeof api?.interrupt==='function'&&api.interrupt.length>=1,export:typeof graph.serialize==='function',structure:typeof graph.configure==='function'}
    if(request.inspect)return {rhEditor,capabilities,nodes:nodes.map(n=>({fields:n.fields.map(f=>({name:f.name}))}))}
    const snapshot={token,nodes,selected,rhEditor,capabilities,name:text(offline?.name || flow?.name || document.title || 'ComfyUI')}
    if (!request.changes && !request.select && !request.structure && !request.task && !request.upload) return snapshot
    if (token!==request.token) throw Error('工作流已切换或节点有变化，请重新读取。')
    if(request.task){
      if(offline)throw Error('工作流文件不支持运行。')
      let job=window[slot]
      if(!job||job.graph!==graph||job.api!==api||job.flow!==flow){
        if(request.task!=='status'&&request.task!=='run')throw Error('执行环境已变更。')
        job?.clear?.()
        const listeners=[]
        // Until the queue response supplies an ID, keep events separate by prompt.
        // A start event alone never grants permission to interrupt a job.
        const validId=v=>typeof v==='string'&&/^[\w.:_-]{1,180}$/.test(v)?v:''
        const candidates=new Map()
        const empty=()=>({id:'',phase:'尚未提交任务',time:0,active:false,waiting:false,stopping:false,
          sending:false,confirmed:false,ticket:'',terminal:false,failure:null})
        job={api,graph,flow,...empty(),
          status(){
            const {phase,time,active,id,stopping,confirmed,ticket,sending,waiting,failure}=this
            return {ok:true,phase,time,active,id,stopping,confirmed,ticket,sending,waiting:waiting||sending,failure,
              candidates:waiting&&!sending&&!id?[...candidates.values()].map(({id,phase})=>({id,phase})):[]}
          },
          begin(){
            candidates.clear()
            Object.assign(this,empty(),{ticket:crypto.randomUUID(),sending:true,waiting:true,time:Date.now(),phase:'已请求运行，等待页面回执'})
          },
          bind(id){
            if(!validId(id))throw Error('缺少有效任务编号。')
            Object.assign(this,{id,confirmed:true,phase:'已排队，等待执行'},candidates.get(id))
            candidates.clear()
          },
          async submit(){
            this.begin()
            let result
            try{result=await app.queuePrompt(0,1)}catch{
              this.phase='提交状态未知，请核对网页任务列表。不会自动重试。'
              return
            }finally{this.sending=false}
            const id=validId(result?.prompt_id)||validId(result?.promptId)
            if(result===false||result?.error){
              candidates.clear()
              this.waiting=false
              this.phase='页面拒绝提交，请检查工作流。'
            }else if(id)this.bind(id)
            else this.phase='页面未返回任务编号，请对照网页任务列表核对回执。'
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
        if(capabilities.events)for(const k of ['execution_start','executing','progress','execution_success','execution_error','execution_interrupted']){
          const h=e=>{
            const d=e?.detail||{},id=validId(d.prompt_id)
            if(!id||!job.ticket||job.terminal||(!job.waiting&&!job.active)||(job.id&&job.id!==id))return
            const s=job.confirmed?job:candidates.get(id)||{id,active:false,waiting:true}
            if(s.terminal||s.stopping&&['execution_start','executing','progress'].includes(k))return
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
                s.failure={node:text(d.node_id??'?'),message:text(d.exception_message||d.message||'请在网页查看详情')}
                s.phase='节点 #'+s.failure.node+' 失败 · '+s.failure.message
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
      if(request.task==='match'){job.match(request.id,request.ticket);return job.status()}
      if(request.task==='release'){job.release(request.ticket);return job.status()}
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
      if(job.active||job.sending||job.waiting)throw Error('已有任务或请求等待确认，未重复提交。')
      const current=nodes.map(n=>[n.id,n.type,n.fields.map(f=>[f.name,f.value]),n.meta.map(f=>[f.name,f.value]),n.inputs.map(i=>[i.name,i.from,i.slot])])
      if(request.expected!==JSON.stringify(current))throw Error('画布参数或连线已变化，请重新读取后再运行。')
      await Promise.race([job.submit(),new Promise(resolve=>setTimeout(resolve,2500))])
      return job.status()
    }
    if((activeJob?.sending||activeJob?.waiting||activeJob?.active) && activeJob.graph===graph &&
        (request.changes||request.structure==='replace'||request.upload))throw Error('页面有任务执行中或等待回执，请先核对执行状态。')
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
      let timer
      const expired='页面没有确认素材变更。请在网页核对上传状态，勿重复提交。'
      try{
        const result=await Promise.race([ref.n.onDragDrop(event),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error(expired)),45000)})])
        if(result===false)throw Error('页面拒绝拖入素材。')
      }finally{clearTimeout(timer)}
      for(let i=0;i<80 && ref.w.value===old;i++)await new Promise(r=>setTimeout(r,125))
      if(!graph._nodes.includes(ref.n)||!ref.n.widgets.includes(ref.w)||ref.w.value===old||!valueOK(ref.w.value)||!ref.w.value)throw Error(expired)
      return {ok:true,value:ref.w.value}
    }
    if(request.structure){
      if(typeof graph.serialize!=='function')throw Error('当前画布未开放工作流导出。')
      const capture=()=>JSON.parse(JSON.stringify(graph.serialize()))
      const before=capture()
      if(request.structure==='read')return {ok:true,data:before}
      if(request.structure!=='replace'||typeof graph.configure!=='function')throw Error('当前版本只支持结构预览。')
      // Chrome can reorder dictionary keys when crossing the extension boundary.
      const canonical=obj=>JSON.stringify(obj,(_,v)=>v && typeof v==='object' && !Array.isArray(v)
        ? Object.fromEntries(Object.keys(v).sort().map(k=>[k,v[k]])) : v)
      if(canonical(before)!==canonical(request.before))throw Error('画布有变化，已停止结构操作，请重新预览。')
      const verify=g=>canonical({
        nodes:g.nodes.map(n=>[n.id,n.type,n.mode??0,n.widgets_values??[]]).sort(),
        links:g.links.map(l=>Array.isArray(l)?l.slice(0,5):[l.id,l.origin_id,l.origin_slot,l.target_id,l.target_slot]).sort(),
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
      return {ok:true,data:capture()}
    }
    if(request.select){
      const matches=graph._nodes.filter(n=>request.select.includes(String(n.id)))
      if(!matches.length || matches.length!==request.select.length || typeof view.selectNodes!=='function')
        throw Error('当前页面不支持定位这些节点。')
      view.selectNodes(matches,false)
      view.centerOnNode?.(matches[0])
      view.setDirty?.(true,true)
      return {ok:true}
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
      return {...ref,old,value}
    })
    async function set({n,w},v) {
      const el=w.inputEl || w.element
      w.value=v
      if (w._state && typeof w._state==='object' && 'value' in w._state) w._state.value=v
      if (typeof v==='string' && /^(TEXTAREA|INPUT)$/.test(el?.tagName) && el.value!==v) {
        el.value=v
        el.dispatchEvent(new Event('input',{bubbles:true}))
      }
      await w.callback?.(v,view,n,[0,0],undefined)
      if(!offline&&w.name==='media_state'){
        n.properties??={}
        n.properties.media_loader_state=v
        await n.__h3MediaLoaderWidget?.setValue?.(v)
      }
    }
    const done=[]
    graph.beforeChange?.()
    try {
      for (const j of jobs) {
        if (j.w.value!==j.old) throw Error(j.field.name+' 受其他参数影响，请分开调整。')
        done.push(j)
        await set(j,j.value)
      }
      await new Promise(resolve=>setTimeout(resolve,100))
      for (const j of jobs) {
        if (j.w.value!==j.value || (!j.field.meta && !j.n.widgets.includes(j.w)) || !graph._nodes.includes(j.n))
          throw Error(j.field.name+' 未能保持新值。')
      }
    } catch(e) {
      let failed=false
      for (const j of done.reverse()) { try {await set(j,j.old)} catch {failed=true} }
      throw Error(e.message+(failed || done.some(j=>j.w.value!==j.old)?' 请检查画布，部分值可能未恢复。':' 已恢复原参数。'))
    } finally {
      graph.afterChange?.()
      graph.setDirtyCanvas?.(true,true)
      view.setDirty?.(true,true)
    }
    return {ok:true}
  } catch(e) { return {error:String(e.message || e)} }
}
