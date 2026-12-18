import {secret} from './director.js'
let opening
function db(){
  return opening??=new Promise((ok,bad)=>{
    const r=indexedDB.open('rh-library',1)
    r.onupgradeneeded=()=>r.result.createObjectStore('items',{keyPath:'id'})
    r.onsuccess=()=>ok(r.result)
    r.onerror=()=>bad(Error('无法打开本机作品库。'))
  })
}
async function op(method,arg){
  const database=await db()
  return new Promise((ok,bad)=>{
    const tx=database.transaction('items',method==='getAll'?'readonly':'readwrite')
    const request=tx.objectStore('items')[method](arg)
    tx.oncomplete=()=>ok(request.result)
    tx.onabort=()=>bad(Error('本机存储失败，请检查剩余空间。'))
  })
}
export const saveItem=entry=>op('put',entry)
export const allItems=async()=> (await op('getAll',undefined)).sort((a,b)=>b.time-a.time)
export const removeItem=id=>op('delete',id)
export function projectData(raw){
  if(raw?.version!==1||!Array.isArray(raw.shots)||raw.shots.length>24||!raw.form||
    secret(JSON.stringify(raw)))throw Error('项目文件不完整、超过 24 镜或含有敏感信息。')
  const text=(s,max=3000)=>typeof s==='string'?s.slice(0,max):''
  const form={}
  for(const k of ['scene','motion','negative','continuity','style','ratio','quality','seconds','variants','count'])
    form[k]=text(String(raw.form[k]??''))
  const shots=raw.shots.map(s=>({scene:text(s.scene),motion:text(s.motion),seconds:Math.min(10,Math.max(1,Math.round(+s.seconds||5))),caption:text(s.caption,51)}))
  return {id:crypto.randomUUID(),version:1,type:'project',title:text(raw.title,60)||'本机项目',time:Date.now(),
    goal:text(raw.goal,5000),kind:['image','both','video','story','imitate'].includes(raw.kind)?raw.kind:'both',form,shots}
}
export function download(file,name){
  const url=URL.createObjectURL(file),anchor=document.createElement('a')
  anchor.href=url;anchor.download=name;anchor.click()
  setTimeout(()=>URL.revokeObjectURL(url),60000)
}
