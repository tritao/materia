import machinekit.testing.MobileWeldStationsFixture;
import machinekit.testing.MobileWelderCellFixture;
import machinekit.testing.MobileWelderPreviewFixture;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import processkit.WeldStationPlanner.WeldStationPlan;
import std.bytes.Bytes;

/** Optical diagnostic only: execute a checked station/seam against the full
 * CAD cell. This is not the whole-weldment station-cover milestone gate. */
class TrackedStationPreview {
  public static function cell():Bytes {
    var cell = new MobileWelderCellFixture(true), scene = MobileWelderPreviewFixture.design(cell);
    var stations = new MobileWeldStationsFixture(cell, scene);
    var id = "station:9:2:3";
    var selected = [
      for (seam in stations.seams)
        if (seam.a.member == "work/beam" && seam.b.member == "work/postLeft" && seam.normalB.y > 0.9) seam
    ];
    if (selected.length != 1) throw "Optical diagnostic needs one CAD beam/post-left positive-Y fillet";
    var name = selected[0].name();
    var candidates = [for (candidate in stations.candidates) if (candidate.id == id) candidate];
    if (candidates.length != 1) throw "Optical diagnostic needs one declared station";
    var station = candidates[0];
    var reason = stations.screen(station, name);
    if (reason != null) throw reason;
    if (stations.route(stations.start, station.pose) == null)
      throw "Diagnostic station has no checked navigation route";
    reason = stations.verify(station, name);
    if (reason != null) throw reason;
    var failure = stations.verifySchedule(new WeldStationPlan([station], [[name]], 0.0));
    if (failure != null) throw failure.reason;
    var schedule = stations.verifiedSchedules.get(stations.scheduleKey(station, [name]));
    if (schedule == null) throw "Diagnostic station has no checked schedule";
    var tools:Array<SceneArtifact.SceneArtifactRobotTool> = scene.robotTools
      ?? throw new Exception("Missing robot tools");
    var lasers = [for (sensor in scene.robotSensors ?? []) if (sensor.kind == "laser") sensor];
    if (lasers.length != 1) throw "Diagnostic cell needs one declared profiler";
    var steps:Array<SceneArtifactMissionStep> = [
      {kind: "goTo", pose: {x: station.pose.x, y: station.pose.y, yaw: station.pose.yaw}},
      {kind: "findWork", at: tools[0].contact, contactWork: stations.contactWork()}
    ];
    for (step in schedule.steps) {
      if (step.kind == "weld") {
        var weld = step.weld ?? throw new Exception("Weld step has no weld");
        weld.trackingSensor = lasers[0].id;
      }
      steps.push(step);
    }
    steps.push({kind: "stow", at: tools[0].contact});
    scene.missions = [{steps: steps}];
    return SceneArtifact.encode(scene);
  }
}
