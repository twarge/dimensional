# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes BSplines.FCStd beside itself and prints what FreeCAD measures of
# each feature, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd bsplines.py
#
# PartDesign bodies whose sketches hold B-splines, each with its internal
# geometry exposed as FreeCAD's B-spline tool leaves it: a construction
# circle on each pole, whose radius is the pole's weight, and a point on
# each knot, tied to the curve by InternalAlignment constraints. Each pole
# circle is then dimensioned from the origin and each weight held, so the
# sketches are fully constrained (see `pin`).
#
#   Arch    an open cubic over five poles and an uneven inner knot, closed
#           by a line along X and padded 5 (ArchPad).
#   Loop    a periodic cubic over six poles on uneven knots, padded 4
#           (LoopPad).
#   Plate   a plate 30 x 20 x 5 (PlatePad) with a pocket 3 deep (Bite) cut
#           by a rational quadratic over four poles of unequal weights,
#           closed by a line.
#   Bowl    an open cubic out from a line 2 from the sketch's Y axis and
#           back to it, closed by that line and turned a whole turn about
#           the axis (Turned): a ring. (OpenCascade makes nothing of a
#           spline that ends on the axis it turns about.)
#   Petal   a periodic rational quadratic over five poles, padded 3
#           (PetalPad).
#
# Each TRUTH line is the feature's shape (the body as it stands after it:
# volume, faces, the box OpenCascade fits tightly round it) and then the
# volume of what the feature alone added or took away (its AddSubShape).
# OpenCascade measures a solid bounded by splines only roughly: by 0.05 mm³
# for Bite, by 0.7 for PetalPad, whose face it also measures at an area
# that does not agree with the volume. So each EXACT line gives the same
# two volumes worked out here from its sketch: the area by Green's theorem,
# Gauss-Legendre on each knot span of each edge as OpenCascade evaluates
# it, times the length (Pappus's theorem for the turn).
# Each CURVE line is a point of a sketch's B-spline at a parameter, as
# OpenCascade evaluates it, which the kernel's own reading is held to.
import math
import os

import FreeCAD as App
import Part
import Sketcher
from numpy.polynomial.legendre import leggauss

V, R, P = App.Vector, App.Rotation, App.Placement
here = os.path.dirname(os.path.abspath(__file__))
doc = App.newDocument("BSplines")


def sketch(body, name, at=V(0, 0, 0)):
    made = body.newObject("Sketcher::SketchObject", name)
    made.MapMode = "Deactivated"
    made.Placement = P(at, R())
    return made


def bspline(made, poles, mults, knots, degree, weights=None, periodic=False):
    """Adds the curve and exposes its poles and knots; returns its index."""
    curve = Part.BSplineCurve()
    curve.buildFromPolesMultsKnots(
        [V(x, y, 0) for x, y in poles], mults, knots, periodic, degree, weights or [1.0] * len(poles)
    )
    index = made.addGeometry(curve, False)
    made.exposeInternalGeometry(index)
    return index


def line(made, a, b):
    return made.addGeometry(Part.LineSegment(V(a[0], a[1], 0), V(b[0], b[1], 0)), False)


def pole_circles(made, curve):
    """The construction circles on `curve`'s poles, in order: exposing its
    internal geometry puts them straight after it."""
    count = len(made.Geometry[curve].getPoles())
    circles = list(range(curve + 1, curve + 1 + count))
    assert all(made.Geometry[i].TypeId == "Part::GeomCircle" for i in circles)
    return circles


