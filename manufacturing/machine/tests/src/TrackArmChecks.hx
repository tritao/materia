import materia.machine.testing.RobotArmFixture;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.machine.testing.RobotArmFixture.ArmTable;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.gantry.LinearTrack;
import materia.machine.robot.RobotScene;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import std.bytes.Bytes;

/** Self-contained 7-axis track-mounted robot arm fixture for MachineKit smoke checks. */
class TrackArmFixture extends LinearTrack {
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

  public static function cell():Bytes {
    final cell = TrackArmFixture();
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
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }
}

/** Smoke verification of the 7-axis track-arm assembly and mission scene. */
class TrackArmChecks {
  public static function run():Void {
    final scene = SceneArtifact.decode(TrackArmFixture.cell());
    if (scene.missions == null || scene.missions[0].steps.length != 6 || scene.robotTools == null
      || scene.robotTools.length != 1) {
      throw "Track arm needs a sensed suction tool and six positioning steps";
    }
    final definition = scene.assemblyDefinition;
    if (definition == null || definition.actuators == null
      || definition.actuators.length != 7) {
      throw "Track arm must retain six arm drives and the rack drive";
    }
    final arm = [for (occurrence in definition.occurrences) if (occurrence.id == "arm/toolFlange") occurrence];
    if (arm.length != 1 || arm[0].includePath != "arm") throw "The arm must own its tool flange";
    println("Track arm: 3 m rack axis, whole six-axis arm, two table stations");
  }
}
