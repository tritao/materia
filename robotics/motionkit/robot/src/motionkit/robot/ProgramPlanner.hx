package motionkit.robot;

import motionkit.program.MotionProgram;
import motionkit.trajectory.ExecutionPlan;
import std.Int64;
import std.thread.Guarded;
import std.thread.Monitor;
#if !wasm
import std.thread.Thread;
#end

private enum PlannedStep {
  Planned(plan:ExecutionPlan, opIndex:Int, length:Float, distances:Array<Float>, times:Array<Float>);
  Barrier(barrier:ProgramBarrier);
  Note(text:String);
  Finished(nextPlanId:Int64);
  Failed(message:String);
}

private class ProgramPlannerState {
  public var outbox:Array<PlannedStep> = [];
  public final plannedSeconds:Array<Float> = [];
  public var startedPlans:Int = 0;
  public var cancelled:Bool = false;
  public var stopped:Bool = false;
  public var fixedPlans:Bool = false;
  public var planningSeconds:Float = 0.0;
  public var numericIkSolves:Int = 0;

  public function new() {}

  public function secondsAhead():Float {
    var ahead = 0.0;
    for (seconds in plannedSeconds) ahead += seconds;
    return ahead;
  }
}

/**
  Plans a program on a worker thread, `lookaheadSeconds` of motion ahead of the
  plans that have started executing, and hands each step to the frame thread,
  which `poll`s them into `blocks`. A single-threaded Wasm host advances the same
  compilation cooperatively on demand, retaining bounded lookahead. The worker owns the compilation; the frame
  thread owns `blocks` and every plan in it, so neither touches the other's
  objects.

  A worker is inside MotionKit's native library while it plans, and `dispose` returns at once without waiting for it:
  the worker finishes the plan it is on and stops. A process that exits while workers are still planning runs the
  native library's static destructors under them, which crashes the worker (a use after destruction of the
  library's handle tables, seen as a segmentation fault or double free when a program exited just after a weld
  that gave up mid-plan). Whoever ends the process, or tears a world down, calls `shutdown` first.
 **/
class ProgramPlanner implements std.Disposable {
  /** Planners whose worker has not yet stopped, guarded so shutdown stops them before process exit. */
  @:processWide("the planners shutdown must stop before the process exits, guarded")
  static final live = Guarded<Array<ProgramPlanner>>([]);

  /** What is planned so far; frame thread only. */
  public final blocks:ProgramBlocks = ProgramBlocks();
  /** Why planning stopped, if it failed. */
  public private(set) var failure:Null<String> = null;
  /** The next unused plan id: one past the last plan delivered. */
  public private(set) var nextPlanId:Int64;
  final lookaheadSeconds:Float;
  final monitor = Monitor(ProgramPlannerState());
  #if wasm
  var cooperative:Null<ProgramPlanningWork>;
  #end

  /** Worker CPU-phase wall time, excluding lookahead waits, and numeric pose queries. */
  public function planningMetrics():{seconds:Float, numericIkSolves:Int} return monitor.with((s, _) -> {
    seconds: s.planningSeconds,
    numericIkSolves: s.numericIkSolves
  });

