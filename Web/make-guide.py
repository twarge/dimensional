#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# The documentation of Cadmium as web pages, each example live, and what the
# live models on the app's own page need. Run after build.sh:
#
#   python3 -I Web/make-guide.py            into Web/dist
#
#   dist/site/     what the web site takes: cadmium/*.liquid, the pages in the
#                  site's own layout, their packs, and live/, the scripts, the
#                  engine, the README's models and the licenses
#   dist/preview/  the same as whole pages, to look at with no site:
#                  python3 -m http.server -d Web/dist/preview
#
# The pages are docs/Cadmium.md and docs/cadmium/*.md, and the examples are
# the ones `make docs-check` reads (Scripts/doc_examples.py), so there is one
# text of each. Every example is built here by the engine the page runs
# (bake.js), and its picture is in the page's pack, to be seen before the
# engine has come. Fails, naming the page and the line, where one does not
# build.
#
# `<!-- github -->` … `<!-- /github -->` in a page is left out of the web's,
# and `<!-- web` … `-->`, which GitHub does not show, is put into it.

import base64
import gzip
import html
import json
import os
import re
import shutil
import struct
import subprocess
import sys

here = os.path.dirname(os.path.abspath(__file__))
repository = os.path.dirname(here)
sys.path.insert(0, os.path.join(repository, "Scripts"))  # -I leaves it out
from doc_examples import FENCE, examples

DOCS = os.path.join(repository, "docs")
DIST = os.path.join(here, "dist")
GITHUB = "https://github.com/twarge/dimensional/blob/main/"
JSC = "/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc"
ENGINE = os.path.join(DIST, "dimensional.wasm")
PAGES = ["Cadmium", "document", "syntax", "bodies", "sketches", "features", "faces", "assemblies", "values", "drawings", "studies", "outputs", "working", "reference"]
MODELS = {"the-widget": "The Widget", "assembly-test": "Assembly Test", "soccer-ball": "Soccer Ball"}
failures = []


# --- Building the examples -------------------------------------------------

def bake(jobs, group):
    """What the engine makes of each job, and the packs and sheets in a folder."""
    folder = os.path.join(DIST, "baked", group)
    shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(folder)
    with open(os.path.join(folder, "in.json"), "w", encoding="utf-8") as out:
        json.dump(jobs, out)
    done = subprocess.run([JSC, "-m", os.path.join(here, "bake.js"), "--", ENGINE, os.path.join(folder, "in.json"), folder], capture_output=True, text=True)
    if not os.path.exists(os.path.join(folder, "said.json")):
        sys.exit(f"the engine did not run: {done.stdout}{done.stderr}")
    with open(os.path.join(folder, "said.json"), encoding="utf-8") as said:
        return folder, json.load(said)


def pack(folder, said, with_files={}):
    """A page's pack, as live.js reads it: how long the head is, the head, and
    the models end to end; all of it gzipped."""
    head, body = {}, b""
    for name, told in said.items():
        entry = {"said": {k: v for k, v in told.items() if k not in ("ms", "volumes") and v}}
        path = os.path.join(folder, name + ".pack")
        if os.path.exists(path):
            with open(path, "rb") as model:
                data = model.read()
            entry.update(at=len(body), length=len(data))
            body += data
        sheets = []
        for i in range(len(told.get("drawings", []))):
            sheet = os.path.join(folder, f"{name}-{i}.svg")
            if os.path.exists(sheet):
                with open(sheet, encoding="utf-8") as text:
                    sheets.append(text.read())
        if sheets:
            entry["sheets"] = sheets
        if with_files.get(name):
            entry["files"] = with_files[name]
        head[name] = entry
    words = json.dumps({"engine": os.path.getsize(ENGINE), "examples": head}, ensure_ascii=False, separators=(",", ":")).encode()
    return gzip.compress(struct.pack("<I", len(words)) + words + body, 9, mtime=0)


# --- Markdown, as much of it as the pages use --------------------------------

def address(url):
    """A link of a page, where the pages are side by side on the web."""
    if re.match(r"[a-z]+:|#", url):
        return url
    path, _, place = url.partition("#")
    name = os.path.basename(path)
    if name.endswith(".md") and name[:-3] in PAGES:
        return ("./" if name == "Cadmium.md" else name[:-3] + ".html") + (f"#{place}" if place else "")
    return None


