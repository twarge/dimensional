# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes PartDesign3.FCStd beside itself and prints what FreeCAD measures of
# each feature, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd partdesign3.py
#
# PartDesign bodies whose features had no counterpart in Dimensional before
# its Helix, Wedge, Ellipsoid and binders. Each TRUTH line is a feature's
# shape (the body as it stands after it: volume, faces, bounding box, in the
# body), the volume of what the feature alone added or took away (its
# AddSubShape) where it has one, where that is centred in the body, and the
# feature's Placement.
#
# Come across as features:
#
#   Coil      a square 1 on a side, 5 to 6 out from the Z axis on the XZ
#             plane, screwed about the sketch's V axis 10 high at a pitch of
#             4 (Coiled: pitch and height).
#   Rod       a round bar of radius 4, 12 high, with a V thread cut round it
#             at a pitch of 3, three turns (Threaded: a SubtractiveHelix of
#             pitch and turns). The other threads are one turn, since each
#             turn is much of the file.
#   Spring    the square screwed left-handed 2.75 turns, 12 high (Sprung:
#             height and turns, left-handed), and in bodies of their own
#             three-quarters of a turn reversed (Sunk, in Down), reversed and
#             left-handed (Wound, in Wind), about the body's Z axis rather
#             than the sketch's (Spun, in Spin, which stands turned and moved),
#             and a ridge screwed onto a round bar (Ridged, in Bolt).
#   Ramp      a wedge 10 wide, 6 deep and 4 high whose top closes to a line
#             1 high along its back (Ramped), standing turned and moved in its
#             body; a block with a wedge cut out of its top (Notched, in
#             Notch); and a pyramid, a wedge whose top closes to a point
#             (Peaked, in Peak).
#   Egg       an ellipsoid of radii 2, 4 and 6 (Egged), standing turned and
#             moved, and a block with an ellipsoid of radii 3, 2 and 1.5 cut
#             out of it (Dented, in Dent).
#   Shim      a Part wedge and a Part ellipsoid (Bead), outside any body.
#   Lend      a block padded from a sketch, in a body turned and moved,
#             whose sketch, top face and whole solid other bodies bind:
#             a SubShapeBinder of the sketch, through Lend, padded (Borrowed,
#             in Borrow, itself turned); a ShapeBinder of it (Copied, in Copy),
#             one that traces it (Traced, in Trace), and a SubShapeBinder of
#             it with a placement of its own (Shifted, in Shift); a block
#             padded up to a binder of Lend's top face (Reached, in Reach),
#             and a pad up to it with nothing before it (Climbed, in Climb); a
#             SubShapeBinder of the whole of Lend (Held, in Hold); and one of
#             the sketch of a body in a Part, padded outside it (Outside, in
#             Outer).
#   Tap       a V thread cut round a bar by a pipe along a Part helix, Frenet
#             (Tapped); the square carried along a Part helix that stands
#             tilted and moved outside the body, which stands turned and moved
#             (Wrapped, in Wrap); and along a SubShapeBinder of a left-handed
#             Part helix (Followed, in Follow). Each profile's plane meets its
#             helix where the helix starts.
#   Bulge     a boss on a plate scaled twice, each larger than the last about
#             its centre, the last twice the size (Bulged: Scaled); the same
#             of a post repeated three times along X (Tapered, in Taper: a
#             MultiTransform of LinearPattern and Scaled, each copy larger),
#             and a lug and one twice its size, repeated along X (Paired, in
#             Pair: Scaled, then LinearPattern).
#   Smooth    a block whose pocket's faces are taken off, filling it
#             (Smoothed: Defeaturing), and a block's rounded edge made sharp
#             again (Sharpened, in Sharpen).
#
# Stand as the shapes FreeCAD stored:
#
#   Cone      the square screwed widening at a cone angle of 10 degrees
#             (Flared).
#   Grow      the square screwed growing 1 out from the axis each turn
#             (Grown).
#   Twist     a square on the XY plane screwed about its own normal, a
#             twisted extrusion (Twisted).
#   Keep      a SubtractiveHelix that keeps what it meets (Kept: Outside).
#   Dome      the top half of an ellipsoid (Domed: its Angle1 is 0).
#   Loose     a pad of a SubShapeBinder that is not Relative (Unbound).
#   Wide      a pad of a SubShapeBinder that offsets the sketch (Widened).
#   Drift     the square along a Part helix in Standard mode (Drifted), along
#             one turned 20 degrees about its axis, so that the square's plane
#             meets it 340 degrees along (Lagged, in Lag), and along one that
#             widens at a cone angle (Spiralled, in Spiral).
#   Lean      a square along a line and an arc, its binormal kept (Leaned:
#             Binormal), and narrowing to a second section at its end (Morphed,
#             in Morph: Multisection).
#   Stair     a tread repeated four times along X, the last two half as large
#             again (Staired: LinearPattern then Scaled, which FreeCAD 26.3
#             makes without the second tread).
#   Puff      a block scaled whole (Puffed: Whole shape, about the block's
#             origin, not its centre).
#   Dots      a peg repeated at three points of a turned sketch (Dotted:
#             PointPattern).
#   Track     a cleat repeated four times along a line (Tracked: PathPattern).
#   Chip      a block with one wall of its pocket taken off (Chipped:
#             Defeaturing), which FreeCAD leaves as it was.
#
# A binder of a sketch is held to the pad made of it; Held, a binder of a
# solid, is measured itself.
#
# FreeCAD measures an ellipsoid, whose face is a B-spline, off by 4e-4 of
# what it is, and half of one by 1%: each is also worked out exactly, as
# 4/3 pi times its radii, and printed on an EXACT line.
import math
import os

