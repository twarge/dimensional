# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes PartDesign2.FCStd beside itself and prints what FreeCAD measures of
# each feature, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd partdesign2.py
#
# PartDesign bodies whose features ask more of Dimensional's than
# partdesign.py's do: settings its pad, revolution, hole, chamfer and
# patterns carry. Each TRUTH line is a feature's shape (the body as it
# stands after it: volume, faces, bounding box, in the body), the volume of
# what the feature alone added or took away (its AddSubShape) where it has
# one, and its Placement.
#
# Come across as features:
#
#   Taper     a pad 10 x 6 x 4 whose sides lean out 10 degrees (Flared).
#   Sunk      a block 30 x 26 x 10 (Pan) with a pocket 10 x 6 down 4 from its
#             top whose sides lean out 10 degrees (Dish).
#   Collar    a square of 10 with a round hole of radius 2, padded 4 up at 10
#             degrees and 2 down at 5 (Flange: two sides, each its own taper).
#   Spindle   the same square padded 4 symmetric, its sides leaning in 5
#             degrees (Waist).
#   Lean      a pad 10 x 6 along (1, 0, 1), 4 high (Leaning: a custom
#             direction, its length square to the sketch). The body stands
#             turned a quarter about Z at (0, 40, 0).
#   Rake      a block (Rack) with a pocket along a datum line (Raked: its
#             ReferenceAxis, its length along that line).
#   Tiers     a block 20 x 10 x 4 (Ground), a riser 8 x 10 x 6 on its right
#             (Step), a pad from the block's top up to the riser's top face
#             stopping 1 short (Ledge: up to a face with an offset), a lid 20
#             x 10 x 2 from 10 to 12 (Roof), a pad from 5 below up to the last
#             face (Pillar), one from between the block and the lid up to the
#             first face and 1 into it (Stem: an offset), and a pocket from
#             the top up to the first face (Well).
#   Keep      a block (Lump) and a pocket that keeps what it meets (Kept: its
#             Operation Common).
#
#   Turn      a square 3 on a side, 5 to 8 out from the Z axis, turned a
#             quarter about it (Quarter); the same 90 degrees one way and 30
#             the other (Swung: two sides), 60 and 45 (Arched: the older
#             TwoAngles) and 120 symmetric (Fanned), each in a body of its
#             own.
#   Meet      a plate with walls on it running out from the axis at 60 and
#             120 degrees, and the square turned up to the first face it
#             meets (Met), up to the last (Passed, in Past), the other way
#             up to the first (Backed, in Back, one wall) and up to the near
#             face of the wall at 120 (Faced, in Facing).
#   Hoop      a slab with the square grooved out of it all the way round
#             (Trench), one grooved 90 degrees one way and 30 the other
#             (Notched, in Notch), and one with a slot through it at 60
#             degrees grooved up to the first face (Gouged, in Gouge).
#   Drill     holes 5 deep with a diameter of 4 and the drill's point, at
#             two circles and a point of a sketch on the top of a block 20
#             square and 10 high (Pointed); and in blocks of their own, one 5
#             to the point's tip (Deep, in Spot), one 6 deep with a flat end
#             and a counterbore 7 across and 2 deep (Counterbored, in Bore),
#             one right through with a countersink 8 across at 90 degrees
#             (Countersunk, in Sink), a counterdrill (Counterdrilled, in
#             Counter), one tapered in 10 degrees (Tapering, in Narrow) and
#             one with a cosmetic M6 thread (Threaded, in Cosmetic).
#   Bevel     a block 20 x 10 x 6 whose top edges are chamfered 1 down its
#             sides and 2 in across its top (Beveled: two distances, the
#             first on each edge's lowest-numbered face); and in blocks of
#             their own, an upright edge chamfered the same with
#             FlipDirection (Flipped, in Flip), 1 at 30 degrees (Angled, in
#             Slope), the top edges 1 at 60 degrees (Tilted, in Tilt), the
#             three edges at a corner 1 and 2 (Cornered, in Corner), and the
#             top rim of a disc 1 at 30 degrees (Coned, in Cone).
#   Rim       a block 20 x 10 x 6 filleted 1 by its top face (Rimmed: every
#             edge of the face); in blocks of their own, chamfered 1 by its
#             top face (Crowned, in Crown) and 1 and 2 (Brimmed, in Brim),
#             a block with a round hole through it filleted 0.5 by its top
#             face (Ringed, in Ring: its rim too), and a disc chamfered 1 by
#             its round side (Banded, in Band: both its rims, not the seam).
#   Row       a floor with a knob 2 x 2 x 3 on it, repeated 5, 20 and 10
#             apart along X (Spaced: a LinearPattern's Spacings, -1 for its
#             Offset); in floors of their own, 5 and 15 apart in turn, five
#             of it (Rhythm, in Beat: its SpacingPattern), and turned 10, 30
#             and 50 degrees round Z (Splayed, in Splay).
#   Stack     a floor 10 square with a knob, the whole of it repeated 5
#             apart along X three times (Stacked: TransformMode "Whole
#             shape"); in bodies of their own, four times round Z (Hubbed,
#             in Hub), mirrored in the YZ plane (Twinned, in Twin), twice 20
#             apart, the two apart (Scattered, in Scatter), and mirrored and
#             then repeated along Y (Tiled, in Tile: a MultiTransform).
#   Oval      an ellipse 6 by 2 about (3, 1) turned 30 degrees, its axes and
#             foci shown and its centre dimensioned, padded 2 (Ovoid); and a
#             plate 16 x 12 with an elliptic hole 5 by 3 turned 20 degrees,
#             written with its normal down, padded 2 (Eyed, in Eye).
#
# Stand as the shapes FreeCAD stored:
#
#   Shape     a pad up to a shape (Shaped).
#   Bridge    a pad 1 up whose second side goes down to the first face
#             (Bridged).
#   Skew      a pad tapered along a direction of its own (Skewed).
#   Float     a pad that starts 2 off its sketch's plane (Floating).
#   LeanOn    the square turned up to the far face of a wall, which does not
#             hold the axis (Leaned).
#   Double    the square turned 30 degrees one way and up to the first face
#             the other (Doubled).
#   Late      the square turned a quarter from 20 degrees round (Delayed).
#   Both      the square turned both ways up to the first face (Spread).
#   Keeper    a hole that keeps what it meets (Cored: its Operation Common).
#   Wedge     a pad of a right triangle 20 by 10 whose two sharp upright edges
#             are chamfered 1 at 30 degrees (Wedged): the faces meet at two
#             angles, and springrep's chamfer at an angle takes one edge.
import math
import os

