const { chromium }=require("playwright")
const fs=require("node:fs")
const assert=require("node:assert/strict")
const code=fs.readFileSync("PostBrowser.swift","utf8").split('let draftScript = #"""')[1].split('"""#')[0]
async function main(){
 const browser=await chromium.launch({channel:"chrome",headless:true})
 try{
  const page=await browser.newPage()
  await page.route("**/*",r=>r.fulfill({contentType:"text/html",body:"<!doctype html><body></body>"}))
  await page.goto("https://fixture.invalid/post")
  for (const [kind,cls] of [["B站","ql-editor"],["抖音","zone-container"],["小红书","tiptap"],["图文","ProseMirror"]]){
   const image=kind==="图文"
   await page.setContent(`<input placeholder="填写标题"><div contenteditable="true" class="${cls}"></div><input multiple type=file accept="${image?'image':'video'}/*"><button onclick="window.posted=true">发布</button>`)
   await page.evaluate(()=>document.querySelector('input[type=file]').onclick=e=>{e.preventDefault();window.upload=true})
   const run=(action,extra={})=>page.evaluate(({code,args})=>Function(...Object.keys(args),code)(...Object.values(args)),{code,args:{originURL:'https://fixture.invalid',allowed:['/post'],title:'城市',caption:'镜头 #旅行',count:image?3:1,combine:kind==='抖音',action,image,...extra}})
   assert.match(await run('inspect'),/控件可见/)
   assert.equal(await run('progress'),'unknown')
   assert.match(await run('upload'),/请求选择/)
   assert.ok(await page.evaluate(()=>window.upload))
   assert.match(await run('fill'),/已填写/)
   assert.equal(await page.locator('div').innerText(),'镜头 #旅行')
   await run('fill',{title:'其他标题'})
   assert.equal(await page.locator('input').first().inputValue(),'城市')
   assert.match(await run('fill',{originURL:'https://other.invalid'}),/官方发布页/)
   assert.match(await run('fill',{allowed:['/account']}),/官方发布页/)
   assert.ok(!await page.evaluate(()=>window.posted))
   await page.setContent('<input type=password><input placeholder="标题">')
   assert.match(await run('fill'),/登录/)
   await page.setContent('<input type=file accept="video/*"><input type=file accept="video/*">')
   assert.match(await run('upload'),/未找到/)
   const checkUpload=async(html,expected)=>{
     await page.setContent(html+'<button onclick="window.posted=true">发布</button>')
     assert.equal(await run('progress'),expected)
     assert.ok(!await page.evaluate(()=>window.posted))
   }
   await checkUpload('<p>今日任务完成 90%</p>','unknown')
   await checkUpload('<p>上传中 37.8%</p>','progress:37')
   await checkUpload('<progress aria-label="上传" value="0.6"></progress>','progress:60')
   await checkUpload('<p>上传进度 100%</p>','progress:100')
   await checkUpload('<p>上传完成</p>',image?'progress':'uploaded')
   await checkUpload('<p>全部上传成功</p>','uploaded')
   await checkUpload('<p>上传完成</p><p>上传失败，请重试</p>','failed')
   await checkUpload('<p>发布失败</p>','rejected')
   await checkUpload('<p>投稿成功</p>','receipt')
   await checkUpload('<div contenteditable="true"><p>投稿成功</p></div>','unknown')
   await checkUpload('<p>上传进度 100%</p><p>全部上传完成</p>','uploaded')
   await page.setContent('<input type=text value="上个草稿"><input type=file accept="video/*">')
   assert.match(await run('upload'),/已有内容/)
   await checkUpload('<p>请在投稿成功后查看</p>','unknown')
   await checkUpload('<p>上传中 42%</p><input type=file accept="video/*">','progress:42')
   assert.equal(await run('upload'),'progress:42')
  }
  console.log("PASS transfer · progress, partial album, error, receipt and duplicate guard")
  console.log('PASS local fixtures · four post types, no submission, login, origin, ambiguity and user edits')
  // All requests intercepted by page.route above. No network or live files.
  await page.goto('https://member.bilibili.com/platform/upload/video/frame')
  const bili=action=>page.evaluate(({code,action})=>Function('originURL','allowed','action','image','count',code)(location.origin,[location.pathname],action,false,1),{code,action})
  const widget='<div class="bcc-upload-wrapper"><div class="upload-area" onclick="window.picked++"><div class="upload-btn no-events">上传视频</div></div><input type=file multiple accept=".mp4,.mov" hidden></div>'
  await page.setContent('<input type=file multiple accept=".mp4,.mov" onclick="window.wrong=true;return false"><input type=file accept=".txt">')
  await page.evaluate(()=>{window.picked=0})
  assert.match(await bili('inspect'),/等待/)
  assert.match(await bili('upload'),/未找到/)
  await page.evaluate(w=>document.body.insertAdjacentHTML('beforeend',w),widget)
  assert.match(await bili('inspect'),/控件可见/)
  assert.match(await bili('upload'),/请求选择/)
  assert.equal(await page.evaluate(()=>window.picked===1&&!window.wrong),true)
  await page.evaluate(w=>document.body.insertAdjacentHTML('beforeend',w),widget)
  assert.match(await bili('upload'),/未找到/)
  assert.equal(await page.evaluate(()=>window.picked),1)
  console.log('PASS Bili · transient picker ignored, official area selected once, duplicate blocked')
  const call=async(action,ticket='one')=>page.evaluate(({code,args})=>Function(...Object.keys(args),code)(...Object.values(args)),{code,args:{action,ticket,originURL:'https://member.bilibili.com',allowed:['/platform/upload/video/frame'],count:1,image:false,filename:'横版.mp4',bytes:3,title:'雨线之前',caption:'城市比赛',combine:false}})
  async function setup(title='横版'){
    await page.setContent(widget+'<div id="form"></div>')
    await page.evaluate(()=>{window.picked=0;window.clicks=0})
    assert.equal(await call('upload'),'已请求选择素材')
    await page.locator('input[type=file]').setInputFiles({name:'横版.mp4',mimeType:'video/mp4',buffer:Buffer.from('abc')})
    await page.evaluate(title=>{
      document.querySelector('#form').innerHTML='<input placeholder="标题"><textarea placeholder="简介"></textarea><button id="commit" onclick="window.clicks++"><span>立即投稿</span></button>'
      document.querySelector('[placeholder="标题"]').value=title
    },title)
    await call('fill')
  }
  await setup()
  assert.equal(await call('checkSubmission'),'ready')
  assert.notEqual(await call('commitSubmission','other'),'clicked')
  assert.equal(await call('commitSubmission'),'clicked')
  assert.notEqual(await call('commitSubmission'),'clicked')
  assert.equal(await page.evaluate(()=>window.clicks),1)
  await setup('作者自定义标题')
  assert.equal(await page.locator('[placeholder="标题"]').inputValue(),'作者自定义标题')
  assert.notEqual(await call('commitSubmission'),'clicked')
  for(const html of ['<button>立即投稿</button>','<div role="dialog">验证</div>','<input required>']){
    await setup()
    await page.evaluate(h=>document.body.insertAdjacentHTML('beforeend',h),html)
    assert.notEqual(await call('commitSubmission'),'clicked')
    assert.equal(await page.evaluate(()=>window.clicks),0)
  }
  await setup()
  await page.locator('#commit').evaluate(e=>e.disabled=true)
  assert.notEqual(await call('commitSubmission'),'clicked')
  await page.locator('#commit').evaluate(e=>e.disabled=false)
  await page.locator('#commit').click()
  assert.notEqual(await call('commitSubmission'),'clicked')
  assert.equal(await page.evaluate(()=>window.clicks),1)
  console.log('PASS automatic submission · exact title, one click, manual click, disabled, required, dialog, ambiguity')
  for(const type of ['red-video','red-album','douyin']){
    const image=type==='red-album',combine=type==='douyin'
    const originURL=combine?'https://creator.douyin.com':'https://creator.xiaohongshu.com'
    const route=combine?'/creator-micro/content/upload':'/publish/publish'
    const target=image?'image':'video'
    const expected=image?[{name:'01.jpg',size:3},{name:'02.jpg',size:4}]:[{name:'video.mp4',size:5}]
    const files=expected.map(f=>({name:f.name,mimeType:image?'image/jpeg':'video/mp4',buffer:Buffer.alloc(f.size)}))
    const run=async(action,ticket='confirmed')=>page.evaluate(({code,args})=>Function(...Object.keys(args),code)(...Object.values(args)),{code,args:{originURL,allowed:[route,'/creator-micro/content/publish'],action,ticket,expected,filename:expected[0].name,image,combine,count:expected.length,title:'城市',caption:'电影短片'}})
    async function prepare(reverse=false){
      await page.goto(originURL+route+'?target='+target)
      await page.setContent('<input type=file '+(image?'multiple accept=".jpg,.jpeg,.png,.webp"':'accept=".mp4,.mov"')+'><header><button onclick="window.wrong=true">发布</button></header>')
      await page.evaluate(()=>{window.clicks=0;document.querySelector('input').onclick=e=>e.preventDefault()})
      assert.equal(await run('upload'),'已请求选择素材')
      await page.locator('input[type=file]').setInputFiles(reverse?[...files].reverse():files)
      if(combine)await page.evaluate(()=>history.pushState({},'', '/creator-micro/content/publish'))
      await page.evaluate(combine=>{
        document.body.insertAdjacentHTML('beforeend',(combine?'':'<input placeholder="填写标题">')+'<div class="tiptap" contenteditable=true></div><button onclick="window.clicks++"><span>发布</span></button><button onclick="window.wrong=true">定时发布</button>')
      },combine)
    }
    await prepare()
    assert.equal(await run('fill'),'已填写标题和正文，请核对')
    if(combine)assert.equal(await page.locator('.tiptap').innerText(),'城市\n电影短片')
    assert.equal(await run('checkSubmission'),'ready')
    assert.notEqual(await run('commitSubmission',''),'clicked')
    assert.equal(await run('commitSubmission'),'clicked')
    assert.notEqual(await run('commitSubmission'),'clicked')
    assert.ok(await page.evaluate(()=>window.clicks===1&&!window.wrong))
    await prepare()
    await run('fill')
    await page.locator('.tiptap').fill('edited')
    assert.notEqual(await run('commitSubmission'),'clicked')
    if(image){
      await prepare(true)
      assert.match(await run('fill'),/未能核对/)
      assert.notEqual(await run('commitSubmission'),'clicked')
      await prepare()
      await run('fill')
      await page.evaluate(()=>history.replaceState({},'', '?target=video'))
      assert.notEqual(await run('commitSubmission'),'clicked')
    }
    console.log('PASS',type,'single post, file order, edit and wrong target guards')
  }
  await page.goto('https://fixture.invalid/post')
  const status=fs.readFileSync('PostStatus.swift','utf8').split('let postStatusScript = #"""')[1].split('"""#')[0]
  async function check(html,kind='other'){
   await page.setContent(html)
   return page.evaluate(({status,kind})=>Function('originURL','route','title','earliest','kind',status)('https://fixture.invalid','/post','雨线之前',new Date(2026,11,19,22,9).getTime(),kind),{status,kind})
  }
  const item=(state,type='视频',day=19)=>`<article><h3>雨线之前</h3><div>2026年12月${day}日 22:10:00</div><div>${type}</div><span>${state}</span></article>`
  assert.equal(await check('<span>已发布 12</span>'),'当前页未见')
  assert.equal(await check('<button>扫码登录</button>'),'需登录')
  assert.equal(await check(item('已发布','视频',12)),'待核实')
  assert.equal(await check(item('上传成功')),'待核实')
  assert.equal(await check(item('投稿成功')),'已提交')
  assert.equal(await check(item('审核未通过')),'未通过')
  assert.equal(await check(item('已发布')+item('审核中')),'待核实')
  const pair=item('已发布')+item('审核中','图文')
  assert.equal(await check(pair,'video'),'已发布')
  assert.equal(await check(pair,'album'),'审核中')
  assert.equal(await check(item('发布失败')),'发布失败')
  console.log('PASS publication status · counts, login, date, ambiguity, video vs album, moderation')
 }finally{await browser.close()}
}
main().catch(e=>{console.error(e);process.exitCode=1})
