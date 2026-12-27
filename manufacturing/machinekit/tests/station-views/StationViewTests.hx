import machinekit.testing.MobileWeldStationsFixture;
import machinekit.testing.MobileWelderCellFixture;
import machinekit.testing.MobileWelderPreviewFixture;
import machinekit.welding.WeldingRecipe;
import processkit.TrackedWeldingRunner;
import processkit.WeldScenePlan;
import robotkit.spatial.SpatialOps;
import spatialkit.Pose2;
import spatialkit.Quat;
import spatialkit.Vec3;

/** Diagnose a complete CAD fillet with checked viewing poses, without device submission. */
class StationViewTests {
  public static function main():Void {
    run(std.process.Environment.arguments());
  }

  public static function run(?args:Array<String>):Void {
    var cell = new MobileWelderCellFixture(true);
    var stations = new MobileWeldStationsFixture(cell, MobileWelderPreviewFixture.design(cell));
    var argv = args ?? [];
    if (argv.length == 1 && argv[0] == "list") {
      for (seam in stations.seams)
        println('CAD seam ${seam.name()}: ${seam.start.x},${seam.start.y},${seam.start.z} to ${seam.stop.x},${seam.stop.y},${seam.stop.z}');
      return;
    }
    if (argv.length != 0 && argv.length != 2 && argv.length != 3)
      throw "Usage: StationViewTests [station-id CAD-seam-name [schedule|reachable-schedule|oblique|headings]]";
    var diagnostic = argv.length >= 2;
    var id = diagnostic ? argv[0] : "station:9:2:3";
    var defaults = [
      for (seam in stations.seams)
        if (seam.a.member == "work/beam" && seam.b.member == "work/postLeft" && seam.normalB.y > 0.9) seam
    ];
    if (!diagnostic && defaults.length != 1)
      throw "Station view regression needs one CAD beam/post-left positive-Y fillet";
    var name = diagnostic ? argv[1] : defaults[0].name();
    var candidates = [for (candidate in stations.candidates) if (candidate.id == id) candidate];
    var seams = [for (candidate in stations.seams) if (candidate.name() == name) candidate];
    if (candidates.length != 1 || seams.length != 1) throw "Station view needs one declared station and CAD seam";
    var station = candidates[0], seam = seams[0];
    var planning = stations.context(station);
    var scene = stations.scene;
    var placement = new cadkit.modeling.AssemblyState(scene.assemblyDefinition
      ?? throw new Exception("Missing assembly definition"), scene.assemblyState);
    var robotSensors = scene.robotSensors;
    if (robotSensors == null) throw "Station view needs mounted sensors";
    var lasers = [for (sensor in robotSensors) if (sensor.kind == "laser") sensor];
    if (lasers.length != 1) throw "Station view needs one mounted CAD laser";
    var laser = lasers[0];
    var tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool> = scene.robotTools
      ?? throw new Exception("Missing robot tools");
    var contact = tools[0].contact;
    var camera = materia.assembly.AssemblyFrames
      .compose(materia.assembly.AssemblyFrames.inverse(placement.worldConnector(contact.occurrence,
      contact.connector)), placement.worldConnector(laser.mount.occurrence, laser.mount.connector));
    var calibration:materia.project.SceneArtifact.SceneArtifactLaser = laser.laser
      ?? throw new Exception("Missing laser");
    var calibratedNormal = new Quat(camera.qx, camera.qy, camera.qz, camera.qw)
      .rotate(Vec3.fromArray(calibration.sheetNormal));
    if (argv.length == 3 && argv[2] == "headings") {
      var definition:materia.assembly.AssemblyDefinition = scene.assemblyDefinition
        ?? throw new Exception("Missing assembly definition");
      var flat = materia.assembly.AssemblyDefinitionFlattener.flatten(definition);
      var firstJoint = [for (joint in flat.joints) if (joint.id == stations.arm.group.jointIds[0]) joint][0];
      var mounted = placement.worldConnector(firstJoint.parent, firstJoint.parentConnector);
      var base:materia.project.SceneArtifact.SceneArtifactMobileBase = scene.mobileBase
        ?? throw new Exception("Missing mobile base");
      var origin:materia.project.SceneArtifact.SceneArtifactFloorPose = base.origin
        ?? throw new Exception("Missing origin");
      var offset = SpatialOps.fromPose2(new Pose2(origin.x, origin.y, origin.yaw))
        .inverse()
        .transformPointVec(new Vec3(mounted.x * scene.metresPerUnit, mounted.y * scene.metresPerUnit,
        mounted.z * scene.metresPerUnit));
      var site = station.pose.compose(new Pose2(offset.x, offset.y));
      var accepted = 0;
      for (turn in [Math.PI / 6, -Math.PI / 6, Math.PI / 3, -Math.PI / 3]) {
        var yaw = station.pose.yaw + turn, c = Math.cos(yaw), sin = Math.sin(yaw);
        var trial = new processkit.WeldStationPlanner.WeldStationCandidate('heading-trial:$id:$turn',
          new Pose2(site.x - c * offset.x + sin * offset.y, site.y - sin * offset.x - c * offset.y, yaw));
        var reason = stations.screen(trial, name);
        if (reason == null
          && stations.route(stations.start, trial.pose) == null) {
          reason = "no checked navigation route";
        }
        if (reason == null) reason = stations.verify(trial, name);
        if (reason == null) {
          var failure = stations.verifySchedule(new processkit.WeldStationPlanner.WeldStationPlan([trial], [[name]],
            0.0));
          if (failure != null) reason = failure.reason;
        }
        if (reason == null) {
          accepted++;
          println('CAD heading trial passed: $turn radians, navigation, registration, seam and stow');
        } else {
          println('CAD heading trial rejected: $turn radians: $reason');
        }
      }
      if (accepted == 0) throw "No checked refined heading for the intended CAD seam";
      return;
    }
    var where = SpatialOps.fromPose2(station.pose).inverse().compose(stations.work);
    var step = WeldingRecipe.passStep(seam.legSize, {
      diameterMm: cell.robot.feeder.wireDiameterMm,
      depositionEfficiency: cell.robot.feeder.depositionEfficiency,
      maxSpeedMPerMin: cell.robot.feeder.maxSpeedMPerMin
    }, [seam], cell.weldment().reference, stations.metal, stations.scene.metresPerUnit);
    var weld:materia.project.SceneArtifact.SceneArtifactWeld = step.weld ?? throw new Exception("Missing weld");
    var plan = WeldScenePlan.pass(weld, weld.passes[0], where);
    var found = 0;
    var rolls = argv.length == 3 && argv[2] == "oblique" ? [
      0.0,
      Math.PI,
      Math.PI / 6,
      -Math.PI / 6,
      5 * Math.PI / 6,
      -5 * Math.PI / 6
    ] : stations.viewRolls;
    for (roll in rolls) {
      try {
        var selected = planning.checked(plan, stations.ready, TrackedWeldingRunner.ORIENTATION_POLICY, [roll]);
        var joint:processkit.WeldJointGeometry = selected.problem.plan.segments[0].joint
          ?? throw new Exception("Missing joint");
        var tangent = joint.stop.sub(joint.start).normalized();
        var normal = selected.problem.plan.start().rotation().rotate(calibratedNormal);
        var transverse = Math.abs(normal.dot(tangent));
        if (transverse < 0.7) throw "Checked diagnostic view is not a transverse section";
        found++;
        println('CAD station view: $id $name roll=$roll transverse=$transverse, complete checked route passed');
      } catch (error:Exception) {
        if (!diagnostic) throw 'CAD production view rejected: roll=$roll ${error}';
        println('CAD production view rejected: roll=$roll ${error}');
      }
    }
    if (found == 0) throw "No checked production viewing pose for the CAD fillet";
    if (!diagnostic && found != stations.viewRolls.length)
      throw "Expected every calibrated camera-side view for the CAD regression fillet";
    if (argv.length == 3 && argv[2] != "oblique") {
      if (argv[2] != "schedule" && argv[2] != "reachable-schedule") throw "Unknown station schedule diagnostic";
      var names:Array<String> = [];
      for (item in stations.seams) {
        var reason = argv[2] == "reachable-schedule" ? stations.verify(station, item.name()) : null;
        if (reason == null) names.push(item.name());
        else println('CAD station cannot assign ${item.name()}: $reason');
      }
      if (names.length == 0) throw "Station has no individually checked seams";
      println('CAD station checks its reachable group: ${names.join(", ")}');
      var failure = stations.verifySchedule(new processkit.WeldStationPlanner.WeldStationPlan([station], [names], 0.0));
      if (failure != null) throw failure.reason;
      println("Complete CAD station schedule passed");
    }
  }
}
