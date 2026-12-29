import haxeon.animation.AnimationAsset;
import haxeon.animation.rig.HumanoidRig;
import materia.automation.facility.Facility;
import materia.automation.facility.Lane;
import materia.automation.facility.Rack;
import materia.automation.facility.RackSlot;
import materia.automation.facility.RackSlotPose;
import materia.automation.facility.Station;
import materia.automation.facility.Zone;
import materia.human.HumanBodyProxy;
import materia.human.HumanCharacter;
import materia.human.HumanDescription;
import materia.human.action.ApproachFor;
import materia.human.action.Pick;
import materia.human.action.Place;
import materia.human.action.WalkTo;
import materia.human.facility.FacilityJobs;
import materia.human.job.HumanJob;
import materia.human.job.HumanJobSpec;
import materia.human.sim.HumanWorker;
import materia.human.sim.HumanZone;
import materia.robot.mobile.Footprint;
import materia.robot.navigation.Path;
import materia.spatial.Pose2;
import materia.spatial.Transform3;
import nativekit.scene.Scene;
import nativekit.sim.MotionType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimFrame;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;

class HumanSimTests {
  static function main():Void {
    final probe = std.process.Environment.variable("HUMANKIT_PROBE");
    if (probe != null) {
      ArmFlipProbe.run(probe);
      return;
    }
    if (std.process.Environment.variable("HUMANKIT_BODYCLEAR") != null) {
      BodyClearanceProbe.run();
      return;
    }
    PacedStepTests.run();
    WorkerResetTests.run();
    PlaceWithdrawTests.run();
    UniversalSweepTests.run();
    // The bundled worker re-skinned onto the library skeleton: the same layouts, bar the low shelves its shorter arms cannot reach.
    if (std.process.Environment.variable("HUMANKIT_CHARACTER") == null)
      UniversalSweepTests.run("quaternius/worker-ual.glb");
    TorsoClearanceTests.run();
    MotionQualityTests.run();
    ScenarioSweepTests.run();
    GraspShapeTests.run();
    FacilitySweepTests.run();
    TwoHandSweepTests.run();
    PressSweepTests.run();
    final asset = AnimationAsset.load("../../../anim/assets/quaternius/worker.glb");
    final rig = HumanoidRig.detect(asset);
    final scene = Scene.create();
    final world = MujocoSimWorld.create(scene, {timestep: 1.0 / 60.0, physicsSubsteps: 4, gravity: [0.0, 0.0, -9.81]});
    final session = SimSession(scene, world.nativeHandle());
    final human = HumanCharacter(scene, asset, rig, null, "worker");
    human.advance(0.0);
    final proxy = HumanBodyProxy.standard(human.pose, HumanDescription.measure(human.pose, human.height()));
    final worker = HumanWorker(session, human, proxy, Transform3(0.0, 0.0, 0.0));
    worker.addZone(HumanZone("start", [[-0.5, -0.5], [0.5, -0.5], [0.5, 0.5], [-0.5, 0.5]]));
    var samples = 0;
    var seenStart = false;
    var leftStart = false;
    worker.onTick = (_, signals) -> {
      samples++;
      if (signals.zones.contains("start")) seenStart = true;
      if (seenStart && !signals.zones.contains("start")) leftStart = true;
    };
    // An 8 cm part on a pedestal whose top is at 1.06 m, and a table of the
    // same height 1 m further on. The palm grasps just above the part's top;
    // Place puts the part's centre where it rests on the table.
    final partHalf = 0.04;
    final surface = 1.06;
    final partStart = [0.9, -0.2, surface + partHalf];
    final part = session.createObject(MotionType.Dynamic,
      SimShape.box(partHalf, partHalf, partHalf),
      Transform3(partStart[0], partStart[1], partStart[2]),
      0.1);
    final robot = session.createActor([SimShape.sphere(0.05)], [Transform3(3.0, 0.0, 1.5)]);
    worker.addRobotLink("arm", robot.partBody(0), 0.05);
    session.createObject(MotionType.Static,
      SimShape.box(0.2, 0.2, 0.05),
      Transform3(partStart[0], partStart[1], surface - 0.05));
    session.createObject(MotionType.Static, SimShape.box(4.0, 4.0, 0.1), Transform3(0.0, 0.0, -0.05));
    final placePoint = [partStart[0] + 1.0, partStart[1], surface + partHalf];
    final table = session.createObject(MotionType.Static,
      SimShape.box(0.2, 0.2, 0.05),
      Transform3(placePoint[0], placePoint[1], surface - 0.05));
    final targets = JobTargets();
    targets.boxes.set("part", {center: partStart.copy(), halfExtents: [partHalf, partHalf, partHalf], yaw: 0.0});
    targets.boxes.set("table",
      {center: [placePoint[0], placePoint[1], surface - 0.05], halfExtents: [0.2, 0.2, 0.05], yaw: 0.0});
    final objectsById:Map<String, nativekit.sim.SimObject> = Map();
    objectsById.set("part", part);
    objectsById.set("table", table);
    final spec =
      HumanJobSpec.parse('{"version":1,"loop":false,"steps":[{"action":"pick","object":"part"},{"action":"place","onto":"table"}]}');
    worker.runSpec(spec, targets, objectsById);
    final noCarrier = session.objectCarrier(part);
    var sawHold = false;
    var sawRelease = false;
    var beforeRelease:Null<Transform3> = null;
    for (tick in 0...600) {
      worker.advance();
      session.step();
      final captured = session.capture();
      final currentPose = captured.objectPose(part);
      captured.dispose();
      final carrier = session.objectCarrier(part);
      // Reaching for the part must not knock it before the hand closes.
      if (!sawHold && Math.sqrt(Math.pow(currentPose.x - partStart[0],
        2) + Math.pow(currentPose.y - partStart[1], 2) + Math.pow(currentPose.z - partStart[2],
        2))
        > 0.01) {
        throw 'The reach disturbed the part before the grip at tick $tick: ${currentPose.x}, ${currentPose.y}, ${currentPose.z}';
      }
      if (carrier != noCarrier) sawHold = true;
      if (sawHold && carrier != noCarrier && beforeRelease != null) {
        final moving = Math.sqrt(Math.pow(currentPose.x - beforeRelease.x,
          2) + Math.pow(currentPose.y - beforeRelease.y,
          2) + Math.pow(currentPose.z - beforeRelease.z,
          2));
        if (moving > 0.15) throw 'Carried part jumped during Place at tick $tick: $moving';
      }
      if (sawHold && carrier == noCarrier && !sawRelease) {
        sawRelease = true;
        if (beforeRelease == null) throw "Release lacked a previous hand pose";
        final jump = Math.sqrt(Math.pow(currentPose.x - beforeRelease.x,
          2) + Math.pow(currentPose.y - beforeRelease.y, 2) + Math.pow(currentPose.z - beforeRelease.z,
          2));
        if (jump > 0.05) throw 'Part jumped away from the hand on release: $jump';
      }
      beforeRelease = currentPose;
      if (worker.currentJobDone()) break;
    }
    var finalPose:Null<Transform3> = null;
    var speed = Math.POSITIVE_INFINITY;
    for (settleTick in 0...450) {
      worker.advance();
      session.step();
      final frame = session.capture();
      final current = frame.objectPose(part);
      frame.dispose();
      if (finalPose != null) {
        speed = Math.sqrt(Math.pow(current.x - finalPose.x, 2) + Math.pow(current.y - finalPose.y,
          2) + Math.pow(current.z - finalPose.z,
          2)) / session.fixedTimestep();
        final horizontalNow = Math.sqrt(Math.pow(current.x - placePoint[0], 2) + Math.pow(current.y - placePoint[1],
          2));
        if (settleTick >= 90 && speed < 0.001 && horizontalNow < 0.02 && Math.abs(current.z - placePoint[2]) < 0.01) {
          finalPose = current;
          break;
        }
      }
      finalPose = current;
    }
    if (!sawHold
      || !sawRelease || samples == 0 || !seenStart || !leftStart || worker.currentJobFailure() != null
      || !worker.currentJobDone()) {
      throw 'Worker did not complete job or zone transitions: ${worker.currentJobFailure()} samples=$samples start=$seenStart left=$leftStart';
    }
    if (finalPose == null) throw "Placed part produced no final pose";
    final horizontal = Math.sqrt(Math.pow(finalPose.x - placePoint[0], 2) + Math.pow(finalPose.y - placePoint[1], 2));
    final vertical = Math.abs(finalPose.z - placePoint[2]);
    // Place levels the part in the hand: it rests flat, not tipped on an edge.
    final tilt = 2 * Math.asin(Math.min(1.0, Math.sqrt(finalPose.qx * finalPose.qx + finalPose.qy * finalPose.qy)));
    if (tilt > 0.035) throw 'Placed part rests tilted by $tilt rad';
    if (horizontal > 0.02 || vertical > 0.01 || speed
      > 0.001) {
      throw 'Placed part missed target: horizontal=$horizontal vertical=$vertical speed=$speed pose=${finalPose.x}, ${finalPose.y}, ${finalPose.z}';
    }
    println('human sim placement: pick=${worker.pickError()} horizontal=$horizontal vertical=$vertical speed=$speed residual=${worker.placementError()}');
    final now = session.simulationTime();
    robot.pushKeyframe(now, [Transform3(3.0, 0.0, 1.5)]);
    robot.pushKeyframe(now + 0.5, [Transform3(2.0, 0.0, 1.5)]);
    var previous = Math.POSITIVE_INFINITY;
    worker.onTick = (_, signals) -> {
      final value = signals.separation.get("arm");
      if (value == null || value > previous + 0.005) throw 'Robot separation did not decrease: $value after $previous';
      final captured = session.capture();
      final manual = expectedSeparation(captured, worker, captured.actorPose(robot, 0), 0.05);
      captured.dispose();
      if (Math.abs(manual - value) > 1e-6) throw 'Separation differs from capsule bounds: $value vs $manual';
      previous = value;
    };
    for (_ in 0...30) {
      worker.advance();
      session.step();
    }
    if (previous == Math.POSITIVE_INFINITY) throw "No separation samples";
    worker.dispose();
    session.dispose();
    world.dispose();
    human.dispose();
    scene.dispose();
    releaseMidWalk(asset, rig);
    bothHands(asset, rig);
    facilityShortRetreat(asset, rig);
  }