import FreeCAD as App
import Part
import Sketcher

V, R, P = App.Vector, App.Rotation, App.Placement
here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("PartDesign2")


def sketch(body, name, at=V(0, 0, 0), rotation=R()):
    made = body.newObject("Sketcher::SketchObject", name)
    made.MapMode = "Deactivated"
    made.Placement = P(at, rotation)
    return made


def rectangle(made, x0, y0, x1, y1):
    corners = [V(x0, y0, 0), V(x1, y0, 0), V(x1, y1, 0), V(x0, y1, 0)]
    first = len(made.Geometry)
    for i in range(4):
        made.addGeometry(Part.LineSegment(corners[i], corners[(i + 1) % 4]), False)
    for i in range(4):
        made.addConstraint(Sketcher.Constraint("Coincident", first + i, 2, first + (i + 1) % 4, 1))
    return made


def circle(made, x, y, r):
    made.addGeometry(Part.Circle(V(x, y, 0), V(0, 0, 1), r), False)
    return made


def feature(body, kind, name, **settings):
    made = body.newObject(f"PartDesign::{kind}", name)
    for key, value in settings.items():
        setattr(made, key, value)
    doc.recompute()
    return made


def pad(body, name, profile, length, **settings):
    return feature(body, "Pad", name, Profile=profile, Length=length, **settings)


def faces(shape, wanted):
    return [f"Face{i + 1}" for i, face in enumerate(shape.Faces) if wanted(face)]


