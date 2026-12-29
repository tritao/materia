package materia.process.simulation;

import materia.robot.runtime.RobotRuntime;

import std.Int64;
import materia.process.tool.WeldArcModel.WeldArcConfig;
import materia.process.tool.WeldArcModel;
import materia.process.tool.WeldSensor.WeldReading;
import materia.process.tool.WeldSensor;
import materia.process.tool.WeldWork;
import materia.robot.execution.ProcessEventValue;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationStepObserver;

/** Where the simulated torch is mounted on its robot and how its wire points in the link frame. */
typedef SimulatedWelderMount = {
  robotIndex:Int,
  linkIndex:Int,
  tipPosition:Array<Float>,
  wireDirection:Array<Float>
};

/** Robot runtime channels and sensor id bound to a `SimulatedWelder`. */
typedef SimulatedWelderIo = {
  arcChannel:String,
  wireSpeedChannel:String,
  voltageChannel:String,
  sensorId:String
};

/**
 * A MIG/MAG welder on one link of a simulated robot, worked by its channels as a real supply is: the arc
 * (digital), the wire speed (metres per minute) and the voltage (volts). After each step it finds where the wire
 * tip is, asks the grounded work how far away that is, lets `WeldArcModel` say what the circuit does (see there for
 * the arc, the current and voltage, touch and faults) and publishes the result as one `tool_weld` frame on its
 * sensor, as the suction tool publishes its vacuum.
 *
 * **Geometry.** The physics engine reports contacts of the robot's collision shapes, and the wire is not one of
 * them: it is a few millimetres of metal beyond the nozzle, and the arc strikes across a gap, which a contact
 * would not report. So the welder asks the work itself, in the world frame: the distance of the wire tip from
 * the grounded solids (`WeldWork.distance`) and a ray along the wire (`WeldWork.ray`). The work is convex solids
 * on the links that carry them (`GroundedWork`), so it follows them when they move.
 *
 * The tip is the tool point: `tipPosition` and `wireDirection` are in the frame of the link that carries the torch
 * (metres), the direction being the torch's +Z, along the wire out of the nozzle.
 *
 * Add it to the simulation as a step observer; it acts after each step. Its arc channel is not a `keepOnStop`
 * channel, so a stop or a fault takes it to its safe value, off, and the arc goes out.
 */
class SimulatedWelder implements SimulationStepObserver {
  public final robotIndex:Int;
  public final linkIndex:Int;
  public final arcChannel:String;
  public final wireSpeedChannel:String;
  public final voltageChannel:String;
  public final sensorId:String;
  public final model:WeldArcModel;
  /** The supply is on and healthy; clear it to model a dropout of the mains or the gas. */
  public var supplyReady:Bool = true;
  /** Optional device supply; its real feedback also controls the bead model. */
  public var supply:Null<SimulationWelderSupply> = null;
  var deviceReading:WeldReading = WeldSensor.idle();

  final work:materia.process.tool.GroundedWork;
  final tipPosition:Array<Float>;
  final wireDirection:Array<Float>;
  var sequence:Int = 0;
  var lastTimestampNs:Null<Int64> = null;

  public function new(public final simulation:Simulation,
      public final runtime:RobotRuntime,
      mount:SimulatedWelderMount,
      work:WeldWork,
      io:SimulatedWelderIo,
      config:WeldArcConfig) {
    if (simulation == null || runtime == null || mount == null || io == null
      || mount.robotIndex < 0 || mount.linkIndex < 0 || work == null
      || mount.tipPosition == null || mount.tipPosition.length != 3
      || mount.wireDirection == null || mount.wireDirection.length != 3
      || io.arcChannel == null || io.wireSpeedChannel == null || io.voltageChannel == null || io.sensorId
      == null) {
      throw "Simulated welder needs a simulation, robot, link, tip, wire direction, work, channels and sensor";
    }
    final length = Math.sqrt(mount.wireDirection[0]
      * mount.wireDirection[0] + mount.wireDirection[1] * mount.wireDirection[1] + mount.wireDirection[2]
      * mount.wireDirection[2]);
    if (!(length > 0)) throw "Simulated welder needs a wire direction";
    this.robotIndex = mount.robotIndex;
    this.linkIndex = mount.linkIndex;
    this.arcChannel = io.arcChannel;
    this.wireSpeedChannel = io.wireSpeedChannel;
    this.voltageChannel = io.voltageChannel;
    this.sensorId = io.sensorId;
    this.work = materia.process.tool.GroundedWork().addWork(work);
    this.tipPosition = mount.tipPosition.copy();
    this.wireDirection = [for (axis in mount.wireDirection) axis / length];
    this.model = WeldArcModel(config);
  }

