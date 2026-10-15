import haxe.Int64;
import motionkit.robot.AxialForceRunner;
import motionkit.robot.ServoSession;
import robotkit.manipulation.AxialAdmittance;
import robotkit.runtime.SimulationHarness;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.core.RobotCommand;
import robotkit.core.JointTarget;
import robotkit.spatial.Vec3;

/** Servo integration with an explicit synthetic elastic fixture; no contact-solver claims. */
class AxialForceRunnerTests extends MotionKitTestSupport {
  public function testRegulation():Void {
    for (position in [false,true]) for (mode in ["regulate", "missing", "stale", "cancel", "stall", "clock", "deadline-fault"]) exercise(mode,position);
    testPositionReferenceEnvelope();
  }
  function testPositionReferenceEnvelope():Void {
    var fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) {joint.limits.velocity = 2.0; joint.limits.maxAcceleration = 4.0;}
    var harness = new SimulationHarness(0.01);
    var runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model,new robotkit.profile.RobotProfile()));
    var live = new SimulatedRobot("reference-envelope",runtime,fixture.model.name,
      [for (link in fixture.model.links) link.name],[for (joint in fixture.model.joints) joint.name]);
    var robot = new ForceClockRobot(live), tick = 0;
    live.submit(JointTargets([for (i in 0...6) JointTarget.position(i,[0.3,-0.8,1.1,-0.5,0.4,0.2][i])],null));
    for (_ in 0...300) harness.step(Int64.ofInt(tick++));
    var session = ServoSession.positionTracking(robot,fixture.arm);
    try {
      var origin = fixture.arm.tcpPose(live.snapshot().positions.toArray()).translation;
      var lastChecked = 0.0;
      session.constrainPositionReferences(pose -> {
        var distance = pose.translation.sub(origin).norm();
        if (distance > 0.00005) throw "Test position reference envelope";
        lastChecked = distance;
      });
      var rejected = false;
      session.update();
      for (i in 0...100) {
        harness.step(Int64.ofInt(tick++));
        var before = robot.submissions;
        check(session.command(new motionkit.kinematics.Twist6(0.005,0,0,0,0,0),i+1,
          robot.snapshot().sourceTimestampNs+Int64.ofInt(30000000)) == null,"Reference test command must be live");
        try session.update() catch (error:Dynamic) {
          check(Std.string(error).indexOf("Test position reference envelope") >= 0,"The envelope must cause the refusal");
          check(robot.submissions == before,"An out-of-envelope position target must never reach the robot");
          rejected = true; break;
        }
        var submitted = fixture.arm.tcpPose(robot.lastPositions).translation;
        check(submitted.sub(origin).norm() <= 0.00005,"Every submitted reference must remain inside the checked Cartesian envelope");
      }
      check(rejected && lastChecked > 0,"The arm must move within the envelope before the next reference is refused");
      var submissions = robot.submissions;
      // A second check must still see the last accepted reference after refusal.
      session.constrainPositionReferences(pose -> check(pose.translation.sub(origin).norm() <= 0.00005,
        "A refused proposal must not replace the retained position reference"));
      check(robot.submissions == submissions,"Installing reference constraints must not issue robot commands");
      Sys.println("Position reference envelope: proposed out-of-window target refused before submission.");
    } catch (error:Dynamic) {session.dispose();harness.dispose();throw error;}
    session.dispose(); harness.dispose();
  }
  function exercise(mode:String, positionTracking:Bool):Void {
    var fixture = buildContractArmFixture();
    // Give the fault-during-stop case an actual multi-tick braking interval.
    for (joint in fixture.model.joints) {joint.limits.velocity = 2.0; joint.limits.maxAcceleration = mode == "deadline-fault" ? 0.001 : 4.0;}
    var harness = new SimulationHarness(0.01);
    var runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model,new robotkit.profile.RobotProfile()));
    var live = new SimulatedRobot("force-arm",runtime,fixture.model.name,
      [for (link in fixture.model.links) link.name],[for (joint in fixture.model.joints) joint.name]);
    var robot = new ForceClockRobot(live);
    var tick = 0;
    var start = [0.3,-0.8,1.1,-0.5,0.4,0.2];
    live.submit(JointTargets([for (i in 0...6) JointTarget.position(i,start[i])],null));
    for (_ in 0...300) harness.step(Int64.ofInt(tick++));
    var session = positionTracking ? ServoSession.positionTracking(robot,fixture.arm) : new ServoSession(robot,fixture.arm);
    try {
      var initial = fixture.arm.tcpPose([for (i in 0...6) live.snapshot().positions.get(i)]).translation;
      var axis = new Vec3(1,0,0), frozen = live.snapshot().sourceTimestampNs;
      var prototype = new AxialAdmittance(0.5,100,2,0.002,0.02,-0.001,0.001,0.010001);
      var feedbackBroken = false;
      var feedback = () -> {
        var snapshot = robot.snapshot();
        var point = fixture.arm.tcpPose([for (i in 0...6) snapshot.positions.get(i)]).translation;
        return {available:!feedbackBroken, sourceClockId:snapshot.sourceClockId,
          timeNs:mode == "stale" ? frozen : snapshot.sourceTimestampNs,
          forceN:mode == "missing" || mode == "stall" || mode == "deadline-fault" ? 0.0 : Math.max(0,5000*point.sub(initial).dot(axis))};
      };
      if (mode == "regulate") {
        var acceleration = fixture.model.joints[0].limits.maxAcceleration;
        fixture.model.joints[0].limits.maxAcceleration = null;
        throws(() -> ServoSession.positionTracking(robot,fixture.arm),"Position tracking must not silently use unlimited joint acceleration");
        fixture.model.joints[0].limits.maxAcceleration = acceleration;
        throws(() -> new ServoSession(robot,fixture.arm,1e-12),"Sub-nanosecond servo periods must not become unbounded native keepalives");
        throws(() -> new ServoSession(robot,fixture.arm,0.01,1e-3,Math.NaN),"Servo rest thresholds must be finite");
        throws(() -> new AxialForceRunner(session,feedback,axis,prototype,0.005,3.0,0.1,0.2,0.00005,0.0001,0.00005),
          "Command validity must exceed the largest permitted sample interval");
        throws(() -> new AxialForceRunner(session,feedback,axis,prototype,0.03,1e20,0.1,0.2,0.00005,0.0001,0.00005),
          "Clock intervals must not overflow nanosecond conversion");
        robot.unspecified = true;
        throws(() -> new AxialForceRunner(session,feedback,axis,prototype,0.03,3.0,0.1,0.2,0.00005,0.0001,0.00005),
          "Matching unspecified clocks cannot establish feedback freshness");
        robot.unspecified = false;
        if (positionTracking) {
          robot.referenceOffset = 0.02;
          var outside = ServoSession.positionTracking(robot,fixture.arm), before = robot.submissions;
          throws(() -> new AxialForceRunner(outside,feedback,axis,prototype,0.03,3.0,0.1,0.2,0.00005,0.0001,0.00005),
            "An existing reference outside the measured entry envelope must fail before force control takes over");
          check(robot.submissions == before,"An invalid handoff reference must not issue any motion");
          outside.dispose(); robot.referenceOffset = 0;
        }
      }
      var runner = new AxialForceRunner(session,feedback,axis,prototype,0.03,mode == "deadline-fault" ? 0.3 : 3.0,0.1,0.2,0.00005,0.0001,0.00005);
      var updates = 0;
      while (!runner.stopped && updates < 600) {
        if (mode == "deadline-fault" && runner.failure != null) feedbackBroken = true;
        if (mode == "cancel" && updates == 20) runner.cancel();
        if (mode == "clock" && updates == 20) robot.changed = true;
        if (mode == "stall" && updates == 30) {
          for (_ in 0...300) harness.step(Int64.ofInt(tick++));
          for (i in 0...6) check(Math.abs(live.snapshot().velocities.get(i)) < 1e-5,"A stalled force owner must expire and leave every joint at rest");
          runner.cancel();
        }
        runner.update(); harness.step(Int64.ofInt(tick++)); updates++;
      }
      check(runner.stopped,'$mode: force owner must reach observed rest');
      for (i in 0...6) check(Math.abs(live.snapshot().velocities.get(i)) < 1e-5,'$mode: completed handoff must leave measured rest');
      check(prototype.displacementM == 0 && prototype.velocityMps == 0,"The runner must own a fresh controller rather than mutate caller tuning");
      if (mode == "regulate") {
        check(runner.completed() && runner.failure == null,'Force must converge before the deadline: ${runner.failure}');
        check(runner.stableSeconds >= 0.2 && runner.observationCount > 20,"Acceptance needs sustained fresh observations");
        near(cast runner.lastForceN,2,"Final measured load must remain in band after stopping",0.1);
      } else {
        check(!runner.completed() && runner.failure != null,'$mode: missing evidence or cancellation must never report success');
        if (mode == "stale") check(runner.failure.indexOf("feedback") >= 0,"Repeated force timestamps must fail as feedback");
        if (mode == "clock") check(runner.failure.indexOf("clock") >= 0,"A changed clock must invalidate the servo owner");
        if (mode == "deadline-fault") check(feedbackBroken && runner.failure.indexOf("acquisition deadline") >= 0 &&
          runner.failure.indexOf("stopping fault: Contact feedback") >= 0,
          "A feedback fault during deadline braking must escalate the stop while retaining the original cause");
      }
      var position = fixture.arm.tcpPose([for (i in 0...6) live.snapshot().positions.get(i)]).translation;
      for (_ in 0...20) harness.step(Int64.ofInt(tick++));
      var after = fixture.arm.tcpPose([for (i in 0...6) live.snapshot().positions.get(i)]).translation;
      check(after.sub(position).norm() < 1e-6,'$mode: stopped ownership must not leave creeping joint targets');
      Sys.println('Axial force servo position=$positionTracking $mode: ${runner.completed() ? "accepted" : runner.failure}, $updates updates');
    } catch (error:Dynamic) {session.dispose();harness.dispose();throw error;}
    session.dispose(); harness.dispose();
  }
}

