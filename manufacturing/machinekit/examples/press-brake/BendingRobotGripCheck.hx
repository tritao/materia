import cadkit.sheetmetal.Sheet;
import machinekit.pressbrake.planning.BackgaugeStroke;
import machinekit.pressbrake.planning.BendSequenceFailure;
import machinekit.pressbrake.planning.BendSetupResult;
import machinekit.pressbrake.planning.GripCandidateResult;
import machinekit.pressbrake.planning.GripCheck;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import machinekit.process.pressbrake.PressBendFollowTarget;
import materialkit.sheetmetal.SheetDiagnosis;
import robotkit.manipulation.IkOptions;
import robotkit.manipulation.Manipulator;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;

/** A supported grip is admitted only when one conditioned IK branch clears its whole sampled stroke. */
class BendingRobotGripCheck implements GripCheck {
  final tool:BendingToolGripCheck;
  final press:PressGeometry;
  final arm:Manipulator;
  final ready:Array<Float>;
  final baseFromPress:Transform3;
  final gripFromTcp:Transform3;
  final cellFixtures:Null<collisionkit.CollisionDescription>;
  final options:IkOptions;
  final lifts:motionkit.robot.JointLifts;
  final inverse:motionkit.robot.AnalyticIk;
  final initialFaceAUp:Null<Bool>;
  final checked:Array<BendingReachStroke> = [];
  final clamped:Array<{setup:BendSetupResult, grip:SheetGrip, gauge:BackgaugeStroke, q:Array<Float>}> = [];
  final witnesses:Array<BendSequenceFailure> = [];
  var failureDepth:Int = -1;

  public function new(tool:BendingToolGripCheck, press:PressGeometry, arm:Manipulator, ready:Array<Float>,
      baseFromPress:Transform3, gripFromTcp:Transform3, ?cellFixtures:collisionkit.CollisionDescription,
      ?initialFaceAUp:Bool) {
    this.tool = tool;
    this.press = press;
    this.arm = arm;
    this.ready = ready.copy();
    this.baseFromPress = baseFromPress;
    this.gripFromTcp = gripFromTcp;
    this.cellFixtures = cellFixtures;
    this.initialFaceAUp = initialFaceAUp;
    options = new IkOptions(0.00001, 0.0001, 250, 0.001).reaching();
    lifts = BendingRobotGeometry.lifts(arm);
    inverse = motionkit.robot.BranchIk.of(arm, new motionkit.kinematics.IkTolerance(0.00001, 0.0001, 250, 0.001));
  }

  public function checkCandidates(sheet:Sheet, setup:BendSetupResult, grips:Array<SheetGrip>,
      gauge:BackgaugeStroke):Array<GripCandidateResult> {
    return checkSamples(sheet, setup, grips, gauge, false);
  }

  public function checkClampCandidates(sheet:Sheet, setup:BendSetupResult, grips:Array<SheetGrip>,
      gauge:BackgaugeStroke):Array<GripCandidateResult>
    return checkSamples(sheet, setup, grips, gauge, true);