  /** Starts planning; an invalid program or start position throws here, on the caller's thread. */
  public function new(compiler:Null<ProgramCompiler>,
      program:Null<MotionProgram>,
      initialQ:Array<Float>,
      firstPlanId:Int64,
      firstOp:Int,
      lookaheadSeconds:Float,
      ?compiled:CompiledProgram) {
    if (!Math.isFinite(lookaheadSeconds)
      || lookaheadSeconds <= 0.0) {
      throw "Planning lookahead must be finite and positive";
    }
    this.lookaheadSeconds = lookaheadSeconds;
    nextPlanId = firstPlanId;
    if (compiled != null) {
      for (block in compiled.blocks) {
        if (!block.complete || block.plans.length != block.opIndices.length
          || block.plans.length != block.pathLengths.length || block.plans.length != block.pathDistances.length
          || block.plans.length != block.pathTimes.length) {
          throw "Compiled blocks must have complete aligned metadata";
        }
      }
      var expected = firstPlanId;
      for (block in compiled.blocks) {
        for (plan in block.plans) {
          if (plan == null || Int64.compare(plan.planId,
            expected) < 0) {
            throw "Compiled plan ids must be increasing and unused";
          }
          expected = Int64.add(plan.planId, Int64.ofInt(1));
        }
      }
      final owned = compiled.takeBlocks();
      try {
        for (block in owned) {
          for (i in 0...block.plans.length) {
            final plan = block.plans[i];
            blocks.plan(plan, block.opIndices[i], block.pathLengths[i], block.pathDistances[i], block.pathTimes[i]);
            nextPlanId = Int64.add(plan.planId, Int64.ofInt(1));
          }
          if (block.barrier != null) blocks.barrier(block.barrier);
        }
        for (note in compiled.notes) blocks.note(note);
        blocks.finish(nextPlanId);
        monitor.withVoid((s, _) -> {
          s.fixedPlans = true;
          s.stopped = true;
        });
      } catch (error:Exception) {
        for (block in owned) {
          for (plan in block.plans) plan.dispose();
        }
        throw error;
      }
      return;
    }
    if (compiler == null || program == null) throw "Program planner requires a compiler and program";
    // The worker plans on kinematics of its own: the caller keeps evaluating the arm meanwhile.
    final workerCompiler = compiler.forWorker();
    if (workerCompiler.maximumPathPlanSeconds == null || workerCompiler.maximumPathPlanSeconds
      > lookaheadSeconds) {
      workerCompiler.maximumPathPlanSeconds = lookaheadSeconds;
    }
    final sink = WorkerSink(this);
    var compilation:ProgramPlanningWork;
    final preparedAt = std.time.Clock.unixTime();
    try compilation = workerCompiler.begin(program, initialQ, firstPlanId, firstOp, sink);
    catch (error:Exception) {
      dispose();
      throw error;
    }
    final prepElapsed = std.time.Clock.unixTime() - preparedAt;
    monitor.withVoid((s, _) -> s.planningSeconds += prepElapsed);
    final self = this;
    live.withVoid(list -> list.push(this));
    #if wasm
    cooperative = compilation;
    #else
    try Thread.spawn("ProgramPlanner", () -> self.work(compilation))
    catch (error:Exception) {
      // Registration and source ownership precede thread launch. A refused
      // launch must retire both, just as a completed worker does.
      finishCompilation(compilation);
      dispose();
      throw error;
    }
    #end
  }

  /** Adopt checked plans without another compilation or a worker thread. */
  public static function fromCompiled(compiled:CompiledProgram, firstPlanId:Int64):ProgramPlanner {
    if (compiled == null) throw "A compiled program is required";
    return ProgramPlanner(null, null, [], firstPlanId, 0, 1.0, compiled);
  }

  /** How many planners have a worker that has not stopped yet. */
  public static function active():Int return live.with(list -> list.length);

  /**
   * Cancels every planner and waits for its worker to stop, up to `timeoutSeconds` in all, so that no worker is inside
   * the native library when the process exits or the world is torn down. Returns how many workers were still running
   * when the time ran out (none, normally).
   */
  public static function shutdown(timeoutSeconds:Float = 30.0):Int {
    final planners = live.with(list -> list.copy());
    for (planner in planners) planner.dispose();
    var polls = Math.ceil(timeoutSeconds / 0.005);
    while (active() > 0 && polls-- > 0) std.time.Clock.sleep(0.005);
    return active();
  }

  /** Moves what the worker has planned since the last poll into `blocks`; true if anything came. */
  public function poll():Bool {
    #if wasm
    advanceCooperative(false);
    #end
    var steps = monitor.with((s, _) -> {
      final taken = s.outbox;
      s.outbox = [];
      taken;
    });
    for (step in steps) apply(step);
    return steps.length > 0;
  }

  /** Waits until the worker delivers more or stops, then polls. */
  public function waitForMore():Void {
    #if wasm
    while (monitor.with((s, _) -> s.outbox.length == 0 && !s.stopped)) advanceCooperative(true);
    poll();
    #else
    monitor.withVoid((s, cond) -> {
      while (s.outbox.length == 0 && !s.stopped) cond.wait();
    });
    poll();
    #end
  }

  /** Whether the worker has stopped: the program is planned, planning failed, or it was cancelled. */
  public function isStopped():Bool return monitor.with((s, _) -> s.stopped);

  /** Execution has started `count` plans in all; the worker stays `lookaheadSeconds` past them. */
  public function started(count:Int):Void {
    monitor.withVoid((s, cond) -> {
      if (count < s.startedPlans || (!s.fixedPlans && count - s.startedPlans > s.plannedSeconds.length)) {
        throw "Started plan count is outside the delivered prefix";
      }
      if (!s.fixedPlans) s.plannedSeconds.splice(0, count - s.startedPlans);
      s.startedPlans = count;
      cond.broadcast();
    });
  }

