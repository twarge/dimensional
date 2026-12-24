# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes SheetMetal.FCStd beside itself, and prints what FreeCAD measures of
# each object, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd sheetmetal.py
#
# The objects are written the way the SheetMetal add-on writes its own: a
# Python feature whose class is in one of its modules, with the properties
# the add-on gives it. The add-on is not used: each shape is made here with
# Part, from the same numbers, the way the add-on says it makes it. Nothing
# here comes from anyone's model.

import math
import os
import sys
import types

import FreeCAD as App
import Part
import Sketcher

V, R, P = App.Vector, App.Rotation, App.Placement
HERE = os.path.dirname(os.path.abspath(__file__))

d = App.newDocument("SheetMetal")


def told(o):
    s, b = o.Shape, o.Shape.BoundBox
    box = [round(x, 4) for x in (b.XMin, b.YMin, b.ZMin, b.XMax, b.YMax, b.ZMax)]
    print("TRUTH", o.Name, round(s.Volume, 4), len(s.Faces), box)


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


def step(module, cls, name, shape):
    home = sys.modules.setdefault(module, types.ModuleType(module))
    made = type(cls, (Step,), {"__module__": module})
    setattr(home, cls, made)
    o = d.addObject("Part::FeaturePython", name)
    made(o, shape)
    return o


def rectangle(name, x, y, at):
    sketch = d.addObject("Sketcher::SketchObject", name)
    sketch.Placement = P(at, R())
    corners = [V(0, 0, 0), V(x, 0, 0), V(x, y, 0), V(0, y, 0)]
    for i in range(4):
        sketch.addGeometry(Part.LineSegment(corners[i], corners[(i + 1) % 4]), False)
    for i in range(4):
        sketch.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))
    return sketch


def base(name, sketch, x, y, thickness):
    """The add-on's base: the sketch's outline, thickened."""
    o = step("SheetMetalBaseCmd", "SMBaseBend", name,
             Part.makeBox(x, y, thickness, sketch.Placement.Base))
    o.addProperty("App::PropertyLink", "BendSketch").BendSketch = sketch
    o.addProperty("App::PropertyLength", "Thickness").Thickness = thickness
    o.addProperty("App::PropertyLength", "Radius").Radius = 1
    o.addProperty("App::PropertyLength", "Length").Length = 100
    o.addProperty("App::PropertyEnumeration", "BendSide").BendSide = ["Outside", "Inside", "Middle"]
    o.addProperty("App::PropertyBool", "MidPlane").MidPlane = False
    o.addProperty("App::PropertyBool", "Reverse").Reverse = False
    sketch.Visibility = False
    return o


def edge_between(shape, a, b):
    """The name FreeCAD gives the edge of `shape` from `a` to `b`."""
    for i, e in enumerate(shape.Edges):
        ends = [v.Point for v in e.Vertexes]
        if len(ends) == 2 and min(
            max(ends[0].distanceToPoint(a), ends[1].distanceToPoint(b)),
            max(ends[0].distanceToPoint(b), ends[1].distanceToPoint(a)),
        ) < 1e-6:
            return "Edge%d" % (i + 1)
    raise ValueError("no edge from %s to %s" % (a, b))


def flange(start, width, out, up, thickness, angle, radius, length, gaps=(0, 0), extends=(0, 0), mitres=(0, 0)):
    """The bend and the wall of a flange, as one shape.

    The edge runs `width` along `up` x `out` from `start`, at the end of a
    sheet that goes on along `out` and whose face there looks along `up`. A
    positive angle turns the wall up, about a line the radius above the
    edge; a negative one down, about a line the radius below the sheet's
    other face. With no radius the bend is the strip of the sheet's
    thickness turned about its own edge, a wedge as round as the sheet is
    thick, as the add-on makes it. A wall mitred at an end (degrees, at
    `start` and at the far end) is as `mitred_flat` draws it; the bend is square.
    """
    along = up.cross(out)

    def strip(a, b, reach):
        corners = [start + along * a, start + along * b,
                   start + along * b - up * thickness, start + along * a - up * thickness]
        face = Part.Face(Part.makePolygon(corners + corners[:1]))
        return face if reach is None else face.extrude(out * reach)

    if angle >= 0:
        centre, axis = start + up * radius, out.cross(up)
    else:
        centre, axis = start - up * (radius + thickness), up.cross(out)
    a, b = gaps[0], width - gaps[1]
    bend = strip(a, b, None).revolve(centre, axis, abs(angle))
    if mitres == (0, 0):
        wall = strip(a - extends[0], b + extends[1], length)
    else:
        wall = mitred_flat(start, along, out, up, thickness, a - extends[0], b + extends[1], length, mitres)
    wall.rotate(centre, axis, abs(angle))
    return bend.fuse(wall)


