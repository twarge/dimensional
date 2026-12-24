# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes Transparency.FCStd beside itself, with FreeCAD's window, which is
# what writes GuiDocument.xml, the view data a part's colour and transparency
# are in, and prints what FreeCAD shows of each part:
#
#   QT_QPA_PLATFORM=offscreen /Applications/FreeCAD.app/Contents/Resources/bin/freecad transparency.py
#
# Offscreen, nothing is shown, and the script quits FreeCAD when it is done.
# freecadcmd alone writes no GuiDocument.xml.
#
#   Opaque  a box 10 x 10 x 10, red, 0% transparent.
#   Half    a cylinder, radius 5 and 10 high, blue and 50% transparent,
#           placed at (25, 5, 0).
#   Faint   a PartDesign body holding a pad 10 x 10, 10 high, of a sketch at
#           x 40 to 50, green, the body 80% transparent, which FreeCAD passes
#           on to the pad.
#   Kept    a plain Part::Feature holding a sphere, radius 5, placed at
#           (5, 25, 5), yellow and 50% transparent: a shape with nothing to
#           rebuild it from, which the import stands in as it is and moves
#           where its placement puts it.
import os
import sys

import FreeCAD as App
import FreeCADGui as Gui
import Part
import Sketcher

here = os.path.dirname(os.path.abspath(__file__))
out = sys.__stdout__


def show(obj, color, transparency):
    vo = obj.ViewObject
    material = App.Material()
    material.DiffuseColor = color
    vo.ShapeAppearance = (material,)
    vo.Transparency = transparency


try:
    doc = App.newDocument("Transparency")

    box = doc.addObject("Part::Box", "Opaque")
    box.Length = box.Width = box.Height = 10

    cylinder = doc.addObject("Part::Cylinder", "Half")
    cylinder.Radius = 5
    cylinder.Height = 10
    cylinder.Placement.Base = App.Vector(25, 5, 0)

    body = doc.addObject("PartDesign::Body", "Faint")
    sketch = body.newObject("Sketcher::SketchObject", "Square")
    sketch.AttachmentSupport = [(doc.getObject("XY_Plane") or body.Origin.OriginFeatures[3], "")]
    sketch.MapMode = "FlatFace"
    corners = [App.Vector(40, 0, 0), App.Vector(50, 0, 0), App.Vector(50, 10, 0), App.Vector(40, 10, 0)]
    for i in range(4):
        sketch.addGeometry(Part.LineSegment(corners[i], corners[(i + 1) % 4]), False)
    for i in range(4):
        sketch.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))
    pad = body.newObject("PartDesign::Pad", "Pad")
    pad.Profile = sketch
    pad.Length = 10

    kept = doc.addObject("Part::Feature", "Kept")
    kept.Shape = Part.makeSphere(5)
    kept.Placement.Base = App.Vector(5, 25, 5)

    doc.recompute()

    show(box, (0.80, 0.20, 0.20), 0)
    show(cylinder, (0.20, 0.45, 0.85), 50)
    show(body, (0.25, 0.75, 0.35), 80)
    show(kept, (0.95, 0.80, 0.15), 50)
    sketch.ViewObject.Visibility = False

    for obj in doc.Objects:
        vo = obj.ViewObject
        if vo is None or not hasattr(vo, "Transparency"):
            continue
        appearance = vo.ShapeAppearance[0] if hasattr(vo, "ShapeAppearance") and vo.ShapeAppearance else None
        out.write(
            "%-8s Transparency %3d%%  ShapeAppearance transparency %s  diffuse %s  volume %.3f\n"
            % (
                obj.Name,
                vo.Transparency,
                appearance.Transparency if appearance else "-",
                tuple(round(c, 3) for c in appearance.DiffuseColor) if appearance else "-",
                obj.Shape.Volume if hasattr(obj, "Shape") else 0,
            )
        )

    doc.saveAs(os.path.join(here, "Transparency.FCStd"))
except Exception:
    import traceback

    traceback.print_exc(file=out)
out.flush()
os._exit(0)
