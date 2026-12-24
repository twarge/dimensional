# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes Blends.FCStd beside itself and prints what FreeCAD measures of it:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd blends.py
#
# Five bodies, for importing PartDesign's fillets and chamfers:
#
#   Block   a pad 8 x 5 x 2, its four upright edges rounded 1 (Fillet), a
#           boss 2 x 2 x 1 padded on top of that (Boss), and the boss's four
#           top edges chamfered 0.25 (Chamfer): a blend that later features
#           build on, and one on what was built on it.
#   Post    a round pad, radius 3 and 4 high, its top edge rounded 0.5
#           (PostFillet): one closed edge, which starts wherever round the
#           circle each kernel likes.
#   Wedge   a pad 6 x 4 x 3 with one edge chamfered 1 by 0.5 (Uneven): two
#           distances, the first on the edge's lower-numbered face.
#   Turned  a pad 6 x 4, 3 deep, of a sketch on the XZ plane (Beam), its four
#           edges along its depth rounded 0.75 (Eased). The pad takes the
#           sketch's placement, turned a quarter about X, and the fillet the
#           pad's: the shapes FreeCAD stores for them are placed by it.
#   Creased a plate 20 x 20 x 5 (Plate) with a pocket through it (Sink) whose
#           two walls that meet at one corner bulge out as cubic B-splines,
#           its rim along them rounded 0.2 with the corner left sharp (Rim),
#           and then the corner rounded 0.5 (Corner): up the crease between
#           the walls and on between the rim's rounds, where they cross behind
#           the corner. springrep first made that corner in 2.2.1; the import
#           says its two creases with their sides in different orders, which
#           springrep's blend by name refuses, so the bridge then rounds the
#           edges the names meet at.
import os

import FreeCAD as App
import Part
import Sketcher

here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("Blends")


def rectangle(sketch, x0, y0, x1, y1):
    corners = [App.Vector(x0, y0, 0), App.Vector(x1, y0, 0), App.Vector(x1, y1, 0), App.Vector(x0, y1, 0)]
    for i in range(4):
        sketch.addGeometry(Part.LineSegment(corners[i], corners[(i + 1) % 4]), False)
    for i in range(4):
        sketch.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))


def sketch_on(body, name, z=0.0):
    sketch = body.newObject("Sketcher::SketchObject", name)
    sketch.AttachmentSupport = (body.Origin.OriginFeatures[3], [""])
    sketch.MapMode = "FlatFace"
    sketch.AttachmentOffset = App.Placement(App.Vector(0, 0, z), App.Rotation())
    return sketch


def pad(body, name, sketch, length):
    made = body.newObject("PartDesign::Pad", name)
    made.Profile = sketch
    made.Length = length
    doc.recompute()
    return made


def edges(feature, wanted):
    return [f"Edge{i + 1}" for i, edge in enumerate(feature.Shape.Edges) if wanted(edge)]


def upright(edge):
    a, b = edge.Vertexes[0].Point, edge.Vertexes[-1].Point
    return len(edge.Vertexes) == 2 and abs(a.x - b.x) < 1e-9 and abs(a.y - b.y) < 1e-9


def level_at(z):
    return lambda edge: all(abs(v.Point.z - z) < 1e-9 for v in edge.Vertexes)


block = doc.addObject("PartDesign::Body", "Block")
sketch = sketch_on(block, "Sketch")
rectangle(sketch, 0, 0, 8, 5)
base = pad(block, "Pad", sketch, 2)
fillet = block.newObject("PartDesign::Fillet", "Fillet")
fillet.Base = (base, edges(base, upright))
fillet.Radius = 1
doc.recompute()
top = sketch_on(block, "TopSketch", 2)
rectangle(top, 3, 1.5, 5, 3.5)
boss = pad(block, "Boss", top, 1)
chamfer = block.newObject("PartDesign::Chamfer", "Chamfer")
chamfer.Base = (boss, edges(boss, level_at(3)))
chamfer.Size = 0.25
doc.recompute()

post = doc.addObject("PartDesign::Body", "Post")
post.Placement = App.Placement(App.Vector(20, 0, 0), App.Rotation())
circle = sketch_on(post, "Circle")
circle.addGeometry(Part.Circle(App.Vector(0, 0, 0), App.Vector(0, 0, 1), 3), False)
shaft = pad(post, "Shaft", circle, 4)
round_top = post.newObject("PartDesign::Fillet", "PostFillet")
round_top.Base = (shaft, edges(shaft, level_at(4)))
round_top.Radius = 0.5
doc.recompute()

wedge = doc.addObject("PartDesign::Body", "Wedge")
wedge.Placement = App.Placement(App.Vector(0, 20, 0), App.Rotation())
outline = sketch_on(wedge, "Outline")
rectangle(outline, 0, 0, 6, 4)
slab = pad(wedge, "Slab", outline, 3)
uneven = wedge.newObject("PartDesign::Chamfer", "Uneven")
uneven.Base = (slab, edges(slab, upright)[:1])
uneven.ChamferType = "Two distances"
uneven.Size = 1
uneven.Size2 = 0.5
doc.recompute()