def mitred_flat(start, along, out, up, thickness, a, b, length, mitres):
    """The flat of a wall from `a` to `b` along the edge and `length` out,
    each end turned in by its mitre (degrees) about its corner at the bend,
    as smBend's smMakeFace draws it: where the two ends cross before the
    wall's end, the triangle they make. It lies on from the edge in the
    plane of the sheet's face, and is the sheet's thickness."""
    p1, p2 = start + along * b, start + along * a
    p3 = start + along * (a + length * math.tan(math.radians(mitres[0]))) + out * length
    p4 = start + along * (b - length * math.tan(math.radians(mitres[1]))) + out * length
    crossing = Part.makeLine(p4, p1).section(Part.makeLine(p2, p3))
    corners = [p1, p2, crossing.Vertexes[0].Point] if crossing.Vertexes else [p1, p2, p3, p4]
    return Part.Face(Part.makePolygon(corners + corners[:1])).extrude(up * -thickness)


def relieved(sheet, start, width, out, up, thickness, gaps, setoff, w, d, shape="Rectangle", least=1.0):
    """The sheet with smBend's relief cuts for a wall on the edge `width`
    long from `start` (as `flange` has it), set off it by `setoff`: at each
    end whose gap is more than `least`, a slot `w` wide in the gap beside
    the bend, `d` deep into the sheet from where the bend starts, through
    the thickness (smMakeReliefFace); and where that is back from the edge,
    square from there on out to the edge."""
    along, inward = up.cross(out), out * -1
    at_bend = start + out * setoff
    for at, gap in ((gaps[0] - w, gaps[0]), (width - gaps[1], gaps[1])):
        if gap <= least or w <= 0 or d <= 0:
            continue
        p1, p2 = at_bend + along * at, at_bend + along * (at + w)
        if shape == "Round":
            p34 = at_bend + along * (at + w / 2) + inward * d
            if d - w / 2 < 1e-6:
                wire = Part.Wire([Part.makeLine(p1, p2), Part.Arc(p1, p34, p2).toShape()])
            else:
                p3, p4 = p2 + inward * (d - w / 2), p1 + inward * (d - w / 2)
                wire = Part.Wire([Part.makeLine(p1, p2), Part.makeLine(p2, p3), Part.Arc(p3, p34, p4).toShape(),
                                  Part.makeLine(p4, p1)])
        else:
            wire = Part.makePolygon([p1, p2, p2 + inward * d, p1 + inward * d, p1])
        sheet = sheet.cut(Part.Face(wire).extrude(up * -thickness))
        if setoff < 0:
            square = [p1, p2, p2 + out * -setoff, p1 + out * -setoff]
            sheet = sheet.cut(Part.Face(Part.makePolygon(square + square[:1])).extrude(up * -thickness))
    return sheet


def placed(sheet, start, width, out, up, thickness, offset, gaps=(0, 0), reach=(0, 0)):
    """The sheet as the add-on leaves it for a wall set off its edge by
    `offset`, and where the bend then starts: cut back that far between the
    gaps, through the thickness, where it is negative (smBend's CutSolid),
    and on past each end of the bend by `reach` (its cutgap: as much as a
    relief is wide, never more than the gap); a strip as wide as the bend
    added on where it is positive (its OffsetSolid)."""
    along = up.cross(out)
    a, b = gaps[0], width - gaps[1]
    if offset < 0:
        a, b = a - reach[0], b + reach[1]
    corners = [start + along * a, start + along * b,
               start + along * b - up * thickness, start + along * a - up * thickness]
    strip = Part.Face(Part.makePolygon(corners + corners[:1])).extrude(out * offset)
    if offset < 0:
        sheet = sheet.cut(strip)
    elif offset > 0:
        sheet = sheet.fuse(strip)
    return sheet, start + out * offset


def setback(kind, thickness, radius, offset=0):
    """How far the add-on sets a wall off its edge for its BendType."""
    return {"Material Outside": 0, "Material Inside": -(thickness + radius),
            "Thickness Outside": -radius, "Offset": offset}[kind]


