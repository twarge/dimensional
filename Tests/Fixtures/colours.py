# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 Twarge LLC
#
# Writes Colours.step beside itself and prints the area of each face it
# colours, which the tests hold the import to:
#
#   /Applications/FreeCAD.app/Contents/Resources/bin/freecadcmd colours.py
#
# Two solids, each a part of an assembly, as FreeCAD writes them:
#
#   Plate   a box 40 x 30 x 5, coloured blue (0.2, 0.4, 0.8) as a solid,
#           with its top face picked out in red (0.9, 0.1, 0.1). Its edges
#           are drawn near black, in the same style as the solid's surface.
#   Peg     a cylinder of radius 5 and height 10, 60 along X, no colour as a
#           solid and each of its three faces yellow (0.95, 0.8, 0.1).
#
# FreeCAD without its window writes no colours, so the geometry is FreeCAD's
# and the colours are added after, as OpenCascade writes them: a STYLED_ITEM
# naming the solid or the face, through a PRESENTATION_STYLE_ASSIGNMENT, a
# SURFACE_STYLE_USAGE, a SURFACE_SIDE_STYLE, a SURFACE_STYLE_FILL_AREA, a
# FILL_AREA_STYLE and a FILL_AREA_STYLE_COLOUR to a COLOUR_RGB, the styled
# items of each part gathered in a
# MECHANICAL_DESIGN_GEOMETRIC_PRESENTATION_REPRESENTATION.
import os
import re

import FreeCAD as App
import Import

here = os.path.dirname(os.path.abspath(__file__))
path = os.path.join(here, "Colours.step")

BLUE = (0.2, 0.4, 0.8)
RED = (0.9, 0.1, 0.1)
YELLOW = (0.95, 0.8, 0.1)
EDGES = (0.1, 0.1, 0.1)

doc = App.newDocument("Colours")
plate = doc.addObject("Part::Box", "Plate")
plate.Length, plate.Width, plate.Height = 40, 30, 5
peg = doc.addObject("Part::Cylinder", "Peg")
peg.Radius, peg.Height = 5, 10
peg.Placement.Base = App.Vector(60, 15, 0)
doc.recompute()
Import.export([plate, peg], path)

with open(path) as f:
    text = f.read()
# The time it was written, which would make every run another file.
text = re.sub(r"FILE_NAME\('([^']*)','[^']*'", r"FILE_NAME('\1','2026-12-06T00:00:00'", text, count=1)
data_end = text.rindex("ENDSEC;")
entities = {int(k): " ".join(v.split()) for k, v in re.findall(r"#(\d+)\s*=\s*(.*?);\s*$", text[:data_end], re.S | re.M)}


def refs(body):
    return [int(x) for x in re.findall(r"#(\d+)", body)]


# Each part's solid, and the context of its representation, in the order the
# parts were given.
solids = []
contexts = []
for k, body in sorted(entities.items()):
    if body.startswith("ADVANCED_BREP_SHAPE_REPRESENTATION"):
        rs = refs(body)
        solids += [r for r in rs[:-1] if entities[r].startswith("MANIFOLD_SOLID_BREP")]
        contexts.append(rs[-1])
assert len(solids) == 2, solids
plate_solid, peg_solid = solids


def faces(solid):
    shell = refs(entities[solid])[0]
    return refs(entities[shell])


def plane_origin(face):
    surface = refs(entities[face])[-1]
    if not entities[surface].startswith("PLANE"):
        return None
    axis = refs(entities[surface])[0]
    point = refs(entities[axis])[0]
    return tuple(float(x) for x in re.findall(r"\(([^()]*)\)", entities[point])[0].split(","))


top = [f for f in faces(plate_solid) if (plane_origin(f) or (0, 0, 0))[2] == 5.0]
assert len(top) == 1, top

next_id = max(entities) + 1
added = []


def add(body):
    global next_id
    k = next_id
    next_id += 1
    added.append("#%d = %s;" % (k, body))
    return k


def real(x):
    return repr(float(x))


def surface_style(colour, edges=None):
    rgb = add("COLOUR_RGB('',%s,%s,%s)" % tuple(real(c) for c in colour))
    fill = add("FILL_AREA_STYLE_COLOUR('',#%d)" % rgb)
    area = add("FILL_AREA_STYLE('',(#%d))" % fill)
    fills = add("SURFACE_STYLE_FILL_AREA(#%d)" % area)
    side = add("SURFACE_SIDE_STYLE('',(#%d))" % fills)
    usage = add("SURFACE_STYLE_USAGE(.BOTH.,#%d)" % side)
    styles = ["#%d" % usage]
    if edges:
        rgb = add("COLOUR_RGB('',%s,%s,%s)" % tuple(real(c) for c in edges))
        font = add("DRAUGHTING_PRE_DEFINED_CURVE_FONT('continuous')")
        styles.append("#%d" % add("CURVE_STYLE('',#%d,POSITIVE_LENGTH_MEASURE(0.1),#%d)" % (font, rgb)))
    return add("PRESENTATION_STYLE_ASSIGNMENT((%s))" % ",".join(styles))


def styled(item, style):
    return add("STYLED_ITEM('color',(#%d),#%d)" % (style, item))


plate_styled = [styled(plate_solid, surface_style(BLUE, EDGES)), styled(top[0], surface_style(RED))]
yellow = surface_style(YELLOW)
peg_styled = [styled(f, yellow) for f in faces(peg_solid)]
for items, context in ((plate_styled, contexts[0]), (peg_styled, contexts[1])):
    add(
        "MECHANICAL_DESIGN_GEOMETRIC_PRESENTATION_REPRESENTATION('',(%s),#%d)"
        % (",".join("#%d" % k for k in items), context)
    )

text = text[:data_end] + "\n".join(added) + "\n" + text[data_end:]
with open(path, "w") as f:
    f.write(text)

box = plate.Shape
print("TRUTH Plate", round(box.Area, 4), "of which top", round(box.Faces[[f.CenterOfMass.z for f in box.Faces].index(5.0)].Area, 4))
print("TRUTH Peg", round(peg.Shape.Area, 4))