def pin(made, curve, poles, weights=None):
    """Dimensions each pole circle of `curve` from the origin to where
    `poles` has it, across and up (onto an axis or the origin where it is
    on them), and gives each weight no Weight or Equal holds yet a Weight
    of its own, as a user pins a curve down. Left free, FreeCAD's solver
    settles the poles a little differently each time it is run, and does so
    already as the sketch is being built: so the numbers are the ones meant,
    not read back."""
    held = set()
    for c in made.Constraints:
        if c.Type in ("Weight", "Equal"):
            held.update([c.First, c.Second])
    weights = weights or [1.0] * len(poles)
    for circle, (x, y), weight in zip(pole_circles(made, curve), poles, weights):
        if x == 0 and y == 0:
            made.addConstraint(Sketcher.Constraint("Coincident", circle, 3, -1, 1))
        elif x == 0:
            made.addConstraint(Sketcher.Constraint("PointOnObject", circle, 3, -2))
            made.addConstraint(Sketcher.Constraint("DistanceY", -1, 1, circle, 3, y))
        elif y == 0:
            made.addConstraint(Sketcher.Constraint("PointOnObject", circle, 3, -1))
            made.addConstraint(Sketcher.Constraint("DistanceX", -1, 1, circle, 3, x))
        else:
            made.addConstraint(Sketcher.Constraint("DistanceX", -1, 1, circle, 3, x))
            made.addConstraint(Sketcher.Constraint("DistanceY", -1, 1, circle, 3, y))
        if circle not in held:
            made.addConstraint(Sketcher.Constraint("Weight", circle, weight))


def curve_points(made, index):
    curve = made.Geometry[index]
    lo, hi = curve.FirstParameter, curve.LastParameter
    for t in [lo, lo + (hi - lo) * 0.3, lo + (hi - lo) * 0.77, hi]:
        p = curve.value(t)
        print("CURVE", made.Name, round(t, 6), round(p.x, 6), round(p.y, 6))


def contour(made, f):
    """The integral of f(point, derivative) round the outline of the sketch
    `made`, counter-clockwise, by Gauss-Legendre on each knot span."""
    face = Part.Face(made.Shape.Wires[0])
    nodes, weights = leggauss(24)
    total = 0.0
    for edge in face.OuterWire.OrderedEdges:
        lo, hi = edge.FirstParameter, edge.LastParameter
        cuts = sorted({lo, hi} | {k for k in getattr(edge.Curve, "getKnots", list)() if lo < k < hi})
        sign = -1 if edge.Orientation == "Reversed" else 1
        for s, e in zip(cuts, cuts[1:]):
            for x, w in zip(nodes, weights):
                t = s + (e - s) * (x + 1) / 2
                total += sign * w * (e - s) / 2 * f(edge.valueAt(t), edge.derivative1At(t))
    return total


def area(made):
    return abs(contour(made, lambda p, d: (p.x * d.y - p.y * d.x) / 2))


def turned_about_y(made):
    return abs(math.pi * contour(made, lambda p, d: p.x * p.x * d.y))


features = []

# Arch: an open cubic closed by a line.
arch = doc.addObject("PartDesign::Body", "Arch")
arch_sketch = sketch(arch, "ArchSketch")
arch_poles = [(0, 0), (4, 9), (12, 11), (18, 6), (20, 0)]
a = bspline(arch_sketch, arch_poles, [4, 1, 4], [0, 0.4, 1], 3)
base = line(arch_sketch, (20, 0), (0, 0))
arch_sketch.addConstraint(Sketcher.Constraint("Coincident", a, 2, base, 1))
arch_sketch.addConstraint(Sketcher.Constraint("Coincident", base, 2, a, 1))
pin(arch_sketch, a, arch_poles)
pad = arch.newObject("PartDesign::Pad", "ArchPad")
pad.Profile = arch_sketch
pad.Length = 5
features.append(pad)

# Loop: a periodic cubic on uneven knots.
loop = doc.addObject("PartDesign::Body", "Loop")
loop.Placement = P(V(40, 0, 0), R())
loop_sketch = sketch(loop, "LoopSketch")
loop_poles = [(0, 0), (10, -2), (16, 6), (12, 14), (3, 15), (-4, 7)]
bspline(loop_sketch, loop_poles, [1] * 7, [0, 1, 2, 3.5, 4, 5, 6], 3, periodic=True)
pin(loop_sketch, 0, loop_poles)
pad = loop.newObject("PartDesign::Pad", "LoopPad")
pad.Profile = loop_sketch
pad.Length = 4
features.append(pad)

# Plate: a pocket cut by a rational quadratic.
plate = doc.addObject("PartDesign::Body", "Plate")
plate.Placement = P(V(0, 40, 0), R())
block = sketch(plate, "Block")
corners = [(0, 0), (30, 0), (30, 20), (0, 20)]
for i in range(4):
    line(block, corners[i], corners[(i + 1) % 4])
