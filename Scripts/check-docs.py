#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# The documentation, held to what the app does: the examples of Cadmium
# (docs/Cadmium.md and the pages in docs/cadmium/), each read and built by the
# app with no window; the figures beside them, made again from the same text;
# the figures of the other pages, made from the documents in Examples/; and
# every link from one page to another.
#
#   python3 -I Scripts/check-docs.py path/to/Dimensional [--no-figures] [--saved] [--pngs=DIR] [PAGE…]
#
# --pngs=DIR also leaves each figure in DIR as the app drew it, a PNG, for
# looking at before it is made an AVIF.
#
# --saved also saves each example and shows how the text the app writes back
# differs from it, which is where an example says something in a way the
# app does not write: it is shown, not failed, since an example may leave
# out what the app works out.
#
# An example is a fenced block whose info string begins `cadmium`,
# `calcium` or `obj` (a mesh for one to import); any other block is prose
# and is not read. Scripts/doc_examples.py reads them, here and for the web
# guide (Web/README.md), where each is live. After the language
# come words that say what the block is and what to do with it:
#
#   ```cadmium                  a whole document, as it is written
#   ```cadmium body             what is in a body's braces: it is put in
#                               `Example = body() { … }`
#   ```cadmium sketch           what is in a sketch's braces: it is put in
#                               `Example = body() { Sketch = sketch(on = XY) { … } }`
#   ```cadmium refused          a whole document the app is to refuse
#   ```calcium                  named values: values.calcium beside a
#                               document with nothing else in it
#   … picture=PATH              a picture made for it at PATH in the package,
#                               for a decal to show
#   … package=NAME file=PATH    one file of a package: the blocks of a page
#                               with the same NAME are put together, each at
#                               its PATH (model.cadmium where none is said),
#                               and the package is checked at its last block
#
# and, on any of them, a figure:
#
#   figure=NAME [view=front] [from=1,-1,0.6] [at=X,Y,Z] [zoom=N] [parallel]
#               [section=x] [section-at=N] [section-flipped] [body=NAME]
#               [style=visualized] [size=WxH]
#       a picture of the model with nothing behind it, for a light page and
#       a dark one alike, made by `Dimensional render` into
#       docs/cadmium/figures/NAME.avif (see `cut_out`)
#   figure=NAME drawing=TITLE
#       the drawing's sheet, from `Dimensional export-pdf`, as NAME.avif
#   sketch-figure=NAME [sketch=Example.Sketch] [sketch-size=WxH] [sketch-zoom=N] [sketch-model]
#       the sketch as its editor shows it, with its dimensions and
#       constraints, light and dark, made by `Dimensional render --sketch`
#       into NAME.avif and NAME-dark.avif, since its lines and names are in
#       other colors on each; sketch-model draws the model
#       behind it. A block may have one of these and a figure of the model
#       too.
#
# Each figure is shown by the page in the lines after its block, between
# `<!-- figure NAME -->` and `<!-- /figure -->`, which this script writes:
# put the two markers there (empty), and the picture appears between them
# once it exists. A figure made again is written only where it looks
# different from the one there, since AVIF is never the same bytes twice.
#
# A page of docs/design/ says its figures by themselves, since it has no
# examples: `<!-- figure NAME | DOCUMENT | OPTIONS | alt -->` is a picture of
# Examples/DOCUMENT.dimensional, with the options of `Dimensional render`, or
# `--drawing TITLE` for a sheet, made into docs/design/figures.
#
# Fails, naming the page and the line, where an example does not read, a
# feature in it does not build, or a refused one reads; where a statement in
# the reference has no example and does not say why; and where a link goes to
# a file or a heading that is not there.

import difflib
import math
import os
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.parse
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # -I leaves it out
from doc_examples import examples

arguments = [a for a in sys.argv[1:] if not a.startswith("--")]
flags = {a for a in sys.argv[1:] if a.startswith("--")}
if not arguments:
    sys.exit("usage: check-docs.py path/to/Dimensional [--no-figures] [--saved] [--pngs=DIR] [PAGE…]")
tool = os.path.abspath(arguments[0]) if os.sep in arguments[0] else shutil.which(arguments[0]) or arguments[0]
repository = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
docs = os.path.join(repository, "docs")
cadmium = os.path.join(docs, "cadmium")
makes_figures = "--no-figures" not in flags
shows_saved = "--saved" in flags
pngs = next((os.path.abspath(f.split("=", 1)[1]) for f in flags if f.startswith("--pngs=")), None)
pages = [os.path.abspath(p) for p in arguments[1:]] or sorted(
    os.path.join(folder, name) for folder in (docs, cadmium, os.path.join(docs, "design")) for name in os.listdir(folder) if name.endswith(".md")
)
work = tempfile.mkdtemp()
failures = 0
checked = 0
drawn = []


