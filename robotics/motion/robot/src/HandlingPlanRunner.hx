package materia.motion.robot;

import materia.motion.MotionOptions;
import materia.motion.event.EventValue;
import materia.motion.kinematics.IkTolerance;
import materia.motion.path.OrientationPolicy;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.robot.core.Robot;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Optional approach, speed, dwell and gripper parameters for `HandlingPlanRunner`. */
typedef HandlingMotionParams = {
  ?approachHeight:Float,
  ?travelSpeed:Float,
  ?contactSpeed:Float,
  ?dwell:Float,
  ?pressDepth:Float,
  ?openBeforePick:Bool,
  ?ikTolerance:IkTolerance,
  ?openReady:() -> Bool,
  ?pickupLiftAxis:Vec3
}

/**
 * Picks and places with an arm: a motion program that comes to the contact point along an approach
 * at `approachHeight`, sets the tool's hold channel there, dwells while it seals or lets go, then
 * rises again. A free-orientation tool returns home; a tool with a requested orientation remains at
 * the raised pose so a following operation can carry the held part without folding through the
 * home posture. Motion runs through `ManipulatorMotion` like every other arm program. To pick, it
 * presses `pressDepth` past the contact, as a compliant suction cup is pressed onto a part,
 * so the cup meets the part within the motion's position tolerance.
 * Without an explicit orientation the tool keeps its home Z direction and spin is free.
 * A requested orientation fixes its heading as well. Other joints, such as a mobile base's
 * wheels, hold still while the program runs.
 */
class HandlingPlanRunner implements materia.robot.autonomy.skill.HandlingRunner {
  public static inline final DEFAULT_TRAVEL_SPEED:Float = 0.3;
  public static inline final DEFAULT_CONTACT_SPEED:Float = 0.08;
  public static inline final DEFAULT_DWELL:Float = 0.4;
  public static inline final FRAME:String = "arm-base";
  /** Default vertical clearance between the grasp plane and the transport pose. */
  public static inline final DEFAULT_APPROACH_HEIGHT:Float = 0.12;
  public static inline final CARTESIAN_RESOLUTION:Float = 0.0075;
  public static inline final MAX_JOINT_JUMP:Float = 0.2;
  public static inline final ANGULAR_RESOLUTION:Float = MAX_JOINT_JUMP / 2;

  /** Physical pad placement needs the same geometric precision in study and execution. */
  public static function gripperTolerance():IkTolerance return IkTolerance(0.0001, 0.0001, 300, 0.03);

  public var configuration:Null<materia.motion.kinematics.SixAxisConfiguration> = null;
  /** The arm's home joints, in its chain order, and the tool's pose there in the base frame. */
  public final home:Array<Float>;
  public final approachHeight:Float;
  public final travelSpeed:Float;
  public final contactSpeed:Float;
  public final dwell:Float;
  public final pressDepth:Float;
  /** Open a physical gripper and allow its valve/stroke dwell before approaching a new part. */
  public final openBeforePick:Bool;
  /** Optional arm-base lift direction after sealing; approach still follows the contact normal. */
  public final pickupLiftAxis:Null<Vec3>;
  final openReady:Null<() -> Bool>;