private class ForceClockRobot implements robotkit.core.Robot {
  final inner:robotkit.core.Robot;
  public var changed:Bool = false;
  public var unspecified:Bool = false;
  public var referenceOffset:Float = 0;
  public var submissions(default,null):Int = 0;
  public var lastPositions(default,null):Array<Float> = [];
  public function new(inner:robotkit.core.Robot) this.inner = inner;
  public function snapshot():robotkit.core.RobotSnapshot {
    var s = inner.snapshot();
    if (!changed && !unspecified && referenceOffset == 0) return s;
    var reference = s.setpointPositions.toArray(); reference[0] += referenceOffset;
    return new robotkit.core.RobotSnapshot(s.id,s.sourceSequence,s.sourceTimestampNs,s.positions.toArray(),s.velocities.toArray(),
      s.efforts.toArray(),s.mode,s.faultCode,s.receivedTimestampNs,null,unspecified ? "unspecified" : "changed-clock",s.receivedClockId,s.safety,
      s.trajectoryQueueDepth,s.trajectoryActive,s.trajectoryTimeNs,s.trajectoryDurationNs,s.trajectoryTag,s.trajectoryTagTimeNs,
      s.sessionState,s.activePlanId,s.committedUntilNs,s.queueEndTimeNs,reference);
  }
  public function id():robotkit.core.RobotId return inner.id();
  public function status():robotkit.core.RobotStatus return inner.status();
  public function description():robotkit.core.RobotDescription return inner.description();
  public function capabilities():robotkit.core.RobotCapabilities return inner.capabilities();
  public function streams():robotkit.streams.SensorStreams return inner.streams();
  public function events(afterOrdinal:Int64,max:Int):Array<robotkit.core.RobotEvent> return inner.events(afterOrdinal,max);
  public function fault():Null<robotkit.core.RobotFault> return inner.fault();
  public function submit(command:RobotCommand):Void {
    inner.submit(command); submissions++;
    switch command {
      case JointTargets(targets,_):
        var q = inner.snapshot().setpointPositions.toArray();
        for (target in targets) if (target.mode == robotkit.core.JointTargetMode.Position) q[target.joint] = target.target;
        lastPositions = q;
      case _:
    }
  }
  public function stop(mode:robotkit.core.StopMode):Void inner.stop(mode);
  public function resetSafety():Void inner.resetSafety();
  public function setChangeListener(listener:Null<robotkit.core.RobotId->Void>):Void inner.setChangeListener(listener);
  public function close():Void inner.close();
}
