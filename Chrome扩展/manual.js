const $=id=>document.getElementById(id)
const extension=location.protocol==='chrome-extension:'
const popup=extension&&!new URLSearchParams(location.search).has('full')
const sections=Array.from(document.querySelectorAll('section'))
const main=document.querySelector('main')
const nav=document.querySelector('nav')
const number=i=>String(i+1).padStart(2,'0')
const terms=sections.map(page=>(page.dataset.label+page.textContent).toLowerCase())
const title=document.title
document.body.classList.toggle('popup',popup)
$('expand').hidden=!popup
$('print').hidden=popup
$('print').onclick=()=>window.print()
function status(text){
  $('message').textContent=text
  $('message').hidden=!text
}
if(extension){
  $('launch').hidden=false
  chrome.windows.getCurrent().then(({id})=>{
    $('launch').disabled=false
    $('launch').onclick=async()=>{
      try{
        await chrome.sidePanel.open({windowId:id})
        if(popup)window.close()
        else status('已打开侧栏。切回 RunningHub 编辑器即可读取画布。')
      }catch{
        status('暂时不能打开侧栏。请在普通 Chrome 窗口重试，或从浏览器侧边栏选择工作流智驾。')
      }
    }
  }).catch(()=>status('未能识别当前窗口，请重新打开手册。'))
}
sections.forEach((page,i)=>{
  const a=document.createElement('a')
  a.href='#'+page.id
  a.textContent=page.dataset.label
  a.dataset.number=number(i)
  nav.append(a)
  const label=document.createElement('div')
  label.className='folio'
  label.dataset.version=document.querySelector('.brand small').textContent.trim().split(/\s+/).pop()
  label.textContent='工作流智驾　/　'+number(i)+'　'+page.dataset.label
  page.prepend(label)
})
for(const pre of document.querySelectorAll('pre')){
  const button=document.createElement('button')
  button.className='copy'
  button.textContent='复制'
  button.setAttribute('aria-label','复制示例指令')
  button.onclick=async()=>{
    try{
      await navigator.clipboard.writeText(pre.textContent)
      button.textContent='已复制'
      setTimeout(()=>{button.textContent='复制'},1600)
    }catch{
      const selection=getSelection()
      selection.removeAllRanges()
      selection.selectAllChildren(pre)
      status('已选中示例，请按 ⌘C 或 Ctrl+C 复制。')
    }
  }
  const block=document.createElement('div')
  block.className='example'
  pre.before(block)
  block.append(pre,button)
}
function show(id){
  const index=Math.max(0,sections.findIndex(p=>p.id===id))
  const page=sections[index]
  sections.forEach((s,i)=>{
    s.hidden=index!==i
    nav.children[i].setAttribute('aria-current',index===i?'page':'false')
  })
  document.title=page.dataset.label+' · '+title
  $('expand').href='manual.html?full=1#'+page.id
  for(const [link,n] of [[$('prev'),index-1],[$('next'),index+1]]){
    link.hidden=!sections[n]
    if(!link.hidden){
      link.href='#'+sections[n].id
      link.textContent=n<index?'← '+sections[n].dataset.label:sections[n].dataset.label+' →'
    }
  }
  main.scrollTop=0
  status('')
}
function filter(){
  const query=$('search').value.trim().toLowerCase()
  const hits=[]
  terms.forEach((text,i)=>{
    nav.children[i].hidden=!text.includes(query)
    if(!nav.children[i].hidden)hits.push(i)
  })
  $('noResults').hidden=hits.length>0
  if(query&&hits.length)show(sections[hits[0]].id)
}
$('search').oninput=filter
$('search').onkeydown=e=>{
  if(e.key==='Enter')nav.querySelector('a:not([hidden])')?.click()
}
function go(id){
  $('search').value=''
  filter()
  show(id)
  main.focus({preventScroll:true})
}
document.addEventListener('click',e=>{
  const link=e.target.closest('a[href^="#"]')
  if(!link)return
  e.preventDefault()
  if(link.hash!==location.hash)history.pushState(null,'',link.hash)
  go(link.hash.slice(1))
})
window.onpopstate=()=>go(location.hash.slice(1))
show(location.hash.slice(1))
