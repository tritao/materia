package processkit;

import spatialkit.Transform3;
import spatialkit.Vec3;

/** CAD joint prior, independent of the pass offset or woven torch reference. */
class WeldJointGeometry {
  public final start:Vec3;
  public final stop:Vec3;
  public final faceA:Vec3;
  public final faceB:Vec3;

  public function new(start:Vec3, stop:Vec3, faceA:Vec3, faceB:Vec3) {
    if (start == null || stop == null || faceA == null || faceB == null || stop.sub(start).norm() < 1e-6
      || faceA.norm() < 1e-6 || faceB.norm() < 1e-6) {
      throw "Tracked welding needs CAD joint endpoints and two faces";
    }
    this.start = start;
    this.stop = stop;
    this.faceA = faceA.normalized();
    this.faceB = faceB.normalized();
    var tangent = stop.sub(start).normalized();
    if (Math.abs(tangent.dot(this.faceA)) > 1e-5 || Math.abs(tangent.dot(this.faceB)) > 1e-5
      || this.faceA.cross(this.faceB).norm() < 0.2) {
      throw "CAD joint faces must constrain its transverse intersection";
    }
  }

  public function transformed(frame:Transform3):WeldJointGeometry
    return new WeldJointGeometry(frame.transformPointVec(start), frame.transformPointVec(stop),
      frame.transformVectorVec(faceA), frame.transformVectorVec(faceB));

  public function reversed():WeldJointGeometry return new WeldJointGeometry(stop, start, faceA, faceB);
}