import FreeCAD as App
import Part
import Sketcher

V, R, P = App.Vector, App.Rotation, App.Placement
here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("PartDesign3")

XZ = R(V(1, 0, 0), 90)


def sketch(body, name, at=V(0, 0, 0), rotation=R()):
    made = body.newObject("Sketcher::SketchObject", name)
    made.MapMode = "Deactivated"
    made.Placement = P(at, rotation)
    return made


def polygon(made, points):
    first = len(made.Geometry)
    for i, a in enumerate(points):
        b = points[(i + 1) % len(points)]
        made.addGeometry(Part.LineSegment(V(a[0], a[1], 0), V(b[0], b[1], 0)), False)
    for i in range(len(points)):
        made.addConstraint(Sketcher.Constraint("Coincident", first + i, 2, first + (i + 1) % len(points), 1))
    return made


def rectangle(made, x0, y0, x1, y1):
    return polygon(made, [(x0, y0), (x1, y0), (x1, y1), (x0, y1)])


def circle(made, x, y, r):
    made.addGeometry(Part.Circle(V(x, y, 0), V(0, 0, 1), r), False)
    return made


def feature(body, kind, name, **settings):
    made = body.newObject(f"PartDesign::{kind}", name)
    for key, value in settings.items():
        setattr(made, key, value)
    doc.recompute()
    return made


def body(name, at=V(0, 0, 0), rotation=R()):
    made = doc.addObject("PartDesign::Body", name)
    made.Placement = P(at, rotation)
    return made


def square(b, name):
    """A square 1 on a side, 5 to 6 out from the body's Z axis, on the XZ plane."""
    return rectangle(sketch(b, name, rotation=XZ), 5, 0, 6, 1)


def helix(b, name, profile, kind="AdditiveHelix", axis="V_Axis", **settings):
    return feature(b, kind, name, Profile=profile, ReferenceAxis=(profile, [axis]), **settings)


def rod(b, name, radius=4, height=12):
    return feature(b, "Pad", name, Profile=circle(sketch(b, name + "Sketch"), 0, 0, radius), Length=height)


measured = []

# Helices.
coil = body("Coil")
measured.append(helix(coil, "Coiled", square(coil, "CoiledSketch"), Mode="pitch-height-angle", Pitch=4, Height=10))

