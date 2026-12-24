# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# A FreeCAD document Dimensional exported, held to itself by FreeCAD: run
# under FreeCAD's Python by Scripts/check-fcstd-export.sh, with the file in
# FCSTD.
#
# Each body's last feature is stored as the solid Dimensional built, and so
# is each feature FreeCAD cannot be told. Every stored solid must be one
# FreeCAD finds nothing wrong with, can make triangles of, and can cut in
# two with the halves adding up. FreeCAD is then made to work every feature
# out again, and what each body comes to must be the solid stored for it:
# valid, within a ten-thousandth of its volume and, corner for corner of its
# box, within a thousandth of the box's diagonal. Where FreeCAD's measure of
# the two differs they are taken from one another, and where that fails
# their triangles are measured (see below). Where the stored solid is
# facets and the rebuilt one is round (a solid with a surface OpenCascade
# has no form for is stored so), it is 1% and 2%: a faceted round solid is
# a little small. No object may be left in error, and no sketch may move
# when FreeCAD solves it: its constraints must hold where it was drawn.
#
# It prints a line for each thing wrong and one of counts, and exits with
# how many things were wrong.

import os
import sys

import FreeCAD
import Mesh
import Part

path = os.environ["FCSTD"]
verbose = os.environ.get("VERBOSE")
document = FreeCAD.openDocument(path)


def drawn(sketch):
    """A sketch's pieces as numbers, to see whether solving moved them."""
    pieces = []
    for piece in sketch.Geometry:
        kind = piece.TypeId
        if kind == "Part::GeomLineSegment":
            pieces.append((piece.StartPoint.x, piece.StartPoint.y, piece.EndPoint.x, piece.EndPoint.y))
        elif kind == "Part::GeomCircle":
            pieces.append((piece.Center.x, piece.Center.y, piece.Radius))
        elif kind == "Part::GeomArcOfCircle":
            pieces.append((
                piece.Center.x, piece.Center.y, piece.Radius,
                piece.StartPoint.x, piece.StartPoint.y, piece.EndPoint.x, piece.EndPoint.y,
            ))
        elif kind == "Part::GeomPoint":
            pieces.append((piece.X, piece.Y))
        else:
            pieces.append(())
    return pieces


def box_of(shape):
    """A shape's box. OpenCascade's quick box of a torus or a spline is loose."""
    try:
        return shape.optimalBoundingBox(False, False)
    except Exception:
        return shape.BoundBox


def is_round(shape):
    """Whether any face of a shape is on a surface that is not a plane."""
    return any(face.Surface.TypeId != "Part::GeomPlane" for face in shape.Faces)


def by_triangles(shape):
    """A solid's volume by triangles that keep within a five-thousandth of
    its size of it. FreeCAD's own measure of a solid with spline faces can
    be a part in ten out, where a face runs many turns of a thread."""
    if not shape.Faces:
        return 0.0
    return Mesh.Mesh(shape.tessellate(max(shape.BoundBox.DiagonalLength, 1e-3) * 2e-4)).Volume


def apart(one, other):
    """How much of two solids is in only one of them, as a share of the
    first, and how far what is in both is from being all of either; or
    None where FreeCAD cannot take one from the other."""
    try:
        both = one.common(other).Volume
        only = one.cut(other).Volume + other.cut(one).Volume
    except Exception:
        return None
    whole = max(abs(one.Volume), 1e-9)
    return only / whole, min(abs(both - one.Volume), abs(both - other.Volume)) / whole


wrong = 0
bodies = [o for o in document.Objects if o.TypeId == "PartDesign::Body"]
sketches = [o for o in document.Objects if o.TypeId == "Sketcher::SketchObject"]
stored = {}
for body in bodies:
    shape = body.Tip.Shape
    stored[body.Name] = None if shape.isNull() else (shape.Volume, box_of(shape), is_round(shape), shape.copy())
# The shapes that came in the file: nothing has been worked out yet.
kept = round_kept = 0
for made in document.Objects:
    shape = getattr(made, "Shape", None)
    if shape is None or shape.isNull() or not shape.Solids or made.TypeId in ("PartDesign::Body", "PartDesign::FeatureBase"):
        continue
    kept += 1
    round_kept += is_round(shape)
    sound = shape.isValid() and all(solid.isClosed() and solid.Volume > 0 for solid in shape.Solids)
    why = "valid" if shape.isValid() else "not valid"
    # Its box as it is before any triangles are made: FreeCAD boxes a shape
    # by its triangles once it has them, a little inside what is round.
    box = shape.BoundBox
    try:
        shape.tessellate(0.1)
    except Exception:
        sound, why = False, why + ", no triangles made of it"
    # What is built on it cuts it: cut in two by a box over part of it, the
    # two parts must be sound and add up to it. The cut is off the middle,
    # where a round solid's poles and seam are, and a cut a hair from those
    # leaves slivers no kernel cuts well.
    try:
        half = Part.makeBox(
            box.XLength * 0.43 + 1, box.YLength + 2, box.ZLength + 2,
            FreeCAD.Vector(box.XMin - 1, box.YMin - 1, box.ZMin - 1),
        )
        halves = (shape.common(half), shape.cut(half))
        whole, all_of_it = sum(part.Volume for part in halves), shape.Volume
        if abs(whole - all_of_it) > 1e-3 * abs(all_of_it):
            # FreeCAD's measure of spline faces is rough: by triangles, then.
            whole, all_of_it = sum(by_triangles(part) for part in halves), by_triangles(shape)
        if not all(part.isValid() for part in halves) or abs(whole - all_of_it) > 0.01 * abs(all_of_it):
            sound, why = False, why + ", but cut in two its parts come to %.4f of its %.4f" % (whole, all_of_it)
    except Exception as error:
        sound, why = False, why + ", and cannot be cut in two (%s)" % error
    if not sound:
        wrong += 1
        print("  the shape stored for %s (%s) is not one FreeCAD takes: %s" % (made.Label, made.TypeId, why))
        if verbose:
            try:
                shape.check(True)
            except Exception as error:
                print("    " + str(error).replace("\n", "\n    "))
