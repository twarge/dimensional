// Volume, face count and bounding box of OpenCascade BREP files: the reference to check imports against.
#include <BRepTools.hxx>
#include <BRep_Builder.hxx>
#include <TopoDS_Shape.hxx>
#include <GProp_GProps.hxx>
#include <BRepGProp.hxx>
#include <Bnd_Box.hxx>
#include <BRepBndLib.hxx>
#include <TopExp.hxx>
#include <TopTools_IndexedMapOfShape.hxx>
#include <cstdio>
int main(int argc, char** argv) {
  for (int i = 1; i < argc; i++) {
    TopoDS_Shape s; BRep_Builder b;
    if (!BRepTools::Read(s, argv[i], b)) { printf("%s: unreadable\n", argv[i]); continue; }
    GProp_GProps g; BRepGProp::VolumeProperties(s, g);
    Bnd_Box box; BRepBndLib::AddOptimal(s, box, false);
    double x0,y0,z0,x1,y1,z1; box.Get(x0,y0,z0,x1,y1,z1);
    TopTools_IndexedMapOfShape faces; TopExp::MapShapes(s, TopAbs_FACE, faces);
    printf("%s: volume %.3f faces %d box [%.3f %.3f %.3f]…[%.3f %.3f %.3f]\n", argv[i], g.Mass(), faces.Extent(), x0,y0,z0,x1,y1,z1);
  }
}
