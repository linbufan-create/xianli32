"""Check the produced site and the Markdown files maintained with it."""
from html.parser import HTMLParser
import re
from urllib.parse import unquote, urlsplit
from xml.etree import ElementTree

from build import BASE, ORIGIN, PATHS, REPO, ROOT

repo = ROOT.parent
out = repo / "build/obj_website/xianli32"
assets = {"assets/chip.svg", "assets/mark.svg", "assets/style.css"}
expected = {path[len(BASE):] + "index.html" for path in PATHS.values()} | assets
actual = {p.relative_to(out).as_posix() for p in out.rglob("*") if p.is_file()}
if actual != expected:
    raise SystemExit(f"Unexpected or missing output: {actual ^ expected}")
for name in assets:
    if name.endswith(".svg"):
        svg = ElementTree.parse(out / name).getroot()
        assert svg.tag == "{http://www.w3.org/2000/svg}svg" and svg.get("viewBox")


def check_file(path, fragment=""):
    path = path.resolve()
    assert path.is_relative_to(repo) and path.exists(), path
    if fragment:
        headings = re.findall(r"^#+ (.+)$", path.read_text(encoding="utf-8"), re.M)
        anchors = {re.sub(r"[^\w\- ]", "", h.lower()).replace(" ", "-") for h in headings}
        assert unquote(fragment) in anchors, (path, fragment)


class Check(HTMLParser):
    def __init__(self, route):
        super().__init__()
        self.route = route
        self.nav = []
        self.in_nav = False
        self.current = []
        self.ids = set()
        self.fragments = []
        self.headings = 0
        self.canonical = None

    def handle_endtag(self, tag):
        if tag == "nav":
            self.in_nav = False

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if "id" in a:
            assert a["id"] not in self.ids
            self.ids.add(a["id"])
        if tag == "nav":
            self.in_nav = True
        if tag == "h1":
            self.headings += 1
        if tag == "img":
            assert "alt" in a and "src" in a
        if a.get("rel") == "canonical":
            self.canonical = a["href"]
            return
        url = a.get("href", a.get("src"))
        if url is None:
            return
        if self.in_nav:
            self.nav.append(url)
        if a.get("aria-current") == "page":
            self.current.append(url)
        if url.startswith("#"):
            self.fragments.append(url[1:])
        elif url.startswith(REPO + "/blob/main/"):
            check_file(repo / url.split("/blob/main/", 1)[1])
        elif url not in (REPO, REPO + "/issues/new", REPO + "/compare"):
            assert url in PATHS.values() or url in {BASE + x for x in assets}, (self.route, url)


for route in PATHS.values():
    page = Check(route)
    page.feed((out / route[len(BASE):] / "index.html").read_text(encoding="utf-8"))
    page.close()
    assert page.headings == 1 and page.canonical == ORIGIN + route, route
    assert page.nav == list(PATHS.values()) and page.current == [route], route
    assert all(f in page.ids for f in page.fragments), route

count = 0
for source in (repo / "README.md", repo / "CONTRIBUTING.md", ROOT / "README.md"):
    for url in re.findall(r"\[[^\]]+\]\(([^)]+)\)", source.read_text(encoding="utf-8")):
        ref = urlsplit(url)
        if not ref.scheme:
            check_file(source.parent / unquote(ref.path) if ref.path else source, ref.fragment)
        elif ref.netloc in ("127.0.0.1:8000", "linbufan-create.github.io"):
            assert ref.path in PATHS.values(), url
        else:
            assert url in (REPO + "/issues", REPO + "/compare"), url
        count += 1
print(f"Checked {len(PATHS)} routes, {len(assets)} assets, {count} Markdown links")
