import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyStaging;
import materia.project.SceneArtifact;

/** Prepared whole-product inputs, never completed closure. The same CAD
 * discovery and shared screwdriver packet builder supply all twenty jobs.
 * The execution owner must sequence them around placement/harness/closure.
 */
class CabinetClosureCell {
  public static function scene():SceneArtifact.SceneArtifactData {
    var scene = CabinetScrewdrivingCell.scene(false, true, null, true, true);
    final layout = CabinetBackplateLayout();
    final product = layout.product;
    final free = ["work/backplate", "work/cover"];
    for (id in product.modules) {
      if (id != "controller") free.push("work/" + id);
    }
    scene = AssemblyStaging.freeAtCurrentPose(scene, free, true);
    final def = scene.assemblyDefinition;
    if (def == null) throw "Closure cell lost its CAD assembly";
    final state = AssemblyState(def, scene.assemblyState);
    // The purchased shell keeps its supports/bosses. The populated plate is
    // assembled separately on the original fixture, then must be carried in.
    state.setRootPose("work/enclosure", AssemblyFrames.translation(-350, -150, CabinetPlacementCell.TABLE_Z - 12));
    final plate = AssemblyFrames.translated(AssemblyFrames.compose(layout.origin(), product.member("backplate").target),
      0,
      0,
      CabinetBackplateLayout.CONTACT_GAP_MM);
    state.setRootPose("work/backplate", plate);
    for (id in product.modules) {
      if (id != "controller") state.setRootPose("work/" + id, layout.presentation(id));
    }
    state.setRootPose("work/cover", AssemblyFrames.translation(450, 350, CabinetPlacementCell.TABLE_Z));
    final harnesses = CabinetHarnessPlan(product);
    for (i in 0...product.connections.length) {
      final c = product.connections[i];
      state.setRootPose("work/" + c.harness, harnesses.kitFrame(i));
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
