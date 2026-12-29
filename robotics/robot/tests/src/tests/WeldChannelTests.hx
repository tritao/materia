package tests;

import RobotKitRuntime;
import materia.process.tool.WeldChannels;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import materia.robot.tool.GripperChannels;
import materia.robot.tool.SuctionChannels;
import std.Int64;

/**
 * The welder, gripper and suction channels in the real RobotKit runtime, set up by adding tools (`RobotRuntimeBlueprint.addTool`):
 * the stop policy comes with each tool, not from the application. Whatever stops the robot, the arc goes off and the wire
 * stops; gripper and suction commands remain through a commanded stop and an abort. The runtime enforces this on its own.
 * A setup that declared one of the tool's channels another way is refused.
 */
class WeldChannelTests {
  static var assertions = 0;
  static inline final ARC = "torch.arc";
  static inline final WIRE = "torch.wire_speed";
  static inline final VOLTAGE = "torch.voltage";
  static inline final GRIPPER = "tool.gripper.close";
  static inline final SUCTION = "tool.vacuum";
  static inline final TICK = 10000000;

  public static function run():Int {
    assertions = 0;
    testStopsTakeTheArcOff();
    testNothingChangesWithoutAStop();
    testSetupCannotOverrideThePolicy();
    println('RobotKit weld channel tests passed ($assertions assertions)');
    return assertions;
  }

