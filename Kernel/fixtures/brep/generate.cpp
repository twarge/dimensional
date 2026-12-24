#include <BRepTools.hxx>
#include <BRep_Builder.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <BRepPrimAPI_MakeCone.hxx>
#include <BRepPrimAPI_MakeTorus.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <GeomAPI_PointsToBSpline.hxx>
#include <GeomAPI_Interpolate.hxx>
#include <Geom_BSplineCurve.hxx>
#include <TColgp_HArray1OfPnt.hxx>
#include <gp_Elips.hxx>
#include <gp_Circ.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopExp_Explorer.hxx>
#include <GProp_GProps.hxx>
#include <BRepGProp.hxx>
#include <Bnd_Box.hxx>
#include <BRepBndLib.hxx>
#include <TopExp.hxx>
#include <TopTools_IndexedMapOfShape.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <STEPControl_Writer.hxx>
#include <TopTools_FormatVersion.hxx>
#include <BRepBuilderAPI_MakeSolid.hxx>
#include <cstdio>
#include <string>
static void put(const char* name, const TopoDS_Shape& s) {
  BRepTools::Write(s, (std::string(name) + ".brp").c_str());
  { STEPControl_Writer w; w.Transfer(s, STEPControl_AsIs); w.Write((std::string("step/") + name + ".step").c_str()); }
  GProp_GProps g; BRepGProp::VolumeProperties(s, g);
  Bnd_Box box; BRepBndLib::AddOptimal(s, box, false);
  double x0,y0,z0,x1,y1,z1; box.Get(x0,y0,z0,x1,y1,z1);
  TopTools_IndexedMapOfShape faces, solids; TopExp::MapShapes(s, TopAbs_FACE, faces); TopExp::MapShapes(s, TopAbs_SOLID, solids);
  printf("%s volume %.6f faces %d solids %d box %.4f %.4f %.4f %.4f %.4f %.4f\n", name, g.Mass(), faces.Extent(), solids.Extent(), x0,y0,z0,x1,y1,z1);
}
static TopoDS_Shape moved(const TopoDS_Shape& s, double x, double y, double z, double deg) {
  gp_Trsf r; r.SetRotation(gp_Ax1(gp_Pnt(0,0,0), gp_Dir(1,1,0)), deg * M_PI / 180);
  gp_Trsf t; t.SetTranslation(gp_Vec(x,y,z));
  return s.Moved(TopLoc_Location(t * r));
}
int main() {
  TopoDS_Shape box = BRepPrimAPI_MakeBox(10, 20, 30).Shape();
  put("box", box);
  put("cylinder", BRepPrimAPI_MakeCylinder(5, 12).Shape());
  put("sphere", BRepPrimAPI_MakeSphere(7).Shape());
  put("cone", BRepPrimAPI_MakeCone(6, 2, 9).Shape());
  put("torus", BRepPrimAPI_MakeTorus(10, 3).Shape());
  { BRepFilletAPI_MakeFillet f(box); for (TopExp_Explorer e(box, TopAbs_EDGE); e.More(); e.Next()) f.Add(2.0, TopoDS::Edge(e.Current())); put("filleted", f.Shape()); }
  { BRepFilletAPI_MakeChamfer f(box); for (TopExp_Explorer e(box, TopAbs_EDGE); e.More(); e.Next()) f.Add(1.5, TopoDS::Edge(e.Current())); put("chamfered", f.Shape()); }
  { TopoDS_Shape c = BRepPrimAPI_MakeCylinder(gp_Ax2(gp_Pnt(5,10,-1), gp_Dir(0,0,1)), 3, 40).Shape(); put("drilled", BRepAlgoAPI_Cut(box, c).Shape()); }
  { TopoDS_Shape c = BRepPrimAPI_MakeCylinder(gp_Ax2(gp_Pnt(5,10,15), gp_Dir(1,0,0)), 4, 20).Shape(); put("bossed", BRepAlgoAPI_Fuse(box, c).Shape()); }
  { gp_Elips e(gp_Ax2(gp_Pnt(0,0,0), gp_Dir(0,0,1)), 8, 5);
    TopoDS_Face f = BRepBuilderAPI_MakeFace(BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(e)).Wire()).Face();
    put("elliptic", BRepPrimAPI_MakePrism(f, gp_Vec(0,0,6)).Shape()); }
  { // a lofted solid: circle to a larger offset circle to an ellipse; B-spline sides
    BRepOffsetAPI_ThruSections loft(true, false);
    loft.AddWire(BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(gp_Pnt(0,0,0), gp_Dir(0,0,1)), 5))).Wire());
    loft.AddWire(BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(gp_Pnt(2,0,8), gp_Dir(0,0,1)), 8))).Wire());
    loft.AddWire(BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(gp_Elips(gp_Ax2(gp_Pnt(0,1,16), gp_Dir(0,0,1)), 6, 3))).Wire());
    loft.Build(); put("lofted", loft.Shape()); }
  { // a revolved spline profile
    Handle(TColgp_HArray1OfPnt) pts = new TColgp_HArray1OfPnt(1, 4);
    pts->SetValue(1, gp_Pnt(4,0,0)); pts->SetValue(2, gp_Pnt(7,0,3)); pts->SetValue(3, gp_Pnt(5,0,7)); pts->SetValue(4, gp_Pnt(8,0,10));
    GeomAPI_Interpolate in(pts, false, 1e-6); in.Perform();
    BRepBuilderAPI_MakeWire w;
    w.Add(BRepBuilderAPI_MakeEdge(in.Curve()));
    w.Add(BRepBuilderAPI_MakeEdge(gp_Pnt(8,0,10), gp_Pnt(0,0,10)));
    w.Add(BRepBuilderAPI_MakeEdge(gp_Pnt(0,0,10), gp_Pnt(0,0,0)));
    w.Add(BRepBuilderAPI_MakeEdge(gp_Pnt(0,0,0), gp_Pnt(4,0,0)));
    TopoDS_Face f = BRepBuilderAPI_MakeFace(w.Wire()).Face();
    put("vase", BRepPrimAPI_MakeRevol(f, gp_Ax1(gp_Pnt(0,0,0), gp_Dir(0,0,1))).Shape()); }
  { // a compound of placed solids, the way a STEP import of a board component comes
    TopoDS_Compound c; BRep_Builder b; b.MakeCompound(c);
    b.Add(c, moved(box, 40, 0, 0, 30));
    b.Add(c, moved(BRepPrimAPI_MakeCylinder(5, 12).Shape(), 0, 50, 0, 90));
    TopoDS_Compound inner; b.MakeCompound(inner);
    b.Add(inner, moved(BRepPrimAPI_MakeSphere(4).Shape(), 0, 0, 30, 45));
    b.Add(c, moved(inner, 5, 5, 5, 120));
    put("placed", c); }
  { put("movedbox", moved(box, 3, 4, 5, 60)); }
  { gp_Trsf m; m.SetMirror(gp_Ax2(gp_Pnt(0,0,0), gp_Dir(1,0,0))); put("mirroredbox", BRepBuilderAPI_Transform(BRepPrimAPI_MakeCone(6, 2, 9).Shape(), m, true).Shape()); }
  { TopoDS_Shape sp = BRepPrimAPI_MakeSphere(gp_Pnt(5,10,15), 4).Shape(); put("hollow", BRepAlgoAPI_Cut(box, sp).Shape()); }
  { Handle(TColgp_HArray1OfPnt) pts = new TColgp_HArray1OfPnt(1, 5);
    pts->SetValue(1, gp_Pnt(6,0,0)); pts->SetValue(2, gp_Pnt(2,5,0)); pts->SetValue(3, gp_Pnt(-5,3,0)); pts->SetValue(4, gp_Pnt(-4,-4,0)); pts->SetValue(5, gp_Pnt(3,-6,0));
    GeomAPI_Interpolate in(pts, true, 1e-6); in.Perform();
    TopoDS_Face f = BRepBuilderAPI_MakeFace(BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(in.Curve())).Wire()).Face();
    put("periodic", BRepPrimAPI_MakePrism(f, gp_Vec(0,0,4)).Shape()); }
  { TopoDS_Shape c = BRepPrimAPI_MakeCylinder(5, 12).Shape(); BRepMesh_IncrementalMesh m(c, 0.5);
    put("meshed", c);
    BRepTools::Write(c, "meshed1.brp", false, false, TopTools_FormatVersion_VERSION_1);
    BRepTools::Write(c, "meshed2.brp", false, false, TopTools_FormatVersion_VERSION_2);
    BRepTools::Write(c, "meshedtri1.brp", true, false, TopTools_FormatVersion_VERSION_1);
    BRepTools::Write(c, "meshedtri2.brp", true, false, TopTools_FormatVersion_VERSION_2); }
}
