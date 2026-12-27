package processkit.session;

import motionkit.axis.MotionAxisBlueprint;
import motionkit.robot.MotionSystem;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.StepperSlip;
import robotkit.runtime.EncoderMonitor;
import robotkit.simulation.Simulation;

/**
 * A mission robot's startup: the joints with a home switch are homed one after another before the first step runs. A robot
 * without home switches is ready at once.
 */
internal class MissionHoming {
  /** The motion system that homes the robot's switched joints, or null when it has none. */
  public private(set) var system:Null<MotionSystem> = null;
  /** Homing was commanded, which waits for every home switch to report. */
  public private(set) var started:Bool = false;
  /** Every home axis is referenced, or the robot has none. */
  public private(set) var complete:Bool = false;
  final robot:AssemblyRobot;
  final simulation:Simulation;
  final robotIndex:Int;
  final timestep:Float;

  public function new(robot:AssemblyRobot, simulation:Simulation, robotIndex:Int, timestep:Float) {
    this.robot = robot;
    this.simulation = simulation;
    this.robotIndex = robotIndex;
    this.timestep = timestep;
    configure();
  }

  /** Whether homing still stands between the robot and its first step. */
  public function pending():Bool return !complete && system != null;

  /** Prepares the homing sequence of a robot whose axes are not referenced yet, at the start and after a reset. */
  public function configure():Void {
    var axes:Array<MotionAxisBlueprint> = [], axisJoints = new Map<String, Int>();
    var names = robot.robot.description().joints;
    for (joint in 0...robot.blueprint.jointCount) {
      var required = false;
      for (contact in robot.blueprint.switches) {
        if (contact.role == "home"
          && contact.joint == names[joint]) {
          required = true;
        }
      }
      if (!required) continue;
      var physical = robot.blueprint.joints[joint];
      if (physical.maxRate == null
        || physical.maxAcceleration == null) {
        throw "Mission home axis requires physical drive limits";
      }
      axes.push(new MotionAxisBlueprint(names[joint],
        [names[joint]],
        physical.lowerLimit,
        physical.upperLimit,
        physical.maxRate,
        physical.maxAcceleration,
        Math.max(physical.lowerLimit, Math.min(physical.upperLimit, 0.0)),
        [1.0],
        [0.0]));
      axisJoints.set(names[joint], joint);
    }
    started = false;
    if (axes.length == 0) {
      system = null;
      complete = true;
      return;
    }
    var encoders = new EncoderMonitor(robot.model, robot.runtime.snapshot().q.toArray());
    var slip = new StepperSlip(robot.robot.description().couplings,
      axisJoints,
      (joint, offset) -> simulation.setJointSlip(robotIndex, joint, offset));
    var view = new MotionSystem(robot.robot, new MotionSystemBlueprint(robot.model, robot.blueprint, axes, timestep));
    view.configureRuntimeHoming(robot.runtime, () -> {
      slip.rebaseAfterHoming();
      encoders.reset(robot.runtime.snapshot().q.toArray());
    }, simulation.homingSides(robotIndex));
    system = view;
    complete = false;
  }

  /** Commands homing once every home switch reports, then follows it for one tick; true once every axis is referenced. */
  public function advance():Bool {
    var active = system;
    if (complete || active == null) return true;
    if (!started) {
      var available = new Map<String, Bool>();
      for (frame in robot.robot.snapshot().sensors.toArray()) available.set(frame.sensorId, true);
      for (contact in robot.blueprint.switches) {
        if (contact.role == "home"
          && !available.exists(contact.id)) {
          return false;
        }
      }
      active.home();
      started = true;
      return false;
    }
    active.update(timestep);
    if (active.homingStatus() != "Complete") return false;
    complete = true;
    return true;
  }

  /** Stops an axis that is homing now. */
  public function abort():Void {
    var active = system;
    if (active != null && active.isMoving()) active.abort();
  }

  /** The axis being homed now, or null once homing is complete. */
  public function axis():Null<String> return !complete && system != null ? system.homingAxis() : null;

  /** What the homing sequence is doing, or null once it is complete. */
  public function phase():Null<String> return complete || system == null ? null
    : !started ? "waiting" : system.homingStatus();

  /** User-facing progress of the startup, or null once homing is complete. */
  public function label(detailed:Bool):Null<String> {
    var active = system;
    if (complete || active == null) return null;
    if (!started) return "Waiting for home switches";
    var homed = active.homingAxis();
    var tail = homed?.split("/")?.pop();
    var name = "Homing" + (tail == null ? "" : " " + tail.toUpperCase());
    if (!detailed) return name;
    var doing = switch active.homingStatus() {
      case "Seek":
        "finding switch";
      case "Backoff":
        "backing off switch";
      case "Approach":
        "locating switch edge";
      case "Return":
        "returning to home";
      default:
        "waiting for drive confirmation";
    };
    return name + " · " + doing;
  }
}
