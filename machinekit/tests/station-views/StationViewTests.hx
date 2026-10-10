import processkit.WeldScenePlan;
import processkit.TrackedWeldingRunner;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import machinekit.welding.WeldingRecipe;

/** Diagnose a complete CAD fillet with checked viewing poses, without device submission. */
@:access(MobileWeldStations)
class StationViewTests {
  static function main():Int {
    var cell=new MobileWelderCell(true);
    var stations=new MobileWeldStations(cell,MobileWelderPreview.design(cell));
    var args=Sys.args();
    if(args.length!=0 && args.length!=2 && args.length!=3)throw "Usage: StationViewTests [station-id CAD-seam-name [schedule|reachable-schedule|oblique]]";
    var diagnostic=args.length>=2;
    var id=diagnostic ? args[0] : "station:9:2:3";
    var name=diagnostic ? args[1] : "work/basePlate:box.+z|work/upright:box.+y";
    var station=[for(candidate in stations.candidates)if(candidate.id==id)candidate][0];
    var seam=[for(candidate in stations.seams)if(candidate.name()==name)candidate][0];
    var planning=stations.context(station);
    var where=Transform3.fromPose2(station.pose).inverse().compose(stations.work);
    var step=WeldingRecipe.passStep(seam.legSize,{diameterMm:cell.robot.feeder.wireDiameterMm,
      depositionEfficiency:cell.robot.feeder.depositionEfficiency,maxSpeedMPerMin:cell.robot.feeder.maxSpeedMPerMin},
      [seam],cell.weldment().reference,stations.metal,stations.scene.metresPerUnit);
    var weld:materia.project.SceneArtifact.SceneArtifactWeld=cast step.weld;
    var plan=WeldScenePlan.pass(weld,weld.passes[0],where);
    var found=0;
    var rolls=args.length==3 && args[2]=="oblique" ?
      [0.0,Math.PI,Math.PI/6,-Math.PI/6,5*Math.PI/6,-5*Math.PI/6] : stations.viewRolls;
    for(roll in rolls) {
      try {
        var selected=planning.checked(plan,stations.ready,TrackedWeldingRunner.ORIENTATION_POLICY,[roll]);
        var joint:processkit.WeldJointGeometry=cast selected.problem.plan.segments[0].joint;
        var tangent=joint.stop.sub(joint.start).normalized();
        var normal=selected.problem.plan.start().rotation.rotate(new Vec3(1.0,0.0,0.0));
        var transverse=Math.abs(normal.dot(tangent));
        if(transverse<0.7)throw "Checked diagnostic view is not a transverse section";
        found++;
        Sys.println('CAD station view: $id $name roll=$roll transverse=$transverse, complete checked route passed');
      }catch(error:Dynamic) {
        if(!diagnostic)throw 'CAD production view rejected: roll=$roll ${Std.string(error)}';
        Sys.println('CAD production view rejected: roll=$roll ${Std.string(error)}');
      }
    }
    if(found==0)throw "No checked production viewing pose for the CAD fillet";
    if(!diagnostic && found!=stations.viewRolls.length)
      throw "Expected every calibrated camera-side view for the CAD regression fillet";
    if(args.length==3 && args[2]!="oblique") {
      if(args[2]!="schedule" && args[2]!="reachable-schedule")throw "Unknown station schedule diagnostic";
      var names:Array<String> = [];
      for(item in stations.seams) {
        var reason=args[2]=="reachable-schedule" ? stations.verify(station,item.name()) : null;
        if(reason==null)names.push(item.name());
        else Sys.println('CAD station cannot assign ${item.name()}: $reason');
      }
      if(names.length==0)throw "Station has no individually checked seams";
      Sys.println('CAD station checks its reachable group: ${names.join(", ")}');
      var failure=stations.verifySchedule(new processkit.WeldStationPlanner.WeldStationPlan([station],[names],0.0));
      if(failure!=null)throw failure.reason;
      Sys.println("Complete CAD station schedule passed");
    }
    return 0;
  }
}
