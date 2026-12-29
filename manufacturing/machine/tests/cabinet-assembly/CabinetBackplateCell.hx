import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyStaging;
import materia.project.SceneArtifact;

/** Prepared stage-six source: seated controller boundary, remaining modules in
 * reachable kit lanes, twelve actual screws/presenters and named process jobs.
 * This prepares execution inputs; it does not pre-complete the loose modules.
 */
class CabinetBackplateCell {
  public static function scene():SceneArtifact.SceneArtifactData {
    final layout = CabinetBackplateLayout();
    final product = layout.product;
    var scene = CabinetScrewdrivingCell.scene(false, true, product.modules, false, true);
    final loose = [for (id in product.modules) if (id != "controller") "work/" + id];
    scene = AssemblyStaging.freeAtCurrentPose(scene, loose);
    final def = scene.assemblyDefinition;
    if (def == null) throw "Backplate cell lost its CAD assembly";
    final state = AssemblyState(def, scene.assemblyState);
    for (id in product.modules) {
      if (id != "controller") state.setRootPose("work/" + id, layout.presentation(id));
    }
    return {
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
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
  }
}
