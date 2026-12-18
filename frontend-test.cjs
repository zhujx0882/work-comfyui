// Optional integration test with an unmodified ComfyUI frontend distribution.
// The extension interacts with the real frontend. All HTTP + WebSocket traffic is local fixtures.
const {chromium}=require(process.env.PLAYWRIGHT_PATH||'playwright')
const fs=require('node:fs'),path=require('node:path'),os=require('node:os')
const assert=require('node:assert/strict')
const {createHash}=require('node:crypto')
const {execFileSync}=require('node:child_process')
const wheel=process.argv[2]
if(!wheel)throw Error('Pass the path to comfyui_frontend_package-1.36.14-py3-none-any.whl')
assert.equal(createHash('sha256').update(fs.readFileSync(wheel)).digest('hex'),'fbf3ad146b3867361b868a9d549a3ced3d5f9bdb42796057a5cebf544e38102f')
const ext=process.env.EXTENSION_PATH||path.join(__dirname,'Chrome扩展')
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'rh-web-'))
const root=path.join(tmp,'comfyui_frontend_package','static')
const origin='https://www.runninghub.cn'
const model=(name,inputs,outputs,output_node=false)=>({name,display_name:name,description:'',category:'QA',output_node,
  input:{required:inputs,optional:{}},input_order:{required:Object.keys(inputs),optional:[]},
  output:outputs,output_name:outputs,output_is_list:outputs.map(()=>false),python_module:'nodes'})
