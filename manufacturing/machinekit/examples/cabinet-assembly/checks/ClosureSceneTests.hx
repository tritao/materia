import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyRecord.AssemblyFrame;

class ClosureSceneTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    var scene = CabinetClosureCell.scene();
    var def = scene.assemblyDefinition;
    if (def == null) throw "Missing closure definition";
    var missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Missing closure mission";
    var tools = scene.robotTools;
    if (tools == null || tools.length == 0) throw "Missing closure tool";
    var state = new AssemblyState(def, scene.assemblyState);
    var flat = AssemblyDefinitionFlattener.flatten(def), product = new CabinetProduct(), seen:Map<String, Bool> = [];
    var engagement = missions[0].screwEngagement;
    if (engagement == null) throw "Missing closure fidelity";
    check(missions[0].steps.length == 20
      && engagement.mode == materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.ProcessModel,
      "Whole cabinet needs twenty actual shared process jobs");
    for (step in missions[0].steps) {
      var job = materia.project.SceneScrewInvocation.job(step.screw, missions[0].steps);
      if (job == null) throw "Missing actual fastening";
      check(!seen.exists(job.screw), "Every actual product screw needs one independent packet/presenter");
      seen.set(job.screw, true);
      for (id in [job.screw, job.presenter, job.frame, job.clamped])
        check(flat.occurrences.filter(o -> o.id == id).length == 1, "A packet must bind actual CAD occurrences");
      check(flat.joints.filter(j -> j.child == job.screw).length == 0, "Every screw must start free in its presenter");
    }
    var robot = new CabinetPlanningRobot(scene), reached = 0;
    for (step in missions[0].steps) {
      var job = materia.project.SceneScrewInvocation.job(step.screw, missions[0].steps);
      if (job == null) throw "Missing closure job";
      if (job.clamped != "work/backplate" && job.clamped != "work/cover") continue;
      var entry = CabinetToolExchange.metric(state.worldPose(job.frame))
        .compose(processkit.screwdriving.ScrewScenePlan.frame(job.entry));
      var point = entry.translation().sub(entry.rotation().rotate(new spatialkit.Vec3(0, 0, 0.04))),
        r = entry.rotation();
      var target = new AssemblyFrame(point.x * 1000, point.y * 1000, point.z * 1000, r.x, r.y, r.z, r.w);
      check(robot.solveToolFrame(target), "Actual closure socket approach must be reachable: " + job.screw);
      var tool = tools[0],
        actual = CabinetToolExchange.metric(robot.state.worldConnector(tool.contact.occurrence,
          tool.contact.connector));
      check(actual.translation().sub(point).norm() < 0.000005 && actual.rotation().angularDistance(r) < 0.00005,
        "Independent source CAD FK must agree with each closure approach");
      reached++;
    }
    check(reached == 8, "Both closure phases need four reachable actual socket approaches");
    var planner = new CabinetPathPlanner(scene), q = planner.coordinates();
    check(planner.certify(q, q), "Prepared whole-cabinet arm start must clear the actual cell CAD: " + planner.failure);
    for (entry in product.members) check(flat.occurrences.filter(o -> o.id == "work/" + entry.id).length == 1,
      "Prepared closure source must include every product occurrence");
    for (part in ["backplate", "cover"]) {
      check(flat.joints.filter(j -> j.child == "work/" + part).length == 0,
        "Panels must not start installed in the enclosure");
      var at = state.worldPose("work/" + part), shell = state.worldPose("work/enclosure");
      check(Math.abs(at.x - shell.x) + Math.abs(at.y - shell.y) > 300,
        "Panel kit/fixture must remain separate from the purchased shell");
    }
    for (c in product.connections) check(state.worldPose("work/" + c.harness).x > 1900
      && flat.joints.filter(j -> j.child == "work/" + c.harness).length == 0,
      "Harnesses must remain uninstalled kit inputs");
    for (id in product.modules) for (i in 1...3)
      check(flat.joints.filter(j -> j.parent == "work/backplate" && j.child == 'work/$id-support$i').length == 1,
      "Freeing the fixture plate must preserve its purchased support subtree");
    check(flat.joints.filter(j -> j.parent == "work/backplate" && j.child == "work/controller").length == 1,
      "The retained seated-controller boundary must follow the staged plate");
    check(Math.abs(state.worldPose("work/backplate").z - CabinetPlacementCell.TABLE_Z
      - CabinetBackplateLayout.CONTACT_GAP_MM) < 1e-8,
      "Fixture plate needs its explicit conservative departure gap");
    var plate = state.worldPose("work/backplate"),
      support = state.worldPose("work/controller-support1"),
      controller = state.worldPose("work/controller");
    state.setRootPose("work/backplate",
      materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.translation(0, 0, 50), plate));
    check(Math.abs(state.worldPose("work/controller-support1").z - support.z - 50) < 1e-8
      && Math.abs(state.worldPose("work/controller").z - controller.z - 50) < 1e-8,
      "Prepared fixed support/controller children must follow their freed plate root");
    check(materia.project.SceneArtifact.encode(scene).length > 0, "Prepared whole-cell inputs must encode as a scene");
    println("Closure prepared scene: all 57 product occurrences, twenty shared screw jobs, independent kits, retained subtrees, eight closure approaches/FK and initial arm CAD clearance passed.");
  }
}
