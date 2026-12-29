package materia.robot.scenarios;

import RobotKitRuntime;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.HydraulicDrive;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;
import materia.robot.profile.RobotProfile;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulationHarness;
import std.Int64;

/** Process coils select measured-travel phases through the shared native cylinder binding. */
class HydraulicRuntimeTests {
  static var assertions:Int = 0;
  public static function main():Void {
    run(0);
    run(1);
    pressureLoss(0);
    pressureLoss(1);
    println('Hydraulic runtime tests passed ($assertions assertions)');
  }
  public static function pressureLoss(backend:Int):Int {
    final firstAssertion = assertions;
    final model = RobotModel("hydraulic-no-pressure");
    final base = model.addLink(Link("base"));
    final ram = model.addLink(Link("ram"));
    ram.mass = 1;
    ram.inertiaTensor = [0.01, 0, 0, 0, 0.01, 0, 0, 0, 0.01];
    final joint = model.addJoint(Joint("ram", JointType.Prismatic, base, ram));
    joint.axis = [1, 0, 0];
    joint.limits.lower = 0;
    joint.limits.upper = 0.1;
    final drive = HydraulicDrive({bore: 0.16, rod: 0.1, stroke: 0.1}, 0, {
      approachSpeed: 0.08,
      workingSpeed: 0.008,
      returnSpeed: 0.07,
      changePoint: 0.0685
    }, {
      supply: "supply",
      channelA: "A",
      channelB: "B",
      extendSign: 1
    });
    final actuator = Actuator("cylinder", 0, drive.ratedSpeed, Transmission.SimpleTransmission(joint.id, 1, 0));
    actuator.drive = drive;
    model.addActuator(actuator);
    final blueprint = RobotRuntimeCompiler.compile(model, RobotProfile());
    final harness = SimulationHarness(0.001, 1, backend);
    {
      defer harness.dispose();
      final runtime = harness.simulation.addRobot(blueprint);
      final segment = TrajectorySegment(Int64.ofInt(0), Int64.ofInt(1000000000), [[0.0]]);
      runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(1401), Int64.ofInt(blueprint.revision),
        Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE
        | RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_EVENTS, {position: [0.0], velocity: [0.0], acceleration: [0.0]},
        [segment], {
          endsAtRest: true,
          events: [ProcessTimedEvent(Int64.ofInt(1000000), "A", ProcessEventValue.Digital(true))]
        }),
        1);
      step(harness, 1, 1001);
      near(position(runtime), 0, 1e-6, 'zero pressure cannot drive the ram backend $backend');
      near(runtime.snapshot().effort.get(0), 0, 1e-6, 'zero pressure supplies no effort backend $backend');
    }
    return assertions - firstAssertion;
  }

  public static function run(backend:Int):Int {
    final firstAssertion = assertions;
    final model = RobotModel("hydraulic-stroke");
    final base = model.addLink(Link("base"));
    final ram = model.addLink(Link("ram"));
    ram.mass = 1;
    ram.inertiaTensor = [0.01, 0, 0, 0, 0.01, 0, 0, 0, 0.01];
    final joint = model.addJoint(Joint("ram", JointType.Prismatic, base, ram));
    joint.axis = [1, 0, 0];
    joint.limits.lower = 0;
    joint.limits.upper = 0.1;
    final drive = HydraulicDrive({bore: 0.16, rod: 0.1, stroke: 0.1}, 10e6, {
      approachSpeed: 0.08,
      workingSpeed: 0.008,
      returnSpeed: 0.07,
      changePoint: 0.0685
    }, {
      supply: "supply",
      channelA: "A",
      channelB: "B",
      extendSign: 1
    });
    final actuator = Actuator("cylinder",
      drive.extensionForce(),
      drive.ratedSpeed,
      Transmission.SimpleTransmission(joint.id, 1, 0));
    actuator.drive = drive;
    model.addActuator(actuator);
    final blueprint = RobotRuntimeCompiler.compile(model, RobotProfile());
    final harness = SimulationHarness(0.001, 1, backend);
    {
      defer harness.dispose();
      final runtime = harness.simulation.addRobot(blueprint);
      final segment = TrajectorySegment(Int64.ofInt(0), Int64.ofInt(2000000000), [[0.0]]);
      runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(1400), Int64.ofInt(blueprint.revision),
        Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE
        | RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_EVENTS, {position: [0.0], velocity: [0.0], acceleration: [0.0]},
        [segment], {
          endsAtRest: true,
          events: [
            ProcessTimedEvent(Int64.ofInt(1000000), "A", ProcessEventValue.Digital(true)),
            ProcessTimedEvent(Int64.ofInt(1400000000), "A", ProcessEventValue.Digital(false)),
            ProcessTimedEvent(Int64.ofInt(1600000000), "B", ProcessEventValue.Digital(true))
          ]
        }),
        1);
      step(harness, 1, 251);
      final first = position(runtime);
      step(harness, 251, 501);
      near(position(runtime) - first, 0.020, 0.002, 'approach rate backend $backend');
      step(harness, 501, 1101);
      final working = position(runtime);
      step(harness, 1101, 1301);
      near(position(runtime) - working, 0.0016, 0.0004, 'working rate backend $backend');
      step(harness, 1301, 1501);
      final stopped = position(runtime);
      step(harness, 1501, 1591);
      near(position(runtime), stopped, 0.0003, 'closed centre backend $backend');
      step(harness, 1591, 1701);
      final returning = position(runtime);
      step(harness, 1701, 1901);
      near(position(runtime) - returning, -0.014, 0.002, 'return rate backend $backend');
      runtime.submitStop(2, true);
      step(harness, 1901, 2001);
      final emergency = position(runtime);
      step(harness, 2001, 2101);
      near(position(runtime), emergency, 0.0003, 'safe coils close valve backend $backend');
    }
    return assertions - firstAssertion;
  }
  static function position(runtime:RobotRuntime):Float return runtime.snapshot().q.get(0);
  static function step(harness:SimulationHarness,
      begin:Int, end:Int):Void for (tick in begin...end) harness.step(Int64.ofInt(tick * 1000000));
  static function near(actual:Float, expected:Float, tolerance:Float, message:String):Void {
    assertions++;
    if (!Math.isFinite(actual)
      || Math.abs(actual - expected) > tolerance) {
      throw '$message: expected $expected, got $actual';
    }
  }
}
