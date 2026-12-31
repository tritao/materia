package tests;

import materia.cadbridge.EndEffectorBridge;
import materia.cadbridge.EndEffectorCollision;
import materia.cadbridge.EndEffectorCollision.EndEffectorCollisionOptions;
import materia.cadbridge.robot.EndEffectorRuntimeBridge;
import materia.cadbridge.robot.EndEffectorVacuumFeedback;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import eoat.EndEffectorExample;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.fluid.pneumatic.VacuumPressureSensor;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorSet;
import materia.assembly.AssemblyFrames;
import materia.robot.core.SensorFrame;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.execution.ProcessEventValue;
import materia.robot.recording.ReplayRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.tool.SimulatedVacuum;
import materia.robot.tool.ToolGeometry;
import materia.robot.tool.ToolRuntimeSelection;
import std.Int64;

private class AirSource extends MachineComponent {
  public function new() {
    super("AIR-SOURCE", "simulation air source", "steel", true);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("couple", Mount, AssemblyFrames.axial(0, 0, 10));
    addPort({name: "air", kind: Pneumatic, role: Supply, iface: Unspecified, required: false});
    declareMass(1, Vector(0, 0, 5), materia.cad.InertiaTensor.zero());
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(10, 10, 10);
}

/** The example cup reports a proximity contact without touching other pieces. */
class EndEffectorContactMuJoCo {
  public static function main():Void {
    testCupProximity();
    testVacuumFeedback();
    println("CadBridge MuJoCo cup proximity and vacuum feedback passed");
  }

  static function testCupProximity():Void {
    final effector = EndEffectorExample.build().configuration("short");
    final options = EndEffectorCollisionOptions(10, 16, 10);
    final collision = EndEffectorCollision.pieces(effector, null, options);
    var cupIndex = -1;
    for (index in 0...collision.pieces.length) {
      if (collision.pieces[index].memberIds.contains("tool/cup")) cupIndex = index;
    }
    if (cupIndex < 0) throw "Example cup has no collision piece";
    final cup = ToolGeometry.bounds(ToolGeometry.convex([collision.pieces[cupIndex].vertices], 0));
    final tool = EndEffectorBridge.toTool(effector, "contact", null, "short/contact", options);
    final simulationHarness = SimulationHarness(0.01, 2, 1);

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobotAtPose(RobotRuntimeBlueprint(1, 0, 1),
      [0, 0, 0],
      [0, 0, 0, 1],
      {tool: tool.collision, toolLink: 0});
    final obstacle = simulationHarness.spawnBox([cup.centre.x, cup.centre.y, cup.centre.z + cup.halfExtents.z + 0.007],
      [0.005, 0.005, 0.005]);
    simulationHarness.step(Int64.ofInt(0));
    final contacts = runtime.toolProximity();
    if (contacts.length == 0) throw "Example cup proximity was not reported";
    for (contact in contacts) {
      if (contact.toolPieceIndex != cupIndex || contact.otherObject
        != obstacle.handle.rawValue) {
        throw "Proximity came from a piece other than the example cup";
      }
    }
    simulationHarness.dispose();
  }