  function checkSamples(sheet:Sheet, setup:BendSetupResult, grips:Array<SheetGrip>, gauge:BackgaugeStroke,
      clampOnly:Bool):Array<GripCandidateResult> {
    var result = clampOnly ? tool.checkClampCandidates(sheet, setup, grips, gauge)
      : tool.checkCandidates(sheet, setup, grips, gauge);
    var stroke = setup.stroke(), station = press.station(setup.station);
    var count = clampOnly ? 1 : stroke.length;
    if (stroke.length == 0) {
      throw new SheetDiagnosis("press.robot-stroke",
        "Robot grip checking needs a sampled stroke");
    }
    var flatPickup = initialFaceAUp != null;
    for (bend in sheet.bends()) {
      if (Math.abs(stroke[0].evaluation.bend(bend.id).angle) > 1e-8) flatPickup = false;
    }
    var trials:Array<GripReachTrial> = [];
    for (i in 0...result.length) {
      if (result[i] is GripAccepted(grip)) {
        if (flatPickup && grip.faceA != initialFaceAUp) {
          result[i] = GripRejected(grip,
            new SheetDiagnosis("press.pickup-face", "The initial suction grip must face away from the source support",
            ["wall:" + grip.wall]));
          continue;
        }
        var starts = [ready.copy()], failures:Array<String> = [], branches:Array<GripReachBranch> = [];
        var first = PressBendFollowTarget.atPose(sheet, stroke[0], grip, baseFromPress, gripFromTcp);
        for (seed in BendingRobotGeometry.inverseSeeds(arm, inverse, first, ready)) starts.push(seed);
        for (seed in starts) {
          var solution = arm.solve(first, seed, options);
          if (!solution.converged) {
            addFailure(failures, 'First-pose IK residual ${solution.positionError} m/${solution.orientationError} rad');
            continue;
          }
          var limit = marginFailure(arm, solution.q),
            equivalent = BendingRobotGeometry.leastWound(arm, lifts, solution.q);
          if (limit != null) addFailure(failures, limit);
          var alternatives:Array<Array<Float>> = [];
          if (limit == null) alternatives.push(solution.q);
          if (equivalent != null) alternatives.push(equivalent);
          for (candidate in alternatives) {
            var duplicate = false;
            for (branch in branches) {
              if (sameBranch(branch.q, candidate)) duplicate = true;
            }
            if (!duplicate) branches.push(new GripReachBranch(candidate.copy(), null, true, [], 1.0, 1.0));
          }
        }
        trials.push({index: i, grip: grip, failures: failures, branches: branches});
      }
    }
    // All grips see the same press/stock pose. Keep one full collision world,
    // advance every surviving IK branch, then release it before the next sample.
    var clearance:Null<BendingReachClearance> = null;
    try {
      for (sample in 0...count) {
        var pose = stroke[sample], travel = station.ramTravel(pose.depth), survivors = 0;
        for (trial in trials) {
          for (candidate in trial.branches) {
            if (candidate.active) {
              if (sample > 0) {
                var desired = PressBendFollowTarget.atPose(sheet, pose, trial.grip, baseFromPress, gripFromTcp);
                var solution = arm.solve(desired, candidate.q, options);
                if (!solution.converged) {
                  addFailure(trial.failures,
                    'Sample $sample IK residual ${solution.positionError} m/${solution.orientationError} rad');
                  candidate.active = false;
                  continue;
                }
                candidate.q = solution.q.copy();
              }
              var limit = marginFailure(arm, candidate.q);
              if (limit != null) {
                addFailure(trial.failures, 'Sample $sample: $limit');
                candidate.active = false;
                continue;
              }
              if (clearance == null) {
                var fixtures = PressCollisionGeometry.tools(press, travel);
                for (x in clampOnly ? [gauge.registeredX] : sample == 0 ? gauge.withdrawal() : [gauge.strokeX]) {
                  for (body in PressCollisionGeometry.machineMembers(press, travel, x, gauge.r,
                    station.ramTravel(stroke[stroke.length - 1].depth))) {
                    fixtures.push(body);
                  }
                }
                clearance = new BendingReachClearance(arm, ready, baseFromPress, fixtures,
                  PressCollisionGeometry.sheet(sheet, pose), cellFixtures);
              }
              var hit = clearance.violation(candidate.q);
              if (hit != null) {
                addFailure(trial.failures, 'Sample $sample, ram $travel mm: $hit');
                candidate.active = false;
                continue;
              }
              candidate.margin = Math.min(candidate.margin, jointMargin(arm, candidate.q));
              candidate.wristSine = Math.min(candidate.wristSine, Math.abs(Math.sin(candidate.q[4])));
              candidate.joints.push(candidate.q.copy());
              survivors++;
            }
          }
        }
        if (clearance != null) {
          clearance.dispose();
          clearance = null;
        }
        if (survivors == 0) break;
      }
      if (!clampOnly) {
        var releasedState = new cadkit.sheetmetal.SheetState();
        for (bend in sheet.bends()) {
          releasedState.set(bend.id,
            bend.id == setup.bend ? setup.process.targetAngle : stroke[0].evaluation.bend(bend.id).angle);
        }
        var releasedPose = stroke[stroke.length - 1].withStateAtRoot(sheet, releasedState);
        for (trial in trials) {
          for (candidate in trial.branches) {
            if (candidate.active) {
              var target = PressBendFollowTarget.atPose(sheet, releasedPose, trial.grip, baseFromPress, gripFromTcp);
              var solution = arm.solve(target, candidate.q, options);
              if (!solution.converged) {
                addFailure(trial.failures,
                  'Opening IK residual ${solution.positionError} m/${solution.orientationError} rad');
                candidate.active = false;
                continue;
              }
              var limit = marginFailure(arm, solution.q);
              if (limit != null) {
                addFailure(trial.failures, 'Opening: $limit');
                candidate.active = false;
                continue;
              }
              candidate.opening = solution.q.copy();
              candidate.margin = Math.min(candidate.margin, jointMargin(arm, solution.q));
              candidate.wristSine = Math.min(candidate.wristSine, Math.abs(Math.sin(solution.q[4])));
            }
          }
        }
        // The robot holds its released grip until measured top. Check the returning
        // punch and every machine member, starting at the cell's unloading criterion.
        var from = Math.max(press.ramTravel.lower, setup.ramTravel - PressBrakeControlSettings.RELEASE_TRAVEL_MM);
        var intervals = Math.max(1, stroke.length - 1).toInt();
        for (sample in 0...(intervals + 1)) {
          var travel = from + (press.ramTravel.lower - from) * sample / intervals, survivors = 0;
          for (trial in trials) {
            for (candidate in trial.branches) {
              if (candidate.active) {
                var q = candidate.opening;
                if (q == null) throw "Opening branch lost its released configuration";
                if (clearance == null) {
                  var fixtures = PressCollisionGeometry.tools(press, travel);
                  for (body in PressCollisionGeometry.machineMembers(press, travel, gauge.strokeX, gauge.r,
                    setup.ramTravel)) {
                    fixtures.push(body);
                  }
                  clearance = new BendingReachClearance(arm, ready, baseFromPress, fixtures,
                    PressCollisionGeometry.sheet(sheet, releasedPose), cellFixtures);
                }
                var hit = clearance.violation(q);
                if (hit != null) {
                  addFailure(trial.failures, 'Opening sample $sample, ram $travel mm: $hit');
                  candidate.active = false;
                  continue;
                }
                survivors++;
              }
            }
          }
          if (clearance != null) {
            clearance.dispose();
            clearance = null;
          }
          if (survivors == 0) break;
        }
      }
    } catch (error:Exception) {
      clearance?.dispose();
      throw error;
    }
    for (trial in trials) {
      var accepted = false, grip = trial.grip;
      for (candidate in trial.branches) {
        if (!accepted && candidate.active && candidate.joints.length == count) {
          if (clampOnly) clamped.push({setup: setup, grip: grip, gauge: gauge, q: candidate.joints[0].copy()});
          else checked.push(new BendingReachStroke(setup, grip, gauge, candidate.joints, candidate.margin,
            candidate.wristSine, candidate.opening));
          accepted = true;
        }
      }
      if (!accepted) {
        var diagnosis = new SheetDiagnosis("press.robot-grip-reach",
          'No declared starting IK branch clears the sampled stroke: ' + trial.failures.join("; "), [
            "wall:" + grip.wall,
            'grip:${grip.center.x}/${grip.center.y}/faceA:${grip.faceA}/rotation:${grip.rotation}'
          ]);
        result[trial.index] = GripRejected(grip, diagnosis);
        recordFailure(sheet, setup, grip, diagnosis);
      }
    }
    return result;
  }

