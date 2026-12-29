package materia.process;

import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** CAD joint prior, independent of the pass offset or woven torch reference. */
class WeldJointGeometry {
  public final faceA:Vec3;
  public final faceB:Vec3;

  public function new(public final start:Vec3, public final stop:Vec3, faceA:Vec3, faceB:Vec3) {
    if (start == null || stop == null || faceA == null || faceB == null || stop.sub(start).norm() < 1e-6
      || faceA.norm() < 1e-6 || faceB.norm() < 1e-6) {
      throw "Tracked welding needs CAD joint endpoints and two faces";
    }
    this.faceA = faceA.normalized();
    this.faceB = faceB.normalized();
    final tangent = stop.sub(start).normalized();
    if (Math.abs(tangent.dot(this.faceA)) > 1e-5 || Math.abs(tangent.dot(this.faceB)) > 1e-5
      || this.faceA.cross(this.faceB).norm() < 0.2) {
      throw "CAD joint faces must constrain its transverse intersection";
    }
  }

  public function transformed(frame:Transform3):WeldJointGeometry
    return WeldJointGeometry(frame.transformPointVec(start), frame.transformPointVec(stop),
      frame.transformVectorVec(faceA), frame.transformVectorVec(faceB));

  public function reversed():WeldJointGeometry return WeldJointGeometry(stop, start, faceA, faceB);
}
