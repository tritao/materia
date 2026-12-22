package motionkit.robot;

import RobotKitRuntime;
import motionkit.event.EventValue;
import motionkit.program.InputPredicate;
import motionkit.program.MotionProgram;
import motionkit.robot.SessionState;
import motionkit.trajectory.ExecutionPlan;
import robotkit.core.Robot;
import robotkit.execution.FiredProcessEvent;
import std.Int64;

/**
  Runs manipulator programs and evaluates host-side barriers. A program is
  planned as it runs, on a worker thread about `LOOKAHEAD_SECONDS` of motion
  ahead of the machine, so neither starting a long program nor running it
  waits for planning; only if execution catches up with planning does an
  update wait for the next plan.
**/
class ManipulatorMotion {
  public final robot:Robot;
  public final compiler:ProgramCompiler;
  public var completed(get, never):Bool;
  public var failure(default, null):Null<String> = null;
  /** A missing continuous successor requested a certified on-path hold.
   * Resume explicitly after planning resources are available again.
   */
  public var planningStarved(default, null):Bool = false;
  public var running(get, never):Bool;
  public final session:MotionSession = new MotionSession();
  /** What the plan checks found in the plans this motion has started, if its compiler runs one. */
  public final checks:PlanCheckSummary = new PlanCheckSummary();
  /**
   * Carries out the stepper slip the plan checks predict, when a simulation sets one. It is fed each plan
   * as it starts and its elapsed time while it runs.
   */
  public var slip:Null<StepperSlip> = null;
  final input:String->Null<EventValue>;
  final eventSource:Void-> {events:Array<FiredProcessEvent>, overflow:Bool};
  var executor:PlanExecutor;
  var successorExecutor:PlanExecutor;
  var successorQueued:Bool = false;
  final pathClock:Null<PublishedPathClockSettings>;
  var resumeRequested = false;
  var operatorHeld = false;
  var feedOverridePending = false;
  var restartWork:Null<{plan:ExecutionPlan,
    count:Int, op:Int, length:Float, distances:Array<Float>, times:Array<Float>}>;
  public final jointIndices:Array<Int>;
  /** Seconds of planned motion kept ahead of the machine. */
  public static inline final LOOKAHEAD_SECONDS = 1.0;
  var planner:Null<ProgramPlanner>;
  var retiringPlanners:Array<ProgramPlanner> = [];
  /** Plans of the running program started so far. */
  var startedPlans:Int = 0;
  var blockIndex:Int = 0;
  var completedBlockCount:Int = 0;
  var planIndex:Int = 0;
  var barrierElapsed:Float = 0.0;
  var pendingProgram:Null<MotionProgram>;
  var programCompleted:Bool = false;
  var releasedPlanningSeconds:Float = 0.0;
  var releasedNumericIkSolves:Int = 0;

  /** Cumulative compilation work across programs; excludes worker lookahead waits. */
  public function planningMetrics():{seconds:Float, numericIkSolves:Int} {
    var current = planner == null ? {
      seconds: 0.0, numericIkSolves: 0
    }
      : planner.planningMetrics();
    return {
      seconds: releasedPlanningSeconds + current.seconds,
      numericIkSolves: releasedNumericIkSolves + current.numericIkSolves
    };
  }
  var planStarted:Bool = false;
  var blockStreaming:Bool = false;
  /** Past any plan's end, to bring a finished plan's slip to its total. */
  static inline final plansEnd = 1e12;
  var nextPlanId:Int64 = Int64.ofInt(1);
  var events:Array<FiredProcessEvent> = [];
  var lastCommandedQ:Null<Array<Float>> = null;
  /** Speed of every path, as a fraction of its programmed speed. */
  public var speedOverride(default, null):Float = 1.0;

