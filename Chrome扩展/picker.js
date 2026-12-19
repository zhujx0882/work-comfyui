// Render user-controlled titles as text, keeping the tab identity separate.
export function matches(text,query){
  const norm=value=>value.normalize('NFKC').toLowerCase()
  const value=norm(text)
  return norm(query).trim().split(/\s+/).every(token=>value.includes(token))
}
export function displayName(value){
  return String(value||'').replace(/(^|[\\/])智驾验证\s*[-－—–]\s*(?=\S)/gu,'$1')
}
export function pageInfo(t){
  const {hostname,pathname}=new URL(t.url)
  const flow=pathname.match(/^\/workflow\/([^/]+)/)?.[1]||''
  const number=String(t.tabId??t.id)
  const original=t.title?.trim()||''
  const name=flow&&(!original||/^runninghub$/i.test(original))?'工作流 '+flow:displayName(original)||hostname
  const detail=['标签 '+number.slice(-5),flow?'工作流 '+flow.slice(-6):hostname].join(' · ')
  return {name,flow,detail,search:[name,original,detail,number,flow,hostname,t.snap?.name||''].join(' ')}
}
function make(parent,tag,cls,text=''){
  const node=document.createElement(tag)
  node.className=cls
  node.textContent=text
  parent.append(node)
  return node
}

// Only fold pages with a known identity. A title is never an identity.
export function pageGroups(items,key){
  const groups=new Map()
  for(const item of items){
    const id=key(item)||item
    if(!groups.has(id))groups.set(id,[])
    groups.get(id).push(item)
  }
  return [...groups.values()]
}
export function pageToggle(parent,change){
  const toggle=make(parent,'button','pageToggle')
  toggle.type='button'
  toggle.onclick=()=>change(toggle.getAttribute('aria-expanded')!=='true')
  return (open,count,filtered=false)=>{
    toggle.hidden=count<2
    toggle.setAttribute('aria-expanded',String(open))
    toggle.textContent=open?'收起其他页面':(filtered?'匹配 ':'已打开 ')+count+' 页'
  }
}

// The original select remains the single source of truth for value and change.
// Display long titles, file paths and tab IDs without the OS menu's width limit.
export function fullPicker(select,{title,describe,search}){
  const root=document.createElement('details')
  root.className='fullPicker'
  root.name='canvas-menu'
  select.after(root)
  const summary=make(root,'summary','pickerSummary')
  const ownsSearch=!search
  if(ownsSearch){
    search=make(root,'input','pickerSearch')
    search.type='search'
    search.placeholder='搜索名称、标签号或工作流编号'
  }
  search.setAttribute('aria-label','搜索'+title)
  const list=make(root,'div','pickerOptions')
  list.setAttribute('role','group')
  list.setAttribute('aria-label',title)
  function label(parent,option){
    parent.replaceChildren()
    const item=option?.value?describe(option):{name:option?.text||'请选择'}
    make(parent,'span','pickerName',item.name)
    if(item.detail)make(parent,'span','pickerDetail',item.detail)
    return item
  }
  function preview(){
    const selected=select.selectedOptions[0]
    const item=label(summary,selected)
    summary.setAttribute('aria-label',[title,item.name,item.detail].filter(Boolean).join('，'))
  }
  function close(){
    if(ownsSearch)search.value=''
    root.open=false
    summary.focus({preventScroll:true})
  }
  function render(){
    list.replaceChildren()
    const options=[...select.options].filter(o=>o.value).map(opt=>({opt,item:describe(opt)}))
    function add(opt,parent){
      const choice=make(parent,'button','pickerChoice')
      choice.type='button'
      label(choice,opt)
      choice.setAttribute('aria-pressed',String(opt.selected))
      choice.disabled=opt.disabled
      choice.onclick=()=>{
        select.selectedIndex=opt.index
        select.dispatchEvent(new Event('change',{bubbles:true}))
        close()
      }
    }
    for(const group of pageGroups(options,o=>o.item.group)){
      const hits=group.filter(({item})=>!ownsSearch||matches(item.search||item.name,search.value))
      if(!hits.length)continue
      const first=hits.find(o=>o.opt.selected)||hits[0]
      add(first.opt,list)
      if(hits.length===1)continue
      const update=pageToggle(list,open=>{
        others.hidden=!open
        update(open,hits.length,hits.length!==group.length)
      })
      const others=make(list,'div','otherPages')
      others.hidden=true
      update(false,hits.length,hits.length!==group.length)
      for(const hit of hits)if(hit!==first)add(hit.opt,others)
    }
    if(!list.children.length)make(list,'p','pickerNone','没有匹配项，试试更短的关键词。')
    list.scrollTop=0
  }
  // A native toggle event is asynchronous. Reset before opening so a fast
  // first keystroke (or paste) survives the delayed event.
  if(ownsSearch)summary.addEventListener('click',()=>{if(!root.open)search.value=''})
  root.ontoggle=()=>{
    if(!root.open){
      if(ownsSearch)search.value=''
      return
    }
    render()
    if(ownsSearch)search.focus({preventScroll:true})
    root.scrollIntoView({block:'nearest'})
  }
  search.addEventListener('input',()=>{
    preview()
    if(!ownsSearch)root.open=select.options.length>2
    if(root.open)render()
  })
  const keyboard=e=>{
    if(e.isComposing)return
    if(e.key==='Escape'&&root.open){e.preventDefault();close();return}
    if(!['ArrowDown','ArrowUp'].includes(e.key))return
    if(!root.open){root.open=true;return}
    const choices=[...list.querySelectorAll('button:enabled')].filter(b=>!b.closest('[hidden]'))
    if(!choices.length)return
    e.preventDefault()
    const index=choices.indexOf(e.target)
    if(e.key==='ArrowUp'&&index===0){search.focus();return}
    choices[Math.min(choices.length-1,Math.max(0,index+(e.key==='ArrowDown'?1:-1)))].focus()
  }
  root.addEventListener('keydown',keyboard)
  if(!ownsSearch)search.addEventListener('keydown',keyboard)
  select.addEventListener('change',preview)
  select.hidden=true
  preview()
}