  /** Both retracted poses clear the stationary sheet and the actual clamped press. */
  public function clampApproach(sheet:Sheet, step:machinekit.pressbrake.planning.BendProgramStep, previous:SheetGrip,
      entry:ReadonlyArray<Float>):Array<Float> {
    var witness = strokeFor(step.setup, step.grip, step.gauge);
    if (witness == null) throw "Clamp pickup has no checked following branch";
    var pose = step.setup.stroke()[0],
      station = press.station(step.setup.station),
      travel = station.ramTravel(pose.depth);
    var fixtures = PressCollisionGeometry.tools(press, travel);
    for (body in PressCollisionGeometry.machineMembers(press, travel, step.gauge.registeredX, step.gauge.r,
      step.setup.ramTravel)) {
      fixtures.push(body);
    }
    var stock = PressCollisionGeometry.sheet(sheet, pose);
    var distance = motionkit.robot.HandlingPlanRunner.DEFAULT_APPROACH_HEIGHT;
    for (grip in [previous, step.grip]) {
      var contact = PressBendFollowTarget.atPose(sheet, pose, grip, baseFromPress, gripFromTcp);
      var normal = grip.frame(sheet, pose).plane.normal;
      var direction = baseFromPress.rotation().rotate(new Vec3(normal.x, normal.y, normal.z));
      var above = Transform3.from(contact.translation().add(direction.scale(distance)), contact.rotation());
      var solved = BendingHandlingReach.solveFixed(arm, grip == previous ? entry : witness.samples()[0], above,
        baseFromPress, fixtures, stock, cellFixtures);
      if (grip == step.grip) return solved;
    }
    throw "Clamp pickup approach was not checked";
  }