def level(z, up):
    """Flat faces at height z, looking up (1) or down (-1)."""
    return lambda f: abs(f.CenterOfMass.z - z) < 1e-9 and abs(f.normalAt(0, 0).z - up) < 1e-9


def body(name, at=V(0, 0, 0), rotation=R()):
    made = doc.addObject("PartDesign::Body", name)
    made.Placement = P(at, rotation)
    return made


measured = []

# Pads and pockets: tapers, sides, directions, extents and offsets.
taper = body("Taper")
measured.append(pad(taper, "Flared", rectangle(sketch(taper, "FlaredSketch"), 0, 0, 10, 6), 4, TaperAngle=10))

sunk = body("Sunk", V(20, 0, 0))
pad(sunk, "Pan", rectangle(sketch(sunk, "PanSketch"), -10, -10, 20, 16), 10)
measured.append(feature(
    sunk, "Pocket", "Dish", Profile=rectangle(sketch(sunk, "DishSketch", V(0, 0, 10)), 0, 0, 10, 6), Length=4,
    TaperAngle=10,
))

collar = body("Collar", V(60, 0, 0))
measured.append(pad(
    collar, "Flange", circle(rectangle(sketch(collar, "FlangeSketch"), 0, 0, 10, 10), 5, 5, 2), 4,
    SideType="Two sides", Length2=2, TaperAngle=10, TaperAngle2=5,
))

spindle = body("Spindle", V(80, 0, 0))
measured.append(pad(
    spindle, "Waist", rectangle(sketch(spindle, "WaistSketch"), 0, 0, 10, 10), 4, SideType="Symmetric", TaperAngle=-5,
))

lean = body("Lean", V(0, 40, 0), R(V(0, 0, 1), 90))
measured.append(pad(
    lean, "Leaning", rectangle(sketch(lean, "LeaningSketch"), 0, 0, 10, 6), 4, UseCustomVector=True,
    Direction=V(1, 0, 1),
))

rake = body("Rake", V(30, 40, 0))
pad(rake, "Rack", rectangle(sketch(rake, "RackSketch"), -5, -5, 25, 15), 10)
line = rake.newObject("PartDesign::Line", "Tine")
line.MapMode = "Deactivated"
line.Placement = P(V(0, 0, 0), R(V(0, 1, 0), 30))
measured.append(feature(
    rake, "Pocket", "Raked", Profile=rectangle(sketch(rake, "RakedSketch", V(0, 0, 10)), 2, 2, 8, 8), Length=5,
    ReferenceAxis=(line, [""]), AlongSketchNormal=False,
))

tiers = body("Tiers", V(0, 80, 0))
pad(tiers, "Ground", rectangle(sketch(tiers, "GroundSketch"), 0, 0, 20, 10), 4)
step = pad(tiers, "Step", rectangle(sketch(tiers, "StepSketch", V(0, 0, 4)), 12, 0, 20, 10), 6)
measured.append(pad(
    tiers, "Ledge", rectangle(sketch(tiers, "LedgeSketch", V(0, 0, 4)), 7, 6, 10, 9), 1, Type="UpToFace",
    UpToFace=(step, faces(step.Shape, level(10, 1))), Offset=1,
))
pad(tiers, "Roof", rectangle(sketch(tiers, "RoofSketch", V(0, 0, 10)), 0, 0, 20, 10), 2)
measured.append(pad(tiers, "Pillar", rectangle(sketch(tiers, "PillarSketch", V(0, 0, -5)), 2, 2, 5, 5), 1, Type="UpToLast"))
measured.append(pad(
    tiers, "Stem", rectangle(sketch(tiers, "StemSketch", V(0, 0, 6)), 6, 2, 9, 5), 1, Type="UpToFirst", Offset=1,
))
measured.append(feature(
    tiers, "Pocket", "Well", Profile=rectangle(sketch(tiers, "WellSketch", V(0, 0, 12)), 2, 6, 5, 9), Type="UpToFirst",
))