  public function new(robot:Robot,
      compiler:ProgramCompiler,
      input:String->Null<EventValue>,
      eventSource:Void-> {events:Array<FiredProcessEvent>, overflow:Bool},
      ?jointIndices:Array<Int>,
      ?completionPositionTolerance:Array<Float>,
      ?springFrequencies:Array<Float>,
      ?pathClock:PublishedPathClockSettings) {
    if (robot == null || compiler == null || input == null
      || eventSource == null) throw "ManipulatorMotion needs a robot, compiler, input and event source";
    this.robot = robot;
    this.compiler = compiler;
    this.pathClock = pathClock;
    compiler.publicationClock = pathClock;
    this.input = input;
    this.eventSource = eventSource;
    var count = robot.description().joints.length;
    this.jointIndices = jointIndices == null ? [for (i in 0...count) i] : jointIndices.copy();
    if (this.jointIndices.length
      != compiler.solver.jointCount()) throw "ManipulatorMotion joint count does not match compiler";
    var seen = new Map<Int, Bool>();
    for (index in this.jointIndices) {
      if (index < 0
        || index >= count || seen.exists(index)) throw "ManipulatorMotion needs distinct robot joint indices";
      seen.set(index, true);
    }
    executor = new PlanExecutor(robot,
      this.jointIndices,
      session,
      completionPositionTolerance,
      springFrequencies,
      pathClock);
    successorExecutor = new PlanExecutor(robot,
      this.jointIndices,
      session,
      completionPositionTolerance,
      springFrequencies,
      pathClock);
  }

  /** A program started with `run(program, false)` whose first plan is still being made. */
  var starting:Bool = false;
  /** Deterministic stepping waits for successor planning before advancing its clock. */
  var waitForPlanning:Bool = true;
  /** Operator intent retained until asynchronous planning can start the session. */
  var startupHeld:Bool = false;
  function get_running():Bool return starting || session.isActive();
  function get_completed():Bool return programCompleted;
  public function sessionState():SessionState return session.state;

  /**
   * The joint positions the last program commanded at its end, which the next program is planned
   * from; null before any program has finished and after a failure, when the next one starts from
   * where the robot is.
   */
  public function commandedPositions():Null<Array<Float>> return lastCommandedQ == null ? null : lastCommandedQ.copy();

  /** First unused ID for a compilation prepared while this motion is idle. */
  public function compilationPlanId():Int64 {
    session.requireReady();
    if (running || session.isStopping()) throw "Compilation IDs are available only while motion is idle";
    return nextPlanId;
  }

  /**
    Starts `program`. By default it waits for the first plan, so a program that cannot start fails here (`failure`)
    before the session begins. With `waitForFirstPlan` false it returns at once and the first plan is made on the
    planner thread while the caller keeps its frame: `running` is true meanwhile, and `update` begins the program (or
    fails it) when that plan is ready. A deterministic stepper, whose results must not depend on how long planning
    takes, waits; an interactive one does not.
  **/
  public function run(program:MotionProgram, ?waitForFirstPlan:Bool = true):Void {
    session.requireReady();
    if (program == null) throw "Manipulator program is required";
    if (session.isStopping()) {
      if (pendingProgram != null) throw "Manipulator program is already pending";
      pendingProgram = program;
      return;
    }
    if (running) throw "Manipulator program is already running";
    release();
    programCompleted = false;
    failure = null;
    events = [];
    waitForPlanning = waitForFirstPlan;
    blockIndex = 0;
    completedBlockCount = 0;
    planIndex = 0;
    barrierElapsed = 0.0;
    planStarted = false;
    startedPlans = 0;
    try {
      var positions = robot.snapshot().setpointPositions;
      var started = new ProgramPlanner(compiler,
        program,
        lastCommandedQ == null ? [for (index in jointIndices) positions.get(index)] : lastCommandedQ.copy(),
        nextPlanId,
        0,
        LOOKAHEAD_SECONDS);
      planner = started;
      if (!waitForFirstPlan) {
        starting = true;
        return;
      }
      // Wait for the first motion or barrier, so a program that cannot start
      // fails here, before the session begins.
      while (!started.blocks.hasWork()) waitForPlans(started);
      session.begin();
      advance(0.0);
    } catch (error:Dynamic) {
      fail('$error', false);
    }
  }

