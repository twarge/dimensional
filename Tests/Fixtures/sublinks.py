# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes SubLinks.FCStd beside itself, and prints what FreeCAD measures of
# each object, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd sublinks.py
#
# Links that name their target by a path into a part, as FreeCAD writes
# a link dragged from inside an assembly: the link shows the thing at the
# end of the path, not the whole part it starts from. Nothing here comes
# from anyone's model.

import os

import FreeCAD as App

V, R, P = App.Vector, App.Rotation, App.Placement
HERE = os.path.dirname(os.path.abspath(__file__))


def told(o):
    s = o.Shape
    b = s.BoundBox
    box = [round(x, 4) for x in (b.XMin, b.YMin, b.ZMin, b.XMax, b.YMax, b.ZMax)]
    print("TRUTH", o.Document.Name, o.Name, round(s.Volume, 4), len(s.Faces), box)


# A part that stands raised and turned, with a part in it that stands off
# to one side, and in that a box and a cylinder. Links outside it all name
# the box, and the inner part, by their paths from the outer part.
d = App.newDocument("SubLinks")
outer = d.addObject("App::Part", "Outer")
outer.Placement = P(V(0, 0, 5), R(V(0, 0, 1), 90))
inner = d.addObject("App::Part", "Inner")
inner.Placement = P(V(3, 0, 0), R())
outer.addObject(inner)
box = d.addObject("Part::Box", "Box")
box.Length, box.Width, box.Height = 1, 2, 3
box.Placement = P(V(0, 14, 0), R())
inner.addObject(box)
post = d.addObject("Part::Cylinder", "Post")
post.Radius, post.Height = 1, 4
post.Placement = P(V(-20, 0, 0), R())
inner.addObject(post)

# The box again, keeping where the path puts it, moved along.
kept = d.addObject("App::Link", "Kept")
kept.LinkedObject = (outer, "Inner.Box.")
kept.LinkTransform = True
kept.LinkPlacement = P(V(0, 11, 0), R())
# The box again, where the link puts it.
bare = d.addObject("App::Link", "Bare")
bare.LinkedObject = (outer, "Inner.Box.")
bare.LinkTransform = False
bare.LinkPlacement = P(V(0, 0, 20), R())
# The inner part, box and post, keeping where the path puts it, turned.
turned = d.addObject("App::Link", "Turned")
turned.LinkedObject = (outer, "Inner.")
turned.LinkTransform = True
turned.LinkPlacement = P(V(), R(V(0, 1, 0), 180))
# A path that ends at a face names the box the face is on.
face = d.addObject("App::Link", "Face")
face.LinkedObject = (outer, "Inner.Box.Face1")
face.LinkTransform = True
face.LinkPlacement = P(V(0, 0, -40), R())
d.recompute()
d.saveAs(os.path.join(HERE, "SubLinks.FCStd"))
told(box)
for o in (kept, bare, turned, face):
    told(o)
print("TRUTH box in document", [round(x, 4) for x in (lambda b: (b.XMin, b.YMin, b.ZMin, b.XMax, b.YMax, b.ZMax))(
    outer.getSubObject("Inner.Box.", retType=0).BoundBox)])