keep = body("Keep", V(30, 80, 0))
pad(keep, "Lump", rectangle(sketch(keep, "LumpSketch"), -10, -10, 20, 16), 10)
measured.append(feature(
    keep, "Pocket", "Kept", Profile=rectangle(sketch(keep, "KeptSketch", V(0, 0, 10)), 0, 0, 10, 6), Length=4,
    Operation="Common",
))

shape = body("Shape", V(0, 120, 0))
ground = pad(shape, "Floor", rectangle(sketch(shape, "FloorSketch"), 0, 0, 20, 10), 4)
roof = pad(shape, "Ceiling", rectangle(sketch(shape, "CeilingSketch", V(0, 0, 10)), 0, 0, 20, 10), 2)
measured.append(pad(
    shape, "Shaped", rectangle(sketch(shape, "ShapedSketch", V(0, 0, 6)), 2, 2, 8, 8), 1, Type="UpToShape",
    UpToShape=[(roof, faces(roof.Shape, level(10, -1)))],
))

bridge = body("Bridge", V(30, 120, 0))
pad(bridge, "Deck", rectangle(sketch(bridge, "DeckSketch"), 0, 0, 20, 10), 4)
measured.append(pad(
    bridge, "Bridged", rectangle(sketch(bridge, "BridgedSketch", V(0, 0, 6)), 2, 2, 8, 8), 1, SideType="Two sides",
    Type2="UpToFirst",
))

skew = body("Skew", V(60, 120, 0))
measured.append(pad(
    skew, "Skewed", rectangle(sketch(skew, "SkewedSketch"), 0, 0, 10, 6), 4, TaperAngle=10, UseCustomVector=True,
    Direction=V(1, 0, 1),
))

drift = body("Float", V(80, 120, 0))
measured.append(pad(
    drift, "Floating", rectangle(sketch(drift, "FloatingSketch"), 0, 0, 10, 6), 4, StartType="Offset", StartOffset=2,
))

# Revolutions and grooves: second angles, through all, up to a face. A
# square 3 on a side, 5 to 8 out from the Z axis, turned about it.
def square(body, name, at=V(0, 0, 0), low=0):
    return rectangle(sketch(body, name, at, R(V(1, 0, 0), 90)), 5, low, 8, low + 3)


def revolution(body, name, profile, kind="Revolution", **settings):
    return feature(body, kind, name, Profile=profile, ReferenceAxis=(profile, ["V_Axis"]), **settings)


def walled(body, angles, thick=1):
    """A plate 20 square about the axis, with walls 3 high on it running out
    from the axis at each of `angles` degrees."""
    made = pad(body, body.Name + "Plate", rectangle(sketch(body, body.Name + "PlateSketch"), -10, -10, 10, 10), thick)
    for a in angles:
        made = pad(
            body, f"{body.Name}Wall{a}",
            rectangle(sketch(body, f"{body.Name}Wall{a}Sketch", V(0, 0, thick), R(V(0, 0, 1), a)), 2, 0, 12, 2), 3,
        )
    return made


def through_axis(a, side=-1):
    """The flat face of a wall at a degrees that holds the axis (side -1), or
    its far side (1)."""
    n = V(-math.sin(math.radians(a)), math.cos(math.radians(a)), 0) * side
    return lambda f: f.Surface.TypeId == "Part::GeomPlane" and abs(f.normalAt(0, 0).dot(n) - 1) < 1e-9


turn = body("Turn", V(0, 160, 0))
measured.append(revolution(turn, "Quarter", square(turn, "QuarterSketch"), Angle=90))

swing = body("Swing", V(30, 160, 0))
measured.append(revolution(swing, "Swung", square(swing, "SwungSketch"), Angle=90, SideType="Two sides", Angle2=30))

arch = body("Arch", V(60, 160, 0))
measured.append(revolution(arch, "Arched", square(arch, "ArchedSketch"), Angle=60, Type=4, Angle2=45))

fan = body("Fan", V(90, 160, 0))
measured.append(revolution(fan, "Fanned", square(fan, "FannedSketch"), Angle=120, SideType="Symmetric"))