  /** Submit checked plans once; ownership passes to this motion after validation.
   * Their clock and process events are retained without another compiler pass. */
  public function runCompiled(compiled:CompiledProgram):Void {
    session.requireReady();
    if (compiled == null) throw "A compiled manipulator program is required";
    if (session.isStopping() || running) throw "Compiled motion requires an idle ready session";
    var expected = nextPlanId;
    for (block in compiled.blocks) for (plan in block.plans) {
      if (plan.jointCount != jointIndices.length || Int64.compare(plan.planId,
        expected) < 0) throw "Compiled motion joint count or plan ids do not match this executor";
      expected = Int64.add(plan.planId, Int64.ofInt(1));
    }
    release();
    programCompleted = false;
    failure = null;
    events = [];
    blockIndex = 0;
    completedBlockCount = 0;
    planIndex = 0;
    barrierElapsed = 0.0;
    planStarted = false;
    startedPlans = 0;
    try {
      planner = ProgramPlanner.fromCompiled(compiled, nextPlanId);
      session.begin();
      advance(0.0);
    } catch (error:Dynamic) {
      fail('$error', false);
    }
  }

  public function update(dtSeconds:Float):Void {
    if (!running) {
      drainIdleEvents();
      return;
    }
    if (!Math.isFinite(dtSeconds) || dtSeconds <= 0.0) throw "Manipulator update duration must be finite and positive";
    if (starting && !startWhenPlanned()) return;
    try {
      collectEvents();
      if (session.isFaulted()) return;
      var fault = robot.fault();
      if (fault != null) {
        session.reject();
        throw 'Robot fault ${fault.code}: ${fault.message}';
      }
      var planning = planner;
      if (blockStreaming && planning != null && (switch (session.state) {
        case Running: true;
        default: false;
      })) {
        planning.poll();
        var problem = planning.failure;
        if (problem != null) throw problem;
        executor.refresh();
        while (planStarted && waitForPlanning && executor.needsPlans(dtSeconds)) {
          waitForPlans(planning);
          executor.refresh();
        }
      }
      // A Resume submitted this tick has not reached the runtime owner yet. Starting the next
      // program block now would make its plan race the pending safety command.
      var ready = executor.update();
      if (session.isStopping()) return;
      if ((switch (session.state) {
        case Idle: true;
        default: false;
      })) {
        release();
        var next = pendingProgram;
        pendingProgram = null;
        if (next != null) run(next);
        return;
      }
      if (!blockStreaming && planning != null) {
        planning.poll();
        var problem = planning.failure;
        if (problem != null) throw problem;
      }
      var carrying = slip;
      if (blockStreaming) {
        if (planStarted && planning != null) {
          var block = planning.blocks.blocks[blockIndex];
          var through = executor.completed ? block.plans.length : executor.planIndex;
          while (planIndex < through) {
            if (carrying != null) carrying.update(plansEnd);
            var consumed = block.plans[planIndex];
            lastCommandedQ = consumed.evaluate(consumed.durationSeconds).positions;
            planIndex++;
            if (planIndex < block.plans.length) {
              startDiagnostics(block.plans[planIndex]);
              startedPlans++;
              planning.started(startedPlans);
            }
          }
          if (executor.completed) {
            while (block.plans.length > 0) block.retireFirstPlan();
            planIndex = 0;
            planStarted = false;
            blockStreaming = false;
          } else if (carrying != null) carrying.update(executor.elapsedSeconds);
        }
        if (!ready || session.isHolding()) return;
        advance(dtSeconds);
        return;
      }
      if (carrying != null && planStarted) carrying.update(executor.completed ? plansEnd : executor.elapsedSeconds);
      // HOLD can settle inside a successor which was already published. Its
      // observed source and the consumed predecessor must retire even while
      // the shared host session is Holding/Held.
      if (successorQueued) successorExecutor.update();
      while (executor.completed && planStarted) {
        if (planning == null || blockIndex >= planning.blocks.blocks.length) throw "Completed plan has no owner";
        var block = planning.blocks.blocks[blockIndex];
        var consumed = block.plans[planIndex];
        lastCommandedQ = consumed.evaluate(consumed.durationSeconds).positions;
        if (planIndex != 0) throw "Consumed program prefix was not retired";
        block.retireFirstPlan();
        planStarted = false;
        if (successorQueued) {
          var old = executor;
          executor = successorExecutor;
          successorExecutor = old;
          successorQueued = false;
          planStarted = true;
          startedPlans++;
          planning.started(startedPlans);
          startDiagnostics(block.plans[0]);
          if (executor.completed && carrying != null) carrying.update(plansEnd);
        }
      }
      if (session.state == Held
        && !operatorHeld && !resumeRequested && pathClock != null && planStarted) planningStarved = true;
      if (session.state == Held && resumeRequested) {
        restartPublished();
        return;
      }
      if (feedOverridePending && planStarted && robot.snapshot().trajectoryActive) {
        executor.setFeedOverride(speedOverride);
        feedOverridePending = false;
      }
      if (!ready || session.isHolding()) return;
      advance(dtSeconds);
    } catch (error:Dynamic) {
      fail('$error', !session.isFaulted());
    }
  }

