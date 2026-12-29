package materia.process;

import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.PathRequest;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PosePrimitive;
import materia.motion.path.PoseWaypoint;
import materia.motion.planner.JointPathSamples;
import materia.motion.robot.CandidateProblem.CandidateSamplingOptions;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.StructuredJointPathPlanner;
import materia.process.WeldCorner.WristLimits;
import materia.process.skill.WeldPlan;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.ClearanceWorld;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** Optional approach speed, restart offset, air clearance, and orientation policy for `WeldPathProblem`. */
typedef WeldPathProblemOptions = {
  ?approachSpeed:Float,
  ?startDistance:Float,
  ?airClearance:Float,
  ?orientationPolicy:OrientationPolicy
}

/** Optional sampling, clearance, entry/exit checks, weights, and kinematics preferences for `WeldPathProblem.select`. */
typedef WeldPathSelectOptions = {
  ?sampling:CandidateSamplingOptions,
  ?clearance:ClearanceWorld,
  ?entryCheck:(Array<Float>, Array<Float>) -> Null<ClearanceViolation>,
  ?exitCheck:(Array<Float>) -> Null<ClearanceViolation>,
  ?retreatJoints:Array<Float>,
  ?weights:Array<Float>,
  ?rollWeight:Float,
  ?preferences:ManipulatorKinematics
}

/** Authored geometry for one weld alternative. Construction performs no IK or
 * collision queries. select delegates the complete problem to the shared ladder;
 * timing and process engagement remain the caller's responsibilities. */
class WeldPathProblem {
  final styles:Array<Int>;
  final approachSpeed:Float;
  final airClearance:Float;
  public final orientationPolicy:OrientationPolicy;
  public final seam:PosePath;
  public final path:PosePath;
  public final sections:Array<PosePath>;
  public final phases:Array<WeldPathPhase>;
  public final seamOffset:Float;
  public final seamLength:Float;
  /** Distance in the original seam where this execution begins. */
  public final startDistance:Float;
  public final fullSeamLength:Float;
  public final seamEnd:Float;
  public final burnbackEnd:Float;
  public final lift:Transform3;
  public final approach:Transform3;
  public final retreat:Transform3;
  final contactSegments:Array<{from:Vec3, to:Vec3}>;