def leg(spec, thickness, radius, angle, length):
    """The flat of a wall whose length is measured as `spec` says, as smBend
    works it out from its LengthSpec."""
    sharp = math.tan(math.radians(angle / 2))
    if spec == "Tangential":
        return length - (thickness + radius if angle >= 90 else (radius + thickness) * sharp)
    return length - {"Leg": 0, "Inner Sharp": radius * sharp, "Outer Sharp": (radius + thickness) * sharp}[spec]


def first_at(shape, edge, point):
    """Whether the add-on's first end of `edge` of `shape`, where its gap1
    is, is at `point`."""
    e = shape.getElement(edge)
    return e.valueAt(e.FirstParameter).distanceToPoint(point) < 1e-6


def picked_face(shape, face):
    """The two long edges of `face` of `shape`, the thickness of a sheet, as
    the add-on takes a wall on it: the one beside where its shortest edge
    starts (smEdge's lenEdge), and the other, along which the wall is bent
    up when it is not inverted (getBendetail's axis is the radius past it)."""
    f = shape.getElement(face)
    thin, least = None, 999999.0
    for e in f.Edges:
        if abs(e.Length) < least:
            thin, least = e, abs(e.Length)
    p0 = thin.valueAt(thin.FirstParameter)
    beside = None
    for e in f.Edges:
        if e.isSame(thin):
            continue
        beside = e
        if min((e.valueAt(e.FirstParameter) - p0).Length, (e.valueAt(e.LastParameter) - p0).Length) < 1e-7:
            break
    other = next(e for e in f.Edges if e.Length > 2 * least and not e.isSame(beside))
    return beside, other


def face_named(shape, test):
    """The name FreeCAD gives the one face of `shape` that `test` holds of."""
    found = ["Face%d" % (i + 1) for i, f in enumerate(shape.Faces) if test(f)]
    if len(found) != 1:
        raise ValueError("%d faces, not one" % len(found))
    return found[0]


def wall(name, on, shape, edge, angle, radius, length, gaps=(0, 0), extends=(0, 0), kind="Material Outside",
         spec="Leg", offset=0, relief=0.8, depth=1, shape_of_relief="Rectangle", factor=None, least=10, mitre=(0, 0),
         automiter=True):
    """The add-on's wall on an edge, or on a face that is the sheet's
    thickness, holding `shape`. Its relief is `relief` wide and `depth`
    deep, or `factor` times the thickness each way where that is given,
    and cut where a gap is more than `least`; its mitres are its own only
    with `automiter` off."""
    o = step("SheetMetalCmd", "SMBendWall", name, shape)
    o.addProperty("App::PropertyLinkSub", "baseObject").baseObject = (on, [edge])
    o.addProperty("App::PropertyAngle", "angle").angle = angle
    o.addProperty("App::PropertyLength", "radius").radius = radius
    o.addProperty("App::PropertyLength", "length").length = length
    o.addProperty("App::PropertyDistance", "gap1").gap1 = gaps[0]
    o.addProperty("App::PropertyDistance", "gap2").gap2 = gaps[1]
    o.addProperty("App::PropertyDistance", "extend1").extend1 = extends[0]
    o.addProperty("App::PropertyDistance", "extend2").extend2 = extends[1]
    o.addProperty("App::PropertyBool", "invert").invert = False
    o.addProperty("App::PropertyEnumeration", "BendType").BendType = [
        "Material Outside", "Material Inside", "Thickness Outside", "Offset"]
    o.BendType = kind
    o.addProperty("App::PropertyEnumeration", "LengthSpec").LengthSpec = ["Leg", "Outer Sharp", "Inner Sharp", "Tangential"]
    o.LengthSpec = spec
    o.addProperty("App::PropertyDistance", "offset").offset = offset
    o.addProperty("App::PropertyEnumeration", "reliefType").reliefType = ["Rectangle", "Round"]
    o.reliefType = shape_of_relief
    o.addProperty("App::PropertyLength", "reliefw").reliefw = relief
    o.addProperty("App::PropertyLength", "reliefd").reliefd = depth
    o.addProperty("App::PropertyBool", "UseReliefFactor").UseReliefFactor = factor is not None
    o.addProperty("App::PropertyFloat", "ReliefFactor").ReliefFactor = 0.7 if factor is None else factor
    o.addProperty("App::PropertyLength", "minReliefGap").minReliefGap = least
    o.addProperty("App::PropertyAngle", "miterangle1").miterangle1 = mitre[0]
    o.addProperty("App::PropertyAngle", "miterangle2").miterangle2 = mitre[1]
    o.addProperty("App::PropertyBool", "AutoMiter").AutoMiter = automiter
    o.addProperty("App::PropertyBool", "unfold").unfold = False
    o.addProperty("App::PropertyBool", "Perforate").Perforate = False
    o.addProperty("App::PropertyLink", "Sketch")
    o.addProperty("App::PropertyLinkSub", "AngleFaceReference")
    o.addProperty("App::PropertyLinkSub", "OffsetFaceReference")
    on.Visibility = False
    return o


