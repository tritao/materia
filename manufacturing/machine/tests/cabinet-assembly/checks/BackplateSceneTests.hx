import materia.assembly.AssemblyDefinitionFlattener;
import materia.cad.modeling.AssemblyState;
import materia.process.screwdriving.ScrewdrivingArtifact;

class BackplateSceneTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    final scene = CabinetBackplateCell.scene();
    final layout = CabinetBackplateLayout();
    final def = scene.assemblyDefinition;
    if (def == null) throw "Missing backplate definition";
    final missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Missing backplate mission";
    final state = AssemblyState(def, scene.assemblyState);
    final flat = AssemblyDefinitionFlattener.flatten(def);
    check(missions[0].steps.length == 12, "Every module fastener must have its own real screw job");
    final engagement = ScrewdrivingArtifact.settings(missions[0]).screwEngagement;
    if (engagement == null) throw "Prepared backplate needs an explicit process fidelity";
    check(engagement.mode
      == materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagementMode.ProcessModel,
      "Backplate fastening must remain at shared process fidelity");
    final seen:Map<String, Bool> = [];
    for (step in missions[0].steps) {
      final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
        missions[0].steps);
      if (job == null) throw "Prepared backplate lost a named screw job";
      check(!seen.exists(job.screw), "Fastener jobs must retain unique actual part identities");
      seen.set(job.screw, true);
      check(flat.occurrences.count(o -> o.id == job.screw || o.id == job.presenter || o.id == job.frame
        || o.id == job.clamped) == 4,
        "Every fastening must reference actual screw, presenter, support and clamped module CAD");
    }
    for (id in layout.product.modules) {
      final actual = state.worldPose("work/" + id);
      final expected = id == "controller" ? layout.target(id) : layout.presentation(id);
      check(Math.abs(actual.x - expected.x) + Math.abs(actual.y - expected.y) + Math.abs(actual.z - expected.z) < 1e-8,
        "Only the declared controller boundary may start seated; remaining modules must stay in their kit");
      if (id != "controller") {
        check(!flat.joints.any(j -> j.child == "work/" + id),
          "Kitted modules must have independent roots rather than final design mates");
        final seat = state.worldConnector('kit/$id/seat-r0-c0-x-1-y-1', "seat-" + id);
        check(Math.abs(actual.x - seat.x) + Math.abs(actual.y - seat.y)
          + Math.abs(actual.z - seat.z - CabinetBackplateLayout.CONTACT_GAP_MM) < 1e-8,
          "Every loose module must use its actual CAD tray datum and declared planning gap");
      }
      for (i in 1...3) check(seen.exists('work/$id-screw$i'), "Each module needs both actual fastener jobs");
    }
    check(materia.project.SceneArtifact.encode(scene).length > 0,
      "Prepared execution inputs must encode as an actual scene");
    println("Backplate prepared scene: five loose modules, seated controller and twelve distinct actual screw jobs passed.");
  }
}
