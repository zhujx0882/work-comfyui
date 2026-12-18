// One extension-origin database per Chrome profile, separate from project exports.
// A usable profile can decrypt this record. This is not an OS keychain.
const fields=['key','model','modelList']
const locked=fn=>navigator.locks.request('rh-deepseek-settings',fn)
const signal=()=>chrome.storage.session.set({connectionRevision:crypto.randomUUID()})
async function record(method,value){
  const db=await new Promise((ok,fail)=>{
    const open=indexedDB.open('rh-connection',1)
    open.onupgradeneeded=()=>open.result.createObjectStore('settings')
    open.onsuccess=()=>ok(open.result)
    open.onerror=()=>fail(open.error)
  })
  try{
    return await new Promise((ok,fail)=>{
      const tx=db.transaction('settings',method==='get'?'readonly':'readwrite')
      const store=tx.objectStore('settings')
      const request=method==='put'?store.put(value,'deepseek'):store[method]('deepseek')
      tx.oncomplete=()=>ok(request.result)
      tx.onabort=()=>fail(tx.error)
    })
  }finally{db.close()}
}
async function seal(key){
  const cipher=await crypto.subtle.generateKey({name:'AES-GCM',length:256},false,['encrypt','decrypt'])
  const iv=crypto.getRandomValues(new Uint8Array(12))
  const data=await crypto.subtle.encrypt({name:'AES-GCM',iv},cipher,new TextEncoder().encode(key))
  return {cipher,iv,data}
}
async function read(reveal){
  const saved=await record('get')
  if(!saved){
    const {key,model,modelList}=await chrome.storage.session.get(fields)
    return {model,modelList,hasKey:!!key,remember:false,...(reveal?{key}:{})}
  }
  const {model,modelList,secret}=saved
  const info={model,modelList,remember:true,hasKey:!!secret}
  if(!secret||!reveal)return info
  const raw=await crypto.subtle.decrypt({name:'AES-GCM',iv:secret.iv},secret.cipher,secret.data)
  return {...info,key:new TextDecoder().decode(raw)}
}
export function connection(reveal=false){
  return locked(()=>read(reveal)).catch(()=>{throw Error('无法读取已存设置，请在连接设置中清除或重新填写密钥。')})
}
export function saveConnection({key,model,modelList,remember}){
  return locked(async()=>{
    const effective=key||(await read(true)).key
    if(remember){
      const secret=effective?await seal(effective):null
      await record('put',{model,modelList,secret})
      await chrome.storage.session.remove(fields)
    }else{
      await chrome.storage.session.set({model,modelList,...(effective?{key:effective}:{})})
      await record('delete')
    }
    await signal()
    return !!effective
  })
}
export function clearConnection(){
  return locked(async()=>{
    await chrome.storage.session.remove(fields)
    await record('delete')
    await signal()
  })
}
