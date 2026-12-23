package app;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import processkit.session.MissionPerception;
import processkit.session.MissionPerception.LookSkill;
import robotkit.streams.CameraImage;
import spatialkit.Quat;
import std.Int64;
import std.bytes.Bytes;

/** A registered place must control handling orientation independently of physical truth. */
@:access(processkit.session.MissionHandling)
@:access(processkit.session.MissionPerception)
class TendingVisionFrameTests {
  public static function run(root:String):Void {
    var cell = MachineTendingProjectTests.openTendingCell(root, "offset-trays");
    try {
      var mission = processkit.session.MissionSessionProvider.player(cell.simulation);
      if (mission == null) throw "Vision frame fixture lost its mission";
      MachineTendingProjectTests.checkTendingHandlingOrientations(mission);
      var handling = mission.handling, perception = handling.perception;
      if (perception == null) throw "Vision frame fixture lost its perception";
      var places = [
        for (step in mission.mission.steps)
          if (step.kind == "place" && step.at != null && step.at.occurrence.startsWith("outfeedTray/"))
          step
      ];
      if (places.length != 4) throw "Vision frame fixture needs four deliveries";
      var step = places[0], at = step.at, channel = step.tool;
      if (at == null || channel == null) throw "Vision frame fixture lost its selected place/tool";
      var truth = handling.designFrame(at.occurrence);
      var delta = new AssemblyFrame(0.0, 0.0, 0.0, 0.0, 0.0, Math.sin(0.1), Math.cos(0.1));
      var estimated = AssemblyFrames.compose(delta, truth);
      var connector = handling.connectorFrame(at);
      perception.registeredPlaces.set(MissionPerception.key(at), AssemblyFrames.compose(estimated, connector));
      handling.heldToolRotations.set(channel, Quat.identity());
      handling.heldToolYaws.remove(channel);
      // A null roll leaves just the registered carrier and the retained grasp rotation.
      var place:materia.project.SceneArtifact.SceneArtifactMissionStep = {kind: "place", at: at, tool: channel};
      var orientation = handling.orientation(place, channel);
      if (orientation == null) throw "Gripper placement lost its orientation callback";
      var actual = orientation(), expected = new Quat(estimated.qx, estimated.qy, estimated.qz, estimated.qw);
      ProjectSourceTestSupport.check(actual.angularDistance(expected) < 1e-7,
        "Placement follows registered heading instead of physical truth");
      var physical = new Quat(truth.qx, truth.qy, truth.qz, truth.qw);
      ProjectSourceTestSupport.check(actual.angularDistance(physical) > 0.19,
        "The orientation fixture distinguishes registration from truth");
      perception.registeredPlaces.remove(MissionPerception.key(at));
      ProjectSourceTestSupport.check(orientation().angularDistance(physical) < 1e-7,
        "Unregistered placements retain their ordinary carrier heading");
      // Advance the camera clock without running or triggering the mission.
      Present.of(cell.simulation.activeSession()).step();
      var looks = [for (planned in mission.mission.steps) if (planned.kind == "look"
        && planned.look != null) planned.look];
      if (looks.length == 0) throw "Vision frame fixture needs a look";
      checkFrames(perception, looks[0]);
    } catch (error:Exception) {
      cell.simulation.dispose();
      cell.session.dispose();
      throw error;
    }
    cell.simulation.dispose();
    cell.session.dispose();
  }

  static function checkFrames(perception:MissionPerception, view:materia.project.SceneArtifact.SceneArtifactLook):Void {
    var runtime = perception.robot.runtime, snapshot = perception.robot.robot.snapshot();
    var model = perception.sensor(view.camera).camera;
    if (model == null || Int64.compare(snapshot.sourceTimestampNs, Int64.ofInt(0)) <= 0)
      throw "Frame pairing fixture needs camera intrinsics and an advanced clock";
    var rgb = new CameraImage(model.width, model.height, "rgb8", Bytes.alloc(model.width * model.height * 3));
    var depth = new CameraImage(model.width, model.height, "depth32f", Bytes.alloc(model.width * model.height * 4));
    var sequence = Int64.ofInt(0);
    for (id in [SimulatedCameras.COLOR, SimulatedCameras.DEPTH]) {
      var prior = perception.latest(view.camera + "/" + id);
      if (prior != null && Int64.compare(prior.sequence, sequence) > 0) sequence = prior.sequence;
    }
    function publish(id:String, number:Int, stamp:Int64):Void
      runtime.publishSensorFrame(view.camera + "/" + id,
        [],
        Int64.add(sequence, Int64.ofInt(number)),
        stamp,
        snapshot.sourceClockId,
        id == SimulatedCameras.COLOR ? rgb : depth);
    var trigger = perception.trigger;
    perception.trigger = _ -> {};
    try {
      var look = new LookSkill(perception, view);
      look.start();
      var earlier = Int64.sub(snapshot.sourceTimestampNs, Int64.ofInt(1));
      publish(SimulatedCameras.COLOR, 1, earlier);
      publish(SimulatedCameras.DEPTH, 1, earlier);
      look.update(snapshot, 0.01);
      ProjectSourceTestSupport.check(look.failure == null,
        "A pending exposure from before this look cannot register at its new mount pose");
      publish(SimulatedCameras.COLOR, 2, snapshot.sourceTimestampNs);
      publish(SimulatedCameras.DEPTH, 3, snapshot.sourceTimestampNs);
      look.update(snapshot, 0.01);
      ProjectSourceTestSupport.check(look.failure == null,
        "Different colour and depth exposure sequences wait for their matching pair");
      publish(SimulatedCameras.COLOR, 3, earlier);
      look.update(snapshot, 0.01);
      ProjectSourceTestSupport.check(look.failure == null,
        "Matching counters with different capture times cannot form one exposure");
      publish(SimulatedCameras.COLOR, 4, snapshot.sourceTimestampNs);
      publish(SimulatedCameras.DEPTH, 4, snapshot.sourceTimestampNs);
      look.update(snapshot, 0.01);
      ProjectSourceTestSupport.check(look.failure != null && look.failure.message.indexOf("markers") >= 0,
        "A fresh matching pair reaches marker registration and reports the deliberately blank image");
    } catch (error:Exception) {
      perception.trigger = trigger;
      throw error;
    }
    perception.trigger = trigger;
  }
}