X, Y, Z = V(1, 0, 0), V(0, 1, 0), V(0, 0, 1)

# A sheet 20 by 10 and 1 thick, standing 5 up. A wall turned up from one end
# of it, narrower than the sheet by 1 at one side and 2 at the other, and a
# wall turned down from the other end, its bend narrower than the sheet by 2
# each side and the wall as wide as the sheet again. Then all of it laid flat.
outline = rectangle("Outline", 20, 10, V(0, 0, 5))
sheet = base("Base", outline, 20, 10, 1)
d.recompute()

up = flange(V(20, 0, 6), 10, X, Z, 1, 90, 2, 6, gaps=(1, 2))
raised = sheet.Shape.fuse(up)
first = wall("Wall", sheet, raised, edge_between(sheet.Shape, V(20, 0, 6), V(20, 10, 6)), 90, 2, 6, gaps=(1, 2))
d.recompute()

# The far end's edge runs the other way along the sheet, from y = 10 back.
down = flange(V(0, 10, 6), 10, V(-1, 0, 0), Z, 1, -90, 1.5, 4, gaps=(2, 2), extends=(2, 2))
second = wall("Wall001", first, raised.fuse(down), edge_between(raised, V(0, 0, 6), V(0, 10, 6)), -90, 1.5, 4,
              gaps=(2, 2), extends=(2, 2))
second.Label = "Bracket"
d.recompute()

# Laid flat from the sheet's upper face, which stays where it is: each bend
# is as long as its arc at the K-factor's depth into the sheet.
K = 0.4
arc_up, arc_down = (2 + K) * math.pi / 2, (1.5 + K) * math.pi / 2
flat = Part.makeBox(20, 10, 1, V(0, 0, 5))
flat = flat.fuse(Part.makeBox(arc_up + 6, 7, 1, V(20, 1, 5)))
flat = flat.fuse(Part.makeBox(arc_down, 6, 1, V(-arc_down, 2, 5)))
flat = flat.fuse(Part.makeBox(4, 10, 1, V(-arc_down - 4, 0, 5))).removeSplitter()
top = next("Face%d" % (i + 1) for i, f in enumerate(second.Shape.Faces)
           if abs(f.Area - 200) < 1e-6 and abs(f.CenterOfMass.z - 6) < 1e-6)
laid = step("SheetMetalUnfoldCmd", "SMUnfold", "Unfold", flat)
laid.Label = "Bracket Unfold"
laid.addProperty("App::PropertyLinkSub", "baseObject").baseObject = (second, [top])
laid.addProperty("App::PropertyFloatConstraint", "KFactor").KFactor = (K, 0, 1, 0.01)
laid.addProperty("App::PropertyEnumeration", "KFactorStandard").KFactorStandard = ["ansi", "din"]
laid.addProperty("App::PropertyString", "MaterialSheet").MaterialSheet = "_manual"
laid.addProperty("App::PropertyBool", "GenerateSketch").GenerateSketch = False
d.recompute()
laid.Visibility = False

# A second sheet, 10 by 6, off to one side, and five walls on it. The first
# is set inside the edge with no radius: the sheet is cut back by its
# thickness, and the bend is a wedge about the line the inside comes to, its
# outside a quarter round of the thickness's radius, so the upright's outer
# face is where the edge was. The second, at the near end, has mitre angles
# but leaves the add-on's AutoMiter on, which along one edge leaves it
# square (smMiter): here it is a plain flange. The third is on top of the
# second; the fourth, at the end of the third, has a shape longer than its
# numbers say: 7 where they say 5; and the fifth is bent from that shape.
plan = rectangle("Plan", 10, 6, V(0, 30, 0))
plate = base("Plate", plan, 10, 6, 1)
d.recompute()