  /** A first-contact witness never serves as a complete-stroke certificate. */
  public function clampFor(setup:BendSetupResult, grip:SheetGrip, gauge:BackgaugeStroke):Null<ReadonlyArray<Float>> {
    for (sample in clamped) {
      if (sample.setup == setup && sample.grip == grip && sample.gauge == gauge)
        return sample.q;
    }
    return null;
  }

  /** Setup and grip identities belong to this rebuild, never to a saved cache. */
  public function strokeFor(setup:BendSetupResult, grip:SheetGrip, gauge:BackgaugeStroke):Null<BendingReachStroke> {
    for (stroke in checked) {
      if (stroke.setup == setup && stroke.grip == grip && stroke.gauge == gauge) return stroke;
    }
    return null;
  }

  /** Keep bounded deepest reach witnesses even when the sequencer fails later on press geometry. */
  public function reachFailures():ReadonlyArray<BendSequenceFailure> return witnesses;

  function recordFailure(sheet:Sheet, setup:BendSetupResult, grip:SheetGrip, diagnosis:SheetDiagnosis):Void {
    var initial = setup.stroke()[0].evaluation;
    var done = [for (bend in sheet.bends()) if (bend.id != setup.bend && initial.bend(bend.id).angle != 0) bend.id];
    done.sort((a, b) -> std.Comparison.compare(a, b));
    if (done.length < failureDepth) return;
    if (done.length > failureDepth) {
      failureDepth = done.length;
      witnesses.truncate(0);
    }
    var candidate = new BendSequenceFailure(done, setup.bend, setup.station, diagnosis, setup.orientation,
      setup.gaugeEdge, grip);
    for (stored in witnesses) {
      var held = stored.grip, orientation = stored.orientation;
      if (stored.sameReason(candidate) && held != null && orientation != null && held.wall == grip.wall
        && held.faceA == grip.faceA && held.rotation == grip.rotation
        && orientation.faceAUp == setup.orientation.faceAUp && orientation.reverse == setup.orientation.reverse
        && orientation.bedCenter == setup.orientation.bedCenter) {
        return;
      }
    }
    if (witnesses.length < 64) witnesses.push(candidate);
  }

  static function sameBranch(a:Array<Float>, b:Array<Float>):Bool {
    for (i in 0...a.length) {
      if (Math.abs(a[i] - b[i]) > 1e-4) return false;
    }
    return true;
  }

  static function addFailure(failures:Array<String>, reason:String):Void {
    if (!failures.contains(reason)) failures.push(reason);
  }

  public static function marginFailure(arm:Manipulator, q:Array<Float>):Null<String> {
    var margin = jointMargin(arm, q);
    if (margin < 0.1) return 'Joint margin $margin is below 0.1';
    var conditioning = Math.abs(Math.sin(q[4]));
    if (conditioning < 0.2) return 'Wrist conditioning $conditioning is below 0.2';
    return null;
  }

  public static function jointMargin(arm:Manipulator, q:Array<Float>):Float {
    var margin = 1.0;
    for (i in 0...6) {
      var limit = arm.group.limitsOf(i), span = limit.upper - limit.lower;
      margin = Math.min(margin, Math.min(q[i] - limit.lower, limit.upper - q[i]) / span);
    }
    return margin;
  }
}

private class GripReachBranch {
  public var q:Array<Float>;
  public var opening:Null<Array<Float>>;
  public var active:Bool;
  public var joints:Array<Array<Float>>;
  public var margin:Float;
  public var wristSine:Float;

  public function new(q:Array<Float>, opening:Null<Array<Float>>, active:Bool, joints:Array<Array<Float>>,
      margin:Float, wristSine:Float) {
    this.q = q;
    this.opening = opening;
    this.active = active;
    this.joints = joints;
    this.margin = margin;
    this.wristSine = wristSine;
  }
}

private typedef GripReachTrial = {
  var index:Int;
  var grip:SheetGrip;
  var failures:Array<String>;
  var branches:Array<GripReachBranch>;
}
