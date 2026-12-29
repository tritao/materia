import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.PressBrakeController;
import materia.machine.control.RobotController;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.robot.RobotScene;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.process.pressbrake.PressBrakeChannels;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;

/** Two physically wired controllers at an explicit trial placement; handling paths still need certification. */
class BendingControllers extends MachineAssembly {
  public final press:PressBrake;
  public final arm:CobotArm;

  public function new(public final part:BendingPartPlan, cls:CobotClass, riser:Float, standOff:Float) {
    super();
    if (part == null || !Math.isFinite(riser) || riser <= 0 || !Math.isFinite(standOff) || standOff <= 0)
      throw "Bending controllers need a part and finite positive placement dimensions";
    press = part.press;
    arm = CobotArm(cls, BendingVacuumTool());
    group("Bending cell");
    include("press", press);
    final placement = AssemblyFrames.translation(0, -standOff, riser);
    final pedestal = AssemblyFrames.translation(0, -standOff, 0);
    addComponent("armRiser", TendingCellRiser(riser), pedestal);
    include("arm", arm, placement);
    addMemberConnector("armRiser", "armSeat", TendingCellRiser.armSeatFrame(arm, pedestal, placement));
    addMate("arm-riser", "fixed", "armRiser", "armSeat", "arm/baseFlange", "floor");
    // Offboard equipment stays at the arm's authored service location, supported from the cell floor.
    final serviceX = arm.reference.reach + 2 * arm.baseFlange.flangeDiameter;
    include("armServices", BendingSupportTable(260, 720, riser, 0, 0),
      AssemblyFrames.translation(serviceX, 110 - standOff, 0));
    addMemberConnector("armServices/top", "power", AssemblyFrames.axial(0, -290, 10));
    addMate("arm-power-support", "fixed", "armServices/top", "power", "arm/powerSupply", "mount");
    for (i in 0...6) {
      final seat = 'driver${i + 1}';
      addMemberConnector("armServices/top", seat, AssemblyFrames.axial(0, i * 80 - 110, 10));
      addMate('arm-$seat-support', "fixed", "armServices/top", seat, 'arm/$seat', "mount");
    }
    // Each handshake wire lands on a terminal of its value type: digital I/O, or analog for measured travel and step.
    final feedback = [for (c in PressBrakeChannels.declarations(true)) if (!analog(c)) c];
    final feedbackAnalog = [for (c in PressBrakeChannels.declarations(true)) if (analog(c)) c];
    final requests = [for (c in PressBrakeChannels.requestDeclarations()) if (!analog(c)) c];
    final requestsAnalog = [for (c in PressBrakeChannels.requestDeclarations()) if (analog(c)) c];
    final drives = press.withR ? ["depth", "gaugeX", "gaugeR"] : ["depth", "gaugeX"];
    addComponent("pressController",
      PressBrakeController(drives.length, requests.length + 2, feedback.length, 2, requestsAnalog.length,
      feedbackAnalog.length),
      AssemblyFrames.translation(1200, 350, 0));
    addComponent("robotController",
      RobotController(arm.modules.length, feedback.length + 1, requests.length + 1, 0, feedbackAnalog.length,
      requestsAnalog.length),
      AssemblyFrames.translation(1200, -350, 0));
    for (i in 0...drives.length) {
      connectPorts('press-axis${i + 1}', "pressController", 'axis${i + 1}',
        'press/${drives[i]}-driver', "bus");
    }
    for (i in 0...2) {
      connectPorts('press-valve${i + 1}', "pressController", 'valve${i + 1}', "press/ramValve",
        i == 0 ? "coilA" : "coilB");
      connectPorts('press-finger${i + 1}', i == 0 ? "press/fingerLeft" : "press/fingerRight", "contact",
        "pressController", 'input${requests.length + i + 1}');
    }
    for (i in 0...arm.modules.length) {
      connectPorts('robot-axis${i + 1}', "robotController", 'axis${i + 1}',
        'arm/driver${i + 1}', "bus");
    }
    addComponent("air", AirSupply(), AssemblyFrames.translation(1500, 350, 0));
    connectPorts("robot-air", "air", "air", "arm", "compressedAir");
    if (arm.tool == null) throw "Bending controllers need their mounted vacuum tool";
    final tools = RobotScene.robotTools(arm.tool, "arm/tool", null, BendingVacuumTool.idealSimulation(arm.tool));
    if (tools.length != 1) throw "Bending controllers need one grouped vacuum output";
    if (tools[0].sensor == null) throw "Bending controllers need their physical vacuum pressure sensor";
    connectPorts(tools[0].sensor, "arm", "vacuumPressure", "robotController", 'input${feedback.length + 1}');
    connectPorts(tools[0].channel, "robotController", 'output${requests.length + 1}', "arm", "vacuumControl");
    for (i in 0...feedback.length) {
      connectPorts(feedback[i].id, "pressController", 'output${i + 1}', "robotController",
        'input${i + 1}');
    }
    for (i in 0...feedbackAnalog.length) {
      connectPorts(feedbackAnalog[i].id, "pressController", 'analogOutput${i + 1}',
        "robotController", 'analogInput${i + 1}');
    }
    for (i in 0...requests.length) {
      connectPorts(requests[i].id, "robotController", 'output${i + 1}', "pressController",
        'input${i + 1}');
    }
    for (i in 0...requestsAnalog.length) {
      connectPorts(requestsAnalog[i].id, "robotController", 'analogOutput${i + 1}',
        "pressController", 'analogInput${i + 1}');
    }
  }

