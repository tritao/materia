package materia.process;

import materia.motion.kinematics.IkTolerance;
import materia.motion.path.OrientationPolicy;
import materia.process.ContactProbeRunner.ContactProbeRequest;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Optional air-margin, roll-search, and initial-lift settings for `ProbePosePlanner`. */
typedef ProbePoseOptions = {
  ?airMargin:Float,
  ?rolls:Int,
  ?initialLift:Float
}

private typedef ProbePreparationRequest = {
  var point:Vec3;
  var outward:Vec3;
  var normalTravel:Float;
  var start:Array<Float>;
  var contactOffset:Float;
  var airMargin:Float;
  var rolls:Int;
  var initialLift:Float;
  var discover:Bool;
}

/** Prepare a normal contact search with checked air access and a reachable bounded sensing corridor. */
class ProbePosePlanner {
  public function new(public final motion:ProbeMotionPlanner) {
    if (motion == null) throw "Probe pose preparation needs a checked motion planner";
  }
  static function orientations(outward:Vec3, current:Quat, rolls:Int):Array<Quat> {
    final z = outward.scale(-1);
    final preferred = current.rotate(Vec3(1, 0, 0));
    final projected = preferred.sub(z.scale(preferred.dot(z)));
    final fallback = Math.abs(z.x) < 0.9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0);
    final x = projected.norm() > 1e-8 ? projected.normalized() : fallback.sub(z.scale(fallback.dot(z))).normalized();
    final y = z.cross(x);
    final base = Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]);
    final result = [for (i in 0...rolls) base.multiply(Quat.fromAxisAngle(Vec3(0, 0, 1), 2 * Math.PI * i / rolls))];
    result.sort((a, b) -> std.Comparison.compare(a.angularDistance(current), b.angularDistance(current)));
    return result;
  }

  /** Candidate screening only: a clear endpoint does not authorize the approach trajectory. */
  public function hasClearApproachConfiguration(point:Vec3, outward:Vec3, normalTravel:Float, start:Array<Float>):Bool {
    return checkedApproachLift(point, outward, normalTravel, start) != null;
  }

  /** Prefer configurations reached by continuation from observed joints; global discovery remains a separate fallback. */
  public function hasClearObservedApproachConfiguration(point:Vec3,
      outward:Vec3,
      normalTravel:Float,
      start:Array<Float>):Bool {
    return observedApproachLift(point, outward, normalTravel, start) != null;
  }

  /** Additional standoff lift that lets a geometric candidate pass the inexpensive reach/clearance screen. */
  public function checkedApproachLift(point:Vec3,
      outward:Vec3,
      normalTravel:Float,
      start:Array<Float>,
      maxLift:Float = 0.04,
      airMargin:Float = 0.003):Null<Float> {
    return clearApproachLift(point, outward, normalTravel, start, true, maxLift, airMargin);
  }

  /** The corresponding lift on the observed IK branch, without global discovery. */
  public function observedApproachLift(point:Vec3,
      outward:Vec3,
      normalTravel:Float,
      start:Array<Float>,
      maxLift:Float = 0.04,
      airMargin:Float = 0.003):Null<Float> {
    return clearApproachLift(point, outward, normalTravel, start, false, maxLift, airMargin);
  }

  function clearApproachLift(point:Vec3,
      outward:Vec3,
      normalTravel:Float,
      start:Array<Float>,
      discover:Bool,
      maxLift:Float,
      airMargin:Float):Null<Float> {
    if (point == null || outward == null || Math.abs(outward.norm() - 1) > 1e-8
      || !Math.isFinite(normalTravel) || normalTravel < 0 || start == null || start.length != motion.arm.group.count()
      || !Math.isFinite(maxLift) || maxLift < 0 || maxLift > 0.04 || !Math.isFinite(airMargin) || !(airMargin
      > 0)) {
      throw "Probe candidate screening needs a unit normal, observed joints and finite search bounds";
    }
    final current = motion.arm.tcpPose(start).rotation();
    final fullTolerance = motion.compiler.ikTolerance;
    // This is a cheap candidate screen, not the proof of a probe motion. A
    // free-about-tool solve tests the constrained position and wire axis while
    // avoiding sixteen full-orientation solves for every lattice point. The
    // selected points still go through prepareChecked, which searches rolls,
    // plans the air move and proves the complete sensing corridor. A global
    // screen gets one free-roll sample; exhaustive branch search belongs to
    // the selected point, not every lattice candidate.
    final screenTolerance = IkTolerance(fullTolerance.position,
      fullTolerance.orientation,
      Math.min(64, fullTolerance.maxIterations).toInt(),
      fullTolerance.damping,
      fullTolerance.candidateSeparation);
    for (lift in [0.0, 0.005, 0.01, 0.02, 0.04]) {
      if (lift > maxLift + 1e-9) break;
      final at = point.add(outward.scale(normalTravel + airMargin + lift + motion.airPoseReserve));
      final targets = [for (rotation in orientations(outward, current, 16)) Transform3.from(at, rotation)];
      for (q in axisGoals(targets[0], start,
        discover, 1, screenTolerance)) {
        if (axisMatches(q, at, outward) && motion.violation(q) == null) return lift;
      }
      // Try every roll on the observed branch before paying for global branch discovery.
      for (target in targets) {
        final q = motion.inverse.solvePose(target, start, motion.compiler.ikTolerance);
        if (q != null && motion.violation(q) == null) return lift;
      }
    }
    return null;
  }

  function axisGoals(target:Transform3,
      start:Array<Float>, discover:Bool, maxCandidates:Int = 12, ?tolerance:IkTolerance):Array<Array<Float>> {
    // EAIK solves fixed orientations. The shared roll grid below supplies
    // that freedom; do not route a supported arm back through numeric IK.
    if ((motion.inverse is materia.motion.robot.EaikKinematics)) return [];
    final solveTolerance = tolerance ?? motion.compiler.ikTolerance;
    if (discover) {
      return motion.inverse.sampleCandidates(target,
        maxCandidates,
        solveTolerance,
        OrientationPolicy.FreeAboutTool);
    }
    final q = motion.inverse.solvePose(target, start, solveTolerance, OrientationPolicy.FreeAboutTool);
    return q == null ? [] : [q];
  }

  function axisMatches(q:Array<Float>, point:Vec3, outward:Vec3):Bool {
    final actual = motion.arm.tcpPose(q);
    final inward = actual.rotation().rotate(Vec3(0, 0, 1));
    final angle = Math.acos(Math.max(-1.0, Math.min(1.0, inward.dot(outward.scale(-1)))));
    return actual.translation().sub(point).norm() <= motion.compiler.ikTolerance.position
      && angle <= motion.compiler.ikTolerance.orientation;
  }

  /** Wire +Z points inward; roll is chosen by reach and clearance, nearest the observed torch orientation first. */
  public function prepare(point:Vec3,
      outward:Vec3,
      normalTravel:Float,
      start:Array<Float>,
      contactOffset:Float,
      ?options:ProbePoseOptions):ContactProbeRequest {
    return prepareChecked({
      point: point,
      outward: outward,
      normalTravel: normalTravel,
      start: start,
      contactOffset: contactOffset,
      airMargin: options?.airMargin ?? 0.003,
      rolls: options?.rolls ?? 16,
      initialLift: options?.initialLift ?? 0.0,
      discover: true
    });
  }

  /** Local refinement must not trigger global discovery when a checked continuation fails. */
  public function prepareObserved(point:Vec3,
      outward:Vec3,
      normalTravel:Float,
      start:Array<Float>,
      contactOffset:Float,
      ?options:ProbePoseOptions):ContactProbeRequest {
    return prepareChecked({
      point: point,
      outward: outward,
      normalTravel: normalTravel,
      start: start,
      contactOffset: contactOffset,
      airMargin: options?.airMargin ?? 0.003,
      rolls: options?.rolls ?? 16,
      initialLift: options?.initialLift ?? 0.0,
      discover: false
    });
  }

  function prepareChecked(request:ProbePreparationRequest):ContactProbeRequest {
    final point = request.point;
    final outward = request.outward;
    final normalTravel = request.normalTravel;
    final start = request.start;
    final contactOffset = request.contactOffset;
    final airMargin = request.airMargin;
    final rolls = request.rolls;
    final initialLift = request.initialLift;
    final discover = request.discover;
    if (point == null || outward == null || Math.abs(outward.norm() - 1) > 1e-8 || !Math.isFinite(normalTravel)
      || normalTravel < 0 || start == null || start.length != motion.arm.group.count() || !Math.isFinite(airMargin)
      || !(airMargin > 0) || !Math.isFinite(initialLift) || initialLift < 0 || initialLift > 0.04 || rolls < 1
      || rolls > 64) {
      throw "Probe pose preparation needs a unit plane normal, observed joints and finite search bounds";
    }
    final current = motion.arm.tcpPose(start).rotation();
    final candidates = orientations(outward, current, rolls);
    final reasons:Array<String> = [];
    function note(error:Exception):Void {
      final reason = '$error';
      if (reasons.length < 8 && !reasons.contains(reason)) reasons.push(reason);
    }
    // The CAD uncertainty sets the farthest possible contact plane. A low
    // standoff can still put the torch housing into a neighbouring member, so
    // try bounded extra lifts. Extend the commanded sensing distance by the
    // same lift: this moves the start pose outward without widening the
    // uncertainty interval the probe is allowed to search.
    final lifts = [initialLift];
    for (lift in [0.0, 0.005, 0.01, 0.02, 0.04]) {
      if (lift > initialLift + 1e-9) lifts.push(lift);
    }
    for (lift in lifts) {
      final standoff = airMargin + lift;
      final approachPoint = point.add(outward.scale(normalTravel + standoff + motion.airPoseReserve));
      final distance = 2 * normalTravel + standoff + motion.airPoseReserve;
      for (pass in 0...(discover ? 2 : 1)) {
        // The contact task fixes the wire axis; a clear reachable roll is a choice,
        // not an extra orientation constraint. Lock the selected actual pose below.
        final axisTarget = Transform3.from(approachPoint, candidates[0]);
        for (q in axisGoals(axisTarget, start, pass != 0)) {
          try {
            if (!axisMatches(q, approachPoint, outward)
              || motion.violation(q) != null) {
              throw "Probe axis candidate is outside the task or clearance bounds";
            }
            final checked = pass == 0 ? motion.observedApproachJoints(q, start) : motion.approachJoints(q, start);
            if (!motion.corridorReachable(checked.endJoints,
              outward.scale(-1), distance)) {
              throw "Probe sensing corridor leaves the reachable IK branch";
            }
            return ContactProbeRequest(motion.arm.tcpPose(checked.endJoints), outward.scale(-1), distance, {
              coarseSpeed: 0.01,
              fineSpeed: 0.0005,
              backoff: 0.002,
              contactOffset: contactOffset,
              approachJoints: checked.endJoints
            });
          } catch (error:Exception) note(error);
        }
        // Position-only candidates keep search cheap when they work. If none
        // survives the checked route, try the explicit tool rolls on the same
        // branch first, then on globally discovered branches.
        for (rotation in candidates) {
          try {
            final approach = Transform3.from(approachPoint, rotation);
            final checked = pass == 0 ? motion.observedApproach(approach, start) : motion.approach(approach, start);
            // Contact is not yet localized, so a nominal contact move could penetrate the real plane.
            // Check corridor kinematics here; CAD region screening and measured servo/brake checks own obstruction checks.
            if (!motion.corridorReachable(checked.endJoints,
              outward.scale(-1), distance)) {
              throw "Probe sensing corridor leaves the reachable IK branch";
            }
            return ContactProbeRequest(approach, outward.scale(-1), distance, {
              coarseSpeed: 0.01,
              fineSpeed: 0.0005,
              backoff: 0.002,
              contactOffset: contactOffset,
              approachJoints: checked.endJoints
            });
          } catch (error:Exception) note(error);
        }
      }
    }
    throw 'Probe has no checked reachable normal orientation: ${reasons.join("; ")}';
  }
}
