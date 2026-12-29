import materia.machine.process.pressbrake.PressRamBraking;
import materia.machine.robotics.CobotClass;
import materia.process.pressbrake.PressBrakeChannels;
import materia.project.SceneArtifact;

/** The assembled control domains use the same typed press protocol as live execution. */
class BendingControllersChecks {
  static var checks:Int = 0;

  static function check(value:Bool, detail:String):Void {
    checks++;
    if (!value) throw detail;
  }

  public static function run():Void {
    checks = 0;
    final part = BendingPartPlan(1);
    final program = switch part.plan() {
      case Planned(value): value;
      case _: throw "The reference part needs a checked geometric program";
    };
    final cell = BendingControllers(part, Reach1300, 450, 550);
    final scene = SceneArtifact.decode(SceneArtifact.encode(cell.scene(program)));
    final cabinets = scene.controllers;
    final signals = scene.signals;
    final motion = scene.machineMotion;
    if (cabinets == null || signals == null || motion == null || motion.pressBrake == null)
      throw "The assembled cell lost its controller metadata";
    check(cabinets.length == 2, "The press and robot have separate controllers");
    final press = [for (c in cabinets) if (c.id == "pressController") c][0];
    final robot = [for (c in cabinets) if (c.id == "robotController") c][0];
    check(press.kind == materia.project.CabinetKind.PressBrake && robot.kind == materia.project.CabinetKind.Robot,
      "Each cabinet retains its own process kind");
    for (channel in PressBrakeChannels.declarations(true)) {
      check(press.channels.contains(channel.id) && [for (wire in signals)
        if (wire.name == channel.id && wire.from.controller == press.id && wire.to.controller == robot.id) wire].length
        == 1, 'Measured press channel ${channel.id} has one actual wire');
    }
    for (channel in PressBrakeChannels.requestDeclarations()) {
      check(robot.channels.contains(channel.id) && [for (wire in signals)
        if (wire.name == channel.id && wire.from.controller == robot.id && wire.to.controller == press.id) wire].length
        == 1, 'Robot request ${channel.id} has one actual wire');
    }
    check(scene.robotTools != null && scene.robotTools.length == 1
      && robot.channels.contains(scene.robotTools[0].channel),
      "The grouped suction channel is the physically wired robot output");
    final configuration = motion.pressBrake;
    if (configuration == null) throw "The cell lost its press program";
    check(configuration.controllerId == press.id
      && configuration.steps[0].gaugeXmm == program.steps()[0].gauge.registeredX
      && configuration.steps[0].depthTravelMm == program.steps()[0].setup.ramTravel,
      "Press commands derive from the actual checked setup");
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Ram braking needs the compiled assembly";
    final converted = materia.cadbridge.AssemblySimulationBridge.toRobotModel(definition,
      materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene));
    final braking = PressRamBraking.of(converted.model, configuration.ramJoint);
    check(braking.joints().length == 2 && braking.returnSpeedMmPerSecond == part.press.phaseSpeeds.returning,
      "Ram braking follows both installed cylinders and their authored return flow");
    check(Math.abs(braking.neutralForceN - part.press.capacityN) < 1e-6,
      "Neutral pressure force is already SI and matches installed hydraulic capacity");
    trace('Bending controller checks passed ($checks assertions)');
  }

  public static function main():Void run();
}
