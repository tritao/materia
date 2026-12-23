package app;

import motionkit.program.MotionProgram;
import motionkit.robot.KinematicProgramReplay;
import motionkit.robot.KinematicReplaySample;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.ProgramPlanner;
import nativekit.sim.SimulationFidelity;
import std.Int64;
import std.Observable;

/** Bounded replay cursor. Backward seeks restart the same compiler; no history of
 * whole-program plans is retained. Pump work is capped to keep the editor live. */
class KinematicPreview implements Observable implements std.Disposable {
  public final fidelity:SimulationFidelity = SimulationFidelity.Kinematic;
  public var revision(default, null):Int = 0;
  public var time(default, null):Float = 0.0;
  public var furthest(default, null):Float = 0.0;
  public var playing(default, null):Bool = true;
  public var failure(default, null):Null<String> = null;
  public var completed(get, never):Bool;
  public var barrier(get, never):Null<motionkit.robot.ProgramBarrier>;
  final compiler:ProgramCompiler;
  final program:MotionProgram;
  final initial:Array<Float>;
  final present:Array<Float>->Void;
  final follow:Null<KinematicReplaySample->Void>;
  final resetMaterial:Null<Void->Void>;
  final materialStepNs:Int64;
  var materialNs:Int64 = Int64.ofInt(0);
  var nextMaterialNs:Int64;
  var replay:KinematicProgramReplay;
  var target:Float = Math.POSITIVE_INFINITY;
  var disposed:Bool = false;

  public function new(compiler:ProgramCompiler,
      program:MotionProgram,
      initial:Array<Float>,
      present:Array<Float>->Void,
      ?follow:KinematicReplaySample->Void,
      ?resetMaterial:Void->Void,
      materialStepSeconds:Float = 0.0025) {
    if (!Math.isFinite(materialStepSeconds) || materialStepSeconds <= 0)
      throw "Material sample interval must be positive";
    materialStepNs = motionkit.trajectory.Trajectory.nanoseconds(materialStepSeconds);
    if (Int64.compare(materialStepNs, Int64.ofInt(0)) <= 0)
      throw "Material sample interval is below one nanosecond";
    this.follow = follow;
    this.resetMaterial = resetMaterial;
    this.compiler = compiler;
    this.program = program;
    this.initial = initial.copy();
    this.present = present;
    nextMaterialNs = materialStepNs;
    replay = createReplay();
    resetState();
  }

  function createReplay():KinematicProgramReplay {
    return new KinematicProgramReplay(new ProgramPlanner(compiler,
      program,
      initial,
      Int64.ofInt(1),
      0,
      motionkit.robot.ManipulatorMotion.LOOKAHEAD_SECONDS),
      initial);
  }

  function resetState():Void {
    time = 0.0;
    failure = null;
    revision++;
    materialNs = Int64.ofInt(0);
    nextMaterialNs = materialStepNs;
    try {
      var reset = resetMaterial;
      if (reset != null) reset();
      present(initial.copy());
    } catch (error:Exception) {
      replay.dispose();
      throw error;
    }
  }

  function restart():Void {
    replay = createReplay();
    resetState();
  }

  public function timeNs():Int64 return replay.simulationTimeNs();
  function get_completed():Bool return replay.completed;
  function get_barrier():Null<motionkit.robot.ProgramBarrier> return replay.barrier;

  public function seek(seconds:Float):Void {
    ensureLive();
    if (!Math.isFinite(seconds) || seconds < 0) throw "Preview time must be finite and nonnegative";
    if (seconds < time) {
      replay.dispose();
      restart();
    }
    target = seconds;
    playing = seconds > time;
  }

  public function resume():Void {
    ensureLive();
    target = Math.POSITIVE_INFINITY;
    playing = !completed;
  }

  public function pause():Void {
    ensureLive();
    playing = false;
  }

  public function pump():Void {
    ensureLive();
    if (!playing || failure != null) return;
    var until = std.time.Clock.unixTime() + 0.004;
    try {
      for (_ in 0...128) {
        if (time >= target || completed) {
          playing = false;
          break;
        }
        var remaining = target - time;
        var step = motionkit.trajectory.Trajectory.nanoseconds(Math.min(0.02, remaining));
        if (follow != null) {
          var now = replay.simulationTimeNs();
          var untilGrid = Int64.sub(nextMaterialNs, now);
          if (Int64.compare(untilGrid, step) < 0) step = untilGrid;
        }
        if (Int64.compare(step, Int64.ofInt(0)) <= 0) {
          playing = false;
          break;
        }
        var sample = replay.next(step);
        if (sample == null) {
          if (completed || barrier != null) playing = false;
          break;
        }
        apply(sample);
        if (std.time.Clock.unixTime() >= until) break;
      }
    } catch (error:Exception) {
      failure = '$error';
      playing = false;
    }
  }

  function apply(sample:KinematicReplaySample):Void {
    var consume = follow;
    if (consume != null && (sample.boundary || Int64.compare(sample.timeNs, nextMaterialNs) == 0)) {
      var canonical = new KinematicReplaySample(sample.timeNs,
        Int64.sub(sample.timeNs, materialNs),
        sample.planId,
        sample.localTimeNs,
        sample.opIndex,
        sample.distance,
        sample.state,
        sample.events,
        sample.boundary);
      consume(canonical);
      materialNs = sample.timeNs;
      while (Int64.compare(nextMaterialNs, sample.timeNs) <= 0)
        nextMaterialNs = Int64.add(nextMaterialNs, materialStepNs);
    }
    present(sample.state.positions.copy());
    time = Int64.toFloat(sample.timeNs) * 1e-9;
    furthest = Math.max(furthest, time);
    revision++;
  }

  /** An explicit operator assumption, never a contact/heater measurement. */
  public function assumeInput():Void {
    ensureLive();
    switch replay.barrier {
      case WaitInput(channel, Equals(value), _):
        var sample = replay.provideInput(channel, value, Int64.ofInt(0));
        if (sample != null) apply(sample);
        playing = !completed && time < target;
      case _:
        throw "Preview is not waiting for an input assumption";
    }
  }

  public function status():String {
    if (failure != null) return "Geometry preview stopped: " + failure;
    return switch barrier {
      case WaitInput(channel, Equals(value), _):
        'Geometry waits for $channel = $value; no physical observation';
      case _:
        completed ? "Geometry preview complete" : playing ? "Planning/replaying geometry" : "Geometry paused";
    }
  }

  function ensureLive():Void {
    if (disposed) throw "Geometry preview is disposed";
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    replay.dispose();
  }
}