threaded = body("Rod", V(30, 0, 0))
rod(threaded, "Bar")
measured.append(helix(
    threaded, "Threaded", polygon(sketch(threaded, "ThreadedSketch", rotation=XZ), [(4.5, 1), (3.4, 1.5), (4.5, 2)]),
    kind="SubtractiveHelix", Mode="pitch-turns-angle", Pitch=3, Turns=3,
))

spring = body("Spring", V(60, 0, 0))
measured.append(helix(
    spring, "Sprung", square(spring, "SprungSketch"), Mode="height-turns-angle", Height=12, Turns=2.75, LeftHanded=True,
))

down = body("Down", V(90, 0, 0))
measured.append(helix(down, "Sunk", square(down, "SunkSketch"), Mode="pitch-turns-angle", Pitch=4, Turns=0.75, Reversed=True))

wind = body("Wind", V(120, 0, 0))
measured.append(helix(
    wind, "Wound", square(wind, "WoundSketch"), Mode="pitch-turns-angle", Pitch=4, Turns=0.75, Reversed=True,
    LeftHanded=True,
))

spin = body("Spin", V(150, 0, 0), R(V(0, 0, 1), 30))
spun = square(spin, "SpunSketch")
measured.append(feature(
    spin, "AdditiveHelix", "Spun", Profile=spun, ReferenceAxis=(spin.Origin.OriginFeatures[2], [""]),
    Mode="pitch-turns-angle", Pitch=4, Turns=1.5,
))

bolt = body("Bolt", V(180, 0, 0))
rod(bolt, "Shank", radius=3)
measured.append(helix(
    bolt, "Ridged", polygon(sketch(bolt, "RidgedSketch", rotation=XZ), [(2.9, 1), (4, 1.5), (2.9, 2)]),
    Mode="pitch-turns-angle", Pitch=2.5, Turns=1,
))

# Wedges and ellipsoids.
ramp = body("Ramp")
measured.append(feature(
    ramp, "AdditiveWedge", "Ramped", Xmin=0, Xmax=10, Ymin=0, Ymax=6, Zmin=0, Zmax=4, X2min=0, X2max=10, Z2min=0,
    Z2max=1, Placement=P(V(5, -3, 2), R(V(0, 0, 1), 30)),
))

notch = body("Notch", V(30, 0, 30))
feature(notch, "Pad", "Block", Profile=rectangle(sketch(notch, "BlockSketch"), 0, 0, 20, 10), Length=8)
measured.append(feature(
    notch, "SubtractiveWedge", "Notched", Xmin=0, Xmax=6, Ymin=0, Ymax=10, Zmin=0, Zmax=4, X2min=3, X2max=3, Z2min=0,
    Z2max=4, Placement=P(V(7, 0, 4), R()),
))

peak = body("Peak", V(60, 0, 30))
measured.append(feature(
    peak, "AdditiveWedge", "Peaked", Xmin=0, Xmax=10, Ymin=0, Ymax=6, Zmin=0, Zmax=4, X2min=5, X2max=5, Z2min=2,
    Z2max=2,
))

egg = body("Egg", V(90, 0, 30))
egged = feature(egg, "AdditiveEllipsoid", "Egged", Radius1=2, Radius2=4, Radius3=6, Placement=P(V(1, 2, 3), R(V(1, 0, 0), 30)))
measured.append(egged)

dent = body("Dent", V(120, 0, 30))
feature(dent, "Pad", "Slab", Profile=rectangle(sketch(dent, "SlabSketch"), 0, 0, 20, 10), Length=6)
dented = feature(dent, "SubtractiveEllipsoid", "Dented", Radius1=1.5, Radius2=3, Radius3=2, Placement=P(V(10, 5, 3), R()))
measured.append(dented)

shim = doc.addObject("Part::Wedge", "Shim")
shim.Placement = P(V(150, 0, 30), R())
bead = doc.addObject("Part::Ellipsoid", "Bead")
bead.Radius1, bead.Radius2, bead.Radius3 = 1, 2, 0
bead.Placement = P(V(180, 0, 30), R())
doc.recompute()
measured += [shim, bead]

