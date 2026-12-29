import RobotKitRuntime;
import materia.robot.core.RobotSnapshot;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.PathClockPolicy;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.profile.RobotDriveConfiguration;
import materia.robot.profile.RobotForkConfiguration;
import materia.robot.profile.RobotMobileConfiguration;
import materia.robot.profile.RobotProfile;
import materia.robot.profile.RobotProfileCodec;
import materia.robot.profile.RobotProfileCodec.RobotProfileCodecError;
import materia.robot.profile.RobotProfileWire;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillRunner;
import materia.robot.skill.SkillStatus;
import std.Int64;

/** This consumer deliberately depends only on robotkit-core. */
class CorePackageTests {
  static function main():Void {
    HydraulicModelTests.run();
    LimitInputsTests.run();
    HexDigitsTests.run();
    var published = Int64.ofInt(0);
    var count = 0;
    final bus = materia.robot.control.CellSignalBus([
      materia.robot.control.CellSignalBus.CellSignalWire("ready", "robot", "machine", "ready-input")
    ], () -> 0.0, (_controller, _channel) -> true,
      (_controller, _channel, _on, sequence, _stamp) -> {
        if (Int64.compare(sequence, published) <= 0) throw "Cell signal sequence must advance across reset";
        published = sequence;
        count++;
      });
    bus.feed();
    bus.reset();
    if (bus.input("machine", "ready-input") != false) throw "Reset must clear the wired input";
    bus.feed();
    if (count != 2 || bus.input("machine", "ready-input") != true)
      throw "The next sample must republish the source after reset";
    final model = RobotModel("core-only");
    final base = model.addLink(Link("base"));
    final tip = model.addLink(Link("tip"));
    final joint = model.addJoint(Joint("axis", JointType.Revolute, base, tip));
    joint.limits = JointLimits(-1.0, 1.0, 1.0, 2.0, 3.0);
    final decoded = RobotModelCodec.decode(RobotModelCodec.encode(model));
    var blueprint = RobotRuntimeCompiler.compile(decoded, RobotProfile());
    if (blueprint.joints[0].maxJerk != null) throw "Unknown model jerk acquired an assumed runtime rating";
    decoded.joints[0].limits.setJerk(6.0, "Core-only explicit drive jerk fixture");
    blueprint = RobotRuntimeCompiler.compile(decoded, RobotProfile());
    if (blueprint.joints[0].maxJerk != 6.0) throw "Runtime compilation dropped the stated drive jerk";
    final runtime = RobotRuntime.create(blueprint);
    final capabilities = runtime.capabilities("core-only");
    if (capabilities.jointCount != 1
      || !capabilities.execution.plans) {
      throw "Core-only runtime did not retain joint and execution contracts";
    }
    runtime.dispose();
    decoded.joints[0].limits.setJerk(0.0, "Core-only explicitly immobile drive jerk fixture");
    blueprint = RobotRuntimeCompiler.compile(decoded, RobotProfile());
    if (blueprint.joints[0].maxJerk != 0.0) throw "Explicit zero drive jerk became an unknown runtime limit";
    final zeroJerkRuntime = RobotRuntime.create(blueprint);
    zeroJerkRuntime.dispose();
    testPublishedClock();
    testSkillRunnerCancelDiagnostic();
    testRobotProfileCodec();
    println("RobotKit core-only package test passed");
  }