cut, start = placed(plate.Shape, V(10, 30, 1), 6, X, Z, 1, setback("Material Inside", 1, 0))
inset = cut.fuse(flange(start, 6, X, Z, 1, 90, 0, 4))
set_in = wall("Inset", plate, inset, edge_between(plate.Shape, V(10, 30, 1), V(10, 36, 1)), 90, 0, 4,
              kind="Material Inside")
d.recompute()

mitred = inset.fuse(flange(V(0, 36, 1), 6, V(-1, 0, 0), Z, 1, 90, 1, 3))
angled = wall("Mitred", set_in, mitred, edge_between(inset, V(0, 30, 1), V(0, 36, 1)), 90, 1, 3, mitre=(30, 0))
d.recompute()

# The second wall stands from z = 2 to 5 between x = -2 and -1, and its
# outer face looks along -X. The third runs on from x = -3 to -8 between
# z = 6 and 7.
onward = mitred.fuse(flange(V(-2, 30, 5), 6, Z, V(-1, 0, 0), 1, 90, 1, 5))
gone_on = wall("Onward", angled, onward, edge_between(mitred, V(-2, 30, 5), V(-2, 36, 5)), 90, 1, 5)
d.recompute()

longer = onward.fuse(flange(V(-8, 36, 7), 6, V(-1, 0, 0), Z, 1, 90, 1, 7))
wrong = wall("Wrong", gone_on, longer, edge_between(onward, V(-8, 30, 7), V(-8, 36, 7)), 90, 1, 5)
d.recompute()

# A fifth, bent from the fourth's stored shape: a lip off its end at z = 15,
# over towards the sheet.
beyond_shape = longer.fuse(flange(V(-9, 36, 15), 6, Z, X, 1, 90, 1, 3))
beyond = wall("Beyond", wrong, beyond_shape, edge_between(longer, V(-9, 30, 15), V(-9, 36, 15)), 90, 1, 3)
d.recompute()

# A third sheet, 8 by 8, and three of the add-on's other steps on it, each
# cutting or pressing the one before: a forming, whose class the add-on
# names as it names a wall's; a wrapped cutout and an extruded cutout, whose
# modules are not named for the add-on. None is translated, and each stands
# as its stored shape in place of the one before.
square = rectangle("Square", 8, 8, V(0, 60, 0))
panel = base("Panel", square, 8, 8, 1)
d.recompute()

pressed = panel.Shape.fuse(Part.makeBox(3, 3, 1, V(2.5, 62.5, 1)))
dimple = step("SheetMetalFormingCmd", "SMBendWall", "Dimple", pressed)
dimple.addProperty("App::PropertyLinkSub", "baseObject").baseObject = (panel, ["Face6"])
dimple.addProperty("App::PropertyLinkSub", "toolObject")
dimple.addProperty("App::PropertyAngle", "angle").angle = 0
panel.Visibility = False
d.recompute()

holed = pressed.cut(Part.makeCylinder(1, 1, V(6.5, 61.5, 0)))
wrapped = step("SketchOnSheetMetalCmd", "SMSketchOnSheet", "Wrapped", holed)
wrapped.addProperty("App::PropertyLinkSub", "baseObject").baseObject = (dimple, ["Face6"])
wrapped.addProperty("App::PropertyLink", "Sketch")
dimple.Visibility = False
d.recompute()

slotted = holed.cut(Part.makeBox(1, 4, 1, V(1, 62, 0)))
slot = step("ExtrudedCutout", "ExtrudedCutout", "Slot", slotted)
slot.addProperty("App::PropertyLinkSub", "baseObject").baseObject = (wrapped, ["Face6"])
slot.addProperty("App::PropertyLink", "Sketch")
wrapped.Visibility = False
d.recompute()

# A fourth sheet, 20 by 12, and a wall on each edge set and measured
# another way, each bent from the one before; then all of it laid flat.
#
# Inside, off the end at x = 20: set in by the thickness and the radius, so
# the sheet is cut back to x = 18 between the gaps (2 at y = 90, 1 at
# y = 102), and its length of 6 measured to the inner sharp, so its leg is
# 5. Its relief has no width, and the add-on then cuts no wider than the
# bend.
tray_plan = rectangle("TrayPlan", 20, 12, V(0, 90, 0))
tray = base("Tray", tray_plan, 20, 12, 1)
d.recompute()