  public function new(public final plan:WeldPlan,
      final wrist:WristLimits,
      styles:Array<Int>,
      frame:String,
      ?options:WeldPathProblemOptions) {
    final approachSpeed = options?.approachSpeed ?? 0.05;
    final startDistance = options?.startDistance ?? 0.0;
    final airClearance = options?.airClearance ?? 0.0;
    final orientationPolicy = options?.orientationPolicy;
    if (plan == null || wrist == null || styles == null || styles.length != plan.segments.length || frame == null
      || frame == "" || !Math.isFinite(approachSpeed) || approachSpeed <= 0 || !Math.isFinite(airClearance)
      || airClearance < 0) {
      throw "Weld path problem requires a plan, corner styles, task frame and approach speed";
    }
    for (style in styles) {
      if (style < 0 || style >= WeldCorner.STYLES) throw "Unknown weld corner style";
    }
    this.approachSpeed = approachSpeed;
    this.airClearance = airClearance;
    this.styles = styles.copy();
    this.orientationPolicy = orientationPolicy ?? OrientationPolicy.FreeAboutTool;
    final authored = PosePath(frame,
      WeldingPlanRunner.pathOf(plan, plan.parameters.travelSpeed, wrist, styles, this.orientationPolicy));
    if (!Math.isFinite(startDistance) || startDistance < 0
      || startDistance >= authored.length()) {
      throw "Weld restart distance lies outside the authored seam";
    }
    this.startDistance = startDistance;
    fullSeamLength = authored.length();
    seam = startDistance == 0 ? authored : ProcessPathSlice.from(authored, startDistance);
    seamLength = seam.length();
    final last = plan.stop();
    final start = seam.poseAt(0);
    final stop = last;
    final restartFrame = start;
    final nearEntry = displaced(restartFrame, -plan.parameters.approach);
    final nearExit = displaced(last, -plan.parameters.approach);
    approach = clearAir(nearEntry, startDistance == 0 ? plan.segments[0].open : openAtOf(plan, start), airClearance);
    retreat = clearAir(nearExit, plan.segments[plan.segments.length - 1].open, airClearance);
    final entryLines:Array<PosePrimitive> = [];
    if (airClearance > 0) entryLines.push(lineWith(approach, nearEntry, approachSpeed, this.orientationPolicy));
    entryLines.push(lineWith(nearEntry, start, approachSpeed, this.orientationPolicy));
    lift = displaced(last, -WeldPathPlanner.LIFT);
    final groups:Array<{phase:WeldPathPhase, path:PosePath}> = [
      {phase: Approach, path: PosePath(frame, entryLines)},
      {phase: Weld, path: seam},
      {
        phase: Burnback,
        path: PosePath(frame,
          [lineWith(stop, lift, Math.max(WeldPathPlanner.LIFT / plan.parameters.burnback, 0.01),
          this.orientationPolicy)])
      }
    ];
    seamOffset = groups[0].path.length();
    seamEnd = seamOffset + seamLength;
    burnbackEnd = seamEnd + groups[2].path.length();
    // Exact process stops remain even if neighboring tangents/speeds agree.
    // A short approach may place the retreat inside the burnback lift: preserve
    // the resulting reverse travel rather than replacing it with one line.
    if (materia.motion.path.PoseMath.distance(lift, retreat) > 1e-12) {
      final exitLines:Array<PosePrimitive> = [];
      if (airClearance > 0) {
        if (materia.motion.path.PoseMath.distance(lift,
          nearExit) > 1e-12) {
          exitLines.push(lineWith(lift, nearExit, approachSpeed, this.orientationPolicy));
        }
        exitLines.push(lineWith(nearExit, retreat, approachSpeed, this.orientationPolicy));
      } else {
        exitLines.push(lineWith(lift, retreat, approachSpeed, this.orientationPolicy));
      }
      groups.push({phase: Retreat, path: PosePath(frame, exitLines)});
    }
    final primitives:Array<PosePrimitive> = [];
    sections = [];
    phases = [];
    for (group in groups) {
      for (primitive in group.path.primitives) primitives.push(primitive);
      for (section in ProgramCompiler.timingSections(group.path)) {
        sections.push(section.path);
        phases.push(group.phase);
      }
    }
    path = PosePath(frame, primitives);
    contactSegments = [for (segment in plan.segments) {
      from: Vec3(segment.start.translation().x, segment.start.translation().y, segment.start.translation().z),
      to: Vec3(segment.stop.translation().x,
        segment.stop.translation().y,
        segment.stop.translation().z)
    }];
  }

  public function cornerStyles():ReadonlyArray<Int> return styles;

  /** Explicit geometric air route along the CAD seam's open side. Selection
   * must still check the complete entry, route and retreat against the cell. */
  public function withAirClearance(distance:Float):WeldPathProblem return WeldPathProblem(plan,
    wrist,
    styles,
    path.frameId,
    {
      approachSpeed: approachSpeed,
      startDistance: startDistance,
      airClearance: distance,
      orientationPolicy: orientationPolicy
    });

  static function openAtOf(plan:WeldPlan, pose:Transform3):Null<Vec3> {
    final point = Vec3(pose.x, pose.y, pose.z);
    var nearest = Math.POSITIVE_INFINITY;
    var result:Null<Vec3> = null;
    for (segment in plan.segments) {
      final from = segment.start.translation();
      final direction = segment.stop.translation().sub(from);
      final length2 = direction.dot(direction);
      final fraction = length2 == 0 ? 0.0 : Math.max(0.0, Math.min(1.0, point.sub(from).dot(direction) / length2));
      final distance = point.sub(from.add(direction.scale(fraction))).norm();
      if (distance <= nearest) {
        nearest = distance;
        result = segment.open;
      }
    }
    return result;
  }