  static function bothHands(asset:AnimationAsset, rig:HumanoidRig):Void {
    final scene = Scene.create();
    final world = MujocoSimWorld.create(scene, {timestep: 1.0 / 60.0, physicsSubsteps: 4, gravity: [0.0, 0.0, -9.81]});
    final session = SimSession(scene, world.nativeHandle());
    final human = HumanCharacter(scene, asset, rig, null, "both hands worker");
    human.advance(0.0);
    final proxy = HumanBodyProxy.standard(human.pose, HumanDescription.measure(human.pose, human.height()));
    final worker = HumanWorker(session, human, proxy, Transform3(0, 0, 0));
    final part = session.createObject(MotionType.Dynamic,
      SimShape.box(0.18, 0.08, 0.04),
      Transform3(0.9, 0.0, 1.10),
      0.2);
    session.createObject(MotionType.Static, SimShape.box(0.25, 0.25, 0.05), Transform3(0.9, 0, 1.01));
    final table = session.createObject(MotionType.Static, SimShape.box(0.3, 0.3, 0.05), Transform3(1.9, 0, 1.01));
    session.createObject(MotionType.Static, SimShape.box(4, 4, 0.1), Transform3(0, 0, -0.05));
    final targets = JobTargets();
    targets.boxes.set("wide-part", {center: [0.9, 0, 1.10], halfExtents: [0.18, 0.08, 0.04], yaw: 0.0});
    targets.boxes.set("table", {center: [1.9, 0, 1.01], halfExtents: [0.3, 0.3, 0.05], yaw: 0.0});
    final objects:Map<String, nativekit.sim.SimObject> = Map();
    objects.set("wide-part", part);
    objects.set("table", table);
    final spec =
      HumanJobSpec.parse('{"version":1,"loop":false,"steps":[{"action":"pick","object":"wide-part","hand":"both"},{"action":"place","onto":"table","hand":"both"}]}');
    worker.runSpec(spec, targets, objects);
    var sawTwoHandHold = false;
    var sawRelease = false;
    final noCarrier = session.objectCarrier(part);
    var settledHoldTicks = 0;
    for (tick in 0...900) {
      worker.advance();
      session.step();
      if (sawTwoHandHold && session.objectCarrier(part) == noCarrier) sawRelease = true;
      if (worker.body.heldPoint(materia.human.HumanLimb.ArmL) != null
        && worker.body.heldPoint(materia.human.HumanLimb.ArmR) != null) {
        sawTwoHandHold = true;
        settledHoldTicks++;
        if (settledHoldTicks > 15) {
          final heldFrame = session.capture();
          final heldPose = heldFrame.objectPose(part);
          heldFrame.dispose();
          final palm = worker.body.gripPoint(materia.human.HumanLimb.ArmR);
          final dx = palm[0] - heldPose.x;
          final dy = palm[1] - heldPose.y;
          final sinYaw = 2 * (heldPose.qw * heldPose.qz + heldPose.qx * heldPose.qy);
          final cosYaw = 1 - 2 * (heldPose.qy * heldPose.qy + heldPose.qz * heldPose.qz);
          final lateral = Math.abs(-sinYaw * dx + cosYaw * dy);
          if (lateral < 0.04) throw 'Right palm sank into the carried part: lateral=$lateral at tick $tick';
        }
      } else {
        settledHoldTicks = 0;
      }
      if (worker.currentJobDone()) break;
    }
    if (part.motion != MotionType.Dynamic || !sawTwoHandHold || !sawRelease || !worker.currentJobDone()
      || worker.currentJobFailure() != null) {
      throw 'Both-hands job failed: ${worker.currentJobFailure()}';
    }
    for (_ in 0...240) {
      worker.advance();
      session.step();
    }
    var frame = session.capture();
    final pose = frame.objectPose(part);
    frame.dispose();
    worker.advance();
    session.step();
    frame = session.capture();
    final nextPose = frame.objectPose(part);
    frame.dispose();
    final restSpeed = Math.sqrt(Math.pow(nextPose.x - pose.x, 2) + Math.pow(nextPose.y - pose.y,
      2) + Math.pow(nextPose.z - pose.z,
      2)) / session.fixedTimestep();
    final tilt = 2 * Math.asin(Math.min(1.0, Math.sqrt(pose.qx * pose.qx + pose.qy * pose.qy)));
    if (Math.abs(pose.x - 1.9) > 0.02 || Math.abs(pose.y) > 0.02
      || Math.abs(pose.z - 1.10) > 0.01) {
      throw 'Both-hands part missed table: ${pose.x}, ${pose.y}, ${pose.z}';
    }
    if (tilt > 0.035 || restSpeed > 0.001) throw 'Both-hands part did not settle flat: tilt=$tilt speed=$restSpeed';
    objects.set("wide-part", table);
    worker.runSpec(spec, targets, objects);
    final nonDynamicFailure = worker.currentJobFailure();
    if (nonDynamicFailure == null
      || !nonDynamicFailure.contains("dynamic")) {
      throw "A non-dynamic job object did not fail";
    }
    final missing = HumanJobSpec.parse('{"version":1,"loop":false,"steps":[{"action":"pick","object":"gone"}]}');
    worker.runSpec(missing, targets, objects);
    final missingFailure = worker.currentJobFailure();
    if (missingFailure == null
      || !missingFailure.contains("gone")) {
      throw "An unresolved job object did not fail";
    }
    final loop =
      HumanJobSpec.parse('{"version":1,"loop":true,"steps":[{"action":"walkTo","target":{"point":[0,0]}},{"action":"walkTo","target":{"point":[1,0]}}]}');
    worker.runSpec(loop, targets, objects);
    for (_ in 0...400) {
      worker.advance();
      session.step();
      if (worker.currentJobDone()) break;
    }
    if (!worker.currentJobDone() || worker.currentJobFailure() != null) throw "Loop's first pass failed";
    worker.advance();
    session.step();
    if (worker.currentJobDone()) throw "Loop did not start its second pass";
    for (_ in 0...400) {
      worker.advance();
      session.step();
      if (worker.currentJobDone()) break;
    }
    if (!worker.currentJobDone()) throw "Loop's second pass did not finish";
    final badLoop =
      HumanJobSpec.parse('{"version":1,"loop":true,"steps":[{"action":"press","target":{"point":[0.8,0,5]}}]}');
    worker.runSpec(badLoop, targets, objects);
    for (_ in 0...20) {
      worker.advance();
      session.step();
      if (worker.currentJobDone()) break;
    }
    final firstFailure = worker.currentJobFailure();
    if (firstFailure == null) throw "Failing loop had no first failure";
    for (_ in 0...20) {
      worker.advance();
      session.step();
    }
    if (worker.currentJobFailure() != firstFailure
      || !worker.currentJobDone()) {
      throw "Loop restarted after its first failure";
    }
    worker.dispose();
    session.dispose();
    world.dispose();
    human.dispose();
    scene.dispose();
  }

