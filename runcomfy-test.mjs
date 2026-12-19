// All HTTP(S) requests are fulfilled locally or aborted. No user profile, live
// machine, external inference service or real generation is used in this test.
import assert from 'node:assert/strict'
import {readFileSync,writeFileSync,mkdtempSync,cpSync,rmSync,readdirSync} from 'node:fs'
import {resolve,join} from 'node:path'
import {tmpdir} from 'node:os'
import {pathToFileURL} from 'node:url'
const ext=resolve(process.env.EXTENSION_PATH||'Chrome扩展')
const mod=name=>import(pathToFileURL(join(ext,name)))
const {machinePage,migrationHint}=await mod('runcomfy.js')
const {fileGraph}=await mod('file.js')
const {canvas}=await mod('canvas.js')
const {handoffKey}=await mod('bridge.js')
const machine='https://fake-id-comfyui.runcomfy.com/'
const shell='https://www.runcomfy.com/comfyui/test/servers/demo'
const assets='https://www.runcomfy.com/comfyui-workflows/my-assets'
for(const url of [machine,shell]){assert(machinePage(url));assert.equal(handoffKey({url}),'')}
for(const url of [assets,'https://www.runcomfy.com/',machine.replace('https','http'),machine.replace('.com/','.com.invalid/'),machine.replace('.com/','.com:9000/'),shell+'/files','invalid'])
 assert(!machinePage(url))
// A simple prompt has two synchronized copies. Conflicting copies or a
// structured reference document must never be silently flattened.
const plain={id:1,type:'MiniMaxH3Easy',inputs:['prompt','seconds'].map(name=>({name,widget:{name}})),
 widgets_values:['camera',5],widgets_values_named:{prompt:'camera',seconds:5}}
