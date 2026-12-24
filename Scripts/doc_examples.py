# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# The examples in the documentation of Cadmium, as check-docs.py and the web
# guide's Web/make-guide.py read them from its pages. What the words after a
# fence mean is told at the top of check-docs.py.

import re

LANGUAGES = ("cadmium", "calcium", "obj")


def indented(text, by="  "):
    return "".join(by + line if line.strip() else line for line in text.splitlines(keepends=True))


def wrapped(kind, text):
    """What a block is, as a whole file of Cadmium."""
    if kind == "body":
        return "Example = body() {\n" + indented(text) + "}\n"
    if kind == "sketch":
        return "Example = body() {\n  Sketch = sketch(on = XY) {\n" + indented(text, "    ") + "  }\n}\n"
    return text


class Block:
    def __init__(self, page, line, info, text):
        self.page, self.line, self.text = page, line, text
        words = info.split()
        self.language = words[0]
        self.flags = {w for w in words[1:] if "=" not in w}
        self.options = dict(w.split("=", 1) for w in words[1:] if "=" in w)
        kinds = self.flags & {"body", "sketch", "refused"}
        self.kind = next(iter(kinds), "document")

    @property
    def path(self):
        return self.options.get("file", "values.calcium" if self.language == "calcium" else "model.cadmium")

    @property
    def content(self):
        return wrapped(self.kind, self.text) if self.language == "cadmium" else self.text


class Example:
    """The blocks of a page that make one document, and its files."""

    def __init__(self, blocks):
        self.blocks = blocks
        self.last = blocks[-1]
        self.page, self.line, self.kind = self.last.page, self.last.line, self.last.kind
        self.files = {}
        for block in blocks:
            before = self.files.get(block.path)
            self.files[block.path] = block.content if before is None else before + "\n" + block.content
        # Values beside a document with nothing else to show.
        if "model.cadmium" not in self.files and self.last.language == "calcium":
            self.files["model.cadmium"] = "Example = box(length = 10, width = 10, height = 10)\n"
        self.pictures = [b.options["picture"] for b in blocks if "picture" in b.options]


FENCE = re.compile(r"^(\s*)(```+)\s*(\S.*)?$")


def blocks(page):
    """Each fenced example of a page, with the line its fence is on."""
    found = []
    with open(page, encoding="utf-8") as text:
        lines = text.read().split("\n")
    at = 0
    while at < len(lines):
        fence = FENCE.match(lines[at])
        if not fence:
            at += 1
            continue
        margin, ticks, info = fence.group(1), fence.group(2), (fence.group(3) or "").strip()
        start = at
        at += 1
        body = []
        while at < len(lines) and not re.match(r"^\s*" + ticks + r"\s*$", lines[at]):
            body.append(lines[at][len(margin):] if lines[at].startswith(margin) else lines[at])
            at += 1
        at += 1
        if info.split()[:1] and info.split()[0] in LANGUAGES:
            found.append(Block(page, start + 1, info, "\n".join(body) + "\n"))
    return found


def examples(page):
    """The page's examples, each where its last block is."""
    whole, packages = [], {}
    for block in blocks(page):
        name = block.options.get("package")
        if name is None:
            whole.append([block])
        elif name in packages:
            packages[name].append(block)
        else:
            packages[name] = [block]
            whole.append(packages[name])
    return sorted((Example(group) for group in whole), key=lambda e: e.line)