edge = edge_between(tray.Shape, V(20, 90, 1), V(20, 102, 1))
gaps = (2, 1) if first_at(tray.Shape, edge, V(20, 90, 1)) else (1, 2)
cut, start = placed(tray.Shape, V(20, 90, 1), 12, X, Z, 1, setback("Material Inside", 1, 1), gaps=(2, 1))
inside = cut.fuse(flange(start, 12, X, Z, 1, 90, 1, leg("Inner Sharp", 1, 1, 90, 6), gaps=(2, 1)))
set_inside = wall("Inside", tray, inside, edge, 90, 1, 6, gaps=gaps, kind="Material Inside", spec="Inner Sharp",
                  relief=0)
d.recompute()

# Ahead, off the end at x = 0: set out by 2 over a strip of sheet as wide as
# the bend, 2 in from each side, and 6 long to the outer sharp, a leg of 4.
added, start = placed(inside, V(0, 102, 1), 12, V(-1, 0, 0), Z, 1, 2, gaps=(2, 2))
ahead = added.fuse(flange(start, 12, V(-1, 0, 0), Z, 1, 90, 1, leg("Outer Sharp", 1, 1, 90, 6), gaps=(2, 2)))
set_ahead = wall("Ahead", set_inside, ahead, edge_between(inside, V(0, 90, 1), V(0, 102, 1)), 90, 1, 6, gaps=(2, 2),
                 kind="Offset", spec="Outer Sharp", offset=2)
d.recompute()

# Sided, on the side at y = 90, picked by the face that is the sheet's
# thickness there: set in by its radius of 1.5 between gaps of 4, a third of
# a turn and more, and 7.5 long to the tangent, a leg of 5. The add-on bends
# it up along whichever of the face's long edges is not beside where its
# shortest edge starts, on the side of the face of the sheet there.
side = face_named(ahead, lambda f: abs(f.Area - 20) < 1e-6 and abs(f.CenterOfMass.y - 90) < 1e-6)
_, along = picked_face(ahead, side)
z = along.Vertexes[0].Point.z
up = Z if z > 0.5 else V(0, 0, -1)
corner = V(0, 90, z) if up.z > 0 else V(20, 90, z)
cut, start = placed(ahead, corner, 20, V(0, -1, 0), up, 1, setback("Thickness Outside", 1, 1.5), gaps=(4, 4))
sided = cut.fuse(flange(start, 20, V(0, -1, 0), up, 1, 120, 1.5, leg("Tangential", 1, 1.5, 120, 7.5), gaps=(4, 4)))
set_sided = wall("Sided", set_ahead, sided, side, 120, 1.5, 7.5, gaps=(4, 4), kind="Thickness Outside",
                 spec="Tangential", relief=0)
d.recompute()

# Sharp, off the side at y = 102: no radius, 3 in from each end, and 4 long
# to the outer sharp, which is the thickness past the leg.
sharp = sided.fuse(flange(V(20, 102, 1), 20, Y, Z, 1, 90, 0, leg("Outer Sharp", 1, 0, 90, 4), gaps=(3, 3)))
set_sharp = wall("Sharp", set_sided, sharp, edge_between(sided, V(0, 102, 1), V(20, 102, 1)), 90, 0, 4, gaps=(3, 3),
                 spec="Outer Sharp")
set_sharp.Label = "Bent Tray"
d.recompute()

# Laid flat from the sheet's upper face: what is left of the sheet, and off
# each edge its bend as long as its arc at the K-factor's depth into the
# sheet (a sharp bend's, the K-factor of the thickness, turned) and its leg.
flat = Part.makeBox(20, 12, 1, V(0, 90, 0))
flat = flat.cut(Part.makeBox(2, 9, 1, V(18, 92, 0)))
flat = flat.fuse(Part.makeBox((1 + K) * math.pi / 2 + 5, 9, 1, V(18, 92, 0)))
out = 2 + (1 + K) * math.pi / 2 + 4
flat = flat.fuse(Part.makeBox(out, 8, 1, V(-out, 92, 0)))
flat = flat.cut(Part.makeBox(12, 1.5, 1, V(4, 90, 0)))
down = (1.5 + K) * 2 * math.pi / 3 + 5
flat = flat.fuse(Part.makeBox(12, down, 1, V(4, 91.5 - down, 0)))
flat = flat.fuse(Part.makeBox(14, K * math.pi / 2 + 3, 1, V(3, 102, 0))).removeSplitter()
top = face_named(sharp, lambda f: abs(f.CenterOfMass.z - 1) < 1e-6 and f.normalAt(0, 0).z > 0.5 and f.Area > 150)
spread = step("SheetMetalUnfoldCmd", "SMUnfold", "Spread", flat)
spread.Label = "Bent Tray Unfold"
spread.addProperty("App::PropertyLinkSub", "baseObject").baseObject = (set_sharp, [top])
spread.addProperty("App::PropertyFloatConstraint", "KFactor").KFactor = (K, 0, 1, 0.01)
spread.addProperty("App::PropertyEnumeration", "KFactorStandard").KFactorStandard = ["ansi", "din"]
spread.addProperty("App::PropertyString", "MaterialSheet").MaterialSheet = "_manual"
spread.addProperty("App::PropertyBool", "GenerateSketch").GenerateSketch = False
d.recompute()
spread.Visibility = False

