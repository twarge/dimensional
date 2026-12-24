# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes PartDesign.FCStd beside itself and prints what FreeCAD measures of
# each feature, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd partdesign.py
#
# PartDesign bodies, each made with features Dimensional has a counterpart
# for. Each TRUTH line is a feature's shape (the body as it stands after it:
# volume, faces, bounding box, in the body) and then the volume of what the
# feature alone added or took away (its AddSubShape), where it has one.
#
# Come across as features:
#
#   Steps     a block 20 x 10 x 4 (Block) with a riser 8 x 10 x 6 on its
#             right (Riser), a pad from the block's top up to the riser's
#             top face (Reach, up to a face), and a pocket from the riser's
#             top down to the block's (Sink, up to a face).
#   Cup       a pad 10 x 6 x 4 hollowed inward to a wall of 1, open at the
#             top (Hollow: a Thickness whose join is Arc, which inward round
#             a box is no different from Intersection).
#   Jacket    the same pad thickened outward by 1, open at the top, joined
#             by Intersection (Sleeve).
#   Taper     a pad 10 x 6 x 4 whose sides are drafted 5 degrees about its
#             bottom face (Drafted), narrowing upward.
#   Flare     the same, drafted 4 degrees about the XY plane, pulled along
#             the Z axis and reversed (Flared), widening upward.
#   Frustum   a loft from a square of 10 to one of 4, 8 above it (Rise).
#   Funnel    a block 20 x 20 x 10 (Pot), and a ruled loft cut down from a
#             square of 12 at its top through one of 6 to one of 8 at the
#             bottom of the cut (Scoop).
#   Kit       a box 12 x 10 x 4 (Brick), a cylinder stood on it (Post), a
#             sphere taken out of its top (Dimple), a cone on it (Spire), a
#             torus taken out of its bottom (Groove), a hexagonal prism on it
#             (Hex), a box cut along its bottom edge (Rebate) and a cylinder
#             drilled through it (Bore). The body stands at (0, 60, 0),
#             turned a quarter about Z.
#   Hub       a block 10 x 10 x 4 (Plate), with the body Spoke, a round pad
#             standing through it, joined (Joined, a Boolean Fuse), and the
#             body Drill, a square bar, cut out of that (Bored, a Cut). The
#             three bodies stand in different places.
#   Grid      a plate 30 x 20 x 2 (Slab) and a boss on it (Stud), repeated
#             in a datum plane across its middle and then three times along
#             Y (Studs: a MultiTransform of Mirrored and LinearPattern).
#   Wheel     a disc (Disc) and a peg on it (Peg), repeated twice along X
#             and the two then four times round Z (Pegs: a MultiTransform of
#             LinearPattern and PolarPattern).
#   Swell     a boss repeated twice along X, the copy half as large again
#             about its own centre (Grown, a MultiTransform of LinearPattern
#             and Scaled).
#   Based     a body whose base feature is a Part box outside it (Brick2,
#             standing turned at (0, 120, 0)), the body itself standing 20
#             up, so that the box is 20 down in it, with a pad on the box
#             (Nub).
#
# Stand as the shapes FreeCAD stored, for want of a counterpart:
#
#   Lid       a pad up to a datum plane (Rise2), which is not a face.
#   Rind      the pad thickened outward, joined by Arc (Peel): its wall is
#             rounded at every edge, and one here is sharp.
#   Bowl      a loft through three squares closed back on itself (Ring).
#   Half      a half cylinder (Halved, its Angle 180).
import math
import os

import FreeCAD as App
import Part
import Sketcher

V, R, P = App.Vector, App.Rotation, App.Placement
here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("PartDesign")


def sketch(body, name, at=V(0, 0, 0), rotation=R()):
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
    return made


def square(made, half, x=0, y=0):
    return rectangle(made, x - half, y - half, x + half, y + half)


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


def upright(face):
    return abs(face.normalAt(0, 0).z) < 1e-9


def body(name, at=V(0, 0, 0), rotation=R()):
    made = doc.addObject("PartDesign::Body", name)
    made.Placement = P(at, rotation)
    return made


measured = []

# Steps: up to a face, padded and pocketed.
steps = body("Steps")
block = pad(steps, "Block", rectangle(sketch(steps, "BlockSketch"), 0, 0, 20, 10), 4)
riser = pad(steps, "Riser", rectangle(sketch(steps, "RiserSketch", V(0, 0, 4)), 12, 0, 20, 10), 6)
up = pad(
    steps, "Reach", rectangle(sketch(steps, "ReachSketch", V(0, 0, 4)), 2, 2, 8, 8), 1,
    UpToFace=(riser, faces(riser.Shape, level(10, 1))), Type="UpToFace",
)
sink = feature(
    steps, "Pocket", "Sink", Profile=rectangle(sketch(steps, "SinkSketch", V(0, 0, 10)), 14, 2, 18, 8),
    UpToFace=(up, faces(up.Shape, level(4, 1))), Type="UpToFace",
)
measured += [up, sink]

