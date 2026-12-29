package materia.human.facility;

import materia.human.HumanLimb;
import materia.human.HumanTargetBox;
import materia.human.action.ApproachFor;
import materia.human.action.Pick;
import materia.human.action.Place;
import materia.human.action.ReleaseLimb;
import materia.human.action.WalkTo;
import materia.human.job.HumanJob;

/** A fetch plan resolved into one HumanJob when its delivery is named. */
class FacilityFetchJob {

  public function new(public final targets:FacilityTargets, public final rackId:String, public final slotId:String) {
    targets.rackSlotPoint(rackId, slotId);
  }

  /**
   * The job: fetch the part from its slot, walk the lane, set it down at `placePoint`. The worker leans
   * over the rack's and the station's tops and closes its fingers to the part's size when the facility
   * describes them (a rack's and station's `surface`, a slot's `itemHalfExtents`); a caller may pass
   * `rackSurface`, `stationSurface`, or `part` to override or supply what the facility does not. With
   * neither, the worker stands where its shoulder reaches the point and grips plainly.
   *
   * Without a `placePoint` the part is set down at the middle of the station's surface, resting on it: the point
   * is the surface's top plus half the part's height, so the facility must describe both.
   */
  public function deliver(stationId:String,
      ?placePoint:Array<Float>,
      ?rackSurface:HumanTargetBox,
      ?stationSurface:HumanTargetBox,
      ?part:HumanTargetBox):HumanJob {
    final slot = targets.rackSlotPoint(rackId, slotId);
    if (rackSurface == null) rackSurface = targets.surfaceBox(rackId);
    if (stationSurface == null) stationSurface = targets.surfaceBox(stationId);
    if (part == null) part = targets.slotItemBox(rackId, slotId);
    if (placePoint == null) {
      if (stationSurface == null || part
        == null) {
        throw "Delivery needs a world place point, or a station surface and a part size to rest the part on";
      }
      placePoint = [
        stationSurface.center[0],
        stationSurface.center[1],
        stationSurface.center[2] + stationSurface.halfExtents[2] + part.halfExtents[2]
      ];
    }
    if (placePoint.length < 3) throw "Delivery needs a world place point";
    final route = targets.route(rackId, stationId);
    final path = FacilityWalk.routeFromFacilityRoute(route);
    final station = path[path.length - 1];
    // After placing, step back to the station so the hands leave the part.
    return HumanJob().add(ApproachFor(slot, ArmR, 1.0, false, null, rackSurface)).add(Pick(slot,
      [ArmR],
      0.35,
      part)).add(WalkTo.along(path,
      route.maximumSpeedMetersPerSecond)).add(ApproachFor(placePoint,
      ArmR,
      1.0,
      false,
      null,
      stationSurface)).add(Place(placePoint,
      [ArmR])).add(WalkTo(station,
      route.maximumSpeedMetersPerSecond)).add(ReleaseLimb(ArmR));
  }
}