  public static function create(robot:Robot,
      manipulator:KinematicGroup,
      eventSource:() -> {events:Array<FiredProcessEvent>, overflow:Bool},
      channel:String,
      planning:PlanningLimits,
      ?params:HandlingMotionParams):HandlingPlanRunner {
    final ikTolerance = params?.ikTolerance;
    final count = manipulator.group.count();
    planning.requireGroup(manipulator);
    final limits = planning.validation();
    final solver = ManipulatorKinematics(manipulator, 1e-8);
    final indices = [for (target in manipulator.toJointTargets([for (_ in 0...count) 0.0])) target.joint];
    final positions = robot.snapshot().setpointPositions;
    // A positioning axis stays at its current station while the arm returns
    // to its home posture. Arm coordinates remain relative to the saved pose.
    final home = [for (index in 0...count) manipulator.external[index] ? positions.get(indices[index]) : 0.0];
    // The authored poses use the home orientation. Prefer it softly where the
    // task leaves the tool free, in the ladder and its refinement alike;
    // omitted external ranges hold independent station axes.
    solver.preferredOrientation = solver.forward(home);
    final pathPlanner = StructuredJointPathPlanner(manipulator, null, null, null, {preferenceSource: solver});
    final compiler = ProgramCompiler(solver,
      limits,
      FRAME,
      {
        maxVelocity: planning.velocity,
        maxAcceleration: planning.acceleration,
        maxJerk: planning.jerk,
        jerkProvenance: planning.jerkProvenance,
        startTolerances: planning.startTolerances(0.005)
      },
      {
        cartesianResolution: CARTESIAN_RESOLUTION,
        maxJointJump: MAX_JOINT_JUMP,
        positionTolerance: 0.002,
        orientationTolerance: 0.02,
        ikTolerance: ikTolerance ?? IkTolerance(2e-3, 5e-3, 300, 0.03),
        jointPathPlanner: pathPlanner
      }) {
        planningAssumptions = planning.assumptions.copy(),
        angularResolution = ANGULAR_RESOLUTION,
        planCheck = planning.check()
      };
    final motion = ManipulatorMotion(robot, compiler, _ -> null, eventSource, indices);
    // Arm joint values are relative to the robot's starting pose.
    return HandlingPlanRunner(motion, channel, home, solver.forward(home), params);
  }

  public function new(public final motion:ManipulatorMotion,
      public final channel:String,
      home:Array<Float>,
      public final homePose:Transform3,
      ?params:HandlingMotionParams) {
    final approachHeight = params?.approachHeight ?? DEFAULT_APPROACH_HEIGHT;
    final travelSpeed = params?.travelSpeed ?? DEFAULT_TRAVEL_SPEED;
    final contactSpeed = params?.contactSpeed ?? DEFAULT_CONTACT_SPEED;
    final dwell = params?.dwell ?? DEFAULT_DWELL;
    final pressDepth = params?.pressDepth ?? 0.003;
    final openBeforePick = params?.openBeforePick ?? false;
    final openReady = params?.openReady;
    final pickupLiftAxis = params?.pickupLiftAxis;
    if (motion == null || channel == null || channel == "" || home == null
      || !(approachHeight > 0) || !(travelSpeed > 0) || !(contactSpeed > 0) || !(dwell >= 0) || !(pressDepth >= 0)
      || !Math.isFinite(approachHeight + travelSpeed + contactSpeed + dwell + pressDepth)) {
      throw "HandlingPlanRunner needs motion, a channel, a home pose and positive speeds";
    }
    this.approachHeight = approachHeight;
    this.travelSpeed = travelSpeed;
    this.contactSpeed = contactSpeed;
    this.dwell = dwell;
    this.pressDepth = pressDepth;
    this.home = home.copy();
    this.openBeforePick = openBeforePick;
    this.openReady = openReady;
    if (pickupLiftAxis != null && (!Math.isFinite(pickupLiftAxis.x) || !Math.isFinite(pickupLiftAxis.y)
      || !Math.isFinite(pickupLiftAxis.z) || pickupLiftAxis.norm() <= 0)) {
      throw "Pickup lift needs a finite nonzero direction";
    }
    this.pickupLiftAxis = pickupLiftAxis?.normalized();
  }

  public function run(contact:Vec3, hold:Bool, ?orientation:Quat, ?approach:Vec3):Void motion.run(program(contact,
    hold,
    orientation,
    approach));

