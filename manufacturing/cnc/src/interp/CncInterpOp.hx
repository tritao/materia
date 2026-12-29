package materia.cnc.interp;

import materia.toolpath.geometry.ArcPlane;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;

/** Interpreter-only markers resolved before a shared toolpath is returned. */
enum CncInterpOp {
  Path(op:ToolpathOp);
  CutterCompStart(side:Int, radius:Float, plane:ArcPlane, provenance:Provenance);
  CutterCompEnd(provenance:Provenance);
}