before = {sketch.Name: drawn(sketch) for sketch in sketches}
constraints = {sketch.Name: len(sketch.Constraints) for sketch in sketches}

document.recompute()

kinds = {}
for made in document.Objects:
    kinds[made.TypeId] = kinds.get(made.TypeId, 0) + 1
    if "Invalid" in made.State or "Touched" in made.State:
        wrong += 1
        print("  %s (%s) is left %s: %s" % (made.Name, made.TypeId, ", ".join(made.State), made.getStatusString()))

for sketch in sketches:
    after = drawn(sketch)
    moved = max([abs(a - b) for p, q in zip(before[sketch.Name], after) for a, b in zip(p, q)] + [0])
    if moved > 1e-6:
        wrong += 1
        print("  sketch %s moved %.6g when solved, with %d constraints" % (sketch.Name, moved, constraints[sketch.Name]))

for body in bodies:
    if body.Shape.isNull():
        wrong += 1
        print("  body %s has no shape" % body.Label)
        continue
    rebuilt = body.Tip.Shape
    was = stored[body.Name]
    if was is None:
        print("  body %s stored no shape to hold it to; rebuilt %.4f" % (body.Label, rebuilt.Volume))
        continue
    volume, box, exact, solid = was
    # Facets stored for a solid that is round when rebuilt are only near it.
    exact = exact or not is_round(rebuilt)
    now = box_of(rebuilt)
    off = abs(rebuilt.Volume - volume) / max(abs(volume), 1e-9)
    out = max(
        abs(now.XMin - box.XMin), abs(now.YMin - box.YMin), abs(now.ZMin - box.ZMin),
        abs(now.XMax - box.XMax), abs(now.YMax - box.YMax), abs(now.ZMax - box.ZMax),
    )
    near = (1e-4, 1e-3) if exact else (0.01, 0.02)
    boxed = out < near[1] * max(box.DiagonalLength, 1) and rebuilt.isValid()
    held = off < near[0] and boxed
    # FreeCAD's measure of a solid with a spline face is rough, and the
    # stored solid may keep as a spline what FreeCAD builds as a cylinder.
    # So two exact solids whose volumes differ are taken from one another,
    # and are the same solid if nothing is left. Two that sweep a spline
    # along a helix each their own way FreeCAD can neither measure nor take
    # from one another: those are held, to a thousandth, by their triangles.
    measured = ""
    if exact and boxed and not held:
        left = apart(solid, rebuilt)
        if left is not None and left[0] < near[0] and left[1] < near[0]:
            held = True
            measured = ", the same solid: %.5f%% of it in only one" % (left[0] * 100)
        else:
            one, other = by_triangles(solid), by_triangles(rebuilt)
            share = abs(one - other) / max(abs(one), 1e-9)
            held = share < 1e-3
            measured = ", %.5f%% by their triangles" % (share * 100)
    if not held:
        wrong += 1
    if not held or verbose:
        features = [o.TypeId.split("::")[1] for o in body.Group if o.TypeId != "Sketcher::SketchObject"]
        print("  body %s %s: stored %.4f%s, rebuilt %.4f (%.5f%% off%s), box %.4g out, %s, of %s" % (
            body.Label, "holds" if held else "DIFFERS", volume, "" if exact else " as facets", rebuilt.Volume,
            off * 100, measured, out, "valid" if rebuilt.isValid() else "not valid", " ".join(features),
        ))

stand_ins = kinds.get("PartDesign::FeatureBase", 0)
features = sum(
    count for kind, count in kinds.items()
    if kind.startswith("PartDesign::") and kind not in ("PartDesign::Body", "PartDesign::FeatureBase")
)
print("%s: %d bodies, %d features, %d shapes standing for features, %d bodies as shapes, %d shapes stored (%d round), %d sketches, %d constraints, %d wrong" % (
    os.path.basename(path), len(bodies), features, stand_ins, kinds.get("Part::Feature", 0) - stand_ins,
    kept, round_kept, len(sketches), sum(constraints.values()), wrong,
))
# FreeCAD's own exit would report nothing of this.
sys.stdout.flush()
os._exit(min(wrong, 100))