  /** Executor feed override, capped at programmed feed. The published clock
   * filters the requested rate and certifies all chain-rule derivative terms.
   */
  public function setSpeedOverride(scale:Float):Void {
    if (!Math.isFinite(scale) || scale <= 0) throw "Speed override must be finite and positive";
    if (pathClock == null && scale != 1) throw "Feed override requires a published path clock";
    speedOverride = Math.min(1.0, scale);
    feedOverridePending = pathClock != null;
    if (feedOverridePending
      && running && !starting && !session.isStopping() && planStarted && robot.snapshot().trajectoryActive) {
      executor.setFeedOverride(speedOverride);
      feedOverridePending = false;
    }
  }

  /** Begins a program started without waiting once its first plan is there; false while it is not, or if it failed. */
  function startWhenPlanned():Bool {
    var planning = planner;
    try {
      if (planning == null) throw "The program's planning was released before it started";
      planning.poll();
      var problem = planning.failure;
      if (problem != null) throw problem;
      if (!planning.blocks.hasWork()) {
        if (planning.isStopped() && !planning.poll()) throw "Program planning stopped before the program was planned";
        return false;
      }
      nextPlanId = planning.nextPlanId;
      starting = false;
      session.begin();
      if (startupHeld) executor.hold();
      startupHeld = false;
      advance(0.0);
      return true;
    } catch (error:Dynamic) {
      starting = false;
      fail('$error', false);
      return false;
    }
  }

  public function hold():Void {
    planningStarved = false;
    resumeRequested = false;
    operatorHeld = true;
    if (starting) {
      startupHeld = true;
      return;
    }
    if (!running) return;
    // Cancel any pending restart before releasing its borrowed coefficients.
    executor.hold();
    var work = restartWork;
    restartWork = null;
    if (work != null) work.plan.dispose();
  }
  public function resume():Void {
    planningStarved = false;
    operatorHeld = false;
    if (starting) startupHeld = false;
    else if (running) {
      if (pathClock == null) executor.resume();
      else resumeRequested = true;
    }
  }

