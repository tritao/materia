package materia.machine.testing;

import materia.machine.assembly.AssemblyPreview;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Scene artifact fixture for the belt-driven Cartesian picker. */
class GantryPickerPreviewFixture {
  public static function picker():Bytes return build(false);
  public static function yawPicker():Bytes return build(true);

  static function build(yaw:Bool):Bytes {
    final picker = GantryPickerFixture(yaw
      ? materia.machine.gantry.GantrySpec.GantryHead.C : materia.machine.gantry.GantrySpec.GantryHead.None);
    final baseScene = AssemblyPreview.scene(picker, "gantry-picker");
    final steps:Array<materia.project.SceneArtifact.SceneArtifactMissionStep> = [];
    for (index in 0...GantryPickerFixture.BOX_COUNT) {
      final pick:materia.project.SceneArtifact.SceneArtifactMissionStep = yaw
        ? {
          kind: "pick",
          at: {occurrence: "box" + index, connector: "top"},
          yaw: 0.0
        }
        : {
          kind: "pick",
          at: {occurrence: "box" + index, connector: "top"}
        };
      final place:materia.project.SceneArtifact.SceneArtifactMissionStep = yaw
        ? {
          kind: "place",
          at: {occurrence: "slot" + index, connector: "top"},
          yaw: (index % 2 == 0 ? 1 : -1) * Math.PI / 2
        }
        : {
          kind: "place",
          at: {occurrence: "slot" + index, connector: "top"}
        };
      steps.push(pick);
      steps.push(place);
    }
    final scene:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: baseScene.extensions,
      lengthUnit: baseScene.lengthUnit,
      metresPerUnit: baseScene.metresPerUnit,
      parts: baseScene.parts,
      assemblyDefinition: baseScene.assemblyDefinition,
      assemblyState: baseScene.assemblyState,
      presentation: baseScene.presentation,
      recipeDocument: baseScene.recipeDocument,
      recipeDiagnostics: baseScene.recipeDiagnostics,
      machining: baseScene.machining,
      mobileBase: baseScene.mobileBase,
      missions: [{loop: false,
        steps: steps, powerUpSideOffsets: [{homeSwitch: "switchYRighthome", offset: 0.001}]}],
      robotTools: materia.machine.robot.RobotScene.robotTools(picker.tool, "tool"),
      robotSensors: baseScene.robotSensors,
      machineMotion: baseScene.machineMotion,
      controllers: baseScene.controllers,
      signals: baseScene.signals,
      project: baseScene.project,
      printing: baseScene.printing,
      wireCutting: baseScene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }
}
