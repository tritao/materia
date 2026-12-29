package humanoid;

import materia.project.FileAccess;
import materia.robot.core.Robot;
import materia.robot.core.RobotCommand;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.policy.OnnxPolicy;
import materia.robot.policy.PolicyController;
import materia.robot.policy.PolicySession;
import materia.robot.policy.PolicySpec;
import materia.robot.policy.VelocityReference.VelocityCommand;
import materia.robot.recording.McapRobotRecording;
import materia.robot.recording.RecordingRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.recording.RobotRecordingEvent;
import materia.robot.runtime.RobotRuntime;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationSpace;
import std.Int64;

/** A velocity command from `from` seconds on, until the next segment. */
typedef CommandSegment = {from:Float, vx:Float, vy:Float, wz:Float};

/** A horizontal push on the base: `force` newtons from `at` for `duration` seconds. */
typedef Push = {at:Float, force:Array<Float>, duration:Float};

typedef WalkScenario = {
  /** The RobotModel JSON, and the policy spec beside its ONNX file. */
  model:String,
  spec:String,
  seconds:Float,
  commands:Array<CommandSegment>,
  pushes:Array<Push>,
  /** Write an MCAP recording of the run here, or null. */
  record:Null<String>,
  /** Debug only: feed the policy the simulator's own gravity and gyro instead of the IMU estimate. */
  truthObservations:Bool,
  /** Seconds between progress lines; zero for none. */
  report:Float,
  /** Seconds the robot holds its default pose, policy off, before the run starts. */
  warmup:Float
};

/** The simulation, robot and policy of a scenario, before any control. */
typedef WalkRig = {
  model:RobotModel,
  spec:PolicySpec,
  policy:OnnxPolicy,
  harness:SimulationHarness,
  simulation:Simulation,
  runtime:RobotRuntime,
  simulated:SimulatedRobot
};

/** One sample per control tick. */
typedef WalkSample = {t:Float, x:Float, y:Float, z:Float, yaw:Float, tilt:Float, vx:Float, vy:Float, wz:Float};

typedef WalkResult = {
  samples:Array<WalkSample>,
  fell:Bool,
  fallTime:Float,
  worstTilt:Float,
  lowest:Float,
  /** Largest gap between the estimated and true down vector, rad (measured only for reporting). */
  worstEstimateError:Float,
  /** Mean of (estimated - true) down vector over the run after 2 s, per axis: the filter's bias. */
  meanEstimateError:Array<Float>,
  /** Policy targets clamped into a joint's travel, out of all those sent. */
  clampedTargets:Int,
  recording:Null<String>
};

/**
 * Runs a policy-driven humanoid in the MuJoCo simulation through the ordinary
 * runtime: RobotModel to blueprint to Simulation, a PolicySession closing the
 * loop over a Robot, joint servo targets evaluated in every physics substep.
 * The physics step is the model's own (2 ms for G1) inside a 20 ms control tick.
 */
class WalkRun {
  /** The solver settings of Unitree's G1 scene, which robotkit_mjcf_import reports. */
  static inline final INTEGRATOR_EULER = 1;
  static inline final PHYSICS_STEP = 0.002;

