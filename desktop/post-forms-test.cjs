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
  await setup()
  await page.evaluate(()=>{
    document.querySelector("textarea").remove()
    document.querySelector("#form").insertAdjacentHTML("beforeend",'<input placeholder="标题" style="visibility:hidden">')
  })
  assert.match(await call('fill'),/已填标题/)
  assert.notEqual(await call('commitSubmission'),'clicked')
  await page.evaluate(()=>document.querySelector("#form").insertAdjacentHTML('beforeend','<textarea placeholder="简介"></textarea>'))
  assert.match(await call('fill'),/已填写/)
  assert.equal(await call('checkSubmission'),'ready')
  await page.evaluate(()=>document.querySelector("#form").insertAdjacentHTML('beforeend','<div class="captcha-container">请验证</div>'))
  assert.match(await call('commitSubmission'),/验证/)
  await page.evaluate(()=>{
    document.querySelector(".captcha-container").remove()
    document.querySelector("#form").insertAdjacentHTML("beforeend",'<textarea placeholder="简介"></textarea>')
  })
  assert.notEqual(await call('commitSubmission'),'clicked')
  assert.equal(await page.evaluate(()=>window.clicks),0)
  console.log('PASS staged form · delayed description, hidden title, verification and duplicate fields')
  // Reproduce the three field layouts and the two real pre-submit failures.
  const form=(action,args={})=>page.evaluate(({code,args})=>Function(...Object.keys(args),code)(...Object.values(args)),{code,args:{action,originURL:'https://member.bilibili.com',allowed:['/platform/upload/video/frame'],ticket:'one',title:'雨线之前',caption:'城市比赛',count:1,image:false,combine:false,ai:true,...args}})
  await setup()
  await page.evaluate(()=>document.body.insertAdjacentHTML('beforeend','<input readonly placeholder="创作声明"><div>添加封面</div><div>当前速度：0.6MB/s 剩余时间：1分钟</div><div>55%</div>'))
  assert.equal(await form('progress'),'progress:55')
  assert.match(await form('commitSubmission'),/声明/)
  await page.evaluate(()=>document.querySelector('[placeholder="创作声明"]').value='含AI生成内容')
  assert.match(await form('commitSubmission'),/视频封面/)
  assert.equal(await page.evaluate(()=>window.clicks),0)
  await page.evaluate(()=>{document.body.insertAdjacentHTML('beforeend','<p>Σ( ° △ °|||) 请先上传封面</p>');document.querySelector('#commit').click()})
  assert.equal(await form('progress'),'coverError')
  console.log('PASS Bili · speed and percent, AI and missing-cover gates, decorated rejection')
  await setup()
  await page.evaluate(()=>{
    document.body.insertAdjacentHTML('beforeend','<input id=decl readonly placeholder="创作声明"><div><h3>分区</h3><span role=combobox>游戏</span></div><div id=tags><div><input placeholder="按回车键Enter创建标签"></div></div>')
    document.querySelector('#decl').onclick=()=>{
      const li=document.createElement('li');li.innerText='含AI生成内容';document.body.appendChild(li)
      li.onclick=()=>{document.querySelector('#decl').value=li.innerText;li.remove()}
    }
    const box=document.querySelector('[role=combobox]')
    box.onclick=()=>{
      const opt=document.createElement('li');opt.innerText='动画';document.body.appendChild(opt)
      opt.onclick=()=>{box.innerText=opt.innerText;opt.remove()}
    }
    const tags=document.querySelector('#tags')
    tags.onkeydown=e=>{if(e.key==='Enter'){const span=document.createElement('span');span.innerText=e.target.value;tags.appendChild(span);e.target.value=''}}
  })
  const animation=action=>form(action,{animationCategory:true,topics:'#原创动画 #国风武侠'})
  for(let i=0;i<6;i++)assert.equal(await animation('prepareForm'),'preparing')
  assert.equal(await animation('checkSubmission'),'ready')
  assert.equal(await page.locator('[role=combobox]').innerText(),'动画')
  assert.equal(await page.evaluate(()=>window.clicks),0)
  assert.equal(await animation('commitSubmission'),'clicked')
  assert.notEqual(await animation('commitSubmission'),'clicked')
  console.log('PASS Bili · confirmed animation category, matching tags and AI selection before one submit')
  await setup()
  await page.evaluate(()=>{
    document.body.insertAdjacentHTML('beforeend','<input readonly placeholder="创作声明" value="含AI生成内容"><div><h3>分区</h3><span role=combobox>动画</span></div><div class="tag-list"><input placeholder="创建标签"><span>原创动画</span><span>国风武侠</span><span>保留的标签</span></div><div id=empty>添加封面</div><section id=covers><div>以下为系统推荐封面，使用AI生成可获取更优质封面</div><div style="display:flex;gap:8px"><div>AI生成</div></div></section>')
    const tags=document.querySelector('.tag-list')
    for(const name of ['生活记录','记录','剪辑']){
      const item=document.createElement('div')
      item.innerHTML='<span>'+name+'</span><svg class="close" width="9" height="9"></svg>'
      item.lastChild.onclick=()=>item.remove()
      tags.appendChild(item)
    }
    for(let i=0;i<5;i++){
      const card=document.createElement('div')
      card.style.cssText='width:100px;height:77px;background-image:url("data:image/svg+xml,%3Csvg/%3E")'
      card.onclick=()=>{window.chosen=i;document.querySelector('#empty').remove()}
      document.querySelector('#covers').lastChild.appendChild(card)
    }
  })
  const cover=action=>form(action,{animationCategory:true,topics:'#原创动画 #国风武侠',suggestedCover:true})
  assert.match(await cover('checkSubmission'),/旧标签/)
  for(let i=0;i<3;i++)assert.equal(await cover('prepareForm'),'preparing')
  assert.match(await animation('prepareForm'),/视频封面/)
  assert.equal(await cover('prepareForm'),'preparing')
  assert.equal(await page.evaluate(()=>window.chosen),0)
  assert.match(await page.locator('.tag-list').innerText(),/保留的标签/)
  assert.equal(await cover('commitSubmission'),'clicked')
  assert.notEqual(await cover('commitSubmission'),'clicked')
  console.log('PASS Bili · known stale defaults only, CSS cover row and no duplicate')

  const newPath='/creator-micro/content/post/video'
  const dy=(action,overrides={})=>form(action,{originURL:'https://creator.douyin.com',allowed:['/creator-micro/content/upload',newPath],filename:'首集.mp4',bytes:3,combine:true,...overrides})
  await page.goto('https://creator.douyin.com/creator-micro/content/upload')
  await page.setContent('<input type=file accept="video/*">')
  await page.evaluate(()=>{window.clicks=0;document.querySelector('input').onclick=e=>e.preventDefault()})
  assert.equal(await dy('upload'),'已请求选择素材')
  await page.locator('input[type=file]').setInputFiles({name:'首集.mp4',mimeType:'video/mp4',buffer:Buffer.from('abc')})
  await page.evaluate(path=>{
    history.pushState({},'',path)
    document.body.innerHTML='<p>已上传： 45.0MB/83.5MB</p><p>53%</p><input placeholder="填写作品标题，为作品获得更多流量"><div contenteditable=true>&#8203;</div><button onclick="window.clicks++">发布</button>'
  },newPath)
  assert.equal(await dy('progress'),'progress:53')
  await page.evaluate(()=>{
    document.querySelectorAll('p').forEach(e=>e.remove())
    document.body.insertAdjacentHTML('beforeend','<p>重新上传</p><p>预览视频</p><p>快速检测</p><div>选择封面</div><div>选择封面</div><span id=ai>请选择自主声明</span>')
    document.querySelector('#ai').onclick=()=>{
      document.body.insertAdjacentHTML('beforeend','<div role=dialog><span>对作品内容添加声明</span><span id=option>内容由AI生成</span><button id=ok>确定</button></div>')
      document.querySelector('#option').onclick=()=>document.querySelector('[role=dialog]').insertAdjacentHTML('beforeend','<span>作者声明：内容由AI生成</span>')
      document.querySelector('#ok').onclick=()=>{document.querySelector('[role=dialog]').remove();document.querySelector('#ai').innerText='内容由AI生成'}
    }
  })
  assert.equal(await dy('progress'),'uploaded')
  assert.match(await dy('fill'),/已填写/)
  assert.equal(await page.locator('[contenteditable]').innerText(),'城市比赛')
  assert.match(await dy('checkSubmission'),/声明/)
  for(let i=0;i<3;i++)assert.equal(await dy('prepareForm'),'preparing')
  assert.match(await dy('commitSubmission'),/封面/)
  await page.evaluate(async()=>{
    const area=document.createElement('section')
    area.innerHTML='<span>智能推荐封面</span>'
    document.body.appendChild(area)
    for(let i=0;i<2;i++){
      const img=new Image()
      img.src='data:image/svg+xml,'+encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="200" height="120"></svg>')
      area.appendChild(img)
      await img.decode()
      img.onclick=()=>{
        const dialog=document.createElement('section');dialog.setAttribute('role','dialog')
        dialog.innerHTML='<span>是否确认应用此封面？</span><button>确定</button>'
        document.body.appendChild(dialog)
        dialog.querySelector('button').onclick=()=>{
          dialog.remove()
          document.querySelectorAll('div:not([contenteditable])').forEach(e=>e.remove())
        }
      }
    }
  })
  assert.match(await dy('prepareForm',{suggestedCover:false}),/封面/)
  for(let i=0;i<2;i++)assert.equal(await dy('prepareForm',{suggestedCover:true}),'preparing')
  assert.equal(await page.evaluate(()=>window.clicks),0)
  assert.equal(await dy('checkSubmission'),'ready')
  assert.equal(await dy('commitSubmission'),'clicked')
  assert.notEqual(await dy('commitSubmission'),'clicked')
  assert.equal(await page.evaluate(()=>window.clicks),1)
  console.log('PASS Douyin · post/video, split upload progress, blank rich-text editor, verified AI declaration, dual covers and one submit')
  await page.goto('https://creator.douyin.com'+newPath)
  await page.setContent('<input type=file accept="video/*" onclick="return false">')
  assert.equal(await dy('upload'),'已请求选择素材')
  await page.locator('input[type=file]').setInputFiles({name:'首集.mp4',mimeType:'video/mp4',buffer:Buffer.from('abc')})
  await page.evaluate(()=>{
    window.clicks=0
    document.body.innerHTML='<input placeholder="作品标题"><div contenteditable=true></div><button onclick="window.clicks++">发布</button><button onclick="window.wrong=true">确定</button><div id="ai">请选择自主声明</div><span>作者声明：内容由AI生成</span><span id="missing">选择封面</span><section><h5>智能推荐封面</h5><div id="row" style="display:flex;gap:6px"></div></section>'
    document.querySelector('#ai').onclick=()=>{
      const sheet=document.createElement('section')
      sheet.innerHTML='<h5><span>对作品内容添加声明</span><span>帮助他人减少困惑</span></h5><p>请选择声明类型（单选）</p><label><input type=radio name=ai><span>内容由AI生成</span></label><label><input type=radio name=ai>无需添加自主声明</label><button>取消</button><button>确定</button>'
      sheet.lastChild.onclick=()=>{
        if(!sheet.querySelector('input').checked)window.wrong=true
        else document.querySelector('#ai').innerText='内容由AI生成'
        sheet.remove()
      }
      document.body.appendChild(sheet)
    }
  })
  assert.match(await dy('fill'),/已填写/)
  const mobile=action=>dy(action,{suggestedCover:true})
  for(let i=0;i<3;i++)assert.equal(await mobile('prepareForm'),'preparing')
  await page.evaluate(async()=>{
    for(let i=0;i<3;i++){
      const img=new Image()
      img.src='data:image/svg+xml,'+encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="81" height="61"></svg>')
      document.querySelector('#row').appendChild(img)
      await img.decode()
      img.onclick=()=>{
        window.chosen=i
        const sheet=document.createElement('section')
        sheet.innerHTML='<h5>是否确认应用此封面？</h5><button>取消</button><button>确定</button>'
        sheet.lastChild.onclick=()=>{sheet.remove();document.querySelector('#missing').remove()}
        document.body.appendChild(sheet)
      }
    }
  })
  assert.equal(await mobile('prepareForm'),'preparing')
  assert.notEqual(await mobile('commitSubmission'),'clicked')
  await page.evaluate(()=>document.body.insertAdjacentHTML('beforeend','<div role="dialog" id="other">核对手机<button onclick="window.wrong=true">确定</button></div>'))
  assert.match(await mobile('prepareForm'),/弹窗/)
  await page.locator('#other').evaluate(e=>e.remove())
  assert.equal(await mobile('prepareForm'),'preparing')
  assert.equal(await mobile('commitSubmission'),'clicked')
  assert.notEqual(await mobile('commitSubmission'),'clicked')
  assert.ok(await page.evaluate(()=>window.clicks===1 && window.chosen===0 && !window.wrong))
  console.log('PASS Douyin · unlabeled h5 sheets, scoped radio and buttons, external modal, 81px covers')

  await page.goto('https://creator.douyin.com'+newPath)
  await page.setContent('<input type=file accept="video/*" onclick="return false">')
  assert.equal(await dy('upload'),'已请求选择素材')
  await page.locator('input[type=file]').setInputFiles({name:'首集.mp4',mimeType:'video/mp4',buffer:Buffer.from('abc')})
  await page.evaluate(()=>{
    window.clicks=0
    document.body.innerHTML='<input placeholder="作品标题"><div contenteditable=true></div><span id="count">0 / 1000</span><span>内容由AI生成</span><button onclick="window.clicks++">发布</button>'
    const field=document.querySelector('[contenteditable]')
    field.oninput=()=>{
      window.saved=field.innerText.split('\n').pop()
      document.querySelector('#count').innerText=window.saved.length+' / 1000'
    }
  })
  const multi='拍了六年，她没退。\n#动画短剧 #一枪跨越八百年\n本作品含 AI 生成内容。'
  const rich=action=>dy(action,{caption:multi})
  assert.match(await rich('fill'),/已填写/)
  assert.equal(await page.evaluate(()=>window.saved),multi.replace(/\n/g,' '))
  assert.equal(await rich('checkSubmission'),'ready')
  await page.locator('#count').evaluate(e=>e.innerText='13 / 1000')
  assert.match(await rich('commitSubmission'),/字数/)
  assert.equal(await page.evaluate(()=>window.clicks),0)
  await page.locator('#count').evaluate(e=>e.innerText='雨线之前 '+window.saved)
  assert.equal(await rich('checkSubmission'),'ready')
  await page.locator('[contenteditable]').press('End')
  await page.keyboard.type('a')
  assert.match(await rich('commitSubmission'),/已改变/)
  console.log('PASS Douyin · rich editor stores one full block, 13-character loss, preview and later manual edits')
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
    if(type==='red-video'){
      await prepare()
      const red=(action,overrides={})=>form(action,{originURL,allowed:[route],ticket:'confirmed',filename:expected[0].name,expected,bytes:5,ai:true,...overrides})
      await page.evaluate(()=>{
        document.body.insertAdjacentHTML('beforeend','<div>重新上传</div><div>video.mp4</div><div>默认截取第一帧作为封面。优质的封面会吸引更多人浏览笔记</div><p>笔记预览</p><span id=menu>添加内容类型声明</span>')
        const menu=document.querySelector('#menu')
        menu.onclick=()=>{
          const el=document.createElement('li');el.innerText='笔记含AI合成内容';document.body.appendChild(el)
          el.onclick=()=>{menu.innerText=el.innerText;el.remove()}
        }
      })
      assert.equal(await red('progress',{filename:'wrong.mp4'}),'unknown')
      assert.equal(await red('progress'),'uploaded')
      assert.match(await red('fill'),/已填写/)
      assert.match(await red('checkSubmission'),/内容类型声明/)
      assert.equal(await red('prepareForm'),'preparing')
      assert.equal(await red('prepareForm'),'preparing')
      assert.equal(await red('checkSubmission'),'ready')
      assert.equal(await red('commitSubmission'),'clicked')
      assert.notEqual(await red('commitSubmission'),'clicked')
      assert.equal(await page.evaluate(()=>window.clicks),1)
      await prepare()
      await page.evaluate(()=>{
        document.querySelector('body > button').disabled=true
        document.body.insertAdjacentHTML('beforeend','<button>重新上传</button><div><span>video</span><span>.mp4</span></div><div>默认截取第一帧作为封面。</div><h3>笔记预览</h3><span id="busy">正在转码</span><div>笔记含AI合成内容</div>')
      })
      assert.equal(await red('progress'),'unknown')
      await page.locator('#busy').evaluate(e=>e.remove())
      assert.equal(await red('progress',{filename:'other.mp4'}),'unknown')
      assert.equal(await red('progress'),'uploaded')
      assert.match(await red('fill'),/已填写/)
      assert.match(await red('commitSubmission'),/尚不可用/)
      await page.locator('body > button').first().evaluate(e=>e.disabled=false)
      assert.equal(await red('commitSubmission'),'clicked')
      assert.notEqual(await red('commitSubmission'),'clicked')
      console.log('PASS Red · split filename, reupload button, transcode and disabled commit')
      console.log('PASS Red · progress disappearance, video filename and preview, AI declaration, no repeat')
    }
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
  const verifyRow=async(originURL,route,html)=>{
    await page.goto(originURL+route)
    await page.setContent(html)
    return page.evaluate(({originURL,route,status})=>Function('originURL','route','title','earliest','kind','body',status)(originURL,route,'雨线之前',new Date(2026,11,19,22,9).getTime(),'other','城市比赛'),{originURL,route,status})
  }
  const dyRow=html=>verifyRow('https://creator.douyin.com','/creator-micro/content/manage',html)
  const metrics='<article><button>雨线之前 城市比赛 #短剧</button><p>2026年12月19日 22:11</p><span>播放</span><span>点赞</span><span>评论</span></article>'
  assert.equal(await dyRow(metrics),'已提交')
  assert.equal(await dyRow(metrics.replace('城市比赛 #短剧','本作品含 AI 生成内容。')),'待核实')
  assert.equal(await dyRow(metrics.replace('</article>','<span>修改审核中</span></article>')),'审核中')
  assert.equal(await dyRow(metrics+metrics),'待核实')
  assert.equal(await dyRow(metrics.replace('之前 ','之前2 ')),'当前页未见')
  assert.equal(await dyRow(metrics.replace('城市比赛','另一集')),'当前页未见')
  assert.equal(await dyRow(metrics.replace('19日','10日')),'待核实')
  assert.equal(await dyRow(metrics.replace('</article>','<span>审核未通过</span></article>')),'未通过')
  const bv='<div>已发布 14</div><article><a href="https://www.bilibili.com/video/BV1234567890">雨线之前</a><p>2026年12月19日 22:11</p><a>编辑</a></article>'
  const bRow=html=>verifyRow('https://member.bilibili.com','/platform/upload-manager/article',html)
  assert.equal(await bRow(bv),'已提交')
  assert.equal(await bRow(bv.replace('www.bilibili.com','fake.invalid')),'待核实')
  const redRow=html=>verifyRow('https://creator.xiaohongshu.com','/new/note-manager',html)
  const note='<div class="note-card"><div>01:45</div><span>雨线之前</span><div class="note-card__row--time">2026-12-19 22:11</div><div class="note-card__row--stats">0</div></div>'
  assert.equal(await redRow(note),'已提交')
  assert.equal(await redRow(note.replace('01:45','审核中')),'审核中')
  console.log('PASS management · combined caption, similar names, changed body, duplicate, moderation, dated BV link alone is not public status')
 }finally{await browser.close()}
}
main().catch(e=>{console.error(e);process.exitCode=1})
