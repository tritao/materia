package materia.cadbridge.bim;

import CadKit;
import materia.bim.geometry.LiveModel;
import materia.cad.Face;
import materia.cadbridge.process.FaceBridge;
import materia.process.work.Provenance;
import materia.process.work.SourceKind;
import materia.process.work.WorkSurface;
import materia.process.work.WorkSurfaceId;
import materia.spatial.Vec3;

/**
 * Converts a `LiveModel` wall's side face into a `WorkSurface`. Hosted
 * windows/doors are already boolean-cut out of the wall solid by
 * `materia.bim.geometry` (`BlueprintCompiler` opening tools), so they surface as
 * `FaceBridge` exclusions automatically: one inner wire, and so one exclusion,
 * per opening. BimKit uses millimeter dimensions, so geometry is scaled by
 * 1/1000 into RobotKit's meters.
 */
class WallBridge {
  public static function wallToWorkSurface(live:LiveModel,
      wallId:String,
      id:WorkSurfaceId,
      frameId:String,
      ?sideNormal:Vec3):WorkSurface {
    if (live == null || wallId == null || wallId == "") throw "Wall bridge requires a live model and a wall id";
    final target = sideNormal?.normalized() ?? Vec3(0.0, 1.0, 0.0);
    final shape = live.element(wallId).shape();
    final faces = shape.faces();
    var chosen:Null<Face> = null;
    var bestDot = -2.0;
    for (i in 0...faces.count()) {
      final candidate = faces.at(i);
      if (candidate.surfaceKind() == CadKit.SurfaceKind.Plane) {
        final normalValue = candidate.normal();
        final normal = Vec3(normalValue.get_x(), normalValue.get_y(), normalValue.get_z()).normalized();
        final dot = normal.dot(target);
        if (dot > bestDot) {
          chosen?.close();
          chosen = candidate;
          bestDot = dot;
        } else {
          candidate.close();
        }
      } else {
        candidate.close();
      }
    }
    if (chosen == null || bestDot < 0.99) {
      chosen?.close();
      throw "Wall bridge could not find a side face matching the requested normal";
    }
    final provenance = Provenance(wallId, SourceKind.Design);
    final surface = FaceBridge.toWorkSurface(chosen, id, frameId, provenance, null, 0.001);
    chosen.close();
    return surface;
  }
}
