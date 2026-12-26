package cadbridge.bim;

import CadKit;
import bimkit.geometry.LiveModel;
import cadbridge.process.FaceBridge;
import cadkit.Face;
import processkit.work.Provenance;
import processkit.work.SourceKind;
import processkit.work.WorkSurface;
import processkit.work.WorkSurfaceId;
import spatialkit.Vec3;

/**
 * Converts a `LiveModel` wall's side face into a `WorkSurface`. Hosted
 * windows/doors are already boolean-cut out of the wall solid by
 * `bimkit.geometry` (`BlueprintCompiler` opening tools), so they surface as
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
    final target = sideNormal == null ? new Vec3(0.0, 1.0, 0.0) : sideNormal.normalized();
    final shape = live.element(wallId).shape();
    final faces = shape.faces();
    var chosen:Null<Face> = null;
    var bestDot = -2.0;
    for (i in 0...faces.count()) {
      final candidate = faces.at(i);
      if (candidate.surfaceKind() == CadKit.SurfaceKind.Plane) {
        final normalValue = candidate.normal();
        final normal = new Vec3(normalValue.get_x(), normalValue.get_y(), normalValue.get_z()).normalized();
        final dot = normal.dot(target);
        if (dot > bestDot) {
          if (chosen != null) chosen.close();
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
      if (chosen != null) chosen.close();
      throw "Wall bridge could not find a side face matching the requested normal";
    }
    final provenance = new Provenance(wallId, SourceKind.Design);
    final surface = FaceBridge.toWorkSurface(chosen, id, frameId, provenance, null, 0.001);
    chosen.close();
    return surface;
  }
}
