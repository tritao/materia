import materia.machine.testing.RobotArmFixture;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.machine.testing.RobotArmFixture.ArmTable;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.gantry.Gantry;
import materia.machine.gantry.GantryParts.GantryBoredBracket;
import materia.machine.gantry.GantrySpec;
import materia.machine.gantry.GantrySpec.GantryDrive;
import materia.machine.robot.RobotScene;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import std.bytes.Bytes;

/** Self-contained 9-axis inverted overhead arm fixture for SR2 baseline and MachineKit smoke checks. */
class OverheadArmFixture extends Gantry {
  public static inline final TABLE_TOP:Float = 800;
  public static inline final TRAVEL_X:Float = 3000;
  public static inline final TRAVEL_Y:Float = 1500;
  public final arm:RobotArmFixture;
  public final workY:Float;
  public final ready:Array<Float>;

  public function new() {
    final rack:GantryDrive = Rack(2, 20, 20);
    super(GantrySpec(TRAVEL_X,
      TRAVEL_Y,
      300,
      {
        driveX: rack,
        driveY: rack,
        dualY: false,
        railProfile: "HGH15CA",
        motorFrame: 34,
        supplyVoltage: materia.machine.power.DcVoltage(48),
        frontExtension: 800,
        sideExtension: 200,
        frameLift: 1400,
        toolReach: 650
      }), "OHA");
    arm = RobotArmFixture(false, null, materia.machine.robotics.IndustrialArmClass.Reach900, true);
    ready = [for (joint in arm.specs) joint.initial];
    workY = flangeZero.y - 550;
    final flange = cast(component("flange"), materia.machine.robotics.RobotFlange);
    group("Robot");
    attach("armAdapter",
      GantryBoredBracket("OHA-ARM-ADAPTER",
      "overhead arm adapter",
      {width: 360, depth: 360, height: 30},
      {face: AssemblyFrames.identity(), clearanceDiameter: flange.pilotDiameter + 0.5}),
      flangeZero,
      "flange");
    addMemberConnector("armAdapter", "arm", AssemblyFrames.axial(0, 0, 30));
    include("arm", arm);
    final floor = arm.connector("floor");
    addMate("arm-mount", "fixed", "armAdapter", "arm", "arm/" + floor.instanceId, floor.connectorName);
    for (name in arm.portNames()) {
      final port = arm.port(name, "arm");
      exposePort("arm/" + name, port.instanceId, port.portName);
    }
    group("Workholding");
    addComponent("table",
      ArmTable(TRAVEL_X + 200, TRAVEL_Y + 200, TABLE_TOP),
      AssemblyFrames.translation(TRAVEL_X / 2, workY + TRAVEL_Y / 2, 0));
    final pad = ArmBlock(80, 80, RobotArmFixture.PAD_HEIGHT, "rubber", "overhead station", true);
    addComponent("padPick", pad, AssemblyFrames.translation(200, workY, TABLE_TOP));
    addComponent("padPlace", pad, AssemblyFrames.translation(2800, workY + TRAVEL_Y, TABLE_TOP));
    addComponent("workpiece",
      ArmBlock(RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_WIDTH,
      RobotArmFixture.WORKPIECE_HEIGHT,
      "birch plywood",
      "overhead workpiece", true),
      AssemblyFrames.translation(200, workY, TABLE_TOP + RobotArmFixture.PAD_HEIGHT));
  }

  public static function cell():Bytes {
    final cell = OverheadArmFixture();
    var scene = AssemblyPreview.scene(cell, "overhead-arm");
    function ready(x:Float, y:Float):SceneArtifactMissionStep {
      final targets:Array<SceneArtifactJointTarget> = [
        {joint: "x", position: x / 1000},
        {joint: "y", position: y / 1000},
        {joint: "z", position: 0.15}
      ];
      for (index in 0...cell.arm.specs.length) {
        targets.push({
          joint: "arm/" + cell.arm.specs[index].id,
          position: cell.ready[index]
        });
      }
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
          ready(200, 0),
          {kind: "pick", at: {occurrence: "workpiece", connector: "top"}},
          ready(200, 0),
          ready(2800, 1500),
          {kind: "place", at: {occurrence: "padPlace", connector: "top"}},
          ready(2800, 1500)
        ]
      }],
      robotTools: RobotScene.robotTools(cell.arm.tool, "arm/tool"),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }
}

/** Smoke verification of the 9-axis inverted overhead arm assembly and mission scene. */
class OverheadArmChecks {
  public static function run():Void {
    final cell = OverheadArmFixture();
    final definition = cell.definition();
    cell.validate();
    final state = AssemblyState(definition);
    final floor = state.worldPose("arm/pedestal");
    final up = AssemblyFrames.transformVector(floor, 0, 0, 1);
    if (up.z > -0.999999) throw "The overhead arm must actually hang inverted";
    final logical = ["x", "y", "z"].concat([for (index in 1...7) "arm/j" + index]);
    for (id in logical) {
      if ([for (joint in definition.joints) if (joint.id == id) joint].length != 1)
        throw 'The overhead arm lacks logical joint $id';
    }
    final scene = SceneArtifact.decode(OverheadArmFixture.cell());
    if (scene.missions == null || scene.missions[0].steps.length != 6 || scene.robotTools == null
      || scene.robotTools.length != 1) {
      throw "The overhead arm needs two stations and its sensed suction tool";
    }
    println('Overhead arm: inverted industrial arm, XYZ external axes, 3 x 1.5 m table travel; mount ${floor.z} mm');
  }
}
