"""Build the static manual from the project guides and runnable examples."""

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
pages = {"guide": "Guide", "examples": "Examples", "api": "API reference"}

for asset in ["style.css", "lanes.js"]:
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
    html = base.substitute(title=title, root=root, navigation=" ".join(links), body=body)
    (folder / "index.html").write_text(html)


examples = repo / "examples"
files = sorted(examples.glob("*.nim"))
program = (examples / "compress_mask.nim").read_text().split("\n", 1)[1]
assert program.count("S2i02m6d1f2o2n8y") == program.count("0xAAA5") == 1
home = Template((site / "home.html").read_text())
write("", "Simdfony · Portable SIMD for Nimony", home.substitute(program=escape(program)))

programs = [
    "# Examples",
    "Download a program and run it in a [project with Simdfony](../guide/). "
    "For example, run `nimony c -r compact_name.nim` to print `Simdfony`.",
]
for file in files:
    source = file.read_text()
    copyfile(file, out / file.name)
    programs.extend([
        f"## {file.name} {{: #{file.stem}}}",
        f'<a download href="../{file.name}">Download {file.name} ↓</a>',
        f"```nim\n{source.rstrip()}\n```",
    ])

for key, title in pages.items():
    text = "\n\n".join(programs) if key == "examples" else (repo / f"docs/{key}.md").read_text()
    for file in files:
        text = text.replace(f"(../examples/{file.name})", f"(../examples/#{file.stem})")
    text = text.replace("(api.md)", "(../api/)")
    md = Markdown(
        tab_length=2,
        extensions=["fenced_code", "tables", "attr_list", "toc", "sane_lists"],
        extension_configs={"toc": {"toc_depth": "2-2", "permalink": "#"}},
    )
    article = md.convert(text)
    write(
        key, f"{title} · Simdfony",
        f'<div class="manual"><aside><nav aria-label="On this page"><b>{title}</b>{md.toc}</nav></aside>'
        f'<article>{article}</article></div>',
    )