  /** The program `run` executes. A fixture handoff releases at the current contact, or seals without retracting from the fixture. */
  public function program(contact:Vec3,
      hold:Bool,
      ?orientation:Quat,
      ?approach:Vec3,
      releaseAtContact:Bool = false,
      retract:Bool = true):MotionProgram {
    if (releaseAtContact && hold) throw "An in-place release cannot request a new hold";
    if (contact == null) throw "HandlingPlanRunner needs a contact point";
    final lift = approach?.normalized() ?? Vec3(0, 0, 1);
    final q = orientation ?? Quat(homePose.qx, homePose.qy, homePose.qz, homePose.qw);
    final policy = orientation == null ? OrientationPolicy.FreeAboutTool : OrientationPolicy.Fixed;
    final abovePoint = contact.add(lift.scale(approachHeight));
    final atPoint = contact.sub(lift.scale(hold ? pressDepth : 0.0));
    final above = Transform3(abovePoint.x, abovePoint.y, abovePoint.z, q.x, q.y, q.z, q.w);
    final at = Transform3(atPoint.x, atPoint.y, atPoint.z, q.x, q.y, q.z, q.w);
    var ops:Array<MotionOp> = [];
    if (hold && openBeforePick) {
      ops.push(MotionOp.SetOutput(channel, EventValue.Digital(false)));
      if (openReady == null || !openReady()) ops.push(MotionOp.Dwell(dwell));
    }
    if (!releaseAtContact) {
      ops = ops.concat([
        MotionOp.MoveL(above,
          FRAME,
          travelSpeed,
          Blend.ExactStop,
          orientation == null ? policy : OrientationPolicy.Interpolated),
        MotionOp.MoveL(at, FRAME, contactSpeed, Blend.ExactStop, policy)
      ]);
    }
    ops.push(MotionOp.SetOutput(channel, EventValue.Digital(hold)));
    ops.push(MotionOp.Dwell(dwell));
    final liftAxis = pickupLiftAxis;
    final lifted = hold && liftAxis != null ? contact.add(liftAxis.scale(approachHeight)) : abovePoint;
    final retreat = Transform3(lifted.x, lifted.y, lifted.z, q.x, q.y, q.z, q.w);
    if (retract) ops.push(MotionOp.MoveL(retreat, FRAME, contactSpeed, Blend.ExactStop, policy));
    if (orientation == null && retract) {
      ops.push(MotionOp.MoveJ(MoveTarget.JointTarget(home),
        MotionOptions(), Blend.ExactStop));
    }
    return MotionProgram(ops, configuration);
  }

  /** Derive a step's approach while retaining the tool's actuation policy. */
  public function withApproachDistance(distance:Float):HandlingPlanRunner {
    return derive(distance, travelSpeed, contactSpeed, pickupLiftAxis);
  }

  public function withContactSpeed(speed:Float):HandlingPlanRunner {
    return derive(approachHeight, travelSpeed, speed, pickupLiftAxis);
  }

  public function withTravelSpeed(speed:Float):HandlingPlanRunner {
    return derive(approachHeight, speed, contactSpeed, pickupLiftAxis);
  }

  /** Lift a sealed side grip clear of its support before transporting the part. */
  public function withPickupLift(axis:Vec3):HandlingPlanRunner {
    if (axis == null || !Math.isFinite(axis.x) || !Math.isFinite(axis.y) || !Math.isFinite(axis.z) || axis.norm() <= 0)
      throw "Pickup lift needs a finite nonzero direction";
    return derive(approachHeight, travelSpeed, contactSpeed, axis.normalized());
  }

  function derive(height:Float, travel:Float, contact:Float, liftAxis:Null<Vec3>):HandlingPlanRunner {
    final result = HandlingPlanRunner(motion,
      channel,
      home,
      homePose,
      {
        approachHeight: height,
        travelSpeed: travel,
        contactSpeed: contact,
        dwell: dwell,
        pressDepth: pressDepth,
        openBeforePick: openBeforePick,
        openReady: openReady,
        pickupLiftAxis: liftAxis
      });
    result.configuration = configuration;
    return result;
  }

  public function update(dtSeconds:Float):Void motion.update(dtSeconds);
  public function abort():Void motion.abort();
  public function running():Bool return motion.running;
  public function completed():Bool return motion.completed;
  public function failure():Null<String> return motion.failure;
}