for i in range(4):
    block.addConstraint(Sketcher.Constraint("Coincident", i, 2, (i + 1) % 4, 1))
pad = plate.newObject("PartDesign::Pad", "PlatePad")
pad.Profile = block
pad.Length = 5
features.append(pad)
bite_sketch = sketch(plate, "BiteSketch", V(0, 0, 5))
bite_poles, bite_weights = [(5, 5), (9, 18), (20, 16), (25, 5)], [1, 3, 0.6, 1]
b = bspline(bite_sketch, bite_poles, [3, 1, 3], [0, 0.5, 1], 2, weights=bite_weights)
closing = line(bite_sketch, (25, 5), (5, 5))
bite_sketch.addConstraint(Sketcher.Constraint("Coincident", b, 2, closing, 1))
bite_sketch.addConstraint(Sketcher.Constraint("Coincident", closing, 2, b, 1))
pin(bite_sketch, b, bite_poles, bite_weights)
bite = plate.newObject("PartDesign::Pocket", "Bite")
bite.Profile = bite_sketch
bite.Length = 3
features.append(bite)

# Bowl: an open cubic turned about the sketch's Y axis, clear of it.
bowl = doc.addObject("PartDesign::Body", "Bowl")
bowl.Placement = P(V(80, 0, 0), R())
bowl_sketch = sketch(bowl, "BowlSketch")
bowl_poles = [(2, 0), (9, 1), (4, 5), (8, 9), (2, 10)]
c = bspline(bowl_sketch, bowl_poles, [4, 1, 4], [0, 0.5, 1], 3)
axis = line(bowl_sketch, (2, 10), (2, 0))
bowl_sketch.addConstraint(Sketcher.Constraint("Coincident", c, 2, axis, 1))
bowl_sketch.addConstraint(Sketcher.Constraint("Coincident", axis, 2, c, 1))
pin(bowl_sketch, c, bowl_poles)
turned = bowl.newObject("PartDesign::Revolution", "Turned")
turned.Profile = bowl_sketch
turned.ReferenceAxis = (bowl_sketch, ["V_Axis"])
turned.Angle = 360
features.append(turned)

# Petal: a periodic rational quadratic.
petal = doc.addObject("PartDesign::Body", "Petal")
petal.Placement = P(V(0, 80, 0), R())
petal_sketch = sketch(petal, "PetalSketch")
petal_poles, petal_weights = [(0, 0), (8, -3), (12, 5), (6, 12), (-3, 6)], [1, 2, 1, 0.5, 1.5]
bspline(petal_sketch, petal_poles, [1] * 6, [0, 1, 2, 3, 4, 5], 2, weights=petal_weights, periodic=True)
pin(petal_sketch, 0, petal_poles, petal_weights)
pad = petal.newObject("PartDesign::Pad", "PetalPad")
pad.Profile = petal_sketch
pad.Length = 3
features.append(pad)

doc.recompute()
for made in features:
    shape = made.Shape
    box = shape.optimalBoundingBox()
    corners = [round(x, 4) for x in (box.XMin, box.YMin, box.ZMin, box.XMax, box.YMax, box.ZMax)]
    alone = made.AddSubShape.Volume
    print("TRUTH", made.Name, round(shape.Volume, 4), len(shape.Faces), corners, round(alone, 4), made.Placement)
exact = {
    "ArchPad": (area(arch_sketch) * 5,) * 2,
    "LoopPad": (area(loop_sketch) * 4,) * 2,
    "PlatePad": (3000.0, 3000.0),
    "Bite": (3000 - area(bite_sketch) * 3, area(bite_sketch) * 3),
    "Turned": (turned_about_y(bowl_sketch),) * 2,
    "PetalPad": (area(petal_sketch) * 3,) * 2,
}
for name, (whole, alone) in exact.items():
    print("EXACT", name, round(whole, 4), round(alone, 4))
for made in [arch_sketch, loop_sketch, bite_sketch, bowl_sketch, petal_sketch]:
    curve_points(made, 0)
    print("GEOMETRY", made.Name, len(made.Geometry), "CONSTRAINTS", len(made.Constraints))

doc.saveAs(os.path.join(here, "BSplines.FCStd"))
