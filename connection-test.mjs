// Only generated credentials and a throwaway profile. Close the entire browser
// process between checks so a passing test cannot depend on storage.session.
import assert from 'node:assert/strict'
import {chromium} from 'playwright'
import {mkdtemp,rm} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {resolve,join} from 'node:path'
import {randomUUID} from 'node:crypto'

const dir=await mkdtemp(join(tmpdir(),'rh-profile-'))
const ext=resolve(process.env.EXTENSION_PATH||'Chrome扩展')
const sample='sk-'+randomUUID()
const errors=[]
let id
async function launch(fn){
  const c=await chromium.launchPersistentContext(dir,{channel:'chromium',headless:true,args:[
    '--disable-background-networking','--disable-extensions-except='+ext,'--load-extension='+ext]})
  try{
    await c.route(/^https?:/,r=>{errors.push('unexpected network request');return r.abort()})
    if(!id)id=new URL((c.serviceWorkers()[0]||await c.waitForEvent('serviceworker')).url()).hostname
    const p=await c.newPage()
    p.on('pageerror',e=>errors.push(e.name))
    p.setDefaultTimeout(5000)
    await p.goto('chrome-extension://'+id+'/panel.html#settings')
    await p.waitForSelector('#settings[open]')
    const close=async selector=>{
      await p.click(selector)
      await p.waitForSelector('#settings',{state:'hidden'})
    }
    const check=async expected=>{
      const matches=await p.evaluate(async k=>{
        const {connection}=await import('./connection.js')
        return (await connection(true)).key===k
      },expected)
      assert.equal(matches,true)
      assert.equal((await p.inputValue('#key')).length,0)
      assert.ok(!(await p.innerText('body')).includes(sample))
    }
    await fn(p,close,check)
  }finally{await c.close()}
}
try{
  await launch(async(p,close,check)=>{
    await check(undefined)
    assert.ok(await p.isChecked('#rememberKey'))
    await p.fill('#key',sample)
    await p.selectOption('#model','deepseek-v4-pro')
    await close('#save')
    await check(sample)
    assert.equal(await p.evaluate(async()=>!!(await chrome.storage.session.get('key')).key),false)
    assert.equal(await p.evaluate(async sample=>JSON.stringify(await chrome.storage.local.get(null)).includes(sample),sample),false)
  })
  await launch(async(p,close,check)=>{
    assert.match(await p.innerText('#keyState'),/已记住/)
    assert.equal(await p.inputValue('#model'),'deepseek-v4-pro')
    assert.ok(await p.isChecked('#rememberKey'))
    await check(sample)
    await p.fill('#key','sk-'+randomUUID())
    await close('#close')
    await p.click('#setup');await p.waitForSelector('#settings[open]')
    await check(sample)
    await p.selectOption('#model','deepseek-flash')
    await close('#save')
    await check(sample)
    await p.goto('chrome-extension://'+id+'/studio.html')
    assert.equal(await p.inputValue('#brain'),'ai')
    await p.fill('#idea','生成一张山谷的照片')
    await p.click('#go')
    await p.waitForSelector('#review[open]')
    assert.match(await p.innerText('#dialogTitle'),/deepseek-flash/)
    await p.click('#review [value=cancel]')
  })
  console.log('PASS • cold browser restart, remembered key and model, blank reuse, cancel, both UIs, no API requests')
  await launch(async(p,close,check)=>{
    await check(sample)
    await p.uncheck('#rememberKey')
    await close('#save')
    await check(sample)
  })
  await launch(async(p,close,check)=>{
    await check(undefined)
    await p.fill('#key',sample);await p.check('#rememberKey')
    await close('#save')
    await p.click('#setup')
    await close('#clear')
    await check(undefined)
  })
  await launch(async(p,close,check)=>{
    await check(undefined)
    assert.equal(await p.inputValue('#model'),'deepseek-flash')
    assert.match(await p.innerText('#keyState'),/尚未设置/)
  })
  assert.deepEqual(errors,[])
  console.log('PASS • session-only opt-out and explicit removal survive process restarts')
}finally{await rm(dir,{recursive:true,force:true})}