exact = {
    "Egged": 4 / 3 * math.pi * 2 * 4 * 6,
    "Dented": 20 * 10 * 6 - 4 / 3 * math.pi * 1.5 * 3 * 2,
    "Bead": 4 / 3 * math.pi * 1 * 2 * 2,
    "Domed": 2 / 3 * math.pi * 4 * 4 * 2,
}

cone = body("Cone", V(0, 40, 0))
measured.append(helix(cone, "Flared", square(cone, "FlaredSketch"), Mode="pitch-height-angle", Pitch=4, Height=10, Angle=10))

grow = body("Grow", V(30, 40, 0))
measured.append(helix(grow, "Grown", square(grow, "GrownSketch"), Mode="height-turns-growth", Height=10, Turns=2, Growth=1))

twist = body("Twist", V(60, 40, 0))
measured.append(helix(
    twist, "Twisted", rectangle(sketch(twist, "TwistedSketch"), 5, 0, 6, 1), axis="N_Axis", Mode="pitch-turns-angle",
    Pitch=10, Turns=0.5,
))

keep = body("Keep", V(90, 40, 0))
rod(keep, "Core")
measured.append(helix(
    keep, "Kept", polygon(sketch(keep, "KeptSketch", rotation=XZ), [(4.5, 1), (3.4, 1.5), (4.5, 2)]),
    kind="SubtractiveHelix", Mode="pitch-turns-angle", Pitch=3, Turns=1, Outside=True,
))

dome = body("Dome", V(120, 40, 0))
measured.append(feature(dome, "AdditiveEllipsoid", "Domed", Radius1=2, Radius2=4, Angle1=0))

# Binders.
def binder(b, name, support, sub=True, **settings):
    made = b.newObject("PartDesign::SubShapeBinder" if sub else "PartDesign::ShapeBinder", name)
    made.Support = support
    for key, value in settings.items():
        setattr(made, key, value)
    doc.recompute()
    return made


lend = body("Lend", V(0, 80, 0), R(V(0, 0, 1), 30))
lent_sketch = rectangle(sketch(lend, "LentSketch", V(0, 0, 2)), 0, 0, 4, 3)
lent = feature(lend, "Pad", "Lent", Profile=lent_sketch, Length=5)

borrow = body("Borrow", V(20, 80, 0), R(V(1, 0, 0), 20))
measured.append(feature(borrow, "Pad", "Borrowed", Profile=binder(borrow, "LentBinder", [(lend, "LentSketch.")]), Length=2))

copy = body("Copy", V(40, 80, 0))
measured.append(feature(copy, "Pad", "Copied", Profile=binder(copy, "CopyBinder", [(lent_sketch, "")], sub=False), Length=3))

trace = body("Trace", V(60, 80, 5), R(V(0, 1, 0), 15))
measured.append(feature(
    trace, "Pad", "Traced", Profile=binder(trace, "TraceBinder", [(lent_sketch, "")], sub=False, TraceSupport=True),
    Length=1,
))

shift = body("Shift", V(80, 80, 0))
measured.append(feature(
    shift, "Pad", "Shifted",
    Profile=binder(shift, "ShiftBinder", [(lend, "LentSketch.")], Placement=P(V(1, 2, 3), R(V(0, 0, 1), 45))),
    Length=2,
))

# Lent's top, at 7 in Lend, as Face6.
top = [i + 1 for i, f in enumerate(lent.Shape.Faces) if abs(f.BoundBox.ZMin - 7) < 1e-9 and abs(f.BoundBox.ZMax - 7) < 1e-9]
assert top == [6], top
reach = body("Reach", V(5, 80, 0))
feature(reach, "Pad", "Floor", Profile=rectangle(sketch(reach, "FloorSketch"), -7, 0, -2, 4), Length=1)
reached_to = binder(reach, "TopBinder", [(lend, "Lent.Face6")])
measured.append(feature(
    reach, "Pad", "Reached", Profile=rectangle(sketch(reach, "ReachedSketch"), -4.5, 1.5, -3.5, 2.5), Type="UpToFace",
    UpToFace=(reached_to, ["Face1"]),
))

