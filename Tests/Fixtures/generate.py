# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes Links.FCStd and StandIns.FCStd beside itself, and prints what
# FreeCAD measures of each object, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd generate.py
#
# Nothing here comes from anyone's model.

import os
import sys
import types

import FreeCAD as App
import Part
import Sketcher

V, R, P = App.Vector, App.Rotation, App.Placement
HERE = os.path.dirname(os.path.abspath(__file__))


def told(o, parent=None):
    s = o.Shape.copy()
    if parent:
        s.Placement = parent.Placement.multiply(s.Placement)
    b = s.BoundBox
    box = [round(x, 4) for x in (b.XMin, b.YMin, b.ZMin, b.XMax, b.YMax, b.ZMax)]
    print("TRUTH", o.Document.Name, o.Name, round(s.Volume, 4), len(s.Faces), box)


# A box in a part that stands turned, and three links to the box: one that
# keeps the box's own placement under its own, one that does not, and one
# outside the part, hidden.
d = App.newDocument("Links")
holder = d.addObject("App::Part", "Holder")
holder.Placement = P(V(10, 0, 0), R(V(0, 0, 1), 90))
box = d.addObject("Part::Box", "Box")
box.Length, box.Width, box.Height = 1, 2, 3
box.Placement = P(V(5, 0, 0), R())
holder.addObject(box)
kept = d.addObject("App::Link", "Kept")
kept.LinkedObject, kept.LinkTransform = box, True
kept.LinkPlacement = P(V(0, 10, 0), R(V(0, 0, 1), 90))
holder.addObject(kept)
bare = d.addObject("App::Link", "Bare")
bare.LinkedObject, bare.LinkTransform = box, False
bare.LinkPlacement = P(V(0, 0, 20), R())
holder.addObject(bare)
away = d.addObject("App::Link", "Away")
away.LinkedObject, away.LinkTransform = box, False
away.LinkPlacement = P(V(-30, 0, 0), R())
d.recompute()
away.Visibility = False
d.saveAs(os.path.join(HERE, "Links.FCStd"))
for o, parent in ((box, holder), (kept, holder), (bare, holder), (away, None)):
    told(o, parent)

# Shapes that stand in for features an import does not rebuild.
d = App.newDocument("StandIns")

# A PartDesign body: a pad, 8 by 5 by 2, and a fillet on its four upright
# edges, which names them by number.
body = d.addObject("PartDesign::Body", "Body")
body.Label = "Plate"
sketch = body.newObject("Sketcher::SketchObject", "Sketch")
sketch.Placement = P()
corners = [V(-4, -2.5, 0), V(4, -2.5, 0), V(4, 2.5, 0), V(-4, 2.5, 0)]
for i in range(4):
    sketch.addGeometry(Part.LineSegment(corners[i], corners[(i + 1) % 4]), False)
for i in range(4):
    sketch.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))
pad = body.newObject("PartDesign::Pad", "Pad")
pad.Profile, pad.Length = sketch, 2
d.recompute()
upright = ["Edge%d" % (i + 1) for i, e in enumerate(pad.Shape.Edges)
           if abs(e.Vertexes[0].Z - e.Vertexes[1].Z) > 1]
fillet = body.newObject("PartDesign::Fillet", "Fillet")
fillet.Base, fillet.Radius = (pad, upright), 1
d.recompute()


# Three objects written the way the SheetMetal add-on writes its own: a
# Python feature whose class is in one of its modules, and whose baseObject
# is what it worked on. The add-on is not used; the shapes are boxes. A
# strip, the strip with a wall added, and that laid out flat.
class Step:
    def __init__(self, obj, shape):
        obj.Proxy = self
        self.shape = shape

    def execute(self, obj):
        obj.Shape = self.shape

    def dumps(self):
        return None

    def loads(self, state):
        return None


def step(module, cls, name, shape, base=None):
    home = sys.modules.setdefault(module, types.ModuleType(module))
    made = type(cls, (Step,), {"__module__": module})
    setattr(home, cls, made)
    o = d.addObject("Part::FeaturePython", name)
    o.addProperty("App::PropertyLinkSub", "baseObject")
    if base:
        o.baseObject = (base, ["Face1"])
    made(o, shape)
    return o


strip = Part.makeBox(10, 4, 0.5)
wall = Part.makeBox(0.5, 4, 3, V(9.5, 0, 0.5))
flat = step("SheetMetalBaseCmd", "SMBaseBend", "Strip", strip)
flat.Placement = P(V(0, 20, 0), R(V(0, 0, 1), 90))
bent = step("SheetMetalCmd", "SMBendWall", "Bent", strip.fuse(wall).removeSplitter().transformGeometry(
    flat.Placement.toMatrix()), flat)
laid = step("SheetMetalUnfoldCmd", "SMUnfold", "Unfolded", Part.makeBox(13, 4, 0.5, V(0, 30, 0)), bent)
d.recompute()
flat.Visibility = False
laid.Visibility = False
d.saveAs(os.path.join(HERE, "StandIns.FCStd"))
for o in (pad, fillet, flat, bent, laid):
    told(o)