const editable=async n=>(await canvas({},fileGraph({nodes:[n],links:[]},'test'))).nodes[0].fields.some(f=>f.name==='prompt')
assert(await editable(plain))
assert(!await editable({...plain,widgets_values:['different',5]}))
assert(!await editable({...plain,properties:{minimax_h3_prompt_reference_doc:{parts:[{type:'media'}]}}}))
const files=process.env.RC_MIGRATION
const inputs=files?readdirSync(files).filter(n=>n.endsWith('.json')).map(name=>({name,buffer:readFileSync(join(files,name))})):[]
if(files)assert.equal(inputs.length,5)
for(const {name,buffer} of inputs){
 const data=JSON.parse(buffer),original=structuredClone(data)
 const file=fileGraph(data,name),snap=await canvas({},file)
 assert.equal(snap.nodes.length,data.nodes.length)
 assert(migrationHint(snap))
 assert(!snap.nodes.some(n=>n.fields.some(f=>/api_key|token|password/i.test(f.name))))
 const writer=data.nodes.length===1
 const target=snap.nodes.find(n=>n.type==='MiniMaxH3Easy')||snap.nodes.find(n=>n.id==='986')||snap.nodes.find(n=>n.type==='BasicScheduler')
 const field=target.fields.find(f=>f.name===({MiniMaxH3Easy:'prompt',CLIPTextEncode:'text',BasicScheduler:'steps'})[target.type])
 assert(field,name)
 if(!writer){
  const value=field.name==='steps'?field.value+1:'offline camera pan'
  const edit=async(old,value)=>assert((await canvas({token:snap.token,changes:[{id:target.id,name:field.name,old,value}]},file)).ok)
  await edit(field.value,value)
  const exported=JSON.parse(JSON.stringify(data))
  const next=await canvas({},fileGraph(exported,name))
  assert.equal(next.nodes.find(n=>n.id===target.id).fields.find(f=>f.name===field.name).value,value)
  await edit(value,field.value)
  assert.deepEqual(data,original)
 }
 console.log('PASS • migration file',snap.nodes.length,'nodes',writer?'reference only':'edit, export, readback, restore')
}
const {fixture}=await import('./fixture.mjs')
const ready=p=>p.waitForFunction(()=>!document.querySelector('main').inert)
const click=async(p,s)=>{await p.locator(s).first().click();await ready(p)}
const base=id=>'chrome-extension://'+id+'/panel.html?platform=runcomfy'
{
 const {c,p,id,errors}=await fixture()
 try{
  p.setDefaultTimeout(5000)
  await p.setViewportSize({width:360,height:780})
  await p.goto(base(id));await ready(p)
  assert(await p.isVisible('#grantRC'))
  assert(await p.isHidden('#read'))
  assert(await p.isHidden('#autoCanvas'))
  assert(await p.isHidden('#myFlows'))
  assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  await click(p,'#local')
  for(const {name,buffer} of inputs){
   await p.setInputFiles('#file',{name,buffer,mimeType:'application/json'});await ready(p)
   assert((await p.innerText('#status')).includes(name),await p.innerText('#notice'))
   if(name==='写作助手.json')assert(await p.isHidden('#generate'))
   if(name==='图像全能工作流.json'){
    await p.fill('#instruction','把步数改为 28');await click(p,'#generate')
    assert(await p.isVisible('#diff article .primary'),await p.innerText('#notice'))
    await click(p,'#diff article .primary')
    const download=p.waitForEvent('download');await click(p,'#export')
    const data=JSON.parse(readFileSync(await (await download).path()))
    assert.equal(data.nodes.find(n=>n.type==='BasicScheduler').widgets_values[1],28)
   }
  }
  assert.deepEqual(errors,[])
  console.log('PASS • original build without optional permission, local JSON mode and platform isolation')
 }finally{await c.close()}
}
// Chromium headless cannot accept an optional host prompt. Model the granted
// state in a disposable copy only. Keep production permissions unchanged.
const temp=mkdtempSync(join(tmpdir(),'rc-qa-'))
try{
 cpSync(ext,temp,{recursive:true})
 const manifest=JSON.parse(readFileSync(join(temp,'manifest.json')))
 assert.deepEqual(manifest.optional_host_permissions,['https://*.runcomfy.com/*'])
 manifest.host_permissions.push(...manifest.optional_host_permissions)
 delete manifest.optional_host_permissions
 writeFileSync(join(temp,'manifest.json'),JSON.stringify(manifest))
 process.env.EXTENSION_PATH=temp
 const granted=await import('./fixture.mjs?granted')
 const {c,a,p,id,errors,setupImage,output}=await granted.fixture()
 try{
  p.setDefaultTimeout(5000)
  await c.route('https://*.runcomfy.com/**',r=>r.fulfill({contentType:'text/html',body:r.request().url()===shell?
    '<title>Embedded</title><iframe src="'+machine+'"></iframe>':'<title>Direct</title>'}))
  const m=await c.newPage(),catalogue=await c.newPage()
  await catalogue.goto(assets)
  await m.goto(machine);await m.evaluate(setupImage,output)
  await p.goto(base(id));await ready(p)
  assert(await p.isHidden('#grantRC'))
  assert.equal(await p.locator('#tabs input').count(),1)
  await click(p,'#check')
  assert.match(await p.innerText('#report'),/主画布/)
  assert.doesNotMatch(await p.innerText('#report'),/fake-id|private-positive/)
  let requests=0
  await c.route('https://api.deepseek.com/**',r=>{
    requests++
    assert.doesNotMatch(r.request().postData(),/fake-id-comfyui|runcomfy\.com|\/servers\/demo/)
    return r.fulfill({json:{choices:[{message:{content:JSON.stringify({changes:[{id:'3',name:'steps',value:24}]})}}]}})
  })
  await p.evaluate(()=>chrome.storage.session.set({key:'sk-'+'fixture'}))
  await click(p,'#read')
  await p.fill('#instruction','把步数改为 24');await click(p,'#generate')
  assert.equal(requests,1,await p.innerText('#notice'))
  assert.match(await p.innerText('#diff'),/新值.*24/)
  await click(p,'#local')
  const steps=page=>page.evaluate(()=>window.app.graph._nodes.find(n=>n.id===3).widgets.find(w=>w.name==='steps').value)
  const preview=async()=>{
   await p.fill('#instruction','把步数改为 28');await click(p,'#generate')
   assert(await p.isVisible('#diff article .primary'),await p.innerText('#notice'))
  }
  await preview()
  assert.equal(await steps(m),8)
  await click(p,'#diff article .primary')
  assert.equal(await steps(m),28,await p.innerText('#notice'))
  assert.equal(await steps(a),8)
  await p.getByRole('button',{name:'撤销上次修改'}).first().click();await ready(p)
  assert.equal(await steps(m),8)
  const run=p.getByRole('button',{name:'运行一次',exact:true})
  p.once('dialog',d=>d.accept())
  await run.click();await ready(p)
  assert.equal(await m.evaluate(()=>window.calls),1,await p.innerText('#notice'))
  assert.match(await p.innerText('#tasks'),/9000000000000000001/)
  await preview()
  await m.reload();await m.evaluate(setupImage,output)
  await click(p,'#diff article .primary')
  assert.equal(await steps(m),8)
  await m.evaluate(()=>{
    window.app.graph._nodes[1].is_missing=true
    window.app.graph._nodes[0].widgets[0].options={values:['another']}
  })
  await click(p,'#check')
  assert.match(await p.innerText('#report'),/未注册节点 1 个.*未匹配 1 个/)
  await click(p,'#read')
  assert.equal(await run.count(),0)
  await m.goto(shell)
  await m.frames()[1].evaluate(setupImage,output)
  await click(p,'#refresh');await click(p,'#check')
  assert.match(await p.innerText('#report'),/内嵌画布/)
  await click(p,'#read');await preview();await click(p,'#diff article .primary')
  assert.equal(await steps(m.frames()[1]),28)
  assert.equal(await a.evaluate(()=>window.calls),0)
  assert.doesNotMatch(await p.evaluate(async()=>JSON.stringify([await chrome.storage.local.get(),await chrome.storage.session.get()])),/fake-id-comfyui|\/servers\/demo/)
  await p.goto('chrome-extension://'+id+'/panel.html');await ready(p)
  assert.equal(await p.locator('#tabs input').count(),2)
  assert.deepEqual(errors,[])
  console.log('PASS • simulated direct and embedded editors, mocked DeepSeek preview and receipt, undo, navigation, missing dependencies, RunningHub isolation')
 }finally{await c.close()}
}finally{rmSync(temp,{force:true,recursive:true})}
