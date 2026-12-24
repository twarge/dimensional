#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
"""Resources/Acknowledgments.txt, made again from Kernel/Cargo.lock.

The application links the kernel bridge (Kernel/) statically, and with it
every crate the bridge depends on, so their licenses go with it: this writes
each one's name, version, license and copyright, and the text of every
license, from the files each crate ships (Scripts/notices/ for the few that
ship none). The About window's Acknowledgments shows the file
(Sources/App/AboutWindow.swift), and a test holds it to the lock file
(Tests/CoreTests/AcknowledgmentsTests.swift).

What is listed is what is linked: the bridge's normal dependencies, followed
for each platform the project builds the bridge for (Scripts/build-kernel.sh),
less the procedural macros, which run while the crates compile and are not in
what is built. Their dependencies are left out with them.

    python3 -I Scripts/make-notices.py           write the file (make notices)
    python3 -I Scripts/make-notices.py --check   fail if it is not what it would write

It needs cargo, and the crates fetched (`make kernel` does that); not the
network.
"""

import hashlib
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFEST = os.path.join(ROOT, "Kernel", "Cargo.toml")
LOCK = os.path.join(ROOT, "Kernel", "Cargo.lock")
OUTPUT = os.path.join(ROOT, "Resources", "Acknowledgments.txt")
SUPPLEMENTS = os.path.join(ROOT, "Scripts", "notices")

# The platforms Scripts/build-kernel.sh builds the bridge for: the Mac's own
# (Apple silicon) and an iPad's and its simulator's.
TARGETS = ["aarch64-apple-darwin", "aarch64-apple-ios", "aarch64-apple-ios-sim"]

PROJECT = "https://github.com/twarge/dimensional"

# What else in the application came from elsewhere, written by hand: data,
# not code, so no lock file knows of it.
DATA = [
    {
        "name": "Fasteners workbench tables",
        "license": "LGPL-2.1 (the workbench's)",
        "source": "https://github.com/shaise/FreeCAD_FastenersWB",
        "copyright": ["The FreeCAD Fasteners workbench's contributors"],
        "note": (
            "The dimensions of the standard screws, nuts, washers and pins "
            "(Sources/Core/FastenerTables.swift, FastenerInchTables.swift and "
            "the tables in Fasteners.swift) are the standards' own figures as "
            "the workbench's data files (FsData/) transcribe them, read in "
            "December 2026 and checked against the standards' published figures."
        ),
    },
]

LICENSE_FILE = re.compile(r"(?i)^(licen[cs]e|copying|unlicense|notice)([-._].*)?$")
# A file that is a license, rather than a note about which apply.
LICENSE_PROPER = re.compile(r"(?i)^(licen[cs]e|unlicense)")
# Lines that say who holds a copyright, rather than ones about copyright.
COPYRIGHT = re.compile(r"(?i)\bcopyright\s*,?\s*(\(c\)|©|\d{4})|^\s*copyright\s+[A-Z]|^\s*©")
NOT_A_HOLDER = re.compile(r"(?i)\[yyyy\]|\[year\]|\[name of copyright owner\]|\$COPYRIGHT\$|copyright notice|copyright license")


def lock_fingerprint(text):
    """SHA-256 of every package in the lock file, by name, version and
    source, one to a line, sorted: what the test works out again."""
    lines = []
    for block in re.split(r"(?m)^\[\[package\]\]\s*$", text)[1:]:
        fields = dict(re.findall(r'(?m)^(name|version|source) = "([^"]*)"', block))
        line = fields["name"] + " " + fields["version"]
        if fields.get("source"):
            line += " " + fields["source"]
        lines.append(line)
    return hashlib.sha256("\n".join(sorted(lines)).encode()).hexdigest()


def cargo(*arguments):
    run = subprocess.run(
        ["cargo", *arguments, "--locked", "--manifest-path", MANIFEST],
        capture_output=True, text=True,
    )
    if run.returncode != 0:
        sys.exit(f"make-notices: cargo {arguments[0]} failed:\n{run.stderr.strip()}")
    return run.stdout


