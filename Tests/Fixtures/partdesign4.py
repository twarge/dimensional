# Writes PartDesign4.FCStd: pads and pockets whose sides and start say more
# than a length, as FreeCAD's SideType, Type2 and StartType have them. Run
# with FreeCAD's Python:
#
#   freecadcmd partdesign4.py
#
# It prints what FreeCAD measures of each feature in its body (volume, faces
# and extent) and of what it added or took away by itself, which is what the
# import is held to.
#
#   Stack     two slabs 20 x 10, from 0 to 2 (Low) and from 4 to 5 (Mid), and
#             pads of a square 6 on a side drawn at 8, each 1 up: its second
#             side down to the first face (Rested), to the last (Dropped), to
#             the top of the lower slab (Reached: UpToFace2), and to the
#             first face stopping 1 short of it (Short: Offset2).
#   Bore      a block 20 x 10 x 10 (Billet) and pockets drawn at 6, each 2
#             down: its second side up through the block (Drilled: Type2
#             ThroughAll), and up to the first face (Opened).
#   Twin      a slab from 0 to 4 (Bed) and a lid from 10 to 12 (Cover), and a
#             pad drawn at 7.5 up to the lid's underside and as far the other
#             way (Mirrored: Symmetric with UpToFace); and one drawn at 8 up
#             to the first face and as far down (Echoed: Symmetric with
#             UpToFirst).
#   Start     a block 20 x 10 x 10 (Slab) and a pocket drawn on its top that
#             starts 2 in and goes 3 on (Inner: StartType Offset); a pad
#             drawn on the ground that starts 1 behind it (Behind: a negative
#             StartOffset).
#   Perch     a block 20 x 10 x 4 (Base), a pad drawn on the ground that
#             starts at the block's top (Perched: StartType Reference), and a
#             pocket drawn 20 up that starts 1 beneath the block's top and
#             goes 2 on (Sunken: a reference and an offset).
#   Shelf     a datum plane 6 up (Level) and a pad drawn on the ground that
#             starts at it (Shelved).
#   Drape     a slab 20 x 10 x 4 with a riser 4 high on its right half, and a
#             pad drawn 12 up, astride the riser's edge, that goes down up to
#             the shape of the body (Draped: Type UpToShape with no faces
#             named), so that its foot lies on the slab and on the riser.
#             (A pocket up to the shape of its own body FreeCAD 26.3 does not
#             make: "Solids are not Processed".)
#   Ledge     a datum plane 9 up (Brink) and a pad drawn on the ground up to
#             it (Raised: UpToFace of a datum plane); and one 3 beneath
#             (Floor) that the second side of a pad 2 up goes down to
#             (Spanned: UpToFace2 of a datum plane).
#   Lean      a slab from 0 to 4 and a lid from 10 to 12, and a pad drawn on
#             the slab that runs along (1, 0, 2) up to the first face (Leant),
#             and one up to the lid's underside along the same way (Tipped).
import os

import FreeCAD as App
import Part
import Sketcher

V, R, P = App.Vector, App.Rotation, App.Placement
here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("PartDesign4")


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


def feature(body, kind, name, **settings):
    made = body.newObject(f"PartDesign::{kind}", name)
    for key, value in settings.items():
        setattr(made, key, value)
    doc.recompute()
    return made


def pad(body, name, profile, length, **settings):
    return feature(body, "Pad", name, Profile=profile, Length=length, **settings)


def pocket(body, name, profile, length, **settings):
    return feature(body, "Pocket", name, Profile=profile, Length=length, **settings)


def faces(shape, wanted):
    return [f"Face{i + 1}" for i, face in enumerate(shape.Faces) if wanted(face)]


def level(z, up):
    """Flat faces at height z, looking up (1) or down (-1)."""
    return lambda f: abs(f.CenterOfMass.z - z) < 1e-9 and abs(f.normalAt(0, 0).z - up) < 1e-9


def body(name, at=V(0, 0, 0), rotation=R()):
    made = doc.addObject("PartDesign::Body", name)
    made.Placement = P(at, rotation)
    return made


def square(body, name, z, x=2):
    return rectangle(sketch(body, name, V(0, 0, z)), x, 2, x + 6, 8)


measured = []


def stack(name, at):
    made = body(name, at)
    pad(made, name + "Low", rectangle(sketch(made, name + "LowSketch"), 0, 0, 20, 10), 2)
    mid = pad(made, name + "Mid", rectangle(sketch(made, name + "MidSketch", V(0, 0, 4)), 0, 0, 20, 10), 1)
    return made, mid


# A second side with an extent of its own.
rest, _ = stack("Rest", V(0, 0, 0))
measured.append(pad(rest, "Rested", square(rest, "RestedSketch", 8), 1, SideType="Two sides", Type2="UpToFirst"))

drop, _ = stack("Drop", V(30, 0, 0))
measured.append(pad(drop, "Dropped", square(drop, "DroppedSketch", 8), 1, SideType="Two sides", Type2="UpToLast"))

reach, mid = stack("Reach", V(60, 0, 0))
measured.append(pad(
    reach, "Reached", square(reach, "ReachedSketch", 8), 1, SideType="Two sides", Type2="UpToFace",
    UpToFace2=(mid, faces(mid.Shape, level(2, 1))),
))

short, _ = stack("Shy", V(90, 0, 0))
measured.append(pad(
    short, "Short", square(short, "ShortSketch", 8), 1, SideType="Two sides", Type2="UpToFirst", Offset2=1,
))

