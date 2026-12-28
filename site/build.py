"""Build the static manual from the project guides and runnable examples."""

import re
from html import escape
from pathlib import Path
from shutil import copyfile
from string import Template

from markdown import Markdown

site = Path(__file__).resolve().parent
repo = site.parent
out = repo / "build/site"
out.mkdir(parents=True, exist_ok=True)
base = Template((site / "base.html").read_text())
pages = {
    "guide": "Guide",
    "examples": "Examples",
    "api": "API reference",
    "performance": "Performance",
}

for asset in ("style.css", "lanes.js", "strings.svg"):
    copyfile(site / asset, out / asset)
for asset in ("logo.svg", "lanes.svg"):
    copyfile(repo / "assets" / asset, out / asset)


def write(path, title, body):
    folder = out / path
    folder.mkdir(exist_ok=True)
    root = ".." if path else "."
    links = []
    for key, text in pages.items():
        current = ' aria-current="page"' if key == path else ""
        links.append(f'<a href="{root}/{key}/"{current}>{text}</a>')
    html = base.substitute(
        page=path, title=title, root=root, navigation=" ".join(links), body=body
    )
    (folder / "index.html").write_text(html)


def embed(match):
    title, name = match.groups()
    file = pending.pop(name)
    copyfile(file, out / name)
    return (
        f"### {title} {{: #{file.stem}}}\n\n"
        f'<a class="download" download href="../{name}">↓ {name}</a>\n\n'
        f"```nim\n{file.read_text().rstrip()}\n```"
    )


examples = repo / "examples"
program = (examples / "compress_mask.nim").read_text().split("\n", 1)[1]
assert program.count("S2i02m6d1f2o2n8y") == program.count("0xAAA5") == 1
home = Template((site / "home.html").read_text())
write("", "Simdfony · Portable SIMD for Nimony", home.substitute(program=escape(program)))

files = {p.name: p for p in examples.glob("*.nim")}
pending = files.copy()
index = (examples / "README.md").read_text()
programs = re.sub(r"^- \[([^\]]+)\]\((\w+\.nim)\).*", embed, index, flags=re.MULTILINE)
assert not pending, f"Missing from examples/README.md: {sorted(pending)}"

for key, title in pages.items():
    text = programs if key == "examples" else (repo / f"docs/{key}.md").read_text()
    heading, _, text = text.partition("\n")
    assert heading.startswith("# "), key
    for file in files.values():
        text = text.replace(f"(../examples/{file.name})", f"(../examples/#{file.stem})")
    for page in pages:
        text = text.replace(f"({page}.md)", f"(../{page}/)")
    text = text.replace("(../docs/guide.md)", "(../guide/)")
    text = text.replace("(../nimony.rev)", "(https://github.com/gabbhack/simdfony/blob/main/nimony.rev)")
    md = Markdown(
        tab_length=2,
        extensions=["fenced_code", "codehilite", "tables", "attr_list", "toc", "sane_lists"],
        extension_configs={
            "codehilite": {"guess_lang": False},
            "toc": {"toc_depth": "2-3" if key == "examples" else "2-2", "permalink": "#"},
        },
    )
    article = md.convert(text)
    if "```nim" in text:
        assert 'class="codehilite"' in article and '<span class="k' in article, key
    write(
        key, f"{title} · Simdfony",
        f'<div class="title"><h1>{escape(heading[2:])}</h1>'
        f'<img src="../strings.svg#{key}" alt=""></div>'
        f'<div class="manual"><aside><nav aria-label="On this page">{md.toc}</nav></aside>'
        f'<article>{article}</article></div>',
    )