turned = doc.addObject("PartDesign::Body", "Turned")
turned.Placement = App.Placement(App.Vector(20, 20, 0), App.Rotation())
side = turned.newObject("Sketcher::SketchObject", "Side")
side.AttachmentSupport = (turned.Origin.OriginFeatures[4], [""])
side.MapMode = "FlatFace"
rectangle(side, 0, 0, 6, 4)
beam = pad(turned, "Beam", side, 3)


def along_y(edge):
    a, b = edge.Vertexes[0].Point, edge.Vertexes[-1].Point
    return len(edge.Vertexes) == 2 and abs(a.x - b.x) < 1e-9 and abs(a.z - b.z) < 1e-9


eased = turned.newObject("PartDesign::Fillet", "Eased")
eased.Base = (beam, edges(beam, along_y))
eased.Radius = 0.75
doc.recompute()
creased = doc.addObject("PartDesign::Body", "Creased")
creased.Placement = App.Placement(App.Vector(40, 0, 0), App.Rotation())
plan = sketch_on(creased, "Plan")
rectangle(plan, 0, 0, 20, 20)
plate = pad(creased, "Plate", plan, 5)
hollow = sketch_on(creased, "Hollow", 5)
third = 10.0 / 3.0


def cubic(sketch, poles):
    curve = Part.BSplineCurve()
    curve.buildFromPolesMultsKnots([App.Vector(x, y, 0) for x, y in poles], [4, 4], [0.0, 1.0], False, 3)
    return sketch.addGeometry(curve, False)


hollow.addGeometry(Part.LineSegment(App.Vector(5, 5, 0), App.Vector(15, 5, 0)), False)
cubic(hollow, [(15, 5), (15.4, 5 + third), (15.4, 15 - third), (15, 15)])
cubic(hollow, [(15, 15), (15 - third, 15.2), (5 + third, 15.2), (5, 15)])
hollow.addGeometry(Part.LineSegment(App.Vector(5, 15, 0), App.Vector(5, 5, 0)), False)
for i in range(4):
    hollow.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))
sink = creased.newObject("PartDesign::Pocket", "Sink")
sink.Profile = hollow
sink.Type = "ThroughAll"
doc.recompute()


def curved_rim(edge):
    return level_at(5)(edge) and edge.Curve.TypeId == "Part::GeomBSplineCurve"


rim = creased.newObject("PartDesign::Fillet", "Rim")
rim.Base = (sink, edges(sink, curved_rim))
rim.Radius = 0.2
doc.recompute()


def creases(shape):
    """Edges between two curved faces that meet at an angle: the walls' own crease at the
    corner, and those the rim's rounds make with each other and with the walls behind it."""
    picked = []
    for i, edge in enumerate(shape.Edges):
        faces = shape.ancestorsOfType(edge, Part.Face)
        if len(faces) != 2 or any(f.Surface.TypeId == "Part::GeomPlane" for f in faces):
            continue
        mid = edge.valueAt(0.5 * (edge.FirstParameter + edge.LastParameter))
        n = [f.normalAt(*f.Surface.parameter(mid)) for f in faces]
        if n[0].cross(n[1]).Length > 1e-3:
            picked.append(f"Edge{i + 1}")
    return picked


corner = creased.newObject("PartDesign::Fillet", "Corner")
corner.Base = (rim, creases(rim.Shape))
corner.Radius = 0.5
doc.recompute()

print(f"Side is on {side.AttachmentSupport[0][0].Role}, placed {side.Placement}; Beam {beam.Placement}; Eased {eased.Placement}")

for thing in [base, fillet, boss, chamfer, shaft, round_top, slab, uneven, beam, eased, plate, sink, rim, corner]:
    shape = thing.Shape
    box = shape.BoundBox
    print(
        f"{thing.Name}: {shape.Volume:.4f} mm3, {len(shape.Faces)} faces, "
        f"[{box.XMin:.3f} {box.YMin:.3f} {box.ZMin:.3f}]..[{box.XMax:.3f} {box.YMax:.3f} {box.ZMax:.3f}]"
    )
    if hasattr(thing, "Base"):
        print(f"  on {thing.Base[0].Name}: {' '.join(thing.Base[1])}")
        for sub in thing.Base[1]:
            edge = thing.Base[0].Shape.getElement(sub)
            mid = edge.valueAt(0.5 * (edge.FirstParameter + edge.LastParameter))
            print(f"    {sub} middle [{mid.x:.3f} {mid.y:.3f} {mid.z:.3f}]")

doc.saveAs(os.path.join(here, "Blends.FCStd"))
