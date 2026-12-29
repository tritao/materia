package materia.process;

import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Optical mounting geometry, independent of the observed surface or IK solver. */
class WeldLaserView {
  /** A transverse sheet through the wire axis is unchanged by a half-turn.
   * Otherwise only the authored viewing side preserves its physical plane. */
  public static function rolls(tcpCamera:Transform3, cameraNormal:Vec3, sheetOffset:Float):Array<Float> {
    if (tcpCamera == null || cameraNormal == null || !Math.isFinite(sheetOffset)
      || Math.abs(cameraNormal.norm() - 1.0) > 1e-6) {
      throw "Laser viewing alternatives require calibrated mounting geometry";
    }
    final normal = tcpCamera.transformVectorVec(cameraNormal);
    final offset = sheetOffset + normal.dot(tcpCamera.translation());
    return Math.abs(normal.z) < 1e-8 && Math.abs(offset) < 1e-8 ? [0.0, Math.PI] : [0.0];
  }
}
