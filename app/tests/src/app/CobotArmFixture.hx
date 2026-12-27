package app;

import app.blueprint.GeneratedAssemblyScene;
import app.project.ProjectArtifactLoader;
import cadkit.modeling.AssemblyState;
import machinekit.assembly.AssemblyPreview;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import materia.project.SceneArtifact;
import projectkit.scene.PreparedSceneCaches;

/** Self-contained cobot scene fixture built directly from `machinekit.robotics.CobotArm`. */
class CobotArmFixture {
  public static function sizeClass(size:Int):CobotClass {
    return switch size {
      case 500: CobotClass.Reach500;
      case 850: CobotClass.Reach850;
      case 900: CobotClass.Reach900;
      case 1300: CobotClass.Reach1300;
      default: throw 'Unsupported cobot reach size: $size';
    };
  }

  public static function load(cls:CobotClass):GeneratedAssemblyScene {
    var arm = new CobotArm(cls);
    var ready = arm.ready();
    var baseScene = AssemblyPreview.scene(arm, "cobot-" + arm.reference.designation.toLowerCase());
    var definition = baseScene.assemblyDefinition;
    if (definition == null) throw "Cobot arm fixture has no assembly definition";
    var placed = new AssemblyState(definition);
    for (i in 0...6) placed.setJoint('j${i + 1}', ready[i]);
    var excursions = [
      [0.12, 0.08, -0.1, 0.08, 0.1, -0.12],
      [-0.12, -0.08, 0.1, -0.08, -0.1, 0.12],
      [0.0, 0, 0, 0, 0, 0]
    ];
    var scene:SceneArtifact.SceneArtifactData = {
      sheets: baseScene.sheets,
      lengthUnit: baseScene.lengthUnit,
      metresPerUnit: baseScene.metresPerUnit,
      parts: baseScene.parts,
      assemblyDefinition: baseScene.assemblyDefinition,
      assemblyState: placed.record(),
      presentation: baseScene.presentation,
      recipeDocument: baseScene.recipeDocument,
      recipeDiagnostics: baseScene.recipeDiagnostics,
      machining: baseScene.machining,
      mobileBase: baseScene.mobileBase,
      missions: [{
        loop: true,
        steps: [for (offset in excursions) {
          kind: "moveJoints",
          at: {occurrence: "toolFlange", connector: "face"},
          joints: [for (i in 0...6) {joint: 'j${i + 1}', position: ready[i] + offset[i]}]
        }]
      }],
      robotTools: baseScene.robotTools,
      robotSensors: baseScene.robotSensors,
      machineMotion: baseScene.machineMotion,
      controllers: baseScene.controllers,
      signals: baseScene.signals,
      project: baseScene.project,
      printing: baseScene.printing,
      wireCutting: baseScene.wireCutting
    };
    return new ProjectArtifactLoader(PreparedSceneCaches.current()).load(SceneArtifact.encode(scene));
  }
}
