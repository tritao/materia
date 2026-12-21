package toolpathkit.geometry;


import spatialkit.Vec3;
/** Authored toolpath primitive. All coordinates and lengths are metres. */
enum PathGeometry {
  Line(start:Vec3, end:Vec3);
  Arc(center:Vec3, radius:Float, startAngle:Float, sweepAngle:Float);
  Circular(center:Vec3, radius:Float, startAngle:Float, sweepAngle:Float, plane:ArcPlane, axialRise:Float);
}
