import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Isolated closure input: source modules are declared seated; shared process
 * results prepare their screws, then the real harness stage runs. No native
 * pickup/entry or whole-recipe qualification is claimed by this fixture.
 */
class PanelTransferTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function refuses(work:() -> Void):Void {
    var failed = false;
    try work() catch (_:Exception) failed = true;
    check(failed, "Invalid panel operation must refuse");
  }
  public static function main():Void {
    final product = CabinetProduct();
    final scene = CabinetClosureCell.scene();
    final def = scene.assemblyDefinition;
    if (def == null) throw "Missing closure definition";
    final state = AssemblyState(def, scene.assemblyState);
    for (id in product.modules) {
      if (id != "controller") {
        final target = AssemblyFrames.compose(state.worldPose("work/backplate"), product.plate.connector(id).frame);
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
    defer assembly.dispose();
    final owner = assembly.owner;
    final poses = CabinetPoseInput.reference(owner.worldPose);
    final transfer = CabinetPanelTransfer(owner, product, poses);
    HarnessExecutionTests.prepare(assembly);
    owner.moveTool(Transform3.from(Vec3(-0.25, -0.15, 0.5), materia.spatial.Quat(1, 0, 0, 0)));
    assembly.installHarnesses(assembly.harnesses.plan.referenceKit);
    owner.select("lifter");
    println("Mounted lifter; approaching populated plate.");
    _ = std.io.Stdio.stdout().flush();
    transfer.approach("backplate");
    println("Reached four-cup capture plane.");
    _ = std.io.Stdio.stdout().flush();
    final input:CabinetPanelTransfer.CabinetPanelPickup = {
      panel: "work/backplate",
      present: true,
      fixtureReleased: true,
      vacuumReady: true
    };
    final start = owner.worldPose("work/backplate");
    final clock = owner.cell.timeSeconds;
    for (fault in ["identity", "missing", "clamped", "seal"]) {
      final bad = {
        panel: fault == "identity" ? "work/cover" : input.panel,
        present: fault != "missing",
        fixtureReleased: fault != "clamped",
        vacuumReady: fault != "seal"
      };
      refuses(() -> transfer.capture("backplate", bad));
      check(owner.cell.timeSeconds == clock && owner.cell.parent("work/backplate") == "fixture"
        && owner.worldPose("work/backplate").translation().sub(start.translation()).norm() < 1e-12,
        "Refused pickup must preserve the fixture, clock and panel pose");
    }
    final members = [];
    for (id in product.modules) {
      members.push("work/" + id);
      for (i in 1...3) {
        members.push('work/$id-support$i');
        members.push('work/$id-screw$i');
      }
    }
    for (c in product.connections) members.push("work/" + c.harness);
    final relative:Map<String, Transform3> = [];
    for (id in members) relative.set(id, start.inverse().compose(owner.worldPose(id)));
    transfer.capture("backplate", input);
    check(owner.carriesPanel("work/backplate")
      && owner.worldPose("work/backplate").translation().sub(start.translation()).norm() < 1e-12,
      "Pickup must transfer the measured pose without teleporting the populated plate");
    refuses(() -> owner.select("driver"));
    refuses(() -> transfer.placeCaptured("cover"));
    refuses(() -> transfer.approach("backplate"));
    refuses(() -> owner.setLifterContact(null));
    println("Captured plate; lifting retained population.");
    _ = std.io.Stdio.stdout().flush();
    transfer.liftCaptured("backplate");
    println("Lifted plate; checking retained screw geometry.");
    _ = std.io.Stdio.stdout().flush();
    check(owner.worldPose("work/backplate").translation().z - start.translation().z > 0.1,
      "Certified arm playback must lift the complete populated panel above the shell");
    final screw = "work/controller-screw1";
    final head = owner.worldPose(screw).compose(Transform3.from(Vec3(0, 0, 0.0012), materia.spatial.Quat.identity()));
    final cube =
      [for (x in [-0.00005, 0.00005]) for (y in [-0.00005, 0.00005]) for (z in [-0.00005, 0.00005]) for (v in [
        x,
        y,
        z
      ]) v];
    owner.addProcessPart({id: "panel-test-obstruction", pose: head, hulls: [cube]});
    final q = owner.planner.coordinates();
    check(!owner.planner.certify(q, q) && owner.planner.failure != null && owner.planner.failure.contains(screw),
      "Arm collision queries must follow accepted screw geometry on the lifted panel: " + owner.planner.failure);
    owner.cell.observe("panel-test-obstruction", Transform3.from(Vec3(5, 5, 5), materia.spatial.Quat.identity()));
    owner.planner.observationsChanged();
    check(owner.planner.certify(q, q),
      "Removing the observed obstruction must restore actual populated-panel clearance");
    println("Retained screw clearance checked; placing plate.");
    _ = std.io.Stdio.stdout().flush();
    transfer.placeCaptured("backplate");
    check(owner.cell.parent("work/backplate") == "work/enclosure" && !owner.carriesPanel("work/backplate"),
      "Actual panel motion must finish on its named enclosure mount");
    for (id in members) {
      final actual = owner.worldPose("work/backplate").inverse().compose(owner.worldPose(id));
      final expected = relative.get(id);
      if (expected == null) throw "Missing original attachment transform";
      check(actual.translation().sub(expected.translation()).norm() < 1e-10
        && actual.rotation().angularDistance(expected.rotation()) < 1e-7,
        "Every module, support, screw and harness must preserve its attachment: " + id);
    }
    check(owner.cell.parent("work/cover") == null && owner.cell.timeSeconds == owner.planner.timeSeconds,
      "Transfer must retain the original clock and leave the cover in its kit");
    check(poses.used().length == 2,
      "Panel pickup and enclosure placement must consume explicit qualified pose inputs");
    println('Populated plate transfer: pickup faults, retained children, certified lift/placement, moved screw collision geometry and enclosure seating passed at ${owner.cell.timeSeconds} planning seconds.');
  }
}
