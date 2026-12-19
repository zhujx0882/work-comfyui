// Keep the source format and unknown metadata intact. Never infer names on unknown nodes.
export function fileGraph(data,name) {
  const names={
    CLIPTextEncode:['text'], KSampler:['seed','control_after_generate','steps','cfg','sampler_name','scheduler','denoise'],
    EmptyLatentImage:['width','height','batch_size'],EmptySD3LatentImage:['width','height','batch_size'],
    SaveImage:['filename_prefix'],CheckpointLoaderSimple:['ckpt_name'], LoraLoader:['lora_name','strength_model','strength_clip'],
    BasicScheduler:['scheduler','steps','denoise'], KSamplerSelect:['sampler_name'],
    RandomNoise:['noise_seed','control_after_generate'], FluxGuidance:['guidance'],
    CLIPTextEncodeFlux:['clip_l','t5xxl','guidance'],JjkText:['text'],Note:['note'],
    WanVideoTextEncode:['positive_prompt','negative_prompt','force_offload'],
    ImageResizeAdvanced:['width','height',null,null,null,null],
    WanVideoImageClipEncode:['generation_width','generation_height','num_frames','force_offload'],
    WanVideoSampler:['steps','cfg','shift','seed','control_after_generate','force_offload','scheduler','riflex_freq_index','denoise_strength'],
    SeedVR2:['model','seed','control_after_generate','new_resolution','batch_size'],
    SeedVR2BlockSwap:['blocks_to_swap','use_non_blocking','offload_io_components'],
    SeedVR2ExtraArgs:['tiled_vae','vae_tile_size','vae_tile_overlap','preserve_vram','cache_model','enable_debug'],
    ImageScaleToTotalPixels:['upscale_method','megapixels','resolution_steps'],Int:['value'],
    'ImageResize+':['width','height','interpolation','method','condition','multiple_of'],
    LoadImage:['image',null],VAELoader:['vae_name'],UNETLoader:['unet_name','weight_dtype'],
    DualCLIPLoader:['clip_name1','clip_name2','type','device'],SeedGenerator:['seed','control_after_generate'],
    RH_Prompter:['prompt','seed','control_after_generate'],RH_Translator:['prompt','seed','control_after_generate','advanced_options'],
    ImpactSwitch:['select','sel_mode'],TextCombinerTwo:['text1','text2']
  }
  const nodes=[], links=new Map()
  const widget=(obj,k,name)=>({name,get value(){return obj[k]},set value(v){obj[k]=v}})
  // Some exports serialize the same control by index, by name and as a
  // structured prompt. Edit only when these sources agree. Never flatten
  // dialogue, asset references or other rich text into a plain string.
  function fileWidget(node,index,name){
    const values=node.widgets_values,named=node.widgets_values_named
    const mirror=named&&Object.hasOwn(named,name)
    if(mirror&&named[name]!==values[index])return null
    const doc=name==='prompt'&&node.properties?.minimax_h3_prompt_reference_doc
    if(doc&&(doc.version!==1||doc.text!==values[index]||!Array.isArray(doc.parts)||
      doc.parts.length!==1||doc.parts[0]?.type!=='text'||doc.parts[0].text!==doc.text))return null
    return {name,get value(){return values[index]},set value(v){
      if(mirror&&named[name]!==values[index]||doc&&(doc.text!==values[index]||doc.parts[0].text!==values[index]))
        throw Error('同一参数有多份不同记录，请重新导入文件。')
      values[index]=v
      if(mirror)named[name]=v
      if(doc)doc.text=doc.parts[0].text=v
    }}
  }
  if (Array.isArray(data?.nodes)) {
    const subs=new Map((data.definitions?.subgraphs || []).map(g=>[g.id,g]))
    const uses=new Map()
    for(const g of [data,...subs.values()])for(const n of g.nodes||[])uses.set(n.type,(uses.get(n.type)||0)+1)
    function visit(g,prefix='',parent=null){
      for(const l of g.links || []){
        const id=l.id ?? l[0], from=l.origin_id ?? l[1]
        links.set(prefix+id,{origin_id:prefix+from,source:from,slot:l.origin_slot ?? l[2]})
      }
      for (const n of g.nodes) {
        const vals=n.widgets_values ?? []
        let labels=Object.hasOwn(names,n.type) && names[n.type].length===vals.length ? names[n.type] : []
        if(n.type==='LoadImage'&&Array.isArray(vals)&&vals.length===1&&typeof vals[0]==='string')labels=['image']
        if(Array.isArray(vals)&&['MiniMaxH3Easy','MiniMaxH3EasyImagePromptWriterV3'].includes(n.type)){
          const keys=(n.inputs||[]).filter(i=>i.widget).map(i=>i.widget.name)
          if(keys.length===vals.length&&keys.filter(k=>k==='prompt').length===1&&
             typeof n.widgets_values_named?.prompt==='string'&&
             (n.properties?.minimax_h3_prompt_reference_doc||
               n.type==='MiniMaxH3Easy'&&new Set(keys).size===keys.length&&
               keys.every((k,i)=>k&&Object.hasOwn(n.widgets_values_named,k)&&vals[i]===n.widgets_values_named[k])))
            labels=keys.map(k=>k==='prompt'?k:null)
          if(n.type==='MiniMaxH3Easy'&&keys.length===vals.length&&new Set(keys).size===keys.length){
            const allowed=['seconds','resolution','aspect_ratio']
            labels=keys.map((k,i)=>allowed.includes(k)&&Object.hasOwn(n.widgets_values_named||{},k)&&
              vals[i]===n.widgets_values_named[k]&&(k==='seconds'?Number.isFinite(vals[i]):typeof vals[i]==='string')?k:labels[i])
          }
        }
        // SelfLift serializes an extra seed control. Never align the remaining
        // positions against the shorter widget input list.
        if(n.type==='SelfLiftAvatarH3Sampler'&&Array.isArray(vals)&&
           n.inputs?.filter(i=>i.widget)[0]?.widget?.name==='seed'&&Number.isSafeInteger(vals[0])&&
           vals[0]===n.widgets_values_named?.seed&&typeof vals[1]==='string'&&vals[1]===n.widgets_values_named.control_after_generate)
          labels=['seed']
        const widgets=Object.keys(vals).filter(k=>Array.isArray(vals)?labels[k]:!['videopreview','choose video to upload'].includes(k)).map(k=>{
          const w=fileWidget(n,k,Array.isArray(vals)?labels[k]:k)
          if(!w)return null
          const bounds={steps:[1,10000],generation_width:[64,2048],generation_height:[64,29048],num_frames:[5,10000],denoise_strength:[0,1],seed:[0,Number.MAX_SAFE_INTEGER]}
          const range=Object.hasOwn(bounds,w.name)?bounds[w.name]:null
          if(range)w.options={min:range[0],max:range[1],precision:w.name==='denoise_strength'?2:0}
          if(n.type==='MiniMaxH3Easy'){
            if(w.name==='seconds')w.options={min:1,max:10,precision:0}
            const choices={resolution:['480P','720P'],aspect_ratio:['1:1','16:9','9:16']}[w.name]
            if(Array.isArray(choices)&&choices.includes(w.value))w.options={values:choices}
          }
          return w
        }).filter(Boolean)
        const inputs=(n.inputs||[]).map(i=>{
          if(i.link==null)return i
          const key=prefix+i.link, l=links.get(key)
          // A promoted subgraph widget uses its inner default only without a parent override.
          if(parent && l && l.source===g.inputNode?.id && g.inputs?.[l.slot]?.name===i.name &&
             parent.properties?.proxyWidgets?.some(pair=>String(pair[0])===String(n.id) && pair[1]===i.name) &&
             !parent.inputs?.some(x=>x.link!=null)){
            return {...i,link:null}
          }
          return {...i,link:key}
        })
        const sub=subs.get(n.type)
        const id=prefix+n.id
        nodes.push({id,title:sub?.name,type:n.type,inputs,widgets,layout:n})
        // Shared definitions may affect several instances. Do not edit their internals.
        if(sub && uses.get(n.type)===1 && !Object.keys(vals).length && prefix.split(':').length<10)
          visit(sub,id+':',n)
      }
    }
    visit(data)
  } else {
    const items=Object.entries(data?.prompt && typeof data.prompt==='object'?data.prompt:data || {})
    for (const [id,n] of items) {
      if (!n?.class_type || !n.inputs) throw Error('请导入 ComfyUI 工作流 JSON 或 API 格式 JSON。')
      const widgets=[],inputs=[]
      for (const [k,v] of Object.entries(n.inputs)) {
        if (Array.isArray(v) && v.length===2) {
          const link=links.size
          links.set(link,{origin_id:v[0],slot:v[1]})
          inputs.push({name:k,link})
        } else widgets.push(widget(n.inputs,k,k))
      }
      nodes.push({id,title:n._meta?.title,type:n.class_type,widgets,inputs})
    }
  }
  if (!nodes.length || nodes.some(n=>n.id==null) || new Set(nodes.map(n=>String(n.id))).size!==nodes.length) throw Error('没有可识别的节点，或 ID 重复。')
  return {data,name,graph:{_nodes:nodes,links}}
}
