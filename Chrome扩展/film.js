// Entirely local. The caller explicitly decides whether any sampled frame is sent.
const once=(target,event,ms=15000)=>new Promise((resolve,reject)=>{
  const done=err=>{
    clearTimeout(timer);target.removeEventListener(event,ok);target.removeEventListener('error',bad)
    if(err)reject(err);else resolve()
  }
  const ok=()=>done(),bad=()=>done(Error('无法读取媒体，请检查编码或文件。'))
  const timer=setTimeout(bad,ms)
  target.addEventListener(event,ok);target.addEventListener('error',bad)
})
export async function openVideo(file){
  if(!file?.size||file.size>2**31)throw Error('请选择 2 GiB 以内的本地短片。')
  const v=document.createElement('video')
  v.playsInline=true;v.muted=true;v.preload='auto'
  const loaded=once(v,'loadeddata')
  v.src=URL.createObjectURL(file)
  try{
    await loaded
    if(v.duration===Infinity){await seek(v,1e7);await seek(v,0)}
    if(!v.videoWidth||!Number.isFinite(v.duration)||v.duration<=0)throw Error('视频没有可用时长。')
    return v
  }catch(e){release(v);throw e}
}
export function release(v){
  v.pause()
  URL.revokeObjectURL(v.src)
  v.removeAttribute('src')
  v.load()
}
async function seek(v,t){
  if(Math.abs(v.currentTime-t)<.001&&v.readyState>=2)return
  const ready=once(v,'seeked')
  v.currentTime=t
  await ready
}
export function fit(ctx,v,w,h){
  const r=Math.min(w/v.videoWidth,h/v.videoHeight)
  const x=v.videoWidth*r,y=v.videoHeight*r
  ctx.fillStyle='#000';ctx.fillRect(0,0,w,h)
  ctx.drawImage(v,(w-x)/2,(h-y)/2,x,y)
}
export async function sample(file,n=6,expected={}){
  const v=await openVideo(file)
  try{
    const frames=[],w=v.videoWidth,h=v.videoHeight
    const c=document.createElement('canvas'),ctx=c.getContext('2d',{willReadFrequently:true})
    c.width=Math.max(1,Math.round(480*w/Math.max(w,h)))
    c.height=Math.max(1,Math.round(480*h/Math.max(w,h)))
    let last,black=0,changes=0
    for(let i=0;i<n;i++){
      const t=v.duration*(i+.5)/n
      await seek(v,t)
      fit(ctx,v,c.width,c.height)
      const pixels=ctx.getImageData(0,0,c.width,c.height).data
      let brightness=0,diff=0
      for(let j=0;j<pixels.length;j+=16){
        brightness+=pixels[j+1]
        if(last)diff+=Math.abs(pixels[j+1]-last[j+1])
      }
      if(brightness*16/pixels.length<6)black++
      if(last&&diff*16/pixels.length>1)changes++
      last=pixels
      frames.push({time:+t.toFixed(2),url:c.toDataURL('image/jpeg',.83)})
    }
    const issues=[]
    if(black)issues.push(black+' 帧接近全黑')
    if(!changes)issues.push('未见明显运动')
    if(expected.seconds&&Math.abs(v.duration-expected.seconds)>.1)issues.push('时长偏差')
    const dims={'9:16':[720,1280],'16:9':[1280,720],'1:1':[720,720]}[expected.ratio]
    if(dims&&expected.quality==='720P'&&(w!==dims[0]||h!==dims[1]))issues.push('画幅尺寸偏差')
    if(expected.ratio&&Math.abs(w/h-expected.ratio.split(':').reduce((a,b)=>a/b))>.015)issues.push('宽高比不同')
    const audio=v.webkitAudioDecodedByteCount>0?'已解码音轨':'音轨未确认'
    const summary=[w+'×'+h,v.duration.toFixed(2)+' 秒',changes+'/'+(n-1)+' 处变化',audio,...issues].join(' · ')
    return {frames,summary,duration:v.duration,changes,black,width:w,height:h}
  }finally{release(v)}
}
export async function compose({clips,voice,ratio,canvas,progress,signal,onClipDone}){
  if(!clips.length)throw Error('请先导入片段。')
  const type=['video/mp4;codecs=avc1.42E01F,mp4a.40.2','video/webm;codecs=vp8,opus','video/webm'].find(t=>MediaRecorder.isTypeSupported(t))
  if(!type)throw Error('浏览器没有可用的视频编码器。')
  const audio=new AudioContext(),mix=audio.createMediaStreamDestination()
  const [w,h]={'9:16':[720,1280],'16:9':[1280,720],'1:1':[720,720]}[ratio]
  canvas.width=w;canvas.height=h;canvas.hidden=false
  const ctx=canvas.getContext('2d'),stream=canvas.captureStream(24)
  stream.addTrack(mix.stream.getAudioTracks()[0])
  const rec=new MediaRecorder(stream,{mimeType:type,videoBitsPerSecond:4800000})
  const chunks=[],videos=[]
  rec.ondataavailable=e=>{if(e.data.size)chunks.push(e.data)}
  let track,closing=false
  try{
    await audio.resume()
    if(voice){
      const buffer=await audio.decodeAudioData(await voice.arrayBuffer())
      track=audio.createBufferSource()
      track.buffer=buffer;track.connect(mix)
    }
    // Keep only the current and next decoder alive for long timelines.
    const prepare=async index=>{
      const clip=clips[index]
      signal.throwIfAborted()
      const v=await openVideo(clip.file)
      if(closing||signal.aborted){release(v);throw Error('合成已经停止。')}
      videos[index]=v
      if(!Number.isFinite(clip.start)||!Number.isFinite(clip.end)||clip.start<0||clip.end<=clip.start||clip.end>v.duration+.02)
        throw Error('请检查片段起止秒数。')
      const src=audio.createMediaElementSource(v),gain=audio.createGain()
      gain.gain.value=track?.buffer?.duration>0 ? .25 : 1
      src.connect(gain);gain.connect(mix)
      await seek(v,clip.start)
      v.muted=false
      return v
    }
    let prepared=await prepare(0)
    const ended=once(rec,'stop',Math.ceil(clips.reduce((sum,c)=>sum+c.end-c.start,0)*2000)+30000)
    ended.catch(()=>{})
    rec.start(1000);track?.start()
    for(const [i,clip] of clips.entries()){
      const v=prepared
      const next=i+1<clips.length?prepare(i+1).catch(error=>({error})):null
      const {end,caption}=clips[i]
      progress('正在合成 '+(i+1)+' / '+clips.length)
      signal.throwIfAborted()
      await v.play()
      const deadline=Date.now()+(end-v.currentTime)*2000+10000
      do{
        signal.throwIfAborted()
        if(document.hidden||Date.now()>deadline)throw Error('页面已切换或解码超时，请保持前台重新合成。')
        fit(ctx,v,w,h)
        if(caption){
          ctx.font='bold 36px sans-serif';ctx.textAlign='center';ctx.lineWidth=6
          ctx.strokeStyle='#000c';ctx.fillStyle='white'
          const lines=(caption.match(/.{1,17}/gu)||[]).slice(0,3)
          lines.forEach((line,k)=>{
            const y=h-64-(lines.length-k-1)*48
            ctx.strokeText(line,w/2,y,w-40);ctx.fillText(line,w/2,y,w-40)
          })
        }
        await new Promise(r=>setTimeout(r,25))
      }while(v.currentTime<end&&!v.ended)
      v.pause()
      release(v);delete videos[i]
      onClipDone?.(i+1)
      if(next){
        prepared=await next
        if(prepared.error)throw prepared.error
      }
    }
    rec.stop();await ended
    if(!chunks.length)throw Error('未产生视频数据。')
    return new Blob(chunks,{type:rec.mimeType})
  }finally{
    closing=true
    if(rec.state!=='inactive')rec.stop()
    videos.forEach(release)
    stream.getTracks().forEach(t=>t.stop())
    await audio.close()
  }
}

// Decode the last frame actually included in the cut, at native resolution.
export async function tailFrame(file,end){
  const v=await openVideo(file)
  try{
    const until=Math.min(v.duration,end||v.duration)
    await seek(v,Math.max(0,until-.01))
    const c=document.createElement('canvas')
    c.width=v.videoWidth;c.height=v.videoHeight
    c.getContext('2d').drawImage(v,0,0)
    const png=await new Promise(ok=>c.toBlob(ok,'image/png'))
    if(!png||png.size>18*1024*1024)throw Error('不能提取可上传的尾帧，请检查素材。')
    return png
  }finally{release(v)}
}
