// Isolated extension test. No personal browser profile or live workflow.
const {chromium}=require(process.env.PLAYWRIGHT_PATH||'playwright')
const path=require('node:path')
const assert=require('node:assert/strict')
const {pathToFileURL}=require('node:url')
const ext=process.env.EXTENSION_PATH||path.join(__dirname,'Chrome扩展')
async function run(){
  const c=await chromium.launchPersistentContext('',{channel:'chromium',headless:true,args:['--disable-extensions-except='+ext,'--load-extension='+ext,'--disable-background-networking']})
  try{
    const errors=[]
    c.on('page',p=>p.on('pageerror',e=>errors.push(e.message)))
    await c.route(/^https?:/,r=>{errors.push('unexpected network request');return r.abort()})
    const worker=c.serviceWorkers()[0]||await c.waitForEvent('serviceworker',{timeout:12000})
    assert.equal(await worker.evaluate(()=>chrome.action.getPopup({})), '')
    const base=new URL('./',worker.url()).href
    assert.equal((await worker.evaluate(()=>chrome.sidePanel.getPanelBehavior())).openPanelOnActionClick,true)
    assert.equal((await worker.evaluate(()=>chrome.sidePanel.getOptions({}))).path,'studio.html')
    const popup=base+'manual.html'
    const page=await c.newPage()
    page.setDefaultTimeout(4500)
    await page.setViewportSize({width:740,height:580})
    await page.goto(popup)
    await page.waitForSelector('body.popup #launch:enabled')
    const fit=()=>page.evaluate(()=>['body','aside','main'].every(s=>{
      const el=document.querySelector(s)
      return el.scrollWidth<=el.clientWidth+1
    }))
    if(process.env.MANUAL_OUT)await page.screenshot({path:path.join(process.env.MANUAL_OUT,'popup.png')})
    assert.equal(await page.locator('nav a').count(),10)
    for(const link of await page.locator('nav a').all()){
      const hash=await link.getAttribute('href')
      await link.click()
      assert.equal(await page.locator('section:visible').count(),1)
      assert(await page.locator(hash).isVisible())
      assert(await fit(),hash)
    }
    await page.fill('#search','max_rows')
    assert(await page.isVisible('#imitate'))
    await page.fill('#search','thiswillnotmatch')
    assert(await page.isVisible('#noResults'))
    await page.fill('#search','图生视频')
    await page.locator('nav a[href="#video"]').click()
    assert.match(await page.getAttribute('#expand','href'),/full=1#video$/)
    const opened=c.waitForEvent('page')
    await page.click('#expand')
    const standalone=await opened
    await standalone.waitForSelector('#video h1')
    assert(await standalone.isVisible('#print'))
    await page.goto(base+'panel.html')
    const manual=c.waitForEvent('page')
    await page.click('#guide')
    const book=await manual
    await book.waitForSelector('#start h1')
    await book.setViewportSize({width:360,height:690})
    assert(await book.evaluate(()=>document.body.scrollWidth<=innerWidth))
    assert(await book.isVisible('#launch'))
    await book.click('#launch')
    await book.waitForSelector('#message:not([hidden])')
    const state=await book.innerText('#message')
    console.log('Side panel API:',state)
    assert.match(state,/已打开侧栏/)
    await page.goto(pathToFileURL(path.join(ext,'manual.html')).href)
    assert(await page.isVisible('#print'))
    assert(await page.isHidden('#launch'))
    await page.setViewportSize({width:1200,height:900})
    const version=JSON.parse(require('node:fs').readFileSync(path.join(ext,'manifest.json'),'utf8')).version
    assert.deepEqual(await page.locator('.folio').evaluateAll(rows=>rows.map(row=>row.dataset.version)),Array(10).fill('v'+version))
    if(process.env.MANUAL_OUT){
      await page.pdf({path:path.join(process.env.MANUAL_OUT,'manual.pdf'),format:'A4',printBackground:true,preferCSSPageSize:true,outline:true,tagged:true,displayHeaderFooter:true,headerTemplate:'<span></span>',footerTemplate:'<div style="width:100%;text-align:center;font:10px sans-serif;color:#52736b"><span class="pageNumber"></span>　/　<span class="totalPages"></span></div>'})
    }
    assert.deepEqual(errors,[])
    console.log('PASS • studio action, 10 chapters, search and section links, full-page view, sidebar entry and offline mode')
  }finally{await c.close()}
}
run().catch(e=>{console.error(e);process.exitCode=1})
