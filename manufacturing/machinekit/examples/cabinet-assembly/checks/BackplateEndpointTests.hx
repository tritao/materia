import cadkit.modeling.AssemblyState;
import processkit.screwdriving.ScrewPlan;
import processkit.screwdriving.ScrewScenePlan;

/** Actual driver/CAD endpoint checks in the prepared twelve-job scene.
 * This is preflight only: no path, pickup or completed assembly is inferred.
 */
class BackplateEndpointTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    var product = new CabinetProduct(),
      scene = CabinetScrewdrivingCell.scene(false, true, product.modules, false, true);
    var planner = new CabinetPathPlanner(scene), reference = planner.coordinates();
    var def = scene.assemblyDefinition;
    if (def == null) throw "Missing backplate assembly definition";
    var tools = scene.robotTools;
    if (tools == null || tools.length == 0) throw "Missing robot tool";
    var missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Missing backplate mission";
    var cad = new AssemblyState(def, scene.assemblyState), at = tools[0].contact;
    var flange = CabinetToolExchange.metric(cad.worldConnector("arm/toolFlange", "face"));
    var flangeTtcp =
      flange.inverse().compose(CabinetToolExchange.metric(cad.worldConnector(at.occurrence, at.connector)));
    var count = 0;
    planner.withCollisionChecks(() -> {
      for (step in missions[0].steps) {
        var job = materia.project.SceneScrewInvocation.job(step.screw, missions[0].steps);
        if (job == null) throw "Missing backplate fastening";
        var presenter = job.presenter;
        if (presenter == null) throw "Missing backplate presenter";
        var plan = ScrewScenePlan.plan(job, CabinetToolExchange.metric(cad.worldPose(presenter)),
          CabinetToolExchange.metric(cad.worldPose(job.frame)));
        for (tcp in [ScrewPlan.along(plan.pickupPose(), -plan.approach), ScrewPlan.along(plan.entry, -plan.approach)]) {
          var target = tcp.compose(flangeTtcp.inverse()), q = planner.flangeCoordinates(target, job.screw);
          check(planner.certify(q, q, job.screw),
            'Endpoint must be collision-free for ${job.screw}: ${planner.failure}');
          for (i in 0...6) cad.setJoint('arm/j${i+1}', q[i]);
          cad.forwardKinematics();
          var actual = CabinetToolExchange.metric(cad.worldConnector("arm/toolFlange", "face"));
          check(actual.translation().sub(target.translation()).norm() < 0.000005
            && actual.rotation().angularDistance(target.rotation()) < 0.00005,
            "Separate CAD FK must reproduce the accepted full-frame endpoint");
          for (i in 0...6) {
            check(planner.coordinates()[i] == reference[i],
              "Endpoint preflight must preserve the executed arm state");
          }
          count++;
        }
      }
      return true;
    });
    check(count == 24 && planner.timeSeconds == 0, "All twelve pickup/work endpoints must qualify without execution");
    println("Backplate endpoint preflight: all twelve pickup/work approaches pass collision and independent CAD FK without movement.");
  }
}
