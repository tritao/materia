import materia.motion.robot.CartesianAdmittance;
import materia.process.screwdriving.ForceGuidedScrewEntry;
import materia.process.screwdriving.ScrewEntryController;
import materia.robot.spatial.SpatialOps;
import materia.robot.spatial.Wrench3;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class ScrewEntryTests {
  static var checks = 0;
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
  public static function run():Void {
    final sensorPose = Transform3.from(Vec3.zero(), Quat.identity());
    final tcpPose = Transform3.from(Vec3(0, 0, 0.03), Quat.identity());
    final tcpFromSensor = ForceGuidedScrewEntry.sensorTransformAtTcp(sensorPose, tcpPose);
    final shiftedWrench = SpatialOps.transformWrench(tcpFromSensor, Wrench3(Vec3(10, 0, 0), Vec3.zero()));
    check(Math.abs(tcpFromSensor.translation().z + 0.03) < 1e-12 && Math.abs(shiftedWrench.torque.y + 0.3) < 1e-12,
      "A sensor wrench is shifted from the mounted sensor origin to the screwdriver TCP");
    final turnedSensor = Transform3.from(Vec3.zero(), Quat.fromAxisAngle(Vec3(0, 0, 1), Math.PI / 2));
    final rotatedWrench = SpatialOps.transformWrench(ForceGuidedScrewEntry.sensorTransformAtTcp(turnedSensor,
      sensorPose), Wrench3(Vec3(1, 0, 0),
      Vec3.zero()));
    check(Math.abs(rotatedWrench.force.x) < 1e-12 && Math.abs(rotatedWrench.force.y - 1) < 1e-12,
      "A sensor wrench is rotated into the screwdriver TCP frame in the correct direction");
    final controller = CartesianAdmittance(Wrench3(Vec3(10, 0, 0), Vec3.zero()),
      [1, 1, 1, 1, 1, 1],
      [10, 10, 10, 10, 10, 10],
      0.05,
      0.1,
      0.01);
    final first = controller.step(Wrench3.zero(), 0.01);
    check(Math.abs(first.linearX + 0.05) < 1e-12 && first.linearY == 0 && first.angularZ == 0,
      "A force deficit moves against the measured external wrench at a bounded speed");
    final settled = controller.step(Wrench3(Vec3(10, 0, 0), Vec3.zero()), 0.01);
    check(Math.abs(settled.linearX + 0.045) < 1e-12,
      "Measured target force damps the prior correction instead of accumulating motion");
    controller.stop();
    final disturbed = controller.step(Wrench3(Vec3(-1000, 0, 0), Vec3(0, 0, 1000)), 0.01);
    check(disturbed.linearX < 0 && Math.abs(disturbed.linearX) <= controller.maxLinearSpeed + 1e-12
      && Math.abs(disturbed.angularZ) <= controller.maxAngularSpeed + 1e-12,
      "Large force disturbances remain inside explicit linear and angular speed bounds");
    controller.stop();
    final exactPeriod = controller.step(Wrench3.zero(), 0.01);
    controller.stop();
    final quantizedPeriod = controller.step(Wrench3.zero(), 0.010000001);
    check(Math.abs(exactPeriod.linearX - quantizedPeriod.linearX) < 1e-12,
      "A one-nanosecond clock quantization excess integrates only the commissioned period");
    var rejected = false;
    try controller.step(Wrench3.zero(), 0.010000003) catch (_:Exception) rejected = true;
    check(rejected, "An integration period beyond the commissioned bound is rejected");
    rejected = false;
    try CartesianAdmittance(Wrench3.zero(),
      [1, 0, 1, 1, 1, 1], [1, 1, 1, 1, 1, 1], 0.1, 0.1, 0.01) catch (_:Exception) rejected = true;
    check(rejected, "Missing or zero commissioned gains cannot silently enable force control");

    // A contact observation locates the opening. Queued braking then coasts outside the existing 0.5 mm lead-in.
    // The engage target must recover that observed location, rather than registering the coasting endpoint as a hole.
    final inserted = Transform3.from(Vec3(0.0001, 0.00043, 0.04), Quat.identity());
    final stopped = Transform3.from(Vec3(-0.00008, 0.000575, 0.04004), Quat.identity());
    final registered = Transform3.identity();
    final handoff = ForceGuidedScrewEntry.handoffTarget(inserted, stopped, registered);
    check(Math.sqrt(stopped.translation().x * stopped.translation().x
      + stopped.translation().y * stopped.translation().y) > 0.0005
      && Math.sqrt(handoff.translation().x * handoff.translation().x
      + handoff.translation().y * handoff.translation().y) < 0.0005,
      "The handoff recovers the contact-qualified location when braking drift exceeds the unchanged lead-in");
    check(Math.abs(handoff.translation().z - stopped.translation().z) < 1e-12
      && handoff.rotation().angularDistance(stopped.rotation()) < 1e-12,
      "Handoff preserves stopped axial travel and orientation instead of adding compression twice");
    final root = Transform3.from(Vec3(0.4, -0.2, 0.1), Quat.fromAxisAngle(Vec3(1, 1, 0).normalized(), 0.7));
    final rotated = ForceGuidedScrewEntry.handoffTarget(root.compose(inserted),
      root.compose(stopped),
      root.compose(registered));
    check(rotated.translation().sub(root.compose(handoff).translation()).norm() < 1e-12,
      "Contact registration and stopping are independent of the world orientation");
    final noDrift = ForceGuidedScrewEntry.handoffTarget(inserted, inserted, registered);
    check(noDrift.translation().sub(inserted.translation()).norm() < 1e-12,
      "A stop without lateral drift retains its original entry target");

    // Controller transitions under scripted measurements: u = x, v = y, advance along z.
    final limits = ScrewEntryLimits({
      contactForceN: 5.0,
      contactThresholdN: 2.0,
      confirmationSamples: 2,
      approachSpeed: 0.002,
      maximumLinearSpeed: 0.004,
      spiralRadius: 0.0016,
      spiralPitch: 0.0004,
      spiralSpeed: 0.002,
      trackingGainPerSecond: 10.0,
      trackingTolerance: 0.00015,
      entryAdvance: 0.0003,
      stallSeconds: 0.5
    });
    function entry():ScrewEntryController return ScrewEntryController(limits,
      Vec3(1, 0, 0),
      Vec3(0, 1, 0),
      0.04,
      0.00002,
      CartesianAdmittance(Wrench3(Vec3(0, 0, -5), Vec3.zero()),
      [80, 80, 80, 1, 1, 1],
      [4000, 4000, 4000, 20, 20, 20],
      0.004,
      0.01,
      0.01));
    function pressing(newtons:Float):Wrench3 return Wrench3(Vec3(0, 0, -newtons), Vec3.zero());
    final free = entry();
    final descent = free.step(Vec3(0, 0, 0.01), Wrench3.zero(), 0.01);
    check(free.phase == Approach
      && Math.abs(descent.linearZ - limits.approachSpeed) < 1e-12 && descent.linearX == 0 && descent.linearY == 0,
      "Unloaded, the screw descends at the approach speed on its axis");
    final loaded = free.step(Vec3(0, 0, 0.023), pressing(8), 0.01);
    check(free.phase == Approach && loaded.linearZ < limits.approachSpeed,
      "One loaded sample hands the axis to force regulation before contact is confirmed");
    free.step(Vec3(0, 0, 0.023), pressing(8), 0.01);
    check(free.phase == Search && free.searches == 1 && free.contactDepth == 0.023,
      "Confirmed contact above the CAD plane searches the touched surface");
    final sweep = free.step(Vec3(0, 0, 0.023), pressing(5), 0.01);
    check(free.spiralRadius() > 0 && Math.sqrt(sweep.linearX * sweep.linearX + sweep.linearY * sweep.linearY) > 0,
      "The spiral reference advances while the tool tracks it");
    free.step(Vec3(0, 0, 0.023 + limits.entryAdvance), pressing(1), 0.01);
    check(free.phase == Descend, "Dropping the entry advance below the touched surface descends through the hole");
    final guided = free.step(Vec3(0.0003, 0, 0.03), Wrench3(Vec3(-4, 0, 0), Vec3.zero()), 0.01);
    check(free.phase == Descend && guided.linearX < 0 && Math.abs(guided.linearZ - limits.approachSpeed) < 1e-12,
      "In a bore the wall's push, not a held target, sets the lateral motion");
    free.step(Vec3(0.0002, 0, 0.0404), Wrench3.zero(), 0.01);
    check(free.phase == Seated && free.failure == null,
      "Reaching the CAD plane plus the entry advance is the tightening handover, touching or not");
    final flat = entry();
    for (_ in 0...2) flat.step(Vec3(0, 0, 0.04), pressing(6), 0.01);
    check(flat.phase == Search, "Contact on the CAD plane itself is a surface to search, not a seated screw");
    final stalled = entry();
    for (_ in 0...2) stalled.step(Vec3(0, 0, 0.023), pressing(6), 0.01);
    var steps = 0;
    while (stalled.phase == Search && steps < 1000) {
      stalled.step(Vec3(0, 0, 0.023), pressing(6), 0.01);
      steps++;
    }
    final stalledFailure = stalled.failure;
    check(stalled.phase == Failed && stalledFailure != null && stalledFailure.contains("no progress")
      && steps < 100,
      'A tool that cannot follow the spiral fails after the stall time: ${stalled.failure}');
    rejected = false;
    try ScrewEntryController(limits,
      Vec3(1, 0, 0),
      Vec3(0, 1, 0),
      0.04,
      0.00002,
      CartesianAdmittance(Wrench3(Vec3(1, 0, -5), Vec3.zero()),
      [1, 1, 1, 1, 1, 1],
      [1, 1, 1, 1, 1, 1],
      0.004,
      0.01,
      0.01)) catch (_:Exception) rejected = true;
    check(rejected, "The admittance may regulate only the axial contact force");
    println('Screw entry control: $checks assertions passed');
  }
}
