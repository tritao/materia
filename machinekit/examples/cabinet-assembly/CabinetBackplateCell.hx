import cadkit.modeling.AssemblyState;
import machinekit.assembly.AssemblyStaging;
import materia.project.SceneArtifact;

/** Prepared stage-six source: seated controller boundary, remaining modules in
 * reachable kit lanes, twelve actual screws/presenters and named process jobs.
 * This prepares execution inputs; it does not pre-complete the loose modules.
 */
class CabinetBackplateCell {
  public static function scene():SceneArtifact.SceneArtifactData {
    var layout = new CabinetBackplateLayout(), product = layout.product;
    var scene = CabinetScrewdrivingCell.scene(false, true, product.modules, false, true);
    var loose = [for (id in product.modules) if (id != "controller") "work/" + id];
    AssemblyStaging.freeAtCurrentPose(scene, loose);
    var def = scene.assemblyDefinition;
    if (def == null) throw "Backplate cell lost its CAD assembly";
    var state = new AssemblyState(def, scene.assemblyState);
    for (id in product.modules) if (id != "controller") state.setRootPose("work/" + id, layout.presentation(id));
    scene.assemblyState = state.record();
    return scene;
  }
}
