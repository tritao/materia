package app;

import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.process.MissionCellAdapters.CellCollisionSnapshotCapture;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.process.session.AssemblyRobot;
import materia.process.session.MissionPlayer;
import materia.project.scene.ProjectSceneId;
import materia.robot.model.Actuator;
import materia.robot.runtime.RobotRuntimeCompiler;

@:access(materia.process.session.MissionPlayer)
@:access(materia.process.session.MissionHandling)
@:access(materia.process.session.MissionWelding)
@:access(materia.motion.robot.ManipulatorMotion)
@:access(materia.motion.robot.PlanExecutor)
@:access(materia.process.WeldingPlanRunner)
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim.runtime.SimulationRuntime)
@:access(materia.robot.control.CellSignalBus)
@:access(app.EditorApp)
@:access(materia.process.session.CellSignals)
@:access(materia.robot.runtime.RuntimeRobotAdapter)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
class ProjectSourceTestSupport {
  /** The CAD bridge snapshot behind a mission's collision capture. */
  public static function heldSnapshot(capture:materia.process
    .session.CellCollisionCapture):materia.cadbridge.CellCollisionSnapshot
    return cast(capture, CellCollisionSnapshotCapture).snapshot;

  public static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  public static function singleHandlingChannel(mission:MissionPlayer):String {
    final channels:Array<String> = [];
    for (channel in mission.handling.tools.keys()) channels.push(channel);
    if (channels.length != 1) throw 'Expected one handling tool, found ${channels.length}';
    return channels[0];
  }

  public static function handlingRunner(mission:MissionPlayer, channel:String):materia.motion.robot.HandlingPlanRunner {
    final runner = mission.handling.runners.get(channel);
    if (runner == null) throw 'Handling runner "$channel" is unavailable';
    return runner;
  }

  public static function rotateVector(x:Float, y:Float, z:Float, q:Array<Float>):Array<Float> {
    final tx = 2 * (q[1] * z - q[2] * y);
    final ty = 2 * (q[2] * x - q[0] * z);
    final tz = 2 * (q[0] * y - q[1] * x);
    return [
      x + q[3] * tx + q[1] * tz - q[2] * ty,
      y + q[3] * ty + q[2] * tx - q[0] * tz,
      z + q[3] * tz + q[0] * ty - q[1] * tx
    ];
  }

  /*
   * The mobile base opens as a wheeled robot on both backends: a commanded twist rolls its chassis and
   * every part on it over the floor, the wheels spin their own ways, and wheel odometry agrees.
   */
  /**
   * The runtime's speed and torque limits on each driven joint come from its drive, not from numbers typed in with
   * the joint: the motor's maximum speed over the gearbox ratio, and its peak torque through the gearbox at its
   * efficiency. Returns what each joint compiled to, as speed then torque.
   */
  public static function checkLimitsFromDrives(session:ProjectDocumentSession, driven:Array<String>,
      label:String):Map<String, Array<Float>> {
    final definition = session.projectAssemblyDefinition;
    final physical = session.projectPhysical;
    if (definition == null || physical == null) throw '$label has no assembly to build a robot from';
    final model = AssemblySimulationBridge.toRobotModel(definition,
      physical,
      session.projectAssemblyState,
      {mobileBase: session.mobileBase}).model;
    final compiled = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    final found = Map<String, Array<Float>>();
    for (id in driven) {
      var index = -1;
      for (candidate in 0...model.joints.length) {
        if (model.joints[candidate].id == id) index = candidate;
      }
      final motors:Array<Actuator> = [];
      for (actuator in model.actuators) {
        switch actuator.transmission {
          case SimpleTransmission(joint, _, _):
            if (joint == id) motors.push(actuator);
        }
      }
      check(index >= 0 && motors.length == 1, '$label drives joint $id with exactly one motor');
      final motor = motors[0];
      final ratio = switch motor.transmission {
        case SimpleTransmission(_, ratio, _):
          Math.abs(ratio);
      };
      final speed = motor.requireRate() / ratio;
      final torque = motor.requireEffort() * ratio * motor.efficiency;
      final effective = model.joints[index].limits;
      check(effective.velocity != null && effective.effort != null && Math.abs(effective.requireVelocity() - speed)
        <= 1e-9 * speed && Math.abs(effective.requireEffort() - torque) <= 1e-9 * torque,
        '$label compiled model preserves the drive limits used by mission planning and jogging on $id');
      check(Math.abs(compiled.joints[index].requireRate() - speed) <= 1e-9 * speed
        && Math.abs(compiled.joints[index].requireEffort() - torque) <= 1e-9 * torque,
        '$label joint $id is limited to ${compiled.joints[index].requireRate()} rad/s and ${compiled.joints[index].requireEffort()} N m, its drive gives $speed and $torque');
      check(motor.drive != null && ratio > 1.0, '$label joint $id has a drive and a gearbox');
      found.set(id, [compiled.joints[index].requireRate(), compiled.joints[index].requireEffort()]);
    }
    return found;
  }

  /** Shared jaw definitions retain each occurrence's own pose through simulation construction. */
  public static function checkJawOccurrencePoses(session:ProjectDocumentSession,
      simulation:ApplicationSimulation,
      definition:AssemblyDefinition,
      state:AssemblyState,
      prefix:String):Void {
    for (id in [prefix + "/fixedJaw", prefix + "/movingJaw"]) {
      final occurrence = [for (entry in definition.occurrences) if (entry.id == id) entry][0];
      final center = session.assemblyPreviewCenter(occurrence.definition);
      if (center == null) throw "Missing jaw geometry centre";
      final expected = AssemblyFrames.transformPoint(state.worldPose(id), center[0], center[1], center[2]);
      final visuals = [for (part in simulation.assemblyParts) if (part.id == ProjectSceneId.of(id)) part];
      check(visuals.length == 1, "each jaw has one live visual: " + id);
      final part = visuals[0];
      final actual = AssemblyRobot.compose(Present.of(simulation.simulation).linkPose(part.robotIndex, part.linkIndex),
        part.offset);
      final error = Math.sqrt(Math.pow(actual.position[0] - expected.x / 1000,
        2) + Math.pow(actual.position[1] - expected.y / 1000, 2) + Math.pow(actual.position[2] - expected.z / 1000, 2));
      println('vise pose $id: CAD ${[expected.x, expected.y, expected.z]} mm; physics ${actual.position} m');
      check(error < 1e-8, 'jaw occurrence retains its CAD pose: $id, error ${error * 1000} mm');
    }
  }

  public static function requiredAssemblyDefinition(value:Null<AssemblyDefinition>):AssemblyDefinition {
    if (value == null) throw "Generated machine project has no assembly definition";
    return value;
  }
}
