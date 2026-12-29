package materia.robot.protocol;

import RobotKitRuntime;

import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.TrajectorySegment;
import std.Int64;

/** Optional field initializer for a PlanSubmission wire message. */
typedef PlanSubmissionInit = {
  ?robotId:Int64,
  ?planId:Int64,
  ?modelRevision:Int64,
  ?calibrationRevision:Int64,
  ?requiredCapabilities:Int,
  ?startPosition:Array<Float>,
  ?startVelocity:Array<Float>,
  ?startAcceleration:Array<Float>,
  ?positionTolerances:Array<Float>,
  ?velocityTolerances:Array<Float>,
  ?accelerationTolerances:Array<Float>,
  ?endsAtRest:Bool,
  ?segments:Array<PlanSegment>,
  ?replaceAfterPlanId:Int64,
  ?replaceAfterTimeNs:Int64,
  ?jerkUnchecked:Bool,
  ?controlAcceleration:Array<Float>,
  ?pathClock:PathClockPolicyMsg
}

/** Versioned wire shape of an execution plan, including replacement metadata. */
@:wire class PlanSubmission {
  @:id(1) public var robotId:Int64;
  @:id(2) public var planId:Int64;
  @:id(3) public var modelRevision:Int64;
  @:id(4) public var calibrationRevision:Int64;
  @:id(5) public var requiredCapabilities:Int;
  @:id(6) public var startPosition:Array<Float>;
  @:id(7) public var startVelocity:Array<Float>;
  @:id(8) public var startAcceleration:Array<Float>;
  @:id(9) public var positionTolerances:Array<Float>;
  @:id(10) public var velocityTolerances:Array<Float>;
  @:id(11) public var accelerationTolerances:Array<Float>;
  @:id(12) public var endsAtRest:Bool;
  @:id(13) public var segments:Array<PlanSegment>;
  @:id(14) public var replaceAfterPlanId:Int64;
  @:id(15) public var replaceAfterTimeNs:Int64;
  @:id(16) public var jerkUnchecked:Bool;

  @:id(18) public var pathClock:Null<PathClockPolicyMsg>;

  @:optional @:id(17) public var controlAcceleration:Null<Array<Float>>;

  public function new(?init:PlanSubmissionInit) {
    this.robotId = init?.robotId ?? Int64.ofInt(0);
    this.planId = init?.planId ?? Int64.ofInt(0);
    this.modelRevision = init?.modelRevision ?? Int64.ofInt(0);
    this.calibrationRevision = init?.calibrationRevision ?? Int64.ofInt(0);
    this.requiredCapabilities = init?.requiredCapabilities ?? 0;
    this.startPosition = init?.startPosition ?? [];
    this.startVelocity = init?.startVelocity ?? [];
    this.startAcceleration = init?.startAcceleration ?? [];
    this.positionTolerances = init?.positionTolerances ?? [];
    this.velocityTolerances = init?.velocityTolerances ?? [];
    this.accelerationTolerances = init?.accelerationTolerances ?? [];
    this.endsAtRest = init?.endsAtRest ?? true;
    this.jerkUnchecked = init?.jerkUnchecked ?? false;
    this.controlAcceleration = init?.controlAcceleration;
    this.pathClock = init?.pathClock;
    this.segments = init?.segments ?? [];
    this.replaceAfterPlanId = init?.replaceAfterPlanId ?? Int64.ofInt(0);
    this.replaceAfterTimeNs = init?.replaceAfterTimeNs ?? Int64.ofInt(0);
  }

  public static function fromWorld(robotId:Int64, plan:ExecutionPlanSubmission):PlanSubmission {
    final segments = [for (segment in plan.segments) {
      final flat = [for (joint in segment.coefficients) for (coefficient in joint) coefficient];
      PlanSegment(segment.timeFromStartNs, segment.durationNs, segment.jointCount, segment.degree, flat);
    }];
    return PlanSubmission({
      robotId: robotId,
      planId: plan.planId,
      modelRevision: plan.modelRevision,
      calibrationRevision: plan.calibrationRevision,
      requiredCapabilities: plan.requiredCapabilities,
      startPosition: plan.startPosition.toArray(),
      startVelocity: plan.startVelocity.toArray(),
      startAcceleration: plan.startAcceleration.toArray(),
      positionTolerances: plan.positionTolerances.toArray(),
      velocityTolerances: plan.velocityTolerances.toArray(),
      accelerationTolerances: plan.accelerationTolerances.toArray(),
      endsAtRest: plan.endsAtRest,
      segments: segments,
      replaceAfterPlanId: plan.replaceAfterPlanId,
      replaceAfterTimeNs: plan.replaceAfterTimeNs,
      jerkUnchecked: plan.jerkUnchecked,
      controlAcceleration: plan.statedControlAcceleration(),
      pathClock: plan.pathClock == null ? null : PathClockPolicyMsg.fromWorld(plan.pathClock)
    });
  }

  public function toWorld():ExecutionPlanSubmission {
    if (segments == null || segments.length == 0 || segments.length
      > RobotKitRuntimeConstants.RK_MAX_TRAJECTORY_QUEUE_POINTS) {
      throw "Plan segment count is invalid";
    }
    final converted:Array<TrajectorySegment> = [];
    for (segment in segments) {
      if (segment == null || segment.jointCount < 1 || segment.jointCount > 64
        || segment.degree < 0 || segment.degree > 5 || segment.coefficients == null || segment.coefficients.length
        != segment.jointCount * (segment.degree + 1)) {
        throw "Plan segment coefficients are invalid";
      }
      final coefficients:Array<Array<Float>> = [];
      for (joint in 0...segment.jointCount) {
        final row:Array<Float> = [];
        for (degree in 0...(segment.degree + 1)) row.push(segment.coefficients[joint * (segment.degree + 1) + degree]);
        coefficients.push(row);
      }
      converted.push(TrajectorySegment(segment.timeFromStartNs, segment.durationNs, coefficients));
    }
    return ExecutionPlanSubmission(planId, modelRevision, calibrationRevision, requiredCapabilities, {
      position: startPosition,
      velocity: startVelocity,
      acceleration: startAcceleration
    }, converted, {
      replaceAfterPlanId: replaceAfterPlanId,
      replaceAfterTimeNs: replaceAfterTimeNs,
      positionTolerances: positionTolerances,
      velocityTolerances: velocityTolerances,
      accelerationTolerances: accelerationTolerances,
      endsAtRest: endsAtRest,
      jerkUnchecked: jerkUnchecked,
      controlAcceleration: controlAcceleration,
      purpose: materia.robot.execution.ExecutionPlanPurpose.Program,
      pathClock: pathClock?.toWorld()
    });
  }
}
