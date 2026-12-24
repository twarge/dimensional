#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# `dimensional mcp`, as Claude and Codex talk to it: one JSON-RPC message a
# line on standard input and output. Opens the example, checks, inspects,
# renders, draws a sketch as its editor shows it, edits it (refused with a
# stale revision, refused when the text would not read, written when it
# would), writes new documents from the
# examples `reference` gives, each of which has to build, solves a heat
# study and a stress study and reads their results, lists the documents a
# running Dimensional says it has open, and refuses a folder it cannot list
# where it once read it as a document with nothing in it.
#
#   python3 -I Scripts/check-mcp.py path/to/Dimensional
import base64
import json
import os
import plistlib
import re
import select
import shutil
import subprocess
import sys
import tempfile
import zlib

if len(sys.argv) != 2:
    sys.exit("usage: check-mcp.py path/to/Dimensional")
# The server runs in a folder of its own, so a path given from where this
# was run is made whole first; a bare name is looked for on PATH.
tool = os.path.abspath(sys.argv[1]) if os.sep in sys.argv[1] else shutil.which(sys.argv[1]) or sys.argv[1]
# The example is the checkout's, wherever this is run from.
repository = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
example = os.path.join(repository, "Examples", "The Widget.dimensional")
work = tempfile.mkdtemp()
failures = 0


def fail(message):
    global failures
    failures += 1
    print(f"mcp-check: {message}", file=sys.stderr)


# Where the server notes each client for Settings ▸ Agents: the per-user
# cache folder named for the application, which sandboxed and unsandboxed
# builds both reach.
noted = None
info = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(tool))), "Info.plist")
if os.path.exists(info):
    with open(info, "rb") as plist:
        identifier = plistlib.load(plist).get("CFBundleIdentifier", "")
    cache = subprocess.run(["getconf", "DARWIN_USER_CACHE_DIR"], capture_output=True, text=True).stdout.strip()
    noted = os.path.join(cache, identifier, "Agents connected", "check")

