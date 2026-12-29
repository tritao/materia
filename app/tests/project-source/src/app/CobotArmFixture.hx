package app;

import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

/** Self-contained cobot scene fixture built directly from `materia.machine.robotics.CobotArm`. */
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
    final arm = CobotArm(cls);
    final ready = arm.ready();
    final baseScene = AssemblyPreview.scene(arm, "cobot-" + arm.reference.designation.toLowerCase());
    final definition = baseScene.assemblyDefinition;
    if (definition == null) throw "Cobot arm fixture has no assembly definition";
    final placed = AssemblyState(definition);
    for (i in 0...6) placed.setJoint('j${i + 1}', ready[i]);
    final excursions = [
      [0.12, 0.08, -0.1, 0.08, 0.1, -0.12],
      [-0.12, -0.08, 0.1, -0.08, -0.1, 0.12],
      [0.0, 0, 0, 0, 0, 0]
    ];
    final scene:SceneArtifact.SceneArtifactData = {
      extensions: baseScene.extensions,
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
      printing: baseScene.printing
    };
    return ProjectArtifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(SceneArtifact.encode(scene));
  }
}
