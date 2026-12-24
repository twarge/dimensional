# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes Pipes.FCStd beside itself and prints what FreeCAD measures of each
# pipe, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd pipes.py
#
# PartDesign bodies whose features are pipes: a profile sketch carried along
# a path sketch. Each TRUTH line is the pipe's shape (the body as it stands
# after it: volume, faces, bounding box) and then the volume of what the
# pipe alone added or took away (its AddSubShape).
#
# Come across as sweeps:
#
#   Tube      a ring, radius 2 round a hole of 1.5, standing on XZ, along a
#             path on XY that runs 10 away from it, bends 90 degrees round a
#             radius of 6 and runs on 10, kept square to it the Frenet way
#             (Bend). The first feature of its body, it takes the ring's
#             placement as its own.
#   Bracket   a plate 30 x 20 x 5 (Plate), a handle of 4 x 2 swept up from
#             its top, over a half circle and back down (Handle), and a
#             round channel cut along the top and out at the front
#             (Channel, a subtractive pipe).
#   Corner    a square bar round a right-angled corner, mitred ("Right
#             corner"), its path drawn from the far end (Mitred).
#   Crook     a square bar up a line and back over an arc that meets it at
#             45 degrees, the corner rounded ("Round corner") (Hooked).
#
# Stand as the shapes FreeCAD stored, for want of a counterpart:
#
#   Fixed     the profile held in one orientation round a bend (Kept).
#   Partial   the path is one edge of a sketch of two (Part).
#   Away      the path starts off the profile's plane (Apart).
#   Rounded   a right-angled corner rounded ("Round corner") (Round).
import math
import os

import FreeCAD as App
import Part
import Sketcher

V, R, P = App.Vector, App.Rotation, App.Placement
here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("Pipes")

# Sketch planes. On XZ a sketch's y is up; on YZ its x is along y.
XY = R()
XZ = R(V(1, 0, 0), 90)
YZ = R(V(1, 1, 1), 120)


def sketch(body, name, at, rotation=XY):
    made = body.newObject("Sketcher::SketchObject", name)
    made.MapMode = "Deactivated"
    made.Placement = P(at, rotation)
    return made


def rectangle(made, x0, y0, x1, y1):
    corners = [V(x0, y0, 0), V(x1, y0, 0), V(x1, y1, 0), V(x0, y1, 0)]
    for i in range(4):
        made.addGeometry(Part.LineSegment(corners[i], corners[(i + 1) % 4]), False)
    for i in range(4):
        made.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))


def arc(centre, radius, start, end):
    """Counter-clockwise from `start` to `end`, in degrees."""
    circle = Part.Circle(V(centre[0], centre[1], 0), V(0, 0, 1), radius)
    return Part.ArcOfCircle(circle, math.radians(start), math.radians(end))


def path(made, pieces, joins):
    """`joins`: (piece, end, piece, end) for each pair of ends that meet."""
    for piece in pieces:
        made.addGeometry(piece, False)
    for a, ea, b, eb in joins:
        made.addConstraint(Sketcher.Constraint("Coincident", a, ea, b, eb))


def pipe(body, name, profile, spine, kind="AdditivePipe", **settings):
    made = body.newObject(f"PartDesign::{kind}", name)
    made.Profile = profile
    made.Spine = spine
    for key, value in settings.items():
        setattr(made, key, value)
    doc.recompute()
    return made


def line(a, b):
    return Part.LineSegment(V(a[0], a[1], 0), V(b[0], b[1], 0))


pipes = []

# Tube: a ring along up, round and along.
tube = doc.addObject("PartDesign::Body", "Tube")
ring = sketch(tube, "Ring", V(0, 0, 0), XZ)
ring.addGeometry(Part.Circle(V(0, 0, 0), V(0, 0, 1), 2), False)
ring.addGeometry(Part.Circle(V(0, 0, 0), V(0, 0, 1), 1.5), False)
route = sketch(tube, "Route", V(0, 0, 0))
# Out from the ring, a quarter turn right round (6, 10), and on to x = 16.
path(route, [line((0, 0), (0, 10)), arc((6, 10), 6, 90, 180), line((6, 16), (16, 16))], [(0, 2, 1, 2), (1, 1, 2, 1)])
pipes.append(pipe(tube, "Bend", ring, route, Mode="Frenet"))

