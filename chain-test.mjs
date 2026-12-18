import assert from 'node:assert/strict'
import {fixture} from './fixture.mjs'
const {a,b,c,p,id,output,requests,errors}=await fixture()
try{
 await p.goto('chrome-extension://'+id+'/panel.html')
 p.setDefaultTimeout(5000)
 const click=async selector=>{await p.click(selector);await p.waitForFunction(()=>!document.querySelector('main').inert)}
 const run=async yes=>{p.once('dialog',d=>yes?d.accept():d.dismiss());await click('#startChain')}
 const clear=async()=>{p.once('dialog',d=>d.accept());await click('#clearChain')}
 const counts=async()=>[await a.evaluate(()=>window.calls),...await b.evaluate(()=>[window.uploads,window.calls])]
 await p.waitForSelector('#tabs input')
 for(const box of await p.locator('#tabs input').all())await box.check()
 await click('#read')
 await run(false)
 assert.deepEqual(await counts(),[0,0,0])
 await run(true)
 assert.deepEqual(await counts(),[1,1,1],await p.innerText('#notice'))
 assert.match(await p.innerText('#chainInfo'),/两页执行完成.*9000000000000000001.*9100000000000000001/)
 assert.doesNotMatch(await p.evaluate(async()=>JSON.stringify(await chrome.storage.session.get(null))),/private-positive|base64|test\.png/)
 await click('#startChain')
 assert.deepEqual(await counts(),[1,1,1])
 console.log('PASS • isolated two-page image to video, original PNG proof, single upload, confirmed IDs and duplicate protection')
 await clear()
 await run(true)
 assert.deepEqual(await counts(),[2,1,2],await p.innerText('#notice'))
 await clear()
 output[10].inputs.text='different'
 await run(true)
 assert.deepEqual(await counts(),[3,1,2])
 assert.match(await p.innerText('#notice'),/执行图/)
 await clear()
 await a.evaluate(()=>window.missing=true)
 await run(true)
 assert.deepEqual(await counts(),[4,1,2])
 assert.match(await p.innerText('#notice'),/原件/)
 assert.equal(requests(),3)
 assert.deepEqual(errors,[])
 console.log('PASS • skip identical upload, reject wrong prompt, missing artifact and unrelated completion')
}finally{await c.close()}