  static function expectedSeparation(frame:SimFrame, worker:HumanWorker, point:Transform3, radius:Float):Float {
    var minimum = Math.POSITIVE_INFINITY;
    for (index in 0...worker.actor.proxy.capsules.length) {
      final capsule = worker.actor.proxy.capsules[index];
      final pose = frame.actorPose(worker.actor.actor, index);
      final axis = [
        2 * (pose.qx * pose.qz + pose.qw * pose.qy),
        2 * (pose.qy * pose.qz - pose.qw * pose.qx),
        1 - 2 * (pose.qx * pose.qx + pose.qy * pose.qy)
      ];
      final half = capsule.length * 0.5;
      var along = (point.x - pose.x) * axis[0] + (point.y - pose.y) * axis[1] + (point.z - pose.z) * axis[2];
      along = Math.max(-half, Math.min(half, along));
      final dx = point.x - pose.x - axis[0] * along;
      final dy = point.y - pose.y - axis[1] * along;
      final dz = point.z - pose.z - axis[2] * along;
      minimum = Math.min(minimum, Math.max(0, Math.sqrt(dx * dx + dy * dy + dz * dz) - capsule.radius - radius));
    }
    return minimum;
  }

  static function facilityShortRetreat(asset:AnimationAsset, rig:HumanoidRig):Void {
    final scene = Scene.create();
    final world = MujocoSimWorld.create(scene, {timestep: 1.0 / 60.0, physicsSubsteps: 4, gravity: [0.0, 0.0, -9.81]});
    final session = SimSession(scene, world.nativeHandle());
    final human = HumanCharacter(scene, asset, rig, null, "facility worker");
    human.advance(0.0);
    final proxy = HumanBodyProxy.standard(human.pose, HumanDescription.measure(human.pose, human.height()));
    final worker = HumanWorker(session, human, proxy, Transform3(0, 0, 0));
    final facility = Facility("short-retreat", "Short retreat");
    facility.addZone(Zone("floor", "Floor", "map", Footprint.rectangle(8, 8)));
    final rack = Rack("rack",
      "Rack",
      "floor",
      "map",
      Pose2(0.9, -0.2),
      [RackSlot("part", RackSlotPose(0, 0, 1.15))]);
    final table = Station("table", "Table", "floor", "map", Pose2(1.9, -0.2));
    facility.addRack(rack);
    facility.addStation(table);
    facility.addLane(Lane("carry", "rack", "table", Path([rack.pose, table.pose], "map"), 1, 1));
    final part = session.createObject(MotionType.Dynamic,
      SimShape.box(0.04, 0.04, 0.04),
      Transform3(0.9, -0.2, 1.10),
      0.1);
    session.createObject(MotionType.Static, SimShape.box(0.2, 0.2, 0.05), Transform3(0.9, -0.2, 1.01));
    session.createObject(MotionType.Static, SimShape.box(0.25, 0.25, 0.05), Transform3(2.55, -0.2, 1.01));
    session.createObject(MotionType.Static, SimShape.box(4, 4, 0.1), Transform3(0, 0, -0.05));
    final job = FacilityJobs.fetch(facility, "rack", "part").deliver("table", [2.55, -0.2, 1.15]);
    final actions = job.orderedActions();
    worker.bindPick(cast(actions[1], Pick), part, [0.9, -0.2, 1.15]);
    worker.bindPlace(cast(actions[4], Place), part, [0.9, -0.2, 1.15]);
    worker.run(job);
    final noCarrier = session.objectCarrier(part);
    var sawHold = false;
    var sawRelease = false;
    var releaseDistance = Math.POSITIVE_INFINITY;
    for (_ in 0...1000) {
      worker.advance();
      session.step();
      final carrier = session.objectCarrier(part);
      if (carrier != noCarrier) sawHold = true;
      if (sawHold && carrier == noCarrier && !sawRelease) {
        sawRelease = true;
        final frame = session.capture();
        final pose = frame.objectPose(part);
        frame.dispose();
        final root = worker.body.rootTransform();
        releaseDistance = Math.sqrt(Math.pow(root[12] - pose.x, 2) + Math.pow(root[13] - pose.y, 2));
      }
      if (worker.currentJobDone()) break;
    }
    if (part.motion != MotionType.Dynamic
      || !sawHold || !sawRelease || releaseDistance >= 1.0 || !worker.currentJobDone() || worker.currentJobFailure()
      != null) {
      throw 'Facility delivery did not release after 0.65 m retreat: ${worker.currentJobFailure()}';
    }
    final root = worker.body.rootTransform();
    final retreat = Math.sqrt(Math.pow(root[12] - 2.55, 2) + Math.pow(root[13] + 0.2, 2));
    if (Math.abs(retreat - 0.65) > 0.08) throw 'Facility retreat was not 0.65 m: $retreat';
    worker.dispose();
    session.dispose();
    world.dispose();
    human.dispose();
    scene.dispose();
  }

