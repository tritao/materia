import materia.machine.testing.MobileWeldStationsFixture;
import materia.machine.testing.MobileWelderCellFixture;
import materia.machine.testing.MobileWelderPreviewFixture;
import materia.machine.welding.WeldingRecipe;
import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.TrackedWeldingRunner;
import materia.process.WeldScenePlan;
import materia.process.WeldingArtifact;
import materia.robot.spatial.SpatialOps;
import materia.spatial.Pose2;
import materia.spatial.Quat;
import materia.spatial.Vec3;

/** Diagnose a complete CAD fillet with checked viewing poses, without device submission. */
class StationViewTests {
  public static function main():Void {
    run(std.process.Environment.arguments());
  }

  public static function run(?args:Array<String>):Void {
    final cell = MobileWelderCellFixture(true);
    final stations = MobileWeldStationsFixture(cell, MobileWelderPreviewFixture.design(cell));
    final argv = args ?? [];
    if (argv.length == 1 && argv[0] == "list") {
      for (seam in stations.seams)
        println('CAD seam ${seam.name()}: ${seam.start.x},${seam.start.y},${seam.start.z} to ${seam.stop.x},${seam.stop.y},${seam.stop.z}');
      return;
    }
    if (argv.length != 0 && argv.length != 2 && argv.length != 3)
      throw "Usage: StationViewTests [station-id CAD-seam-name [schedule|reachable-schedule|oblique|headings]]";
    final diagnostic = argv.length >= 2;
    final id = diagnostic ? argv[0] : "station:9:2:3";
    final defaults = [
      for (seam in stations.seams)
        if (seam.a.member == "work/beam" && seam.b.member == "work/postLeft" && seam.normalB.y > 0.9) seam
    ];
    if (!diagnostic && defaults.length != 1)
      throw "Station view regression needs one CAD beam/post-left positive-Y fillet";
    final name = diagnostic ? argv[1] : defaults[0].name();
    final candidates = [for (candidate in stations.candidates) if (candidate.id == id) candidate];
    final seams = [for (candidate in stations.seams) if (candidate.name() == name) candidate];
    if (candidates.length != 1 || seams.length != 1) throw "Station view needs one declared station and CAD seam";
    final station = candidates[0];
    final seam = seams[0];
    final planning = stations.context(station);
    final scene = stations.scene;
    final placement = materia.cad.modeling.AssemblyState(scene.assemblyDefinition
      ?? throw Exception("Missing assembly definition"), scene.assemblyState);
    final robotSensors = scene.robotSensors;
    if (robotSensors == null) throw "Station view needs mounted sensors";
    final lasers = [for (sensor in robotSensors) if (sensor.kind == "laser") sensor];
    if (lasers.length != 1) throw "Station view needs one mounted CAD laser";
    final laser = lasers[0];
    final tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool> = scene.robotTools
      ?? throw Exception("Missing robot tools");
    final contact = tools[0].contact;
    final camera = materia.assembly.AssemblyFrames
      .compose(materia.assembly.AssemblyFrames.inverse(placement.worldConnector(contact.occurrence,
      contact.connector)), placement.worldConnector(laser.mount.occurrence, laser.mount.connector));
    final calibration:materia.project.SceneArtifact.SceneArtifactLaser = laser.laser
      ?? throw Exception("Missing laser");
    final calibratedNormal = Quat(camera.qx, camera.qy, camera.qz, camera.qw)
      .rotate(Vec3.fromArray(calibration.sheetNormal));
    if (argv.length == 3 && argv[2] == "headings") {
      final definition:materia.assembly.AssemblyDefinition = scene.assemblyDefinition
        ?? throw Exception("Missing assembly definition");
      final flat = materia.assembly.AssemblyDefinitionFlattener.flatten(definition);
      final firstJoint = [for (joint in flat.joints) if (joint.id == stations.arm.group.jointIds[0]) joint][0];
      final mounted = placement.worldConnector(firstJoint.parent, firstJoint.parentConnector);
      final base:materia.project.SceneArtifact.SceneArtifactMobileBase = scene.mobileBase
        ?? throw Exception("Missing mobile base");
      final origin:materia.project.SceneArtifact.SceneArtifactFloorPose = base.origin
        ?? throw Exception("Missing origin");
      final offset = SpatialOps.fromPose2(Pose2(origin.x, origin.y, origin.yaw))
        .inverse()
        .transformPointVec(Vec3(mounted.x * scene.metresPerUnit, mounted.y * scene.metresPerUnit,
        mounted.z * scene.metresPerUnit));
      final site = station.pose.compose(Pose2(offset.x, offset.y));
      var accepted = 0;
      for (turn in [Math.PI / 6, -Math.PI / 6, Math.PI / 3, -Math.PI / 3]) {
        final yaw = station.pose.yaw + turn;
        final c = Math.cos(yaw);
        final sin = Math.sin(yaw);
        final trial = materia.process.WeldStationPlanner.WeldStationCandidate('heading-trial:$id:$turn',
          Pose2(site.x - c * offset.x + sin * offset.y, site.y - sin * offset.x - c * offset.y, yaw));
        var reason = stations.screen(trial, name);
        if (reason == null
          && stations.route(stations.start, trial.pose) == null) {
          reason = "no checked navigation route";
        }
        if (reason == null) reason = stations.verify(trial, name);
        if (reason == null) {
          final failure = stations.verifySchedule(materia.process.WeldStationPlanner.WeldStationPlan([trial], [[name]],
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
    final where = SpatialOps.fromPose2(station.pose).inverse().compose(stations.work);
    final step = WeldingRecipe.passStep(seam.legSize, {
      diameterMm: cell.robot.feeder.wireDiameterMm,
      depositionEfficiency: cell.robot.feeder.depositionEfficiency,
      maxSpeedMPerMin: cell.robot.feeder.maxSpeedMPerMin
    }, [seam], cell.weldment().reference, stations.metal, stations.scene.metresPerUnit);
    final weld:SceneArtifactWeld = WeldingArtifact.weld(step) ?? throw Exception("Missing weld");
    final plan = WeldScenePlan.pass(weld, weld.passes[0], where);
    var found = 0;
    final rolls = argv.length == 3 && argv[2] == "oblique" ? [
      0.0,
      Math.PI,
      Math.PI / 6,
      -Math.PI / 6,
      5 * Math.PI / 6,
      -5 * Math.PI / 6
    ] : stations.viewRolls;
    for (roll in rolls) {
      try {
        final selected = planning.checked(plan, stations.ready, TrackedWeldingRunner.ORIENTATION_POLICY, [roll]);
        final joint:materia.process.WeldJointGeometry = selected.problem.plan.segments[0].joint
          ?? throw Exception("Missing joint");
        final tangent = joint.stop.sub(joint.start).normalized();
        final normal = selected.problem.plan.start().rotation().rotate(calibratedNormal);
        final transverse = Math.abs(normal.dot(tangent));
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
      final names:Array<String> = [];
      for (item in stations.seams) {
        final reason = argv[2] == "reachable-schedule" ? stations.verify(station, item.name()) : null;
        if (reason == null) names.push(item.name());
        else println('CAD station cannot assign ${item.name()}: $reason');
      }
      if (names.length == 0) throw "Station has no individually checked seams";
      println('CAD station checks its reachable group: ${names.join(", ")}');
      final failure = stations.verifySchedule(materia.process.WeldStationPlanner.WeldStationPlan([station], [names],
        0.0));
      if (failure != null) throw failure.reason;
      println("Complete CAD station schedule passed");
    }
  }
}
