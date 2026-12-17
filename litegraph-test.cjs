// Run the canvas adapter against @comfyorg/litegraph 0.17.2, no real site or nodes.
const {chromium}=require(process.env.PLAYWRIGHT_PATH||'playwright')
const {readFileSync}=require('node:fs')
const {createHash}=require('node:crypto')
const assert=require('node:assert/strict')
const lib=process.argv[2]||require('node:path').join(__dirname,'node_modules','@comfyorg','litegraph','dist','litegraph.umd.js')
assert.equal(createHash('sha256').update(readFileSync(lib)).digest('hex'),'8dbf227d0cefb071114c0cd775b11e4eb07baf4c6df1a15ce56e67020dfaab33')
async function test(){
  const {canvas}=await import('./Chrome扩展/canvas.js')
  const {editGraph,parseOperation}=await import('./Chrome扩展/structure.js')
  const browser=await chromium.launch({headless:true,channel:'chromium'})
  try{
    const p=await browser.newPage()
    await p.route('**/*',r=>r.fulfill({contentType:'text/html',body:'<title>QA</title><canvas id="graph-canvas" width="800" height="600"></canvas>'}))
    await p.goto('https://www.runninghub.cn/workflow/test')
    await p.addScriptTag({path:lib})
    await p.evaluate(()=>{
      const {LiteGraph,LGraph,LGraphNode,LGraphCanvas}=window.litegraph.js
      class Sampler extends LGraphNode{
        constructor(){
          super('Sampler')
          this.addInput('in','IMAGE')
          this.addOutput('out','IMAGE')
          this.addWidget('number','steps',20,()=>{},{min:1,max:100,precision:0})
          this.serialize_widgets=true
        }
      }
      class Note extends LGraphNode{
        constructor(){
          super('Note')
          this.addWidget('text','note','',()=>{},{})
          this.serialize_widgets=true
        }
      }
      LiteGraph.registerNodeType('Sampler',Sampler)
      LiteGraph.registerNodeType('Note',Note)
      const graph=new LGraph()
      const canvas=new LGraphCanvas(document.getElementById('graph-canvas'),graph)
      window.app={graph,canvas}
      const a=LiteGraph.createNode('Sampler'),b=LiteGraph.createNode('Sampler')
      graph.add(a);graph.add(b)
      a.pos=[30,120];b.pos=[340,120]
      a.connect(0,b,0)
    })
    let snap=await p.evaluate(canvas)
    const dispatch=async req=>{
      const r=await p.evaluate(canvas,{token:snap.token,...req})
      assert(r.ok,r.error)
      return r
    }
    assert.equal(snap.nodes.length,2)
    const [a,b]=snap.nodes.map(n=>n.id)
    assert.equal(snap.nodes[1].inputs[0].from,a)
    await dispatch({select:[a,b]})
    assert.deepEqual((await p.evaluate(canvas)).selected.sort(),[a,b].sort())
    await dispatch({select:[a]})
    assert((await p.evaluate(canvas)).selected.includes(a))
    await dispatch({changes:[{id:a,name:'steps',old:20,value:32},{id:b,name:'@模式',old:'正常',value:'旁路'}]})
    const read=async()=> (await dispatch({structure:'read'})).data
    await p.evaluate(()=>{
      const g=window.app.graph
      g.createReroute([260,125],g.links.get(1))
    })
    const initial=await read()
    assert.equal(initial.extra.reroutes.length,1)
    assert.equal(initial.nodes.find(n=>String(n.id)===a).widgets_values[0],32)
    assert.equal(initial.nodes.find(n=>String(n.id)===b).mode,4)
    for(const cmd of ['断开 #'+b+'.0','连接 #'+a+'.0 → #'+b+'.0','注释 #'+a+' 说明','分组 #'+a+',#'+b+' 采样','删除 #'+b]){
      const before=await read()
      const {data}=editGraph(before,parseOperation(cmd),new Set(snap.nodes.map(n=>n.id)))
      const r=await dispatch({structure:'replace',before,after:data})
      assert.equal(r.data.nodes.length,data.nodes.length)
      assert.equal(r.data.links.length,data.links.length)
      snap=await p.evaluate(canvas)
    }
    await dispatch({structure:'replace',before:await read(),after:initial})
    snap=await p.evaluate(canvas)
    assert.equal(snap.nodes.length,2)
    assert.equal(snap.nodes[1].inputs[0].from,a)
    assert.deepEqual((await read()).extra.reroutes,initial.extra.reroutes)
    console.log('PASS • @comfyorg/litegraph 0.17.2 • real LGraph + LGraphCanvas, select, parameter, bypass, disconnect, connect, note, group, delete and restore')
  }finally{await browser.close()}
}
test().catch(e=>{console.error(e.stack.slice(0,700));process.exitCode=1})
