import materia.motion.event.EventValue;
import materia.motion.event.TimedEvent;
import materia.motion.robot.CompiledProgram;
import materia.motion.robot.KinematicProgramReplay;
import materia.motion.robot.ProgramBlock;
import materia.motion.robot.ProgramPlanner;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import nativekit.sim.KinematicSession;
import nativekit.sim.SimulationFidelity;
import std.Int64;
import std.bytes.Bytes;

/** Exact native-polynomial replay, window ownership and explicit host barriers. */
class KinematicReplayTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function throws(run:() -> Void, message:String):Void {
    var rejected = false;
    try run() catch (_:Exception) rejected = true;
    check(rejected, message);
  }

  static function sameFloat(a:Float, b:Float):Bool {
    final x = Bytes.alloc(8);
    final y = Bytes.alloc(8);
    x.setDouble(0, a);
    y.setDouble(0, b);
    for (index in 0...8) {
      if (x.get(index) != y.get(index)) return false;
    }
    return true;
  }

  static function same(a:Int64, b:Int64):Bool return Int64.compare(a, b) == 0;
  static function ns(value:String):Int64 return Int64.parseString(value);

  public static function plan(start:Float,
      end:Float, id:Int, duration:Int64, ?events:Array<TimedEvent>):ExecutionPlan {
    final t = Int64.toFloat(duration) * 1e-9;
    final d = end - start;
    final trajectory = Trajectory.fromSegments([{
      timeFromStartNs: Int64.ofInt(0),
      durationNs: duration,
      coefficients: [[
        start,
        0.0,
        0.0,
        10 * d / (t * t * t),
        -15 * d / (t * t * t * t),
        6 * d / (t * t * t * t * t)
      ]]
    }]);
    final limits = ValidationLimits(1, Int64.ofInt(1), Int64.ofInt(1));
    limits.position(0, -100, 100);
    limits.velocity(0, 100);
    limits.acceleration(0, 1000);
    limits.jerk(0, 100000);
    final made = ExecutionPlan.create(trajectory,
      limits,
      Int64.ofInt(id),
      {positions: [start], velocities: [0], accelerations: [0]},
      {position: [1e-9], velocity: [1e-8], acceleration: [1e-7]},
      events);
    trajectory.dispose();
    return made;
  }

  public static function main():Void {
    run();
    println('Kinematic replay tests passed ($assertions assertions)');
  }

  public static function run():Void {
    final session = KinematicSession<Int64>(time -> {
      if (same(time, Int64.ofInt(7))) throw "rejected source sample";
      return time;
    });
    final levels = [
      SimulationFidelity.Kinematic,
      SimulationFidelity.Ideal,
      SimulationFidelity.Physical,
      SimulationFidelity.Test
    ];
    final expected = [
      [true, false, false, false],
      [true, true, false, false],
      [true, true, true, false],
      [false, false, false, true]
    ];
    for (actual in 0...4) {
      for (minimum in 0...4) {
        var accepted = false;
        try {
          final declared = nativekit.sim.SimulationCheck("truth table", levels[minimum], levels[actual]);
          declared.check(true, "supported property");
          accepted = true;
        } catch (_:Exception) {
          // Rejected fidelity combinations leave accepted false for the truth-table check below.
        }
        check(accepted == expected[actual][minimum], "explicit fidelity truth table");
      }
    }
    throws(() -> session.acceptance("force accuracy", SimulationFidelity.Physical),
      "Kinematic cannot pass force acceptance");
    final geometry = session.acceptance("timed geometry", SimulationFidelity.Kinematic);
    geometry.check(true, "exact samples");
    check(geometry.result().actual == "Kinematic", "results retain actual level");
    nativekit.sim.SimulationAcceptance.run("model-only declaration",
      nativekit.sim.SimulationRequirement.Model,
      () -> {});
    throws(() -> nativekit.sim.SimulationAcceptance.run("missing evidence",
      nativekit.sim.SimulationRequirement.AtLeast(SimulationFidelity.Physical, false), () -> {}),
      "a declaration without a session cannot pass physics");
    throws(() -> nativekit.sim.SimulationAcceptance.run("model cannot simulate",
      nativekit.sim.SimulationRequirement.Model, () -> {
        final wrong = KinematicSession<Int>(time -> 0);
        wrong.dispose();
      }),
        "model-only declaration rejects a simulation");
    throws(() -> nativekit.sim.SimulationAcceptance.run("physical cannot replay",
      nativekit.sim.SimulationRequirement.AtLeast(SimulationFidelity.Physical, false), () -> {
        final wrong = KinematicSession<Int>(time -> 0);
        wrong.dispose();
      }),
        "Physical declaration rejects Kinematic evidence");
    throws(() -> nativekit.sim.SimulationAcceptance.run("diagnostic cannot promote",
      nativekit.sim.SimulationRequirement.AtLeast(SimulationFidelity.Physical, true), () -> {
        nativekit.sim.SimulationAcceptance.observe(SimulationFidelity.Test);
      }),
        "diagnostic comparison cannot satisfy Physical");
    final absent = {requirement: nativekit.sim.SimulationRequirement.Model};
    runtime.DynamicAccess.setField(absent, "requirement", null);
    throws(() -> nativekit.sim.SimulationAcceptance.run("missing declaration",
      absent.requirement, () -> {}),
      "an absent requirement is not Model");
    throws(() -> nativekit.sim.SimulationAcceptance.run("model parent", nativekit.sim.SimulationRequirement.Model,
      () -> {
        nativekit.sim.SimulationAcceptance.run("nested replay",
          nativekit.sim.SimulationRequirement.AtLeast(SimulationFidelity.Kinematic, false), () -> {
            final wrong = KinematicSession<Int>(time -> 0);
            wrong.dispose();
          });
      }),
        "a nested declaration cannot bypass its parent's model-only contract");
    nativekit.sim.SimulationAcceptance.run("restored context",
      nativekit.sim.SimulationRequirement.AtLeast(SimulationFidelity.Kinematic, false), () -> {
        final right = KinematicSession<Int>(time -> 0);
        right.dispose();
      });
    final large = ns("1234567891234567");
    check(same(session.seek(large), large) && same(session.simulationTimeNs(), large),
      "Kinematic clock preserves integer nanoseconds");
    throws(() -> session.seek(Int64.ofInt(7)), "source failure propagates");
    check(same(session.simulationTimeNs(), large), "failed sample leaves clock unchanged");
    check(session.fidelity == SimulationFidelity.Kinematic && !session.modelLayers.dynamics
      && !session.modelLayers.contacts && !session.modelLayers.driveEffects && !session.modelLayers.testDynamics,
      "Kinematic constructs no dynamics layer");
    session.dispose();
    throws(() -> session.seek(Int64.ofInt(0)), "disposed source cannot be used");

    final duration = ns("2500000001");
    final step = ns("137000003");
    final plans = [
      plan(0, 1, 1, duration, [
        TimedEvent(Int64.ofInt(0), "output", EventValue.Digital(true)),
        TimedEvent(ns("123456789"), "output", EventValue.Analog(0.5)),
        TimedEvent(duration, "output", EventValue.Digital(false))
      ]),
      plan(1, 0, 2, duration)
    ];
    final compiled = CompiledProgram([
      ProgramBlock([plans[0]], [4], materia.motion.robot.ProgramBarrier.Dwell(0.3)),
      ProgramBlock([plans[1]],
        [5],
        materia.motion.robot.ProgramBarrier.WaitInput("ready",
        materia.motion.program.InputPredicate.Equals(EventValue.Digital(true)),
        1.0))
    ], []);
    final replay = KinematicProgramReplay(ProgramPlanner.fromCompiled(compiled, Int64.ofInt(1)), [0]);
    var samples = 0;
    var events = 0;
    {
      defer replay.dispose();
      while (replay.barrier == null || switch replay.barrier {
        case Dwell(_): true;
        case _: false;
      }) {
        final frame = replay.next(step);
        if (frame == null) {
          if (replay.barrier != null) break;
          continue;
        }
        check(frame.fidelity == SimulationFidelity.Kinematic, "sample records fidelity");
        final id = frame.planId;
        if (id != null) {
          final index = Int64.toInt(id) - 1;
          final expectedState = plans[index].evaluateNanoseconds(frame.localTimeNs);
          final boundary = same(frame.localTimeNs, Int64.ofInt(0))
            || same(frame.localTimeNs, plans[index].durationNs) || frame.events.length > 0;
          check(frame.boundary == boundary, "material boundary metadata is independent of caller cadence");
          for (values in [
            [expectedState.positions, frame.state.positions],
            [expectedState.velocities, frame.state.velocities],
            [expectedState.accelerations, frame.state.accelerations],
            [expectedState.jerks, frame.state.jerks]
          ]) {
            for (joint in 0...values[0].length) {
              check(sameFloat(values[0][joint], values[1][joint]),
                "replay state is bit-identical to native plan evaluation");
            }
          }
          for (event in frame.events) {
            events++;
            check(same(event.timeNs, frame.localTimeNs), "event emitted at its exact polynomial sample");
          }
          if (index == 0 && same(frame.localTimeNs, duration)) {
            frame.state.positions[0] = 99;
            frame.state.velocities[0] = 123;
          }
        }
        samples++;
        check(samples < 1000, "replay makes bounded progress");
      }
      check(events == 3, "every timed event is emitted exactly once");
      check(plans[0].isClosed() && plans[1].isClosed(), "consumed native windows are retired");
      final at = Int64.add(Int64.add(duration, duration), ns("300000000"));
      check(same(replay.simulationTimeNs(), at), "whole clock is exact window durations plus dwell");
      check(replay.provideInput("ready", EventValue.Digital(false), ns("100000000")) == null,
        "mismatched input cannot open barrier");
      check(same(replay.simulationTimeNs(), at), "unresolved input does not fabricate elapsed time");
      throws(() -> replay.provideInput("ready", EventValue.Digital(true), ns("1000000001")),
        "input timeout is enforced");
      final held = replay.provideInput("ready", EventValue.Digital(true), ns("123456789"));
      check(held != null && same(held.elapsedNs, ns("123456789")) && held.state.velocities[0] == 0,
        "explicit observation emits elapsed held geometry");
      check(replay.next(step) == null && replay.completed, "replay completes after the input barrier");
    }

    final jump = plan(2, 3, 1, duration);
    final invalid = KinematicProgramReplay(ProgramPlanner.fromCompiled(CompiledProgram([ProgramBlock([jump],
      [0], null)], []), Int64.ofInt(1)), [0]);
    throws(() -> invalid.next(step), "replay cannot hide a bad start admission");
    check(same(invalid.simulationTimeNs(), Int64.ofInt(0)), "rejected plan does not advance clock");
    invalid.dispose();
    check(jump.isClosed(), "failed replay releases native coefficients");
  }
}
