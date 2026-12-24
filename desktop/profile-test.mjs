import {createServer} from 'node:http'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
const server=createServer((req,res)=>{
  res.writeHead(200,{'Content-Type':'text/html','Cache-Control':'no-store'})
  res.end('<!doctype html><title>Local WebKit fixture</title>')
})
server.listen(0,'127.0.0.1')
await once(server,'listening')
try {
  for(const action of ['write','read']){
    const child=spawn('./dist/tests',['--profile-test',action,String(server.address().port)],{stdio:'inherit',timeout:20000})
    const [code]=await once(child,'exit')
    if(code!==0)throw Error('WebKit profile check failed at '+action)
  }
}finally{server.close()}
