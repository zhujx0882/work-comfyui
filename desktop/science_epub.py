"""Read EPUB spine in order without extracting its files."""
from html.parser import HTMLParser
import json, posixpath, sys, zipfile
from urllib.parse import unquote
from xml.etree import ElementTree as ET

class Text(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts, self.hidden = [], 0

    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style", "head"):
            self.hidden += 1
        if tag in ("p", "h1", "h2", "br", "li"):
            self.parts.append("\n")

    def handle_data(self, data):
        if not self.hidden:
            self.parts.append(data)

    def handle_endtag(self, tag):
        if tag in ("script", "style", "head"):
            self.hidden = max(0, self.hidden - 1)

def load(path):
    with zipfile.ZipFile(path) as z:
        if len(z.infolist()) > 12000 or sum(i.file_size for i in z.infolist()) > 300000000:
            raise ValueError("oversize")
        def read(name):
            if z.getinfo(name).file_size > 8000000:
                raise ValueError("oversize entry")
            return z.read(name).decode("utf-8-sig")
        def xml(name):
            s = read(name)
            if "<!ENTITY" in s.upper():
                raise ValueError("entity")
            return ET.fromstring(s)
        opf = xml("META-INF/container.xml").find(".//{*}rootfile").get("full-path")
        book = xml(opf)
        entries = {n.get("id"): n.get("href") for n in book.findall(".//{*}manifest/{*}item")}
        rows, count = [], 0
        for n in book.findall(".//{*}spine/{*}itemref"):
            name = unquote(entries[n.get("idref")].split("#")[0])
            p = Text()
            p.feed(read(posixpath.normpath(posixpath.join(posixpath.dirname(opf), name))))
            p.close()
            text = "".join(p.parts).strip()
            count += len(text)
            if count > 2000000 or len(rows) >= 2000:
                raise ValueError("oversize text")
            rows.append(text)
        return rows
if __name__ == "__main__":
    print(json.dumps(load(sys.argv[1]), ensure_ascii=False))
