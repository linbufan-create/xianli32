"""Generate only the public project pages and their explicit asset allowlist."""
from html import escape
from pathlib import Path
from string import Template
from shutil import copyfile
from chip import chip

ROOT = Path(__file__).resolve().parent
BASE = "/xianli32/"
ORIGIN = "https://linbufan-create.github.io"
REPO = "https://github.com/linbufan-create/xianli32"
PAGES = {
    "home": ("Home", "A portable 32-bit CPU and SoC platform for the open FPGA ecosystem."),
    "architecture": ("Architecture", "Follow a program through the compact CPU and compare the simulation SoC."),
    "platforms": ("Platforms", "Explore the Tang Nano 20K reference board and proposed FPGA ports."),
    "documentation": ("Documentation", "Find board setup, software examples and RTL design notes."),
    "verification": ("Verification", "Reproduce the tests and understand the limits of the hardware evidence."),
    "roadmap": ("Roadmap", "From one tested FPGA board to a portable hardware platform."),
    "contributing": ("Contributing", "Report a bug, propose a board or send a pull request."),
}
PATHS = {key: BASE + ("" if key == "home" else key + "/") for key in PAGES}


def build(out):
    layout = Template((ROOT / "layout.html").read_text(encoding="utf-8"))
    assets = out / "assets"
    assets.mkdir(parents=True, exist_ok=True)
    for name in ("style.css", "mark.svg"):
        copyfile(ROOT / "assets" / name, assets / name)
    (assets / "chip.svg").write_text(chip(), encoding="utf-8")
    for key, (label, desc) in PAGES.items():
        nav = []
        for dest, (name, _) in PAGES.items():
            active = ' aria-current="page"' if key == dest else ''
            nav.append(f'<a href="{PATHS[dest]}"{active}>{name}</a>')
        params = dict(PATHS, base=BASE, repo=REPO, src=REPO + "/blob/main/",
                      docs=REPO + "/blob/main/docs/")
        fragment = Template((ROOT / "pages" / (key + ".html")).read_text(encoding="utf-8"))
        title = "\u661f\u7483\u6838 Xianli-32 | Open FPGA CPU" if key == "home" else label + " | Xianli-32"
        html = layout.substitute(**params, nav="".join(nav), url=ORIGIN + PATHS[key],
                                 title=title, description=escape(desc), body=fragment.substitute(params))
        target = out / PATHS[key][len(BASE):] / "index.html"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(html, encoding="utf-8")


if __name__ == "__main__":
    destination = ROOT.parent / "build/obj_website/xianli32"
    build(destination)
    print(f"Built {len(PAGES)} pages in {destination}")