  function restartPublished():Void {
    var settings = pathClock, planning = planner;
    if (settings == null || planning == null || !planStarted) {
      executor.resume();
      resumeRequested = false;
      return;
    }
    var observed = executor.heldSource();
    if (observed == null) {
      if (executor.ownerFinishedAtRest()) {
        executor.resume();
        resumeRequested = false;
      }
      return;
    }
    var source = observed.plan;
    if (source.endsAtRest && Int64.compare(observed.timeNs,
      motionkit.trajectory.Trajectory.nanoseconds(source.durationSeconds)) == 0) {
      executor.resume();
      resumeRequested = false;
      return;
    }
    var block = planning.blocks.blocks[blockIndex];
    if (block.plans.length == 0
      || block.plans[0] != source) throw "Held source does not own the current program prefix";
    var work = restartWork;
    if (work == null) {
      var sources:Array<ExecutionPlan> = [];
      for (plan in block.plans) {
        sources.push(plan);
        // Plan ID identifies the original logical window; its new trajectory
        // and control revisions identify this rest-start publication. Keeping
        // it avoids stealing IDs from the concurrently retained program worker.
        var candidate = compiler.forWorker().restartPublished(sources, observed.timeNs, settings, source.planId);
        if (candidate == null) continue;
        var context = candidate.retainContext();
        if (context == null || !(context is PathExecutionContext)) {
          if (context != null) context.dispose();
          candidate.dispose();
          throw "Held restart lost its progress metadata";
        }
        var progress:PathExecutionContext = cast context;
        var duration = candidate.durationSeconds;
        var steps = Math.max(1, Math.ceil(duration / 0.001)).toInt();
        var times = [for (i in 0...steps + 1) duration * i / steps];
        var distances = [for (time in times) progress.distanceOffset
          + progress.distanceAt(motionkit.trajectory.Trajectory.nanoseconds(time))];
        progress.dispose();
        work = {
          plan: candidate,
          count: sources.length,
          op: block.opIndices[0],
          length: block.pathLengths[sources.length - 1],
          distances: distances,
          times: times
        };
        restartWork = work;
        break;
      }
      if (work == null) {
        if (block.complete) throw "Held path has no rest-feasible retained continuation";
        return;
      }
    }
    if (!executor.restartHeld(work.plan, work.plan.endsAtRest)) return;
    successorExecutor.clear();
    successorQueued = false;
    block.replacePrefix(work.count, work.plan, work.op, work.length, work.distances, work.times);
    if (work.count > 1) {
      startedPlans += work.count - 1;
      planning.started(startedPlans);
    }
    restartWork = null;
    resumeRequested = false;
    startDiagnostics(work.plan);
  }

  /** Discard the current program with a controlled stop; update confirms rest without creating or clearing a fault. */
  public function stop():Void {
    if (failure != null || session.isFaulted()) throw "Cannot request a controlled stop on a failed manipulator motion";
    pendingProgram = null;
    programCompleted = false;
    lastCommandedQ = null;
    if (!running) return;
    if (starting) {
      // Nothing has moved yet: dropping the planning is the whole stop.
      release();
      return;
    }
    try executor.abort() catch (error:Dynamic) {
      session.reject();
      fail('Controlled stop rejected: ${error}', false);
    }
  }
  public function abort():Void {
    if (!running) return;
    pendingProgram = null;
    if (starting) {
      starting = false;
      release();
      fail("Program aborted", false);
      return;
    }
    fail("Program aborted", true);
  }
  public function reset():Void {
    executor.reset();
    if ((switch (session.state) {
      case Idle: true;
      default: false;
    })) {
      release();
      pendingProgram = null;
      lastCommandedQ = null;
    }
  }
  /** Cancels this motion's planning and waits before its native planning resources are destroyed.
      Other motions and their workers are unaffected. Returns the workers still running at timeout. */
  public function shutdownPlanning(timeoutSeconds:Float = 30.0):Int {
    if (!Math.isFinite(timeoutSeconds)
      || timeoutSeconds < 0.0) throw "Planning shutdown timeout must be finite and nonnegative";
    abort();
    release();
    var polls = Math.ceil(timeoutSeconds / 0.005);
    while (true) {
      retiringPlanners = [for (worker in retiringPlanners) if (!worker.isStopped()) worker];
      if (retiringPlanners.length == 0 || polls-- <= 0) return retiringPlanners.length;
      std.time.Clock.sleep(0.005);
    }
  }
  public function firedEvents():Array<FiredProcessEvent> {
    collectEvents();
    return events.copy();
  }
  function sourceProgress(source:ExecutionPlan, elapsed:Float):Null<ManipulatorProgress> {
    var owned = source.retainContext();
    if (owned == null || !(owned is PathExecutionContext)) {
      if (owned != null) owned.dispose();
      return null;
    }
    var context:PathExecutionContext = cast owned;
    try {
      var distance = context.distanceOffset
        + context.distanceAt(motionkit.trajectory.Trajectory.nanoseconds(Math.min(source.durationSeconds,
        elapsed)));
      var result = new ManipulatorProgress(completedBlockCount, context.opIndex, distance, source.guarantees());
      context.dispose();
      return result;
    } catch (error:Dynamic) {
      context.dispose();
      throw error;
    }
  }