meet = body("Meet", V(0, 200, 0))
walled(meet, [60, 120])
measured.append(revolution(meet, "Met", square(meet, "MetSketch", V(0, 0, 1)), Type="UpToFirst"))

past = body("Past", V(30, 200, 0))
walled(past, [60, 120])
measured.append(revolution(past, "Passed", square(past, "PassedSketch", V(0, 0, 1)), Type="UpToLast"))

back = body("Back", V(60, 200, 0))
walled(back, [60])
measured.append(revolution(back, "Backed", square(back, "BackedSketch", V(0, 0, 1)), Type="UpToFirst", Reversed=True))

facing = body("Facing", V(90, 200, 0))
wall = walled(facing, [60, 120])
measured.append(revolution(
    facing, "Faced", square(facing, "FacedSketch", V(0, 0, 1)), Type="UpToFace",
    UpToFace=(wall, faces(wall.Shape, through_axis(120))),
))

hoop = body("Hoop", V(0, 240, 0))
pad(hoop, "Disc", rectangle(sketch(hoop, "DiscSketch"), -10, -10, 10, 10), 5)
measured.append(revolution(hoop, "Trench", square(hoop, "TrenchSketch", low=1), kind="Groove", Type="ThroughAll"))

notch = body("Notch", V(30, 240, 0))
pad(notch, "Block", rectangle(sketch(notch, "BlockSketch"), -10, -10, 10, 10), 5)
measured.append(revolution(
    notch, "Notched", square(notch, "NotchedSketch", low=1), kind="Groove", Angle=90, SideType="Two sides", Angle2=30,
))

gouge = body("Gouge", V(60, 240, 0))
pad(gouge, "Slab", rectangle(sketch(gouge, "SlabSketch"), -10, -10, 10, 10), 5)
feature(
    gouge, "Pocket", "Slot", Profile=rectangle(sketch(gouge, "SlotSketch", V(0, 0, 5), R(V(0, 0, 1), 60)), 2, 0, 12, 2),
    Type="ThroughAll",
)
measured.append(revolution(gouge, "Gouged", square(gouge, "GougedSketch", low=1), kind="Groove", Type="UpToFirst"))

# Holes, each drilled 5 deep with a diameter of 4 into the top of a block 20
# square and 10 high about the body's origin, unless said otherwise.
def drilled(name, at, marks=((0, 0),), points=(), **settings):
    made = body(name, at)
    pad(made, name + "Block", rectangle(sketch(made, name + "BlockSketch"), -10, -10, 10, 10), 10)
    marked = sketch(made, name + "Marks", V(0, 0, 10))
    for x, y in marks:
        circle(marked, x, y, 1)
    for x, y in points:
        marked.addGeometry(Part.Point(V(x, y, 0)), False)
    called = settings.pop("Name")
    # A thread's size sets the diameter.
    ordered = {"Depth": 5} if "ThreadSize" in settings else {"Diameter": 4, "Depth": 5}
    ordered.update(settings)
    return feature(made, "Hole", called, Profile=marked, **ordered)


measured.append(drilled("Drill", V(0, 320, 0), marks=((-5, -5), (5, -5)), points=((0, 5),), Name="Pointed"))
measured.append(drilled("Spot", V(30, 320, 0), Name="Deep", DrillForDepth=True))
measured.append(drilled(
    "Bore", V(60, 320, 0), Name="Counterbored", Depth=6, DrillPoint="Flat", HoleCutType="Counterbore",
    HoleCutDiameter=7, HoleCutDepth=2,
))
measured.append(drilled(
    "Sink", V(90, 320, 0), Name="Countersunk", DepthType="ThroughAll", HoleCutType="Countersink", HoleCutDiameter=8,
    HoleCutCountersinkAngle=90,
))
measured.append(drilled(
    "Counter", V(0, 360, 0), Name="Counterdrilled", Depth=6, HoleCutType="Counterdrill", HoleCutDiameter=7,
    HoleCutDepth=2, HoleCutCountersinkAngle=90,
))
measured.append(drilled("Narrow", V(30, 360, 0), Name="Tapering", Tapered=True, TaperedAngle=80))
measured.append(drilled(
    "Cosmetic", V(60, 360, 0), Name="Threaded", Threaded=True, ThreadType="ISOMetricProfile", ThreadSize="M6x1.0",
))