def linked_packages():
    """The packages linked into the bridge on any of TARGETS.

    Which they are is `cargo tree`'s answer, not `cargo metadata`'s: the
    metadata's graph turns on every feature anything in the lock file asks
    for, a test's included, and so names crates no build compiles; the tree
    resolves features as the build does. The metadata gives the rest: where
    each crate is, its license and its repository."""
    meta = json.loads(cargo("metadata", "--format-version", "1"))
    by_name = {}
    for package in meta["packages"]:
        by_name.setdefault((package["name"], package["version"]), []).append(package)
    root = next(p for p in meta["packages"] if p["id"] == meta["resolve"]["root"])
    linked = {}
    for target in TARGETS:
        tree = cargo("tree", "--edges", "normal,no-proc-macro", "--target", target,
                     "--prefix", "none", "--format", "{p}")
        for line in tree.splitlines():
            match = re.match(r"^(\S+) v(\S+)", line)
            if not match or (match[1], match[2]) == (root["name"], root["version"]):
                continue
            candidates = by_name.get((match[1], match[2]), [])
            if len(candidates) != 1:
                sys.exit(f"make-notices: cannot tell which {match[1]} {match[2]} is meant ({len(candidates)} in the metadata).")
            linked[candidates[0]["id"]] = candidates[0]
    return sorted(linked.values(), key=lambda p: (p["name"], version_key(p["version"])))


def version_key(version):
    return [int(x) if x.isdigit() else x for x in re.split(r"[.+-]", version)]


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read().replace("\r\n", "\n").strip("\n") + "\n"


def license_files(package):
    """(file name, text) for each license the crate ships, or its
    repository's from Scripts/notices/ when it ships none."""
    folder = os.path.dirname(package["manifest_path"])
    files = sorted(f for f in os.listdir(folder) if LICENSE_FILE.match(f) and os.path.isfile(os.path.join(folder, f)))
    found = [(f, read(os.path.join(folder, f))) for f in files]
    if not any(LICENSE_PROPER.match(f) for f in files):
        repository = (package.get("repository") or "").rstrip("/")
        supplement = os.path.join(SUPPLEMENTS, repository.rsplit("/", 1)[-1] + ".txt") if repository else None
        if not supplement or not os.path.isfile(supplement):
            sys.exit(
                f"make-notices: {package['name']} {package['version']} ships no license, and "
                f"Scripts/notices/ has none for its repository ({repository or 'none given'}). "
                "Add its repository's license there (see Scripts/notices/README.md)."
            )
        found.append((f"LICENSE (from {repository})", read(supplement)))
    return found


def title_of(text):
    """What a license text is called: its first line that says, more or less."""
    for line in text.splitlines():
        line = line.strip().strip("#").strip()
        if not line:
            continue
        if re.match(r"(?i)apache license", line):
            return "Apache License, Version 2.0"
        if re.match(r"(?i)(the )?mit license", line) or re.match(r"(?i)permission is hereby granted, free of charge", line):
            return "MIT License"
        if re.match(r"(?i)this is free and unencumbered", line):
            return "The Unlicense"
        if re.match(r"(?i)mozilla public license", line):
            return "Mozilla Public License 2.0"
        break
    lowered = text.lower()
    if "permission is hereby granted, free of charge" in lowered:
        return "MIT License"
    if "this software is provided 'as-is'" in lowered:
        return "zlib License"
    if "mozilla public license" in lowered:
        return "Mozilla Public License 2.0"
    if "redistribution and use in source and binary forms" in lowered:
        return "BSD License"
    if "dual-licensed" in lowered or "licensed under" in lowered or "licensed mit" in lowered:
        return "License note"
    return "License"


