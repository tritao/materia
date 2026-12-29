import materia.process.screwdriving.ScrewPlan;
import materia.process.screwdriving.ScrewdriverOutputs;
import materia.process.screwdriving.ScrewdriverSensor;
import materia.process.screwdriving.ScrewdrivingMotion;
import materia.process.screwdriving.ScrewdrivingRunner;
import materia.robot.tool.ScrewdriverContract;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

private class FinalOutputs implements ScrewdriverOutputs {
  public var running = false;
  public var holding = false;
  public function new() {}
  public function selectProgram(slot:Int):Void {}
  public function start(on:Bool):Void running = on;
  public function reverse(on:Bool):Void {}
  public function vacuum(on:Bool):Void holding = on;
}
private class FinalMotion implements ScrewdrivingMotion {
  public final targets:Array<Transform3> = [];
  public var stopRequests = 0;
  var done = false;
  var idle = true;
  public function new() {}
  public function move(target:Transform3, contact:Bool):Void {
    targets.push(target);
    done = false;
    idle = false;
  }
  public function update(dt:Float):Void {
    done = true;
    idle = true;
  }
  public function completed():Bool return done;
  public function failure():Null<String> return null;
  public function synchronize():Void {}
  public function stop():Void {
    stopRequests++;
    idle = false;
    done = false;
  }
  public function stopped():Bool return idle;
  public function resetAfterSafety():Void {}
  public function abort():Void done = false;
}

/** Final recontact starts at the installed socket, then follows and recovers the retained engagement. */
class ScrewFinalPassTests {
  static var count = 0;
  static function check(value:Bool, message:String):Void {
    count++;
    if (!value) throw message;
  }
  static function plan():ScrewPlan {
    final head = Transform3.from(Vec3(0.2, 0.1, 0.302), Quat.fromAxisAngle(Vec3(0, 0, 1), 0.1));
    return ScrewPlan({
      fastening: "final-probe",
      slot: 1,
      program: ScrewdriverProcessTests.program(),
      pickup: Transform3.from(Vec3(1, 1, 1), Quat.identity()),
      entry: Transform3.from(Vec3(0, 0, 0), Quat.identity()),
      leadMm: 1,
      runDownMm: 2,
      approach: 0.04,
      finalContact: {socket: head, advanceMm: 1.8}
    });
  }
  static function runner(motion:FinalMotion,
      outputs:FinalOutputs):ScrewdrivingRunner return ScrewdrivingRunner(motion,
    outputs, () -> {
      throw "Final pass queried a presenter";
    });
  public static function run():Void {
    count = 0;
    final request = plan();
    final motion = FinalMotion();
    final outputs = FinalOutputs();
    final drive = runner(motion, outputs);
    check(Math.abs(request.entry.translation().z - 0.3002) < 1e-9 && request.entry.rotation().z != 0,
      "Final reference retains the installed socket's roll and actual calibrated travel");
    final moved = request.transformed(Transform3.from(Vec3(1, 2, 3), Quat.identity()));
    final contact = moved.finalContact;
    check(contact != null && Math.abs(contact.socket.translation().z - 3.302) < 1e-9 && contact.advanceMm == 1.8,
      "Localizing the plan transforms its installed contact without changing advancement units");
    drive.run(request);
    check(Math.abs(motion.targets[0].translation().z - 0.262) < 1e-9 && !outputs.running && !outputs.holding,
      "Final approaches the actual installed socket with spindle and vacuum off");
    final baseReading = ScrewdriverSensor.idle();
    var reading = baseReading with {angle: 12.7, strokeMm: request.strokeMm};
    drive.update(0.01, reading);
    drive.update(0.01, reading);
    check(outputs.holding && !outputs.running && motion.targets.length == 2,
      "Final seals at the actual socket before asking for compression");
    reading = reading with {vacuum: true};
    drive.update(0.01, reading);
    check(!outputs.running && Math.abs(motion.targets[2].translation().z - (0.302 + request.strokeMm / 1000)) < 1e-9,
      "Final compresses the feed only after acquiring the installed body");
    drive.update(0.01, reading);
    check(outputs.running && motion.targets.length == 3,
      "Final starts after recontact without pickup or presenter transfer");
    reading = reading with {strokeMm: reading.strokeMm - 1};
    drive.update(0.01, reading);
    check(Math.abs(motion.targets[3].translation().z - (0.302 + (request.strokeMm + 1) / 1000)) < 1e-9,
      "Following begins at retained advancement and corrects measured compression");
    reading = reading with {torqueNm: 9.9, angle: 13.1, speed: 2.0, result: ScrewdriverContract.OK};
    drive.update(0.01, reading);
    drive.update(0.01, reading);
    check(!outputs.running && outputs.holding && !drive.completed(),
      "Final retains vacuum until measured spindle stop");
    reading = reading with {speed: 0.0};
    drive.update(0.01, reading);
    reading = reading with {vacuum: false};
    drive.update(0.01, reading);
    drive.update(0.01, reading);
    var result = drive.tighteningResult;
    check(drive.completed() && result != null && result.angle == 13.1
      && result.torqueNm == 9.9 && Math.abs(motion.targets[motion.targets.length - 1].translation().z - 0.2602) < 1e-9,
      "Final preserves cumulative feedback and retracts along the original engaged thread");
    final lostMotion = FinalMotion();
    final lostOutputs = FinalOutputs();
    final lost = runner(lostMotion, lostOutputs);
    lost.run(request);
    final lostBase = ScrewdriverSensor.idle();
    reading = lostBase with {angle: 12.7};
    lost.update(0.01, reading);
    lost.update(0.01, reading);
    reading = reading with {vacuum: true};
    lost.update(0.01, reading);
    reading = reading with {vacuum: false};
    lost.update(0.01, reading);
    check(lostMotion.stopRequests == 1 && !lostOutputs.running && lost.failure() == null,
      "Vacuum loss during final engagement requests a controlled arm stop");
    lost.update(0.01, reading);
    result = lost.tighteningResult;
    check(lost.failure() != null
      && result != null && result.outcome == ScrewdriverContract.SCREW_LOST && result.angle == 12.7,
      "Stopped final contact preserves the retained angle and measured loss");
    println('Screw final-pass runner: $count checks passed');
  }
}
