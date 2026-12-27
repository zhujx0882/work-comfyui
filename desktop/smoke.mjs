globalThis.redrawSeen=0
import {createServer} from 'node:http'
import {readFileSync} from 'node:fs'
import {spawn} from 'node:child_process'
import assert from 'node:assert/strict'
const inputs=new Map(),postedGraphs=new Map()
let resumeRequests=0,resumeReview=0
let singleBoard=0,singleClip=0
let qc=0,detailQC=0,segmentQC=0
let stillPosts=0,boards=0,uploads=0,asr=0,vision=0,videoFrames=0
let recent=1,queued=false,pending=false,late=0
let clip=readFileSync(process.argv[2]),posts=0,downloads=0,leaks=0
const choices=(k,choices)=>({input:{required:{[k]:[choices,{}]}}})
const defs={
    FixtureOnly:{},SaveImage:{},EmptyFlux2LatentImage:{},Flux2Scheduler:{},CLIPTextEncode:{},
    UNETLoader:choices('unet_name',['FLUX/flux-2-klein-9b-fp8.safetensors','CobijadaH3_Hybrid_int8.safetensors','minimax_h3_ref2va_pruned_bf16.safetensors']),
    CLIPLoader:choices('clip_name',['Qwen/qwen_3_8b_fp8mixed.safetensors','qwen3vl_32b_minimax_h3_int8_convrot.safetensors']),
    VAELoader:choices('vae_name',['flux/flux2-vae.safetensors','minimax_h3_video_vae_int8.safetensors','minimax_h3_audio_vae_fp32.safetensors']),
    LoraLoaderModelOnly:choices('lora_name',['h3_fl2v_turbo_4step.safetensors','minimax_h3_ref2v_turbo_4step_v1.0_768p_comfyui_bf16.safetensors','minimax_h3_ref2v_turbo_8step_v1.0_768p_comfyui_bf16.safetensors','minimax_h3_fl2v_turbo_8step_v1.0_768p_comfyui_bf16.safetensors'])
}
for(let k of 'MiniMaxH3SigmaShift MiniMaxH3ReferenceToVideo MiniMaxH3ImageToVideo RandomNoise BasicGuider KSamplerSelect BasicScheduler SamplerCustomAdvanced VAEDecode VAEDecodeAudio CreateVideo SaveVideo LoadImage'.split(' ')) defs[k]={}
let viewSerial=0
const guideReceipts=new Set()
for(const name of 'VAEEncode SetLatentNoiseMask ImageToMask ImageCompositeMasked ReferenceLatent ImageScaleToTotalPixels TextEncodeQwenImage21 PrimitiveStringMultiline KSampler QwenImage21Cache ManualSigmas EmptyLatentImage CFGGuider ImageUpscaleWithModel ImageScale'.split(' ')) defs[name]={}
defs.UpscaleModelLoader=choices('model_name',['RealESRGAN_x4plus.safetensors'])
defs.UNETLoader.input.required.unet_name[0].push('Qwen/qwen_image_2.1_bf16.safetensors','Qwen/qwen_image_2.1_turbo_int8_convrot.safetensors')
defs.CLIPLoader.input.required.clip_name[0].push('Qwen/qwen3vl_8b_int8_convrot.safetensors')
defs.VAELoader.input.required.vae_name[0].push('Qwen/qwen_image_2.1_vae_bf16.safetensors')
defs.MiniMaxH3AddGuide={input:{required:{positive:['CONDITIONING'],latent:['LATENT'],frame_idx:['INT']},optional:{image:['IMAGE'],vae:['VAE']}}}
const longReceipts=new Set()
let fixturePID
for(const name of ['MiniMaxH3ImageToVideo','MiniMaxH3ReferenceToVideo']) {
    defs[name]={input:{required:{length:['INT',{min:5,max:3600,step:17}]}}}
}
const server=createServer(async(req,res)=>{
    const url=new URL(req.url,'http://localhost'),path=url.pathname
    const send=v=>{res.setHeader('Content-Type','application/json');res.end(JSON.stringify(v))}
    if(path==='/v1/audio/speech'){
        let body=''
        for await(const chunk of req)body+=chunk
        assert.deepEqual(JSON.parse(body),{model:'mock',voice:'river',input:'再见',speed:1,response_format:'wav'})
        assert.equal(req.headers.authorization,undefined)
        const b=Buffer.alloc(16044)
        b.write('RIFF');b.writeUInt32LE(16036,4);b.write('WAVEfmt ',8);b.writeUInt32LE(16,16)
        b.writeUInt16LE(1,20);b.writeUInt16LE(1,22);b.writeUInt32LE(16000,24);b.writeUInt32LE(32000,28)
        b.writeUInt16LE(2,32);b.writeUInt16LE(16,34);b.write('data',36);b.writeUInt32LE(16000,40)
        for(let i=0;i<8000;i++)b.writeInt16LE(Math.round(8000*Math.sin(i/6)),44+i*2)
        return res.end(b)
    }
    if(path=='/leak'){leaks++;return send({})}
    if(path=='/redirect'){res.writeHead(302,{Location:'/leak'});return res.end()}
    assert.equal(req.headers.authorization,'Basic '+Buffer.from('yanhuo:mock').toString('base64'))
    if(path.startsWith('/mirror/')){
        assert.equal(req.method,'GET')
        const graph={
            '4':{class_type:'CLIPTextEncode',inputs:{text:'海风 · 风筝\n微距'}},
            '7':{class_type:'BasicGuider',inputs:{conditioning:['103',0]}},
            '9':{class_type:'Flux2Scheduler',inputs:{steps:8}},
            '100':{class_type:'LoadImage',inputs:{image:'原图.png'}},
            '101':{class_type:'ImageScaleToTotalPixels',inputs:{image:['100',0]}},
            '102':{class_type:'VAEEncode',inputs:{pixels:['101',0]}},
            '103':{class_type:'ReferenceLatent',inputs:{latent:['102',0],conditioning:['4',0]}}
        }
        if(path==='/mirror/queue')return send({queue_running:[[9,'current',graph]],queue_pending:[[10,'waiting',graph]]})
        if(path==='/mirror/history')return send({prior:{prompt:[8,'prior',graph]},wrong:{prompt:[9,'current',graph]}})
        if(path==='/mirror/userdata'){
            assert.equal(url.searchParams.get('dir'),'workflows')
            return send(['短剧/海风 1.json','../bad.json','info.txt'])
        }
        if(decodeURIComponent(path)==='/mirror/userdata/workflows/短剧/海风 1.json')return send(graph)
        if(path==='/mirror/view'){
            assert.equal(url.searchParams.get('filename'),'原图.png')
            assert.equal(url.searchParams.get('type'),'input')
            return res.end(readFileSync('Assets/Studio.png'))
        }
        assert.fail('unexpected route '+path)
    }
    if(path==='/clear-inputs'){inputs.clear();return send({})}
    if(path==='/view' && url.searchParams.get('type')==='input'){
        const data=inputs.get(url.searchParams.get('filename'))
        if(!data){res.statusCode=404;return res.end()}
        return res.end(data)
    }
    if(path==='/imitation-counts')return send({boards,uploads,asr,vision,videoFrames})
    if(path==='/v1/tools/asr'||path==='/upload/image'){
        const parts=[]
        for await(const chunk of req)parts.push(chunk)
        const bytes=Buffer.concat(parts)
        if(path==='/v1/tools/asr'){
            assert.ok(bytes.includes('name="file"') && bytes.includes('RIFF') && bytes.includes('WAVEfmt '))
            asr++
            return send({text:'harbor narration'})
        }
        assert.ok(bytes.includes('PNG') || (bytes.includes('.jpg') && bytes.includes(Buffer.from([255,216,255]))))
        const filename=bytes.toString('latin1').match(/filename="([^"]+)"/)[1]
        const start=bytes.indexOf('\r\n\r\n')+4
        inputs.set(filename,bytes.subarray(start,bytes.lastIndexOf('\r\n--')))
        uploads++
        await new Promise(resolve=>setTimeout(resolve,60))
        return send({name:bytes.toString('latin1').match(/filename="([^"]+)"/)[1]})
    }
    if(path==='/models'){
        assert.equal(req.method,'GET')
        return send({data:[
            {id:'deepseek-flash',name:'DeepSeek-V4.1-Flash',input_modalities:['text','image'],output_modalities:['text']},
            {id:'deepseek-v4-pro',name:'DeepSeek-V4-Pro',input_modalities:['text'],output_modalities:['text']},
            {id:'new-model'}, {id:'deepseek-flash'},
            {id:'image-only',input_modalities:['image']},
            {id:'audio-only',output_modalities:['audio']},
            {id:'bad id'}
        ]})
    }
    if(path==='/chat/completions'){
        let raw='';for await(const chunk of req)raw+=chunk
        const {messages:[{content:rules},{content:prompt}]}=JSON.parse(raw)
        const answer=value=>send({choices:[{finish_reason:"stop",message:{content:JSON.stringify(value)}}]})
        if(rules.includes('单帧美术导演')){
            const data=JSON.parse(prompt)
            const cast=data.候选库.filter(a=>a.类别==='角色')
            const people=cast.map((a,i)=>({name:a.名称,zone:['左','中','右'][i%3],outfit:'黑衣',pose:'站立',hands:'双手自然垂下'}))
            const objects=data.候选库.filter(a=>a.类别==='道具').map(a=>({name:a.名称,count:a.数量||1,location:people.length?people[0].name+'右手':'桌面'}))
            return answer({frame:data.目标帧,composition:prompt.includes('QC_SINGLE442')?('长枪演练中景'+((data.本轮修正||'').includes('唯一一杆长枪')?'，沈绫右手握唯一一杆长枪':'')):data.定格依据.includes('dawn harbor')?'中景，清晨港口':'中景',people,objects,priority:[]})
        }
        if(rules.includes('影视走位导演')){
            const {shots,retry}=JSON.parse(prompt)
            if(shots[0]?.visual?.startsWith('ROUTE_PARALLEL_')){
                assert.ok(shots.length<=4)
                if(retry){
                    assert.deepEqual(shots.map(s=>s.visual.split(' ')[0]),['ROUTE_PARALLEL_2','ROUTE_PARALLEL_6'])
                    assert.ok(retry.includes('判断把握不足') && retry.includes('角色编号或数量错误'))
                }
                return answer({plans:shots.map(r=>({
                    shot:r.shot,guide:'none',cue:0,confidence:!retry&&r.visual.startsWith('ROUTE_PARALLEL_2 ')?45:95,
                    roles:[{actor:!retry&&r.visual.startsWith('ROUTE_PARALLEL_6 ')?2:1,views:['front'],evidence:r.visual}]
                }))})
            }
            assert.equal(shots.length,retry?1:2)
            if(retry)assert.ok(shots[0].visual.includes('窗前'))
            return answer({plans:shots.map(r=>({
                shot:r.shot,guide:'none',cue:0,confidence:!retry&&r.shot===2?45:95,
                roles:[{actor:1,views:r.visual.includes('窗前')?['front','back']:['front'],evidence:r.visual}]
            }))})
        }
        if(rules.includes("相邻动作时间点重复")){
            const input=JSON.parse(prompt)
            assert.equal(input.index,3)
            assert.ok(!input.shot.includes("私人对白"))
            return answer({index:3,percent:41})
        }
        if(rules.includes("分镜引用修复员")){
            const input=JSON.parse(prompt)
            assert.deepEqual(Object.keys(input).sort(),["context","props","token"])
            assert.ok(!input.context.includes("私人对白"))
            if(input.token==="银剪")return answer({action:"match",index:1,evidence:"@[银剪]"})
            return answer({action:"match",index:88,evidence:"fabrication"})
        }
        if(rules.includes('剧本精修编辑')){
            assert.ok(rules.includes('跨集') && rules.includes('未决问题'))
            return answer({script:"精修稿 "+JSON.parse(prompt).script})
        }
        if(rules.includes('影视提示词精修师')){
            assert.ok(rules.includes('跨批') && rules.includes('上一段'))
            const {shots,previous}=JSON.parse(prompt)
            if(JSON.parse(prompt).original==="ID_FENCE"){
                assert.deepEqual(JSON.parse(prompt).requiredShotIDs,[2])
                assert.equal(previous.id,undefined)
                return answer({shots:[{id:1,frame:"wrong",motion:"wrong"}]})
            }
            if(JSON.parse(prompt).original==="RESUME_TEST"){
                assert.ok(++resumeRequests<=2)
                assert.equal(shots.length,4)
            }
            if(shots[0].id>1)assert.equal(previous.motion,"track slowly")
            return answer({shots:shots.map(({id})=>({id,frame:"dawn harbor",motion:"track slowly"}))})
        }
        if(rules.includes('拍摄前分镜审核员')){
            const {shots,original,context}=JSON.parse(prompt)
            assert.ok(shots.every(row=>Array.isArray(row.cast)&&Array.isArray(row.props)&&Array.isArray(row.risks)))
            if(original.includes("小银剪")){
                if(!context.includes("上次分镜被退回"))return answer({shots:shots.map(({id})=>({id,verdict:"block",reason:"错用了上一集的地铁站"}))})
                assert.ok(!context.includes("上一集末尾"))
                assert.deepEqual(shots.map(x=>x.seconds),[12,13])
                assert.ok(shots[0].sourceBeat.includes('小银剪') && shots[1].sourceBeat.includes('秒'))
            }
            if(original.includes("SHOUT_FIX")){
                const {previous,next}=JSON.parse(prompt)
                assert.deepEqual([previous.id,...shots.map(x=>x.id),next.id],[1,2,3])
                const [shot]=shots
                assert.deepEqual(shot.offscreenSpeakers,["画外急喊者"])
                assert.deepEqual(shot.cast,["沈绫"])
                const step=shot.repairStep||0
                if(step===4){
                    assert.equal(shot.motion,"Shen ducks.")
                    return answer({shots:[{id:2,verdict:original.includes("REJECT")?"block":"pass",reason:"复审"}]})
                }
                return answer({shots:[{id:2,verdict:"fix",reason:"调整动作",...(step===3?{motion:"Shen ducks."}:{caption:"唐小满：趴下"})}]})
            }
            if(original==="RESUME_TEST"){
                assert.ok(!context.includes(original))
                resumeReview++
                const ids=shots.map(x=>x.id)
                if(resumeReview===1)assert.deepEqual(ids,[1,2,3,4])
                else if(resumeReview===2)assert.deepEqual(ids,[5,6,7,8])
                else assert.deepEqual(ids,[7])
                if(resumeReview>2 && resumeReview<6)return send({choices:[{finish_reason:"length",message:{content:"{"}}]})
                const result=shots.map(({id})=>id===7 && resumeReview===2 ? {id,verdict:42}:{id:String(id),verdict:"pass"})
                const fence=String.fromCharCode(96).repeat(3)
                return send({choices:[{finish_reason:"stop",message:{content:fence+"json\n"+JSON.stringify({shots:result.reverse()})+"\n"+fence}}]})
            }
            if(original==="NO_DROP_NEGATIVE"){
                if(!JSON.parse(prompt).retry)return answer({shots:[{id:1,verdict:"fix",caption:"母亲：开门",reason:"精简"}]})
                assert.ok(JSON.parse(prompt).errors[0].problem.includes("否定"))
                return answer({shots:[{id:1,verdict:"pass"}]})
            }
            if(original==="BLOCK")return answer({shots:[{id:1,verdict:"block",reason:"场次冲突"}]})
            if(original==="BAD_ID")return answer({shots:[{id:9,verdict:"pass"}]})
            if(original==="雨天")assert.equal(shots[0].frame,"dawn harbor")
            return answer({shots:shots.map(({id})=>id===1 ? {id,verdict:"fix",motion:"track left slowly",reason:"保持运动方向"}:{id,verdict:"pass"})})
        }
        if(rules.includes('提取美术资产'))return send({choices:[{message:{content:JSON.stringify({roles:'林舟',places:'海港',props:'红风筝'})}}]})
        if(rules.includes('中文发布编辑')){
            assert.equal(prompt,'一艘船')
            const items=Object.fromEntries(['哔哩哔哩','抖音','小红书视频','小红书图文'].map(title=>[title,{title,body:'海上划船',topics:'#海'}]))
            return send({choices:[{message:{content:JSON.stringify(items)}}]})
        }
        if(rules.includes("角色画风识别员")){
            assert.equal(prompt.length,2)
            assert.ok(prompt[1].image_url.url.startsWith("data:image/jpeg;base64,"))
            return answer({clear:true,medium:"anime",edges:"fine",shading:"soft",palette:"muted"})
        }
        if(rules.includes("自动资产复盘")){
            const info=JSON.parse(prompt[0].text)
            assert.ok(info.失败对照.length && info.当前问题 && info.当前拟送绘)
            assert.ok(prompt.slice(1).every(x=>x.image_url.url.startsWith("data:image/jpeg;base64,")))
            if(info.当前资产.includes("REDRAW_ONCE")){
                assert.ok(prompt.length>1 && info.失败对照[0].送绘提示词.includes("REDRAW_ONCE"))
            }
            return answer({diagnosis:"对照图像与描述，轮廓与构图有偏差",change:info.本轮策略+"，保留指定主体，以清晰轮廓分离关键部件。"})
        }
        if(rules.includes("资产图片质检员")){
            const pics=prompt.filter(x=>x.type==="image_url")
            assert.ok(pics.length && pics.every(x=>x.image_url.url.startsWith("data:image/jpeg;base64,")))
            const text=prompt[0].text
            if(text.includes("ANCHOR_REPAIR") && !globalThis.anchorChecked){
                globalThis.anchorChecked=true
                return answer({verdict:"fail",issues:["costume"],reason:"刘海不符"})
            }
            if((text.includes("BATCH_REPAIR") && !globalThis.batchSeen) ? (globalThis.batchSeen=true) : text.includes("BAD_PORTRAIT") || (text.includes("REDRAW_ONCE") && !globalThis.redrawSeen++))
                return answer({verdict:"fail",issues:["ghost","face","limbs","smear"],reason:"面部双轮廓"})
            if(text.includes("STYLE_DRIFT")){
                assert.ok(text.includes("Japanese 2D anime") && text.includes("低饱和色彩"))
                assert.equal(pics.length,1)
                return answer({verdict:"pass",observedMedium:"photo",issues:[],costumeOK:true,styleOK:true,angleOK:true,reason:"轮廓清晰"})
            }
            const observedMedium=text.includes("Live-action photographic portrait")?"photo":"anime"
            return answer({verdict:"pass",observedMedium,issues:[],costumeOK:true,styleOK:true,angleOK:true,reason:"轮廓清晰",identityScore:pics.length>1 ? 92:null})
        }
        if(rules.includes("影视交付复核员")){
            const first=JSON.parse(prompt.at(-1).text.slice(prompt.at(-1).text.indexOf("{")))
            assert.ok(prompt.some(x=>x.type==="image_url"))
            assert.deepEqual(Object.keys(first),["issues"])
            assert.ok(!prompt.some(x=>/历史样本 |历史失败 |上次失败引导帧|以下为同镜复盘资料/.test(x.text)))
            if(!prompt[0].text.includes("QC_DUAL"))return answer({usable:false})
            assert.deepEqual(first.issues,["detail"])
            assert.ok(!JSON.stringify(prompt).includes("背景亮度变化"))
            return answer({identity:18,action:17,props:17,continuity:17,image:16,minorOnly:true,usable:true,blockers:[],reason:"背景亮度略变，不影响动作。",addressed:first.issues})
        }
        if(rules.includes("连续性质检员")){
            const pictures=prompt.filter(x=>x.type==="image_url")
            const refs=Number(prompt[0].text.match(/^前 (\d+) 张/)[1])
            const prior=Number(prompt.find(x=>x.text?.startsWith('上镜对照帧'))?.text.match(/上镜对照帧 (\d+)/)?.[1] ?? 0)
            const frames=prompt[0].text.includes('待检查的视频连续抽帧')
            if(prior)assert.ok(prompt.some(x=>x.text?.includes('以下才是本镜')))
            const count=frames ? (prior>1 ? [7,11] : [5,9]):[1]
            const history=prompt.filter(x=>x.text?.startsWith("历史样本 ")).length
            assert.equal(history,0)
            assert.ok(!prompt.some(x=>/历史失败 |上次失败引导帧|以下为同镜复盘资料/.test(x.text)))
            const stamps=prompt.filter(x=>x.text?.startsWith("本镜待检帧 #"))
            if(frames) {
                assert.ok(count.includes(stamps.length))
                assert.equal(new Set(stamps.map(x=>x.text)).size,stamps.length)
                assert.ok(stamps.every(x=>prompt[prompt.indexOf(x)+1]?.type==="image_url"))
            }
            assert.ok(count.includes(pictures.length-refs-prior-history-prompt.filter(x=>x.text?.startsWith('下一张是上次被退回的同镜引导帧')).length))
            assert.ok(pictures.every(item=>item.image_url.url.startsWith("data:image/jpeg;base64,")))
            assert.ok(rules.includes("issues"))
            const scene=prompt[0].text
            if(scene.includes("QC_SINGLE442") || scene.includes("长枪演练中景")){
                const fail=frames ? singleClip++===0 : singleBoard++===0
                return answer(fail ? {verdict:"fail",issues:["prop"],reason:"长枪数量错误",correction:"仅一杆长枪归沈绫",strategy:"ownership",remedy:{tactic:"ownership",still:"沈绫右手握唯一一杆长枪",motion:frames?"沈绫右手持一杆长枪向前半步，枪杆随手同步移动":"沈绫持枪站定"}} : {verdict:"pass",issues:[],reason:"符合设定",correction:""})
            }
            if(scene.includes("QC_SEGMENT") && segmentQC++<2)
                return answer({verdict:"fail",issues:["action 肢体动作","continuity 接续跳位"],reason:"起势跳位",correction:"先指向列车，再拨动铜钱。"})
            if(scene.includes("QC_DUAL"))return answer({verdict:"fail",issues:["detail"],reason:"背景亮度变化",correction:"固定亮度"})
            if(scene.includes("QC_SCORE_LOW"))return answer({verdict:"pass",identityScore:73,issues:[],reason:"身份偏差",correction:"固定五官"})
            if(scene.includes('QC_JOIN_CASE')){
                assert.equal(prior,2)
                assert.ok(prompt.some(x=>x.text?.includes('跨集承接') && x.text.includes('取出银剪')))
                assert.equal(pictures.length,9)
            }
            if(scene.includes("QC_DETAIL") && detailQC++===0)return answer({verdict:"fail",issues:["detail"],reason:"持续模糊",correction:"主体清晰"})
            if(scene.includes("QC_STUBBORN"))return answer({verdict:"fail",issues:["cast","action"],reason:"多出人物，交接错误",correction:"移除周姨及三枚铜钱。让双方依次推回。"})
            if(scene.includes("QC_ZERO"))return answer({verdict:"fail",issues:["identity"],reason:"身份漂移",correction:"固定身份"})
            const fail=scene.includes("QC_REPAIR")&&qc++===0
            return send({choices:[{message:{content:JSON.stringify({verdict:prompt[0].text.includes("QC_UNCERTAIN")?"uncertain":fail?"fail":"pass",reason:fail?"道具颜色偏差":"符合设定",correction:"keep kite red",...(fail?{strategy:"ownership",rootCause:"参考图与道具归属不一致"}:{})})}}]})
        }
        if(Array.isArray(prompt)){
            assert.equal(JSON.parse(raw).model,'deepseek-flash')
            assert.ok(prompt[0].text.includes('harbor narration'))
            const frames=prompt.filter(x=>x.type==='image_url')
            assert.ok(frames.length>0 && frames.length<=24 && frames.every(x=>x.image_url.url.startsWith('data:image/jpeg;base64,')))
            vision++
            return send({choices:[{message:{content:JSON.stringify({script:'小船靠岸'})}}]})
        }
        if(prompt.includes('小船靠岸'))assert.equal(JSON.parse(raw).model,'deepseek-flash')
        if(rules.includes('写作助手')){
            const output=prompt==='unchanged'?prompt:rules.includes('绘图：')?'soft light on a castle':'camera follows the train'
            return send({choices:[{message:{content:JSON.stringify({prompt:output})}}]})
        }
        const [,first,last,num]=rules.match(/本次只写第 (\d+) 至 (\d+) 镜，恰好 (\d+) 镜/).map(Number)
        assert.equal(num,last-first+1);assert.ok(num<=20)
        if(rules.includes('分集导演')) {
            assert.ok(rules.includes('hook') && rules.includes('接续动作'))
            if(prompt.includes('RECOVER_INITIAL')) {
                if(first===1 && num===4)return send({choices:[{finish_reason:"length",message:{content:"{"}}]})
                const shots=Array.from({length:num},(_,i)=>({id:first+i,scene:"scene"+(first+i),frame:"harbor",motion:"pan right",caption:"",handoff:"shore",refs:[]}))
                if(first===3 && num===4)delete shots[3].frame
                if(first===3 && num===2)shots.reverse()
                const fence=String.fromCharCode(96).repeat(3)
                return send({choices:[{finish_reason:"stop",message:{content:fence+"json\n"+JSON.stringify({shots})+"\n"+fence}}]})
            }
            if(prompt.includes('INVALID_INITIAL'))return answer({shots:[]})
            if(prompt.includes('雨天'))assert.ok(prompt.includes('剧本\n精修稿 雨天'))
            if(prompt.includes("雨天"))return answer({shots:[{scene:"码头",frame:"harbor",motion:"pan right",caption:"",handoff:"面朝大海",refs:[],link:{entry:"面向海面",transition:"open",place:"码头",light:"清晨",hook:""}}]})
            const shots=Array.from({length:num},(_,i)=>({scene:"码头",frame:"harbor",motion:"pan right",caption:"",handoff:"面朝大海",refs:[]}))
            return send({choices:[{message:{content:JSON.stringify({shots})}}]})
        }
        if(first>1)assert.ok(prompt.endsWith('shot '+(first-1)))
        if(prompt.startsWith('short-tail'))assert.ok(rules.includes('最后一镜为 1 秒'))
        const shots=Array.from({length:num},(_,i)=>rules.includes('frame 和 motion')?{frame:'harbor '+(first+i),motion:'pan right'}:'shot '+(first+i))
        return send({choices:[{message:{content:JSON.stringify({shots})}}]})
    }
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
    if(path=='/counts')return send({posts,downloads,leaks,stillPosts})
    if(path=='/prompt'){
        let raw='';for await(let part of req)raw+=part
        let {prompt,prompt_id}=JSON.parse(raw)
        postedGraphs.set(prompt_id,prompt)
        const standard=prompt['1']?.inputs?.unet_name==='Qwen/qwen_image_2.1_bf16.safetensors'
        const art=standard?prompt['4'].inputs.prompt:prompt['4']?.inputs?.text
        if(standard){
            assert.equal(prompt['4'].class_type,'TextEncodeQwenImage21')
            assert.deepEqual(prompt['4'].inputs.negative_prompt,['18',0])
            assert.equal(prompt['18'].class_type,'PrimitiveStringMultiline')
            assert.ok(prompt['18'].inputs.value.includes('乱码'))
            assert.equal(prompt['9'].class_type,'KSampler')
            assert.deepEqual(prompt['9'].inputs.positive,['4',0])
            assert.deepEqual(prompt['9'].inputs.negative,['4',1])
            assert.equal(prompt['9'].inputs.cfg,2)
            assert.equal(prompt['9'].inputs.steps,25)
            assert.equal(prompt['9'].inputs.scheduler,'simple')
            assert.equal(prompt['9'].inputs.sampler_name,'euler')
            assert.equal(prompt['2'].inputs.type,'qwen_image')
        }
        if(art?.includes('STAGING_TEST')){
            assert.ok(art.includes("Single mid-action pose"))
            assert.deepEqual(prompt['4'].inputs['images.image_2'],['104',0])
            return send({prompt_id})
        }
        if(prompt['8']?.inputs?.prompt?.includes('STAGING_TEST')){
            assert.equal(prompt['91'].inputs.frame_idx,60)
            assert.deepEqual(prompt['91'].inputs.positive,['8',0])
            assert.deepEqual(prompt['10'].inputs.conditioning,['91',0])
            assert.ok(inputs.has(prompt['90'].inputs.image))
            assert.equal(prompt['87'],undefined)
            assert.deepEqual(prompt['8'].inputs['ref_images.ref_image_1'],['18',0])
            assert.equal(prompt['8'].inputs['ref_images.ref_image_2'],undefined)
            return send({prompt_id})
        }
        if(art?.includes('DISPATCH_FIXTURE')){
            assert.equal(prompt['12'].class_type,'SaveImage')
            const ending=art.includes('Cinematic final frame')
            assert.equal(!!prompt['4'].inputs['images.image_2'],ending)
            assert.ok(inputs.has(prompt['100'].inputs.image))
            assert.deepEqual(prompt['4'].inputs['images.image_1'],['100',0])
            assert.equal(prompt['103'],undefined)
            if(ending){
                assert.deepEqual(prompt['4'].inputs['images.image_2'],['104',0])
                assert.ok(inputs.has(prompt['104'].inputs.image))
                assert.notEqual(prompt['100'].inputs.image,prompt['104'].inputs.image)
            }
            return send({prompt_id})
        }
        if(prompt['8']?.inputs?.prompt?.includes('DISPATCH_FIXTURE')){
            const end=prompt['8'].inputs.prompt.includes('DISPATCH_FIXTURE_B')
            assert.equal(prompt['8'].class_type,'MiniMaxH3ReferenceToVideo')
            assert.deepEqual(prompt['8'].inputs['ref_images.ref_image_0'],['7',0])
            assert.ok(inputs.has(prompt['7'].inputs.image))
            assert.equal(prompt['87'].inputs.frame_idx,0)
            assert.deepEqual(prompt['87'].inputs.positive,['8',0])
            assert.deepEqual(prompt['10'].inputs.conditioning,[end?'89':'87',0])
            assert.ok(inputs.has(prompt['86'].inputs.image))
            if(end){
                assert.equal(prompt['86'].inputs.image,prompt['7'].inputs.image)
                assert.deepEqual(prompt['8'].inputs['ref_images.ref_image_1'],['18',0])
                assert.ok(inputs.has(prompt['18'].inputs.image))
                assert.notEqual(prompt['18'].inputs.image,prompt['7'].inputs.image)
                assert.deepEqual(prompt['89'].inputs.positive,['87',0])
                assert.equal(prompt['89'].inputs.frame_idx,119)
                assert.ok(inputs.has(prompt['88'].inputs.image))
            }else assert.equal(prompt['89'],undefined)
            return send({prompt_id})
        }
        if(prompt['31']?.class_type==='ImageCompositeMasked'){
            assert.equal(prompt['5'].class_type,'SetLatentNoiseMask')
            assert.deepEqual(prompt['5'].inputs.samples,['22',0])
            assert.deepEqual(prompt['7'].inputs.conditioning,['25',0])
            assert.deepEqual(prompt['25'].inputs.conditioning,['24',0])
            assert.deepEqual(prompt['31'].inputs.destination,['28',0])
            assert.deepEqual(prompt['31'].inputs.mask,['30',0])
            assert.deepEqual(prompt['16'].inputs.images,['31',0])
            assert.equal(prompt['9'].inputs.steps,8)
            for(const [id,width] of [[989,128],[990,144],[991,1365]]){
                const name=prompt[id].inputs.image
                assert.ok(inputs.has(name))
                assert.equal(inputs.get(name).readUInt32BE(16),width)
            }
            guideReceipts.add(prompt_id)
            return send({prompt_id})
        }
        if(prompt['4']?.class_type==='TextEncodeQwenImage21' && prompt['16']){
            assert.equal(prompt['16'].class_type,'SaveImage')
            assert.equal(prompt['15'].inputs.width,2048)
            const solo=prompt['4'].inputs.prompt.includes("唯一身份基准")
            assert.equal(prompt['15'].inputs.height,solo?3072:1152)
            if(solo){
                viewSerial++
                assert.equal(prompt['990'],undefined)
                assert.equal(prompt['9'].inputs.steps,25)
            }
            for(let i=0;i<(solo?1:2);i++){
                const id=String(989+i)
                assert.deepEqual(prompt['4'].inputs['images.image_'+(i+1)],[id,0])
                const name=prompt[id].inputs.image
                assert.ok(inputs.has(name))
                assert.equal(inputs.get(name).readUInt32BE(16),i===0?128:144)
            }
            guideReceipts.add(prompt_id)
            return send({prompt_id})
        }
        if (prompt['8']?.inputs?.prompt?.includes("QC_SEGMENT")){
            const v=prompt['8'].inputs
            assert.ok(!v.prompt.includes("小银剪"))
            if (v.length===243) longReceipts.add(prompt_id)
            else if(v.prompt.includes("tip the coin")) {
                assert.ok(v.first_frame)
                assert.ok(!v.prompt.includes("raise hand"))
            } else assert.ok(!v.prompt.includes("tip the coin"))
            return send({prompt_id})
        }
        const target=prompt['8']?.inputs?.prompt?.match?.(/MOCK_LONG_(10|12|15)/)?.[1]
        if(target){
            assert.equal(prompt['8'].inputs.length,({10:243,12:294,15:362})[target])
            assert.equal(prompt['8'].class_type,target==='15'?'MiniMaxH3ReferenceToVideo':'MiniMaxH3ImageToVideo')
            if (target==='12') assert.ok(prompt['8'].inputs.first_frame)
            if (target!=='10') {
                assert.equal(prompt['89'].class_type,'MiniMaxH3AddGuide')
                assert.equal(prompt['89'].inputs.frame_idx,24*Number(target)-1)
                assert.deepEqual(prompt['89'].inputs.image,['88',0])
                assert.deepEqual(prompt['89'].inputs.latent,['8',1])
                assert.deepEqual(prompt['10'].inputs.conditioning,['89',0])
                assert.ok(inputs.has(prompt['88'].inputs.image))
                if(target==='15') assert.deepEqual(prompt['8'].inputs['ref_images.ref_image_0'],['7',0])
            }else assert.equal(prompt['89'],undefined)
            longReceipts.add(prompt_id)
            return send({prompt_id})
        }
        if(prompt['12']?.class_type==='SaveImage'){
            if(/^单一静态画面。\n(?:[^\n]+\n)*中景(?:，清晨港口)?(?:\n|$)/.test(art)){
                if(art.includes('清晨港口'))assert.ok(art.includes('Dawn, soft early light.'))
                assert.match(art,/保持单幅构图|单幅完整构图/)
                assert.ok(!art.includes('pan right'))
                assert.ok(!art.includes('track left slowly'))
                assert.equal(prompt['9'].inputs.steps,standard?25:8)
                assert.equal(prompt['5'].inputs.width,1280)
                boards++
                return send({prompt_id})
            }
            if(art.startsWith('Cinematic first frame')){
                assert.ok(!art.includes('pan right'))
                boards++
                assert.equal(prompt['5'].inputs.width,1280)
                return send({prompt_id})
            }
            if(art.includes('No typography. Single frame.')){
                assert.ok(art.startsWith('Vintage 35mm film'))
                assert.equal(prompt['5'].inputs.width,1024)
                assert.equal(prompt['5'].inputs.height,576)
                return send({prompt_id})
            }
            if(art.endsWith('周姨 · 灰色围裙 · 全身标准图\nVisible writing, if required, must be Simplified Chinese only. Preserve exact Chinese characters. Otherwise keep surfaces blank. No foreign lettering, fake glyphs, subtitles or watermarks. Preserve the specified style, identity, object counts and anatomy. Avoid merged faces, extra limbs, ghosting, smears and unintended duplicates.')){
                assert.ok(art.includes('Japanese 2D anime'))
                stillPosts++;return send({prompt_id})
            }
            if(art.includes('separated full bodies') && art.includes('三名女武师')){
                assert.ok(art.includes('Exactly 3 distinct people total.'))
                assert.ok(!art.includes('六名女武师'))
                stillPosts++;return send({prompt_id})
            }
            if(art.includes('长枪演练中景')){
                if(singleBoard>0)assert.ok(art.includes('唯一一杆长枪'))
                return send({prompt_id})
            }
            if(art.includes('No text.')){stillPosts++;return send({prompt_id})}
            assert.equal(art,'soft light on a castle\nVisible writing, if required, must be Simplified Chinese only. Preserve exact Chinese characters. Otherwise keep surfaces blank. No foreign lettering, fake glyphs, subtitles or watermarks. Preserve the specified style, identity, object counts and anatomy. Avoid merged faces, extra limbs, ghosting, smears and unintended duplicates.')
            assert.equal(prompt['2'].inputs.type,'qwen_image')
            assert.equal(prompt['5'].inputs.width,1024)
            assert.equal(prompt['5'].inputs.height,1024)
            assert.equal(prompt['9'].inputs.steps,standard?25:8)
            return send({prompt_id})
        }
        if(prompt['1'].class_type=='SaveImage')return send({prompt_id})
        if(prompt["8"]?.class_type==="MiniMaxH3ReferenceToVideo"){
            const fields=prompt["8"].inputs
            assert.deepEqual(fields["ref_images.ref_image_0"],["7",0])
            if(fields.prompt.includes("keep kite red")){
                assert.equal(prompt['12'].inputs.steps,8)
                assert.ok(fields.prompt.includes("原位置留空"))
            }
            if(fields.prompt.includes('MOCK_SINGLE_REFERENCE')){
                assert.ok(fields.prompt.includes("Vintage 35mm film"))
                assert.ok(fields.prompt.includes("<Picture 1>"))
                assert.equal(fields["ref_images.ref_image_1"],undefined)
                assert.ok(!fields.prompt.includes("<Picture 2>"))
            }else{
                assert.deepEqual(fields["ref_images.ref_image_1"],["18",0])
                assert.ok(fields.prompt.includes("<Picture 2>"))
            }
            posts++
            return send({prompt_id})
        }
        if(prompt['7']?.inputs.image?.startsWith('studio-')){
            assert.deepEqual(prompt['8'].inputs.first_frame,['7',0])
            videoFrames++
        }
        assert.equal(prompt['8'].inputs.length,124)
        assert.equal(prompt['16'].inputs.fps,24)
        assert.equal(prompt['17'].class_type,'SaveVideo')
        if(++posts==1)return send({})
        return send({prompt_id})
    }
    if(path==='/history/dddddddd-dddd-dddd-dddd-dddddddddddd')return send({})
    if(path==='/history/eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee')return send({[path.slice(9)]:{status:{status_str:'error'}}})
    if(path.startsWith('/history/') && guideReceipts.has(path.slice(9)))return send({[path.slice(9)]:{prompt:[0,path.slice(9),postedGraphs.get(path.slice(9))],outputs:{16:{images:[{filename:'guide.png',type:'output'}]}},status:{completed:true}}})
    if(path=='/view' && url.searchParams.get('filename')=='guide.png')return res.end(Buffer.concat([readFileSync('dist/mock-guide-'+fixturePID+'.png'),Buffer.alloc(viewSerial)]))
    if(path.startsWith('/history/'))return send({[path.slice(9)]:{prompt:[0,path.slice(9),postedGraphs.get(path.slice(9))],outputs:{17:{images:[{filename:'still.png',type:'output'},{filename:longReceipts.has(path.slice(9))?'mock-h3.mp4':'clip.mp4',type:'output'}]}},status:{completed:true}}})
    if(path=='/view' && url.searchParams.get('filename')=='still.png')return res.end(readFileSync('Assets/Studio.png'))
    if(path=='/view' && url.searchParams.get('filename')=='mock-h3.mp4')return res.end(readFileSync('dist/mock-h3-15-'+fixturePID+'.mp4'))
    if(path=='/view'){downloads++;return res.end(clip)}
    res.writeHead(404);res.end()
})
server.listen(0,'127.0.0.1',()=>{
    let proc=spawn('./dist/tests',['http://127.0.0.1:'+server.address().port],{stdio:'inherit'})
    fixturePID=proc.pid
    proc.on('exit',code=>{server.close();process.exitCode=code??1})
})
