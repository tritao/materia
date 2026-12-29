package app;

import materia.machine.testing.ArmWeldingToolFixture;
import materia.machine.testing.RobotArmFixture;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.machine.testing.RobotArmFixture.ArmTable;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.gantry.LinearTrack;
import materia.cadbridge.robot.RobotScene;
import materia.machine.welding.GasCylinder;
import materia.machine.welding.WeldMetal;
import materia.machine.welding.WeldingEquipment;
import materia.machine.welding.WeldingEquipment.WeldingEquipmentData;
import materia.machine.welding.WeldingPowerSource;
import materia.machine.welding.WeldingRecipe;
import materia.machine.welding.Weldment;
import materia.machine.welding.WireFeeder;
import materia.machine.welding.WorkClamp;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

private class TrackArmAssembly extends LinearTrack {
  public final arm:RobotArmFixture;
  public final tableTop:Float;

  public function new() {
    super(3000);
    arm = RobotArmFixture(false);
    tableTop = RobotArmFixture.TABLE_TOP + mountZero.z;
    group("Robot");
    includeArm("arm", arm);
    group("Workholding");
    addComponent("table",
      ArmTable(3500, 500, tableTop),
      AssemblyFrames.translation(1500, RobotArmFixture.TABLE_CENTRE_Y, 0));
    final pad = ArmBlock(RobotArmFixture.WORKPIECE_WIDTH + 20,
      RobotArmFixture.WORKPIECE_WIDTH + 20,
      RobotArmFixture.PAD_HEIGHT,
      "rubber",
      "track station", true);
    for (station in [0, 1]) {
      addComponent(station == 0 ? "padPick" : "padPlace",
        pad,
        AssemblyFrames.translation(station * axis.upper + RobotArmFixture.PICK_X, RobotArmFixture.WORK_Y, tableTop));
    }
    addComponent("workpiece",
      ArmBlock(RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_HEIGHT,
      "birch plywood",
      "track workpiece", true),
      AssemblyFrames.translation(RobotArmFixture.PICK_X, RobotArmFixture.WORK_Y,
      tableTop + RobotArmFixture.PAD_HEIGHT));
  }
}

private class TrackWelderAssembly extends LinearTrack {
  public final arm:RobotArmFixture;
  public final feeder = WireFeeder(150, 240, 180);
  public final source = WeldingPowerSource();
  public final cylinder = GasCylinder();
  public final clamp = WorkClamp();

  public function new() {
    super(3000);
    arm = RobotArmFixture(false, ArmWeldingToolFixture());
    group("Robot");
    includeArm("arm", arm);
    final top = RobotArmFixture.TABLE_TOP + mountZero.z;
    group("Workholding");
    addComponent("table", ArmTable(3500, 500, top),
      AssemblyFrames.translation(1500, RobotArmFixture.TABLE_CENTRE_Y, 0));
    addMemberConnector("table", "workSeat", AssemblyFrames.axial(0, 0, top));
    final work = MachineAssembly();
    work.group("Weldment");
    work.addComponent("basePlate", ArmBlock(3000, 180, 10, "steel", "Long base plate", true));
    work.addComponent("upright", ArmBlock(2600, 8, 80, "steel", "Long upright", true));
    work.addMate("upright-mate", "fixed", "basePlate", "top", "upright", "base");
    work.addComponent("weldMetal", WeldMetal());
    work.addMate("metal-mate", "fixed", "basePlate", "base", "weldMetal", "base");
    include("work", work);
    addMate("work-mate", "fixed", "table", "workSeat", "work/basePlate", "base");
    addMemberConnector("work/basePlate", "clampSeat", AssemblyFrames.axial(-1400, 75, 10));
    addComponent("clamp", clamp);
    addMate("clamp-mate", "fixed", "work/basePlate", "clampSeat", "clamp", "contact");
    group("Welding services");
    addComponent("source", source, AssemblyFrames.translation(-800, 100, 0));
    addComponent("feeder", feeder, AssemblyFrames.translation(-700, 300, 0));
    addComponent("cylinder", cylinder, AssemblyFrames.translation(-800, 500, 0));
    connectPorts("gas-hose", "cylinder", "gas", "source", "gas",
      materia.machine.welding.WeldingServiceStock.gasHose(6));
    connectPorts("weld-cable",
      "source",
      "weldPositive",
      "feeder",
      "power",
      materia.machine.welding.WeldingServiceStock.powerLead(false, 6, 35));
    connectPorts("feeder-gas", "source", "gasOut", "feeder", "gas",
      materia.machine.welding.WeldingServiceStock.gasHose(6));
    connectPorts("feeder-control",
      "source",
      "feederControl",
      "feeder",
      "control",
      materia.machine.welding.WeldingServiceStock.controlLead(6, 12));
    connectPorts("work-lead",
      "source",
      "weldNegative",
      "clamp",
      "lead",
      materia.machine.welding.WeldingServiceStock.powerLead(true, 6, 35));
    connectPorts("torch-power", "feeder", "torchPower", "arm/tool/torch", "power");
    connectPorts("torch-gas", "feeder", "torchGas", "arm/tool/torch", "gas");
    connectPorts("torch-wire", "feeder", "torchWire", "arm/tool/torch", "wire");
    connectPorts("torch-control", "feeder", "torchControl", "arm/tool/torch", "control");
    addBomItem(materia.machine.welding.WeldingServiceStock.torchPack("TRACK", 6));
    exposePort("mains", "source", "mains");
    exposePort("control", "source", "control");
  }