climb = body("Climb", V(5, 80, 0))
climbed_to = binder(climb, "ClimbBinder", [(lend, "Lent.Face6")])
measured.append(feature(
    climb, "Pad", "Climbed", Profile=rectangle(sketch(climb, "ClimbedSketch"), -4.5, 1.5, -3.5, 2.5), Type="UpToFace",
    UpToFace=(climbed_to, ["Face1"]),
))

hold = body("Hold", V(0, 100, 0), R(V(0, 0, 1), -10))
measured.append(binder(hold, "Held", [(lend, "")]))

holder = doc.addObject("App::Part", "Holder")
holder.Placement = P(V(0, 120, 0), R(V(0, 0, 1), -20))
inner = body("Inner")
holder.addObject(inner)
inner_sketch = rectangle(sketch(inner, "InnerSketch"), 0, 0, 3, 2)
feature(inner, "Pad", "Innards", Profile=inner_sketch, Length=1)
outer = body("Outer", V(10, 120, 0))
measured.append(feature(outer, "Pad", "Outside", Profile=binder(outer, "InnerBinder", [(holder, "Inner.InnerSketch.")]), Length=2))

loose = body("Loose", V(0, 140, 0))
measured.append(feature(
    loose, "Pad", "Unbound", Profile=binder(loose, "LooseBinder", [(lend, "LentSketch.")], Relative=False), Length=1,
))

wide = body("Wide", V(20, 140, 0))
measured.append(feature(wide, "Pad", "Widened", Profile=binder(wide, "WideBinder", [(lend, "LentSketch.")], Offset=0.5), Length=1))

# Pipes along Part helices, which are outside any body.
def part_helix(name, pitch, height, radius, at=P(), **settings):
    made = doc.addObject("Part::Helix", name)
    made.Pitch, made.Height, made.Radius, made.Placement = pitch, height, radius, at
    for key, value in settings.items():
        setattr(made, key, value)
    doc.recompute()
    return made


def pipe(b, name, profile, spine, kind="AdditivePipe", **settings):
    return feature(b, kind, name, Profile=profile, Spine=spine, **settings)


tap = body("Tap", V(0, 160, 0))
rod(tap, "Blank")
measured.append(pipe(
    tap, "Tapped", polygon(sketch(tap, "TappedSketch", rotation=XZ), [(4.5, 1), (3.4, 1.5), (4.5, 2)]),
    (part_helix("TapHelix", 3, 3, 4), []), kind="SubtractivePipe", Mode="Frenet",
))

wrap = body("Wrap", V(30, 160, 0), R(V(0, 0, 1), 30))
measured.append(pipe(
    wrap, "Wrapped", square(wrap, "WrappedSketch"),
    (part_helix("WrapHelix", 4, 10, 5.5, P(V(1, 0, 0), R(V(1, 0, 0), 10))), []), Mode="Frenet",
))

follow = body("Follow", V(60, 160, 0), R(V(0, 0, 1), -20))
left_helix = part_helix("LeftHelix", 4, 6, 5.5, follow.Placement.multiply(P(V(0, 0, -0.5), R())), LocalCoord="Left-handed")
measured.append(pipe(
    follow, "Followed", square(follow, "FollowedSketch"), (binder(follow, "HelixBinder", [(left_helix, "")]), []),
    Mode="Frenet",
))

drift = body("Drift", V(0, 180, 0))
measured.append(pipe(drift, "Drifted", square(drift, "DriftedSketch"), (part_helix("DriftHelix", 4, 10, 5.5), []), Mode="Standard"))

lag = body("Lag", V(60, 180, 0))
measured.append(pipe(
    lag, "Lagged", square(lag, "LaggedSketch"), (part_helix("LagHelix", 4, 10, 5.5, P(V(0, 0, 0), R(V(0, 0, 1), 20))), []),
    Mode="Frenet",
))

spiral = body("Spiral", V(30, 180, 0))
measured.append(pipe(
    spiral, "Spiralled", square(spiral, "SpiralledSketch"), (part_helix("SpiralHelix", 4, 10, 5.5, Angle=10), []),
    Mode="Frenet",
))