  static function clearAir(pose:Transform3, open:Null<Vec3>, distance:Float):Transform3 {
    if (distance == 0) return pose;
    if (open == null || open.norm() < 1e-12) throw "Air entry requires a declared seam open side";
    final offset = open.normalized().scale(distance);
    return Transform3(pose.x + offset.x, pose.y + offset.y, pose.z + offset.z, pose.qx, pose.qy, pose.qz,
      pose.qw);
  }

  /** Resume the same authored geometry; corner turns and weave phase stay at
   * their original coordinates rather than being regenerated from a shorter plan. */
  public function recovery(distance:Float):WeldPathProblem return WeldPathProblem(plan,
    wrist,
    styles,
    path.frameId,
    {
      approachSpeed: approachSpeed,
      startDistance: distance,
      airClearance: airClearance,
      orientationPolicy: orientationPolicy
    });

  /** The opposite travel alternative, preserving each physical corner style. */
  public function reversed():WeldPathProblem {
    final reversedStyles = [WeldCorner.AROUND];
    for (index in 1...styles.length) reversedStyles.push(styles[styles.length - index]);
    return WeldPathProblem(plan.reversed(), wrist, reversedStyles, path.frameId, {
      approachSpeed: approachSpeed,
      startDistance: 0.0,
      airClearance: airClearance,
      orientationPolicy: orientationPolicy
    });
  }

  /** Author a corner alternative as geometry, without enumerating roll/entry
   * solves or compiling candidate programs. */
  public function withCornerStyles(alternative:Array<Int>):WeldPathProblem return WeldPathProblem(plan,
    wrist,
    alternative,
    path.frameId,
    {
      approachSpeed: approachSpeed,
      startDistance: 0.0,
      airClearance: airClearance,
      orientationPolicy: orientationPolicy
    });

  /** Select this complete geometry from the measured robot state. The default
   * leaves the approach start free; external lattice/rules and motion weights
   * remain explicit inputs from the cell/process. No candidate is timed. */
  public function select(group:KinematicGroup,
      request:PathRequest,
      ?options:WeldPathSelectOptions):Array<JointPathSamples> {
    return selectWithCost(group, request, options).curves;
  }

  public function selectWithCost(group:KinematicGroup,
      request:PathRequest,
      ?options:WeldPathSelectOptions):WeldPathSelection {
    final samplingOptions = options?.sampling ?? CandidateSamplingOptions(8, 3, 8, false);
    final clearance = options?.clearance;
    final entryCheck = options?.entryCheck;
    final exitCheck = options?.exitCheck;
    final retreatJoints = options?.retreatJoints;
    final weights = options?.weights;
    final rollWeight = options?.rollWeight ?? 0.0;
    var source = options?.preferences;
    if (source == null) {
      source = ManipulatorKinematics(group);
      source.preferTargetOrientation = true;
      source.limitClearance = WeldPathPlanner.limitClearance(group);
    }
    final planner = StructuredJointPathPlanner(group,
      samplingOptions,
      null,
      clearance,
      {
        retreat: retreatJoints,
        weights: weights,
        rollWeight: rollWeight,
        preferenceSource: source,
        contactPose: contact,
        contactGuard: contactNeighborhood
      });
    final curves = planner.planSections(sections, request, null, entryCheck, exitCheck);
    final cost = planner.selectionCost;
    if (cost == null) throw "Weld joint path selection produced no cost";
    return WeldPathSelection(this, curves, cost);
  }

  /** Geometric contact permission, evaluated at actual TCP poses in the task
   * frame. It also covers the nearby approach and burnback lift. */
  public function contact(pose:Transform3):Bool return contactNeighborhood(pose, 0.0);