  public function progress():ManipulatorProgress {
    var planning = planner;
    if (planning == null
      || blockIndex >= planning.blocks.blocks.length) return new ManipulatorProgress(completedBlockCount + blockIndex,
      -1,
      0.0);
    var block = planning.blocks.blocks[blockIndex];
    var op = planIndex < block.opIndices.length ? block.opIndices[planIndex] : -1;
    var distance = 0.0;
    if (planIndex < block.plans.length) {
      var plan = block.plans[planIndex];
      var captured = sourceProgress(plan, executor.elapsedSeconds);
      if (captured != null) return captured;
      var times = block.pathTimes[planIndex];
      var distances = block.pathDistances[planIndex];
      if (times.length > 1) {
        distance = distances[distances.length - 1];
        for (index in 1...times.length) if (executor.elapsedSeconds <= times[index]) {
          var fraction = (executor.elapsedSeconds - times[index - 1]) / (times[index] - times[index - 1]);
          distance = distances[index - 1] + fraction * (distances[index] - distances[index - 1]);
          break;
        }
      }
    }
    return new ManipulatorProgress(completedBlockCount + blockIndex,
      op,
      distance,
      planIndex < block.plans.length ? block.plans[planIndex].guarantees() : null,
      planIndex < block.plans.length ? null : block.barrier);
  }

  function advance(dt:Float):Void {
    var planning = planner;
    if (planning == null) return;
    var source = planning.blocks;
    while ((switch (session.state) {
      case Running: true;
      default: false;
    }) && blockIndex < source.blocks.length) {
      var block = source.blocks[blockIndex];
      if (planIndex < block.plans.length) {
        if (!planStarted) {
          startDiagnostics(block.plans[planIndex]);
          if (pathClock == null && block.plans[planIndex].endsAtRest) {
            executor.startBlock(block, true);
            blockStreaming = true;
          } else {
            executor.start(block.plans[planIndex], block.plans[planIndex].endsAtRest);
            if (pathClock != null) {
              executor.setFeedOverride(speedOverride);
              feedOverridePending = false;
            }
          }
          planStarted = true;
          startedPlans++;
          planning.started(startedPlans);
        }
        if (blockStreaming) return;
        // Only continuous publication cuts can share the runtime queue. An
        // authored exact stop or barrier retains its settling behavior.
        if (!block.plans[planIndex].endsAtRest && executor.allSubmitted()
          && !successorQueued && planIndex + 1 >= block.plans.length && !block.complete && waitForPlanning) {
          // A fixed-step owner can consume simulated time faster than its
          // worker receives CPU. Preserve deterministic stepping at moving
          // cuts just as at authored stops; live hosts keep bounded underflow.
          waitForPlans(planning);
          continue;
        }
        if (!block.plans[planIndex].endsAtRest
          && executor.allSubmitted() && !successorQueued && planIndex + 1 < block.plans.length) {
          var next = block.plans[planIndex + 1];
          successorExecutor.start(next, next.endsAtRest);
          // Count an original plan when it becomes current, not each time a
          // future publication is attempted or retired by a Held restart.
          successorQueued = true;
        }
        return;
      }
      // The machine caught up with planning: wait for the next plan.
      if (!block.complete) {
        waitForPlans(planning);
        continue;
      }
      if (block.barrier != null) {
        var ready = switch block.barrier {
          case Dwell(seconds):
            barrierElapsed += dt;
            barrierElapsed >= seconds;
          case WaitInput(channel, predicate, timeoutSeconds):
            var current = input(channel);
            var matches = current != null && switch predicate {
              case Equals(expected):
                switch [current, expected] {
                  case [Digital(a), Digital(b)]:
                    a == b;
                  case [Analog(a), Analog(b)]:
                    a == b;
                  case [Process(a, x), Process(b, y)]:
                    a == b && x == y;
                  case _:
                    false;
                };
            };
            if (!matches) {
              barrierElapsed += dt;
              if (timeoutSeconds != null && barrierElapsed
                >= timeoutSeconds) throw 'WaitInput "$channel" timed out after $timeoutSeconds seconds';
            }
            matches;
        };
        if (!ready) return;
      }
      if (blockIndex != 0) throw "Consumed program blocks were not retired";
      source.retireFirstBlock();
      completedBlockCount++;
      planIndex = 0;
      barrierElapsed = 0.0;
    }
    if ((switch (session.state) {
      case Running: true;
      default: false;
    })) {
      var next = source.nextPlanId;
      if (next != null) nextPlanId = next;
      programCompleted = true;
      session.completed();
      release();
    }
  }