const defs={
  LocalSampler:model('LocalSampler',{steps:['INT',{default:21,min:1,max:100,step:1}]},['IMAGE']),
  LocalOutput:model('LocalOutput',{image:['IMAGE',{}]},[],true)
}
const workflow=steps=>({
  version:0.4,last_node_id:2,last_link_id:1,nodes:[
    {id:1,type:'LocalSampler',pos:[25,80],size:[250,90],mode:0,flags:{},order:0,inputs:[],outputs:[{name:'IMAGE',type:'IMAGE',links:[1]}],properties:{},widgets_values:[steps]},
    {id:2,type:'LocalOutput',pos:[420,80],size:[200,90],mode:0,flags:{},order:1,inputs:[{name:'image',type:'IMAGE',link:1}],outputs:[],properties:{},widgets_values:[]}
  ],links:[[1,1,0,2,0,'IMAGE']],groups:[],config:{},extra:{}
})
async function run(){
  execFileSync(process.env.PYTHON||(process.platform==='win32'?'py':'python3'),['-m','zipfile','-e',wheel,tmp])
  const c=await chromium.launchPersistentContext('',{channel:'chromium',headless:true,serviceWorkers:'allow',args:['--disable-extensions-except='+ext,'--load-extension='+ext,'--disable-background-networking']})
  const calls=new Set(),errors=[],prompts=[],interrupts=[]
  let socket
  try{
    const worker=c.serviceWorkers()[0]||await c.waitForEvent('serviceworker',{timeout:12000})
    const id=new URL(worker.url()).hostname
    await c.routeWebSocket('**/*',ws=>{
      socket=ws
      ws.send(JSON.stringify({type:'status',data:{sid:'local',status:{exec_info:{queue_remaining:0}}}}))
    })
    await c.route('**/*',async route=>{
      const req=route.request(),url=new URL(req.url())
      if(url.protocol==='chrome-extension:')return route.continue()
      if(url.origin!==origin)return route.abort()
      const file=decodeURIComponent(url.pathname).slice(1)
      if(file==='workflow/qa')return route.fulfill({contentType:'text/html',body:'<title>QA Editor</title><iframe style="width:1100px;height:720px" class="comfyUI-iframe" src="/"></iframe>'})
      const asset=path.resolve(root,file||'index.html')
      if(asset.startsWith(root+path.sep)&&fs.existsSync(asset)&&fs.statSync(asset).isFile())return route.fulfill({path:asset})
      if(file.endsWith('.css'))return route.fulfill({contentType:'text/css',body:''})
      const key=file.replace(/^api\//,'')
      calls.add(req.method()+' '+key)
      const send=json=>route.fulfill({json})
      if(key==='prompt'&&req.method()==='POST'){
        prompts.push(req.postDataJSON())
        return send({prompt_id:'local-job',number:1,node_errors:{}})
      }
      if(key==='interrupt'){interrupts.push(req.postDataJSON());return send({})}
      if(key==='userdata'){
        return send(url.searchParams.get('dir')==='workflows'?
          ['One.json','Two.json'].map(path=>({path,size:1000,modified:1700000000000})):[])
      }
      if(key.startsWith('userdata/workflows/'))return send(workflow(key.endsWith('Two.json')?42:21))
      if(key.startsWith('userdata/'))return route.fulfill({status:404,body:''})
      const mocks={users:{storage:'server'},settings:{'Comfy.TutorialCompleted':true,'Comfy.Workflow.ShowMissingNodesWarning':false},
        object_info:defs,extensions:[],embeddings:[],features:{},queue:{queue_running:[],queue_pending:[]},
        prompt:{exec_info:{queue_remaining:0}},history:{},workflow_templates:{},global_subgraphs:{},'experiment/models':[],
        system_stats:{system:{os:'test',comfyui_version:'0.3.70',python_version:'test',pytorch_version:'test',embedded_python:false,argv:[]},devices:[]}}
      return send(mocks[key]??{})
    })
    const tab=await c.newPage()
    tab.on('pageerror',e=>errors.push(e.message.slice(0,150)))
    tab.on('console',m=>{if(m.type()==='error')errors.push(m.text().slice(0,160))})
    await tab.goto(origin+'/workflow/qa',{waitUntil:'domcontentloaded'})
    const frame=await (await tab.waitForSelector('iframe')).contentFrame()
    await frame.waitForFunction(()=>window.app?.graph&&window.app?.canvas,null,{timeout:18000})
    await frame.evaluate(async g=>{await window.app.loadGraphData(g,true,true,'One.json')},workflow(21))
    const p=await c.newPage()
    p.setDefaultTimeout(5000)
    await p.goto('chrome-extension://'+id+'/panel.html')
    const ready=()=>p.waitForFunction(()=>!document.querySelector('main').inert)
    const click=async label=>{await p.getByRole('button',{name:label,exact:true}).click();await ready()}
    await click('只读检查')
    const diagnostics=await p.innerText('#report')
    console.log(diagnostics)
    assert.match(diagnostics,/内嵌画布.*2 个节点/)
    await click('读取所选画布')
    await click('本地指令')
    const steps=async()=>frame.evaluate(async()=> (await window.app.graphToPrompt()).output['1'].inputs.steps)
    assert.equal(await steps(),21)
    await p.fill('#instruction','#1 步数=33')
    await click('预览修改')
    assert(await p.isVisible('#diff .primary'),await p.innerText('#diff'))
    await click('应用到此页')
    assert.equal(await steps(),33,await p.innerText('#notice'))
    await click('核对提交图')
    assert.match(await p.innerText('#tasks'),/已核对项一致/)
    assert.equal(prompts.length,0)
    p.once('dialog',d=>d.accept())
    await click('运行一次')
    assert.equal(prompts.length,1,await p.innerText('#notice'))
    assert.equal(prompts[0].prompt['1'].inputs.steps,33)
    assert(await p.getByRole('button',{name:'运行一次'}).isDisabled())
    assert(socket)
    const event=(type,d={})=>socket.send(JSON.stringify({type,data:{prompt_id:'local-job',...d}}))
    event('execution_start')
    event('progress',{value:3,max:4,node:'1'})
    await p.waitForTimeout(200)
    await click('刷新状态')
    assert.match(await p.innerText('#tasks'),/75%/)
    p.once('dialog',d=>d.accept())
    await click('匹配此回执')
    p.once('dialog',d=>d.accept())
    await click('中断当前任务')
    assert.equal(interrupts[0]?.prompt_id,'local-job')
    event('execution_interrupted',{node_id:'1',node_type:'LocalSampler',executed:[]})
    await p.waitForTimeout(100)
    await click('刷新状态')
    assert.match(await p.innerText('#tasks'),/已中断/)
    await click('撤销上次修改')
    assert.equal(await steps(),21,await p.innerText('#notice'))
    console.log('PASS • ComfyUI frontend 1.36.14 + MV3, iframe, real widget and prompt, local queue, WebSocket feedback, interrupt and undo')
    await p.locator('#tasks summary').click()
    await click('读取列表')
    await p.locator('#tasks input[type=search]').fill('Two')
    assert.equal(await p.locator('#tasks select').inputValue(),'workflows/Two.json',await p.innerText('#tasks'))
    const open=p.locator('#tasks button').filter({hasText:/切换到所选工作流|保存当前并切换/})
    assert(await open.isEnabled(),await p.innerText('#tasks'))
    p.once('dialog',d=>d.accept())
    await open.click()
    await ready()
    assert.match(await p.innerText('#notice'),/已切换并核对/)
    assert.equal(await steps(),42)
    console.log('PASS • real frontend workflow store, distinct saved workflow and prompt after switching')
    const apply=async cmd=>{
      await p.fill('#instruction',cmd)
      await click('预览修改')
      assert(await p.isVisible('#diff .primary'),await p.innerText('#diff'))
      const backup=p.waitForEvent('download')
      await click('下载原始备份')
      const before=JSON.parse(fs.readFileSync(await (await backup).path(),'utf8'))
      const current=await frame.evaluate(()=>JSON.parse(JSON.stringify(window.app.graph.serialize())))
      assert.deepEqual(before,current)
      assert(before.nodes.some(n=>n.inputs.some(i=>i.link===null)))
      await click('应用到此页')
      assert.match(await p.innerText('#notice'),/已应用 1/)
    }
    await p.fill('#instruction','选中 #1,#2')
    await click('预览修改')
    await click('选中这些节点')
    assert.equal(await p.inputValue('#scope'),'selected',await p.innerText('#notice'))
    assert.deepEqual(await frame.evaluate(()=>Object.keys(window.app.canvas.selected_nodes).sort()),['1','2'])
    await apply('断开 #2.image')
    assert.equal(await frame.evaluate(()=>window.app.graph.serialize().links.length),0)
    await apply('连接 #1.IMAGE → #2.image')
    assert.equal(await frame.evaluate(()=>window.app.graph.serialize().links.length),1)
    await click('撤销上次修改')
    assert.equal(await frame.evaluate(()=>window.app.graph.serialize().links.length),0,await p.innerText('#notice'))
    await click('撤销上次修改')
    assert.equal(await frame.evaluate(()=>window.app.graph.serialize().links.length),1,await p.innerText('#notice'))
    assert.equal(await steps(),42)
    assert.equal(prompts.length,1)
    console.log('PASS • real frontend multi-select, disconnect and reconnect by port name, two consecutive undos')
    const three=workflow(42)
    three.nodes.push({...three.nodes[0],id:3,pos:[25,350],order:2,outputs:[{name:'IMAGE',type:'IMAGE',links:[]}]})
    three.last_node_id=3
    await frame.evaluate(async g=>window.app.loadGraphData(g,true,true,'Test.json'),three)
    await click('读取所选画布')
    await p.fill('#instruction','删除 #1,#2')
    await click('预览修改')
    assert.match(await p.innerText('#diff'),/#1、#2 及 1 条连线/)
    p.once('dialog',d=>d.dismiss())
    await click('应用到此页')
    const ids=async()=>frame.evaluate(()=>window.app.graph._nodes.map(n=>n.id).sort())
    assert.deepEqual(await ids(),[1,2,3])
    p.once('dialog',d=>d.accept())
    await click('应用到此页')
    assert.deepEqual(await ids(),[3],await p.innerText('#notice'))
    await click('撤销上次修改')
    assert.deepEqual(await ids(),[1,2,3],await p.innerText('#notice'))
    assert.equal(await frame.evaluate(()=>window.app.graph.serialize().links.length),1)
    assert.equal(await steps(),42)
    assert.equal(prompts.length,1)
    console.log('PASS • real frontend two-node delete preview, cancellation, confirmed deletion and restoration')
  }catch(e){
    console.error('Fixture requests:',[...calls].slice(-25))
    console.error('Frontend diagnostics:',errors.slice(-6))
    throw e
  }finally{await c.close()}
}
run().catch(e=>{console.error(e.stack.slice(0,800));process.exitCode=1}).finally(()=>fs.rmSync(tmp,{recursive:true,force:true}))