# Lid: up to a datum plane, which stands in.
lid = body("Lid", V(0, -30, 0))
base = pad(lid, "Base", rectangle(sketch(lid, "BaseSketch"), 0, 0, 10, 10), 2)
ceiling = lid.newObject("PartDesign::Plane", "Ceiling")
ceiling.MapMode = "Deactivated"
ceiling.Placement = P(V(0, 0, 7), R())
peg = sketch(lid, "PegSketch", V(0, 0, 2))
peg.addGeometry(Part.Circle(V(5, 5, 0), V(0, 0, 1), 2), False)
rise = pad(lid, "Rise2", peg, 1, UpToFace=(ceiling, [""]), Type="UpToFace")
measured.append(rise)


# Cup, Jacket and Rind: thicknesses.
for name, at, reversed, join, label in [
    ("Cup", V(30, 0, 0), True, "Arc", "Hollow"),
    ("Jacket", V(45, 0, 0), False, "Intersection", "Sleeve"),
    ("Rind", V(60, 0, 0), False, "Arc", "Peel"),
]:
    made = body(name, at)
    cup = pad(made, name + "Pad", rectangle(sketch(made, name + "Sketch"), 0, 0, 10, 6), 4)
    measured.append(feature(
        made, "Thickness", label, Base=(cup, faces(cup.Shape, level(4, 1))), Value=1, Reversed=reversed, Join=join
    ))

# Taper and Flare: drafts.
taper = body("Taper", V(30, 20, 0))
block = pad(taper, "TaperPad", rectangle(sketch(taper, "TaperSketch"), 0, 0, 10, 6), 4)
measured.append(feature(
    taper, "Draft", "Drafted", Base=(block, faces(block.Shape, upright)), Angle=5,
    NeutralPlane=(block, faces(block.Shape, level(0, -1))),
))
flare = body("Flare", V(45, 20, 0))
block = pad(flare, "FlarePad", rectangle(sketch(flare, "FlareSketch"), 0, 0, 10, 6), 4)
origin = flare.Origin.OriginFeatures
measured.append(feature(
    flare, "Draft", "Flared", Base=(block, faces(block.Shape, upright)), Angle=4,
    NeutralPlane=(origin[3], [""]), PullDirection=(origin[2], [""]), Reversed=True,
))

# Lofts.
frustum = body("Frustum", V(0, 30, 0))
bottom = square(sketch(frustum, "Bottom"), 5)
top = square(sketch(frustum, "Top", V(0, 0, 8)), 2)
measured.append(feature(frustum, "AdditiveLoft", "Rise", Profile=bottom, Sections=[top]))

funnel = body("Funnel", V(30, 40, 0))
pot = pad(funnel, "Pot", square(sketch(funnel, "PotSketch"), 10), 10)
mouth = square(sketch(funnel, "Mouth", V(0, 0, 10)), 6)
throat = square(sketch(funnel, "Throat", V(0, 0, 6)), 3)
floor = square(sketch(funnel, "Floor", V(0, 0, 2)), 4)
measured.append(feature(funnel, "SubtractiveLoft", "Scoop", Profile=mouth, Sections=[throat, floor], Ruled=True))

bowl = body("Bowl", V(60, 40, 0))
rings = [square(sketch(bowl, f"Ring{i}", V(0, 0, 4 * i)), half) for i, half in enumerate([4, 2, 3])]
measured.append(feature(bowl, "AdditiveLoft", "Ring", Profile=rings[0], Sections=rings[1:], Closed=True))


# Kit: primitives, joined to and cut from a box.
def primitive(made, kind, name, at, rotation=R(), **settings):
    placed = feature(made, kind, name, **settings)
    placed.MapMode = "Deactivated"
    placed.Placement = P(at, rotation)
    doc.recompute()
    return placed


kit = body("Kit", V(0, 60, 0), R(V(0, 0, 1), 90))
measured += [
    primitive(kit, "AdditiveBox", "Brick", V(0, 0, 0), Length=12, Width=10, Height=4),
    primitive(kit, "AdditiveCylinder", "Post", V(6, 5, 4), Radius=2, Height=3),
    primitive(kit, "SubtractiveSphere", "Dimple", V(2.5, 2.5, 4), Radius=1.5),
    primitive(kit, "AdditiveCone", "Spire", V(9.5, 7.5, 4), Radius1=1.5, Radius2=0.5, Height=2),
    primitive(kit, "SubtractiveTorus", "Groove", V(6, 5, 0), Radius1=3, Radius2=0.5),
    primitive(kit, "AdditivePrism", "Hex", V(2.5, 7.5, 4), Polygon=6, Circumradius=1.5, Height=2),
    primitive(kit, "SubtractiveBox", "Rebate", V(10.5, 0, 0), Length=1.5, Width=10, Height=1),
    primitive(kit, "SubtractiveCylinder", "Bore", V(9.5, 2.5, 0), Radius=0.8, Height=4),
]

half = body("Half", V(60, 60, 0))
measured.append(primitive(half, "AdditiveCylinder", "Halved", V(0, 0, 0), Radius=3, Height=2, Angle=180))

