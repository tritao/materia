import materia.machine.testing.MobileWeldStationsFixture;
import materia.machine.testing.MobileWelderCellFixture;
import materia.machine.testing.MobileWelderPreviewFixture;
import materia.process.WeldStationPlanner.WeldStationPlan;
import materia.process.WeldingArtifact;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import std.bytes.Bytes;

/** Optical diagnostic only: execute a checked station/seam against the full
 * CAD cell. This is not the whole-weldment station-cover milestone gate. */
class TrackedStationPreview {
  public static function cell():Bytes {
    final cell = MobileWelderCellFixture(true);
    final scene = MobileWelderPreviewFixture.design(cell);
    final stations = MobileWeldStationsFixture(cell, scene);
    final id = "station:9:2:3";
    final selected = [
      for (seam in stations.seams)
        if (seam.a.member == "work/beam" && seam.b.member == "work/postLeft" && seam.normalB.y > 0.9) seam
    ];
    if (selected.length != 1) throw "Optical diagnostic needs one CAD beam/post-left positive-Y fillet";
    final name = selected[0].name();
    final candidates = [for (candidate in stations.candidates) if (candidate.id == id) candidate];
    if (candidates.length != 1) throw "Optical diagnostic needs one declared station";
    final station = candidates[0];
    var reason = stations.screen(station, name);
    if (reason != null) throw reason;
    if (stations.route(stations.start, station.pose) == null)
      throw "Diagnostic station has no checked navigation route";
    reason = stations.verify(station, name);
    if (reason != null) throw reason;
    final failure = stations.verifySchedule(WeldStationPlan([station], [[name]], 0.0));
    if (failure != null) throw failure.reason;
    final schedule = stations.verifiedSchedules.get(stations.scheduleKey(station, [name]));
    if (schedule == null) throw "Diagnostic station has no checked schedule";
    final tools:Array<SceneArtifact.SceneArtifactRobotTool> = scene.robotTools
      ?? throw Exception("Missing robot tools");
    final lasers = [for (sensor in scene.robotSensors ?? []) if (sensor.kind == "laser") sensor];
    if (lasers.length != 1) throw "Diagnostic cell needs one declared profiler";
    final steps:Array<SceneArtifactMissionStep> = [
      {kind: "goTo", pose: {x: station.pose.x, y: station.pose.y, yaw: station.pose.yaw}},
      {kind: "findWork", at: tools[0].contact, contactWork: stations.contactWork()}
    ];
    for (step in schedule.steps) {
      if (step.kind == "weld") {
        final weld = WeldingArtifact.weld(step) ?? throw Exception("Weld step has no weld");
        weld.trackingSensor = lasers[0].id;
      }
      steps.push(step);
    }
    steps.push({kind: "stow", at: tools[0].contact});
    scene.missions = [{steps: steps}];
    return SceneArtifact.encode(scene);
  }
}
