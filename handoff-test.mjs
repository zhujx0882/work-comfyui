// Serve the panel as a regular web page in an isolated browser. No installed
// extension, live tabs, account, network, file upload or generation required.
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {createHash} from 'node:crypto'
import {chromium} from 'playwright'

const asset=name=>readFileSync(new URL('./Chrome扩展/'+name,import.meta.url))
const png=asset('icon16.png')
const filename=createHash('sha256').update(png).digest('hex')+'.png'
const browser=await chromium.launch({channel:'chromium',headless:true,args:['--disable-background-networking']})
try{
  const page=await browser.newPage({serviceWorkers:'block'})
  page.setDefaultTimeout(4000)
  const errors=[],extra=[]
  page.on('pageerror',e=>errors.push(e.message))
  const origin='https://fixture.runninghub.cn'
  await page.route('**/*',route=>{
    const req=route.request(),url=new URL(req.url())
    if(req.method()!=='GET'||url.origin!==origin||!/^\/[a-z0-9-]+\.(js|html|css|png)$/.test(url.pathname)){
      extra.push(req.method())
      return route.abort()
    }
    const name=url.pathname.slice(1)
    const type={js:'text/javascript',html:'text/html',css:'text/css',png:'image/png'}[name.split('.')[1]]
    return route.fulfill({contentType:type,body:asset(name)})
  })
  await page.addInitScript(name=>{
    const tab={id:1,title:'QA',url:location.origin+'/workflow/test'}
    const source={name:'image',value:name,options:{values:['changed.png',name]}}
    const list={name:'media_state',type:'hidden',value:'{"images":[]}'}
    window.app={graph:{_nodes:[
      {id:4,type:'LoadImage',widgets:[source]},
      {id:5,type:'MiniMaxH3EasyMediaLoader',widgets:[list]}
    ]},graphToPrompt:async()=>({output:{5:{class_type:'MiniMaxH3EasyMediaLoader',inputs:{media_state:list.value}}}})}
    const storage={get:async()=>({})}
    Object.assign(window.chrome,{
      runtime:{getManifest:()=>({version:'test'})},
      tabs:{query:async()=>[{...tab}],get:async()=>({...tab})},
      storage:{local:storage,session:storage,onChanged:{addListener(){}}},
      scripting:{executeScript:async({func,args=[]})=>[{
        frameId:0,documentId:'fixture',result:structuredClone(await func(...args))
      }]}
    })
  },filename)
  await page.goto(origin+'/panel.html')
  const ready=()=>page.waitForFunction(()=>!document.querySelector('main').inert)
  const press=async selector=>{await page.click(selector);await ready()}
  const select=async()=>{
    const details=page.locator('#params > details').filter({hasText:'MiniMaxH3EasyMediaLoader'}).first()
    if(!await details.evaluate(el=>el.open))await details.locator(':scope > summary').click()
    const chooser=page.waitForEvent('filechooser')
    await details.getByRole('button',{name:'用原图核对并预览交接'}).click()
    await (await chooser).setFiles({name:'local-private.png',mimeType:'image/png',buffer:png})
    await ready()
  }
  const images=()=>page.evaluate(()=>JSON.parse(window.app.graph._nodes[1].widgets[0].value).images)
  await press('#read')
  await press('#fields > summary')
  await select()
  assert.match(await page.innerText('#diff'),/#4 当前文件名/)
  assert.deepEqual(await images(),[])
  await page.evaluate(()=>window.app.graph._nodes[0].widgets[0].value='changed.png')
  await press('#diff .primary')
  assert.match(await page.innerText('#notice'),/已变化/)
  assert.deepEqual(await images(),[])
  await page.evaluate(name=>window.app.graph._nodes[0].widgets[0].value=name,filename)
  await select()
  await press('#diff .primary')
  assert.deepEqual(await images(),[{filename}])
  await select()
  assert.match(await page.innerText('#notice'),/当前图片名与所选 PNG/)
  assert.equal(await page.isVisible('#preview'),false)
  await page.getByRole('button',{name:'撤销上次修改'}).first().click()
  await ready()
  assert.deepEqual(await images(),[])
  assert.doesNotMatch(await page.innerText('body'),/local-private/)
  assert.deepEqual(extra,[])
  assert.deepEqual(errors,[])
  console.log('PASS • offline panel file chooser, preview, stale source, H3 reuse, matching original and undo')
}finally{await browser.close()}
