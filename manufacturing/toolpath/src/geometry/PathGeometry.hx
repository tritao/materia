package materia.toolpath.geometry;

import materia.spatial.Vec3;
/** Authored toolpath primitive. All coordinates and lengths are metres. */
enum PathGeometry {
  Line(start:Vec3, end:Vec3);
  Arc(center:Vec3, radius:Float, startAngle:Float, sweepAngle:Float);
  Circular(center:Vec3, radius:Float, startAngle:Float, sweepAngle:Float, plane:ArcPlane, axialRise:Float);
  /**
    Two local XY station curves in the setup's wire frame. Pairing is by
    arc-length fraction; the common path length is the longer side.
   **/
  Ruled(a:PathGeometry, b:PathGeometry);
}
