// Keep the source format and unknown metadata intact. Never infer names on unknown nodes.
export function fileGraph(data,name) {
  const names={
    CLIPTextEncode:['text'], KSampler:['seed','control_after_generate','steps','cfg','sampler_name','scheduler','denoise'],
    EmptyLatentImage:['width','height','batch_size'],EmptySD3LatentImage:['width','height','batch_size'],
    SaveImage:['filename_prefix'],CheckpointLoaderSimple:['ckpt_name'], LoraLoader:['lora_name','strength_model','strength_clip']
  }
  const nodes=[], links=new Map()
  const widget=(obj,k,name)=>({name,get value(){return obj[k]},set value(v){obj[k]=v}})
  if (Array.isArray(data?.nodes)) {
    for (const l of data.links || []) links.set(l.id ?? l[0],{origin_id:l.origin_id ?? l[1]})
    for (const n of data.nodes) {
      const vals=n.widgets_values ?? []
      const labels=Object.hasOwn(names,n.type) && names[n.type].length===vals.length ? names[n.type] : []
      const widgets=Object.keys(vals).filter(k=>!Array.isArray(vals) || labels[k]).map(k=>widget(vals,k,Array.isArray(vals)?labels[k]:k))
      nodes.push({id:n.id,title:n.title,type:n.type,inputs:n.inputs,widgets})
    }
  } else {
    const items=Object.entries(data?.prompt && typeof data.prompt==='object'?data.prompt:data || {})
    for (const [id,n] of items) {
      if (!n?.class_type || !n.inputs) throw Error('请导入 ComfyUI 工作流 JSON 或 API 格式 JSON。')
      const widgets=[],inputs=[]
      for (const [k,v] of Object.entries(n.inputs)) {
        if (Array.isArray(v) && v.length===2) {
          const link=links.size
          links.set(link,{origin_id:v[0]})
          inputs.push({name:k,link})
        } else widgets.push(widget(n.inputs,k,k))
      }
      nodes.push({id,title:n._meta?.title,type:n.class_type,widgets,inputs})
    }
  }
  if (!nodes.length || nodes.some(n=>n.id==null) || new Set(nodes.map(n=>String(n.id))).size!==nodes.length) throw Error('没有可识别的节点，或 ID 重复。')
  return {data,name,graph:{_nodes:nodes,links}}
}
