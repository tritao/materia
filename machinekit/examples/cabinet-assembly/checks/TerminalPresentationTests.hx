import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyFrames;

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
    var product = new CabinetProduct(), scene = CabinetClosureCell.scene();
    var def = scene.assemblyDefinition;
    if (def == null) throw "Missing closure definition";
    var state = new AssemblyState(def, scene.assemblyState);
    for (id in product.modules) if (id != "controller" && id != "terminals") {
      var target = AssemblyFrames.compose(state.worldPose("work/backplate"), product.plate.connector(id).frame);
      target.z += CabinetBackplateLayout.CONTACT_GAP_MM;
      state.setRootPose("work/" + id,
        AssemblyFrames.compose(target, AssemblyFrames.inverse(product.member(id).component.connector("mount").frame)));
    }
    scene.assemblyState = state.record();
    var assets = CabinetToolExchange.prepare(scene, CabinetToolSet.cabinetTools()),
      assembly = new CabinetBackplateAssembly(assets),
      owner = assembly.owner;
    try {
      for (id in product.modules) if (id != "controller" && id != "terminals") {
        owner.cell.attach("work/" + id, "work/backplate", owner.metricConnector("work/" + id, "mount"),
          owner.metricConnector("work/backplate", id), 0.0005, 0.02);
        assembly.recipe.placed(id);
      }
      assembly.observeWith(CabinetPoseInput.reference(owner.worldPose));
      owner.select("terminals");
      assembly.place("terminals");
      owner.requireSeatedModule("work/terminals");
      var q = owner.planner.coordinates();
      check(owner.planner.certify(q, q), "Actual small-gripper placement must retain full-cell CAD clearance");
      check(owner.cell.parent("work/terminals") == "work/backplate"
        && assembly.recipe.run.completed().indexOf("place-terminals") >= 0,
        "Terminal must leave its independently staged tray and complete its actual placement receipt");
      if (returnDriver) {
        owner.select("driver");
        owner.approachFastening();
        q = owner.planner.coordinates();
        check(owner.planner.certify(q, q), "Driver return must remain collision-free in the populated cell");
        println("Terminal driver return: actual dock exchange and first-presenter approach passed.");
      }
      println("Terminal presentation: actual small-gripper exchange, pickup/capture and placement clear the empty preceding trays in the full cabinet source.");
      assembly.dispose();
    } catch (error:Exception) {
      assembly.dispose();
      throw error;
    }
  }
}
