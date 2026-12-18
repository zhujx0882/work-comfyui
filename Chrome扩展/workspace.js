// Only inspect visible workflow cards on RunningHub's own workspace. The
// website owns navigation. Never infer an editor ID from a title or tab.
const workspace='https://www.runninghub.cn/workspace'
export function workspaceCards(selection){
  if(location.origin!=='https://www.runninghub.cn'||!/^\/workspace\/?$/.test(location.pathname))return {error:'工作台已切换页面，请刷新列表。'}
  const visible=e=>e&&e.getClientRects().length&&getComputedStyle(e).visibility==='visible'
  const cards=[]
  for(const card of document.querySelectorAll('.workflow-cards .workflow-card')){
    const title=card.querySelector('.card-content .card-info .card-title-row .card-title')
    if(!visible(title)||title.closest('button,.card-actions,input,[contenteditable=true]'))continue
    const name=(title.getAttribute('title')||title.innerText).trim()
    const time=card.querySelector('.card-time')?.innerText.trim()||''
    if(name)cards.push({name,time,title})
  }
  if(!selection){
    if(cards.length)return {items:cards.map(({name,time})=>({name,time}))}
    if(document.querySelector('input[placeholder="搜索工作流名称"]')&&/暂无工作流|没有找到工作流|暂无数据/.test(document.body.innerText))return {items:[]}
    return null
  }
  const matches=cards.filter(x=>x.name===selection.name&&x.time===selection.time)
  if(matches.length!==1)return {error:'工作流已更新或同名同时间，请刷新列表或到工作台核对。'}
  const title=matches[0].title
  title.scrollIntoView({block:'center'})
  title.click()
  return {clicked:true}
}

const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms))
const inspect=async(tabId,selection=null)=>{
  const [result]=await chrome.scripting.executeScript({target:{tabId},func:workspaceCards,args:[selection]})
  return result?.result
}
async function findWorkspace(){
  const tabs=await chrome.tabs.query({currentWindow:true,url:workspace+'*'})
  return tabs.find(t=>!t.discarded&&/^\/workspace\/?$/.test(new URL(t.url).pathname))||
    chrome.tabs.create({url:workspace,active:false})
}
// Only a direct request for a plan may open a workspace card. Never run a graph.
export async function openWriter(){
  const tab=await findWorkspace()
  for(let attempt=0;attempt<24;attempt++){
    const result=await inspect(tab.id).catch(()=>null)
    if(result?.items){
      const writers=result.items.filter(item=>item.name==='写作助手')
      if(writers.length!==1)throw Error('请在「我的工作流」打开唯一的「写作助手」，再刷新画布。')
      if((await inspect(tab.id,writers[0]))?.clicked)return
      break
    }
    await wait(500)
  }
  throw Error('工作台尚未就绪，请在「我的工作流」打开写作助手后重试。')
}
export function workflowMenu(){
  const dialog=document.createElement('dialog')
  dialog.id='flowBrowser'
  dialog.setAttribute('aria-label','我的工作流')
  document.body.append(dialog)
  function add(tag,text='',parent=dialog){
    const el=document.createElement(tag)
    el.textContent=text;parent.append(el)
    return el
  }
  const bar=add('div')
  add('h2','我的工作流',bar)
  const reload=add('button','刷新列表',bar)
  add('button','关闭',bar).onclick=()=>dialog.close()
  const filter=add('input')
  filter.type='search';filter.placeholder='搜索已保存的工作流'
  filter.setAttribute('aria-label',filter.placeholder)
  const status=add('p')
  status.setAttribute('role','status')
  const list=add('div')
  list.className='flowList'
  const visit=add('button','前往 RunningHub 工作台')
  let tabId,items=[],serial=0
  visit.onclick=async()=>{
    const t=tabId&&await chrome.tabs.get(tabId).catch(()=>null)
    if(t?.url?.startsWith(workspace))await chrome.tabs.update(tabId,{active:true})
    else await chrome.tabs.create({url:workspace})
    dialog.close()
  }
  function render(){
    list.replaceChildren()
    const q=filter.value.trim().toLowerCase()
    for(const item of items){
      if(!item.name.toLowerCase().includes(q))continue
      const row=add('button','',list)
      add('span',item.name,row)
      if(item.time)add('small',item.time,row)
      row.onclick=()=>open(item)
    }
    status.textContent=items.length?'工作台已加载 '+items.length+' 个'+(q?' · 匹配 '+list.childElementCount+' 个':'')+'。其他文件夹请在工作台切换后刷新。':'工作台暂无匹配的工作流，请检查文件夹与搜索条件。'
  }
  async function open(item){
    const token=++serial
    list.inert=reload.disabled=filter.disabled=true
    status.textContent='正在打开 '+item.name+'…'
    try{
      // Dispatch the site's click directly from the user's selection.
      const result=await inspect(tabId,item)
      if(token!==serial)return
      if(!result?.clicked){
        status.textContent=result?.error||'列表已变化，请刷新后再选。'
        return
      }
      for(let n=0;n<25&&token===serial;n++){
        const editors=await chrome.tabs.query({currentWindow:true,url:'https://www.runninghub.cn/workflow/*',active:true})
        if(token!==serial)return
        if(editors.some(t=>t.id===tabId||t.openerTabId===tabId)){dialog.close();return}
        await wait(400)
      }
      if(token===serial)status.textContent='暂未确认编辑器打开。请先检查新标签，若没有新页，请到工作台点击对应标题。'
    }catch{if(token===serial)status.textContent='工作台不可用，请刷新列表。'}
    finally{if(token===serial)list.inert=reload.disabled=filter.disabled=false}
  }
  async function load(){
    const token=++serial
    items=[];list.replaceChildren()
    reload.disabled=filter.disabled=true
    status.textContent='正在从 RunningHub 工作台读取…'
    try{
      const tab=await findWorkspace()
      if(token!==serial)return
      tabId=tab.id
      for(let n=0;n<60&&token===serial;n++){
        const result=await inspect(tabId).catch(()=>null)
        if(token!==serial)return
        if(result?.error){status.textContent=result.error;return}
        if(result?.items){items=result.items;render();return}
        if(n===5)status.textContent='工作台仍在加载，可前往工作台确认登录和文件夹。'
        await wait(750)
      }
      if(token===serial)status.textContent='未读到工作流，请前往工作台确认登录并打开「我的工作流」，再刷新列表。'
    }catch{if(token===serial)status.textContent='无法打开工作台，请检查网站访问权限。'}
    finally{if(token===serial)reload.disabled=filter.disabled=false}
  }
  dialog.onclose=()=>{serial++;items=[];list.replaceChildren();list.inert=false}
  filter.oninput=render
  reload.onclick=load
  for(const trigger of document.querySelectorAll('#myFlows,[data-workspace]'))trigger.onclick=()=>{
    filter.value=trigger.dataset.workspace||''
    dialog.showModal()
    load()
  }
}