  /** Distance to a fixed seam is 1-Lipschitz in TCP position. */
  public function contactNeighborhood(pose:Transform3, displacement:Float):Bool {
    if (!Math.isFinite(displacement) || displacement < 0 || displacement > WeldPathPlanner.CONTACT_ZONE) return false;
    final point = Vec3(pose.x, pose.y, pose.z);
    for (segment in contactSegments) {
      final direction = segment.to.sub(segment.from);
      final length2 = direction.dot(direction);
      final fraction = length2 == 0 ? 0.0 : Math.max(0.0,
        Math.min(1.0, point.sub(segment.from).dot(direction) / length2));
      if (point.sub(segment.from.add(direction.scale(fraction))).norm()
        <= WeldPathPlanner.CONTACT_ZONE - displacement) {
        return true;
      }
    }
    return false;
  }

  /** One global sample grid, retaining every primitive boundary and timing stop. */
  public function request(start:Array<Float>,
      tolerance:IkTolerance,
      jump:Array<Float>,
      velocity:Array<Float>,
      resolution:Float = WeldPathPlanner.STEP,
      ?acceleration:Array<Float>,
      fixedProcessFeed:Bool = true):PathRequest {
    if (!Math.isFinite(resolution) || resolution <= 0) throw "Weld sample resolution must be finite and positive";
    final distances:Array<Float> = [];
    final poses:Array<Transform3> = [];
    final freedoms:Array<OrientationPolicy> = [];
    final feeds:Array<Float> = [];
    final fixedFeeds:Array<Bool> = [];
    var offset = 0.0;
    for (sectionIndex in 0...sections.length) {
      final section = sections[sectionIndex];
      var local = 0.0;
      for (primitive in section.primitives) {
        // The outgoing primitive owns the common geometric knot.
        if (distances.length > 0) {
          distances.pop();
          poses.pop();
          freedoms.pop();
          feeds.pop();
          fixedFeeds.pop();
        }
        final length = primitive.length();
        final pieces = materia.motion.path.PoseSampling.pieces(primitive, resolution);
        for (piece in 0...pieces + 1) {
          final at = piece == pieces ? length : length * piece / pieces;
          distances.push(offset + local + at);
          poses.push(primitive.waypointAt(at).pose);
          freedoms.push(primitive.orientationPolicy());
          feeds.push(Math.min(primitive.speedLimit(),
            phases[sectionIndex] == Weld ? plan.parameters.travelSpeed : primitive.speedLimit()));
          fixedFeeds.push(fixedProcessFeed && phases[sectionIndex] == Weld);
        }
        local += length;
      }
      distances[distances.length - 1] = offset + section.length();
      offset += section.length();
    }
    return PathRequest(distances,
      poses,
      start,
      tolerance,
      jump,
      velocity,
      {
        maxCandidates: 48,
        freedoms: freedoms,
        drives: acceleration == null
          ? null : materia.motion.kinematics.PathDriveLimits(acceleration, feeds, null, fixedFeeds)
      });
  }

  static function displaced(frame:Transform3, distance:Float):Transform3 {
    final point = frame.translation().add(frame.rotation().rotate(Vec3(0, 0, 1)).scale(distance));
    return Transform3(point.x, point.y, point.z, frame.rotation().x, frame.rotation().y, frame.rotation().z,
      frame.rotation().w);
  }

  static function lineWith(from:Transform3,
      to:Transform3,
      speed:Float,
      orientationPolicy:OrientationPolicy):PoseLine return PoseLine(PoseWaypoint(from,
    WeldingPlanRunner.PATH_TOLERANCE,
    0.01),
    PoseWaypoint(to, WeldingPlanRunner.PATH_TOLERANCE, 0.01),
    orientationPolicy,
    0.1,
    speed);
}

/** Engagement phase for each stopped timing section of a joined weld problem. */
enum WeldPathPhase {
  Approach;
  Weld;
  Burnback;
  Retreat;
}

/** One complete geometric choice and its ladder objective; no timing artifact. */
class WeldPathSelection {
  public function new(public final problem:WeldPathProblem, public final curves:Array<JointPathSamples>,
      public final cost:Float) {
    if (problem == null
      || curves == null || !Math.isFinite(cost)) {
      throw "Weld selection requires a finite complete route";
    }
  }
}