# Hub: other bodies joined to it and cut from it.
hub = body("Hub", V(30, 80, 0), R(V(0, 0, 1), 30))
plate = pad(hub, "Plate", rectangle(sketch(hub, "PlateSketch"), 0, 0, 10, 10), 4)
spoke = body("Spoke", V(35, 82, -3))
rod = sketch(spoke, "RodSketch")
rod.addGeometry(Part.Circle(V(2, 2, 0), V(0, 0, 1), 1.5), False)
pad(spoke, "Rod", rod, 10)
drill = body("Drill", V(30, 80, -1), R(V(0, 0, 1), 30))
pad(drill, "Bar", rectangle(sketch(drill, "BarSketch"), 6, 6, 8, 8), 6)
for name, kind, tool in [("Joined", "Fuse", spoke), ("Bored", "Cut", drill)]:
    made = hub.newObject("PartDesign::Boolean", name)
    made.Type = kind
    made.addObject(tool)
    doc.recompute()
    measured.append(made)

# Grid and Wheel: transformations, one after another.
grid = body("Grid", V(0, 100, 0))
slab = pad(grid, "Slab", rectangle(sketch(grid, "SlabSketch"), 0, 0, 30, 20), 2)
stud = pad(grid, "Stud", rectangle(sketch(grid, "StudSketch", V(0, 0, 2)), 2, 2, 4, 4), 1)
middle = grid.newObject("PartDesign::Plane", "Middle")
middle.MapMode = "Deactivated"
middle.Placement = P(V(15, 0, 0), R(V(0, 1, 0), 90))
studs = grid.newObject("PartDesign::MultiTransform", "Studs")
studs.Originals = [stud]
across = grid.newObject("PartDesign::Mirrored", "Across")
across.MirrorPlane = (middle, [""])
along = grid.newObject("PartDesign::LinearPattern", "Along")
along.Direction = (grid.Origin.OriginFeatures[1], [""])
along.Length = 12
along.Occurrences = 3
studs.Transformations = [across, along]
doc.recompute()
measured.append(studs)

wheel = body("Wheel", V(50, 100, 0))
disc = wheel.newObject("Sketcher::SketchObject", "DiscSketch")
disc.MapMode = "Deactivated"
disc.addGeometry(Part.Circle(V(0, 0, 0), V(0, 0, 1), 10), False)
pad(wheel, "Disc", disc, 2)
knob = sketch(wheel, "PegSketch", V(0, 0, 2))
knob.addGeometry(Part.Circle(V(4, 0, 0), V(0, 0, 1), 0.5), False)
peg = pad(wheel, "Peg", knob, 1)
pegs = wheel.newObject("PartDesign::MultiTransform", "Pegs")
pegs.Originals = [peg]
out = wheel.newObject("PartDesign::LinearPattern", "Out")
out.Direction = (wheel.Origin.OriginFeatures[0], [""])
out.Length = 3
out.Occurrences = 2
round_ = wheel.newObject("PartDesign::PolarPattern", "Round")
round_.Axis = (wheel.Origin.OriginFeatures[2], [""])
round_.Occurrences = 4
pegs.Transformations = [out, round_]
doc.recompute()
measured.append(pegs)

swell = body("Swell", V(80, 100, 0))
pad(swell, "Ground", rectangle(sketch(swell, "GroundSketch"), 0, 0, 20, 10), 2)
bump = pad(swell, "Bump", rectangle(sketch(swell, "BumpSketch", V(0, 0, 2)), 2, 2, 4, 4), 1)
grown = swell.newObject("PartDesign::MultiTransform", "Grown")
grown.Originals = [bump]
step = swell.newObject("PartDesign::LinearPattern", "Step")
step.Direction = (swell.Origin.OriginFeatures[0], [""])
step.Length = 8
step.Occurrences = 2
scaled = swell.newObject("PartDesign::Scaled", "Scale")
scaled.Factor = 1.5
scaled.Occurrences = 2
grown.Transformations = [step, scaled]
doc.recompute()
measured.append(grown)

# Based: a body whose base feature is a box outside it.
brick = doc.addObject("Part::Box", "Brick2")
brick.Length, brick.Width, brick.Height = 6, 4, 2
brick.Placement = P(V(0, 120, 0), R(V(0, 0, 1), 10))
based = body("Based", V(0, 0, 20))
based.BaseFeature = brick
doc.recompute()
start = next(o for o in based.Group if o.TypeId == "PartDesign::FeatureBase")
nub = pad(based, "Nub", rectangle(sketch(based, "NubSketch", V(0, 120, -18)), 1, 1, 2, 2), 1)
measured += [start, nub]

for made in measured:
    if not made.isValid():
        raise SystemExit(f"{made.Name} did not recompute")
    shape = made.Shape
    box = shape.optimalBoundingBox()
    corners = [round(x, 4) for x in (box.XMin, box.YMin, box.ZMin, box.XMax, box.YMax, box.ZMax)]
    alone = made.AddSubShape.Volume if hasattr(made, "AddSubShape") and not made.AddSubShape.isNull() else None
    print("TRUTH", made.Name, round(shape.Volume, 4), len(shape.Faces), corners,
          None if alone is None else round(alone, 4), made.Placement)

doc.saveAs(os.path.join(here, "PartDesign.FCStd"))