def inline(text, page):
    kept = []

    def keep(made):
        kept.append(made)
        return f"\0{len(kept) - 1}\0"

    def link(match):
        url = address(match.group(2))
        if url is None:
            whole = os.path.normpath(os.path.join(os.path.dirname(page), match.group(2).replace("%20", " ")))
            url = GITHUB + os.path.relpath(whole, repository).replace(" ", "%20")
        return keep(f'<a href="{html.escape(url)}">') + match.group(1) + keep("</a>")

    text = re.sub(r"(`+)(.+?)\1(?!`)", lambda m: keep(f"<code>{html.escape(m.group(2).strip() if m.group(1) != '`' else m.group(2), quote=False)}</code>"), text, flags=re.S)
    text = re.sub(r"\[([^\[\]]+)\]\(([^()\s]+)\)", link, text)
    text = html.escape(text, quote=False)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])\*([^*\s][^*]*?)\*(?![\w*])", r"<em>\1</em>", text)
    while "\0" in text:
        text = re.sub(r"\0(\d+)\0", lambda m: kept[int(m.group(1))], text)
    return text


def slug(text, used):
    """A heading's address, as GitHub makes it."""
    text = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", text).replace("`", "").strip().lower()
    base = made = re.sub(r"[^\w\- ]", "", text).replace(" ", "-")
    while made in used:
        used[base] += 1
        made = f"{base}-{used[base]}"
    used[made] = 0
    return made


def cells(row):
    """A table's row, its bars apart from those in code."""
    row = re.sub(r"`[^`]*`", lambda m: m.group(0).replace("|", "\1"), row.strip().strip("|").replace("\\|", "\1"))
    return [c.strip().replace("\1", "|") for c in row.split("|")]


def figure(example, name, alt):
    """An example, for live.js to bring to life: text, where there is no script."""
    options, last = example.last.options, example.last
    given = {"name": name}
    if "from" in options:
        given["from"] = options["from"]
    if last.kind in ("body", "sketch"):
        given["inside"] = last.kind
    if any(b.path.startswith("Drawings/") for b in example.blocks):
        given["shows"] = "sheet"
    elif any(b.path == "bom.cadmium" for b in example.blocks):
        given["shows"] = "list"
    elif last.language == "calcium" and "sketch-figure" not in options and len(example.blocks) == 1:
        given["shows"] = "values"
    elif last.kind == "sketch" or ("sketch-figure" in options and "figure" not in options):
        given["shows"] = "sketch"
    if alt:
        given["alt"] = alt
    # What an example is about is what it has beside its model.
    about = [b.path for b in example.blocks if b.path.startswith(("Drawings/", "Materials/", "Studies/", "Renders/")) or b.path in ("bom.cadmium", "exports.cadmium")]
    if about:
        given["open"] = about[0]
    words = "".join(f' data-{k}="{html.escape(v)}"' for k, v in given.items())
    text = "".join(f'<pre data-file="{html.escape(b.path)}"><code>{html.escape(b.text, quote=False)}</code></pre>\n' for b in example.blocks)
    return f'<figure class="live"{words}>\n{text}</figure>'


def still(example):
    """One the engine cannot draw, with the picture the app made of it."""
    pictures = ""
    if "figure" in example.last.options:
        name = example.last.options["figure"]
        with open(os.path.join(DOCS, "cadmium", "figures", name + ".avif"), "rb") as data:
            pictures = f'<img alt="{html.escape(name)}" src="data:image/avif;base64,{base64.b64encode(data.read()).decode()}">\n'
    return "".join(f"<pre><code>{html.escape(b.text, quote=False)}</code></pre>\n" for b in example.blocks) + pictures


def convert(page, found):
    """A page's HTML. `found` is its examples, by the line of their last fence."""
    with open(page, encoding="utf-8") as text:
        text = text.read()
    # The page's own pictures are what its examples show; their words are kept, by the figure's name.
    alts = dict(re.findall(r"<!-- figure (\S+) ([^>]*?) -->", text))
    blank = lambda m: "\n" * m.group(0).count("\n")
    text = re.sub(r"<!-- github -->.*?<!-- /github -->", blank, text, flags=re.S)
    text = re.sub(r"<!-- web\n(.*?)-->", r"\n\1", text, flags=re.S)
    text = re.sub(r"<!-- figure .*?<!-- /figure -->|<!--.*?-->", blank, text, flags=re.S)
    lines, out, used, heads, at = text.split("\n"), [], {}, [], 0
    part_of = {b.line: e for e in found.values() for b in e.blocks}

    def items(at, margin):
        """A list from `at`, each of its items with what is indented under it."""
        ordered = bool(re.match(r"\s*\d+\.", lines[at]))
        made = []
        while at < len(lines) and re.match(rf"\s{{{margin}}}(-|\d+\.) ", lines[at]):
            said = re.sub(r"^\s*(-|\d+\.) ", "", lines[at])
            at += 1
            while at < len(lines) and lines[at].strip() and not re.match(rf"\s{{{margin}}}(-|\d+\.) ", lines[at]):
                said += "\n" + lines[at].strip()
                at += 1
            made.append(f"<li>{inline(said, page)}</li>")
            if at + 1 < len(lines) and not lines[at].strip() and re.match(rf"\s{{{margin}}}(-|\d+\.) ", lines[at + 1]):
                at += 1
        tag = "ol" if ordered else "ul"
        return f"<{tag}>\n" + "\n".join(made) + f"\n</{tag}>", at

    while at < len(lines):
        line = lines[at]
        fence, head = FENCE.match(line), re.match(r"(#{1,6}) (.+)", line)
        if not line.strip():
            at += 1
        elif fence:
            start, body = at + 1, []
            at += 1
            while at < len(lines) and lines[at].strip() != fence.group(2):
                body.append(lines[at])
                at += 1
            at += 1
            if start in found:
                example = found[start]
                name = example.last.options.get("figure") or example.last.options.get("sketch-figure")
                out.append(still(example) if example.pictures else figure(example, example.name, alts.get(name)))
            elif start not in part_of:
                out.append(f"<pre><code>{html.escape(chr(10).join(body), quote=False)}</code></pre>")
        elif head:
            level, words = len(head.group(1)), head.group(2)
            place = slug(words, used)
            heads.append((level, words, place))
            out.append(f'<h{level} id="{place}">{inline(words, page)}</h{level}>')
            at += 1
        elif line.lstrip().startswith("|"):
            rows = []
            while at < len(lines) and lines[at].lstrip().startswith("|"):
                rows.append(cells(lines[at]))
                at += 1
            body = [r for i, r in enumerate(rows) if i != 1]
            made = "\n".join("<tr>" + "".join(f"<{t}>{inline(c, page)}</{t}>" for c in row) + "</tr>" for row, t in zip(body, ["th"] + ["td"] * len(body)))
            out.append(f'<div class="guide-table"><table>\n{made}\n</table></div>')
        elif line.startswith(">"):
            said = []
            while at < len(lines) and lines[at].startswith(">"):
                said.append(lines[at][1:].strip())
                at += 1
            out.append(f"<blockquote>{inline(chr(10).join(said), page)}</blockquote>")
        elif re.match(r"\s*(-|\d+\.) ", line):
            made, at = items(at, len(line) - len(line.lstrip()))
            out.append(made)
        else:
            said = []
            while at < len(lines) and lines[at].strip() and not FENCE.match(lines[at]) and not re.match(r"#{1,6} |>|\s*\||\s*(-|\d+\.) ", lines[at]):
                said.append(lines[at])
                at += 1
            out.append(f"<p>{inline(chr(10).join(said), page)}</p>")
    return out, heads


# --- The site ------------------------------------------------------------------

NOTE = ('<p class="guide-note">The examples here are live. Change the text and the model beside it is built again, by the app’s own '
        "engine, in your browser: nothing is sent anywhere. Drag the model to turn it, or click it and use two fingers, as in the app; "
        "in an example that is a whole document, drag a part to move it. The engine, {size} MB, is fetched the first time you reach for one.</p>")


# At the foot of a page with a live example: a link where there is no script, and with one (live.js) what it
# leads to, in its place. docs/site/models.html has the same.
LICENSES = ('<details class="live-licenses"><summary>Licenses</summary>'
            '<p><a href="/dimensional/live/licenses.html">The software in the engine, and its licenses</a></p></details>')


def entries(text):
    """What a list of notices holds: (kind, name, fields, text) of each `=== kind name`."""
    for part in re.split(r"(?m)^=== ", text)[1:]:
        head, _, text = part.partition("\n\n")
        first, *rows = head.split("\n")
        fields = {}
        for row in rows:
            key, _, value = row.partition(": ")
            fields.setdefault(key, []).append(value)
        yield (*first.split(" ", 1), fields, text.strip("\n"))


def licenses():
    """The page of everything in the engine that is somebody's: what the app acknowledges, which has the same kernel in
    it, and the libraries of the languages, which are in the module and not in the app (notices/)."""
    with open(os.path.join(repository, "Resources", "Acknowledgments.txt"), encoding="utf-8") as text:
        app = list(entries(text.read()))
    tree = subprocess.run(["cargo", "tree", "--locked", "--manifest-path", os.path.join(here, "kernel", "Cargo.toml"), "--edges", "normal,no-proc-macro",
                           "--target", "wasm32-unknown-unknown", "--prefix", "none", "--format", "{p}"], capture_output=True, text=True, check=True).stdout
    linked = {f"{n} {v}" for n, v in re.findall(r"(?m)^(\S+) v(\S+)", tree) if not n.startswith("dimensional-kernel")}
    if linked != (told := {name for kind, name, _, _ in app if kind == "crate"}):
        failures.append(f"Resources/Acknowledgments.txt: not the crates in the web's kernel: {', '.join(sorted(linked ^ told))}")
    own = []
    for file in sorted(os.listdir(os.path.join(here, "notices"))):
        if file.endswith(".txt"):
            with open(os.path.join(here, "notices", file), encoding="utf-8") as text:
                own += entries(text.read())
    said = lambda text: html.escape(text, quote=False)
    rows = "".join(f'<tr><td><a href="{html.escape(f["source"][0].split(" at ")[0])}">{said(name)}</a></td><td>{said(f["license"][0])}</td>'
                   f'<td>{"<br>".join(map(said, f.get("copyright", []) + f.get("note", [])))}</td></tr>\n' for kind, name, f, _ in app + own if kind != "text")
    texts = [(name.split(" ", 1)[1], ", ".join(f["used by"]), text) for kind, name, f, text in app if kind == "text"]
    texts += [(f["license"][0], name, text) for _, name, f, text in own]
    full = "".join(f"<details><summary>{said(title)}: {said(users)}</summary><pre>{said(text)}</pre></details>\n" for title, users, text in texts)
    return whole("Licenses", "<main>\n<p>The engine in these pages is Dimensional’s own, compiled to WebAssembly, and has this software in it.</p>\n"
                 f"<table>\n<tr><th>Software</th><th>License</th><th>Copyright</th></tr>\n{rows}</table>\n<p>The licenses in full:</p>\n{full}</main>")


def whole(title, body):
    """A page with no site round it, for looking at."""
    return ("<!doctype html>\n<html lang=\"en\"><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\">"
            f"<title>{title}</title>\n<style>:root {{ color-scheme: light dark }} body {{ max-width: 60em; margin: 2em auto; padding: 0 1em; font: 16px/1.5 system-ui; "
            "background: light-dark(#fff, #1b2230); color: light-dark(#000, #e9ecf1) } a { color: light-dark(#318c18, #9aef3f) }</style>\n"
            f"{body}\n</html>\n")


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as out:
        out.write(data if isinstance(data, bytes) else data.encode())


def main():
    if not os.path.exists(ENGINE):
        sys.exit("There is no engine yet: run Web/build.sh first.")
    site, preview = os.path.join(DIST, "site"), os.path.join(DIST, "preview", "dimensional")
    for folder in (site, os.path.dirname(preview)):
        shutil.rmtree(folder, ignore_errors=True)
    size = f"{len(gzip.compress(open(ENGINE, 'rb').read(), 6)) / 1e6:.0f}"
    titles, made, count = {}, {}, 0
    for name in PAGES:
        page = os.path.join(DOCS, "Cadmium.md" if name == "Cadmium" else f"cadmium/{name}.md")
        found = {}
        for n, example in enumerate(examples(page), 1):
            example.name = f"{name.lower()}-{n}"
            found[example.line] = example
        jobs = [{"name": e.name, "files": e.files, "sheets": any(f.startswith("Drawings/") for f in e.files)} for e in found.values() if not e.pictures]
        folder, said = bake(jobs, name) if jobs else (None, {})
        for e in found.values():
            told = said.get(e.name)
            if e.pictures:
                continue
            wrong = "the engine stopped before it" if told is None else told.get("error") or "; ".join(told.get("errors", []))
            if bool(wrong) != (e.kind == "refused"):
                failures.append(f"{os.path.relpath(page, repository)}:{e.line}: {wrong or 'it is shown being refused, and it builds'}")
        count += len(jobs)
        # What a document has that the page does not show, the page's script still has to build with.
        hidden = {e.name: {p: t for p, t in e.files.items() if p not in {b.path for b in e.blocks}} for e in found.values()}
        body, heads = convert(page, found)
        titles[name] = heads[0][1]
        made[name] = (body, heads, pack(folder, said, hidden) if jobs else None)

    for at, name in enumerate(PAGES):
        body, heads, models = made[name]
        file = "index" if name == "Cadmium" else name
        crumb = 2 if name != "Cadmium" and "›" in body[1] else 1
        top = body[:crumb]
        if models:
            top.append(NOTE.format(size=size))
        if name == "reference":
            top.append('<p class="guide-jump">' + "".join(f'<a href="#{place}">{html.escape(words.replace("`", ""))}</a>' for level, words, place in heads if level == 3) + "</p>")
        link = lambda i, words: f'<a href="{"./" if PAGES[i] == "Cadmium" else PAGES[i] + ".html"}">{words.format(html.escape(titles[PAGES[i]]))}</a>' if 0 <= i < len(PAGES) else "<span></span>"
        foot = [f'<p class="guide-next">{link(at - 1, "← {}")}{link(at + 1, "{} →")}</p>']
        ahead = '<link rel="stylesheet" href="/dimensional/live/live.css">'
        if models:
            foot.append(LICENSES)
            foot.append(f'<script type="module" src="/dimensional/live/live.js"></script>\n<script type="application/json" data-pack="{file}.pack"></script>')
            write(os.path.join(site, "cadmium", file + ".pack"), models)
        text = "\n".join([ahead] + top + body[crumb:] + foot)
        title = "Cadmium" if name == "Cadmium" else f"Cadmium: {titles[name]}"
        write(os.path.join(site, "cadmium", file + ".liquid"), f'---\nlayout: default.liquid\ntitle: "{title}"\n---\n{{% raw %}}\n{text}\n{{% endraw %}}\n')
        write(os.path.join(preview, "cadmium", file + ".html"), whole(title, text))

    # The models on the app's own page (docs/site/models.html).
    files = {}
    for name, title in MODELS.items():
        root, files[name] = os.path.join(repository, "Examples", title + ".dimensional"), {}
        for folder, _, names in os.walk(root):
            for file in sorted(names):
                if file.endswith((".cadmium", ".calcium")):
                    with open(os.path.join(folder, file), encoding="utf-8") as text:
                        files[name][os.path.relpath(os.path.join(folder, file), root)] = text.read()
    folder, said = bake([{"name": n, "files": f} for n, f in files.items()], "models")
    for name in files:
        if wrong := said.get(name, {"error": "the engine stopped before it"}).get("error") or "; ".join(said[name].get("errors", [])):
            failures.append(f"Examples/{MODELS[name]}.dimensional: {wrong}")
    write(os.path.join(site, "live", "models.pack"), pack(folder, said, files))
    for file in ("live.js", "live.css", "viewer.js", "pack.js", "worker.js", "engine.js"):
        shutil.copyfile(os.path.join(here, "page", file), os.path.join(site, "live", file))
    shutil.copyfile(ENGINE, os.path.join(site, "live", "dimensional.wasm"))
    write(os.path.join(site, "live", "licenses.html"), licenses())
    shutil.copytree(os.path.join(site, "live"), os.path.join(preview, "live"))
    for file in os.listdir(os.path.join(site, "cadmium")):
        if file.endswith(".pack"):
            shutil.copyfile(os.path.join(site, "cadmium", file), os.path.join(preview, "cadmium", file))
    with open(os.path.join(DOCS, "site", "models.html"), encoding="utf-8") as text:
        write(os.path.join(preview, "index.html"), whole("Dimensional", "<h1>Dimensional</h1>\n" + text.read()))

    for failure in failures:
        print(failure, file=sys.stderr)
    print(f"web guide: {len(PAGES)} pages, {count} live examples, {len(failures)} wrong", file=sys.stderr)
    return 1 if failures else 0


sys.exit(main())
