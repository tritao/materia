package motionkit.robot;

import motionkit.program.MotionProgram;
import motionkit.trajectory.ExecutionPlan;
import std.Int64;
import std.thread.Condition;
import std.thread.Mutex;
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
  /** Planners whose worker has not yet stopped, under `registry`. */
  @:processWide("the planners shutdown must stop before the process exits, under registry")
  static final live:Array<ProgramPlanner> = [];
  @:processWide("guards live")
  static final registry = new Mutex();

  /** What is planned so far; frame thread only. */
  public final blocks:ProgramBlocks = new ProgramBlocks();
  /** Why planning stopped, if it failed. */
  public private(set) var failure:Null<String> = null;
  /** The next unused plan id: one past the last plan delivered. */
  public private(set) var nextPlanId:Int64;
  final lookaheadSeconds:Float;
  final condition = new Condition();
  // Shared with the worker, under `condition`.
  var outbox:Array<PlannedStep> = [];
  final plannedSeconds:Array<Float> = [];
  var startedPlans:Int = 0;
  var cancelled:Bool = false;
  var stopped:Bool = false;
  var fixedPlans:Bool = false;
  var planningSeconds:Float = 0.0;
  var numericIkSolves:Int = 0;
  #if wasm
  var cooperative:Null<ProgramPlanningWork>;
  #end

  /** Worker CPU-phase wall time, excluding lookahead waits, and numeric pose queries. */
  public function planningMetrics():{seconds:Float, numericIkSolves:Int} {
    condition.acquire();
    var result = {seconds: planningSeconds, numericIkSolves: numericIkSolves};
    condition.release();
    return result;
  }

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
      var owned = compiled.takeBlocks();
      try {
        for (block in owned) {
          for (i in 0...block.plans.length) {
            var plan = block.plans[i];
            blocks.plan(plan, block.opIndices[i], block.pathLengths[i], block.pathDistances[i], block.pathTimes[i]);
            nextPlanId = Int64.add(plan.planId, Int64.ofInt(1));
          }
          if (block.barrier != null) blocks.barrier(block.barrier);
        }
        for (note in compiled.notes) blocks.note(note);
        blocks.finish(nextPlanId);
        fixedPlans = true;
        stopped = true;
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
    var workerCompiler = compiler.forWorker();
    if (workerCompiler.maximumPathPlanSeconds == null || workerCompiler.maximumPathPlanSeconds
      > lookaheadSeconds) {
      workerCompiler.maximumPathPlanSeconds = lookaheadSeconds;
    }
    var sink = new WorkerSink(this);
    var compilation:ProgramPlanningWork;
    var preparedAt = std.time.Clock.unixTime();
    try compilation = workerCompiler.begin(program, initialQ, firstPlanId, firstOp, sink);
    catch (error:Exception) {
      dispose();
      throw error;
    }
    planningSeconds += std.time.Clock.unixTime() - preparedAt;
    var self = this;
    registry.acquire();
    live.push(this);
    registry.release();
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
    return new ProgramPlanner(null, null, [], firstPlanId, 0, 1.0, compiled);
  }

  /** How many planners have a worker that has not stopped yet. */
  public static function active():Int {
    registry.acquire();
    var count = live.length;
    registry.release();
    return count;
  }

  /**
   * Cancels every planner and waits for its worker to stop, up to `timeoutSeconds` in all, so that no worker is inside
   * the native library when the process exits or the world is torn down. Returns how many workers were still running
   * when the time ran out (none, normally).
   */
  public static function shutdown(timeoutSeconds:Float = 30.0):Int {
    registry.acquire();
    var planners = live.copy();
    registry.release();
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
    condition.acquire();
    var steps = outbox;
    outbox = [];
    condition.release();
    for (step in steps) apply(step);
    return steps.length > 0;
  }

  /** Waits until the worker delivers more or stops, then polls. */
  public function waitForMore():Void {
    #if wasm
    while (outbox.length == 0 && !stopped) advanceCooperative(true);
    poll();
    #else
    condition.acquire();
    while (outbox.length == 0 && !stopped) condition.wait();
    condition.release();
    poll();
    #end
  }

  /** Whether the worker has stopped: the program is planned, planning failed, or it was cancelled. */
  public function isStopped():Bool {
    condition.acquire();
    var value = stopped;
    condition.release();
    return value;
  }

  /** Execution has started `count` plans in all; the worker stays `lookaheadSeconds` past them. */
  public function started(count:Int):Void {
    condition.acquire();
    if (count < startedPlans || (!fixedPlans && count - startedPlans > plannedSeconds.length)) {
      condition.release();
      throw "Started plan count is outside the delivered prefix";
    }
    if (!fixedPlans) plannedSeconds.splice(0, count - startedPlans);
    startedPlans = count;
    condition.broadcast();
    condition.release();
  }

  /** Stops the worker and disposes every plan, delivered or not. Returns at once. */
  public function dispose():Void {
    condition.acquire();
    cancelled = true;
    var steps = outbox;
    outbox = [];
    condition.broadcast();
    condition.release();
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
        condition.acquire();
        while (!cancelled && secondsAhead() >= lookaheadSeconds) condition.wait();
        var cancel = cancelled;
        condition.release();
        if (cancel) break;
        var more = advanceCompilation(compilation);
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
    condition.acquire();
    stopped = true;
    condition.broadcast();
    condition.release();
    registry.acquire();
    live.remove(this);
    registry.release();
  }

  /** Both schedulers advance the same compilation and account for the same planning work. */
  function advanceCompilation(compilation:ProgramPlanningWork):Bool {
    var compiler = compilation.workerCompiler();
    var numeric = compiler.solver as? ManipulatorKinematics;
    var before = numeric?.manipulator?.numericSolveCount() ?? 0;
    var began = std.time.Clock.unixTime();
    var more = compilation.step();
    var elapsed = std.time.Clock.unixTime() - began;
    var solves = numeric == null ? 0 : numeric.manipulator.numericSolveCount() - before;
    condition.acquire();
    planningSeconds += elapsed;
    numericIkSolves += solves;
    condition.release();
    return more;
  }

  #if wasm
  /** A single-threaded host yields between compiler steps instead of blocking on a condition. */
  function advanceCooperative(required:Bool):Void {
    var compilation = cooperative;
    if (compilation == null) return;
    if (cancelled) {
      finishCompilation(compilation);
      return;
    }
    if (!required && secondsAhead() >= lookaheadSeconds) return;
    try {
      if (!advanceCompilation(compilation)) finishCompilation(compilation);
    } catch (error:Exception) {
      deliver(Failed('$error'));
      finishCompilation(compilation);
    }
  }
  #end

  /** Seconds of planned motion after the started plans; call under `condition`. */
  function secondsAhead():Float {
    var ahead = 0.0;
    for (seconds in plannedSeconds) ahead += seconds;
    return ahead;
  }

  /** Worker side: queues a step for the frame thread, or disposes it once cancelled. */
  @:allow(motionkit.robot.WorkerSink) function deliver(step:PlannedStep):Void {
    condition.acquire();
    if (cancelled) {
      condition.release();
      disposeSteps([step]);
      return;
    }
    if (step is Planned(plan, _, _, _, _)) {
      plannedSeconds.push(plan.durationSeconds);
    }
    outbox.push(step);
    condition.broadcast();
    condition.release();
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
