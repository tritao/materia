import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;

/** Isolated terminal placement: preceding loose modules are declared seated,
 * leaving their real empty trays in the full cabinet source. No claim of their
 * executed placement or whole-cell completion is made by this fixture.
 */
class TerminalPresentationTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void run(true);
  public static function run(returnDriver:Bool):Void {
    final product = CabinetProduct();
    final scene = CabinetClosureCell.scene();
    final def = scene.assemblyDefinition;
    if (def == null) throw "Missing closure definition";
    final state = AssemblyState(def, scene.assemblyState);
    for (id in product.modules) {
      if (id != "controller" && id != "terminals") {
        final targetBase = AssemblyFrames.compose(state.worldPose("work/backplate"), product.plate.connector(id).frame);
        final target:AssemblyFrame = AssemblyFrame(targetBase.x, targetBase.y,
          targetBase.z + CabinetBackplateLayout.CONTACT_GAP_MM, targetBase.qx, targetBase.qy, targetBase.qz,
          targetBase.qw);
        state.setRootPose("work/" + id,
          AssemblyFrames.compose(target,
          AssemblyFrames.inverse(product.member(id).component.connector("mount").frame)));
      }
    }
    final updatedScene:materia.project.SceneArtifact.SceneArtifactData = {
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
    final assets = CabinetToolExchange.prepare(updatedScene, CabinetToolSet.cabinetTools());
    final assembly = CabinetBackplateAssembly(assets);
    final owner = assembly.owner;
    defer assembly.dispose();
    for (id in product.modules) {
      if (id != "controller" && id != "terminals") {
        owner.cell.attach("work/" + id, "work/backplate", owner.metricConnector("work/" + id, "mount"),
          owner.metricConnector("work/backplate", id), 0.0005, 0.02);
        assembly.recipe.placed(id);
      }
    }
    assembly.observeWith(CabinetPoseInput.reference(owner.worldPose));
    owner.select("terminals");
    assembly.place("terminals");
    owner.requireSeatedModule("work/terminals");
    var q = owner.planner.coordinates();
    check(owner.planner.certify(q, q), "Actual small-gripper placement must retain full-cell CAD clearance");
    check(owner.cell.parent("work/terminals") == "work/backplate"
      && assembly.recipe.run.completed().contains("place-terminals"),
      "Terminal must leave its independently staged tray and complete its actual placement receipt");
    if (returnDriver) {
      owner.select("driver");
      owner.approachFastening();
      q = owner.planner.coordinates();
      check(owner.planner.certify(q, q), "Driver return must remain collision-free in the populated cell");
      println("Terminal driver return: actual dock exchange and first-presenter approach passed.");
    }
    println("Terminal presentation: actual small-gripper exchange, pickup/capture and placement clear the empty preceding trays in the full cabinet source.");
  }
}