  public function weldment():Weldment return Weldment("work/basePlate",
    ["work/basePlate", "work/upright"]).join("work/basePlate", "work/upright", 5, 1);

  public function equipment():WeldingEquipmentData return WeldingEquipment.of(this, [weldment()]);
}

/** Self-contained 7-axis track-arm and track-welder fixtures built in-process for app/MuJoCo tests. */
class TrackArmSceneFixture {
  public static function loadArm():GeneratedAssemblyScene {
    final cell = TrackArmAssembly();
    var scene = AssemblyPreview.scene(cell, "track-arm");
    function ready(coordinate:Float):SceneArtifactMissionStep {
      final targets:Array<SceneArtifactJointTarget> = [{joint: "track", position: coordinate / 1000}];
      for (joint in cell.arm.specs) targets.push({joint: "arm/" + joint.id, position: joint.initial});
      return {kind: "moveJoints", at: {occurrence: "arm/tool/cup", connector: "contact"}, joints: targets};
    }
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
      missions: [{
        loop: false,
        steps: [
          ready(0),
          {kind: "pick", at: {occurrence: "workpiece", connector: "top"}},
          ready(0),
          ready(3000),
          {kind: "place", at: {occurrence: "padPlace", connector: "top"}},
          ready(3000)
        ]
      }],
      robotTools: RobotScene.robotTools(cell.arm.tool, "arm/tool"),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    final generated = ProjectArtifactLoader(SkipExtensions,
      PreparedSceneCaches.current()).load(SceneArtifact.encode(scene));
    var found = false;
    for (record in generated.objects) {
      if (record.id == "project:workpiece") {
        record.dynamicBody = true;
        found = true;
      }
    }
    if (!found) throw 'Track arm fixture is missing dynamic part "workpiece"';
    return generated;
  }

  public static function loadWelder():GeneratedAssemblyScene {
    final cell = TrackWelderAssembly();
    cell.check().throwIfErrors();
    var scene = AssemblyPreview.scene(cell, "track-welder");
    final robotTools = RobotScene.robotTools(cell.arm.tool, "arm/tool", cell.equipment());
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Track welder fixture has no assembly definition";
    final state = AssemblyState(definition);
    final ready = [0.0, 0.25, Math.PI / 2 - 1.4, 0.0, Math.PI - 0.25 - 1.4, 0.0];
    for (i in 0...ready.length) state.setJoint("arm/" + cell.arm.specs[i].id, ready[i]);
    state.forwardKinematics();
    final weldment = cell.weldment();
    final found = weldment.findIn(cell, cell.solvedPoses(state)).require();
    final seams =
      [for (seam in found) if (seam.name() == "work/basePlate:block:box.+z|work/upright:block:box.+y") seam];
    if (seams.length != 1) throw "The long T-joint must have one near-side seam";
    final feeder = cell.feeder;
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
      missions: [{steps: [WeldingRecipe.passStep(5,
        {
          diameterMm: feeder.wireDiameterMm,
          depositionEfficiency: feeder.depositionEfficiency,
          maxSpeedMPerMin: feeder.maxSpeedMPerMin
        },
        seams,
        weldment.reference,
        WeldMetal.carrierOf(cell, weldment),
        scene.metresPerUnit)]}],
      robotTools: robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    return ProjectArtifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(SceneArtifact.encode(scene));
  }
}
