import RobotKitRuntime;
import robotkit.core.RobotSnapshot;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.PathClockPolicy;
import robotkit.execution.TrajectorySegment;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.RobotModelCodec;
import robotkit.profile.RobotProfile;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.skill.Skill;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillRunner;
import robotkit.skill.SkillStatus;
import std.Int64;

/** This consumer deliberately depends only on robotkit-core. */
class CorePackageTests {
  static function main():Void {
    HydraulicModelTests.run();
    LimitInputsTests.run();
    var published = Int64.ofInt(0), count = 0;
    var bus = new robotkit.control.CellSignalBus([
      new robotkit.control.CellSignalBus.CellSignalWire("ready", "robot", "machine", "ready-input")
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
    var model = new RobotModel("core-only");
    var base = model.addLink(new Link("base"));
    var tip = model.addLink(new Link("tip"));
    var joint = model.addJoint(new Joint("axis", JointType.Revolute, base, tip));
    joint.limits = new JointLimits(-1.0, 1.0, 1.0, 2.0, 3.0);
    var decoded = RobotModelCodec.decode(RobotModelCodec.encode(model));
    var blueprint = RobotRuntimeCompiler.compile(decoded, new RobotProfile());
    if (blueprint.joints[0].maxJerk != null) throw "Unknown model jerk acquired an assumed runtime rating";
    decoded.joints[0].limits.setJerk(6.0, "Core-only explicit drive jerk fixture");
    blueprint = RobotRuntimeCompiler.compile(decoded, new RobotProfile());
    if (blueprint.joints[0].maxJerk != 6.0) throw "Runtime compilation dropped the stated drive jerk";
    var runtime = RobotRuntime.create(blueprint);
    var capabilities = runtime.capabilities("core-only");
    if (capabilities.jointCount != 1
      || !capabilities.execution.plans) throw "Core-only runtime did not retain joint and execution contracts";
    runtime.dispose();
    decoded.joints[0].limits.setJerk(0.0, "Core-only explicitly immobile drive jerk fixture");
    blueprint = RobotRuntimeCompiler.compile(decoded, new RobotProfile());
    if (blueprint.joints[0].maxJerk != 0.0) throw "Explicit zero drive jerk became an unknown runtime limit";
    var zeroJerkRuntime = RobotRuntime.create(blueprint);
    zeroJerkRuntime.dispose();
    testPublishedClock();
    testSkillRunnerCancelDiagnostic();
    println("RobotKit core-only package test passed");
  }

  static function testSkillRunnerCancelDiagnostic():Void {
    var runner = new SkillRunner();
    var skill = new FailingCancelSkill();
    var status = runner.start(skill);
    if (runner.lastCancelError() != "cancel boom")
      throw "SkillRunner did not record secondary cancel failure diagnostic";
    switch status {
      case Failed(msg) if (msg.indexOf("primary boom") >= 0 && msg.indexOf("cancel boom") >= 0):
      case _:
        throw 'SkillRunner did not preserve both primary and cancel failure diagnostics: $status';
    }
  }

  static function testPublishedClock():Void {
    var model = new RobotModel("published-clock-core");
    var base = model.addLink(new Link("base")), tip = model.addLink(new Link("tip"));
    var joint = model.addJoint(new Joint("axis", JointType.Revolute, base, tip));
    joint.limits = new JointLimits(-1, 1, 1, 2, 100);
    joint.limits.setJerk(10000, "Core-only publication clock fixture derivative envelope");
    var blueprint = RobotRuntimeCompiler.compile(model, new RobotProfile());
    var runtime = RobotRuntime.create(blueprint);
    try {
      var duration = Int64.ofInt(1000000000);
      var plan = new ExecutionPlanSubmission(Int64.ofInt(1),
        Int64.ofInt(blueprint.revision),
        Int64.ofInt(blueprint.calibrationRevision),
        RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE,
        [0.0],
        [0.0],
        [0.0],
        [new TrajectorySegment(Int64.ofInt(0), duration, [[0.0, 0.0, 0.0, 1.0, -1.5, 0.6]])],
        null,
        null,
        null,
        null,
        null,
        true,
        null,
        false,
        null,
        null,
        robotkit.execution.ExecutionPlanPurpose.Program,
        new PathClockPolicy(20, duration, 0.001));
      runtime.submitPlan(plan, 1);
      runtime.submitHold(2);
      runtime.submitFeedOverride(3, 0.5); // a queued override cannot release HOLD
      runtime.start();
      var deadline = std.time.Clock.unixTime() + 1;
      var snapshot = runtime.snapshot();
      while (snapshot.sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD
        && std.time.Clock.unixTime() < deadline) {
        std.time.Clock.sleep(0.002);
        snapshot = runtime.snapshot();
      }
      if (snapshot.sessionState != RobotKitRuntimeConstants.RK_SESSION_HELD || Int64.compare(snapshot.trajectoryTimeNs,
        Int64.ofInt(0)) != 0 || snapshot.q.get(0)
        != 0) throw "Publication clock policy did not reach the native owner or HOLD initiated motion";
      runtime.stop();
    } catch (error:Exception) {
      runtime.dispose();
      throw error;
    }
    runtime.dispose();
    println("Published clock Haxe/native owner test passed");
  }
}

private class FailingCancelSkill implements Skill {
  var state:SkillStatus = Idle;

  public function new() {}

  public function start():Void {
    state = Running;
    throw new Exception("primary boom");
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus return state;

  public function cancel():Void {
    throw new Exception("cancel boom");
  }

  public function status():SkillStatus return state;

  public function result():Null<SkillResult> return null;
}
