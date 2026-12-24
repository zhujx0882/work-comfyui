"""Publish a local, credential-free FilmRunner snapshot. No task or power controls."""
import hashlib
import argparse, datetime, json, os, re, time, subprocess, tempfile
from pathlib import Path

def events(log):
    rows=[]
    for line in log.splitlines():
        try:
            stamp, text=line.split(' +0000 ',1)
            at=datetime.datetime.strptime(stamp,'%Y-%m-%d %H:%M:%S').replace(tzinfo=datetime.timezone.utc).timestamp()
        except ValueError:
            continue
        if text=='核对优云绑定':rows=[]
        rows.append((at,text))
    return rows

def describe(text):
    match=re.fullmatch('(已提交|已下载) (board|video|cast)([0-9]+)',text)
    if match:
        op,kind,num=match.groups()
        return {'board':'分镜','video':'视频','cast':'定妆'}[kind]+' '+num+' · '+op
    for token in ('已请求开机','开机批次已核对','烟火AI已连接','等待恢复','正在恢复隧道','隧道已恢复','已关机','关机待核对','任务中止'):
        if text.startswith(token):return token
    return '正在核对状态'

def snapshot(folder,work,alive,power,now):
    manifest=json.loads((folder/'镜头清单.json').read_text())
    rows=events((work/'recovery.log').read_text(errors='replace'))
    total=len(manifest['shots'])
    roles=len(manifest['characters'])
    if not 0<total<=600 or not 0<roles<=100:raise ValueError('Invalid shot list')
    def files(d,n,ext):
        result=[]
        for i in range(1,n+1):
            p=folder/d/('%02d.'%i+ext)
            if p.is_file() and not p.is_symlink() and p.stat().st_size>12:result.append(i)
        return result
    actors=files('标准图',roles,'png')
    boards=files('分镜图',total,'png')
    videos=files('片段',total,'mp4')
    final=folder/(folder.name+'-720p.mp4')
    done=final.is_file() and final.stat().st_size>12 and len(videos)==total and (work/'complete').exists()
    at,text=rows[-1] if rows else (now,'')
    state=describe(text)
    pending=re.fullmatch(r'已提交 ((?:video|cast|board)[0-9]+)',text)
    if pending and (work/(pending[1]+'.output')).is_file():
        state=state.replace('已提交','云端已完成，正在下载')
    if alive and len(videos)==total and not done and text.startswith('已下载'):
        state='视频已下载 · 等待本机合成'
    warn=False
    if done:state='已合成 · 等待空闲关机核对' if alive else '已合成'
    if not alive and not done:state='批处理已退出 · 请检查日志';warn=True
    if text.startswith(('任务中止','关机待核对','等待恢复','正在恢复隧道')):state=describe(text);warn=True
    elif alive and not done and now-at>900:state+=' · 超过 15 分钟无新回执';warn=True
    if text.startswith('已关机') and not alive:power=('已关机',at)
    elif not alive:power=('待查询',0)
    if alive and not done and power[0]=='已关机' and power[1]>=at:
        state='实例已关机 · 请核对未完成任务'
        warn=True
    started=next((t for t,s in rows if s=='已请求开机'),0)
    recent=[datetime.datetime.fromtimestamp(t).strftime('%H:%M:%S')+'   '+describe(s) for t,s in rows[-12:]][::-1]
    return dict(title=folder.name,seconds=manifest['seconds'],height=manifest['height'],roles=roles,total=total,
                actors=len(actors),boards=len(boards),videos=len(videos),preview=max(boards or [0]),
                done=done,alive=alive,warn=warn,phase=state,events=recent,stamp=now,started=started,
                power=power[0],checked=power[1],last=at)

def pinned_runner():
    # Only reuse the locally enrolled binary. Never auto-enroll a fresh build.
    base=Path(__file__).resolve().parent
    pin=base/'dist/rainrun/authorized-runner.sha256'
    binary=base/'dist/resume/FilmRunner'
    try:
        if binary.is_symlink() or not binary.is_file():return None
        if hashlib.sha256(binary.read_bytes()).hexdigest()!=pin.read_text().strip():return None
        return binary
    except OSError:
        return None

def query(runner):
    if runner!=pinned_runner() or runner is None:return None
    # Isolated empty directory. The existing runner requires a separate go file to start.
    with tempfile.TemporaryDirectory() as tmp:
        (Path(tmp)/'dist/rainrun').mkdir(parents=True)
        with subprocess.Popen([str(runner)],cwd=tmp,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True) as p:
            try:
                import select
                until=time.monotonic()+18
                while time.monotonic()<until:
                    if not select.select([p.stdout],[],[],max(0,until-time.monotonic()))[0]:break
                    line=p.stdout.readline()
                    if not line:break
                    m=re.search(r'\+0000 (运行中|已关机|启动中|关机中) · .*?( · 约 ¥[0-9.]+/小时)?$',line.strip())
                    if m:return (m[1]+(m[2] or ''),time.time())
            finally:
                if p.poll() is None:p.kill()
    return None

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument('film',type=Path)
    ap.add_argument('work',type=Path)
    ap.add_argument('pid',type=int)
    ap.add_argument('--probe',type=Path)
    args=ap.parse_args()
    if args.pid<=0:ap.error('PID must be positive')
    root=Path.home()/'Library/Application Support/studio.zhijia.yun'
    root.mkdir(mode=0o700,parents=True,exist_ok=True)
    power=('待查询',0)
    probe=pinned_runner() if args.probe else None
    if probe and args.probe.resolve()!=probe:probe=None
    last=-90
    probeID=probe.stat() if probe else None
    while True:
        try:os.kill(args.pid,0);alive=True
        except ProcessLookupError:alive=False
        if probe and alive and time.monotonic()-last>=90:
            try:
                signature=probe.stat()
                measured=query(probe) if signature.st_ino==probeID.st_ino and signature.st_mtime_ns==probeID.st_mtime_ns else None
            except OSError:
                measured=None
            if measured:power=measured
            else:probe=None
            last=time.monotonic()
        data=snapshot(args.film,args.work,alive,power,time.time())
        with tempfile.NamedTemporaryFile(mode='w',dir=root,delete=False) as f:
            json.dump(data,f,ensure_ascii=False)
        os.replace(f.name,root/'film.json')
        if not alive:return
        time.sleep(5)

if __name__=='__main__':main()
