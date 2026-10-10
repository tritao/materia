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
    var id="station:9:2:3",name="work/basePlate:box.+z|work/upright:box.+y";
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
    for(roll in stations.viewRolls) {
      try {
        var selected=planning.checked(plan,stations.ready,TrackedWeldingRunner.ORIENTATION_POLICY,[roll]);
        var joint:processkit.WeldJointGeometry=cast selected.problem.plan.segments[0].joint;
        var tangent=joint.stop.sub(joint.start).normalized();
        var normal=selected.problem.plan.start().rotation.rotate(new Vec3(1.0,0.0,0.0));
        var transverse=Math.abs(normal.dot(tangent));
        if(transverse<0.7)throw "Checked diagnostic view is not a transverse section";
        found++;
        Sys.println('CAD station view: $id $name roll=$roll transverse=$transverse, complete checked route passed');
      }catch(error:Dynamic)throw 'CAD production view rejected: roll=$roll ${Std.string(error)}';
    }
    if(found!=2)throw "Expected both calibrated camera-side views for the CAD fillet";
    return 0;
  }
}
