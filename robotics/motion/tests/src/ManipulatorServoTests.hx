import RobotKitRuntime;
import materia.kinematics.LinearAlgebra;
import materia.motion.event.ChannelKind;
import materia.motion.event.EventValue;
import materia.motion.kinematics.Twist6;
import materia.motion.program.MoveTarget;
import materia.motion.robot.ManipulatorServo;
import materia.motion.robot.ServoPlan.ServoPlanOptions;
import materia.motion.robot.ServoSession;
import materia.motion.testing.MotionKitTestSupport;
import materia.motion.trajectory.ExecutionPlan;
import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.JointType;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.runtime.VirtualDeviceOptions;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import std.Int64;

/** Cartesian servoing: single steps, streamed plans and sessions. */
class ManipulatorServoTests extends MotionKitTestSupport {
  public function new() {
    super();
  }

  public function testManipulatorServo():Void {
    final fixture = buildContractArmFixture();
    final arm = fixture.arm;
    final servo = ManipulatorServo(arm, 1e-3);
    final q = [0.3, -0.8, 1.1, -0.5, 0.4, 0.2];
    final twist = Twist6(0.05, -0.02, 0.03, 0.1, -0.05, 0.08);
    final unlimited = [for (_ in 0...6) Math.POSITIVE_INFINITY];

    // Far from every bound it is the damped least-squares step at the same damping.
    final free = servo.step(q, twist, 0.01, {velocityLimits: unlimited});
    final expected = LinearAlgebra.dampedStep(arm.tcpJacobian(q),
      6,
      6,
      [for (i in 0...6) i],
      [for (value in twist.toArray()) value * 0.01],
      1e-3);
    check(!free.fallback && free.limited.length == 0, "an unconstrained servo tick solves on the QP");
    if (expected == null) throw "expected damped least-squares step is null";
    for (joint in 0...6) {
      near(free.velocity[joint],
        expected[joint] / 0.01,
        "an unconstrained servo tick is the damped least-squares step",
        1e-5);
    }

    // Velocity limits hold exactly.
    final fast = Twist6(2.0, -1.0, 1.5, 3.0, -2.0, 2.5);
    final capped = servo.step(q, fast, 0.01, {velocityLimits: [for (_ in 0...6) 0.5]});
    for (joint in 0...6) {
      check(Math.abs(capped.velocity[joint]) <= 0.5 + 1e-12,
        "servo velocities stay within their limits");
    }
    check(capped.limited.length > 0, "a too-fast twist reports the joints held by their velocity limit");

    // Turning the whole arm about the base axis (the tool twist v = ω × p, ω = z) is the base joint's
    // own motion; a steady turn drives it into its +2π stop and holds it there.
    final state = q.copy();
    var crossed = false;
    for (_ in 0...1200) {
      final tcp = arm.tcpPose(state).translation();
      final yaw = Twist6(-tcp.y, tcp.x, 0.0, 0.0, 0.0, 1.0);
      final tick = servo.step(state, yaw, 0.01, {velocityLimits: [for (_ in 0...6) 2.0]});
      for (joint in 0...6) {
        state[joint] += tick.velocity[joint] * 0.01;
        final limits = arm.group.limitsOf(joint);
        if (state[joint] > limits.upper + 1e-12 || state[joint] < limits.lower - 1e-12) crossed = true;
      }
    }
    check(!crossed, "integrating servo ticks never leaves the joint range");
    near(state[0], 2.0 * Math.PI, "the base joint ends on its stop", 1e-9);

    // With a limit gain the base slows into its stop instead of arriving in one tick.
    final soft = q.copy();
    for (_ in 0...1200) {
      final tcp = arm.tcpPose(soft).translation();
      final tick = servo.step(soft,
        Twist6(-tcp.y, tcp.x, 0.0, 0.0, 0.0, 1.0),
        0.01,
        {velocityLimits: [for (_ in 0...6) 2.0], limitGain: 0.3});
      for (joint in 0...6) soft[joint] += tick.velocity[joint] * 0.01;
    }
    check(soft[0] < 2.0 * Math.PI && 2.0 * Math.PI - soft[0] < 1e-6,
      "a limit gain slows the base into its stop without touching it");

    // A QP that runs out of iterations falls back to the clamped damped step, still within limits.
    final starved = servo.step(q, fast, 0.01, {velocityLimits: [for (_ in 0...6) 0.5], maxIterations: 1});
    if (starved.fallback) {
      for (joint in 0...6) {
        check(Math.abs(starved.velocity[joint]) <= 0.5 + 1e-12,
          "the fallback step also respects the limits");
      }
    }
    servo.dispose();
  }

