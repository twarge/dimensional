# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes Fasteners.FCStd beside itself with FreeCAD 26.3 and the Fasteners
# workbench (github.com/shaise/FreeCAD_FastenersWB, installed in FreeCAD's
# Mod folder), and prints what FreeCAD measures of each fastener:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd fasteners.py
#
#   Drilled  a plate 60 x 24 x 12 with three holes 6.6 across through it, at
#            x = 12, 30 and 48 along y = 12: a Part box less three cylinders.
#   Cap      an ISO 4762 M6 x 20 on the top rim of the first hole.
#   Bolt     an ISO 4017 M6 x 30 on the top rim of the second. Its thread is
#            not modeled: it would be nine tenths of the file.
#   Nut      an ISO 4032 M6 on the bottom rim of the second.
#   Washer   an ISO 7089 M6 on the top rim of the third, 2 off the surface.
#
# The workbench seats each on its rim along the circle's axis as OpenCascade
# has it, which here points down; each is inverted where that faces it into
# the plate, as one would in FreeCAD.
#   Flat     an ISO 10642 M6 of a custom length, 17, attached to nothing,
#            placed at (100, 0, 0) turned 90 degrees about X; left-handed.
#   Other    a DIN 7984 M6 x 16, attached to nothing, at (0, 60, 0).
#
# Each TRUTH line is a fastener: its name, Type, Diameter, Length, the
# placement FreeCAD gave it (position, then the rotation as a quaternion
# x y z w), its volume and its bounding box (min x y z, max x y z).
import os
import sys

import FreeCAD as App
import Part

import FastenersCmd

here = os.path.dirname(os.path.abspath(__file__))
out = sys.__stdout__

try:
    doc = App.newDocument("Fasteners")

    plate = doc.addObject("Part::Box", "Plate")
    plate.Length, plate.Width, plate.Height = 60, 24, 12
    bores = []
    for index, x in enumerate([12, 30, 48]):
        bore = doc.addObject("Part::Cylinder", f"Bore{index + 1}")
        bore.Radius = 3.3
        bore.Height = 14
        bore.Placement.Base = App.Vector(x, 12, -1)
        bores.append(bore)
    tools = doc.addObject("Part::MultiFuse", "Bores")
    tools.Shapes = bores
    drilled = doc.addObject("Part::Cut", "Drilled")
    drilled.Base = plate
    drilled.Tool = tools
    doc.recompute()

    def rim(x, z):
        """The name of the drilled plate's round edge at x, z."""
        for index, edge in enumerate(drilled.Shape.Edges):
            curve = edge.Curve
            if hasattr(curve, "Center") and hasattr(curve, "Radius"):
                if abs(curve.Center.x - x) < 1e-6 and abs(curve.Center.z - z) < 1e-6:
                    return f"Edge{index + 1}"
        raise RuntimeError(f"no rim at {x}, {z}")

    def fastener(name, kind, diameter, length=None, on=None):
        obj = doc.addObject("Part::FeaturePython", name)
        FastenersCmd.FSScrewObject(obj, kind, on)
        obj.Diameter = diameter
        # Its lengths are listed once its diameter is known.
        doc.recompute()
        if length is not None:
            obj.Length = length
        return obj

    cap = fastener("Cap", "ISO4762", "M6", "20", (drilled, [rim(12, 12)]))
    bolt = fastener("Bolt", "ISO4017", "M6", "30", (drilled, [rim(30, 12)]))
    nut = fastener("Nut", "ISO4032", "M6", on=(drilled, [rim(30, 0)]))
    washer = fastener("Washer", "ISO7089", "M6", on=(drilled, [rim(48, 12)]))
    washer.Offset = 2
    flat = fastener("Flat", "ISO10642", "M6", "Custom")
    flat.LengthCustom = 17
    flat.LeftHanded = True
    other = fastener("Other", "DIN7984", "M6", "16")
    doc.recompute()
    # Out of the hole: the workbench takes the circle's axis as it comes,
    # so each is turned round where it faces into the plate: up out of the
    # top rims, down out of the bottom one.
    for obj, up in [(cap, True), (bolt, True), (nut, False), (washer, True)]:
        facing = obj.Placement.Rotation.multVec(App.Vector(0, 0, 1)).z
        if (facing > 0) != up:
            obj.Invert = True
    flat.Placement = App.Placement(App.Vector(100, 0, 0), App.Rotation(App.Vector(1, 0, 0), 90))
    other.Placement = App.Placement(App.Vector(0, 60, 0), App.Rotation())
    doc.recompute()

    def number(value):
        return f"{value:.6f}".rstrip("0").rstrip(".")

    for obj in [cap, bolt, nut, washer, flat, other]:
        p = obj.Placement
        q = p.Rotation.Q
        box = obj.Shape.BoundBox
        length = getattr(obj, "Length", "")
        fields = [obj.Name, obj.Type, obj.Diameter, str(length)]
        fields += [number(v) for v in (p.Base.x, p.Base.y, p.Base.z, q[0], q[1], q[2], q[3])]
        fields += [number(obj.Shape.Volume)]
        fields += [number(v) for v in (box.XMin, box.YMin, box.ZMin, box.XMax, box.YMax, box.ZMax)]
        out.write("TRUTH " + " ".join(fields) + "\n")

    doc.saveAs(os.path.join(here, "Fasteners.FCStd"))
    out.flush()
except Exception:
    import traceback

    traceback.print_exc(file=out)
    out.flush()
    sys.exit(1)