  static function testRobotProfileCodec():Void {
    final empty = RobotProfile();
    final emptyJson = RobotProfileCodec.encode(empty);
    final emptyBin = RobotProfileCodec.encodeBinary(empty);
    switch RobotProfileCodec.tryDecode(emptyJson) {
      case Ok(decoded):
        if (decoded.mobileBase != null || decoded.forkMechanism != null)
          throw "Empty RobotProfile round-trip gained unexpected roles";
      case Err(err):
        throw 'Empty RobotProfile JsonWire decode failed: $err';
    }
    switch RobotProfileCodec.tryDecodeBinary(emptyBin) {
      case Ok(decoded):
        if (decoded.mobileBase != null || decoded.forkMechanism != null)
          throw "Empty RobotProfile MessagePack round-trip gained unexpected roles";
      case Err(err):
        throw 'Empty RobotProfile MessagePack decode failed: $err';
    }

    final diffProfile = RobotProfile(RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left",
      "joint/right", 0.1, 0.5),
      0.8, 1.2, 1.0, 2.0, 0.9, 0.6),
      RobotForkConfiguration("joint/lift", 1000.0, 600.0, 1.5, "joint/tilt", null));
    final diffWire = RobotProfileCodec.encode(diffProfile);
    final diffBin = RobotProfileCodec.encodeBinary(diffProfile);
    final diffDecoded = RobotProfileCodec.decode(diffWire);
    final diffBinDecoded = RobotProfileCodec.decodeBinary(diffBin);
    if (RobotProfileCodec.encode(diffBinDecoded).toString() != diffWire.toString())
      throw "MessagePack RobotProfile did not round-trip identically to JsonWire";
    if (diffDecoded.mobileBase == null || diffDecoded.forkMechanism == null)
      throw "Differential+fork RobotProfile dropped roles";
    if (RobotProfileCodec.fromJson(RobotProfileCodec.toJson(diffProfile)).forkMechanism == null)
      throw "Raw JSON RobotProfile fixture round-trip dropped fork configuration";

    final holonomicProfile = RobotProfile(RobotMobileConfiguration(RobotDriveConfiguration.Holonomic([
      "w1",
      "w2",
      "w3"
    ], 0.08, 0.25),
      0.5, 1.0, 1.0, 1.0));
    if (RobotProfileCodec.decodeBinary(RobotProfileCodec.encodeBinary(holonomicProfile)).mobileBase == null)
      throw "Holonomic RobotProfile MessagePack round-trip failed";

    final ackermannProfile = RobotProfile(RobotMobileConfiguration(RobotDriveConfiguration.Ackermann("steer",
      "drive", 1.2, 0.12, 0.45),
      1.2, 1.5, 1.0, 1.0));
    if (RobotProfileCodec.decode(RobotProfileCodec.encode(ackermannProfile)).mobileBase == null)
      throw "Ackermann RobotProfile JsonWire round-trip failed";

    final badVersionText = diffWire.toString()
      .replace('"1:schemaVersion",' + RobotProfile.CURRENT_VERSION, '"1:schemaVersion",99');
    switch RobotProfileCodec.tryDecode(std.bytes.Bytes.ofString(badVersionText)) {
      case Err(UnsupportedVersion(found, expected)):
        if (found != 99 || expected != RobotProfile.CURRENT_VERSION)
          throw 'Unexpected UnsupportedVersion payload: $found vs $expected';
      case other:
        throw 'Expected UnsupportedVersion, got $other';
    }
    switch RobotProfileCodec.tryDecode(std.bytes.Bytes.ofString("{bad")) {
      case Err(CorruptWire(_)):
      case other:
        throw 'Expected CorruptWire for malformed JsonWire, got $other';
    }
    switch RobotProfileCodec.tryDecodeBinary(std.bytes.Bytes.ofString("not-msgpack")) {
      case Err(CorruptWire(_)):
      case other:
        throw 'Expected CorruptWire for malformed MessagePack, got $other';
    }
    switch RobotProfileCodec.tryFromWire({
      schemaVersion: RobotProfile.CURRENT_VERSION,
      mobileBase: {
        drive: RobotDriveWire.Holonomic(["only-one"], 0.1, 0.2),
        maxLinearSpeed: 1.0,
        maxAngularSpeed: 1.0,
        maxLinearAcceleration: 1.0,
        maxAngularAcceleration: 1.0
      }
    }) {
      case Err(ValidationFailed(_)):
      case other:
        throw 'Expected ValidationFailed for invalid holonomic wheels, got $other';
    }
    switch RobotProfileCodec.tryFromJson(std.json.Json.parse('{"schemaVersion":0}').unwrap()) {
      case Err(UnsupportedVersion(found, expected)):
        if (found != 0 || expected != RobotProfile.CURRENT_VERSION)
          throw 'Unexpected JSON UnsupportedVersion payload: $found vs $expected';
      case other:
        throw 'Expected JSON UnsupportedVersion, got $other';
    }
    if (RobotProfileCodec.formatError(RobotProfileCodecError.UnsupportedVersion(0, 1))
      != "Unsupported RobotProfile schema version") {
      throw "UnsupportedVersion error formatting drifted";
    }
  }

  static function testSkillRunnerCancelDiagnostic():Void {
    final runner = SkillRunner();
    final skill = FailingCancelSkill();
    final status = runner.start(skill);
    if (runner.lastCancelError() != "cancel boom")
      throw "SkillRunner did not record secondary cancel failure diagnostic";
    switch status {
      case Failed(msg) if (msg.contains("primary boom") && msg.contains("cancel boom")):
      case _:
        throw 'SkillRunner did not preserve both primary and cancel failure diagnostics: $status';
    }
  }

  static function testPublishedClock():Void {
    final model = RobotModel("published-clock-core");
    final base = model.addLink(Link("base"));
    final tip = model.addLink(Link("tip"));
    final joint = model.addJoint(Joint("axis", JointType.Revolute, base, tip));
    joint.limits = JointLimits(-1, 1, 1, 2, 100);
    joint.limits.setJerk(10000, "Core-only publication clock fixture derivative envelope");
    final blueprint = RobotRuntimeCompiler.compile(model, RobotProfile());
    final runtime = RobotRuntime.create(blueprint);
    {
      defer runtime.dispose();
      final duration = Int64.ofInt(1000000000);
      final plan = ExecutionPlanSubmission(Int64.ofInt(1), Int64.ofInt(blueprint.revision),
        Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
          position: [0.0],
          velocity: [0.0],
          acceleration: [0.0]
        }, [TrajectorySegment(Int64.ofInt(0), duration, [[
          0.0,
          0.0,
          0.0,
          1.0,
          -1.5,
          0.6
        ]])], {
          endsAtRest: true,
          jerkUnchecked: false,
          purpose: materia.robot.execution.ExecutionPlanPurpose.Program,
          pathClock: PathClockPolicy(20, duration, 0.001)
        });
      runtime.submitPlan(plan, 1);
      runtime.submitHold(2);
      runtime.submitFeedOverride(3, 0.5); // a queued override cannot release HOLD
      runtime.start();
      final deadline = std.time.Clock.unixTime() + 1;
      var snapshot = runtime.snapshot();
      while (snapshot.sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD
        && std.time.Clock.unixTime() < deadline) {
        std.time.Clock.sleep(0.002);
        snapshot = runtime.snapshot();
      }
      if (snapshot.sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD || Int64.compare(snapshot.trajectoryTimeNs,
        Int64.ofInt(0)) != 0 || snapshot.q.get(0)
        != 0) {
        throw "Publication clock policy did not reach the native owner or HOLD initiated motion";
      }
      runtime.stop();
    }
    println("Published clock Haxe/native owner test passed");
  }
}

private class FailingCancelSkill implements Skill {
  var state:SkillStatus = Idle;

  public function new() {}

  public function start():Void {
    state = Running;
    throw Exception("primary boom");
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus return state;

  public function cancel():Void {
    throw Exception("cancel boom");
  }

  public function status():SkillStatus return state;

  public function result():Null<SkillResult> return null;
}
