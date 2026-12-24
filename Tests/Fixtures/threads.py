# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes Threads.FCStd beside itself and prints what FreeCAD measures of
# each hole, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd threads.py
#
# PartDesign holes with threads, each drilled flat into the top of a block 20
# square and 12 high about its body's origin. FreeCAD saves a modeled thread's
# faces several times over, some 60 KB a turn, so the two that are modeled
# (ModelThread) are a few turns each, and what a cosmetic thread can say as
# well is said by one. Each TRUTH line is the hole's shape (volume, faces,
# bounding box, in the body), its Diameter, ThreadClass and ThreadDepth.
#
#   Left      M6x1.0 of class 6H, left-handed, modeled, threaded 3 of the
#             hole's 4 (ThreadDepthType Dimension).
#   Inch      1/4-20 UNC of class 2B, modeled, as deep as the hole, 4.
#   Runout    M6x1.0 of FreeCAD's own class, 4G, cosmetic, tapped as deep as
#             a tap reaches in a hole 10 deep (Tapped (DIN76)).
import os

import FreeCAD as App
import Part
import Sketcher

V, R, P = App.Vector, App.Rotation, App.Placement
here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("Threads")


def sketch(body, name, at=V(0, 0, 0)):
    made = body.newObject("Sketcher::SketchObject", name)
    made.MapMode = "Deactivated"
    made.Placement = P(at, R())
    return made


def block(body, name):
    made = sketch(body, name + "Sketch")
    corners = [V(-10, -10, 0), V(10, -10, 0), V(10, 10, 0), V(-10, 10, 0)]
    for i in range(4):
        made.addGeometry(Part.LineSegment(corners[i], corners[(i + 1) % 4]), False)
    for i in range(4):
        made.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))
    pad = body.newObject("PartDesign::Pad", name)
    pad.Profile = made
    pad.Length = 12
    doc.recompute()


def tapped(name, at, size, thread_type="ISOMetricProfile", **settings):
    body = doc.addObject("PartDesign::Body", name + "Body")
    body.Placement = P(at, R())
    block(body, name + "Block")
    marks = sketch(body, name + "Marks", V(0, 0, 12))
    marks.addGeometry(Part.Circle(V(0, 0, 0), V(0, 0, 1), 1), False)
    hole = body.newObject("PartDesign::Hole", settings.pop("Name"))
    hole.Profile = marks
    hole.Threaded = True
    hole.ThreadType = thread_type
    hole.ThreadSize = size
    ordered = {"Depth": 4, "DrillPoint": "Flat"}
    ordered.update(settings)
    for key, value in ordered.items():
        setattr(hole, key, value)
    doc.recompute()
    return hole


measured = [
    tapped("Left", V(0, 0, 0), "M6x1.0", Name="Left", ModelThread=True, ThreadClass="6H", ThreadDirection="Left",
           ThreadDepthType="Dimension", ThreadDepth=3),
    tapped("Inch", V(30, 0, 0), "1/4", thread_type="UNC", Name="Inch", ModelThread=True, ThreadClass="2B"),
    tapped("Runout", V(60, 0, 0), "M6x1.0", Name="Runout", Depth=10, ThreadDepthType="Tapped (DIN76)"),
]

for made in measured:
    if not made.isValid():
        raise SystemExit(f"{made.Name} did not recompute")
    shape = made.Shape
    box = shape.optimalBoundingBox()
    corners = [round(x, 4) for x in (box.XMin, box.YMin, box.ZMin, box.XMax, box.YMax, box.ZMax)]
    print("TRUTH", made.Name, round(shape.Volume, 4), len(shape.Faces), corners,
          round(made.Diameter.Value, 4), made.ThreadClass, round(made.ThreadDepth.Value, 4))

doc.saveAs(os.path.join(here, "Threads.FCStd"))