def fail(page, line, message):
    global failures
    failures += 1
    print(f"{os.path.relpath(page, repository)}:{line}: {message}", file=sys.stderr)


def run(*words, timeout=600):
    """The app's command line, and what it said."""
    done = subprocess.run([tool, *words], capture_output=True, text=True, timeout=timeout)
    return done.returncode, (done.stdout + done.stderr).strip()



def draw_ring(path):
    """A picture made for an example, not taken from anywhere: a white ring
    on a blue square with round corners, clear round it, as a PNG. Written
    here so that reading and building the examples needs nothing installed:
    only the figures need ImageMagick."""
    covered = lambda inside: min(max(inside + 1, 0), 1)  # of a pixel, by how far inside the edge it is; one on the edge is whole
    rows = bytearray()
    for y in range(200):
        rows.append(0)  # the row is as it is, not filtered
        for x in range(200):
            out = math.hypot(x - 100, y - 100)
            white = covered(60 - out) * (1 - covered(30 - out))
            corner = math.hypot(max(abs(x - 100) - 60, 0), max(abs(y - 100) - 60, 0))
            rows += bytes(round(c + (255 - c) * white) for c in (0x2F, 0x6F, 0xDF))
            rows.append(round(255 * covered(30 - corner)))
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    with open(path, "wb") as png:
        png.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 200, 200, 8, 6, 0, 0, 0))
                  + chunk(b"IDAT", zlib.compress(bytes(rows))) + chunk(b"IEND", b""))


def package(files, name, pictures=()):
    """A package of `files` in the work folder, ready to read, with a
    picture made at each of `pictures`."""
    folder = os.path.join(work, name + ".dimensional")
    shutil.rmtree(folder, ignore_errors=True)
    for path, text in files.items():
        whole = os.path.join(folder, path)
        os.makedirs(os.path.dirname(whole), exist_ok=True)
        with open(whole, "w", encoding="utf-8") as out:
            out.write(text)
    for path in pictures:
        whole = os.path.join(folder, path)
        os.makedirs(os.path.dirname(whole), exist_ok=True)
        draw_ring(whole)
    if "model.cadmium" not in files:
        with open(os.path.join(folder, "model.cadmium"), "w", encoding="utf-8") as out:
            out.write("@cadmium(version = 1)\n")
    return folder


def same_picture(a, b):
    """Whether two pictures look the same, as kit.sh's `kit_same_picture`
    tells, but closer: a change to an example can move only a few hundred
    of a figure's pixels, a sheet's thin lines fewer, where AVIF's own loss
    moves tens at most."""
    size = lambda p: subprocess.run(["magick", p, "-format", "%[fx:w]x%[fx:h]", "info:"], capture_output=True, text=True).stdout
    if size(a) != size(b) or not size(a):
        return False
    compared = subprocess.run(["magick", "compare", "-metric", "AE", "-fuzz", "6%", a, b, "null:"], capture_output=True, text=True)
    differing = re.match(r"[0-9.e+]+", compared.stderr.strip() or compared.stdout.strip())
    return differing is not None and float(differing.group(0)) < 100


