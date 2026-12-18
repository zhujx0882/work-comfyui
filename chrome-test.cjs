// Isolated browser with all page/network requests intercepted. No live account.
const {chromium}=require(process.env.PLAYWRIGHT_PATH || 'playwright')
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path')
const ext=process.env.EXTENSION_PATH||path.join(__dirname,'Chrome扩展')
const fixture=process.argv[2]
const html=step=>'<title>QA-'+(step===21?'A':'B')+'</title><canvas id="graph-canvas"></canvas><script>('+function(steps){
  const data={version:0.4,last_node_id:3,last_link_id:0,groups:[],links:[],nodes:[
    {id:3,type:'KSampler',mode:0,pos:[1,2],size:[200,130],inputs:[],outputs:[],widgets_values:[steps]}]}
  const graph={
    configure(g){
      this.data=g
      this._nodes=g.nodes.map(n=>Object.assign(n,{widgets:[{name:n.type==='KSampler'?'steps':'note',get value(){return n.widgets_values[0]},set value(v){n.widgets_values[0]=v}}]}))
    },
    serialize(){
      return {...this.data,nodes:this._nodes.map(({widgets,...data})=>data)}
    }
  }
  graph.configure(data)
  const api=new EventTarget()
  window.submits=0
  window.emit=(type,detail={})=>api.dispatchEvent(new CustomEvent(type,{detail:{prompt_id:'qa-'+window.submits,...detail}}))
  api.interrupt=async id=>{
    if(id!=='qa-'+window.submits)throw Error('wrong task')
    window.emit('execution_interrupted')
  }
  window.app={graph,api,queuePrompt:async (pos,count)=>{
    if(pos!==0||count!==1)throw Error('unexpected queue')
    window.submits++
    window.emit('execution_start',{prompt_id:'earlier-foreign-job'})
    window.emit('execution_error',{prompt_id:'earlier-foreign-job',node_id:99})
    window.emit('execution_start')
    return {prompt_id:'qa-'+window.submits}
  },canvas:{graph,selectNodes(ns){this.selected_nodes=Object.fromEntries(ns.map(n=>[n.id,n]))}}}
}.toString()+')('+step+')</script>'
async function run(){
 const c=await chromium.launchPersistentContext('',{channel:'chromium',headless:true,args:['--disable-extensions-except='+ext,'--load-extension='+ext,'--disable-background-networking']})
 try{
  const worker=c.serviceWorkers()[0]||await c.waitForEvent('serviceworker',{timeout:12000})
  const id=new URL(worker.url()).hostname
  let mockedAI=0
  const requested=[],lookups=[],bodies=[]
  let catalog={json:{data:[
    {id:'deepseek-flash',name:'DeepSeek-V4.1-Flash'},
    {id:'deepseek-future',name:'New Model',input_modalities:['text'],output_modalities:['text']},
    {id:'deepseek-future'},{id:'image-only',output_modalities:['image']},{id:'<script>'},null
  ]}}
  await c.route('**/*',r=>{
    const u=new URL(r.request().url())
    if(u.protocol==='chrome-extension:')return r.continue()
    if(u.hostname==='api.deepseek.com'){
      if(u.pathname==='/models'){
        const req=r.request()
        lookups.push([req.method(),u.search,req.postData(),req.headers().authorization==='Bearer sk-'+'fixture'])
        if(catalog==='offline')return r.abort()
        if(catalog==='pending')return
        return r.fulfill(catalog)
      }
      const body=r.request().postDataJSON()
      bodies.push(body)
      requested.push(body.model)
      mockedAI++
      return r.fulfill({json:{choices:[{message:{content:JSON.stringify({changes:[{id:'3',name:'steps',value:24}]})}}]}})
    }
    if(u.hostname!=='www.runninghub.cn')return r.abort()
    return r.fulfill({contentType:'text/html',body:u.pathname==='/workflow/b'?'<title>QA-B</title><iframe class="comfyUI-iframe" src="/editor"></iframe>':html(u.pathname==='/workflow/a'?21:32)})
  })
  const page=async name=>{const tab=await c.newPage();await tab.goto('https://www.runninghub.cn/workflow/'+name);return tab}
  const a=await page('a'),b=await page('b')
  const p=await c.newPage()
  const errors=[]
  p.on('pageerror',err=>errors.push(err.message))
  p.setDefaultTimeout(5000)
  await p.goto('chrome-extension://'+id+'/panel.html')
  await p.setViewportSize({width:360,height:780})
  const ready=()=>p.waitForFunction(()=>!document.querySelector('main').inert)
  const click=async s=>{
    await p.locator(s).first().click()
    await ready()
    if(s==='#setup'||s==='#currentModel')await p.waitForSelector('#settings[open]')
    if(s==='#clear'||s==='#save')await p.waitForFunction(()=>!document.querySelector('#save').disabled)
  }
  const undo=async()=>{await p.getByRole('button',{name:'撤销上次修改'}).first().click();await ready();assert.match(await p.innerText('#notice'),/已撤销/)}
  const preview=async line=>{
    await p.fill('#instruction',line);await click('#generate')
    assert(await p.isVisible('#diff article'),await p.innerText('#notice'))
  }
  await p.waitForSelector('#tabs input')
  const boxes=await p.locator('#tabs input').all()
  assert.equal(boxes.length,2)
  for(const box of boxes)await box.check()
  await click('#check')
  assert.match(await p.innerText('#report'),/内嵌画布/)
  assert.match(await p.innerText('#report'),/主画布/)
  assert(await p.isHidden('#editor'))
  await click('#read')
  await click('#local')
  await click('#library summary')
  await p.fill('#instruction','测试用参考内容')
  await p.fill('#memoName','常用测试')
  await click('#remember')
  await p.fill('#instruction','帮我解释工作流')
  await click('#ai')
  const memo=async label=>{await p.locator('#memos').getByRole('button',{name:label}).click();await ready()}
  assert(!(await p.textContent('#data')).includes('测试用参考内容'))
  await memo('作为参考')
  assert((await p.textContent('#data')).includes('测试用参考内容'))
  await memo('取消参考')
  assert(!(await p.textContent('#data')).includes('测试用参考内容'))
  await memo('填入')
  assert.equal(await p.inputValue('#instruction'),'测试用参考内容')
  p.once('dialog',d=>d.accept())
  await memo('移除')
  assert.equal(await p.locator('#memos article').count(),0)
  console.log('PASS • local library save, opt-in context only, reuse and removal')
  const state=f=>f.evaluate(()=>window.app.graph.serialize())
  const both=async()=>Promise.all([a,b.frames()[1]].map(async f=>(await state(f)).nodes[0].widgets_values[0]))
  await click('#drive summary')
  const drive=async command=>{
    await p.fill('#instruction',command)
    const allows=await p.locator('#allowed label').filter({hasText:'steps'}).locator('input').all()
    assert.equal(allows.length,2)
    for(const v of allows)await v.check()
    p.once('dialog',d=>d.accept())
    await click('#auto')
    assert.equal(await p.locator('#allowed input:checked').count(),0)
  }
  await drive('旁路 #3')
  assert.match(await p.innerText('#notice'),/未写入/)
  assert.deepEqual(await both(),[21,32])
  await click('#cancel')
  const firstA=(await p.locator('#allowed p').first().innerText()).includes('QA-A')
  const last=firstA?b.frames()[1]:a
  await last.evaluate(()=>{window.app.graph._nodes[0].widgets[0].callback=async v=>{if(v===29)throw Error('test rollback')}})
  await drive('步数=29')
  assert.match(await p.innerText('#notice'),/已回退/)
  assert.deepEqual(await both(),[21,32])
  await drive('步数=30')
  assert.match(await p.innerText('#notice'),/自驾完成/)
  assert.deepEqual(await both(),[30,30])
  await undo();await undo()
  assert.deepEqual(await both(),[21,32])
  await click('#setup')
  const lookup=async()=>{
    await p.click('#refreshModels')
    await p.waitForFunction(()=>!document.getElementById('refreshModels').disabled)
  }
  await lookup()
  assert.match(await p.innerText('#modelState'),/请先输入/)
  assert.equal(lookups.length,0)
  await p.fill('#key','sk-'+'fixture')
  await lookup()
  assert.deepEqual(lookups,[['GET','',null,true]])
  assert.equal(await p.inputValue('#model'),'deepseek-flash')
  assert.equal(await p.locator('#model option').count(),2)
  assert.match(await p.innerText('#model'),/DeepSeek-V4.1-Flash/)
  await p.selectOption('#model','deepseek-future')
  await click('#save')
  await click('#ai')
  assert.match(await p.innerText('#currentModel'),/deepseek-future/)
  await click('#currentModel')
  assert.equal(await p.inputValue('#model'),'deepseek-future')
  assert.equal(await p.inputValue('#key'),'')
  for(const broken of [{status:401,body:'private-error'},{json:{data:[]}},'offline']){
    catalog=broken
    await lookup()
    assert.match(await p.innerText('#modelState'),/已保留原列表/)
    assert.doesNotMatch(await p.innerText('#modelState'),/private-error/)
    assert.equal(await p.inputValue('#model'),'deepseek-future')
  }
  catalog={json:{data:[{id:'deepseek-new'}]}}
  await lookup()
  assert.equal(await p.inputValue('#model'),'')
  await click('#save')
  assert(await p.isVisible('#settings'))
  await click('#close')
  await click('#setup')
  assert.equal(await p.inputValue('#model'),'deepseek-future')
  catalog='pending'
  await p.click('#refreshModels')
  await p.waitForFunction(()=>document.getElementById('refreshModels').disabled)
  await p.click('#close')
  await click('#setup')
  assert.equal(await p.inputValue('#model'),'deepseek-future')
  await click('#close')
  assert(lookups.every(([,search,body,authenticated])=>!search&&!body&&authenticated))
  assert.equal(mockedAI,0)
  console.log('PASS • DeepSeek model discovery, filtering, missing model, cached selection, failed refresh and cancellation')
  await drive('把两个页面的采样步数设为二十四步')
  assert.equal(mockedAI,2,await p.innerText('#notice'))
  assert.deepEqual(requested,['deepseek-future','deepseek-future'])
  assert.deepEqual(await both(),[24,24])
  await undo();await undo()
  const selectFiles=async files=>{await p.setInputFiles('#attachmentFiles',files);await ready()}
  const note={name:'画面要求.md',mimeType:'text/markdown',buffer:Buffer.from('水彩画参考')}
  const pixels=fs.readFileSync(path.join(ext,'icon48.png'))
  const pic={name:'参考图.png',mimeType:'image/png',buffer:Buffer.concat([pixels,Buffer.from('private metadata')])}
  await selectFiles([{...note,buffer:Buffer.from('api_key=private-value')}])
  assert.match(await p.innerText('#notice'),/疑似包含凭据/)
  await selectFiles([{...pic,buffer:Buffer.from('bad')}])
  assert.match(await p.innerText('#notice'),/图片内容/)
  await selectFiles(Array(5).fill(note))
  assert.match(await p.innerText('#notice'),/最多添加/)
  assert(await p.isHidden('#attachments'))
  await selectFiles([note,pic])
  assert.equal(await p.locator('#attachmentList button').count(),2)
  assert.match(await p.textContent('#data'),/水彩画参考/)
  assert.doesNotMatch(await p.textContent('#data'),/画面要求|参考图.png|base64/)
  await click('#generate')
  assert.match(await p.innerText('#notice'),/支持图片/)
  assert.equal(mockedAI,2)
  await click('#currentModel')
  await p.selectOption('#model','deepseek-flash')
  await click('#save')
  await p.fill('#instruction','参考图片和文档调整这个工作流')
  for(const [width,height] of [[320,550],[360,780],[450,950]]){
    await p.setViewportSize({width,height})
    const measure=async end=>p.evaluate(end=>{
      const area=document.querySelector('#workspace')
      area.scrollTop=end?area.scrollHeight:0
      const box=id=>document.getElementById(id).getBoundingClientRect()
      return [box('instruction').top,box('instruction').height,box('generate').bottom,
        area.scrollTop,area.clientHeight,document.documentElement.scrollWidth]
    },end)
    const top=await measure(false),bottom=await measure(true)
    assert.deepEqual(top.slice(0,3),bottom.slice(0,3))
    assert(top[0]>0&&top[1]>=(height>600?136:90)&&top[2]<=height&&top[4]>=90&&top[5]<=width,JSON.stringify(top))
    assert(bottom[3]>0)
    if(process.env.PANEL_SHOT)await p.screenshot({path:process.env.PANEL_SHOT+'-'+width+'.png'})
  }
  await p.setViewportSize({width:360,height:780})
  p.once('dialog',d=>d.dismiss())
  await click('#generate')
  assert.equal(mockedAI,2)
  assert(await p.isVisible('#attachments'))
  p.once('dialog',d=>d.accept())
  await click('#generate')
  assert.equal(mockedAI,4)
  assert(await p.isHidden('#attachments'))
  assert.doesNotMatch(await p.textContent('#data'),/水彩画参考/)
  for(const b of bodies.slice(2)){
    assert.equal(b.model,'deepseek-flash')
    const [label,img]=b.messages.at(-1).content
    assert.equal(JSON.parse(label.text).attachments[0].text,'水彩画参考')
    assert.doesNotMatch(label.text,/画面要求|参考图.png/)
    assert.equal(img.type,'image_url')
    assert.match(img.image_url.url,/^data:image\/jpeg;base64,/)
    assert(!Buffer.from(img.image_url.url.split(',')[1],'base64').includes('private metadata'))
  }
  assert.doesNotMatch(await p.evaluate(async()=>JSON.stringify([await chrome.storage.local.get(),await chrome.storage.session.get()])),/水彩画参考|参考图.png|base64,/)
  await click('#cancel')
  await p.evaluate(encoded=>{
    const dt=new DataTransfer()
    dt.items.add(new File([Uint8Array.from(atob(encoded),c=>c.charCodeAt(0))],'paste.png',{type:'image/png'}))
    document.querySelector('#instruction').dispatchEvent(new ClipboardEvent('paste',{clipboardData:dt,bubbles:true,cancelable:true}))
  },pixels.toString('base64'))
  await ready()
  assert.equal(await p.locator('#attachmentList button').count(),1)
  await p.evaluate(()=>{
    const dt=new DataTransfer()
    dt.items.add(new File(['{}'],'dropped.json',{type:'application/json'}))
    document.querySelector('#composer').dispatchEvent(new DragEvent('drop',{dataTransfer:dt,bubbles:true,cancelable:true}))
  })
  await ready()
  assert.equal(await p.locator('#attachmentList button').count(),2)
  await click('#attachmentList button')
  assert(await p.isVisible('#attachmentBody img'))
  await click('#removeAttachment')
  assert.equal(await p.locator('#attachmentList button').count(),1)
  await click('#local')
  assert.equal(await p.locator('#attachmentList button').count(),0)
  console.log('PASS • fixed composer at three sizes, paste, drop, image + text payloads, consent and attachment cleanup')
  assert.deepEqual(await both(),[21,32])
  console.log('PASS • one-shot local + mocked AI driving, authorization guard, readback, second-page failure rolls back first')
  await preview('把步数改为 28')
  assert.deepEqual(await both(),[21,32])
  await click('#apply')
  assert.deepEqual(await both(),[28,28])
  await undo();await undo()
  assert.deepEqual(await both(),[21,32])
  await preview('注释 #3 测试')
  assert(await p.isHidden('#apply'))
  const aRow=p.locator('#diff article').filter({hasText:'QA-A'})
  await aRow.locator('.primary').click()
  await ready()
  assert.match(await p.innerText('#notice'),/已应用 1/)
  assert.equal((await state(a)).nodes.length,2)
  assert.equal((await state(b.frames()[1])).nodes.length,1)
  await undo()
  assert.equal((await state(a)).nodes.length,1)
  const task=p.locator('#tasks article').filter({hasText:'QA-A'})
  const control=async label=>{await task.getByRole('button',{name:label}).click();await ready()}
  const checkStatus=async re=>{await control('刷新状态');assert.match(await task.innerText(),re)}
  const submit=()=>a.evaluate(()=>window.submits)
  await a.evaluate(()=>{
    window.app.graphToPrompt=async()=>({output:{3:{inputs:{steps:window.fixed??window.app.graph._nodes[0].widgets[0].value}}}})
    window.fixed=21
  })
  await click('#read')
  await control('核对提交图')
  assert.match(await task.innerText(),/已核对项一致/)
  await preview('步数=40')
  await aRow.locator('.primary').click();await ready()
  assert.match(await p.innerText('#notice'),/提交值不一致/)
  assert.deepEqual(await both(),[21,32])
  await click('#cancel')
  await a.evaluate(()=>{window.fixed=12})
  await control('核对提交图')
  assert.match(await task.innerText(),/不一致 #3 steps/)
  p.once('dialog',d=>d.accept())
  await control('运行一次')
  assert.match(await p.innerText('#notice'),/提交值与界面不同/)
  assert.equal(await submit(),0)
  await a.evaluate(()=>{window.fixed=undefined})
  console.log('PASS • prompt preflight, silent stale widget rollback and stale submission rejection')
  assert.equal(await submit(),0)
  p.once('dialog',d=>d.dismiss())
  await control('运行一次')
  assert.equal(await submit(),0)
  p.once('dialog',d=>d.accept())
  await control('运行一次')
  assert.match(await p.innerText('#notice'),/已收到任务编号/)
  assert.equal(await submit(),1)
  assert.equal(await b.frames()[1].evaluate(()=>window.submits),0)
  await a.evaluate(()=>{window.emit('progress',{max:4,value:3});window.emit('execution_start',{prompt_id:'other'});window.emit('execution_success',{prompt_id:'other'})})
  await checkStatus(/75%/)
  assert(await task.getByRole('button',{name:'运行一次'}).isDisabled())
  p.once('dialog',d=>d.accept())
  await control('中断当前任务')
  await checkStatus(/已中断/)
  for(const [event,re] of [['execution_success',/执行完成/],['execution_error',/节点 #3 失败/]]){
    p.once('dialog',d=>d.accept())
    await control('运行一次')
    await a.evaluate(k=>window.emit(k,{node_id:3}),event)
    await checkStatus(re)
  }
  assert.equal(await submit(),3)
  assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  console.log('PASS • sandbox queue cancel, 1-tab submission, progress, mismatched events, interrupt, success, failure, narrow panel')
  await preview('注释 #3 旧操作')
  await a.evaluate(()=>window.app.graph._nodes[0].pos[0]+=1)
  await control('运行一次')
  assert.match(await p.innerText('#notice'),/尚未应用/)
  await aRow.locator('.primary').click()
  await ready()
  assert.match(await p.innerText('#notice'),/画布有变化/)
  assert.equal((await state(a)).nodes.length,1)
  await click('#cancel')
  p.once('dialog',d=>d.accept())
  await control('运行一次')
  assert.match(await p.innerText('#notice'),/画布参数或连线已变化/)
  assert.equal(await submit(),3)
  console.log('PASS • Chrome MV3, main + iframe, two independent tabs, preview, updates, undo and stale structure rejection')
  await click('#read')
  await a.evaluate(()=>{
    window.app.queuePrompt=async()=>{
      window.emit('execution_start',{prompt_id:'foreign'})
      window.emit('execution_success',{prompt_id:'mine'})
      return true
    }
  })
  p.once('dialog',d=>d.accept())
  await control('运行一次')
  assert.match(await p.innerText('#notice'),/尚未确认受理/)
  assert.equal(await task.getByRole('button',{name:'匹配此回执'}).count(),2)
  assert(await task.getByRole('button',{name:'中断当前任务'}).isHidden())
  assert(await task.getByRole('button',{name:'运行一次'}).isDisabled())
  p.once('dialog',d=>d.accept())
  await task.getByRole('button',{name:'匹配此回执'}).last().click()
  await ready()
  await checkStatus(/执行完成 · mine/)
  assert(await task.getByRole('button',{name:'运行一次'}).isEnabled())
  await a.evaluate(()=>{window.app.queuePrompt=async()=>{throw Error('timeout')}})
  p.once('dialog',d=>d.accept())
  await control('运行一次')
  await checkStatus(/状态未知/)
  p.once('dialog',d=>d.accept())
  await control('结束跟踪')
  await checkStatus(/未向页面发送中断或重试/)
  console.log('PASS • early foreign events, boolean queue receipt, manual matching, timeout guard and release')
  // The outer task list uses long integer IDs, not iframe prompt IDs.
  const outer=p.locator('#tasks article').filter({hasText:'QA-B'})
  const pressOuter=async name=>{await outer.getByRole('button',{name,exact:true}).click();await ready()}
  await b.evaluate(()=>document.body.insertAdjacentHTML('beforeend','<aside>任务列表<div>运行时长: 00:10 taskid: 9000000000000000001 <button>下载</button></div></aside>'))
  await b.frames()[1].evaluate(()=>{window.app.queuePrompt=async()=>{window.submits++;return true}})
  p.once('dialog',d=>d.accept())
  await pressOuter('运行一次')
  for(const [message,expected] of [
    ['设置水印提醒 无需设置',/网页正在提示设置水印/],
    ['响应失败，请稍后重试',/任务仍可能已受理/],
    ['暂无数据 Thinking',/任务列表仍在载入/]
  ]){
    await b.evaluate(msg=>{
      const box=document.createElement('div')
      box.id='transient'
      box.innerText=msg+' private-title'
      document.body.append(box)
    },message)
    await pressOuter('刷新状态')
    assert.match(await outer.innerText(),expected)
    assert.doesNotMatch(await outer.innerText(),/private-title/)
    assert(await outer.getByRole('button',{name:'运行一次'}).isDisabled())
    await b.evaluate(()=>document.getElementById('transient').remove())
  }
  // The failure toast disappears before the next poll. A stale list or an
  // empty shell with a reload action is not evidence of a rejected submission.
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/只有提交前的记录/)
  await b.evaluate(()=>{
    document.querySelector('aside div').hidden=true
    document.querySelector('aside').insertAdjacentHTML('beforeend',
      '<section id="empty">暂无数据<div role="alert"><button>重新加载</button></div></section>')
    window.reloadClicks=0
    document.querySelector('#empty button').onclick=()=>window.reloadClicks++
  })
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/网页提示重新加载.*勿重复提交/)
  assert(await outer.getByRole('button',{name:'运行一次'}).isDisabled())
  assert.equal(await outer.getByRole('button',{name:'匹配此回执'}).count(),0)
  assert.equal(await b.evaluate(()=>window.reloadClicks),0)
  await b.evaluate(()=>document.querySelector('#empty [role=alert]').hidden=true)
  await pressOuter('刷新状态')
  assert.doesNotMatch(await outer.innerText(),/网页提示重新加载|只有提交前的记录/)
  assert.match(await outer.innerText(),/任务列表为空/)
  await b.evaluate(()=>{
    document.querySelector('#empty').remove()
    document.querySelector('aside div').hidden=false
  })
  console.log('PASS • watermark, stale history, fading errors and empty reload states keep receipts locked')
  // Realistic parent layout. A late card from a different workflow may be
  // active, and a workflow name may itself contain a phase label.
  await b.evaluate(()=>document.querySelector('aside').insertAdjacentHTML('afterbegin',`
    <section id="history-test">
      <div class="workflow-title"><div class="title"><div class="show"><p>private-title 生成中</p></div></div></div>
      <div class="history-list">
        <div class="history-item"><div><span class="history-name__title">private-other</span>
          <div class="history-create-time">2026-05-01 06:00:00</div>
          <div class="history-id">taskid: 9000000000000000005</div>排队中</div></div>
        <div class="history-item"><div><span class="history-name__title">private-title 生成中</span>
          <div class="history-create-time">2026-05-01 07:32:01</div>
          <div class="history-id">taskid: 9000000000000000006</div>运行时长: 00:11</div>
          <button>下载</button></div>
      </div>
    </section>`))
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/工作流名称不一致.*1/)
  assert.doesNotMatch(await outer.locator('.observed').textContent(),/private-|9000000000000000005|见过排队或生成/)
  assert.match(await outer.locator('.observed details').textContent(),/9000000000000000006 · 结果可下载 · 00:11 · 2026-05-01 07:32:01/)
  assert(await outer.getByRole('button',{name:'运行一次'}).isDisabled())
  assert.equal(await outer.getByRole('button',{name:'匹配此回执'}).count(),0)
  const ledger=outer.getByRole('link',{name:/打开任务与账单/})
  assert.equal(await ledger.getAttribute('href'),'https://www.runninghub.cn/call-api/bill-task')
  assert.equal(await ledger.getAttribute('rel'),'noopener noreferrer')
  const peer=await page('b?source=workbench')
  const alternate=await page('b?source=other')
  const unrelated=await page('b2')
  const template=await b.evaluate(()=>document.querySelector('aside').outerHTML)
  for(const other of [peer,alternate,unrelated]){
    await other.evaluate(html=>document.body.insertAdjacentHTML('beforeend',html),template)
  }
  await unrelated.evaluate(()=>document.querySelectorAll('.history-id')[1].textContent='taskid: 9000000000000000009')
  await pressOuter('核对同工作流其他页')
  const evidence=outer.locator('.siblings')
  assert.match(await evidence.innerText(),/9000000000000000006 · 2026-05-01 07:32:01.*结果可下载/)
  assert.match(await evidence.innerText(),/已查 2 页.*发现 1 条待核对/)
  assert.doesNotMatch(await evidence.innerText(),/private-|900000000000000000[159]/)
  assert(await outer.getByRole('button',{name:'运行一次'}).isDisabled())
  await peer.close()
  await alternate.close()
  await unrelated.close()
  await pressOuter('核对同工作流其他页')
  assert.match(await evidence.innerText(),/复制原标签页/)
  assert.doesNotMatch(await evidence.innerText(),/9000000000000000006/)
  assert.equal(await b.frames()[1].evaluate(()=>window.submits),1)
  console.log('PASS • read-only sibling receipt check, exact workflow path, deduplication, privacy, no retries')
  // A missing name may arrive after the first active observation. Drop
  // the stale candidate from both the row and the restored session.
  await b.evaluate(()=>document.querySelector('#history-test .history-name__title').hidden=true)
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/9000000000000000005 · 排队中 · 2026-05-01 06:00:00/)
  await b.evaluate(()=>document.querySelector('#history-test .history-name__title').hidden=false)
  await pressOuter('刷新状态')
  assert.doesNotMatch(await outer.locator('.observed').textContent(),/9000000000000000005/)
  await b.evaluate(()=>document.getElementById('history-test').remove())
  await click('#read')
  await pressOuter('刷新状态')
  assert.doesNotMatch(await outer.locator('.observed').textContent(),/9000000000000000005/)
  console.log('PASS • mismatched workflow excluded, title cannot fake progress, timestamp stays with its own card')
  await b.evaluate(()=>document.querySelector('aside').insertAdjacentHTML('afterbegin',
    '<div id="running">Standard private-title 生成中 00:02 <span>taskid: 9000000000000000002</span></div>'))
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/9000000000000000002 · 生成中/)
  assert.doesNotMatch(await outer.innerText(),/9000000000000000001|private-title|只有提交前的记录|网页提示重新加载|任务列表为空/)
  const activeMarkup=await b.evaluate(()=>document.querySelector('#running').innerHTML)
  await b.evaluate(()=>document.querySelector('#running').innerHTML='<div>taskid: 9000000000000000002 运行时长: 00:44 任务失败</div><button>重试</button>')
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/9000000000000000002 · 失败/)
  await b.evaluate(()=>{
    document.querySelector('#running').hidden=true
    document.querySelector('aside').insertAdjacentHTML('beforeend','<div>taskid: 9000000000000000004 运行时长: 00:15 <button>下载</button></div>')
  })
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/9000000000000000002 · 任务卡暂时不可见/)
  assert.match(await outer.innerText(),/可能是历史任务/)
  assert.doesNotMatch(await outer.innerText(),/9000000000000000004/)
  assert.match(await outer.locator('.observed details').textContent(),/9000000000000000004/)
  await click('#read')
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/9000000000000000002 · 任务卡暂时不可见/)
  await b.evaluate(markup=>{
    const card=document.querySelector('#running')
    card.innerHTML=markup
    card.hidden=false
  },activeMarkup)
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/9000000000000000002 · 生成中/)
  assert.doesNotMatch(await outer.innerText(),/9000000000000000001|private-title/)
  await b.evaluate(()=>{
    document.querySelector('#running').innerHTML='<div>Standard private-title taskid: 9000000000000000002 运行模式: Standard 运行时长: 00:14 14 天后过期</div><button>下载</button>'
    document.querySelector('aside').insertAdjacentHTML('beforeend','<div>排队中 taskid：9000000000000000003</div>')
  })
  await pressOuter('刷新状态')
  assert.match(await outer.innerText(),/9000000000000000002 · 结果可下载 · 00:14/)
  assert.match(await outer.innerText(),/9000000000000000003 · 排队中/)
  assert(await outer.getByRole('button',{name:'运行一次'}).isDisabled())
  assert(await outer.getByRole('button',{name:'中断当前任务'}).isHidden())
  assert.equal(await outer.getByRole('button',{name:'匹配此回执'}).count(),0)
  assert.equal(await b.frames()[1].evaluate(()=>window.submits),1)
  p.once('dialog',d=>d.accept())
  await pressOuter('结束跟踪')
  assert.doesNotMatch(await outer.innerText(),/9000000000000000002/)
  assert.equal(await ledger.count(),0)
  assert.equal(await outer.getByRole('button',{name:'核对同工作流其他页'}).count(),0)
  console.log('PASS • parent task cards, 19-digit IDs, completion, privacy, competing jobs and no retry')
  await a.evaluate(()=>{
    const graph=window.app.graph
    const image={name:'image',type:'combo',value:'original.png',options:{values:['original.png','sample.png']}}
    const list={name:'media_state',type:'hidden',value:'{"images":[]}'}
    window.uploads=0
    graph._nodes.push({id:4,type:'LoadImage',widgets:[image],onDragDrop:async e=>{
      const file=e.dataTransfer.files[0]
      if(file.type!=='image/png'||!file.size)return false
      window.uploads++
      image.options.values.push(file.name)
      image.value=file.name
      return true
    }},{id:5,type:'MediaLoader',widgets:[list],properties:{},__h3MediaLoaderWidget:{setValue(v){window.rendered=v}}})
  })
  await click('#read')
  await click('#fields > summary')
  const media=p.locator('#params .media').first()
  const expand=async n=>{await p.locator('#params > details > summary').filter({hasText:'#'+n+' '}).first().click()}
  const imageValue=()=>a.evaluate(()=>window.app.graph._nodes.find(n=>n.id===4).widgets[0].value)
  const upload=async allow=>{
    const wait=p.waitForEvent('filechooser')
    await p.getByRole('button',{name:'从本机上传并替换'}).click()
    const chooser=await wait
    p.once('dialog',d=>allow?d.accept():d.dismiss())
    await chooser.setFiles({mimeType:'image/png',name:'upload.png',buffer:fs.readFileSync(path.join(ext,'icon16.png'))})
    await ready()
  }
  await expand(4)
  await upload(false)
  assert.equal(await a.evaluate(()=>window.uploads),0)
  await a.evaluate(()=>window.app.graph._nodes[1].widgets[0].value='sample.png')
  await upload(true)
  assert.equal(await a.evaluate(()=>window.uploads),0)
  assert.match(await p.innerText('#notice'),/素材已变化/)
  await a.evaluate(()=>window.app.graph._nodes[1].widgets[0].value='original.png')
  await upload(true)
  assert.equal(await imageValue(),'upload.png',await p.innerText('#notice'))
  assert.equal(await a.evaluate(()=>window.uploads),1)
  await undo()
  assert.equal(await imageValue(),'original.png')
  await expand(4)
  await media.locator('select').last().selectOption('sample.png')
  await media.getByRole('button',{name:'预览替换'}).click();await ready()
  assert.equal(await imageValue(),'original.png')
  await click('#diff .primary')
  assert.equal(await imageValue(),'sample.png')
  await undo()
  await expand(5)
  await p.locator('#params .media').last().locator('select').last().selectOption('sample.png')
  await p.getByRole('button',{name:'预览追加'}).click();await ready()
  await click('#diff .primary')
  assert.equal(await a.evaluate(()=>JSON.parse(window.rendered).images[0].filename),'sample.png')
  await click('#ai')
  assert(!/sample\.png|upload\.png|original\.png/.test(await p.textContent('#data')))
  await click('#local')
  await undo()
  assert.equal(await a.evaluate(()=>JSON.parse(window.rendered).images.length),0)
  assert.equal((await state(b.frames()[1])).nodes.length,1)
  console.log('PASS • sandbox file chooser cancel, stale loader guard, drop, verified reference, list synchronization, privacy and undo')
  await a.evaluate(()=>{
    const make=(path,steps)=>({path,key:path.split('/').pop(),isModified:false,async load(){
      return {activeState:{version:.4,links:[],nodes:[{id:3,type:'KSampler',pos:[1,2],inputs:[],outputs:[],widgets_values:[steps]}]}}
    }})
    const flows=[make('workflows/start.json',21),make('workflows/x/智驾验证-Flux.json',41),make('workflows/y/Flux.json',42)]
    window.saves=0
    const workflow={activeWorkflow:flows[0],persistedWorkflows:{value:flows},saveWorkflow:async current=>{
      window.saves++
      current.isModified=false
    }}
    window.app.extensionManager={workflow}
    window.app.loadGraphData=async (data,clean,restore,target)=>{
      window.app.graph.configure(data)
      workflow.activeWorkflow=target
    }
  })
  await click('#check')
  assert.match(await p.innerText('#report'),/工作流列表/)
  assert(!/Flux|start\.json/.test(await p.innerText('#report')))
  await click('#read')
  await preview('步数=33')
  await a.evaluate(()=>{const w=window.app.extensionManager.workflow;w.activeWorkflow={...w.activeWorkflow}})
  await aRow.locator('.primary').click();await ready()
  assert.match(await p.innerText('#notice'),/工作流已切换/)
  assert.deepEqual(await both(),[21,32])
  await click('#cancel')
  const only=p.locator('#tabs .canvasRow').filter({hasText:'QA-A'}).getByRole('button',{name:'单独读取'})
  await only.click();await ready()
  assert.equal(await p.locator('#tabs input:checked').count(),1)
  assert.equal(await p.locator('#tasks article').count(),1)
  const pick=async()=>{
    await task.locator('summary').click()
    await control('读取列表')
    await task.locator('input[type=search]').fill('Flux')
    assert.equal(await task.locator('select option').count(),3)
    assert.equal(await task.locator('select').inputValue(),'')
    const list=task.locator('.fullPicker')
    await list.locator('.pickerChoice').first().waitFor()
    assert.doesNotMatch(await list.innerText(),/智驾验证/)
    await list.locator('.pickerChoice').filter({hasText:'x/Flux.json'}).click()
    assert.equal(await task.locator('select').inputValue(),'workflows/x/智驾验证-Flux.json')
    await task.locator('input[type=search]').fill('y/Flux')
    assert.equal(await task.locator('select').inputValue(),'workflows/y/Flux.json')
  }
  await pick()
  await a.evaluate(()=>{window.app.extensionManager.workflow.activeWorkflow.isModified=true})
  p.once('dialog',d=>d.accept())
  await control('切换到所选工作流')
  assert.match(await p.innerText('#notice'),/未保存/)
  assert.equal(await a.evaluate(()=>window.saves),0)
  await click('#read')
  await pick()
  p.once('dialog',d=>d.dismiss())
  await control('保存当前并切换')
  assert.equal(await a.evaluate(()=>window.saves),0)
  p.once('dialog',d=>d.accept())
  await control('保存当前并切换')
  assert.match(await p.innerText('#notice'),/已切换并核对/)
  assert.equal(await a.evaluate(()=>window.saves),1)
  assert.deepEqual(await both(),[42,32])
  await preview('步数=36')
  await a.evaluate(()=>history.pushState({},'', '/workflow/other'))
  await click('#diff .primary')
  assert.match(await p.innerText('#notice'),/网页已跳转/)
  assert.deepEqual(await both(),[42,32])
  console.log('PASS • tab isolation, same-path replacement, duplicate filenames, dirty-state guard, explicit save, verified workflow switch, SPA navigation')
  await a.evaluate(()=>{
    history.replaceState({},'', '/workflow/a')
    const field={name:'text',value:'start',type:'text',callback(){if(window.mutate)window.steps=21}}
    const node=(class_type,inputs)=>({class_type,inputs})
    window.steps=20
    window.batch=1
    window.singleRuns=[]
    window.app.graph._nodes=[{id:10,type:'CLIPTextEncode',widgets:[field]}]
    window.app.graphToPrompt=async()=>{
      const output={
        1:node('CheckpointLoaderSimple',{ckpt_name:'test.safetensors'}),
        2:node('EmptyLatentImage',{width:512,height:704,batch_size:window.batch}),
        3:node('KSampler',{steps:window.steps,model:['1',0],positive:['10',0],negative:['11',0],latent_image:['2',0]}),
        4:node('VAEDecode',{samples:['3',0],vae:['1',2]}),
        5:node('SaveImage',{images:['4',0]}),
        10:node('CLIPTextEncode',{clip:['1',1],text:field.value}),
        11:node('CLIPTextEncode',{clip:['1',1],text:'negative'})
      }
      if(window.advanced){
        output[3]=node('SamplerCustomAdvanced',{guider:['6',0],sampler:['7',0],sigmas:['8',0],noise:['9',0],latent_image:['2',0]})
        output[6]=node('CFGGuider',{model:['1',0],positive:['10',0],negative:['11',0]})
        output[7]=node('KSamplerSelect',{sampler_name:'euler'})
        output[8]=node('BasicScheduler',{model:['1',0],steps:window.steps})
        output[9]=node('RandomNoise',{noise_seed:123})
      }
      return {output}
    }
    window.app.queuePrompt=async(pos,n)=>{
      window.singleRuns.push([field.value,pos,n])
      return {prompt_id:'qa-single-'+window.singleRuns.length}
    }
  })
  await click('#read')
  await click('#identify')
  assert.equal(await p.inputValue('#scope'),'id:10',await p.innerText('#notice'))
  assert.match(await p.innerText('#identified'),/512×704/)
  assert.equal(await p.locator('#allowed input:checked').count(),1)
  assert.deepEqual(await a.evaluate(()=>window.singleRuns),[])
  const runOne=async (value,decision='accept')=>{
    await p.fill('#instruction','#10 text='+value)
    if(!await p.isVisible('#allowed input'))await click('#drive summary')
    await p.locator('#allowed input').check()
    let msg=''
    const onDialog=async d=>{msg=d.message();await d[decision]()}
    p.on('dialog',onDialog)
    try{await click('#single')}finally{p.off('dialog',onDialog)}
    return msg
  }
  const runs=()=>a.evaluate(()=>window.singleRuns)
  assert.match(await runOne('cancel','dismiss'),/512×704/)
  await a.evaluate(()=>{window.batch=2})
  assert.equal(await runOne('batch'),'')
  assert.match(await p.innerText('#notice'),/标准单张/)
  await a.evaluate(()=>{window.batch=1;window.mutate=true})
  await runOne('graph drift')
  assert.match(await p.innerText('#notice'),/有变化，已阻止提交/)
  assert.deepEqual(await runs(),[])
  await a.evaluate(()=>{window.mutate=false;window.advanced=true})
  assert.match(await runOne('one landscape'),/提交一次 RunningHub/)
  assert.deepEqual(await runs(),[['one landscape',0,1]])
  assert.match(await task.innerText(),/qa-single-1/)
  assert(await p.isDisabled('#single'))
  assert.match(await task.innerText(),/qa-single-1/)
  assert.equal((await runs()).length,1)
  console.log('PASS • opt-in one-image mode, cancel, batch guard, graph drift, advanced sampler and duplicate prevention')
  const aiBeforeFailure=mockedAI
  await a.evaluate(()=>{
    window.emit('execution_success',{prompt_id:'qa-single-1'})
    const graph=window.app.graph
    graph._nodes=[
      {id:2,type:'EmptyLatentImage',widgets:[{name:'batch_size',value:4}]},
      {id:3,type:'KSampler',widgets:[{name:'steps',value:20}],inputs:[{name:'latent_image',link:1}]}
    ]
    graph.links={1:{origin_id:2,origin_slot:0}}
    window.app.graphToPrompt=async()=>({output:{
      2:{class_type:'EmptyLatentImage',inputs:{batch_size:graph._nodes[0].widgets[0].value}},
      3:{class_type:'KSampler',inputs:{steps:graph._nodes[1].widgets[0].value,latent_image:['2',0]}}
    }})
    window.app.queuePrompt=async()=>{
      window.submits++
      window.emit('execution_error',{prompt_id:'other',node_id:2,message:'private-failure'})
      window.emit('execution_error',{prompt_id:'oom-test',node_id:3,exception_message:'CUDA out of memory at /private-failure/file'})
      return {prompt_id:'oom-test'}
    }
  })
  await click('#read')
  const initialSubmits=await submit()
  const batchValue=()=>a.evaluate(()=>window.app.graph._nodes[0].widgets[0].value)
  p.once('dialog',d=>d.accept())
  await control('运行一次')
  await checkStatus(/节点 #3 失败.*显存不足/)
  assert.doesNotMatch(await task.innerText(),/private-failure|节点 #2 失败/)
  await control('定位失败节点')
  assert.deepEqual(await a.evaluate(()=>Object.keys(window.app.canvas.selected_nodes)),['3'])
  await checkStatus(/节点 #3 失败/)
  await p.selectOption('#scope','id:3')
  await control('预览批量降为 1')
  assert.match(await p.innerText('#notice'),/纳入操作范围/)
  await p.selectOption('#scope','all')
  await control('预览批量降为 1')
  assert.match(await p.innerText('#diff'),/#2 · batch_size/)
  assert.equal(await batchValue(),4)
  await a.evaluate(()=>window.app.graph.links[1].origin_slot=1)
  await click('#diff .primary')
  assert.match(await p.innerText('#notice'),/失败回执或画布已变化/)
  assert.equal(await batchValue(),4)
  await a.evaluate(()=>window.app.graph.links[1].origin_slot=0)
  await click('#diff .primary')
  assert.equal(await batchValue(),1,await p.innerText('#notice'))
  await click('#records article:first-child button:last-child')
  assert.equal(await batchValue(),4)
  await a.evaluate(()=>window.app.graph.links[1].origin_slot=1)
  await click('#read')
  await checkStatus(/节点 #3 失败/)
  await control('定位失败节点')
  assert.match(await p.innerText('#notice'),/失败回执或画布已变化/)
  assert.equal(await submit(),initialSubmits+1)
  assert.equal(mockedAI,aiBeforeFailure)
  console.log('PASS • scoped failure hints, private errors, node focus, guarded batch preview, apply and undo without retry')
  await a.evaluate(()=>{
    const graph=window.app.graph
    graph._nodes=[{id:989,type:'SelfLiftAvatarH3Sampler',widgets:[
      {name:'highres_tiling',value:true},{name:'highres_tiling_mode',value:'global_stream'}]}]
    graph.links={}
    window.app.graphToPrompt=async()=>({output:{
      989:{class_type:'SelfLiftAvatarH3Sampler',inputs:Object.fromEntries(graph._nodes[0].widgets.map(w=>[w.name,w.value]))}
    }})
    window.app.queuePrompt=async()=>{
      window.submits++
      window.emit('execution_error',{prompt_id:'patch-test',node_id:989,exception_message:'selflift-Avatar global: unsupported H3 block patch; private-failure'})
      return {prompt_id:'patch-test'}
    }
  })
  await click('#read')
  p.once('dialog',d=>d.accept())
  await control('运行一次')
  await checkStatus(/节点 #989 失败.*模型补丁/)
  assert.doesNotMatch(await task.innerText(),/private-failure/)
  await control('预览关闭高分辨率分块')
  assert.match(await p.innerText('#diff'),/#989 · highres_tiling/)
  const flags=()=>a.evaluate(()=>window.app.graph._nodes[0].widgets.map(w=>w.value))
  assert.deepEqual(await flags(),[true,'global_stream'])
  await click('#diff .primary')
  assert.deepEqual(await flags(),[false,'global_stream'])
  const afterRepair=await submit()
  assert.equal(afterRepair,initialSubmits+2)
  console.log('PASS • H3 sampler patch failure, scoped opt-out preview, retained combo and no retry')
  // Planning is local even in AI mode. One tab has an image pipeline,
  // the other an embedded video graph with overlapping numeric node IDs.
  const makeRoute=(video)=>{
    const g=window.app.graph
    g.links={}
    const node=(id,type,connections={},fields={})=>({id,type,
      widgets:Object.entries(fields).map(([name,value])=>({name,value})),
      inputs:Object.entries(connections).map(([name,from])=>{
        const link=id+'-'+name
        g.links[link]={origin_id:from,origin_slot:0}
        return {name,link}
      })
    })
    g._nodes=video?[
      node(1,'LoadImage',{},{image:'private-image.png'}),
      node(2,'MiniMaxH3EasyMediaLoader',{images:1}),
      node(3,'MiniMaxH3Easy',{media:2},{prompt:'private-video'}),
      node(4,'CreateVideo',{images:3}),node(5,'SaveVideo',{video:4})
    ]:[
      node(1,'CLIPTextEncode',{},{text:'private-image'}),
      node(2,'EmptyLatentImage'),node(3,'KSampler',{positive:1,latent_image:2}),
      node(4,'VAEDecode',{samples:3}),node(5,'SaveImage',{images:4})
    ]
  }
  await a.evaluate(makeRoute,false)
  await b.frames()[1].evaluate(makeRoute,true)
  for(const box of boxes)await box.check()
  await click('#read')
  await click('#ai')
  const goal='生成一张湖边木舟照片，再做成 10 秒视频'
  await p.fill('#instruction',goal)
  await click('#route')
  assert.equal(await p.locator('#routeList article').count(),2)
  assert.match(await p.innerText('#routeList'),/第 1 步 · 文生图.*QA-A.*第 2 步 · 图生视频.*QA-B/s)
  assert.doesNotMatch(await p.innerText('#routeList'),/private-/)
  assert.equal(await p.locator('#tabs input:checked').count(),2)
  await p.setViewportSize({width:320,height:620})
  assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  if(process.env.ROUTE_SHOT)await p.screenshot({path:process.env.ROUTE_SHOT})
  await b.frames()[1].evaluate(()=>window.app.graph._nodes[0].widgets[0].value='changed.png')
  const chooseVideo=async()=>{await p.locator('#routeList article').filter({hasText:'QA-B'}).locator('button').click();await ready()}
  await chooseVideo()
  assert.match(await p.innerText('#notice'),/画布有变化/)
  assert.equal(await p.locator('#tabs input:checked').count(),2)
  await click('#read')
  await click('#route')
  await chooseVideo()
  assert.equal(await p.locator('#tabs input:checked').count(),1)
  assert.equal(await p.inputValue('#scope'),'id:3')
  assert.match(await p.textContent('#params'),/MiniMaxH3Easy/)
  assert.equal(await p.inputValue('#instruction'),goal)
  assert.equal(await p.locator('#allowed input:checked').count(),0)
  assert.equal(await b.frames()[1].evaluate(()=>window.submits),1)
  assert.equal(await submit(),afterRepair)
  assert.equal(mockedAI,aiBeforeFailure)
  await click('#local')
  await p.fill('#instruction','模仿这个视频')
  await click('#route')
  assert.match(await p.innerText('#routeList'),/没有识别到/)
  await p.fill('#instruction','图生视频')
  assert(await p.isHidden('#routing'))
  await p.setViewportSize({width:360,height:780})
  console.log('PASS • two-tab local routing, explicit pick, stale graph refusal and prompt isolation with no generation')
  if(fixture){
    const initial=JSON.parse(fs.readFileSync(fixture,'utf8'))
    await p.setInputFiles('#file',fixture);await ready()
    const exportFile=async()=>{
      const wait=p.waitForEvent('download')
      await click('#export')
      return JSON.parse(fs.readFileSync(await (await wait).path(),'utf8'))
    }
    const commands=['#27 步数=12\n#40 提示词=测试\n#17 帧数=85\n#27 标题=主采样器\n#27 移动到 310,400\n#27 配色=蓝\n旁路 #27','断开 #16.1','连接 #40.0 → #16.1','注释 #27 步数','分组 #16,#27 采样','删除 #40']
    for(const line of commands){
      await preview(line)
      assert(await p.isVisible('#diff .primary'),await p.innerText('#diff'))
      if(line.startsWith('删除'))p.once('dialog',d=>d.accept())
      await click('#diff .primary')
      assert.match(await p.innerText('#notice'),/已应用 1/)
    }
    const edited=await exportFile()
    assert.equal(edited.nodes.find(n=>n.id===27).widgets_values[0],12)
    assert.equal(edited.nodes.find(n=>n.id===27).mode,4)
    assert.equal(edited.links.length,initial.links.length-1)
    assert.equal(edited.groups.length,initial.groups.length+1)
    for(const line of commands)await undo()
    assert(JSON.stringify(await exportFile())===JSON.stringify(initial),'undo did not restore input')
    console.log('PASS • WAN2.1 offline: eight fields, disconnect, connect, note, group, delete, export and six consecutive undo steps')
    for(const [idx,node,field,key,mediaId,mediaKey] of [[3,17,'steps',1,44,0],[4,65,'seed',1,16,'video']]){
      if(!process.argv[idx])continue
      const file=process.argv[idx],original=JSON.parse(fs.readFileSync(file,'utf8'))
      await p.setInputFiles('#file',file);await ready()
      const widget=(data,id,k)=>data.nodes.find(n=>n.id===id).widgets_values[k]
      const proposed=widget(original,node,key)===16?17:16
      await preview('#'+node+' '+field+'='+proposed)
      await click('#diff .primary')
      assert.equal(widget(await exportFile(),node,key),proposed)
      await p.selectOption('#scope','id:'+mediaId)
      await p.locator('#fields').evaluate(d=>d.open=true)
      const ref=idx===3?'sample.png':'sample.mp4'
      await p.locator('#params .media input').fill(ref)
      await p.getByRole('button',{name:'预览替换'}).click();await ready()
      await click('#diff .primary')
      assert.equal(widget(await exportFile(),mediaId,mediaKey),ref)
      await undo();await undo()
      assert(JSON.stringify(await exportFile())===JSON.stringify(original),'restore failure in sample '+idx)
      console.log('PASS • '+(idx===3?'Flux':'SeedVR2')+' offline parameter + media edit, export and full undo')
    }
  }
  assert.equal(mockedAI,4)
  await click('#setup')
  await click('#clear')
  assert.deepEqual(await p.evaluate(()=>chrome.storage.session.get(['model','key','modelList'])),{})
  assert.deepEqual(errors,[])
 }finally{await c.close()}
}
run().catch(e=>{console.error(e.stack.slice(0,500));process.exitCode=1})
