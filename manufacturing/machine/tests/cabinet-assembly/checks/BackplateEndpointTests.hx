import materia.cad.modeling.AssemblyState;
import materia.process.screwdriving.ScrewPlan;
import materia.process.screwdriving.ScrewScenePlan;
import materia.process.screwdriving.ScrewdrivingArtifact;

/** Actual driver/CAD endpoint checks in the prepared twelve-job scene.
 * This is preflight only: no path, pickup or completed assembly is inferred.
 */
class BackplateEndpointTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    final product = CabinetProduct();
    final scene = CabinetScrewdrivingCell.scene(false, true, product.modules, false, true);
    final planner = CabinetPathPlanner(scene);
    final reference = planner.coordinates();
    final def = scene.assemblyDefinition;
    if (def == null) throw "Missing backplate assembly definition";
    final tools = scene.robotTools;
    if (tools == null || tools.length == 0) throw "Missing robot tool";
    final missions = scene.missions;
    if (missions == null || missions.length == 0) throw "Missing backplate mission";
    final cad = AssemblyState(def, scene.assemblyState);
    final at = tools[0].contact;
    final flange = CabinetToolExchange.metric(cad.worldConnector("arm/toolFlange", "face"));
    final flangeTtcp =
      flange.inverse().compose(CabinetToolExchange.metric(cad.worldConnector(at.occurrence, at.connector)));
    var count = 0;
    planner.withCollisionChecks(() -> {
      for (step in missions[0].steps) {
        final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
          missions[0].steps);
        if (job == null) throw "Missing backplate fastening";
        final presenter = job.presenter;
        if (presenter == null) throw "Missing backplate presenter";
        final plan = ScrewScenePlan.plan(job, CabinetToolExchange.metric(cad.worldPose(presenter)),
          CabinetToolExchange.metric(cad.worldPose(job.frame)));
        for (tcp in [ScrewPlan.along(plan.pickupPose(), -plan.approach), ScrewPlan.along(plan.entry, -plan.approach)]) {
          final target = tcp.compose(flangeTtcp.inverse()), q = planner.flangeCoordinates(target, job.screw);
          check(planner.certify(q, q, job.screw),
            'Endpoint must be collision-free for ${job.screw}: ${planner.failure}');
          for (i in 0...6) cad.setJoint('arm/j${i+1}', q[i]);
          cad.forwardKinematics();
          final actual = CabinetToolExchange.metric(cad.worldConnector("arm/toolFlange", "face"));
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