def holders(texts, authors):
    lines = []
    for text in texts:
        rows = text.splitlines()
        for i, row in enumerate(rows):
            if not COPYRIGHT.search(row) or NOT_A_HOLDER.search(row):
                continue
            # With the lines it runs on to: indented under it, or after a comma.
            indent = len(row) - len(row.lstrip())
            for more in rows[i + 1:]:
                ends_open = row.rstrip().endswith(",")
                if not more.strip() or COPYRIGHT.search(more) or (len(more) - len(more.lstrip()) <= indent and not ends_open):
                    break
                row += " " + more
            line = " ".join(row.split())
            if line not in lines:
                lines.append(line)
    if not lines and authors:
        names = [re.sub(r"\s*<[^>]*>", "", a).strip() for a in authors]
        lines.append("Authors: " + ", ".join(n for n in names if n))
    return lines


def source_of(package):
    source = package.get("source") or ""
    repository = (package.get("repository") or "").rstrip("/")
    if source.startswith("git+"):
        url, _, rev = source[4:].partition("#")
        return f"{url.split('?')[0]} at {rev[:12]}"
    if source.startswith("registry+"):
        return repository or f"https://crates.io/crates/{package['name']}"
    return repository or "in this repository"


def render():
    with open(LOCK, encoding="utf-8") as f:
        fingerprint = lock_fingerprint(f.read())

    texts = []  # [(title, text, [users])]
    index = {}  # normalized text -> number

    def text_number(text, user):
        key = " ".join(text.split())
        if key not in index:
            texts.append((title_of(text), text, []))
            index[key] = len(texts)
        users = texts[index[key] - 1][2]
        if user not in users:
            users.append(user)
        return index[key]

    out = [
        "Dimensional: acknowledgments",
        "",
        "Dimensional is licensed under the Apache License, Version 2.0, and is",
        "built on the open-source software below, each used under the license",
        "it names: its terms follow, in the license texts at the end.",
        "",
        "Made by Scripts/make-notices.py from Kernel/Cargo.lock (make notices):",
        "do not change it by hand.",
        f"lock: sha256:{fingerprint}",
        "",
    ]

    def entry(kind, name, version, license, source, copyrights, numbers=(), note=None):
        out.append(f"=== {kind} {name}" + (f" {version}" if version else ""))
        out.append(f"license: {license}")
        out.append(f"source: {source}")
        for line in copyrights:
            out.append(f"copyright: {line}")
        if note:
            out.append(f"note: {note}")
        if numbers:
            out.append("texts: " + " ".join(str(n) for n in numbers))
        out.append("")

    own = read(os.path.join(ROOT, "LICENSE"))
    entry("application", "Dimensional", None, "Apache-2.0", PROJECT,
          ["Copyright 2026 Twarge LLC"], [text_number(own, "Dimensional")])

    for package in linked_packages():
        files = license_files(package)
        user = f"{package['name']} {package['version']}"
        numbers = [text_number(text, user) for _, text in files]
        entry("crate", package["name"], package["version"], package.get("license") or "see its texts",
              source_of(package), holders([t for _, t in files], package.get("authors")), numbers)

    for data in DATA:
        entry("data", data["name"], None, data["license"], data["source"], data["copyright"], note=data["note"])

    for number, (title, text, users) in enumerate(texts, 1):
        out.append(f"=== text {number} {title}")
        out.append("used by: " + ", ".join(users))
        out.append("")
        for line in text.rstrip("\n").splitlines():
            if line.startswith("=== "):
                sys.exit(f"make-notices: a license text has a line that starts '=== ': {line!r}")
            out.append(line.rstrip())
        out.append("")

    return "\n".join(out).rstrip("\n") + "\n"


def main():
    written = render()
    if "--check" in sys.argv[1:]:
        try:
            current = read(OUTPUT)
        except FileNotFoundError:
            current = ""
        if current != written:
            sys.exit("make-notices: Resources/Acknowledgments.txt is not what Kernel/Cargo.lock "
                     "makes now: run `make notices` and commit it.")
        print("make-notices: Resources/Acknowledgments.txt is up to date.")
        return
    with open(OUTPUT, "w", encoding="utf-8") as f:
        f.write(written)
    crates = written.count("\n=== crate ")
    count = written.count("\n=== text ")
    print(f"make-notices: wrote Resources/Acknowledgments.txt, {crates} crates and {count} license texts.")


if __name__ == "__main__":
    main()