  static function testVacuumFeedback():Void {
    final set = EndEffectorSet();
    set.addComponent("source", AirSource());
    set.mount("source", "mount");
    set.exposePort("air", "source", "air");
    set.changer("manual", "source", "couple", [{robot: "air", tool: "air"}]);
    final effector = EndEffector();
    effector.addComponent("generator", VacuumGenerator());
    effector.addComponent("sensor", VacuumPressureSensor(6));
    effector.addComponent("cup", SuctionCup(25, 18));
    effector.mount("generator", "mount");
    effector.addMemberConnector("generator", "sensor-seat", AssemblyFrames.axial(0, 0, 40));
    effector.addMemberConnector("generator", "cup-seat", AssemblyFrames.axial(0, 0, 100));
    effector.addMate("sensor-mate", "fixed", "generator", "sensor-seat", "sensor", "mount");
    effector.addMate("cup-mate", "fixed", "generator", "cup-seat", "cup", "mount");
    effector.connectPorts("generator-sensor", "generator", "vacuum", "sensor", "vacuumIn");
    effector.connectPorts("sensor-cup", "sensor", "vacuumOut", "cup", "vacuum");
    effector.exposePort("air", "generator", "air");
    effector.workingFrame("contact", "cup", "contact", true);
    set.addTool("sensed", effector);
    final bundle = EndEffectorRuntimeBridge.toRuntimeFromDesign(set, "sensed", "contact");
    final vacuumActuator = bundle.runtime.vacuum ?? throw Exception("Missing vacuum actuator");
    final vacuum = cast(vacuumActuator, SimulatedVacuum);
    final pieces = EndEffectorCollision.pieces(set.configuration("sensed"));
    var cupIndex = -1;
    for (index in 0...pieces.pieces.length) {
      if (pieces.pieces[index].memberIds.contains("tool/cup")) cupIndex = index;
    }
    if (cupIndex < 0) throw "Sensed cup has no tool piece";
    final bounds = ToolGeometry.bounds(ToolGeometry.convex([pieces.pieces[cupIndex].vertices], 0));
    final blueprint = RobotRuntimeBlueprint(1, 0, 1);
    final authored = EndEffectorRuntimeBridge.addVacuumSensorToBlueprint(set, "sensed", blueprint, 0);
    if (authored.id != bundle.bindings.vacuumSensorId || authored.kind != "tool_vacuum_kpa"
      || authored.position.get(2) <= 0) {
      throw "EOAT pressure sensor was not mounted on the flange blueprint";
    }
    final simulationHarness = SimulationHarness(0.01, 2, 1);

    final simulation = simulationHarness.simulation;
    final robot = simulation.addRobotAtPose(blueprint,
      [0, 0, 0],
      [0, 0, 0, 1],
      {
        tool: bundle.runtime.tool.collision,
        toolLink: 0,
        toolMargin: 0,
        toolGap: 0.01
      });
    final selection = ToolRuntimeSelection();
    selection.select(bundle.runtime, simulation.sourceTimestampNs(), robot.sourceClockId);
    final feedback = EndEffectorVacuumFeedback(set, "sensed", selection, bundle, robot, 55);
    feedback.attach(simulation);
    selection.apply(FiredProcessEvent(Int64.ofInt(1),
      "sensed/tool/generator.enable",
      ProcessEventValue.Digital(true),
      Int64.ofInt(1),
      Int64.ofInt(1),
      1));
    simulationHarness.spawnBox([bounds.centre.x, bounds.centre.y, bounds.centre.z + bounds.halfExtents.z + 0.007],
      [0.005, 0.005, 0.005]);
    simulationHarness.step(Int64.ofInt(2));
    final nearbyStep = simulation.stepIndex();
    final nearbyFrame = pressureFrame(robot, authored.id);
    if (nearbyFrame.values.get(0) != 0 || vacuum.isHolding() || vacuum.vacuumKpa() != 0
      || nearbyFrame.sourceClockId != robot.sourceClockId) {
      throw "Cup proximity must not produce a seal pressure";
    }
    final touchingObject = simulationHarness.spawnBox([
      bounds.centre.x,
      bounds.centre.y,
      bounds.centre.z + bounds.halfExtents.z + 0.003
    ],
      [0.005, 0.005, 0.005]);
    simulationHarness.step(Int64.ofInt(3));
    var touching = false;
    for (contact in robot.contacts()) {
      if (contact.toolPieceIndex == cupIndex && contact.distance <= 0) {
        if (Int64.compare(contact.stepIndex,
          simulation.stepIndex()) != 0) {
          throw "Captured contact step must match the session tick";
        }
        if (Int64.compare(contact.stepIndex,
          nearbyStep) <= 0) {
          throw "Captured contact step must increase with session steps";
        }
        touching = true;
      }
    }
    final touchingFrame = pressureFrame(robot, authored.id);
    if (!touching || touchingFrame.values.get(0) != 55 || Int64.compare(touchingFrame.sequence,
      nearbyFrame.sequence) <= 0 || !vacuum.isHolding() || vacuum.vacuumKpa()
      != 55) {
      throw 'Touching cup must produce simulated pressure feedback (touching=$touching, pressure=${touchingFrame.values.get(0)}, holding=${vacuum.isHolding()}, contacts=${robot.contacts().length})';
    }
    final simulatedRobot = SimulatedRobot("sensed-robot", robot, "sensed robot", ["base_link"], []);
    final recording = RobotRecording();
    recording.recordSnapshot(simulatedRobot.snapshot());
    simulationHarness.removeObject(touchingObject);
    simulationHarness.step(Int64.ofInt(4));
    final lostFrame = pressureFrame(robot, authored.id);
    if (lostFrame.values.get(0) != 0 || vacuum.isHolding()
      || vacuum.vacuumKpa() != 0) {
      throw "Losing cup contact must release simulated vacuum holding";
    }
    recording.recordSnapshot(simulatedRobot.snapshot());
    final replay = ReplayRobot("sensed-robot", recording);
    if (sensorValue(replay.streams().latestFrames(), authored.id) != 55 || !replay.advance()
      || sensorValue(replay.streams().latestFrames(),
      authored.id) != 0) {
      throw "Recorded pressure frames must replay in order";
    }
    selection.select(null, simulation.sourceTimestampNs(), robot.sourceClockId);
    simulationHarness.step(Int64.ofInt(5));
    if (vacuum.isHolding() || pressureFrame(robot,
      authored.id).values.get(0) != 0) {
      throw "Deselecting the tool must release its vacuum state";
    }
    final finalSequence = pressureFrame(robot, authored.id).sequence;
    feedback.detach();
    simulationHarness.step(Int64.ofInt(6));
    if (Int64.compare(pressureFrame(robot,
      authored.id).sequence, finalSequence) != 0) {
      throw "Detached vacuum feedback must stop publishing sensor frames";
    }
    replay.close();
    simulatedRobot.close();
    simulationHarness.dispose();
  }

  static function pressureFrame(robot:RobotRuntime, id:String):SensorFrame {
    for (frame in robot.snapshot().sensors.toArray()) {
      if (frame.sensorId == id) return frame;
    }
    throw 'Runtime snapshot has no EOAT pressure sensor "$id"';
  }

  static function sensorValue(frames:Array<SensorFrame>, id:String):Float {
    for (frame in frames) {
      if (frame.sensorId == id) return frame.values.get(0);
    }
    throw 'Recorded snapshot has no EOAT pressure sensor "$id"';
  }
}
