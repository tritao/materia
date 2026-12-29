package materia.machine.testing;

import materia.machine.assembly.AssemblyPreview;
import materia.machine.robot.RobotScene;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Shared scene preview fixture for the six-axis robot arm. */
class RobotArmPreviewFixture {
  public static inline final ASSEMBLY_ID:String = "robot-arm";

  /**
   * Geometry, joints and initial pose of the arm in its cell, its suction tool, and its work: carry
   * the workpiece from one pad to the other and back, on repeat.
   */
  public static function arm():Bytes {
    final robot = RobotArmFixture();
    var scene = AssemblyPreview.scene(robot, ASSEMBLY_ID);
    function onto(pad:String):Array<materia.project.SceneArtifact.SceneArtifactMissionStep> return [
      {kind: "pick", at: {occurrence: "workpiece", connector: "top"}},
      {kind: "place", at: {occurrence: pad, connector: "top"}}
    ];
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
      missions: [{loop: true, steps: onto("padPlace").concat(onto("padPick"))}],
      robotTools: RobotScene.robotTools(robot.tool, "tool"),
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