  static function analog(channel:materia.robot
    .execution.ProcessChannelDeclaration):Bool return switch channel.safeValue {
      case Analog(_): true;
      case _: false;
    };

  /** Stationary controller probe; the complete cell adds checked handling paths and stock. */
  public static function preview():Bytes {
    final part = BendingPartPlan(1);
    final program = switch part.plan() {
      case Planned(value): value;
      case _: throw "The controller probe needs a checked press setup";
    };
    return SceneArtifact.encode(BendingControllers(part, Reach1300, 450, 550).scene(program));
  }

  public static function main():Void {
    final artifact = SceneArtifact.decode(preview());
    trace('Bending controller probe: ${artifact.parts.length} parts');
  }

  public function scene(program:materia.machine.pressbrake.planning.BendProgram):SceneArtifactData {
    var scene = AssemblyPreview.scene(this, "bending-controllers");
    final definition = scene.assemblyDefinition;
    if (arm.tool == null || definition == null) throw "Bending controllers lost their arm/tool assembly";
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: RobotScene.robotTools(arm.tool, "arm/tool", null, BendingVacuumTool.idealSimulation(arm.tool)),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    PressBrakePreview.applyDriveJerk(scene, press, "press/");
    BendingCellMotion.configure(definition, "arm/");
    final state = materia.cad.modeling.AssemblyState(definition, scene.assemblyState);
    final ready = arm.ready();
    for (i in 0...ready.length) state.setJoint('arm/j${i + 1}', ready[i]);
    final motion = scene.machineMotion;
    if (motion == null || program == null) throw "Bending controllers need a rebuilt press program";
    final geometry = materia.machine.pressbrake.planning.PressGeometry.of(press);
    final updatedMotion:SceneArtifact.SceneArtifactMachineMotion = {belts: motion.belts,
      program: motion.program,
      virtualDevice: motion.virtualDevice,
      contacts: motion.contacts,
      digitalProgram: motion.digitalProgram,
      pressBrake: materia.machine.pressbrake.PressBrakeControlRecord.of(press, "press/", "pressController",
      [for (step in program.steps()) {
        final station = geometry.station(step.setup.station);
        {
          station: step.setup.station,
          gaugeXmm: step.gauge.registeredX,
          gaugeRmm: step.gauge.r,
          clampTravelMm: station.ramTravel(-part.sheet.thickness()),
          depthTravelMm: step.setup.ramTravel,
          withdrawalMm: step.gauge.strokeX - step.gauge.registeredX
        };
      }], PressBrakeControlSettings.reference(true)),
        hobbing: motion.hobbing,
        enclosureGuard: motion.enclosureGuard,
        cableChains: motion.cableChains,
        printedPatterns: motion.printedPatterns};
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: state.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: updatedMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    SceneArtifact.assignToolControllers(scene);
    return scene;
  }
}