# A fifth sheet, 30 by 20, and a wall on each edge with reliefs or mitres,
# each bent from the one before; then all of it laid flat. All but the last
# cut a relief where a gap is more than 1. Each wall's numbers are given at
# its edge's start here and at its far end, and the add-on's first end is
# whichever the edge begins at.


def ends(shape, edge, start, pair):
    """`pair`, given at `start` and the far end, in the add-on's order."""
    return tuple(pair) if first_at(shape, edge, start) else (pair[1], pair[0])


board_plan = rectangle("BoardPlan", 30, 20, V(0, 130, 0))
board = base("Board", board_plan, 30, 20, 1)
d.recompute()

# Notched, off the end at x = 30: a square relief 1.5 wide and 2 deep beside
# the end at y = 130, whose gap is 3; none at y = 150, whose gap of 0.5 is
# less than the least, 1.
edge = edge_between(board.Shape, V(30, 130, 1), V(30, 150, 1))
cut = relieved(board.Shape, V(30, 130, 1), 20, X, Z, 1, (3, 0.5), 0, 1.5, 2)
notched = cut.fuse(flange(V(30, 130, 1), 20, X, Z, 1, 90, 1, 6, gaps=(3, 0.5)))
set_notched = wall("Notched", board, notched, edge, 90, 1, 6, gaps=ends(board.Shape, edge, V(30, 130, 1), (3, 0.5)),
                   relief=1.5, depth=2, least=1)
d.recompute()

# Rounded, off the end at x = 0, which runs from y = 150: round reliefs 2
# wide and 2.5 deep (a half circle on 1.5 of straight) in gaps of 5 and 2.5;
# and with AutoMiter off, the wall turned in 25° at y = 150 and 15° at the
# other end.
edge = edge_between(notched, V(0, 150, 1), V(0, 130, 1))
cut = relieved(notched, V(0, 150, 1), 20, V(-1, 0, 0), Z, 1, (5, 2.5), 0, 2, 2.5, "Round")
rounded = cut.fuse(flange(V(0, 150, 1), 20, V(-1, 0, 0), Z, 1, 90, 1, 5, gaps=(5, 2.5), mitres=(25, 15)))
set_rounded = wall("Rounded", set_notched, rounded, edge, 90, 1, 5,
                   gaps=ends(notched, edge, V(0, 150, 1), (5, 2.5)), relief=2, depth=2.5, shape_of_relief="Round",
                   least=1, mitre=ends(notched, edge, V(0, 150, 1), (25, 15)), automiter=False)
d.recompute()

# Factored, off the side at y = 130: reliefs 0.7 of the thickness each way
# however wide and deep its own numbers say (3), in gaps of 3; and turned in
# 20° at x = 0 alone, which only its centre tells from the other end.
edge = edge_between(rounded, V(0, 130, 1), V(30, 130, 1))
cut = relieved(rounded, V(0, 130, 1), 30, V(0, -1, 0), Z, 1, (3, 3), 0, 0.7, 0.7)
factored = cut.fuse(flange(V(0, 130, 1), 30, V(0, -1, 0), Z, 1, 90, 1, 5, gaps=(3, 3), mitres=(20, 0)))
set_factored = wall("Factored", set_rounded, factored, edge, 90, 1, 5, gaps=(3, 3), relief=3, depth=3, factor=0.7,
                    least=1, mitre=ends(rounded, edge, V(0, 130, 1), (20, 0)), automiter=False)
d.recompute()

