package motionkit.robot;

import motionkit.MotionOptions;
import motionkit.event.EventValue;
import motionkit.kinematics.IkTolerance;
import motionkit.path.OrientationPolicy;
import motionkit.program.Blend;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.program.MoveTarget;
import robotkit.core.Robot;
import robotkit.execution.FiredProcessEvent;
import robotkit.manipulation.KinematicGroup;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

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
class HandlingPlanRunner implements robotkit.autonomy.skill.HandlingRunner {
  public static inline var DEFAULT_TRAVEL_SPEED:Float = 0.3;
  public static inline var DEFAULT_CONTACT_SPEED:Float = 0.08;
  public static inline var DEFAULT_DWELL:Float = 0.4;
  public static inline var FRAME:String = "arm-base";
  /** Default vertical clearance between the grasp plane and the transport pose. */
  public static inline var DEFAULT_APPROACH_HEIGHT:Float = 0.12;
  public static inline var CARTESIAN_RESOLUTION:Float = 0.0075;
  public static inline var MAX_JOINT_JUMP:Float = 0.2;
  public static inline var ANGULAR_RESOLUTION:Float = MAX_JOINT_JUMP / 2;

  /** Physical pad placement needs the same geometric precision in study and execution. */
  public static function gripperTolerance():IkTolerance return new IkTolerance(0.0001, 0.0001, 300, 0.03);

  public final motion:ManipulatorMotion;
  public final channel:String;
  public var configuration:Null<motionkit.kinematics.SixAxisConfiguration> = null;
  /** The arm's home joints, in its chain order, and the tool's pose there in the base frame. */
  public final home:Array<Float>;
  public final homePose:Transform3;
  public final approachHeight:Float;
  public final travelSpeed:Float;
  public final contactSpeed:Float;
  public final dwell:Float;
  public final pressDepth:Float;
  /** Open a physical gripper and allow its valve/stroke dwell before approaching a new part. */
  public final openBeforePick:Bool;
  /** Optional arm-base lift direction after sealing; approach still follows the contact normal. */
  public final pickupLiftAxis:Null<Vec3>;
  final openReady:Null<Void->Bool>;

  public static function create(robot:Robot,
      manipulator:KinematicGroup,
      eventSource:Void-> {events:Array<FiredProcessEvent>, overflow:Bool},
      channel:String,
      planning:PlanningLimits,
      ?approachHeight:Float = DEFAULT_APPROACH_HEIGHT,
      ?travelSpeed:Float = DEFAULT_TRAVEL_SPEED,
      ?contactSpeed:Float = DEFAULT_CONTACT_SPEED,
      ?dwell:Float = DEFAULT_DWELL,
      ?pressDepth:Float = 0.003,
      openBeforePick:Bool = false,
      ?ikTolerance:IkTolerance,
      ?openReady:Void->Bool):HandlingPlanRunner {
    var count = manipulator.group.count();
    planning.requireGroup(manipulator);
    var limits = planning.validation();
    var solver = new ManipulatorKinematics(manipulator, 1e-8);
    var indices = [for (target in manipulator.toJointTargets([for (_ in 0...count) 0.0])) target.joint];
    var positions = robot.snapshot().setpointPositions;
    // A positioning axis stays at its current station while the arm returns
    // to its home posture. Arm coordinates remain relative to the saved pose.
    var home = [for (index in 0...count) manipulator.external[index] ? positions.get(indices[index]) : 0.0];
    // The authored poses use the home orientation. Prefer it softly where the
    // task leaves the tool free, in the ladder and its refinement alike;
    // omitted external ranges hold independent station axes.
    solver.preferredOrientation = solver.forward(home);
    var pathPlanner = new StructuredJointPathPlanner(manipulator, null, null, null, 8, false, null, null, null, 0,
      solver);
    var compiler = new ProgramCompiler(solver,
      limits,
      FRAME,
      planning.velocity,
      planning.acceleration,
      planning.jerk,
      planning.jerkProvenance,
      planning.startTolerances(0.005),
      null,
      CARTESIAN_RESOLUTION,
      MAX_JOINT_JUMP,
      0.002,
      0.02,
      ikTolerance == null ? new IkTolerance(2e-3, 5e-3, 300, 0.03) : ikTolerance,
      pathPlanner);
    compiler.planningAssumptions = planning.assumptions.copy();
    compiler.angularResolution = ANGULAR_RESOLUTION;
    compiler.planCheck = planning.check();
    var motion = new ManipulatorMotion(robot, compiler, _ -> null, eventSource, indices);
    // Arm joint values are relative to the robot's starting pose.
    return new HandlingPlanRunner(motion,
      channel,
      home,
      solver.forward(home),
      approachHeight,
      travelSpeed,
      contactSpeed,
      dwell,
      pressDepth,
      openBeforePick,
      openReady);
  }