def route(b, name):
    """A line 10 along X, then a quarter turn of radius 5 towards Y."""
    made = sketch(b, name)
    made.addGeometry(Part.LineSegment(V(0, 0, 0), V(10, 0, 0)), False)
    made.addGeometry(Part.ArcOfCircle(Part.Circle(V(10, 5, 0), V(0, 0, 1), 5), -math.pi / 2, 0), False)
    made.addConstraint(Sketcher.Constraint("Coincident", 0, 2, 1, 1))
    return made


def across(b, name):
    """A square 2 on a side on the YZ plane, about the origin."""
    return rectangle(sketch(b, name, rotation=R(V(0, 1, 0), 90)), -1, -1, 1, 1)


lean = body("Lean", V(0, 200, 0))
measured.append(pipe(lean, "Leaned", across(lean, "LeanedSketch"), (route(lean, "LeanedPath"), []), Mode="Binormal", Binormal=V(0, 0, 1)))

morph = body("Morph", V(30, 200, 0))
morphed_end = rectangle(sketch(morph, "MorphedEnd", V(15, 5, 0), XZ), -0.5, -0.5, 0.5, 0.5)
measured.append(pipe(
    morph, "Morphed", across(morph, "MorphedSketch"), (route(morph, "MorphedPath"), []), Sections=[morphed_end],
    Transformation="Multisection",
))



def plate(b, name, x1, y1, height=2):
    return feature(b, "Pad", name, Profile=rectangle(sketch(b, name + "Sketch"), 0, 0, x1, y1), Length=height)


def boss(b, name, x0, y0, x1, y1, height, z=2):
    return feature(b, "Pad", name, Profile=rectangle(sketch(b, name + "Sketch", V(0, 0, z)), x0, y0, x1, y1), Length=height)


def transforms(b, name, original, *steps):
    """A MultiTransform of `original`: each step made by (body, name) -> feature."""
    made = b.newObject("PartDesign::MultiTransform", name)
    made.Originals = [original]
    made.Transformations = [step(b) for step in steps]
    doc.recompute()
    return made


def along(name, length, occurrences):
    def make(b):
        made = b.newObject("PartDesign::LinearPattern", name)
        made.Direction = (b.Origin.OriginFeatures[0], [""])
        made.Length, made.Occurrences = length, occurrences
        return made
    return make


def grown(name, factor, occurrences):
    def make(b):
        made = b.newObject("PartDesign::Scaled", name)
        made.Factor, made.Occurrences = factor, occurrences
        return made
    return make


bulge = body("Bulge", V(0, 220, 0))
plate(bulge, "BulgeBase", 20, 20)
knob = boss(bulge, "Knob", 2, 3, 6, 6, 2)
measured.append(feature(bulge, "Scaled", "Bulged", Originals=[knob], Factor=2, Occurrences=3))

taper = body("Taper", V(30, 220, 0))
plate(taper, "TaperBase", 60, 20)
measured.append(transforms(taper, "Tapered", boss(taper, "Post", 2, 8, 4, 10, 3), along("TaperLine", 30, 3), grown("TaperScale", 2, 3)))

stair = body("Stair", V(100, 220, 0))
plate(stair, "StairBase", 60, 20)
measured.append(transforms(stair, "Staired", boss(stair, "Tread", 2, 8, 4, 10, 2), along("StairLine", 45, 4), grown("StairScale", 1.5, 2)))

pair = body("Pair", V(170, 220, 0))
plate(pair, "PairBase", 40, 20)
measured.append(transforms(pair, "Paired", boss(pair, "Lug", 2, 8, 4, 10, 2), grown("PairScale", 2, 2), along("PairLine", 20, 2)))

puff = body("Puff", V(0, 250, 0))
puff_block = feature(puff, "Pad", "PuffBlock", Profile=rectangle(sketch(puff, "PuffSketch", V(0, 0, 1)), 5, 5, 9, 7), Length=2)
measured.append(feature(puff, "Scaled", "Puffed", TransformMode="Whole shape", Factor=2, Occurrences=2))