# Chamfers of a block 20 x 10 x 6 from the body's origin, unless said
# otherwise: of the edges along its top, of the upright edge at (20, 10),
# and of the three edges that meet at its corner (20, 10, 6).
def polygon(made, points):
    first = len(made.Geometry)
    for i, (x, y) in enumerate(points):
        a, b = V(x, y, 0), V(*points[(i + 1) % len(points)], 0)
        made.addGeometry(Part.LineSegment(a, b), False)
    for i in range(len(points)):
        made.addConstraint(Sketcher.Constraint("Coincident", first + i, 2, first + (i + 1) % len(points), 1))
    return made


def edges(shape, wanted):
    return [f"Edge{i + 1}" for i, edge in enumerate(shape.Edges) if wanted(edge.BoundBox)]


def top(b):
    return abs(b.ZMin - 6) < 1e-9 and abs(b.ZMax - 6) < 1e-9


def upright(x, y):
    return lambda b: abs(b.XMin - x) < 1e-9 and abs(b.YMin - y) < 1e-9 and b.ZLength > 1


def corner(b):
    return abs(b.XMax - 20) < 1e-9 and abs(b.YMax - 10) < 1e-9 and abs(b.ZMax - 6) < 1e-9


def chamfered(name, at, wanted, points=((0, 0), (20, 0), (20, 10), (0, 10)), **settings):
    made = body(name, at)
    block = pad(made, name + "Block", polygon(sketch(made, name + "BlockSketch"), points), 6)
    called = settings.pop("Name")
    return feature(made, "Chamfer", called, Base=(block, edges(block.Shape, wanted)), **settings)


measured.append(chamfered("Bevel", V(0, 440, 0), top, Name="Beveled", ChamferType="Two distances", Size=1, Size2=2))
measured.append(chamfered(
    "Flip", V(30, 440, 0), upright(20, 10), Name="Flipped", ChamferType="Two distances", Size=1, Size2=2,
    FlipDirection=True,
))
measured.append(chamfered(
    "Slope", V(60, 440, 0), upright(20, 10), Name="Angled", ChamferType="Distance and Angle", Size=1, Angle=30,
))
measured.append(chamfered(
    "Tilt", V(90, 440, 0), top, Name="Tilted", ChamferType="Distance and Angle", Size=1, Angle=60,
))
measured.append(chamfered("Corner", V(0, 480, 0), corner, Name="Cornered", ChamferType="Two distances", Size=1, Size2=2))
cone = body("Cone", V(30, 480, 0))
disc = pad(cone, "ConeDisc", circle(sketch(cone, "ConeDiscSketch"), 0, 0, 5), 6)
measured.append(feature(
    cone, "Chamfer", "Coned", Base=(disc, edges(disc.Shape, top)), ChamferType="Distance and Angle", Size=1, Angle=30,
))

# Fillets and chamfers by a face, which take every edge of it: the top of a
# block 20 x 10 x 6, unless said otherwise.
def by_face(name, at, kind, holed=False, **settings):
    made = body(name, at)
    outline = polygon(sketch(made, name + "BlockSketch"), ((0, 0), (20, 0), (20, 10), (0, 10)))
    if holed:
        circle(outline, 10, 5, 2)
    block = pad(made, name + "Block", outline, 6)
    called = settings.pop("Name")
    return feature(made, kind, called, Base=(block, faces(block.Shape, level(6, 1))), **settings)


