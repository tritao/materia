import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.control.PressBrakeController;
import machinekit.control.RobotController;
import machinekit.pneumatic.AirSupply;
import machinekit.robot.RobotScene;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import processkit.pressbrake.PressBrakeChannels;
import std.bytes.Bytes;

/** Two physically wired controllers at an explicit trial placement; handling paths still need certification. */
class BendingControllers extends MachineAssembly {
  public final part:BendingPartPlan;
  public final press:PressBrake;
  public final arm:CobotArm;

  public function new(part:BendingPartPlan, cls:CobotClass, riser:Float, standOff:Float) {
    super();
    if (part == null || !Math.isFinite(riser) || riser <= 0 || !Math.isFinite(standOff) || standOff <= 0)
      throw "Bending controllers need a part and finite positive placement dimensions";
    this.part = part;
    press = part.press;
    arm = new CobotArm(cls, new BendingVacuumTool());
    group("Bending cell");
    include("press", press);
    var placement = AssemblyFrames.translation(0, -standOff, riser);
    var pedestal = AssemblyFrames.translation(0, -standOff, 0);
    addComponent("armRiser", new TendingCellRiser(riser), pedestal);
    include("arm", arm, placement);
    addMemberConnector("armRiser", "armSeat", TendingCellRiser.armSeatFrame(arm, pedestal, placement));
    addMate("arm-riser", "fixed", "armRiser", "armSeat", "arm/baseFlange", "floor");
    // Offboard equipment stays at the arm's authored service location, supported from the cell floor.
    var serviceX = arm.reference.reach + 2 * arm.baseFlange.flangeDiameter;
    include("armServices", new BendingSupportTable(260, 720, riser, 0, 0),
      AssemblyFrames.translation(serviceX, 110 - standOff, 0));
    addMemberConnector("armServices/top", "power", AssemblyFrames.axial(0, -290, 10));
    addMate("arm-power-support", "fixed", "armServices/top", "power", "arm/powerSupply", "mount");
    for (i in 0...6) {
      var seat = 'driver${i + 1}';
      addMemberConnector("armServices/top", seat, AssemblyFrames.axial(0, i * 80 - 110, 10));
      addMate('arm-$seat-support', "fixed", "armServices/top", seat, 'arm/$seat', "mount");
    }
    // Each handshake wire lands on a terminal of its value type: digital I/O, or analog for measured travel and step.
    var feedback = [for (c in PressBrakeChannels.declarations(true)) if (!analog(c)) c];
    var feedbackAnalog = [for (c in PressBrakeChannels.declarations(true)) if (analog(c)) c];
    var requests = [for (c in PressBrakeChannels.requestDeclarations()) if (!analog(c)) c];
    var requestsAnalog = [for (c in PressBrakeChannels.requestDeclarations()) if (analog(c)) c];
    var drives = press.withR ? ["depth", "gaugeX", "gaugeR"] : ["depth", "gaugeX"];
    addComponent("pressController",
      new PressBrakeController(drives.length, requests.length + 2, feedback.length, 2, requestsAnalog.length,
      feedbackAnalog.length),
      AssemblyFrames.translation(1200, 350, 0));
    addComponent("robotController",
      new RobotController(arm.modules.length, feedback.length + 1, requests.length + 1, 0, feedbackAnalog.length,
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
    addComponent("air", new AirSupply(), AssemblyFrames.translation(1500, 350, 0));
    connectPorts("robot-air", "air", "air", "arm", "compressedAir");
    if (arm.tool == null) throw "Bending controllers need their mounted vacuum tool";
    var tools = RobotScene.robotTools(arm.tool, "arm/tool", null, BendingVacuumTool.idealSimulation(arm.tool));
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

  static function analog(channel:robotkit.execution.ProcessChannelDeclaration):Bool return switch channel.safeValue {
    case Analog(_): true;
    case _: false;
  };

  /** Stationary controller probe; the complete cell adds checked handling paths and stock. */
  public static function preview():Bytes {
    var part = new BendingPartPlan(1);
    var program = switch part.plan() {
      case Planned(value): value;
      case _: throw "The controller probe needs a checked press setup";
    };
    return SceneArtifact.encode(new BendingControllers(part, Reach1300, 450, 550).scene(program));
  }

  public static function main():Void {
    var artifact = SceneArtifact.decode(preview());
    trace('Bending controller probe: ${artifact.parts.length} parts');
  }

  public function scene(program:machinekit.pressbrake.planning.BendProgram):SceneArtifactData {
    var scene = AssemblyPreview.scene(this, "bending-controllers");
    var definition = scene.assemblyDefinition;
    if (arm.tool == null || definition == null) throw "Bending controllers lost their arm/tool assembly";
    scene = {
      sheets: scene.sheets,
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
    var state = new cadkit.modeling.AssemblyState(definition, scene.assemblyState);
    var ready = arm.ready();
    for (i in 0...ready.length) state.setJoint('arm/j${i + 1}', ready[i]);
    var motion = scene.machineMotion;
    if (motion == null || program == null) throw "Bending controllers need a rebuilt press program";
    var geometry = machinekit.pressbrake.planning.PressGeometry.of(press);
    var updatedMotion:SceneArtifact.SceneArtifactMachineMotion = {belts: motion.belts,
      program: motion.program,
      virtualDevice: motion.virtualDevice,
      contacts: motion.contacts,
      digitalProgram: motion.digitalProgram,
      pressBrake: machinekit.pressbrake.PressBrakeControlRecord.of(press, "press/", "pressController",
      [for (step in program.steps()) {
        var station = geometry.station(step.setup.station);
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
      sheets: scene.sheets,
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