dots = body("Dots", V(30, 250, 0))
plate(dots, "DotsBase", 40, 40)
dot = boss(dots, "Dot", 1, 1, 3, 3, 2)
spots = sketch(dots, "DotSpots", V(5, 0, 2), R(V(0, 0, 1), 90))
for x, y in ((2, -30), (12, -25), (20, -10)):
    spots.addGeometry(Part.Point(V(x, y, 0)))
measured.append(feature(dots, "PointPattern", "Dotted", Originals=[dot], PointObject=(spots, [])))

track = body("Track", V(80, 250, 0))
plate(track, "TrackBase", 40, 40)
cleat = boss(track, "Cleat", 0, 0, 2, 2, 2)
path = sketch(track, "TrackPath")
path.addGeometry(Part.LineSegment(V(1, 1, 0), V(31, 1, 0)), False)
measured.append(feature(track, "PathPattern", "Tracked", Originals=[cleat], Path=(path, ["Edge1"]), Count=4))

smooth = body("Smooth", V(130, 250, 0))
plate(smooth, "SmoothBlock", 20, 20, 4)
dent3 = feature(smooth, "Pocket", "Recess", Profile=rectangle(sketch(smooth, "RecessSketch", V(0, 0, 4)), 5, 5, 9, 9), Length=2)
inside = [
    f"Face{i + 1}" for i, face in enumerate(dent3.Shape.Faces)
    if 5 - 1e-6 <= face.CenterOfMass.x <= 9 + 1e-6 and 5 - 1e-6 <= face.CenterOfMass.y <= 9 + 1e-6 and face.CenterOfMass.z < 4 - 1e-6
]
measured.append(feature(smooth, "Defeaturing", "Smoothed", Base=(dent3, inside)))


def named(shape, kind, test):
    items = shape.Faces if kind == "Face" else shape.Edges
    return [f"{kind}{i + 1}" for i, item in enumerate(items) if test(item)]


sharpen = body("Sharpen", V(160, 250, 0))
cube = plate(sharpen, "SharpenBlock", 10, 10, 10)
top_front = named(cube.Shape, "Edge", lambda e: abs(e.CenterOfMass.y) < 1e-6 and abs(e.CenterOfMass.z - 10) < 1e-6)
rounded = feature(sharpen, "Fillet", "SharpenRound", Base=(cube, top_front), Radius=2)
measured.append(feature(
    sharpen, "Defeaturing", "Sharpened", Base=(rounded, named(rounded.Shape, "Face", lambda f: f.Surface.TypeId == "Part::GeomCylinder")),
))

chip = body("Chip", V(180, 250, 0))
plate(chip, "ChipBlock", 20, 20, 4)
notch3 = feature(chip, "Pocket", "ChipRecess", Profile=rectangle(sketch(chip, "ChipRecessSketch", V(0, 0, 4)), 5, 5, 9, 9), Length=2)
measured.append(feature(
    chip, "Defeaturing", "Chipped",
    Base=(notch3, named(notch3.Shape, "Face", lambda f: abs(f.CenterOfMass.x - 5) < 1e-6 and f.CenterOfMass.z < 4 - 1e-6)),
))

for made in measured:
    if not made.isValid():
        raise SystemExit(f"{made.Name} did not recompute")
    shape = made.Shape
    box = shape.optimalBoundingBox()
    corners = [round(x, 4) for x in (box.XMin, box.YMin, box.ZMin, box.XMax, box.YMax, box.ZMax)]
    alone, centre = None, None
    if hasattr(made, "AddSubShape") and not made.AddSubShape.isNull():
        moved = made.AddSubShape.copy()
        moved.Placement = made.Placement.multiply(moved.Placement)
        alone = round(moved.Volume, 4)
        c = moved.Solids[0].CenterOfMass if len(moved.Solids) == 1 else None
        centre = None if c is None else [round(x, 4) for x in (c.x, c.y, c.z)]
    print("TRUTH", made.Name, round(shape.Volume, 4), len(shape.Faces), corners, alone, centre, made.Placement)
    if made.Name in exact:
        print("EXACT", made.Name, round(exact[made.Name], 4))

doc.saveAs(os.path.join(here, "PartDesign3.FCStd"))