  /** A one-joint robot with the welder's channels and a suction tool's, and a plan that switches all of them on. */
  static function rig(plan:Int):{harness:SimulationHarness, runtime:RobotRuntime} {
    final model = RobotModel("welder-channels");
    final base = model.addLink(Link("base"));
    final tool = model.addLink(Link("tool"));
    final joint = model.addJoint(Joint("axis", JointType.Revolute, base, tool));
    joint.limits.lower = -1.0;
    joint.limits.upper = 1.0;
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    // The robot is set up with its tools and nothing else: the stop policy comes with each tool.
    blueprint.addTool(WeldChannels(ARC, WIRE, VOLTAGE));
    blueprint.addTool(GripperChannels(GRIPPER));
    blueprint.addTool(SuctionChannels(SUCTION));
    final harness = SimulationHarness();
    final runtime = harness.simulation.addRobot(blueprint);
    final segment = TrajectorySegment(Int64.ofInt(0), Int64.ofInt(500000000), [[0.0, 0.0]]);
    final at = Int64.ofInt(50000000);
    runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(plan), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE, {
        position: [0.0],
        velocity: [0.0],
        acceleration: [0.0]
      }, [segment], {
        endsAtRest: true,
        events: [
          ProcessTimedEvent(at, VOLTAGE, ProcessEventValue.Analog(24.0)),
          ProcessTimedEvent(at, WIRE, ProcessEventValue.Analog(8.0)),
          ProcessTimedEvent(at, ARC, ProcessEventValue.Digital(true)),
          ProcessTimedEvent(at, GRIPPER, ProcessEventValue.Digital(true)),
          ProcessTimedEvent(at, SUCTION, ProcessEventValue.Digital(true))
        ]
      }),
      1);
    for (tick in 1...11) harness.step(Int64.ofInt(tick * TICK));
    return {harness: harness, runtime: runtime};
  }

  static function digital(runtime:RobotRuntime, channel:String):Bool return switch runtime.channelValue(channel) {
    case Digital(on):
      on;
    case _:
      throw 'Channel "$channel" is not digital';
  };

  static function analog(runtime:RobotRuntime, channel:String):Float return switch runtime.channelValue(channel) {
    case Analog(value):
      value;
    case _:
      throw 'Channel "$channel" is not analog';
  };

  /** Whether the arc, wire, voltage and vacuum are all up, as the plan set them. */
  static function running(runtime:RobotRuntime):Bool return digital(runtime,
    ARC) && analog(runtime, WIRE) == 8.0 && analog(runtime,
    VOLTAGE) == 24.0 && digital(runtime,
    GRIPPER) && digital(runtime,
    SUCTION);

  static function testStopsTakeTheArcOff():Void {
    // A commanded stop and an abort end the welding motion: the arc goes off and the wire stops. The voltage setpoint and
    // the suction tool keep what they had.
    for (case_ in [
      {label: "a commanded stop", abort: false, emergency: false},
      {label: "an abort", abort: true, emergency: false}
    ]) {
      final rig = rig(900);
      check(running(rig.runtime), 'before ${case_.label} the arc burns, the wire feeds and the vacuum is on');
      if (case_.abort) rig.runtime.submitAbort(2);
      else rig.runtime.submitStop(2, false);
      for (tick in 11...90) rig.harness.step(Int64.ofInt(tick * TICK));
      check(!digital(rig.runtime, ARC), '${case_.label} takes the arc off');
      check(analog(rig.runtime, WIRE) == 0.0, '${case_.label} stops the wire');
      check(analog(rig.runtime, VOLTAGE) == 24.0, '${case_.label} keeps the voltage setpoint');
      check(digital(rig.runtime, GRIPPER), '${case_.label} keeps the gripper command so a held part is not released');
      check(digital(rig.runtime, SUCTION), '${case_.label} keeps a suction tool holding');
      rig.harness.dispose();
    }
    // An emergency stop takes every channel to its safe value, the setpoint and the vacuum too.
    final emergency = rig(901);
    emergency.runtime.submitStop(2, true);
    for (tick in 11...20) emergency.harness.step(Int64.ofInt(tick * TICK));
    check(!digital(emergency.runtime, ARC) && analog(emergency.runtime, WIRE) == 0.0,
      "an emergency stop takes the arc off and stops the wire");
    check(analog(emergency.runtime, VOLTAGE) == 0.0 && !digital(emergency.runtime, GRIPPER)
      && !digital(emergency.runtime,
      SUCTION),
      "an emergency stop takes every tool channel to its safe value");
    emergency.harness.dispose();
    // A robot fault does the same: here a position target beyond the joint's limit, which the runtime refuses and latches.
    final faulted = rig(902);
    faulted.runtime.submitPositions([5.0], 2);
    for (tick in 11...20) faulted.harness.step(Int64.ofInt(tick * TICK));
    check(faulted.runtime.snapshot().safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT,
      "the refused target faults the robot");
    check(!digital(faulted.runtime, ARC) && analog(faulted.runtime, WIRE) == 0.0,
      "a robot fault takes the arc off and stops the wire");
    check(analog(faulted.runtime, VOLTAGE) == 0.0 && !digital(faulted.runtime, GRIPPER) && !digital(faulted.runtime,
      SUCTION),
      "a robot fault takes every tool channel to its safe value");
    faulted.harness.dispose();
  }

  /** The control: the channels hold their values while the robot runs and nothing stops it. */
  static function testNothingChangesWithoutAStop():Void {
    final rig = rig(903);
    for (tick in 11...40) rig.harness.step(Int64.ofInt(tick * TICK));
    check(running(rig.runtime), "without a stop the arc keeps burning");
    rig.harness.dispose();
  }

  /** A setup that declared the arc to keep its output through a stop is refused by the torch, and one that agrees is accepted. */
  static function testSetupCannotOverrideThePolicy():Void {
    function blueprint():materia.robot.runtime.RobotRuntimeBlueprint {
      final model = RobotModel("policy");
      final base = model.addLink(Link("base"));
      final tool = model.addLink(Link("tool"));
      final joint = model.addJoint(Joint("axis", JointType.Revolute, base, tool));
      joint.limits.lower = -1.0;
      joint.limits.upper = 1.0;
      return RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    }
    final wrong = blueprint();
    wrong.channels.push(materia.robot.execution.ProcessChannelDeclaration(ARC, ProcessEventValue.Digital(false), true));
    var refused = false;
    try wrong.addTool(WeldChannels(ARC, WIRE, VOLTAGE)) catch (_:Exception) refused = true;
    check(refused, "an arc declared to keep its output on a stop is refused by the torch that needs it off");
    final wrongSafe = blueprint();
    wrongSafe.channels.push(materia.robot.execution.ProcessChannelDeclaration(WIRE,
      ProcessEventValue.Analog(4.0), false));
    refused = false;
    try wrongSafe.addTool(WeldChannels(ARC, WIRE, VOLTAGE)) catch (_:Exception) refused = true;
    check(refused, "a wire speed declared with another safe value is refused");
    final agreeing = blueprint();
    agreeing.channels.push(materia.robot.execution.ProcessChannelDeclaration(ARC,
      ProcessEventValue.Digital(false),
      false));
    agreeing.addTool(WeldChannels(ARC, WIRE, VOLTAGE));
    check(agreeing.channels.length == 3, "a declaration that agrees with the tool is not doubled");
    final plain = blueprint();
    plain.addTool(WeldChannels(ARC, WIRE, VOLTAGE));
    plain.addTool(GripperChannels(GRIPPER));
    final kept = [for (channel in plain.channels) if (channel.keepOnStop) channel.id];
    check(kept.contains(VOLTAGE) && kept.contains(GRIPPER) && kept.length == 2,
      'only the voltage setpoint and gripper command keep their outputs on a normal stop, got ${kept.join(",")}');
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'Assertion failed: $message';
  }
}