  /** Waits for the worker to plan more; throws its failure. */
  function waitForPlans(planning:ProgramPlanner):Void {
    if (planning.isStopped() && !planning.poll()) {
      var problem = planning.failure;
      throw problem != null ? problem : "Program planning stopped before the program was planned";
    }
    planning.waitForMore();
    nextPlanId = planning.nextPlanId;
    var problem = planning.failure;
    if (problem != null) throw problem;
  }

  function hasPlan():Bool {
    var planning = planner;
    return planning != null
      && blockIndex < planning.blocks.blocks.length && planIndex < planning.blocks.blocks[blockIndex].plans.length;
  }
  function fail(message:String, stop:Bool):Void {
    if (stop && running && !session.isFaulted()) {
      try executor.abort() catch (error:Dynamic) {
        session.reject();
        message += ': ' + '$error';
      }
    }
    failure = message;
    programCompleted = false;
    pendingProgram = null;
    lastCommandedQ = null;
    if (session.isFaulted()) {
      pendingProgram = null;
      release();
      executor.clear();
    } else if ((switch (session.state) {
      case Idle: true;
      default: false;
    })) release();
  }
  /**
   * Between programs the runtime still records every output change, the controller's own writes
   * included, in a bounded log. Reading it each tick keeps those writes from overflowing the log
   * before the next program; a late event of the last program is kept for `firedEvents`.
   */
  function drainIdleEvents():Void {
    var batch = eventSource();
    for (event in batch.events) if (event.cause != RobotKitRuntimeConstants.RK_EVENT_CONTROLLER) events.push(event);
    if (batch.overflow) {
      failure = "Runtime process event overflow";
      programCompleted = false;
    }
  }

  function collectEvents():Void {
    var batch = eventSource();
    for (event in batch.events) events.push(event);
    if (batch.overflow) {
      if (running) fail("Runtime process event overflow", true);
      else {
        failure = "Runtime process event overflow";
        programCompleted = false;
      }
    }
  }
  function startDiagnostics(plan:ExecutionPlan):Void {
    var checked = plan.checked;
    if (checked != null) checks.add(checked);
    var carrying = slip;
    if (carrying != null) carrying.start(checked);
  }

  function release():Void {
    // Detach borrowed native arrays before the planner releases its plans.
    executor.clear();
    successorExecutor.clear();
    blockStreaming = false;
    successorQueued = false;
    starting = false;
    startupHeld = false;
    var work = restartWork;
    restartWork = null;
    if (work != null) work.plan.dispose();
    resumeRequested = false;
    operatorHeld = false;
    feedOverridePending = pathClock != null && speedOverride != 1.0;
    planningStarved = false;
    retirePlanning();
  }

  function retirePlanning():Void {
    var planning = planner;
    if (planning != null) {
      if (Int64.compare(planning.nextPlanId, nextPlanId) > 0) nextPlanId = planning.nextPlanId;
      var metrics = planning.planningMetrics();
      releasedPlanningSeconds += metrics.seconds;
      releasedNumericIkSolves += metrics.numericIkSolves;
      planning.dispose();
      retiringPlanners = [for (worker in retiringPlanners) if (!worker.isStopped()) worker];
      if (!planning.isStopped()) retiringPlanners.push(planning);
      planner = null;
    }
  }
}
