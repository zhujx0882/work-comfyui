import {createServer} from 'node:http'
import {readFileSync} from 'node:fs'
import {spawn} from 'node:child_process'
import assert from 'node:assert/strict'
let recent=1,queued=false,pending=false,late=0
let clip=readFileSync(process.argv[2]),posts=0,downloads=0,leaks=0
const choices=(k,choices)=>({input:{required:{[k]:[choices,{}]}}})
const defs={
    FixtureOnly:{},SaveImage:{},
    UNETLoader:choices('unet_name',['CobijadaH3_Hybrid_int8.safetensors','minimax_h3_ref2va.safetensors']),
    CLIPLoader:choices('clip_name',['qwen3vl_32b_minimax_h3_int8_convrot.safetensors']),
    VAELoader:choices('vae_name',['minimax_h3_video_vae_int8.safetensors','minimax_h3_audio_vae_fp32.safetensors']),
    LoraLoaderModelOnly:choices('lora_name',['h3_fl2v_turbo_4step.safetensors'])
}
for(let k of 'MiniMaxH3SigmaShift MiniMaxH3ImageToVideo RandomNoise BasicGuider KSamplerSelect BasicScheduler SamplerCustomAdvanced VAEDecode VAEDecodeAudio CreateVideo SaveVideo LoadImage'.split(' ')) defs[k]={}
const server=createServer(async(req,res)=>{
    const url=new URL(req.url,'http://localhost'),path=url.pathname
    const send=v=>{res.setHeader('Content-Type','application/json');res.end(JSON.stringify(v))}
    if(path=='/leak'){leaks++;return send({})}
    if(path=='/redirect'){res.writeHead(302,{Location:'/leak'});return res.end()}
    assert.equal(req.headers.authorization,'Basic '+Buffer.from('yanhuo:mock').toString('base64'))
    if(path.startsWith('/object_info/')){
        const name=decodeURIComponent(path.slice(13))
        return send(defs[name]?{[name]:defs[name]}:{})
    }
    if(path=='/object_info')return send(defs)
    if(path=='/history'){assert.equal(url.searchParams.get('max_items'),'1');return send({['id-'+recent]:{}})}
    if(path=='/recent'){recent++;return send({})}
    if(path=='/hold') {queued=true;return send({})}
    if(path=='/late') {late=2;return send({})}
    if(path=='/queue' && late>0 && --late===0)pending=true
    if(path=='/pending') {pending=true;return send({})}
    if(path=='/free') {pending=false;queued=false;return send({})}
    if(path=='/queue')return send({queue_running:queued?[[0,'another-job']]:[],queue_pending:pending?[[0,"next-job"]]:[]})
    if(path=='/counts')return send({posts,downloads,leaks})
    if(path=='/prompt'){
        let raw='';for await(let part of req)raw+=part
        let {prompt,prompt_id}=JSON.parse(raw)
        if(prompt['1'].class_type=='SaveImage')return send({prompt_id})
        assert.equal(prompt['8'].inputs.length,124)
        assert.equal(prompt['16'].inputs.fps,24)
        assert.equal(prompt['17'].class_type,'SaveVideo')
        if(++posts==1)return send({})
        return send({prompt_id})
    }
    if(path.startsWith('/history/'))return send({[path.slice(9)]:{outputs:{17:{images:[{filename:'still.png',type:'output'},{filename:'clip.mp4',type:'output'}]}},status:{completed:true}}})
    if(path=='/view' && url.searchParams.get('filename')=='still.png')return res.end(readFileSync('Assets/Studio.png'))
    if(path=='/view'){downloads++;return res.end(clip)}
    res.writeHead(404);res.end()
})
server.listen(0,'127.0.0.1',()=>{
    let proc=spawn('./dist/tests',['http://127.0.0.1:'+server.address().port],{stdio:'inherit'})
    proc.on('exit',code=>{server.close();process.exitCode=code??1})
})