def cut_out(light, dark, out):
    """The picture that is `light` over a light page and `dark` over a dark
    one: the same model drawn on each, so what shows of the ground tells how
    much is let through, and the rest is the model's own color. What the app
    draws in another color on each (a datum's plane) comes out between them."""
    size = subprocess.run(["magick", light, "-format", "%wx%h", "info:"], capture_output=True, text=True, check=True).stdout
    raw = lambda png: subprocess.run(["magick", png, "-alpha", "off", "-depth", "8", "rgb:-"], capture_output=True, check=True).stdout
    over_light, over_dark = raw(light), raw(dark)
    # The corner is the ground, a gray on each.
    low, high = over_dark[0], over_light[0]
    cut = bytearray(len(over_light) // 3 * 4)
    for at in range(len(over_light) // 3):
        l, d = over_light[at * 3:at * 3 + 3], over_dark[at * 3:at * 3 + 3]
        solid = 1 - (sum(l) - sum(d)) / (3 * (high - low))
        if solid < 0.02:
            continue
        solid = min(solid, 1)
        cut[at * 4:at * 4 + 4] = bytes(min(max(round((c - (1 - solid) * low) / solid), 0), 255) for c in d) + bytes([round(solid * 255)])
    subprocess.run(["magick", "-size", size, "-depth", "8", "rgba:-", out], input=bytes(cut), check=True)


def keep(png, name, figures):
    """`png` as NAME.avif in the folder `figures`, where it looks different."""
    os.makedirs(figures, exist_ok=True)
    if pngs:
        os.makedirs(pngs, exist_ok=True)
        shutil.copyfile(png, os.path.join(pngs, name + ".png"))
    out = os.path.join(figures, name + ".avif")
    if os.path.exists(out) and same_picture(png, out):
        return
    made = subprocess.run(["magick", png, "-quality", "70", out + ".tmp.avif"], capture_output=True, text=True)
    if made.returncode != 0:
        raise RuntimeError(made.stderr.strip())
    os.replace(out + ".tmp.avif", out)


def draw(page, line, name, document, words, sketch=False):
    """A picture of the document into the figures beside `page`: a sketch
    light and dark, the model once with nothing behind it."""
    into = beside(page)
    made = []
    for dark in (False, True):
        png = os.path.join(work, name + ("-dark" if dark else "") + ".png")
        status, said = run("render", document, "-o", png, *words, *(["--dark"] if dark else []))
        if status != 0:
            fail(page, line, f"the figure {name} was not made: {said}")
            return
        made.append(png)
    if sketch:
        keep(made[0], name, into)
        keep(made[1], name + "-dark", into)
    else:
        cut = os.path.join(work, name + "-cut.png")
        cut_out(*made, cut)
        keep(cut, name, into)
    drawn.append(name)


def draw_sheet(page, line, name, document, title, width="1600"):
    """A drawing's sheet into the figures beside `page`."""
    pdf = os.path.join(work, name + ".pdf")
    status, said = run("export-pdf", document, "-o", pdf, "--drawing", title)
    if status != 0:
        fail(page, line, f"the drawing for {name} was not made: {said}")
        return
    png = os.path.join(work, name + ".png")
    # The sheet at twice the size Quick Look would show it.
    subprocess.run(["sips", "-s", "format", "png", "-Z", width, pdf, "--out", png], capture_output=True)
    if not os.path.exists(png):
        fail(page, line, f"the drawing for {name} could not be made a picture")
        return
    keep(png, name, beside(page))
    drawn.append(name)


def figure(block, document):
    """The block's figure, made from the document it was checked as."""
    options, flags = block.options, block.flags
    if "sketch-figure" in options:
        words = ["--sketch", options.get("sketch", "Example.Sketch"), "--size", options.get("sketch-size", "800x500")]
        if "sketch-zoom" in options:
            words += ["--zoom", options["sketch-zoom"]]
        if "sketch-model" in flags:
            words.append("--model")
        draw(block.page, block.line, options["sketch-figure"], document, words, sketch=True)
    if "figure" not in options:
        return
    if "drawing" in options:
        draw_sheet(block.page, block.line, options["figure"], document, options["drawing"], options.get("width", "1600"))
        return
    words = ["--size", options.get("size", "800x500")]
    for option in ("view", "from", "at", "zoom", "section", "section-at", "body", "style"):
        if option in options:
            words += ["--" + option, options[option]]
    for flag in ("parallel", "section-flipped"):
        if flag in flags:
            words.append("--" + flag)
    draw(block.page, block.line, options["figure"], document, words)


def beside(page):
    """The folder of a page's figures."""
    folder = os.path.dirname(page)
    return os.path.join(cadmium if folder == docs else folder, "figures")


def figures_of_examples(page):
    """The figures a page says by themselves, from the documents in Examples/."""
    text = open(page, encoding="utf-8").read()
    for match in re.finditer(r"<!-- figure (\S+) \| ([^|]+) \| ([^|]*) \| [^>]*? -->", text):
        name, line, words = match.group(1), text.count("\n", 0, match.start()) + 1, shlex.split(match.group(3))
        document = os.path.join(repository, "Examples", match.group(2).strip() + ".dimensional")
        if not os.path.exists(document):
            fail(page, line, f"there is no {os.path.relpath(document, repository)}")
        elif makes_figures and "--drawing" in words:
            draw_sheet(page, line, name, document, words[words.index("--drawing") + 1])
        elif makes_figures:
            draw(page, line, name, document, words, sketch="--sketch" in words)


def headings(page):
    """What a link may go to on a page: its headings, as GitHub names them."""
    found = {}
    for line in re.sub(r"^```.*?^```", "", open(page, encoding="utf-8").read(), flags=re.S | re.M).split("\n"):
        if match := re.match(r"#{1,6} (.*)", line):
            words = re.sub(r"\[([^]]*)\]\([^)]*\)", r"\1", match.group(1)).strip().lower()
            name = re.sub(r"[^\w\- ]", "", words).replace(" ", "-")
            found[name] = found.get(name, -1) + 1
    return {name if at == 0 else f"{name}-{at}" for name, count in found.items() for at in range(count + 1)}


def check_links(page):
    """Each link and picture on the page goes to a file, and a heading, that is there."""
    text = open(page, encoding="utf-8").read()
    blank = lambda m: "\n" * m.group(0).count("\n")
    text = re.sub(r"^```.*?^```", blank, text, flags=re.S | re.M)
    for match in re.finditer(r'\]\(([^)\s]+)\)|(?:src|srcset)="([^"]+)"', text):
        link = match.group(1) or match.group(2)
        if re.match(r"[a-z]+:", link):
            continue
        path, _, heading = urllib.parse.unquote(link).partition("#")
        to = os.path.normpath(os.path.join(os.path.dirname(page), path)) if path else page
        line = text.count("\n", 0, match.start()) + 1
        if not os.path.exists(to):
            fail(page, line, f"{link} is not there")
        elif heading and heading not in headings(to):
            fail(page, line, f"{os.path.relpath(to, repository)} has no heading #{heading}")


def placed(base, name, alt, has_dark):
    """The picture of a figure, as the page shows it: one, or light and dark."""
    light = f"{base}{name}.avif"
    if not has_dark:
        return f'<img src="{light}" alt="{alt}">'
    return (
        "<picture>\n"
        f'  <source media="(prefers-color-scheme: dark)" srcset="{base}{name}-dark.avif">\n'
        f'  <img src="{light}" alt="{alt}">\n'
        "</picture>"
    )


def show_figures(page):
    """Writes each figure that exists between its markers on the page: the
    text after the figure's name in the opening marker is the picture's
    description."""
    text = open(page, encoding="utf-8").read()
    figures = beside(page)
    base = os.path.relpath(figures, os.path.dirname(page)) + "/"

    def place(match):
        name, said = match.group(1), (match.group(2) or "").strip()
        opening = f"<!-- figure {name}{(' ' + said) if said else ''} -->"
        if not os.path.exists(os.path.join(figures, name + ".avif")):
            return opening + "\n<!-- /figure -->"
        alt = said.rsplit("|", 1)[-1].strip()
        shown = placed(base, name, alt or name, os.path.exists(os.path.join(figures, name + "-dark.avif")))
        return f"{opening}\n{shown}\n<!-- /figure -->"

    changed = re.sub(r"<!-- figure (\S+)( [^>]*?)? -->.*?<!-- /figure -->", place, text, flags=re.S)
    if changed != text:
        with open(page, "w", encoding="utf-8") as out:
            out.write(changed)


def show_missing(page):
    """Every statement in the reference has an example, or says why it has
    none: `<!-- no example: … -->`."""
    lines = open(page, encoding="utf-8").read().split("\n")
    heads = [i for i, line in enumerate(lines) if re.match(r"#{2,3} ", line)]
    for here, after in zip(heads, heads[1:] + [len(lines)]):
        said = "\n".join(lines[here:after])
        if lines[here].startswith("### ") and "\n```cadmium" not in said and "<!-- no example:" not in said:
            fail(page, here + 1, f"{lines[here][4:]} has no example")


for page in pages:
    if os.path.basename(page) == "reference.md":
        show_missing(page)
    for example in examples(page):
        block, files, pictures = example.last, example.files, example.pictures
        checked += 1
        folder = package(files, f"example-{checked}", pictures)
        status, said = run("solids", folder)
        if example.kind == "refused":
            if status == 0:
                fail(page, block.line, "this example is shown being refused, and the app reads it")
            continue
        if status != 0:
            fail(page, block.line, said or "it does not read")
            continue
        if block.language == "calcium":
            status, said = run("values", folder)
            if status != 0:
                fail(page, block.line, said or "its values do not read")
                continue
        if shows_saved:
            saved = os.path.join(work, f"saved-{checked}.dimensional")
            status, said = run("save", folder, "-o", saved)
            for path, text in files.items():
                again = os.path.join(saved, path)
                written = open(again, encoding="utf-8").read() if os.path.exists(again) else ""
                for line in difflib.unified_diff(text.splitlines(), written.splitlines(), f"{os.path.relpath(page, repository)}:{block.line} {path}", "saved", lineterm="", n=0):
                    print(line)
        if makes_figures and ("figure" in block.options or "sketch-figure" in block.options):
            try:
                figure(block, folder)
            except Exception as error:  # a picture that could not be written
                fail(page, block.line, f"its figure was not made: {error}")
    figures_of_examples(page)
    if makes_figures:
        show_figures(page)
    check_links(page)

shutil.rmtree(work, ignore_errors=True)
print(f"docs-check: {len(pages)} pages, {checked} examples read and built, {len(drawn)} figures made, {failures} failures", file=sys.stderr)
sys.exit(1 if failures else 0)