# Backed, off the side at y = 150, which runs from x = 30: set in by the
# thickness and the radius, to y = 148, with round reliefs 2 wide and 0.5
# deep, too shallow for a half circle, in gaps of 3 and 2, square on out to
# the edge; and the sheet cut back past the bend by the relief's width at
# each end, which at x = 0 is the whole gap.
edge = edge_between(factored, V(30, 150, 1), V(0, 150, 1))
cut = relieved(factored, V(30, 150, 1), 30, Y, Z, 1, (3, 2), -2, 2, 0.5, "Round")
cut, start = placed(cut, V(30, 150, 1), 30, Y, Z, 1, -2, gaps=(3, 2), reach=(2, 2))
backed = cut.fuse(flange(start, 30, Y, Z, 1, 90, 1, 5, gaps=(3, 2)))
set_backed = wall("Backed", set_factored, backed, edge, 90, 1, 5, gaps=ends(factored, edge, V(30, 150, 1), (3, 2)),
                  kind="Material Inside", relief=2, depth=0.5, shape_of_relief="Round", least=1)
set_backed.Label = "Relieved Tray"
d.recompute()

# Laid flat from the sheet's upper face: the sheet with every relief and the
# cut back, and off each edge its bend as long as its arc at the K-factor's
# depth and its wall, mitred as it was.
arc = (1 + K) * math.pi / 2
flat = Part.makeBox(30, 20, 1, V(0, 130, 0))
flat = relieved(flat, V(30, 130, 1), 20, X, Z, 1, (3, 0.5), 0, 1.5, 2)
flat = relieved(flat, V(0, 150, 1), 20, V(-1, 0, 0), Z, 1, (5, 2.5), 0, 2, 2.5, "Round")
flat = relieved(flat, V(0, 130, 1), 30, V(0, -1, 0), Z, 1, (3, 3), 0, 0.7, 0.7)
flat = relieved(flat, V(30, 150, 1), 30, Y, Z, 1, (3, 2), -2, 2, 0.5, "Round")
flat, _ = placed(flat, V(30, 150, 1), 30, Y, Z, 1, -2, gaps=(3, 2), reach=(2, 2))
flat = flat.fuse(Part.makeBox(arc + 6, 16.5, 1, V(30, 133, 0)))
flat = flat.fuse(Part.makeBox(arc, 12.5, 1, V(-arc, 132.5, 0)))
flat = flat.fuse(mitred_flat(V(-arc, 150, 1), V(0, -1, 0), V(-1, 0, 0), Z, 1, 5, 17.5, 5, (25, 15)))
flat = flat.fuse(Part.makeBox(24, arc, 1, V(3, 130 - arc, 0)))
flat = flat.fuse(mitred_flat(V(0, 130 - arc, 1), X, V(0, -1, 0), Z, 1, 3, 27, 5, (20, 0)))
flat = flat.fuse(Part.makeBox(25, arc + 5, 1, V(2, 148, 0))).removeSplitter()
board_top = face_named(backed, lambda f: abs(f.CenterOfMass.z - 1) < 1e-6 and f.normalAt(0, 0).z > 0.5 and f.Area > 300)
pressed_flat = step("SheetMetalUnfoldCmd", "SMUnfold", "Pressed", flat)
pressed_flat.Label = "Relieved Tray Unfold"
pressed_flat.addProperty("App::PropertyLinkSub", "baseObject").baseObject = (set_backed, [board_top])
pressed_flat.addProperty("App::PropertyFloatConstraint", "KFactor").KFactor = (K, 0, 1, 0.01)
pressed_flat.addProperty("App::PropertyEnumeration", "KFactorStandard").KFactorStandard = ["ansi", "din"]
pressed_flat.addProperty("App::PropertyString", "MaterialSheet").MaterialSheet = "_manual"
pressed_flat.addProperty("App::PropertyBool", "GenerateSketch").GenerateSketch = False
d.recompute()
pressed_flat.Visibility = False

d.saveAs(os.path.join(HERE, "SheetMetal.FCStd"))
for o in (sheet, first, second, laid, plate, set_in, angled, gone_on, wrong, beyond, panel, dimple, wrapped, slot,
          tray, set_inside, set_ahead, set_sided, set_sharp, spread,
          board, set_notched, set_rounded, set_factored, set_backed, pressed_flat):
    told(o)
print("PICKED", side, "along", "the upper face" if up.z > 0 else "the lower face", "Inside gaps", gaps, "Spread", top, "Pressed", board_top)
