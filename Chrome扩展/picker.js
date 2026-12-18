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
    root.open=false
    summary.focus({preventScroll:true})
  }
  function render(){
    list.replaceChildren()
    for(const opt of select.options){
      if(!opt.value)continue
      const item=describe(opt)
      if(ownsSearch&&!matches(item.search||item.name,search.value))continue
      const choice=make(list,'button','pickerChoice')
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
    if(!list.children.length)make(list,'p','pickerNone','没有匹配项，试试更短的关键词。')
    list.scrollTop=0
  }
  root.ontoggle=()=>{
    if(!root.open)return
    if(ownsSearch)search.value=''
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
    const choices=[...list.querySelectorAll('button:enabled')]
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