measured.append(by_face("Rim", V(0, 520, 0), "Fillet", Name="Rimmed", Radius=1))
measured.append(by_face("Crown", V(30, 520, 0), "Chamfer", Name="Crowned", Size=1))
measured.append(by_face("Brim", V(60, 520, 0), "Chamfer", Name="Brimmed", ChamferType="Two distances", Size=1, Size2=2))
measured.append(by_face("Ring", V(90, 520, 0), "Fillet", holed=True, Name="Ringed", Radius=0.5))
band = body("Band", V(0, 560, 0))
drum = pad(band, "BandDrum", circle(sketch(band, "BandDrumSketch"), 0, 0, 5), 6)
measured.append(feature(
    band, "Chamfer", "Banded", Base=(drum, faces(drum.Shape, lambda f: f.Surface.TypeId == "Part::GeomCylinder")), Size=1,
))

# Patterns of a knob 2 x 2 x 3 on a floor 2 thick: spaced unevenly, and of
# the whole solid.
def knobbed(name, at, floor=(-5, 0, 60, 10), knob=(0, 0)):
    made = body(name, at)
    outline = rectangle(sketch(made, name + "FloorSketch"), *floor)
    pad(made, name + "Floor", outline, 2)
    top = rectangle(sketch(made, name + "KnobSketch", V(0, 0, 2)), knob[0], knob[1], knob[0] + 2, knob[1] + 2)
    return made, outline, pad(made, name + "Knob", top, 3)


def patterned(made, kind, name, **settings):
    return feature(made, kind, name, **settings)


row, row_floor, row_knob = knobbed("Row", V(0, 600, 0))
measured.append(patterned(
    row, "LinearPattern", "Spaced", Originals=[row_knob], Direction=(row_floor, ["H_Axis"]), Mode="Spacing",
    Occurrences=4, Offset=10, Spacings=[5, 20, -1],
))
beat, beat_floor, beat_knob = knobbed("Beat", V(80, 600, 0))
measured.append(patterned(
    beat, "LinearPattern", "Rhythm", Originals=[beat_knob], Direction=(beat_floor, ["H_Axis"]), Mode="Spacing",
    Occurrences=5, Offset=10, SpacingPattern=[5, 15],
))
splay, splay_floor, splay_knob = knobbed("Splay", V(180, 600, 0), floor=(-30, -30, 30, 30), knob=(19, -1))
measured.append(patterned(
    splay, "PolarPattern", "Splayed", Originals=[splay_knob], Axis=(splay_floor, ["N_Axis"]), Mode="Spacing",
    Occurrences=4, Offset=30, Spacings=[10, -1, 50],
))
square_floor = (0, 0, 10, 10)
stack, stack_floor, _ = knobbed("Stack", V(0, 640, 0), floor=square_floor, knob=(1, 1))
measured.append(patterned(
    stack, "LinearPattern", "Stacked", TransformMode="Whole shape", Direction=(stack_floor, ["H_Axis"]),
    Mode="Spacing", Occurrences=3, Offset=5,
))
hub, hub_floor, _ = knobbed("Hub", V(50, 640, 0), floor=square_floor, knob=(1, 1))
measured.append(patterned(
    hub, "PolarPattern", "Hubbed", TransformMode="Whole shape", Axis=(hub_floor, ["N_Axis"]), Occurrences=4,
))
twin, twin_floor, _ = knobbed("Twin", V(100, 640, 0), floor=square_floor, knob=(1, 1))
measured.append(patterned(
    twin, "Mirrored", "Twinned", TransformMode="Whole shape", MirrorPlane=(twin_floor, ["V_Axis"]),
))
scatter, scatter_floor, _ = knobbed("Scatter", V(150, 640, 0), floor=square_floor, knob=(1, 1))
measured.append(patterned(
    scatter, "LinearPattern", "Scattered", TransformMode="Whole shape", Direction=(scatter_floor, ["H_Axis"]),
    Mode="Spacing", Occurrences=2, Offset=20,
))
tile, tile_floor, _ = knobbed("Tile", V(0, 680, 0), floor=square_floor, knob=(1, 1))
tiled = tile.newObject("PartDesign::MultiTransform", "Tiled")
tiled.TransformMode = "Whole shape"
tile_across = tile.newObject("PartDesign::Mirrored", "TileAcross")
tile_across.MirrorPlane = (tile_floor, ["V_Axis"])
tile_along = tile.newObject("PartDesign::LinearPattern", "TileAlong")
tile_along.Direction = (tile_floor, ["V_Axis"])
tile_along.Mode = "Spacing"
tile_along.Occurrences = 2
tile_along.Offset = 5
tiled.Transformations = [tile_across, tile_along]
doc.recompute()
measured.append(tiled)