  /** The latest reading. */
  public function reading():WeldReading return supply == null ? model.reading : deviceReading;

  /** Metal deposited on a grounded workpiece extends its electrical contact geometry. */
  public function addWork(work:WeldWork):Void this.work.addWork(work);

  /** Where the wire tip is now, in the world frame, in metres. */
  public function tip():Array<Float> {
    final link = simulation.linkPose(robotIndex, linkIndex);
    return place(link.position, link.rotation, tipPosition);
  }

  /** The wire speed the channel commands now, in metres per minute. */
  public function wireSpeed():Float return Math.max(0.0, analog(wireSpeedChannel));

  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    final previous = lastTimestampNs;
    lastTimestampNs = sourceTimestampNs;
    // Source time is monotonic across resets; a session reset (which calls `reset`) starts over from zero.
    final dt = previous == null ? 0.0 : Math.max(0.0, Int64.toFloat(Int64.sub(sourceTimestampNs, previous)) * 1.0e-9);
    final link = simulation.linkPose(robotIndex, linkIndex);
    final tip = place(link.position, link.rotation, tipPosition);
    final wire = turn(link.rotation, wireDirection);
    final activeSupply = supply;
    if (activeSupply != null) {
      final touching = work.distance(tip[0], tip[1], tip[2]) <= WeldArcModel.STRIKE_REACH;
      final ahead = work.ray(tip[0], tip[1], tip[2], wire[0], wire[1], wire[2], WeldArcModel.STRIKE_REACH);
      deviceReading = activeSupply.observe(dt,
        sourceTimestampNs,
        supplyReady && (touching || ahead <= WeldArcModel.STRIKE_REACH));
      return;
    }
    final reading = model.step(dt,
      WeldArcInput(arcCommanded: digital(arcChannel),
      wireSpeed: Math.max(0.0, analog(wireSpeedChannel)),
      voltageSet: analog(voltageChannel),
      supplyReady:,
      tipDistance: work.distance(tip[0], tip[1], tip[2]),
      wireDistance: work.ray(tip[0], tip[1], tip[2], wire[0], wire[1], wire[2], WeldArcModel.STRIKE_REACH)));
    // Geometry above comes from this completed physics tick. Observer time controls the
    // process integration, but the observation timestamp belongs to the sampled physics clock.
    final snapshot = runtime.snapshot();
    runtime.publishSensorFrame(sensorId,
      WeldSensor.values(reading),
      Int64.ofInt(++sequence),
      snapshot.sourceTimestampNs,
      runtime.endpoint.sourceClockId());
  }

  /** The session reset restored the robot's channels: forget the arc and any fault. */
  public function reset():Void {
    model.reset();
    supply?.reset();
    lastTimestampNs = null;
  }

  function digital(channel:String):Bool return switch runtime.channelValue(channel) {
    case Digital(value):
      value;
    case _:
      throw 'Welder channel "$channel" is not digital';
  };

  function analog(channel:String):Float return switch runtime.channelValue(channel) {
    case Analog(value):
      value;
    case _:
      throw 'Welder channel "$channel" is not analog';
  };

  static function place(position:Array<Float>, rotation:Array<Float>, local:Array<Float>):Array<Float> {
    final moved = turn(rotation, local);
    return [position[0] + moved[0], position[1] + moved[1], position[2] + moved[2]];
  }

  /** `v` turned by the xyzw quaternion `q`. */
  static function turn(q:Array<Float>, v:Array<Float>):Array<Float> {
    final x = q[0];
    final y = q[1];
    final z = q[2];
    final w = q[3];
    final tx = 2 * (y * v[2] - z * v[1]);
    final ty = 2 * (z * v[0] - x * v[2]);
    final tz = 2 * (x * v[1] - y * v[0]);
    return [v[0] + w * tx + y * tz - z * ty, v[1] + w * ty + z * tx - x * tz, v[2] + w * tz + x * ty - y * tx];
  }
}