  /** Servoing through short plans, on the plan-executing runtime and on the virtual device. */
  public function testServoPlans():Void {
    final fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) {
      joint.limits.velocity = 2.0;
      joint.limits.maxAcceleration = 4.0;
    }
    final velocity = [for (_ in 0...6) 0.5];
    final acceleration = [for (_ in 0...6) 1.2];
    velocity[1] = 9.0;
    acceleration[1] = 9.0;
    final caps = ServoPlanOptions(Int64.ofInt(1), Int64.ofInt(1), 0.02, acceleration,
      velocity);
    velocity[0] = 8.0;
    acceleration[0] = 8.0;
    final plan = materia.motion.robot.ServoPlan(caps, fixture.arm, 6);
    near(plan.velocityLimits[0], 0.5, "servo planning caps own their caller arrays", 1e-12);
    near(plan.accelerationLimits[0], 1.2 * 0.999, "servo ramps retain the explicit planning acceleration", 1e-12);
    near(plan.velocityLimits[1], 2.0, "servo planning caps cannot exceed hardware velocity", 1e-12);
    near(plan.accelerationLimits[1], 4.0 * 0.999, "servo planning caps cannot exceed hardware acceleration", 1e-12);
    throws(() -> ServoPlanOptions(Int64.ofInt(1), Int64.ofInt(1), 0.02, null, [0.0]),
      "servo planning caps reject nonpositive values");
    throws(() -> materia.motion.robot.ServoPlan(ServoPlanOptions(Int64.ofInt(1),
      Int64.ofInt(1), 0.02, null, [0.5]), fixture.arm, 6), "servo planning caps reject another group's count");
    for (virtual in [false, true]) servoPlanTrial(virtual);
    // A coarse rest threshold must not turn the last braking remainder into
    // an acceleration jump rejected by the native execution-plan validator.
    for (threshold in [0.001, 0.05]) servoPlanTrial(false, threshold);
  }

  function servoPlanTrial(virtual:Bool, restVelocity:Float = 1e-4):Void {
    final label = virtual ? "virtual device" : "plan runtime";
    final fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) {
      joint.limits.velocity = 2.0;
      joint.limits.maxAcceleration = 4.0;
    }
    fixture.model.joints[0].limits.upper = 1.2;
    final blueprint = RobotRuntimeCompiler.compile(fixture.model, materia.robot.profile.RobotProfile());
    blueprint.addChannel(materia.robot.execution.ProcessChannelDeclaration("servo.output",
      materia.robot.execution.ProcessEventValue.Digital(false)));
    blueprint.addChannel(materia.robot.execution.ProcessChannelDeclaration("servo.rate",
      materia.robot.execution.ProcessEventValue.Analog(0)));
    blueprint.addChannel(materia.robot.execution.ProcessChannelDeclaration("servo.voltage",
      materia.robot.execution.ProcessEventValue.Analog(0)));
    final harness = SimulationHarness(0.01);
    var options:Null<VirtualDeviceOptions> = null;
    if (virtual) {
      options = VirtualDeviceOptions();
      // 1e-4 rad steps: up to 2 rad/s fits the default 40 kHz step clock.
      options.stepsPerUnit = [for (_ in 0...6) 10000.0];
      materia.process.simulation.VirtualWelderSupply.configure(options, blueprint,
        {arc: "servo.output", wireSpeed: "servo.rate", voltage: "servo.voltage"}, 0.88);
    }
    final runtime = harness.simulation.addRobot(blueprint, null, options);
    if (virtual) harness.simulation.setVirtualDeviceInput(0, 1, 0, 1.0);
    var tick = 0;
    for (_ in 0...20) harness.step(Int64.ofInt(++tick));
    final robot = SimulatedRobot('servo-plans-$virtual',
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    final arm = fixture.arm;
    function positions():Array<Float> return [for (i in 0...6) robot.snapshot().positions.get(i)];
    final model = Int64.ofInt(blueprint.revision);
    final calibration = Int64.ofInt(blueprint.calibrationRevision);

    final quantumStart = virtual ? 1e-4 : 1e-9;
    // Reach the start with one rest-to-rest quintic (the virtual device takes plans only).
    final from = positions();
    final start = [0.3, -0.8, 1.1, -0.5, 0.4, 0.2];
    final span = 2.0;
    final coefficients = [for (j in 0...6) {
      final d = start[j] - from[j];
      [from[j], 0.0, 0.0, 10.0 * d / Math.pow(span, 3), -15.0 * d / Math.pow(span, 4), 6.0 * d / Math.pow(span, 5)];
    }];
    final zero = [for (_ in 0...6) 0.0];
    robot.submit(RobotCommand.ExecutionPlan(ExecutionPlanSubmission(Int64.ofInt(1), model, calibration, 1, {
      position: from,
      velocity: zero,
      acceleration: zero
    }, [TrajectorySegment(Int64.ofInt(0), Int64.fromFloat(span * 1e9), coefficients)])));
    for (_ in 0...260) harness.step(Int64.ofInt(++tick));
    for (j in 0...6) near(positions()[j], start[j], '$label: the arm reaches its start (joint $j)', 2.0 * quantumStart);

    final lead = 0.04;
    final session = ServoSession(robot, arm, 0.01, 1e-3, restVelocity,
      ServoPlanOptions(model, calibration, lead));
    final ms = Int64.ofInt(1000000);
    final accel = 4.0;
    final dt = 0.01;
    // Joint motion is judged from the measured positions: second differences bound the acceleration.
    final quantum = virtual ? 2e-4 : 1e-9;
    final trace:Array<Array<Float>> = [positions()];
    // Source time of each traced sample: a device may report the same sample on two ticks.
    final stamps:Array<Float> = [Int64.toFloat(robot.snapshot().sourceTimestampNs) * 1e-9];
    var sequence = 0;
    function advance():Void {
      harness.step(Int64.ofInt(++tick));
      trace.push(positions());
      stamps.push(Int64.toFloat(robot.snapshot().sourceTimestampNs) * 1e-9);
    }
    function tickOnce(refresh:Null<Twist6>) {
      if (refresh != null) {
        check(session.command(refresh, ++sequence, session.nowNs() + ms * 100) == null,
          '$label: a fresh command is accepted');
      }
      final result = session.update();
      advance();
      return result;
    }
    final hold = Twist6(0, 0, 0, 0, 0, 0);
    final controlledStart = positions();
    final evaluated:Array<{q:Array<Float>, ahead:Float, period:Float}> = [];
    check(session.follow((q, ahead, period) -> {
      evaluated.push({q: q.copy(), ahead: ahead, period: period});
      q[0] = 999;
      return hold;
    }, ++sequence, session.nowNs() + ms * 100) == null, '$label: a fresh state-aware controller is accepted');
    session.update();
    advance();
    check(evaluated.length >= 2, '$label: each queued chunk evaluates its own controller');
    final firstControlled = evaluated[0];
    final lastControlled = evaluated[evaluated.length - 1];
    check(firstControlled.ahead == 0 && lastControlled.ahead >= dt,
      '$label: queued controller references account for execution lead');
    for (joint in 0...6) {
      near(lastControlled.q[joint], controlledStart[joint],
        '$label: callback state copies preserve the queued arm state (joint $joint)', 2.0 * quantumStart);
    }
    check(lastControlled.period == dt, '$label: callbacks receive the bounded control period');
    final evaluatedBeforeStop = evaluated.length;
    session.stop();
    for (_ in 0...10) {
      session.update();
      advance();
    }
    check(evaluated.length == evaluatedBeforeStop, '$label: stopping releases the controller before braking');
    function boardReading():materia.process.tool.WeldSensor.WeldReading {
      final sample = harness.simulation.virtualDeviceSensor(0, 0);
      final header = sample.get_sample();
      return materia.process.tool.WeldSensor.reading([for (i in 0...header.get_value_count()) sample.get_values(i)]);
    }
    function outputOn():Bool return virtual ? boardReading().arc : switch runtime.channelValue("servo.output") {
      case Digital(value): value;
      case _: false;
    };
    check(session.command(hold, ++sequence, session.nowNs() + ms * 100) == null,
      '$label: output stream starts from a live command');
    var invalidRejected = false;
    try session.queueEvents([
      materia.robot.execution.ProcessTimedEvent(Int64.ofInt(0), "servo.output",
        materia.robot.execution.ProcessEventValue.Digital(true)),
      materia.robot.execution.ProcessTimedEvent(ms * 10, "servo.rate",
        materia.robot.execution.ProcessEventValue.Analog(8))
    ]) catch (_:Exception) invalidRejected = true;
    check(invalidRejected, '$label: a batch outside the next chunk is rejected before any output is queued');
    final queued = [
      materia.robot.execution.ProcessTimedEvent(ms * 5, "servo.output",
        materia.robot.execution.ProcessEventValue.Digital(true)),
      materia.robot.execution.ProcessTimedEvent(Int64.ofInt(0), "servo.rate",
        materia.robot.execution.ProcessEventValue.Analog(3.5)),
      materia.robot.execution.ProcessTimedEvent(Int64.ofInt(0), "servo.voltage",
        materia.robot.execution.ProcessEventValue.Analog(19.2))
    ];
    session.queueEvents(queued);
    queued.truncate(0);
    check(!outputOn(), '$label: queuing an output does not write it outside the motion stream');
    for (_ in 0...10) tickOnce(hold);
    check(outputOn(), '$label: the accepted servo chunk executes its digital output');
    check(virtual ? boardReading().currentA > 0
      && Math.abs(boardReading().voltageV - 19.2) < 0.1 : switch runtime.channelValue("servo.rate") {
        case Analog(value): value == 3.5;
        case _: false;
      }, '$label: the accepted servo chunk executes its analog output');
    session.queueEvents([
      materia.robot.execution.ProcessTimedEvent(Int64.ofInt(0), "servo.rate",
        materia.robot.execution.ProcessEventValue.Analog(0)),
      materia.robot.execution.ProcessTimedEvent(Int64.ofInt(0), "servo.output",
        materia.robot.execution.ProcessEventValue.Digital(false))
    ]);
    for (_ in 0...10) tickOnce(hold);
    check(!outputOn(), '$label: a later chunk changes an output while keeping the same motion owner');
    if (!virtual) {
      final outputRecords = runtime.pollEvents();
      check(!outputRecords.overflow && outputRecords.events.length == 5,
        '$label: output records fire once, without replay on subsequent chunks');
      check(outputRecords.events[3].channel == "servo.rate" && outputRecords.events[4].channel == "servo.output",
        '$label: equal-time outputs retain the owner ordering when executed');
    }
    session.queueEvents([
      materia.robot.execution.ProcessTimedEvent(Int64.ofInt(0), "servo.output",
        materia.robot.execution.ProcessEventValue.Digital(true))
    ]);
    session.stop();
    for (_ in 0...10) {
      session.update();
      advance();
    }
    check(!outputOn(), '$label: stopping discards unsubmitted outputs');
    // Second differences over distinct samples, on the samples' own clock.
    function worstAcceleration(startIndex:Int):Float {
      final distinct = [for (i in startIndex...trace.length) if (i == startIndex || stamps[i] > stamps[i - 1]) i];
      var worst = 0.0;
      for (k in 2...distinct.length) {
        final a = distinct[k - 2];
        final b = distinct[k - 1];
        final c = distinct[k];
        final h1 = stamps[b] - stamps[a];
        final h2 = stamps[c] - stamps[b];
        for (j in 0...6) {
          worst = Math.max(worst,
            Math.abs(2.0 * ((trace[c][j] - trace[b][j]) / h2 - (trace[b][j] - trace[a][j]) / h1) / (h1 + h2)));
        }
      }
      return worst;
    }
    function worstSpeed(startIndex:Int):Float {
      var worst = 0.0;
      for (i in (startIndex + 1)...trace.length) {
        for (j in 0...6) {
          worst = Math.max(worst,
            Math.abs(trace[i][j] - trace[i - 1][j]) / dt);
        }
      }
      return worst;
    }
    function still(count:Int):Bool {
      final last = trace.length - 1;
      for (i in (last - count)...last) {
        for (j in 0...6) {
          if (Math.abs(trace[i + 1][j] - trace[i][j])
            > 1e-9) {
            return false;
          }
        }
      }
      return true;
    }
    final slack = accel + 2.0 * quantum / (dt * dt);

    // Stream 5 cm/s along x for 1.5 s.
    final pull = Twist6(0.05, 0.0, 0.0, 0.0, 0.0, 0.0);
    var first = trace.length - 1;
    final samples:Array<{t:Float, x:Float, y:Float}> = [];
    for (i in 0...150) {
      tickOnce(pull);
      if (i >= 100) {
        final tool = arm.tcpPose(positions()).translation();
        samples.push({t: i * dt, x: tool.x, y: tool.y});
      }
    }
    final a = samples[0];
    final b = samples[samples.length - 1];
    near((b.x - a.x) / (b.t - a.t), 0.05, '$label: the tool moves at the streamed 5 cm/s', 0.0025);
    near((b.y - a.y) / (b.t - a.t), 0.0, '$label: the tool does not drift sideways', 0.0025);
    check(worstAcceleration(first) <= slack,
      '$label: streaming stays within the acceleration limits (${worstAcceleration(first)})');
    check(worstSpeed(first) <= 2.0 + quantum / dt, '$label: streaming stays within the velocity limits');

    // The operator stops (the host keeps updating): the arm brakes to rest.
    final peak = worstSpeed(trace.length - 2);
    session.stop();
    first = trace.length - 1;
    var rested = false;
    var ticks = 0;
    while (!rested && ticks < 200) {
      rested = session.update().atRest;
      advance();
      ticks++;
    }
    check(rested, '$label: a stopped servo comes to rest');
    // Braking starts at the end of the queue, one lead ahead. A device's queue is done once the
    // runtime's copy of it has run out too, an owner period after the device finishes.
    check(ticks * dt <= peak / accel + lead + dt + 0.03,
      '$label: braking takes about v/a (${ticks * dt} s for $peak rad/s)');
    check(worstAcceleration(first) <= slack,
      '$label: braking stays within the acceleration limits (${worstAcceleration(first)})');
    for (_ in 0...10) advance();
    check(still(9), '$label: the arm stays at rest');

    // Turn about the base into the base joint's 1.2 rad stop.
    first = trace.length - 1;
    var overshoot = 0.0;
    for (_ in 0...400) {
      final tool = arm.tcpPose(positions()).translation();
      tickOnce(Twist6(-tool.y * 1.5, tool.x * 1.5, 0.0, 0.0, 0.0, 1.5));
      overshoot = Math.max(overshoot, positions()[0] - 1.2);
    }
    check(overshoot <= quantum, '$label: the base joint never passes its stop ($overshoot)');
    near(positions()[0], 1.2, '$label: the base joint ends on its stop', 2e-3);
    check(worstAcceleration(first) <= slack,
      '$label: approaching the stop stays within the acceleration limits (${worstAcceleration(first)})');
    // Last, as a device latches its stop: the host stalls mid-stream, the queue runs dry within the lead,
    // and the robot brakes every joint by itself.
    first = trace.length - 1;
    final back = Twist6(0.0, 0.0, -0.08, 0.0, 0.0, 0.0);
    for (_ in 0...60) tickOnce(back);
    final moving = worstSpeed(trace.length - 2);
    check(moving > 0.05, '$label: the arm is moving when the host stalls ($moving rad/s)');
    final stalledAt = trace.length - 1;
    var stoppedAt = -1;
    for (_ in 0...100) {
      advance();
      if (stoppedAt < 0 && still(1)) stoppedAt = trace.length - 2;
    }
    final stopSeconds = (stoppedAt - stalledAt) * dt;
    check(stoppedAt >= 0 && stopSeconds <= lead + moving / accel + 0.04,
      '$label: a stalled host leaves the arm stopping within the lead plus v/a ($stopSeconds s)');
    check(still(40), '$label: the stalled arm stays at rest');
    // The runtime reports the underflow and stays ready; a device latches its stop as a fault.
    if (virtual) {
      check(robot.snapshot().safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT,
        '$label: the device latches the underflow stop');
    }
    else {
      check(robot.snapshot().safety == RobotKitRuntimeConstants.RK_SAFETY_READY
        && robot.snapshot().faultCode == RobotKitRuntimeConstants.RK_FAULT_TRAJECTORY_UNDERFLOW,
        '$label: the runtime reports the underflow');
    }
    check(worstAcceleration(first) <= slack,
      '$label: the stalled stop stays within the acceleration limits (${worstAcceleration(first)})');

    session.dispose();
    harness.dispose();
  }

  /**
   * Live servoing through the simulated runtime: a streamed twist is followed within the joints'
   * velocity and acceleration limits, stale and expired commands are rejected, a lost operator brakes the
   * arm to rest within its acceleration limits, and driving into a joint stop ends exactly on it.
   */
  public function testServoSession():Void {
    final fixture = buildContractArmFixture();
    for (joint in fixture.model.joints) {
      joint.limits.velocity = 2.0;
      joint.limits.maxAcceleration = 4.0;
    }
    fixture.model.joints[0].limits.upper = 1.2;
    final harness = SimulationHarness(0.01);
    final runtime = harness.simulation.addRobot(RobotRuntimeCompiler.compile(fixture.model,
      materia.robot.profile.RobotProfile()));
    final robot = SimulatedRobot("servo-arm",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);
    final arm = fixture.arm;
    var tick = 0;
    function positions():Array<Float> return [for (i in 0...6) robot.snapshot().positions.get(i)];
    // Start away from singularities.
    final start = [0.3, -0.8, 1.1, -0.5, 0.4, 0.2];
    robot.submit(RobotCommand.JointTargets([for (i in 0...6) JointTarget.position(i, start[i])], null));
    for (_ in 0...300) harness.step(Int64.ofInt(tick++));
    final session = ServoSession(robot, arm);
    session.update();
    final ms = Int64.ofInt(1000000);
    final accel = 4.0;
    final dt = 0.01;
    var worstJump = 0.0;
    var fastest = 0.0;
    var sequence = 0;
    var previous = [for (_ in 0...6) 0.0];
    function tickOnce(refresh:Null<Twist6>) {
      if (refresh != null) {
        check(session.command(refresh, ++sequence, session.nowNs() + ms * 100) == null,
          "a fresh command is accepted");
      }
      harness.step(Int64.ofInt(tick++));
      final result = session.update();
      for (i in 0...6) {
        worstJump = Math.max(worstJump, Math.abs(result.velocity[i] - previous[i]));
        fastest = Math.max(fastest, Math.abs(result.velocity[i]));
      }
      previous = result.velocity;
      return result;
    }

    // Stream 5 cm/s along x for 1.5 s; the tool should settle at that speed.
    final pull = Twist6(0.05, 0.0, 0.0, 0.0, 0.0, 0.0);
    final samples:Array<{t:Float, x:Float, y:Float, z:Float}> = [];
    for (i in 0...150) {
      tickOnce(pull);
      if (i >= 100) {
        final tool = arm.tcpPose(positions()).translation();
        samples.push({t: i * dt, x: tool.x, y: tool.y, z: tool.z});
      }
    }
    final first = samples[0];
    final last = samples[samples.length - 1];
    final span = last.t - first.t;
    near((last.x - first.x) / span, 0.05, "the tool moves at the streamed 5 cm/s", 0.0025);
    near((last.y - first.y) / span, 0.0, "the tool does not drift sideways", 0.0025);
    check(worstJump <= accel * dt + 1e-9, 'joint velocities change by at most a·dt per tick ($worstJump)');
    check(fastest <= 2.0 + 1e-9, "joint velocities stay within their limits");

    check(session.command(pull, sequence, session.nowNs() + ms * 100) == Stale, "a repeated sequence is stale");
    check(session.command(pull, sequence + 1, session.nowNs()) == Expired, "a deadline already passed is rejected");

    // The operator goes quiet: once the deadline passes the arm brakes to rest within its limits.
    var peak = 0.0;
    for (v in previous) peak = Math.max(peak, Math.abs(v));
    var braking = 0;
    var rested = false;
    worstJump = 0.0;
    while (braking < 200 && !rested) {
      final result = tickOnce(null);
      if (result.braking) braking++;
      rested = result.atRest;
    }
    check(rested && !session.following(), "a lost operator leaves the arm at rest");
    check(worstJump <= accel * dt + 1e-9, 'braking stays within the acceleration limits ($worstJump)');
    check(braking * dt <= peak / accel + 0.15, 'braking takes about v/a (${braking * dt} s for ${peak} rad/s)');
    for (_ in 0...20) harness.step(Int64.ofInt(tick++));
    for (i in 0...6) near(robot.snapshot().velocities.get(i), 0.0, "the simulated joints are at rest", 1e-6);

    // Turn the arm about its base (v = ω × p) into the base joint's 1.2 rad stop.
    worstJump = 0.0;
    var overshoot = 0.0;
    for (_ in 0...400) {
      final tool = arm.tcpPose(positions()).translation();
      tickOnce(Twist6(-tool.y * 1.5, tool.x * 1.5, 0.0, 0.0, 0.0, 1.5));
      overshoot = Math.max(overshoot, positions()[0] - 1.2);
    }
    check(overshoot <= 1e-9, 'the base joint never passes its stop ($overshoot)');
    near(positions()[0], 1.2, "the base joint ends on its stop", 1e-3);
    check(worstJump <= accel * dt + 1e-9, 'approaching the stop stays within the acceleration limits ($worstJump)');

    // The host stalls mid-stream: the runtime enforces the deadline itself and brakes every joint.
    final back = Twist6(0.0, 0.0, -0.08, 0.0, 0.0, 0.0);
    for (_ in 0...60) tickOnce(back);
    // The last targets sent carry the last command's 100 ms deadline.
    final stalledAt = session.nowNs();
    var seen = [for (i in 0...6) robot.snapshot().velocities.get(i)];
    var moving = 0.0;
    for (v in seen) moving = Math.max(moving, Math.abs(v));
    check(moving > 0.05, 'the arm is moving when the host stalls ($moving rad/s)');
    var stalledJump = 0.0;
    var stoppedAfter = -1.0;
    for (_ in 0...200) {
      harness.step(Int64.ofInt(tick++));
      final now = [for (i in 0...6) robot.snapshot().velocities.get(i)];
      var fastestNow = 0.0;
      for (i in 0...6) {
        stalledJump = Math.max(stalledJump, Math.abs(now[i] - seen[i]));
        fastestNow = Math.max(fastestNow, Math.abs(now[i]));
      }
      seen = now;
      if (fastestNow <= 1e-9
        && stoppedAfter < 0.0) {
        stoppedAfter = Int64.toInt(robot.snapshot().sourceTimestampNs - stalledAt) * 1e-9;
      }
    }
    check(stoppedAfter >= 0.1, 'the runtime keeps the stream running until its deadline ($stoppedAfter s)');
    check(stoppedAfter <= 0.1 + moving / accel + 0.02,
      'the runtime stops a stalled stream within v/a of its deadline ($stoppedAfter s)');
    check(stalledJump <= accel * dt * 1.01, 'the runtime brakes within the acceleration limits ($stalledJump)');
    check(robot.snapshot().faultCode == 7, "the snapshot reports the lapsed command");
    session.dispose();
    harness.dispose();
  }
}
