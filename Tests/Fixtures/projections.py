# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes Projections.FCStd beside itself, with FreeCAD's Python, and prints
# what FreeCAD measures of each feature:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd projections.py
#
# A PartDesign body: a block 30 x 20, 10 high (Base, padded as Block), and
# on its top a sketch (Top) that takes three things of the block as
# external geometry:
#
#   the block's top right edge, x = 30, which a 4 x 4 square's right side
#       is held on;
#   the block's top back edge, y = 20, which the square's top is 6 below;
#   the block's top front left corner, which a construction line runs to
#       from the square's bottom left corner.
#
# The square is padded 3 up (Boss). When the block grows longer, the square
# goes with its right edge: that is what the import must keep.
import os

import FreeCAD as App
import Part
import Sketcher

here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("Projections")
body = doc.addObject("PartDesign::Body", "Body")

base = body.newObject("Sketcher::SketchObject", "Base")
base.AttachmentSupport = [(doc.getObject("XY_Plane"), "")]
base.MapMode = "FlatFace"
corners = [App.Vector(0, 0, 0), App.Vector(30, 0, 0), App.Vector(30, 20, 0), App.Vector(0, 20, 0)]
for i in range(4):
    base.addGeometry(Part.LineSegment(corners[i], corners[(i + 1) % 4]))
for i in range(4):
    base.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))
base.addConstraint(Sketcher.Constraint("Horizontal", 0))
base.addConstraint(Sketcher.Constraint("Horizontal", 2))
base.addConstraint(Sketcher.Constraint("Vertical", 1))
base.addConstraint(Sketcher.Constraint("Vertical", 3))
base.addConstraint(Sketcher.Constraint("Coincident", 0, 1, -1, 1))
base.addConstraint(Sketcher.Constraint("DistanceX", 0, 1, 0, 2, 30))
base.addConstraint(Sketcher.Constraint("DistanceY", 1, 1, 1, 2, 20))
doc.recompute()

block = body.newObject("PartDesign::Pad", "Block")
block.Profile = base
block.Length = 10
doc.recompute()


def edge_named(test):
    for index, edge in enumerate(block.Shape.Edges):
        if test(edge):
            return f"Edge{index + 1}"
    raise RuntimeError("no such edge")


def vertex_named(point):
    for index, vertex in enumerate(block.Shape.Vertexes):
        if vertex.Point.distanceToPoint(point) < 1e-9:
            return f"Vertex{index + 1}"
    raise RuntimeError("no such vertex")


def lies(edge, a, b):
    ends = [v.Point for v in edge.Vertexes]
    return len(ends) == 2 and {tuple(round(c, 6) for c in p) for p in ends} == {a, b}


top_face = None
for index, face in enumerate(block.Shape.Faces):
    if abs(face.CenterOfMass.z - 10) < 1e-9 and abs(face.normalAt(0, 0).z - 1) < 1e-9:
        top_face = f"Face{index + 1}"
right = edge_named(lambda e: lies(e, (30, 0, 10), (30, 20, 10)))
back = edge_named(lambda e: lies(e, (0, 20, 10), (30, 20, 10)))
corner = vertex_named(App.Vector(0, 0, 10))
print("top", top_face, "right", right, "back", back, "corner", corner)

top = body.newObject("Sketcher::SketchObject", "Top")
top.AttachmentSupport = [(block, top_face)]
top.MapMode = "FlatFace"
doc.recompute()
top.addExternal("Block", right)   # -3
top.addExternal("Block", back)    # -4
top.addExternal("Block", corner)  # -5
square = [App.Vector(22, 10, 0), App.Vector(26, 10, 0), App.Vector(26, 14, 0), App.Vector(22, 14, 0)]
for i in range(4):
    top.addGeometry(Part.LineSegment(square[i], square[(i + 1) % 4]))
for i in range(4):
    top.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))
top.addConstraint(Sketcher.Constraint("Horizontal", 0))
top.addConstraint(Sketcher.Constraint("Horizontal", 2))
top.addConstraint(Sketcher.Constraint("Vertical", 3))
# The right side on the block's right edge, the top 6 below its back edge.
top.addConstraint(Sketcher.Constraint("PointOnObject", 1, 1, -3))
top.addConstraint(Sketcher.Constraint("PointOnObject", 1, 2, -3))
top.addConstraint(Sketcher.Constraint("DistanceX", 0, 1, 0, 2, 4))
top.addConstraint(Sketcher.Constraint("DistanceY", 3, 2, 3, 1, 4))
top.addConstraint(Sketcher.Constraint("DistanceY", 2, 1, -4, 1, 6))
# A construction line from the block's corner to the square.
line = top.addGeometry(Part.LineSegment(App.Vector(0, 0, 0), App.Vector(26, 10, 0)), True)
top.addConstraint(Sketcher.Constraint("Coincident", line, 1, -5, 1))
top.addConstraint(Sketcher.Constraint("Coincident", line, 2, 0, 1))
doc.recompute()

boss = body.newObject("PartDesign::Pad", "Boss")
boss.Profile = top
boss.Length = 3
doc.recompute()

for o in (block, top, boss):
    print(o.Name, "valid" if o.isValid() else "INVALID", round(o.Shape.Volume, 6) if hasattr(o.Shape, "Volume") else "")
print("square", [tuple(round(c, 6) for c in g.StartPoint) for g in top.Geometry[:4]])
print("boss box", boss.Shape.BoundBox)

doc.saveAs(os.path.join(here, "Projections.FCStd"))
