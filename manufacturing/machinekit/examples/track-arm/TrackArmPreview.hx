import machinekit.assembly.AssemblyPreview;
import machinekit.robot.RobotScene;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactJointTarget;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import std.bytes.Bytes;

class TrackArmPreview {
  public static function cell():Bytes {
    var cell = new TrackArm();
    var scene = AssemblyPreview.scene(cell, "track-arm");
    function ready(coordinate:Float):SceneArtifactMissionStep {
      var targets:Array<SceneArtifactJointTarget> = [{joint: "track", position: coordinate / 1000}];
      for (joint in cell.arm.specs) targets.push({joint: "arm/" + joint.id, position: joint.initial});
      return {kind: "moveJoints", at: {occurrence: "arm/tool/cup", connector: "contact"}, joints: targets};
    }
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

class TrackArmChecks {
  public static function run():Void {
    var scene = SceneArtifact.decode(TrackArmPreview.cell());
    if (scene.missions == null || scene.missions[0].steps.length != 6 || scene.robotTools == null
      || scene.robotTools.length != 1) {
      throw "Track arm needs a sensed suction tool and six positioning steps";
    }
    var definition = scene.assemblyDefinition;
    if (definition == null || definition.actuators == null
      || definition.actuators.length != 7) {
      throw "Track arm must retain six arm drives and the rack drive";
    }
    var arm = [for (occurrence in definition.occurrences) if (occurrence.id == "arm/toolFlange") occurrence];
    if (arm.length != 1 || arm[0].includePath != "arm") throw "The arm must own its tool flange";
    println("Track arm: 3 m rack axis, whole six-axis arm, two table stations");
  }
}

function main():Void TrackArmChecks.run();
