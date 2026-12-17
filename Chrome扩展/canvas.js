// Runs in the selected document. Only proposed values cross into the page.
// The offline editor supplies a local graph with the same widget interface.
export async function canvas(request = {}, offline = null) {
  try {
    if (!offline && (location.protocol !== 'https:' || !/(^|\.)runninghub\.(cn|ai)$/i.test(location.hostname))) return null
    const surfaces=offline?[]:Array.from(document.querySelectorAll('canvas'))
    const apps = offline ? [offline] : [
      window.comfyAPI?.app?.app, window.comfyAPI?.app, window.app, window.comfyApp,
      window.LGraphCanvas?.active_canvas, window.LiteGraph?.LGraphCanvas?.active_canvas,
      ...surfaces.flatMap(c => [c.data,c.graphcanvas,c.graphCanvas])
    ]
    const candidates=apps.filter(a=>Array.isArray(a?.graph?._nodes))
    const graphs=new Set(candidates.filter(a=>a.graph._nodes.length).map(a=>a.graph))
    if(graphs.size>1)throw Error('同一个页面检测到多个画布，请先单独打开目标工作流。')
    const app=candidates.find(a=>graphs.has(a.graph))
    if(!app)return {empty:candidates.length>0,surfaces:surfaces.length}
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
    const token = [tag(graph), flow?.path || flow?.name || '', ...graph._nodes.map(tag)].join('|')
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
      for (const i of n.inputs || []) {
        if (i?.link == null) continue
        const l = graph.links?.get?.(i.link) ?? graph.links?.[i.link]
        inputs.push({name:text(i.name),from:String(l?.origin_id ?? '?')})
      }
      for (const w of n.widgets || []) {
        const name=w?.name
        if (!name || typeof name !== 'string' || secret.test(name) || name.length>120 ||
            /button|converted-widget|password|hidden|upload/i.test(w.type) ||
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
        fields.push(field)
        refs.set(JSON.stringify([id,name]),{n,w,field})
      }
      return {id,type:text(n.type || ''),title:text(n.title || n.type || id),fields,inputs}
    })
    if(new Set(nodes.map(n=>n.id)).size!==nodes.length)throw Error('画布存在重复的节点编号，无法安全定位。')
    if(request.inspect)return {nodes:nodes.map(n=>({fields:n.fields.map(f=>({name:f.name}))}))}
    const snapshot={token,nodes,selected,name:text(offline?.name || flow?.name || document.title || 'ComfyUI')}
    if (!request.changes) return snapshot
    if (token!==request.token) throw Error('工作流已切换或节点有变化，请重新读取。')
    const seen=new Set()
    const jobs=request.changes.map(({id,name,old,value})=>{
      const key=JSON.stringify([id,name]), ref=refs.get(key)
      if (!ref || seen.has(key) || ref.w.value!==old) throw Error('#'+id+' '+name+' 已变化或不可编辑，请重新读取。')
      seen.add(key)
      const f=ref.field
      if (!valueOK(value) || typeof value!==typeof old || (f.choices && !f.choices.includes(value)) ||
          (typeof value==='number' && ((f.int && !Number.isInteger(value)) ||
            (f.min!=null && value<f.min) || (f.max!=null && value>f.max)))) throw Error(name+' 的值不符合节点要求。')
      return {...ref,old,value}
    })
    function set({n,w},v) {
      const el=w.inputEl || w.element
      w.value=v
      if (w._state && typeof w._state==='object' && 'value' in w._state) w._state.value=v
      if (typeof v==='string' && /^(TEXTAREA|INPUT)$/.test(el?.tagName) && el.value!==v) {
        el.value=v
        el.dispatchEvent(new Event('input',{bubbles:true}))
      }
      w.callback?.(v,view,n,[0,0],undefined)
    }
    const done=[]
    graph.beforeChange?.()
    try {
      for (const j of jobs) {
        if (j.w.value!==j.old) throw Error(j.field.name+' 受其他参数影响，请分开调整。')
        done.push(j)
        set(j,j.value)
      }
      await new Promise(resolve=>setTimeout(resolve,100))
      for (const j of jobs) {
        if (j.w.value!==j.value || !j.n.widgets.includes(j.w) || !graph._nodes.includes(j.n))
          throw Error(j.field.name+' 未能保持新值。')
      }
    } catch(e) {
      let failed=false
      for (const j of done.reverse()) { try {set(j,j.old)} catch {failed=true} }
      throw Error(e.message+(failed || done.some(j=>j.w.value!==j.old)?' 请检查画布，部分值可能未恢复。':' 已恢复原参数。'))
    } finally {
      graph.afterChange?.()
      graph.setDirtyCanvas?.(true,true)
      view.setDirty?.(true,true)
    }
    return {ok:true}
  } catch(e) { return {error:String(e.message || e)} }
}