# Studies are solved afresh, and kept here rather than in the app's folder.
environment = dict(os.environ, DIMENSIONAL_STUDY_CACHE=os.path.join(work, "Studies"))
# Its answers are read unbuffered: a line read ahead with the one before it
# (the last word on how far a study has got, and then the answer) would be
# waited for below as though it had not come.
server = subprocess.Popen(
    [tool, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, cwd=work, env=environment,
    bufsize=0,
)
next_id = 0
# How far a study has got, as the server says between a call and its reply.
progress = []


def send(method, params=None, notify=False, wait=300):
    global next_id
    message = {"jsonrpc": "2.0", "method": method}
    if params is not None:
        message["params"] = params
    if not notify:
        next_id += 1
        message["id"] = next_id
    server.stdin.write((json.dumps(message) + "\n").encode())
    server.stdin.flush()
    if notify:
        return None
    while True:
        ready, _, _ = select.select([server.stdout], [], [], wait)
        if not ready:
            raise SystemExit(f"mcp-check: no reply to {method} in {wait} s")
        reply = json.loads(server.stdout.readline())
        if reply.get("method") == "notifications/progress":
            progress.append(reply.get("params", {}))
            continue
        break
    if reply.get("id") != next_id:
        fail(f"{method}: the reply's id is {reply.get('id')}, not {next_id}")
    return reply


def call(name, _meta=None, **arguments):
    """A tool's reply: its content, and whether it is an error."""
    params = {"name": name, "arguments": arguments}
    if _meta:
        params["_meta"] = _meta
    reply = send("tools/call", params, wait=900)
    result = reply.get("result") or {}
    return result.get("content", []), result.get("isError", False)


def report(name, _meta=None, **arguments):
    """A tool's reply that is JSON text, read; fails what is an error."""
    content, is_error = call(name, _meta=_meta, **arguments)
    text = content[0]["text"] if content else ""
    if is_error:
        fail(f"{name} failed: {text}")
        return {}
    return json.loads(text)


def pixels(png):
    """A PNG's width and height and its pixels, each the bytes of one,
    for one of eight bits a channel that is not interlaced, which is what
    the app writes."""
    at, chunks, packed = 8, {}, b""
    while at < len(png):
        length, kind = int.from_bytes(png[at:at + 4], "big"), png[at + 4:at + 8]
        if kind == b"IDAT":
            packed += png[at + 8:at + 8 + length]
        else:
            chunks.setdefault(kind, png[at + 8:at + 8 + length])
        at += 12 + length
    header = chunks[b"IHDR"]
    width, height = int.from_bytes(header[:4], "big"), int.from_bytes(header[4:8], "big")
    if header[8] != 8 or header[12] != 0:
        raise ValueError("not eight bits a channel, or interlaced")
    size = {0: 1, 2: 3, 4: 2, 6: 4}[header[9]]
    raw = zlib.decompress(packed)
    stride = width * size
    before, found = bytearray(stride), []
    for row in range(height):
        start = row * (stride + 1)
        how, line = raw[start], bytearray(raw[start + 1:start + 1 + stride])
        for i in range(stride):
            left = line[i - size] if i >= size else 0
            up = before[i]
            corner = before[i - size] if i >= size else 0
            if how == 1:
                line[i] = (line[i] + left) & 255
            elif how == 2:
                line[i] = (line[i] + up) & 255
            elif how == 3:
                line[i] = (line[i] + (left + up) // 2) & 255
            elif how == 4:
                guess = left + up - corner
                nearest = min((abs(guess - left), 0, left), (abs(guess - up), 1, up), (abs(guess - corner), 2, corner))[2]
                line[i] = (line[i] + nearest) & 255
        found += [bytes(line[i:i + size]) for i in range(0, stride, size)]
        before = line
    return width, height, found


def refusal(name, **arguments):
    """What a tool that should refuse says; fails one that does not."""
    content, is_error = call(name, **arguments)
    text = content[0]["text"] if content else ""
    if not is_error:
        fail(f"{name} {arguments.get('old_text', '')!r} was not refused")
    return text


try:
    # The handshake.
    reply = send("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "check", "version": "0"}})
    result = reply.get("result", {})
    if result.get("protocolVersion") != "2025-06-18":
        fail("initialize did not agree on the version asked for")
    if "reference" not in result.get("instructions", ""):
        fail("initialize gave no instructions")
    send("notifications/initialized", notify=True)
    # The client is noted for Settings ▸ Agents (taken away again below).
    if noted:
        try:
            with open(noted) as contact:
                said = contact.read().splitlines()
        except OSError:
            said = []
        if said[:1] != ["check"] or not said[2:3] or not os.path.samefile(said[2], os.path.realpath(tool)):
            fail(f"initialize did not note the client for Settings ▸ Agents: {said}")
    names = {t["name"] for t in send("tools/list")["result"]["tools"]}
    wanted = {"check", "inspect", "render", "read", "edit", "write", "reference", "status", "studies", "solve", "documents"}
    if names != wanted:
        fail(f"tools/list has {sorted(names)}")
    if "error" not in send("tools/call", {"name": "nothing", "arguments": {}}):
        fail("an unknown tool was not refused")
    if "error" not in send("resources/nothing"):
        fail("an unknown method was not refused")
    status = report("status")
    if status.get("mode") != "disk":
        fail("status does not say it works on the files")
    if status.get("agents") != "on":
        raise SystemExit(f"mcp-check: cannot check: {status.get('agents')}")
    if not isinstance(status.get("upToDate"), bool) or not status.get("built"):
        fail(f"status does not say how old the build is: {status}")
    if not status.get("upToDate") and "advice" not in status:
        fail(f"status says the build is behind and not what to do: {status}")

    # The example, checked and looked at.
    doc = os.path.join(work, "The Widget.dimensional")
    shutil.copytree(example, doc)
    checked = report("check", document=doc)
    if not checked.get("ok") or checked.get("failed"):
        fail(f"the example does not check: {checked}")
    solids = {s.get("name"): s.get("volume", 0) for s in checked.get("solids", [])}
    if not {"Wood Base", "Metal Base", "Main Shaft", "Steel shaft"} <= set(solids) or not 12900 < solids.get("Turned Base", 0) < 13100:
        fail(f"the example's solids are not the Widget's: {solids}")
    said = refusal("inspect", document=doc)
    if "Turned Base" not in said:
        fail(f"inspect did not ask which of the solids is meant: {said}")
    inspected = report("inspect", document=doc, solid="Turned Base")
    references = [f.get("reference") or "" for f in inspected.get("faces", [])]
    if not any(r.startswith("Extrude.") or r.startswith("face(Extrude.") for r in references):
        fail(f"inspect names no face after Extrude: {references}")
    if not any(e.get("reference", "").startswith("edge(") for e in inspected.get("edges", [])):
        fail("inspect gives no edge as edge(a, b)")
    if not any(f.get("kind") == "cylinder" and f.get("hole") for f in inspected.get("faces", [])):
        fail("inspect does not see the base's holes as holes")
    filtered = report("inspect", document=doc, solid="Turned Base", filter="Hole")
    if not filtered.get("faces") or len(filtered["faces"]) >= len(inspected["faces"]):
        fail("inspect's filter kept everything or nothing")

    picture = os.path.join(work, "widget.png")
    content, is_error = call("render", document=doc, width=320, height=240, view="top", path=picture)
    images = [c for c in content if c.get("type") == "image"]
    if is_error or not images or not base64.b64decode(images[0]["data"]).startswith(b"\x89PNG"):
        fail(f"render gave no PNG: {content}")
    if not os.path.exists(picture):
        fail("render did not write its path")
    # From any direction, close up, and cut open: each is a picture of its
    # own, and a cut that is not said square to an axis is refused.
    seen = {base64.b64decode(images[0]["data"])}
    for how in (
        {"from": [1, -1, -0.6]},
        {"from": [1, -1, -0.6], "zoom": 3, "at": [0, 0, 10], "parallel": True},
        {"view": "front", "section": "y"},
        {"view": "front", "section": "y", "sectionFlipped": True},
    ):
        content, is_error = call("render", document=doc, width=320, height=240, **how)
        images = [c for c in content if c.get("type") == "image"]
        if is_error or not images:
            fail(f"render {how} gave no picture: {content}")
        else:
            seen.add(base64.b64decode(images[0]["data"]))
    if len(seen) != 5:
        fail(f"render drew {len(seen)} pictures of 5 views that differ")
    for how in ({"from": [0, 0, 0]}, {"sectionAt": 3}, {"zoom": 0}):
        content, is_error = call("render", document=doc, **how)
        if not is_error:
            fail(f"render {how} was not refused")

    # A sketch as its editor shows it: the size asked for, with something
    # drawn in it, said to be which sketch and how far constrained, and
    # drawn in the solver's green only where nothing is left free; a
    # picture of its own for each sketch, for dark, and with the model
    # behind. One that is not there is refused with those that are, and so
    # is what only a picture of the model takes.
    sketched = os.path.join(work, "Sketched.cadmium")
    written = report("write", document=sketched, text=(
        "Plate = body() {\n"
        "  Outline = sketch(on = XY) {\n"
        "    rect = rectangle(center = [0, 0], width = 40, height = 20)\n"
        "    coincident([rect_center, ORIGIN])\n"
        "    distance(rect_side0, 40)\n"
        "    distance(rect_side1, 20)\n"
        "  }\n"
        "  Slab = extrude(Outline, length = 4)\n"
        "  Holes = sketch(on = Slab.end) {\n"
        "    bore = circle(center = [var 5, var 2], radius = var 3)\n"
        "  }\n"
        "}\n"
    ))
    if not written.get("ok"):
        fail(f"the document of two sketches does not build: {written}")

    def green(png):
        """How many of a picture's pixels are the green a sketch with
        nothing left free is drawn in, which nothing else in one is."""
        return sum(1 for dot in pixels(png)[2] if dot[1] > dot[0] + 80 and dot[1] > dot[2] + 60)

    def sketch_picture(**how):
        content, is_error = call("render", document=sketched, width=320, height=240, **how)
        images = [base64.b64decode(c["data"]) for c in content if c.get("type") == "image"]
        said = " ".join(c.get("text", "") for c in content if c.get("type") == "text")
        if is_error or not images:
            fail(f"render {how} gave no picture: {content}")
            return None, said
        return images[0], said

    outline, said = sketch_picture(sketch="Plate.Outline")
    if "sketch Plate.Outline" not in said or "fully constrained" not in said:
        fail(f"render does not say which sketch it drew and that nothing of it is free: {said}")
    if outline:
        width, height, dots = pixels(outline)
        ground = max(set(dots), key=dots.count)
        inked = sum(1 for dot in dots if dot != ground)
        if (width, height) != (320, 240):
            fail(f"a sketch asked for at 320 by 240 was drawn at {width} by {height}")
        if not 300 < inked < len(dots) // 2 or len(set(dots)) < 8:
            fail(f"the picture of a sketch is blank, or all ink: {inked} of {len(dots)} pixels off its ground")
        if green(outline) < 200:
            fail(f"a sketch with nothing left free is not drawn green: {green(outline)} pixels of it")
    holes, said = sketch_picture(sketch="Plate.Holes")
    if "sketch Plate.Holes" not in said or "degrees of freedom" not in said:
        fail(f"render does not say a sketch with a free circle has freedom left: {said}")
    if holes and green(holes):
        fail(f"a sketch with a free circle is drawn as though nothing were left free: {green(holes)} green pixels")
    seen = {outline, holes, sketch_picture(sketch="Holes", dark=True)[0], sketch_picture(sketch="Plate.Holes", model=True)[0],
            sketch_picture(sketch="Plate.Holes", zoom=3)[0]}
    if None in seen or len(seen) != 5:
        fail(f"render drew {len(seen - {None})} pictures of 5 sketches and ways of drawing one that differ")
    said = refusal("render", document=sketched, sketch="Plate.Missing")
    if "Plate.Outline, Plate.Holes" not in said:
        fail(f"a sketch that is not there was refused without those that are: {said}")
    for how in ({"sketch": "Plate.Outline", "view": "top"}, {"sketch": "Plate.Outline", "section": "x"}, {"model": True},
                {"sketch": "Plate.Outline", "zoom": 0}):
        content, is_error = call("render", document=sketched, **how)
        if not is_error:
            fail(f"render {how} was not refused")

    # Edits: by revision, refused when they would not read.
    read = report("read", document=doc)
    revision = read.get("revision")
    part = "Parts/Widget Assembly.cadmium"
    model = os.path.join(doc, part)
    before = open(model).read()
    if not any(f.get("file") == part and f.get("text") == before for f in read.get("files", [])):
        fail(f"read did not give {part} as it is")
    said = refusal("edit", document=doc, file=part, old_text="radius = 2, faces", new_text="radius = 1.5, faces", revision="0000")
    if "changed since" not in said:
        fail(f"a stale revision was refused for the wrong reason: {said}")
    said = refusal("edit", document=doc, file=part, old_text="length = var 6.09", new_text="lenght = var 6.09", revision=revision)
    if "Line" not in said or open(model).read() != before:
        fail(f"an edit that does not read was written, or said no line: {said}")
    said = refusal("edit", document=doc, file=part, old_text="coincident", new_text="coincident", revision=revision)
    if "times" not in said:
        fail(f"text found many times was refused for the wrong reason: {said}")
    edited = report("edit", document=doc, file=part, old_text="radius = 2, faces", new_text="radius = 1.5, faces", revision=revision)
    if not edited.get("ok") or "radius = 1.5, faces" not in open(model).read() or edited.get("revision") == revision:
        fail(f"an edit that reads was not written and checked: {edited}")
    forced = report("edit", document=doc, file=part, old_text="length = var 6.09", new_text="lenght = var 6.09", revision=edited.get("revision"), force=True)
    if forced.get("reads") is not False or "lenght" not in open(model).read():
        fail(f"force did not write a document that does not read: {forced}")

    # New documents, from what `reference` says: each example builds.
    content, _ = call("reference")
    reference = content[0]["text"] if content else ""
    blocks = re.findall(r"\n\n((?:    .*\n)+)", reference + "\n")
    bodies = [textwrap for textwrap in (re.sub(r"(?m)^    ", "", b) for b in blocks) if "= body(" in textwrap]
    values = [re.sub(r"(?m)^    ", "", b) for b in blocks if "wall = 3 mm" in b]
    if not bodies or not values:
        fail("reference has no example to try")
    else:
        made = os.path.join(work, "Made.dimensional")
        written = report("write", document=made, text="@settings(defaultLengthUnit = mm)\n\n" + bodies[0])
        if not written.get("ok") or not written.get("solids"):
            fail(f"reference's example does not build: {written}")
        sketches = (written.get("sketches") or {}).get("others", [])
        if sketches:
            fail(f"reference's example leaves sketches free: {sketches}")
        revision = written.get("revision")
        written = report("write", document=made, file="values.calcium", text=values[0], revision=revision)
        followed = bodies[0].replace("length = 5)", "length = var 5 <= wall)")
        written = report("write", document=made, text="@settings(defaultLengthUnit = mm)\n\n" + followed, revision=written.get("revision"))
        if not written.get("ok") or not any(v.get("name") == "wall" for v in written.get("values", [])):
            fail(f"a length that follows a named value does not build: {written}")
        # The others it gives build as they are written.
        for at, body in enumerate(bodies[1:]):
            other = os.path.join(work, f"Made {at}.dimensional")
            written = report("write", document=other, text="@settings(defaultLengthUnit = mm)\n\n" + body)
            if not written.get("ok") or not written.get("solids") or (written.get("sketches") or {}).get("others"):
                fail(f"reference's example does not build: {written}")
        one = os.path.join(work, "One.cadmium")
        written = report("write", document=one, text="Block = box(length = 10, width = 10, height = 10, position = [5, 5, 5])\n")
        if not written.get("ok") or not 999 < written.get("solids", [{}])[0].get("volume", 0) < 1001:
            fail(f"a document of one file was not made: {written}")

    # A lid the text only roughs in above the base it is mated to is built
    # on the base, as a window settles it, and `check` says where that is;
    # the text is left as it was written.
    mated = os.path.join(work, "Mated.cadmium")
    rough = (
        "Base = body() {\n  block = box(length = 60, width = 40, height = 10, position = [30, 20, 5])\n}\n\n"
        "Lid = body(position = [80, 0, 30]) {\n  cover = box(length = 30, width = 20, height = 5, position = [15, 10, 2.5])\n}\n\n"
        "Anchored = anchored(Base)\nSeat = mateTouching([Lid.cover.start, Base.block.end])\n"
    )
    written = report("write", document=mated, text=rough)
    lids = [s for s in written.get("solids", []) if s.get("name") == "Lid"]
    moved = (written.get("mates") or {}).get("moved", [])
    if not written.get("ok") or [(m.get("name"), m.get("position")) for m in moved] != [("Lid", [80, 0, 10])]:
        fail(f"check does not say where the mates put the lid: {written}")
    if open(mated).read() != rough:
        fail("check wrote the place the mates put the lid into the text")
    seen = report("inspect", document=mated, solid="Base")
    if not seen.get("faces"):
        fail(f"inspect lists no face of a mated document's base: {seen}")
    if not lids:
        fail(f"check lists no lid: {written}")

    # A folder that cannot be listed is refused, saying why, where it was
    # read as a document with nothing in it.
    shut = os.path.join(work, "Shut.dimensional")
    shutil.copytree(example, shut)
    os.chmod(shut, 0)
    try:
        said = refusal("read", document=shut)
        if "could not be read" not in said:
            fail(f"a folder that cannot be listed was refused for the wrong reason: {said}")
        checked = report("check", document=shut)
        if checked.get("reads") is not False or "could not be read" not in checked.get("error", ""):
            fail(f"check read a folder that cannot be listed: {checked}")
    finally:
        os.chmod(shut, 0o755)

    # The documents a running Dimensional has open, as it lists them: here
    # one this script lists as its own, for as long as it runs.
    if noted:
        listing = os.path.join(os.path.dirname(os.path.dirname(noted)), "Open documents", str(os.getpid()))
        os.makedirs(os.path.dirname(listing), exist_ok=True)
        with open(listing, "w") as out:
            out.write(f"/Applications/Check.app\n{doc}\tThe Widget\n\tUntitled\n")
        try:
            listed = report("documents")
            ours = [a for a in listed.get("applications", []) if a.get("process") == os.getpid()]
            documents = ours[0].get("documents", []) if ours else []
            if len(documents) != 2 or documents[0].get("path") != doc or documents[0].get("readable") is not True:
                fail(f"documents does not list what is open: {listed}")
            elif documents[1].get("path") is not None or "Not saved" not in documents[1].get("why", ""):
                fail(f"documents does not say a document is not saved: {documents[1]}")
        finally:
            os.remove(listing)

    # Studies: a heat study and a stress study, each with fewer cells than
    # the fixture has, so that they solve in seconds.
    heat = os.path.join(work, "Thermal.dimensional")
    shutil.copytree(os.path.join(repository, "Tests", "Fixtures", "Thermal.dimensional"), heat)
    model = os.path.join(heat, "model.cadmium")
    with open(model) as text:
        fewer = text.read().replace("resolution = 160", "resolution = 40")
    with open(model, "w") as text:
        text.write(fewer)
    checked = report("check", document=heat)
    if checked.get("studies") != [{"study": "Study", "kind": "thermal"}]:
        fail(f"check does not list the heat study: {checked.get('studies')}")
    before = report("studies", document=heat).get("studies", [{}])[0]
    if before.get("state") != "unsolved" or [c.get("name") for c in before.get("conditions", [])] != ["Hold"]:
        fail(f"studies does not say the heat study is unsolved, with its heat: {before}")
    started = report("solve", document=heat, wait=0)
    if started.get("state") not in ("solving", "solved"):
        fail(f"solve did not start the heat study: {started}")
    solved = report("solve", document=heat, study="Study", wait=600)
    bodies = {b.get("name"): b for b in solved.get("bodies", [])}
    if solved.get("state") != "solved" or not solved.get("converged"):
        fail(f"the heat study was not solved: {solved}")
    elif abs(bodies.get("Heater", {}).get("mean", 0) - 150) > 1 or not 25 < bodies.get("Enclosure", {}).get("mean", 0) < 150:
        fail(f"the heat study's temperatures are not the heater's 150 °C and a box between that and the room: {bodies}")
    elif abs(solved.get("powerIn", 0) - solved.get("powerOut", -1)) > 0.05 * abs(solved.get("powerIn", 1)) or not solved.get("flows"):
        fail(f"the heat study's power in is not its power out, or it has no flows: {solved}")
    again = report("studies", document=heat, study="Study").get("studies", [{}])[0]
    if again.get("state") != "solved" or again.get("bodies") != solved.get("bodies"):
        fail(f"studies does not give what solve found: {again}")
    # Another server finds it among the answers kept, without solving it.
    asked = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize",
         "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "check", "version": "0"}}},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "studies", "arguments": {"document": heat}}},
    ]
    other = subprocess.run(
        [tool, "mcp"], input="".join(json.dumps(m) + "\n" for m in asked).encode(),
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, cwd=work, env=environment, timeout=600,
    )
    replies = {r.get("id"): r.get("result", {}) for r in map(json.loads, other.stdout.decode().splitlines())}
    kept = json.loads((replies.get(2, {}).get("content") or [{}])[0].get("text", "{}")).get("studies", [{}])[0]
    if kept.get("state") != "solved" or kept.get("bodies") != solved.get("bodies"):
        fail(f"another server does not find the heat study's answer kept: {kept}")

    stress = os.path.join(work, "Stress.dimensional")
    shutil.copytree(os.path.join(repository, "Tests", "Fixtures", "Bracket-Stress.dimensional"), stress)
    model = os.path.join(stress, "model.cadmium")
    with open(model) as text:
        fewer = text.read().replace("resolution = 96", "resolution = 32")
    with open(model, "w") as text:
        text.write(fewer)
    progress.clear()
    solved = report("solve", _meta={"progressToken": "stress"}, document=stress, wait=600)
    bracket = (solved.get("bodies") or [{}])[0]
    if solved.get("state") != "solved" or solved.get("kind") != "stress":
        fail(f"the stress study was not solved: {solved}")
    elif not bracket.get("maxStress", 0) > 0 or not bracket.get("minSafety", 0) > 0 or not bracket.get("maxDisplacement", 0) > 0:
        fail(f"the stress study gives the bracket no stress, safety or displacement: {bracket}")
    elif abs(solved.get("applied", [0])[0] + 200) > 1 or abs(abs(solved.get("reaction", [0])[0]) - 200) > 10:
        fail(f"the stress study's load is not 200 N, held: {solved.get('applied')}, {solved.get('reaction')}")
    if not progress or any(p.get("progressToken") != "stress" for p in progress):
        fail(f"solve did not say how far the stress study had got: {progress}")
    elif [p.get("progress") for p in progress] != sorted(p.get("progress") for p in progress):
        fail(f"the stress study's progress went back: {progress}")
    # Changed, the study is to be solved again.
    revision = report("read", document=stress).get("revision")
    report("edit", document=stress, old_text="force = [-200, 0, 0]", new_text="force = [-100, 0, 0]", revision=revision)
    changed = report("studies", document=stress).get("studies", [{}])[0]
    if changed.get("state") != "unsolved":
        fail(f"a stress study whose load changed is not unsolved: {changed}")
    plain = os.path.join(work, "Plain.cadmium")
    with open(plain, "w") as text:
        text.write("Block = box(length = 10, width = 10, height = 10, position = [5, 5, 5])\n")
    if "study" not in refusal("solve", document=plain):
        fail("solve did not refuse a document with no study, saying so")

    # The switch in Settings ▸ Agents, off for one server alone (given as it
    # starts, so the real switch is left as it is): every tool but status
    # refuses, saying where to turn it on.
    asked = [
        {"jsonrpc": "2.0", "id": 1, "method": "initialize",
         "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "check", "version": "0"}}},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "check", "arguments": {"document": doc}}},
        {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "reference", "arguments": {}}},
        {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "status", "arguments": {}}},
    ]
    off = subprocess.run(
        [tool, "mcp", "-agentAccess", "NO"], input="".join(json.dumps(m) + "\n" for m in asked).encode(),
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, cwd=work, timeout=300,
    )
    replies = {r.get("id"): r.get("result", {}) for r in map(json.loads, off.stdout.decode().splitlines())}
    for refused in (2, 3):
        result = replies.get(refused, {})
        text = (result.get("content") or [{}])[0].get("text", "")
        if not result.get("isError") or "Settings ▸ Agents" not in text:
            fail(f"turned off, {asked[refused - 1]['params']['name']} was not refused: {text[:120]}")
    answered = replies.get(4, {})
    agents = json.loads((answered.get("content") or [{}])[0].get("text", "{}")).get("agents", "")
    if answered.get("isError") or "turned off" not in agents:
        fail(f"turned off, status does not say so: {agents!r}")
finally:
    server.stdin.close()
    server.wait(timeout=60)
    shutil.rmtree(work, ignore_errors=True)
    if noted and os.path.exists(noted):
        os.remove(noted)

if failures:
    sys.exit(1)
print("mcp-check: ok")