  public function new(motion:ManipulatorMotion,
      channel:String,
      home:Array<Float>,
      homePose:Transform3,
      approachHeight:Float,
      travelSpeed:Float,
      contactSpeed:Float,
      dwell:Float,
      pressDepth:Float,
      openBeforePick:Bool = false,
      ?openReady:Void->Bool,
      ?pickupLiftAxis:Vec3) {
    if (motion == null || channel == null || channel.length == 0 || home == null
      || !(approachHeight > 0) || !(travelSpeed > 0) || !(contactSpeed > 0) || !(dwell >= 0) || !(pressDepth >= 0)
      || !Math.isFinite(approachHeight + travelSpeed + contactSpeed + dwell + pressDepth))
      throw "HandlingPlanRunner needs motion, a channel, a home pose and positive speeds";
    this.motion = motion;
    this.channel = channel;
    this.home = home.copy();
    this.homePose = homePose;
    this.approachHeight = approachHeight;
    this.travelSpeed = travelSpeed;
    this.contactSpeed = contactSpeed;
    this.dwell = dwell;
    this.pressDepth = pressDepth;
    this.openBeforePick = openBeforePick;
    this.openReady = openReady;
    if (pickupLiftAxis != null && (!Math.isFinite(pickupLiftAxis.x) || !Math.isFinite(pickupLiftAxis.y)
      || !Math.isFinite(pickupLiftAxis.z) || pickupLiftAxis.norm() <= 0))
      throw "Pickup lift needs a finite nonzero direction";
    this.pickupLiftAxis = pickupLiftAxis == null ? null : pickupLiftAxis.normalized();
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
    var lift = approach == null ? new Vec3(0, 0, 1) : approach.normalized();
    var q = orientation == null ? new Quat(homePose.qx, homePose.qy, homePose.qz, homePose.qw) : orientation;
    var policy = orientation == null ? OrientationPolicy.FreeAboutTool : OrientationPolicy.Fixed;
    var abovePoint = contact.add(lift.scale(approachHeight));
    var atPoint = contact.sub(lift.scale(hold ? pressDepth : 0.0));
    var above = new Transform3(abovePoint.x, abovePoint.y, abovePoint.z, q.x, q.y, q.z, q.w);
    var at = new Transform3(atPoint.x, atPoint.y, atPoint.z, q.x, q.y, q.z, q.w);
    var ops:Array<MotionOp> = [];
    if (hold && openBeforePick) {
      ops.push(MotionOp.SetOutput(channel, EventValue.Digital(false)));
      if (openReady == null || !openReady()) ops.push(MotionOp.Dwell(dwell));
    }
    if (!releaseAtContact) ops = ops.concat([
      MotionOp.MoveL(above,
        FRAME,
        travelSpeed,
        Blend.ExactStop,
        orientation == null ? policy : OrientationPolicy.Interpolated),
      MotionOp.MoveL(at, FRAME, contactSpeed, Blend.ExactStop, policy)
    ]);
    ops.push(MotionOp.SetOutput(channel, EventValue.Digital(hold)));
    ops.push(MotionOp.Dwell(dwell));
    var liftAxis = pickupLiftAxis;
    var lifted = hold && liftAxis != null ? contact.add(liftAxis.scale(approachHeight)) : abovePoint;
    var retreat = new Transform3(lifted.x, lifted.y, lifted.z, q.x, q.y, q.z, q.w);
    if (retract) ops.push(MotionOp.MoveL(retreat, FRAME, contactSpeed, Blend.ExactStop, policy));
    if (orientation == null && retract) ops.push(MotionOp.MoveJ(MoveTarget.JointTarget(home),
      new MotionOptions(), Blend.ExactStop));
    return new MotionProgram(ops, configuration);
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
    var result = new HandlingPlanRunner(motion,
      channel,
      home,
      homePose,
      height,
      travel,
      contact,
      dwell,
      pressDepth,
      openBeforePick,
      openReady,
      liftAxis);
    result.configuration = configuration;
    return result;
  }

  public function update(dtSeconds:Float):Void motion.update(dtSeconds);
  public function abort():Void motion.abort();
  public function running():Bool return motion.running;
  public function completed():Bool return motion.completed;
  public function failure():Null<String> return motion.failure;
}
