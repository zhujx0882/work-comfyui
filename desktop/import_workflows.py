"""Convert the user's five existing migration canvases into local API templates, offline."""
from pathlib import Path
import json, re, sys

def convert(d):
    nodes={n["id"]:n for n in d["nodes"]}
    links={edge[0]:edge[1:3] for edge in d["links"]}
    def resolve(edge):
        seen=set()
        while True:
            assert edge not in seen
            seen.add(edge)
            source,slot=links[edge]
            upstream=nodes[source]
            if upstream.get("mode",0)!=4:
                return [str(source),slot]
            [edge]=[i["link"] for i in upstream["inputs"] if i.get("link") is not None]
    graph={}
    for key,n in nodes.items():
        if n.get("mode",0)!=0 or n["type"]=="Note":continue
        values=list(n.get("widgets_values",[]))
        inputs={}
        for i in n.get("inputs",[]):
            name=i["name"]
            if i.get("widget"):
                val=values.pop(0)
                if name in ("seed","noise_seed") and values and values[0] in ("randomize","fixed","increment","decrement"):
                    values.pop(0)
                if name!="upload" and not re.search('api_key|password|token|secret|api_url',name,re.I):
                    inputs[name]=val
            if i.get("link") is not None:
                inputs[name]=resolve(i["link"])
        graph[str(key)]={"class_type":n["type"],"inputs":inputs}
    for n in graph.values():
        for v in n["inputs"].values():
            if isinstance(v,list):assert v[0] in graph
    return graph

if __name__=="__main__":
    src=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[2]/"RunComfy迁移"/"工作流"
    out=Path.home()/"Movies"/"智驾工作流"
    out.mkdir(exist_ok=True)
    for path in sorted(src.glob("*.json")):
        graph=convert(json.loads(path.read_text()))
        raw=json.dumps(graph,ensure_ascii=False,indent=2)
        if re.search(r"sk-|api_key|password|auth_token|access_token|bearer ",raw,re.I):
            raise ValueError("工作流含潜在凭据，停止导出")
        dest=out/(path.stem.removesuffix("-智驾参考版")+".api.json")
        if not dest.exists():dest.write_text(raw)
        print(dest.name,len(graph),"节点", "已核对" if dest.read_text()==raw else "保留已有版本")