  /** Stops the worker and disposes every plan, delivered or not. Returns at once. */
  public function dispose():Void {
    var steps = monitor.with((s, cond) -> {
      s.cancelled = true;
      final queued = s.outbox;
      s.outbox = [];
      cond.broadcast();
      queued;
    });
    disposeSteps(steps);
    blocks.dispose();
    #if wasm
    var compilation = cooperative;
    if (compilation != null) finishCompilation(compilation);
    #end
  }

  function apply(step:PlannedStep):Void {
    switch step {
      case Planned(plan, opIndex, length, distances, times):
        blocks.plan(plan, opIndex, length, distances, times);
        nextPlanId = Int64.add(plan.planId, Int64.ofInt(1));
      case Barrier(barrier):
        blocks.barrier(barrier);
      case Note(text):
        blocks.note(text);
      case Finished(next):
        blocks.finish(next);
        nextPlanId = next;
      case Failed(message):
        failure = message;
    }
  }

  /** The worker: plans while less than the lookahead waits beyond the started plans. */
  function work(compilation:ProgramPlanningWork):Void {
    try {
      while (true) {
        final cancel = monitor.with((s, cond) -> {
          while (!s.cancelled && s.secondsAhead() >= lookaheadSeconds) cond.wait();
          s.cancelled;
        });
        if (cancel) break;
        final more = advanceCompilation(compilation);
        if (!more) break;
      }
    } catch (error:Exception) {
      deliver(Failed('$error'));
    }
    finishCompilation(compilation);
  }

  function finishCompilation(compilation:ProgramPlanningWork):Void {
    #if wasm
    cooperative = null;
    #end
    compilation.dispose();
    monitor.withVoid((s, cond) -> {
      s.stopped = true;
      cond.broadcast();
    });
    live.withVoid(list -> list.remove(this));
  }

  /** Both schedulers advance the same compilation and account for the same planning work. */
  function advanceCompilation(compilation:ProgramPlanningWork):Bool {
    var compiler = compilation.workerCompiler();
    final numeric = compiler.solver as? ManipulatorKinematics;
    final before = numeric?.manipulator?.numericSolveCount() ?? 0;
    final began = std.time.Clock.unixTime();
    final more = compilation.step();
    final elapsed = std.time.Clock.unixTime() - began;
    final solves = numeric == null ? 0 : numeric.manipulator.numericSolveCount() - before;
    monitor.withVoid((s, _) -> {
      s.planningSeconds += elapsed;
      s.numericIkSolves += solves;
    });
    return more;
  }

  #if wasm
  /** A single-threaded host yields between compiler steps instead of blocking on a condition. */
  function advanceCooperative(required:Bool):Void {
    var compilation = cooperative;
    if (compilation == null) return;
    final stateSnap = monitor.with((s, _) -> {cancelled: s.cancelled, ahead: s.secondsAhead()});
    if (stateSnap.cancelled) {
      finishCompilation(compilation);
      return;
    }
    if (!required && stateSnap.ahead >= lookaheadSeconds) return;
    try {
      if (!advanceCompilation(compilation)) finishCompilation(compilation);
    } catch (error:Exception) {
      deliver(Failed('$error'));
      finishCompilation(compilation);
    }
  }
  #end

  /** Worker side: queues a step for the frame thread, or disposes it once cancelled. */
  @:allow(motionkit.robot.WorkerSink) function deliver(step:PlannedStep):Void {
    final accepted = monitor.with((s, cond) -> {
      if (s.cancelled) return false;
      if (step is Planned(plan, _, _, _, _)) {
        s.plannedSeconds.push(plan.durationSeconds);
      }
      s.outbox.push(step);
      cond.broadcast();
      true;
    });
    if (!accepted) disposeSteps([step]);
  }

  static function disposeSteps(steps:Array<PlannedStep>):Void for (step in steps) if (step is Planned(plan, _, _, _, _))
    {
    plan.dispose();
  }
}

/** The worker's sink: each step goes to the frame thread through the planner. */
private class WorkerSink implements ProgramSink {
  final planner:ProgramPlanner;

  public function new(planner:ProgramPlanner) this.planner = planner;

  public function plan(plan:ExecutionPlan,
      opIndex:Int, length:Float, distances:Array<Float>, times:Array<Float>):Void planner.deliver(Planned(plan,
    opIndex,
    length,
    distances,
    times));

  public function barrier(barrier:ProgramBarrier):Void planner.deliver(Barrier(barrier));

  public function note(text:String):Void planner.deliver(Note(text));

  public function finish(nextPlanId:Int64):Void planner.deliver(Finished(nextPlanId));
}