  static function build(scenario:WalkScenario):WalkRig {
    final model = RobotModelCodec.decode(FileAccess.read(scenario.model));
    final spec = PolicySpec.load(scenario.spec);
    final specDirectory = ({final _p = std.fs.Path.of(scenario.spec).parent();
    _p == null ? "" : _p.toString();
    });
    final policy = OnnxPolicy.load(std.fs.Path.of(specDirectory).join(spec.model).toString());
    PolicyController.prepareModel(model, spec);
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    // A compliant stop always gives a little; the policy leans on its stops.
    blueprint.observedLimitTolerance = 0.05;

    // One simulation tick is one physics step of 2 ms, the IMU's period; the policy runs every 10th.
    final harness = SimulationHarness(PHYSICS_STEP,
      1,
      SimulationSpace.MUJOCO,
      {integrator: INTEGRATOR_EULER, solverIterations: 100, lineSearchIterations: 50});
    final simulation = harness.simulation;
    final runtime = simulation.addRobotAtPose(blueprint, [0.0, 0.0, 0.793], [0.0, 0.0, 0.0, 1.0]);
    harness.spawnPlane();
    final simulated = SimulatedRobot("g1",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    return {
      model: model,
      spec: spec,
      policy: policy,
      harness: harness,
      simulation: simulation,
      runtime: runtime,
      simulated: simulated
    };
  }

  public static function run(scenario:WalkScenario):WalkResult {
    final rig = build(scenario);
    final model = rig.model;
    final spec = rig.spec;
    final policy = rig.policy;
    final simulation = rig.simulation;
    final simulated = rig.simulated;
    final writer:Null<McapRobotRecording> = scenario.record == null ? null : McapRobotRecording(scenario.record,
      16 * 1024 * 1024,
      false);
    final robot:Robot = writer == null ? simulated : RecordingRobot(simulated, writer);

    final controller = PolicyController(spec, policy, model);
    if (scenario.truthObservations) {
      controller.debugTruth = () -> {
        final pose = simulation.robotPose(0);
        final velocity = simulation.robotBaseVelocity(0);
        return DebugTruth(down: rotateInverse(pose.rotation, [0.0, 0.0, -1.0]),
          angularVelocity: rotateInverse(pose.rotation, velocity.angular));
      };
    }
    final session = PolicySession(robot, controller, null, PHYSICS_STEP);
    session.start(scenario.warmup);

    final samples:Array<WalkSample> = [];
    var fell = false;
    var fallTime = 0.0;
    var worstTilt = 0.0;
    var lowest = 9.0;
    var worstEstimateError = 0.0;
    var meanEstimateError = [0.0, 0.0, 0.0];
    final errSum = [0.0, 0.0, 0.0];
    var errCount = 0;
    final ticks = Math.round(scenario.seconds / PHYSICS_STEP);
    var nextReport = scenario.report;
    for (tick in 0...ticks) {
      final t = tick * PHYSICS_STEP;
      rig.harness.step(Int64.ofInt(tick));
      // The command is a cyclic reference: refreshed every tick with a deadline a few ticks ahead.
      var segment = scenario.commands[0];
      for (candidate in scenario.commands) {
        if (candidate.from <= t + 1e-9) segment = candidate;
      }
      session.commandFor(VelocityCommand(vx: segment.vx, vy: segment.vy, wz: segment.wz), 5.0 * spec.controlPeriod);
      for (push in scenario.pushes) {
        if (t + 1e-9 >= push.at
          && t < push.at + push.duration - 1e-9) {
          simulation.applyRobotForce(0,
            push.force);
        }
      }
      session.update();

      final pose = simulation.robotPose(0);
      final velocity = simulation.robotBaseVelocity(0);
      final up = rotate(pose.rotation, [0.0, 0.0, 1.0]);
      final tilt = Math.acos(Math.max(-1.0, Math.min(1.0, up[2])));
      final local = rotateInverse(pose.rotation, velocity.linear);
      final q = pose.rotation;
      final yaw = Math.atan2(2.0 * (q[3] * q[2] + q[0] * q[1]), 1.0 - 2.0 * (q[1] * q[1] + q[2] * q[2]));
      samples.push({
        t: (tick + 1) * PHYSICS_STEP,
        x: pose.position[0],
        y: pose.position[1],
        z: pose.position[2],
        yaw: yaw,
        tilt: tilt,
        vx: local[0],
        vy: local[1],
        wz: rotateInverse(pose.rotation, velocity.angular)[2]
      });
      worstTilt = Math.max(worstTilt, tilt);
      if (t > 0.5) lowest = Math.min(lowest, pose.position[2]);
      if (controller.ready()) {
        final truth = rotateInverse(pose.rotation, [0.0, 0.0, -1.0]);
        final estimate = controller.estimatedDown();
        final dot = truth[0] * estimate[0] + truth[1] * estimate[1] + truth[2] * estimate[2];
        worstEstimateError = Math.max(worstEstimateError, Math.acos(Math.max(-1.0, Math.min(1.0, dot))));
        if (t > 2.0) {
          for (a in 0...3) errSum[a] += estimate[a] - truth[a];
          errCount++;
        }
      }
      if (scenario.report > 0.0 && t >= nextReport) {
        nextReport += scenario.report;
        println('t=${round(t, 2)}: x=${round(pose.position[0], 3)} y=${round(pose.position[1], 3)} z=${round(pose.position[2], 3)} '
          + 'tilt=${round(tilt, 3)} v=(${round(local[0], 2)}, ${round(local[1], 2)}) wz=${round(samples[samples.length - 1].wz, 2)}');
      }
      if (pose.position[2] < 0.35 || tilt > 1.0) {
        fell = true;
        fallTime = t;
        break;
      }
    }
    final clampedTargets = controller.clampedTargets;
    if (errCount > 0) meanEstimateError = [for (v in errSum) round(v / errCount, 4)];
    writer?.close();
    robot.close();
    rig.harness.dispose();
    policy.dispose();
    return {
      samples: samples,
      fell: fell,
      fallTime: fallTime,
      worstTilt: worstTilt,
      lowest: lowest,
      worstEstimateError: worstEstimateError,
      meanEstimateError: meanEstimateError,
      clampedTargets: clampedTargets,
      recording: scenario.record
    };
  }

  /**
   * Feeds a recording's joint targets back into a fresh simulation, open loop
   * and with no policy, stepping once per recorded snapshot, and returns the
   * largest gaps to the recorded joint positions (rad) and to the recorded
   * snapshot times (s).
   */
  public static function replay(scenario:WalkScenario, recording:RobotRecording):{
    steps:Int,
    worstJoint:Float,
    worstTime:Float
  } {
    final rig = build(scenario);
    var steps = 0, worstJoint = 0.0, worstTime = 0.0, sequence = 1;
    for (event in recording.events) {
      switch event {
        case Command(JointTargets(targets, _)):
          rig.runtime.submitTargets(targets, sequence++);
        case RobotSnapshot(recorded):
          rig.harness.step(Int64.ofInt(steps++));
          final now = rig.runtime.snapshot();
          for (joint in 0...recorded.positions.length) {
            worstJoint = Math.max(worstJoint,
              Math.abs(now.q.get(joint) - recorded.positions.get(joint)));
          }
          worstTime = Math.max(worstTime,
            Math.abs(Int64.toInt(now.sourceTimestampNs - recorded.sourceTimestampNs)) * 1e-9);
        case _:
      }
    }
    rig.harness.dispose();
    rig.policy.dispose();
    return {steps: steps, worstJoint: worstJoint, worstTime: worstTime};
  }

  /** Mean base velocity in the base frame over [from, to] seconds. */
  public static function meanVelocity(result:WalkResult, from:Float, to:Float):VelocityCommand {
    var vx = 0.0;
    var vy = 0.0;
    var wz = 0.0;
    var count = 0;
    for (sample in result.samples) {
      if (sample.t >= from && sample.t <= to) {
        vx += sample.vx;
        vy += sample.vy;
        wz += sample.wz;
        count++;
      }
    }
    return count == 0 ? VelocityCommand(vx: 0.0, vy: 0.0, wz: 0.0)
      : VelocityCommand(vx: vx / count, vy: vy / count, wz: wz / count);
  }

  static function round(value:Float, digits:Int):Float {
    final scale = Math.pow(10.0, digits);
    return Math.fround(value * scale) / scale;
  }

  /** Unit xyzw quaternion rotation of v. */
  public static function rotate(q:Array<Float>, v:Array<Float>):Array<Float> {
    final x = q[0];
    final y = q[1];
    final z = q[2];
    final w = q[3];
    final tx = 2.0 * (y * v[2] - z * v[1]);
    final ty = 2.0 * (z * v[0] - x * v[2]);
    final tz = 2.0 * (x * v[1] - y * v[0]);
    return [v[0] + w * tx + y * tz - z * ty, v[1] + w * ty + z * tx - x * tz, v[2] + w * tz + x * ty - y * tx];
  }

  public static function rotateInverse(q:Array<Float>, v:Array<Float>):Array<Float> return rotate([
    -q[0],
    -q[1],
    -q[2],
    q[3]
  ],
    v);
}
