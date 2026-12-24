# Writes PolarAxes.FCStd: polar patterns whose axis is an edge of the solid
# rather than a line of a sketch or of the origin. (FreeCAD 26.3 takes no
# face for a PolarPattern's axis: "Axis reference must be an edge".) Run with
# FreeCAD's Python:
#
#   freecadcmd polaraxes.py
#
# It prints what FreeCAD measures of each pattern in its body (volume, faces
# and extent) and where the body is centred, which is what the import is
# held to.
#
#   Round     a plate 80 square and 5 thick, a hub of radius 6 standing 8 on
#             it at (10, 5), and a peg of radius 2 standing 4 at (25, 5),
#             turned four times about the circle round the hub's foot
#             (AboutFoot).
#   Rim       the same, the peg turned three times over 90° about the
#             circle round the hub's top (AboutRim): which way it turns
#             counts.
#   Corner    the same, the peg turned once by 20° about the plate's upright
#             edge at (40, 40), reversed (AboutCorner).
import os

import FreeCAD as App
import Part
import Sketcher

V, R, P = App.Vector, App.Rotation, App.Placement
here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("PolarAxes")


def sketch(body, name, z=0):
    made = body.newObject("Sketcher::SketchObject", name)
    made.MapMode = "Deactivated"
    made.Placement = P(V(0, 0, z), R())
    return made


def rectangle(made, x0, y0, x1, y1):
    corners = [V(x0, y0, 0), V(x1, y0, 0), V(x1, y1, 0), V(x0, y1, 0)]
    for i in range(4):
        made.addGeometry(Part.LineSegment(corners[i], corners[(i + 1) % 4]), False)
    for i in range(4):
        made.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))
    return made


def circle(made, x, y, r):
    made.addGeometry(Part.Circle(V(x, y, 0), V(0, 0, 1), r), False)
    return made


def pad(body, name, profile, length):
    made = body.newObject("PartDesign::Pad", name)
    made.Profile = profile
    made.Length = length
    doc.recompute()
    return made


def hubbed(name, at):
    body = doc.addObject("PartDesign::Body", name)
    body.Placement = P(at, R())
    plate = pad(body, name + "Plate", rectangle(sketch(body, name + "PlateSketch"), -40, -40, 40, 40), 5)
    hub = pad(body, name + "Hub", circle(sketch(body, name + "HubSketch", 5), 10, 5, 6), 8)
    peg = pad(body, name + "Peg", circle(sketch(body, name + "PegSketch", 5), 25, 5, 2), 4)
    return body, plate, hub, peg


def first(elements, prefix, wanted):
    for i, element in enumerate(elements):
        if wanted(element):
            return f"{prefix}{i + 1}"
    raise SystemExit(f"no {prefix} wanted")


def polar(body, name, peg, axis, occurrences, angle, reversed=False):
    made = body.newObject("PartDesign::PolarPattern", name)
    made.Originals = [peg]
    made.Axis = axis
    made.Occurrences = occurrences
    made.Angle = angle
    made.Reversed = reversed
    doc.recompute()
    return made


measured = []

body, plate, hub, peg = hubbed("Round", V(0, 0, 0))
foot = first(hub.Shape.Edges, "Edge", lambda e: e.Curve.TypeId == "Part::GeomCircle"
             and abs(e.Curve.Radius - 6) < 1e-9 and abs(e.Curve.Location.z - 5) < 1e-9)
measured.append(polar(body, "AboutFoot", peg, (hub, [foot]), 4, 360))

body, plate, hub, peg = hubbed("Rim", V(100, 0, 0))
rim = first(hub.Shape.Edges, "Edge", lambda e: e.Curve.TypeId == "Part::GeomCircle"
            and abs(e.Curve.Radius - 6) < 1e-9 and abs(e.Curve.Location.z - 13) < 1e-9)
measured.append(polar(body, "AboutRim", peg, (hub, [rim]), 3, 90))

body, plate, hub, peg = hubbed("Corner", V(200, 0, 0))
corner = first(plate.Shape.Edges, "Edge", lambda e: e.Curve.TypeId == "Part::GeomLine"
               and all(abs(v.X - 40) < 1e-9 and abs(v.Y - 40) < 1e-9 for v in e.Vertexes))
measured.append(polar(body, "AboutCorner", peg, (plate, [corner]), 2, 20, reversed=True))

for made in measured:
    if not made.isValid():
        raise SystemExit(f"{made.Name} did not recompute")
    shape = made.Shape
    box = shape.optimalBoundingBox()
    corners = [round(x, 4) for x in (box.XMin, box.YMin, box.ZMin, box.XMax, box.YMax, box.ZMax)]
    solids = shape.Solids
    if len(solids) != 1:
        raise SystemExit(f"{made.Name} is {len(solids)} solids")
    centre = [round(x, 4) for x in solids[0].CenterOfMass]
    print("TRUTH", made.Name, made.Axis[1], round(shape.Volume, 4), len(shape.Faces), corners, centre)

doc.saveAs(os.path.join(here, "PolarAxes.FCStd"))