# Bracket: a plate, a handle swept onto it and a channel swept out of it.
bracket = doc.addObject("PartDesign::Body", "Bracket")
bracket.Placement = P(V(40, 0, 0), R())
block = sketch(bracket, "Block", V(0, 0, 0))
rectangle(block, 0, 0, 30, 20)
plate = bracket.newObject("PartDesign::Pad", "Plate")
plate.Profile = block
plate.Length = 5
doc.recompute()
grip = sketch(bracket, "Grip", V(0, 0, 5))
rectangle(grip, 6, 15, 10, 17)
loop = sketch(bracket, "Loop", V(0, 16, 0), XZ)
# Up 5 from the top, over a half circle round (15, 10) and down again.
path(loop, [line((8, 5), (8, 10)), arc((15, 10), 7, 0, 180), line((22, 10), (22, 5))], [(0, 2, 1, 2), (1, 1, 2, 1)])
pipes.append(pipe(bracket, "Handle", grip, loop))
bore = sketch(bracket, "Bore", V(0, 0, 0), YZ)
bore.addGeometry(Part.Circle(V(10, 5, 0), V(0, 0, 1), 1.5), False)
groove = sketch(bracket, "Groove", V(0, 0, 5))
# In from the left side along y = 10, a quarter turn round (10, 4), and out
# through the front.
path(groove, [line((0, 10), (10, 10)), arc((10, 4), 6, 0, 90), line((16, 4), (16, -1))], [(0, 2, 1, 2), (1, 1, 2, 1)])
pipes.append(pipe(bracket, "Channel", bore, groove, kind="SubtractivePipe"))

# Corner: a bar round a right angle, mitred, its path drawn from the far end.
corner = doc.addObject("PartDesign::Body", "Corner")
corner.Placement = P(V(0, 40, 0), R())
bar = sketch(corner, "Bar", V(0, 0, 0))
rectangle(bar, -1, -1, 1, 1)
elbow = sketch(corner, "Elbow", V(0, 0, 0), XZ)
path(elbow, [line((10, 10), (0, 10)), line((0, 10), (0, 0))], [(0, 2, 1, 1)])
pipes.append(pipe(corner, "Mitred", bar, elbow, Transition="Right corner"))

# Fixed: the profile does not turn with the path.
fixed = doc.addObject("PartDesign::Body", "Fixed")
fixed.Placement = P(V(40, 40, 0), R())
flat = sketch(fixed, "Flat", V(0, 0, 0))
rectangle(flat, -1, -0.5, 1, 0.5)
curve = sketch(fixed, "Curve", V(0, 0, 0), XZ)
curve.addGeometry(arc((8, 0), 8, 90, 180), False)
pipes.append(pipe(fixed, "Kept", flat, curve, Mode="Fixed"))

# Partial: the path is the first edge of its sketch, and not the second.
partial = doc.addObject("PartDesign::Body", "Partial")
partial.Placement = P(V(80, 0, 0), R())
dot = sketch(partial, "Dot", V(0, 0, 0))
dot.addGeometry(Part.Circle(V(0, 0, 0), V(0, 0, 1), 1), False)
fork = sketch(partial, "Fork", V(0, 0, 0), XZ)
path(fork, [line((0, 0), (0, 10)), line((0, 10), (6, 18))], [(0, 2, 1, 1)])
part = partial.newObject("PartDesign::AdditivePipe", "Part")
part.Profile = dot
part.Spine = (fork, ["Edge1"])
doc.recompute()
pipes.append(part)

# Away: the profile is 2 below where the path starts.
away = doc.addObject("PartDesign::Body", "Away")
away.Placement = P(V(80, 40, 0), R())
low = sketch(away, "Low", V(0, 0, -2))
low.addGeometry(Part.Circle(V(0, 0, 0), V(0, 0, 1), 1), False)
rise = sketch(away, "Rise", V(0, 0, 0), XZ)
rise.addGeometry(line((0, 0), (0, 8)), False)
pipes.append(pipe(away, "Apart", low, rise))

# Rounded: a right-angled corner, rounded.
rounded = doc.addObject("PartDesign::Body", "Rounded")
rounded.Placement = P(V(120, 0, 0), R())
square = sketch(rounded, "Square", V(0, 0, 0))
rectangle(square, -1, -1, 1, 1)
knee = sketch(rounded, "Knee", V(0, 0, 0), XZ)
path(knee, [line((0, 0), (0, 10)), line((0, 10), (10, 10))], [(0, 2, 1, 1)])
pipes.append(pipe(rounded, "Round", square, knee, Transition="Round corner"))

# Crook: a corner between a line and an arc, rounded. A sweep here turns the
# profile on the spot at such a corner, which is what Round corner does.
crook = doc.addObject("PartDesign::Body", "Crook")
crook.Placement = P(V(120, 40, 0), R())
stub = sketch(crook, "Stub", V(0, 0, 0))
rectangle(stub, -1, -1, 1, 1)
hook = sketch(crook, "Hook", V(0, 0, 0), XZ)
# Up 10, then back over an arc round (5, 15) that meets the line at 45 degrees.
path(hook, [line((0, 0), (0, 10)), arc((5, 15), math.sqrt(50), 135, 225)], [(0, 2, 1, 2)])
pipes.append(pipe(crook, "Hooked", stub, hook, Transition="Round corner"))

for made in pipes:
    shape = made.Shape
    box = shape.BoundBox
    corners = [round(x, 4) for x in (box.XMin, box.YMin, box.ZMin, box.XMax, box.YMax, box.ZMax)]
    alone = made.AddSubShape.Volume
    print("TRUTH", made.Name, round(shape.Volume, 4), len(shape.Faces), corners, round(alone, 4), made.Placement)

doc.saveAs(os.path.join(here, "Pipes.FCStd"))
