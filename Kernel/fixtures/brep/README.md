# BREP samples

Small shapes written by OpenCascade 8.0.1 for the tests of `src/brep.rs`, each made by
`generate.cpp` here (build it against any OpenCascade; it writes the `.brp` files beside it
and prints each one's volume, face count and bounds, which the tests hold the reader to).
`meshedtri1` and `meshedtri2` are the same cylinder as `meshed` in the two older versions of
the format. Nothing here comes from anyone's model.

`chained` is the one sample not from `generate.cpp`: two 10 × 20 × 30 boxes in a compound,
written by FreeCAD's Python (`Part.makeBox`, then `rotate` and `translate` in turn, then
`Part.makeCompound` and `exportBrep`), so that each box is placed by a location made of
several others, one after another. The first is turned 60° about (1, 1, 0), moved by
(3, 4, 5), turned 30° about the same axis and moved by (40, 0, 0); the second is moved by
(0, 50, 0) and turned 90° about z. OpenCascade measures the pair at 12000 mm³, 12 faces,
from (−70, −19.048, −2.3874) to (81.048, 17.1652, 30).

`slab`, `stepped` and `post` are three shapes FreeCAD stored in `Tests/Fixtures/Blends.FCStd`
(its `Pad`, `Boss` and `Shaft`; see `Tests/Fixtures/blends.py`, which prints the edges FreeCAD
numbers on them), for the test that finds an edge FreeCAD numbers on the solid as it is built
here.

`leaned` is the shape FreeCAD stored for `Leaned` in `Tests/Fixtures/PartDesign3.FCStd`
(`Leaned.Shape.brp`, unchanged; see `Tests/Fixtures/partdesign3.py`): a square swept along
a line and an arc with its binormal kept, 60 mm³. It stands in for a pipe the sweep here
cannot make, and springrep reads it but cannot draw it, which the test that uses it holds.
At 213 KB it is the largest file here, because its faces are OpenCascade's B-spline
approximations of the sweep.