  static function releaseMidWalk(asset:AnimationAsset, rig:HumanoidRig):Void {
    final scene = Scene.create();
    final world = MujocoSimWorld.create(scene, {timestep: 1.0 / 60.0, physicsSubsteps: 4, gravity: [0.0, 0.0, -9.81]});
    final session = SimSession(scene, world.nativeHandle());
    final human = HumanCharacter(scene, asset, rig, null, "release worker");
    human.advance(0.0);
    final proxy = HumanBodyProxy.standard(human.pose, HumanDescription.measure(human.pose, human.height()));
    final worker = HumanWorker(session, human, proxy, Transform3(0, 0, 0));
    // A part on a pedestal whose top is at 1.06 m, picked from above.
    final part = session.createObject(MotionType.Dynamic,
      SimShape.box(0.04, 0.04, 0.04),
      Transform3(0.9, -0.3, 1.10),
      0.05);
    session.createObject(MotionType.Static, SimShape.box(0.1, 0.1, 0.05), Transform3(0.9, -0.3, 1.01));
    final point = [0.9, -0.3, 1.15];
    session.createObject(MotionType.Static, SimShape.box(4, 4, 0.1), Transform3(0, 0, -0.1));
    final freeBox = session.createObject(MotionType.Dynamic, SimShape.box(0.1, 0.1, 0.1), Transform3(0.5, 0, 0.1),
      0.2);
    final pick = Pick(point, [ArmR], 0.1);
    worker.bindPick(pick, part, point);
    worker.run(HumanJob().add(ApproachFor(point, ArmR)).add(pick).add(WalkTo([1.5, 0], 1.0)));
    var released = false;
    var releaseHeight = 0.0;
    for (_ in 0...300) {
      worker.advance();
      session.step();
      if (!released && worker.body.rootTransform()[12] > 1.2 && session.objectCarrier(part) == worker.handBody(ArmR)) {
        final frame = session.capture();
        releaseHeight = frame.objectPose(part).z;
        frame.dispose();
        session.releaseObject(part);
        released = true;
      }
    }
    final frame = session.capture();
    final fallen = frame.objectPose(part);
    final pushed = frame.objectPose(freeBox);
    frame.dispose();
    if (!released || fallen.z
      >= releaseHeight - 0.2) {
      throw 'Mid-walk release did not fall: released=$released $releaseHeight to ${fallen.z}';
    }
    if (Math.abs(pushed.x - 0.5) < 0.02
      && Math.abs(pushed.y) < 0.02) {
      throw 'HumanActor did not push the free box: ${pushed.x}, ${pushed.y}';
    }
    worker.dispose();
    session.dispose();
    world.dispose();
    human.dispose();
    scene.dispose();
  }
}