# Ellipses in sketches: one turned 30 degrees with its axes and foci shown
# and its centre dimensioned, padded; and a plate with an elliptic hole
# whose normal is -Z, which FreeCAD measures its turn from another way.
oval = body("Oval", V(0, 720, 0))
oval_sketch = sketch(oval, "OvalSketch")
oval_curve = Part.Ellipse(V(3, 1, 0), 6, 2)
oval_curve.rotate(P(V(3, 1, 0), R(V(0, 0, 1), 30)))
oval_sketch.addGeometry(oval_curve, False)
oval_sketch.exposeInternalGeometry(0)
oval_sketch.addConstraint(Sketcher.Constraint("DistanceX", -1, 1, 0, 3, 3))
oval_sketch.addConstraint(Sketcher.Constraint("DistanceY", -1, 1, 0, 3, 1))
measured.append(pad(oval, "Ovoid", oval_sketch, 2))
eye = body("Eye", V(30, 720, 0))
eye_sketch = rectangle(sketch(eye, "EyeSketch"), -8, -6, 8, 6)
eye_curve = Part.Ellipse(V(0, 0, 0), 5, 3)
eye_curve.rotate(P(V(0, 0, 0), R(V(1, 0, 0), 180)))
eye_curve.rotate(P(V(0, 0, 0), R(V(0, 0, 1), 20)))
eye_sketch.addGeometry(eye_curve, False)
measured.append(pad(eye, "Eyed", eye_sketch, 2))

# Revolutions that stand in.
lean_on = body("LeanOn", V(0, 280, 0))
wall = walled(lean_on, [60])
measured.append(revolution(
    lean_on, "Leaned", square(lean_on, "LeanedSketch", V(0, 0, 1)), Type="UpToFace", Reversed=True,
    UpToFace=(wall, faces(wall.Shape, through_axis(60, 1))),
))

double = body("Double", V(30, 280, 0))
walled(double, [60])
measured.append(revolution(
    double, "Doubled", square(double, "DoubledSketch", V(0, 0, 1)), Angle=30, SideType="Two sides", Type2="UpToFirst",
))

late = body("Late", V(60, 280, 0))
measured.append(revolution(late, "Delayed", square(late, "DelayedSketch"), Angle=90, StartType="Offset", StartOffset=20))

both = body("Both", V(90, 280, 0))
walled(both, [60, 300])
measured.append(revolution(
    both, "Spread", square(both, "SpreadSketch", V(0, 0, 1)), Type="UpToFirst", SideType="Symmetric",
))

# Holes that stand in.
measured.append(drilled("Keeper", V(0, 400, 0), Name="Cored", Operation="Common"))

# Chamfers that stand in.
measured.append(chamfered(
    "Wedge", V(60, 480, 0), lambda b: upright(20, 0)(b) or upright(0, 10)(b), points=((0, 0), (20, 0), (0, 10)),
    Name="Wedged", ChamferType="Distance and Angle", Size=1, Angle=30,
))

for made in measured:
    if not made.isValid():
        raise SystemExit(f"{made.Name} did not recompute")
    shape = made.Shape
    box = shape.optimalBoundingBox()
    corners = [round(x, 4) for x in (box.XMin, box.YMin, box.ZMin, box.XMax, box.YMax, box.ZMax)]
    alone = made.AddSubShape.Volume if hasattr(made, "AddSubShape") and not made.AddSubShape.isNull() else None
    print("TRUTH", made.Name, round(shape.Volume, 4), len(shape.Faces), corners,
          None if alone is None else round(alone, 4), made.Placement)

doc.saveAs(os.path.join(here, "PartDesign2.FCStd"))