bore = body("Bore", V(0, 30, 0))
pad(bore, "Billet", rectangle(sketch(bore, "BilletSketch"), 0, 0, 20, 10), 10)
measured.append(pocket(bore, "Drilled", square(bore, "DrilledSketch", 6), 2, SideType="Two sides", Type2="ThroughAll"))

vent = body("Vent", V(30, 30, 0))
pad(vent, "Ingot", rectangle(sketch(vent, "IngotSketch"), 0, 0, 20, 10), 10)
measured.append(pocket(vent, "Opened", square(vent, "OpenedSketch", 6), 2, SideType="Two sides", Type2="UpToFirst"))


# Symmetric up to a face: as far the other way.
def lidded(name, at):
    made = body(name, at)
    pad(made, name + "Bed", rectangle(sketch(made, name + "BedSketch"), 0, 0, 20, 10), 4)
    lid = pad(made, name + "Cover", rectangle(sketch(made, name + "CoverSketch", V(0, 0, 10)), 0, 0, 20, 10), 2)
    return made, lid


twin, lid = lidded("Twin", V(0, 60, 0))
measured.append(pad(
    twin, "Mirrored", square(twin, "MirroredSketch", 7.5), 1, Type="UpToFace", SideType="Symmetric",
    UpToFace=(lid, faces(lid.Shape, level(10, -1))),
))

echo, _ = lidded("Echo", V(30, 60, 0))
measured.append(pad(echo, "Echoed", square(echo, "EchoedSketch", 8), 1, Type="UpToFirst", SideType="Symmetric"))

# Where it starts: an offset, and a reference.
start = body("Start", V(0, 90, 0))
pad(start, "Slab", rectangle(sketch(start, "SlabSketch"), 0, 0, 20, 10), 10)
measured.append(pocket(start, "Inner", square(start, "InnerSketch", 10), 3, StartType="Offset", StartOffset=2))

back = body("Back", V(30, 90, 0))
measured.append(pad(back, "Behind", square(back, "BehindSketch", 0), 4, StartType="Offset", StartOffset=-1))

perch = body("Perch", V(0, 120, 0))
base = pad(perch, "Base", rectangle(sketch(perch, "BaseSketch"), 0, 0, 20, 10), 4)
measured.append(pad(
    perch, "Perched", square(perch, "PerchedSketch", 0), 3, StartType="Reference",
    StartReference=(base, faces(base.Shape, level(4, 1))),
))

sink = body("Sink", V(30, 120, 0))
plinth = pad(sink, "Plinth", rectangle(sketch(sink, "PlinthSketch"), 0, 0, 20, 10), 4)
measured.append(pocket(
    sink, "Sunken", square(sink, "SunkenSketch", 20), 2, StartType="Reference",
    StartReference=(plinth, faces(plinth.Shape, level(4, 1))), StartOffset=1,
))

shelf = body("Shelf", V(60, 120, 0))
plane = shelf.newObject("PartDesign::Plane", "Level")
plane.MapMode = "Deactivated"
plane.Placement = P(V(0, 0, 6), R())
doc.recompute()
measured.append(pad(
    shelf, "Shelved", square(shelf, "ShelvedSketch", 0), 2, StartType="Reference", StartReference=(plane, [""]),
))


# Up to the shape of the body itself, whatever faces are there.
def stepped(name, at):
    made = body(name, at)
    pad(made, name + "Floor", rectangle(sketch(made, name + "FloorSketch"), 0, 0, 20, 10), 4)
    pad(made, name + "Riser", rectangle(sketch(made, name + "RiserSketch", V(0, 0, 4)), 10, 0, 20, 10), 4)
    return made


drape = stepped("Drape", V(0, 150, 0))
measured.append(pad(
    drape, "Draped", rectangle(sketch(drape, "DrapedSketch", V(0, 0, 12)), 6, 2, 14, 8), 1, Type="UpToShape",
    Reversed=True,
))

# Up to a datum plane, which is no face of anything.
def datum(made, name, z):
    plane = made.newObject("PartDesign::Plane", name)
    plane.MapMode = "Deactivated"
    plane.Placement = P(V(0, 0, z), R())
    doc.recompute()
    return plane


ledge = body("Ledge", V(60, 150, 0))
measured.append(pad(
    ledge, "Raised", square(ledge, "RaisedSketch", 0), 1, Type="UpToFace", UpToFace=(datum(ledge, "Brink", 9), [""]),
))

span = body("Span", V(90, 150, 0))
measured.append(pad(
    span, "Spanned", square(span, "SpannedSketch", 0), 2, SideType="Two sides", Type2="UpToFace",
    UpToFace2=(datum(span, "Floor", -3), [""]),
))

# Up to a face along a direction of its own.
lean, _ = lidded("Lean", V(0, 180, 0))
measured.append(pad(
    lean, "Leant", square(lean, "LeantSketch", 4), 1, Type="UpToFirst", UseCustomVector=True, Direction=V(1, 0, 2),
))

tip, cover = lidded("Tip", V(30, 180, 0))
measured.append(pad(
    tip, "Tipped", square(tip, "TippedSketch", 4), 1, Type="UpToFace", UseCustomVector=True, Direction=V(1, 0, 2),
    UpToFace=(cover, faces(cover.Shape, level(10, -1))),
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

doc.saveAs(os.path.join(here, "PartDesign4.FCStd"))
