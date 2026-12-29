package materia.cad.sheetmetal;

import drawingkit.dxf.Segment;

import materia.cad.sheetmetal.FlatDomain.FlatOwner;
import materia.sheetmetal.BoundaryOrigin;
import spatialkit.Vec2;

/** Exact finding geometry is expressed in the report's exported flat plane. */
enum SheetCheckGeometry {
  Material(owner:FlatOwner, outline:WallOutline);
  BendMark(bend:Int, line:Segment);
  BendEnd(bend:Int, position:Vec2);
  Boundary(identity:String, origin:BoundaryOrigin, curve:Segment);
}
