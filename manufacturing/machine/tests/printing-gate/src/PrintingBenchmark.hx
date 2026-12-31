import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cam.additive.PrinterProfile;
import materia.cam.additive.Slicer;
import materia.cam.additive.SlicerSettings;
import materia.cam.additive.TestParts;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.printer.PrinterFlavour;
import materia.cnc.printer.PrinterWriter;
import materia.machine.testing.CoreXyPrinterPreviewFixture;
import materia.machine.motion.transmission.SpurGear;
import materia.motion.robot.MotionSystemBlueprint;
import materia.motion.robot.ProgramBarrier;
import materia.motion.robot.ProgramBlocks;
import materia.motion.robot.ProgramSink;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.InputShaper;
import materia.project.SceneArtifact;
import materia.robot.device.DeviceBinding;
import materia.robot.model.SteadyLoads;
import materia.toolpath.motion.PrinterBinding;
import materia.toolpath.motion.ToolpathMotion;
import materia.toolpath.motion.ToolpathMotionBinding;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.printing.PrintingArtifact;
import materia.toolpath.printing.ScenePrinting.SceneArtifactShaper;
import std.Int64;

/** The CoreXY printer's three axes as the planner sees them. */
class PrinterAxes {
  /** Logical coordinates are machine metres; the shared job adapter maps the assembly's initial pose. */
  public final binding:ToolpathMotionBinding;
  public final blueprint:MotionSystemBlueprint;
  public final speed:Array<Float> = [];
  public final acceleration:Array<Float> = [];
  public final start:Array<Float>;
  public final printer:PrinterBinding;
  public final controller:CncController;
  /** The printer job's input shapers (machine data), whether or not this machine applies them. */
  public final shaping:Array<SceneArtifactShaper>;

  /** `shaped` opts into the printer's input shapers; otherwise motion is as the planner times it. */
  public function new(pressureAdvance:Float = 0.0, shaped:Bool = false) {
    final scene = SceneArtifact.decode(CoreXyPrinterPreviewFixture.printer());
    final job = PrintingArtifact.printing(scene.extensions);
    final definition = scene.assemblyDefinition;
    if (job == null
      || job.shaping == null || definition == null) {
      throw "the printer example states no shaped print job";
    }
    shaping = job.shaping;
    final physical = AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final placement = materia.cad.modeling.AssemblyState(definition, scene.assemblyState);
    final model = AssemblySimulationBridge.toRobotModel(definition, physical, scene.assemblyState).model;
    final planning = DeviceBinding.planningModel(model, job.controller.stepTickHz);
    final runtime = materia.robot.runtime.RobotRuntimeCompiler.compile(planning, materia.robot.profile.RobotProfile());
    final configured = materia.machine.process.printing.PrintingMotionBinding(job,
      {
        definition: definition,
        initialPositions: [for (id in job.axes) placement.joint(id)],
        metresPerUnit: physical.metresPerUnit,
        model: planning,
        runtime: runtime,
        fixedTimestepSeconds: 0.01,
        channels: materia.toolpath.motion.ToolpathChannels(""),
        steady: SteadyLoads()
      },
      pressureAdvance,
      shaped,
      benchmarkTiming());
    blueprint = configured.blueprint;
    for (axis in blueprint.axes) {
      speed.push(axis.maxVelocity);
      acceleration.push(axis.maxAcceleration);
    }
    printer = configured.printer;
    controller = configured.gcodeController();
    binding = configured.binding;
    ids = [for (joint in planning.joints) joint.id];
    this.planning = planning;
    start = stateAt(0.0, 0.0, 0.01);
  }

  public final planning:materia.robot.model.RobotModel;
  var ids:Array<String> = [];

  static function benchmarkTiming():Null<materia.motion.planner.PathTimingBackend> {
    return switch std.process.Environment.variable("PRINTING_BENCHMARK_TIMING") {
      case "affine":
        null;
      case null, "toppra":
        materia.motion.planner.ToppraPathTiming();
      case value:
        throw 'Unknown printing benchmark timing "$value"';
    };
  }

  /** Every joint's value with the nozzle at (x, y, z) of the bed's frame, each coupled joint where its leaders put it. */
  public function stateAt(x:Float, y:Float, z:Float):Array<Float> {
    final axes = binding.solver as? materia.motion.robot.AxisKinematics;
    if (axes == null)
      throw "Printing benchmark requires an AxisKinematics binding solver";
    final q = [for (_ in ids) 0.0];
    axes.x.writeLogicalPosition(q, x);
    axes.y.writeLogicalPosition(q, y);
    axes.z.writeLogicalPosition(q, z);
    axes.completeDerived(q, true);
    return q;
  }
}

typedef BenchmarkResult = {
  var failure:Null<String>;
  var planned:Float;
  var reference:Float;
  var cpuSeconds:Float;
  var elapsedSeconds:Float;
  /** UNIX timestamps delimit planning in external profiles, excluding slicing/setup. */
  var planningStartedEpoch:Float;
  var planningFinishedEpoch:Float;
  /** Seconds of motion planned per second of planning, over the whole print and over its worst 10 s. */
  var overall:Float;
  var worstWindow:Float;
  var sections:Int;
  var segments:Int;
}

/** Notes when each plan arrived and how long it runs, then releases it; barriers and notes go to a `ProgramBlocks`. */
class TimedSink implements ProgramSink {
  public final blocks:ProgramBlocks = ProgramBlocks();
  /** Seconds of processor time (not wall time: other work on the machine does not count) planning spent on each plan, and the seconds that plan takes to run. */
  public final wall:Array<Float> = [];
  public final run:Array<Float> = [];
  var last:Float = std.time.Clock.processCpuTime();
  final trace:Bool = std.process.Environment.variable("PRINTING_BENCHMARK_TRACE") != null;
  final traceChecks:Bool = std.process.Environment.variable("PRINTING_BENCHMARK_CHECK_TRACE") == "1";
  final tracePolynomialDistance:Float;
  /** The largest garbage-collected heap seen as plans arrived, bytes. */
  public var peakHeap:Float = 0.0;
  /** Polynomial segments in all the plans: what the robot's queue and the device's link have to carry. */
  public var segments:Int = 0;
  public final checks = materia.motion.robot.PlanCheckSummary();
  public final findingSubjects:Map<String, Int> = Map();
  public final findingRatios:Map<String, Float> = Map();
  /** How many segments are shorter than 0.1, 0.5, 1, 2 and 4 ms. */
  public final shorter:Array<Int> = [0, 0, 0, 0, 0];

  public function new() {
    final value = std.process.Environment.variable("PRINTING_BENCHMARK_CHECK_POLYNOMIAL_DISTANCE");
    tracePolynomialDistance = value == null ? -1.0 : Float.parse(value.trim()).unwrapOr(Float.NaN);
    if (value != null && (!Math.isFinite(tracePolynomialDistance)
      || tracePolynomialDistance < 0.0)) {
      throw "Invalid diagnostic polynomial distance";
    }
  }

  public function reset():Void last = std.time.Clock.processCpuTime();

  public function plan(plan:ExecutionPlan, opIndex:Int, length:Float, distances:Array<Float>, times:Array<Float>):Void {
    final now = std.time.Clock.processCpuTime();
    wall.push(now - last);
    if (trace)
      println('TRACE plan ${run.length} op $opIndex: ${Math.round(plan.durationSeconds * 1000)} ms of motion, path ${Math.fround(length * 1e5) / 100} mm, planned in ${Math.round((now - last) * 1000)} ms');
    last = now;
    run.push(plan.durationSeconds);
    final checked = plan.checked;
    if (checked != null) {
      checks.add(checked);
      // A whole print may lower to one source op. Preserve the progress map,
      // rather than treating its op index as a location within that path.
      if (traceChecks) {
        println("PRINTING_PLAN_CHECK_TRACE " + materia.project.CanonicalJson.write({
          planIndex: run.length - 1,
          opIndex: opIndex,
          durationSeconds: plan.durationSeconds,
          pathLength: length,
          distances: distances,
          times: times,
          polynomials: (tracePolynomialDistance >= 0.0
            && distances.length > 0 && distances[0] <= tracePolynomialDistance) ? [for (segment in plan.segments()) {
              startNs: Int64.toStr(segment.timeFromStartNs),
              durationNs: Int64.toStr(segment.durationNs), coefficients: segment.coefficients
            }] : null,
          findings: [for (finding in checked.diagnostics) {
            kind: '${finding.kind}', subject: finding.subject, axis: finding.axis,
            timeSeconds: finding.timeSeconds, value: finding.value, limit: finding.limit, samples: finding.samples
          }]
        }));
      }
      for (finding in checked.diagnostics) {
        final key = materia.project.CanonicalJson.write(['${finding.kind}', finding.subject, finding.axis]);
        final count = findingSubjects.get(key);
        final ratio = findingRatios.get(key);
        findingSubjects.set(key, (count ?? 0) + 1);
        findingRatios.set(key, Math.max(ratio ?? 0.0, finding.ratio()));
      }
    }
    final durations = plan.segmentDurations();
    if (std.process.Environment.variable("PRINTING_BENCHMARK_TIMING_BITS") == "1") {
      var durationNs = Int64.ofInt(0);
      for (index in 0...durations.length()) durationNs += durations.get(index);
      // Exact evidence for matched native-provider runs, without decimal rounding.
      println("PRINTING_PLAN_TIME " + materia.project.CanonicalJson.write({
        op: opIndex,
        nanoseconds: Int64.toStr(durationNs),
        seconds: plan.durationSeconds
      }));
    }
    segments += durations.length();
    for (index in 0...durations.length()) {
      final nanoseconds = Int64.toFloat(durations.get(index));
      for (bin in 0...5) {
        if (nanoseconds < [100000, 500000, 1000000, 2000000, 4000000][bin]) shorter[bin]++;
      }
    }
    peakHeap = Math.max(peakHeap, std.memory.Collector.heapBytes().toFloat());
    // A plan is measured and let go, as an executor does once it has run it: a long print's plans do not fit in memory together.
    plan.dispose();
  }

  public function barrier(barrier:ProgramBarrier):Void blocks.barrier(barrier);
  public function note(text:String):Void blocks.note(text);
  public function finish(nextPlanId:Int64):Void blocks.finish(nextPlanId);
}

/** Scalar-only consumer for bounded-memory stream acceptance. */
class StreamClockSink implements ProgramSink {
  public var nanoseconds:Int64 = Int64.ofInt(0);
  public var plans:Int = 0;
  public var peakHeap:Float = 0;
  public var notes:Int = 0;
  public function new() {}
  public function plan(plan:ExecutionPlan, opIndex:Int, length:Float, distances:Array<Float>, times:Array<Float>):Void {
    final starts = plan.segmentStarts();
    final durations = plan.segmentDurations();
    final last = durations.length() - 1;
    nanoseconds = Int64.add(nanoseconds, Int64.add(starts.get(last), durations.get(last)));
    plans++;
    peakHeap = Math.max(peakHeap, std.memory.Collector.heapBytes().toFloat());
    plan.dispose();
  }
  public function barrier(barrier:ProgramBarrier):Void {}
  public function note(text:String):Void {
    notes++;
    println("STREAM_NOTE " + text);
  }
  public function finish(nextPlanId:Int64):Void {}
}

/**
 * Planning benchmark: a sliced job through lowering and the program compiler, planning only (no simulation, no plan
 * check), on the printer's axes. Prints moves, planned time, planning wall time and real-time ratio (overall and for
 * the worst 10 s of print time), peak memory, exact stops by reason and timing sections, next to the lower bound of a
 * look-ahead planner with Marlin's junction deviation at the same accelerations.
 *
 * Run with no arguments it is the gate. `PRINTING_BENCHMARK_ONLY` names a load instead: `gear`, `cube`, `gcode` (a tower
 * through G-code and back), `shaping` (the input-shaping checks alone), `tab` or `cubes` (the planned time and
 * segment counts of the small tab or the calibration cube, plain and shaped) or `all`.
 */
class PrintingBenchmark {

  /** The planning-only view of a print: its moves, without heaters, fans, filament and markers. */
  static function motionOnly(program:ToolpathProgram):ToolpathProgram {
    // `PRINTING_BENCHMARK_LAYERS=n` plans only the first n layers, for profiling.
    final limit = std.process.Environment.variable("PRINTING_BENCHMARK_LAYERS");
    final layers = limit == null ? -1 : Int.parse(limit.trim()).unwrapOr(-1);
    var seen = 0;
    final ops:Array<ToolpathOp> = [];
    for (op in program.ops) {
      switch op {
        case Move(_, _, _, _, _), MachineMove(_, _, _, _, _), SetSetup(_, _):
          ops.push(op);
        case Layer(_, _, _):
          if (layers >= 0 && ++seen > layers) break;
        case _:
      }
    }
    return ToolpathProgram(ops, program.tools, program.setups);
  }

  /** What a load came to: the numbers `report` prints. */
  static function report(name:String,
      machine:PrinterAxes, program:ToolpathProgram, sliceSeconds:Float):BenchmarkResult {
    final moves = motionOnly(program);
    final moveCount = moves.ops.length;
    final estimate = PrintTimeEstimate.estimate(moves, machine.speed, machine.acceleration);
    final loweringBegan = std.time.Clock.unixTime();
    final lowered = ToolpathMotion.lower(moves, machine.binding.machine);
    final loweringSeconds = std.time.Clock.unixTime() - loweringBegan;
    final motion = lowered.program;
    if (motion == null) throw '$name has no motion';
    final sink = TimedSink();
    if (std.process.Environment.variable("PRINTING_BENCHMARK_CHECK_TRACE") == "1") {
      final checker = machine.binding.compiler.planCheck;
      if (checker != null) {
        final ids = [for (joint in machine.blueprint.model.joints) joint.id];
        final loads = materia.robot.model.DriveLoads.of(machine.blueprint.model, checker.options.steady, ids);
        println("PRINTING_CHECK_MODEL " + materia.project.CanonicalJson.write({
          jointIds: ids,
          axes: [for (load in loads) {
            axis: load.axis, mass: load.mass, friction: load.friction, gravityForce: load.gravityForce,
            gravityWorstCase: load.gravityWorstCase, backlash: load.backlash, stiffness: load.stiffness
          }],
          compliance: loads.length > 0 && loads[0].elastic != null ? loads[0].elastic.compliance : [],
          cuttingForce: checker.options.cuttingForce,
          cuttingFeedLimit: checker.options.cuttingFeedLimit,
          resistingEfforts: [for (id => effort in checker.options.resistingEfforts) {
            axis: id, effort: effort
          }]
        }));
      }
    }
    final heapBefore = std.memory.Collector.heapBytes().toFloat();
    final allocatedBefore = std.memory.Collector.allocatedBytes().toFloat();
    final planCensus = std.process.Environment.variable("PRINTING_BENCHMARK_PLAN_CENSUS");
    if (planCensus != null) std.memory.Collector.startCensus(4096);
    final compileBegan = std.time.Clock.processCpuTime();
    final compileBeganWall = std.time.Clock.unixTime();
    sink.reset();
    var failure:Null<String> = null;
    final budgetsBefore = machine.binding.compiler.mergeBudgetRefusals;
    final compilation = machine.binding.compiler.begin(motion, machine.start, Int64.ofInt(1), 0, sink);
    try {
      while (compilation.step()) {}
    } catch (error:Exception) {
      failure = '$error';
      compilation.dispose();
    }
    final compileSeconds = std.time.Clock.processCpuTime() - compileBegan;
    final compileElapsed = std.time.Clock.unixTime() - compileBeganWall;
    if (planCensus != null) {
      std.memory.Collector.stopCensus();
      std.memory.Collector.writeCensus(planCensus);
    }
    final unproved = machine.binding.compiler.mergeBudgetRefusals - budgetsBefore;
    if (unproved > 0 && failure == null) failure = '$unproved sections have no proven remaining merge budget';
    var planned = 0.0;
    for (seconds in sink.run) planned += seconds;
    // The worst stretch of 10 s of print time: the plans in it, and what they cost to plan.
    var worstRatio = Math.POSITIVE_INFINITY;
    var worstAt = 0.0;
    final cumulativeRun = [0.0];
    final cumulativeWall = [0.0];
    for (i in 0...sink.run.length) {
      cumulativeRun.push(cumulativeRun[i] + sink.run[i]);
      cumulativeWall.push(cumulativeWall[i] + sink.wall[i]);
    }
    final window = 10.0;
    if (planned >= window) {
      var first = 0;
      for (last in 1...cumulativeRun.length) {
        while (cumulativeRun[last] - cumulativeRun[first + 1] >= window) first++;
        final span = cumulativeRun[last] - cumulativeRun[first];
        if (span < window) continue;
        final cost = cumulativeWall[last] - cumulativeWall[first];
        final ratio = span / Math.max(cost, 1e-9);
        if (ratio < worstRatio) {
          worstRatio = ratio;
          worstAt = cumulativeRun[first];
        }
      }
    }
    final stops = [for (reason in lowered.stops.keys()) '$reason ${lowered.stops.get(reason)}'];
    std.Comparison.sort(stops);
    final notes = sink.blocks.notes.length;
    println('printing benchmark: $name');
    println('  slicing: ${Math.round(sliceSeconds * 1000)} ms; $moveCount moves, ${estimate.segments} segments for the estimate');
    println('  lowering: ${Math.round(loweringSeconds * 1000)} ms to ${motion.ops.length} path ops');
    if (failure != null)
      println('  PLANNING FAILED after ${sink.run.length} plans (${planned.roundTo(1)} s planned): $failure');
    println('  planned: ${planned.roundTo(1)} s in ${sink.run.length} timing sections (plans); estimate lower bound ${estimate.seconds.roundTo(1)} s, '
      + 'planned is ${Math.fround((planned / estimate.seconds - 1.0) * 1000) / 10} % above it');
    println('  planning: ${compileSeconds.roundTo(2)} s of processor time, ${(planned / compileSeconds).roundTo(2)}x real time overall'
      + (worstRatio < Math.POSITIVE_INFINITY
      ? ', worst 10 s window ${worstRatio.roundTo(2)}x (from print time ${worstAt.roundTo(1)} s)'
      : ', print shorter than 10 s'));
    println('  planning elapsed: ${compileElapsed.roundTo(3)} s');
    println('  exact stops by reason: ${stops.length == 0 ? "none" : stops.join(", ")}; $notes planner notes');
    println('  memory: managed heap peak ${Math.round(sink.peakHeap / 1048576)} MB (${Math.round(heapBefore / 1048576)} MB before planning), '
      + '${Math.round((std.memory.Collector.allocatedBytes().toFloat() - allocatedBefore) / 1048576)} MB allocated while planning');
    final checker = machine.binding.compiler.planCheck;
    if (checker != null) {
      check(sink.checks.plans == sink.run.length, "The drive audit checks every emitted plan");
      final audit = sink.checks;
      final subjects = [for (key in sink.findingSubjects.keys()) key];
      std.Comparison.sort(subjects);
      println("PRINTING_PLAN_CHECKS " + materia.project.CanonicalJson.write({
        plans: audit.plans,
        flagged: audit.flagged,
        sampleStepSeconds: checker.options.sampleStep,
        tolerance: checker.options.tolerance,
        torqueMargin: checker.options.margin,
        findings: audit.findings,
        worstTorqueRatio: audit.worstTorqueRatio,
        worstMotor: audit.worstMotor,
        worstDeviation: audit.worstDeviation,
        worstAxis: audit.worstAxis,
        bySubject: [for (key in subjects) {
          identity: materia.cad.parametric.DocumentCodec.parseJson(key), findings: sink.findingSubjects.get(key),
          worstRatio: sink.findingRatios.get(key)
        }],
        byKind: [for (kind in [
          materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.StepperStall,
          materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.ServoPeakTorque,
          materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.ServoRatedTorque,
          materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.Accuracy,
          materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.GearSpeed
        ]) {
          kind: kind, findings: audit.count(kind)
        }]
      }));
    }
    sink.blocks.dispose();
    return {
      failure: failure,
      planned: planned,
      reference: estimate.seconds,
      cpuSeconds: compileSeconds,
      elapsedSeconds: compileElapsed,
      planningStartedEpoch: compileBeganWall,
      planningFinishedEpoch: compileBeganWall + compileElapsed,
      overall: planned / Math.max(compileSeconds, 1e-9),
      worstWindow: worstRatio,
      sections: sink.run.length,
      segments: sink.segments
    };
  }

  /**
   * AM5's gate on a thin gear (module 1.5, 40 teeth, 1.2 mm: six layers, 61 mm across, involute teeth that slice to
   * short segments): planning at least twice as fast as the print over the whole job and over its worst 10 s, a planned
   * time no more than 15 % above the look-ahead reference, and no planning failure (the compiler rejects any plan that
   * breaks a limit or strays from the path's tolerance).
   */
  static function gate(machine:PrinterAxes, settings:SlicerSettings, profile:PrinterProfile):Void {
    setupChecks(machine);
    motorChecks(machine);
    shapingChecks(machine, settings, profile);
    extruderChecks(machine, settings, profile);
    // Pressure advance runs the extruder 40 ms ahead of the flow: the same filament in the end, and every plan still within its limits.
    extruderChecks(PrinterAxes(0.04), settings, profile);
    final part = SpurGear(1.5, 40, 1.2).geometry();
    final sliced = Slicer.slice(part, settings, profile, "gear");
    part.close();
    final result = report("gate gear (module 1.5, 40 teeth, 1.2 mm)", machine, sliced.program, sliced.report.seconds);
    final failures:Array<String> = [];
    if (result.failure != null) failures.push("planning failed: " + result.failure);
    if (result.overall < 2.0) failures.push('planning is ${result.overall}x real time overall, below 2x');
    if (result.worstWindow
      < 2.0) {
      failures.push('planning is ${result.worstWindow}x real time over its worst 10 s, below 2x');
    }
    if (result.planned > 1.15 * result.reference)
      failures.push('planned ${result.planned} s is more than 15 % above the reference ${result.reference} s');
    // A long smooth path is timed in windows that carry their boundary speeds; lowering those speeds costs time, and
    // lowering them to zero rests the machine where the path was cut. The gate's windows keep their first speeds.
    final timing = machine.binding.compiler.timing as? materia.motion.planner.ToppraPathTiming;
    if (timing != null) {
      println('  windows: ${timing.windowedPaths} paths timed in windows, boundary speeds lowered ${timing.boundaryLowerings} times');
      if (timing.boundaryLowerings
        > 0) {
        failures.push('window boundary speeds were lowered ${timing.boundaryLowerings} times');
      }
    }
    println(failures.length == 0 ? "PRINTING GATE PASSED" : "PRINTING GATE FAILED: " + failures.join("; "));
    if (failures.length > 0) std.process.Environment.exit(1);
  }

  /** Filtering a job for timing must retain its selected work-coordinate frame. */
  static function setupChecks(machine:PrinterAxes):Void {
    final tag = materia.toolpath.path.Provenance(1, 1, 0);
    final source = ToolpathProgram([
      ToolpathOp.SetSetup("offset", tag),
      ToolpathOp.Move(Cut,
        materia.toolpath.geometry.PathGeometry.Line(materia.spatial.Vec3(0.01, 0.01, 0.01),
        materia.spatial.Vec3(0.02, 0.01, 0.01)),
        0.02,
        0,
        tag)
    ],
      materia.toolpath.tool.ToolLibrary(),
      [
        materia.toolpath.setup.Setup("1", materia.spatial.Vec3(0, 0, 0)),
        materia.toolpath.setup.Setup("offset", materia.spatial.Vec3(0.1, 0.1, 0))
      ]);
    final lowered = ToolpathMotion.lower(motionOnly(source), machine.binding.machine);
    final motion = lowered.program;
    if (motion == null) throw "Offset setup did not lower";
    var end = machine.stateAt(0.11, 0.11, 0.01);
    final compiled = machine.binding.compiler.compile(motion, end, Int64.ofInt(1));
    for (block in compiled.blocks) {
      for (plan in block.plans) end = plan.evaluate(plan.durationSeconds).positions;
    }
    final pose = machine.binding.solver.forward(end);
    compiled.dispose();
    check(Math.abs(pose.x - 0.12) < 1e-9 && Math.abs(pose.y - 0.11) < 1e-9 && Math.abs(pose.z - 0.01) < 1e-9,
      "Timing-only job lost its selected work offset");
    println("setups: timing-only job preserves its work-coordinate selection");
  }

  static function motorChecks(machine:PrinterAxes):Void {
    final model = machine.blueprint.model;
    final ids = [for (joint in model.joints) joint.id];
    final options = materia.motion.robot.PlanCheck.PlanCheckOptions();
    machine.binding.compiler.planCheck = materia.motion.robot.PlanCheck(model, ids, options);
    final motors = ["pulleyA-turn", "pulleyB-turn"];
    final rates = [for (id in motors) model.coupledLimits(id, null, true).requireVelocity()];
    final origin = materia.spatial.Vec3(0, 0, 0);
    final report:Array<String> = [];
    final seconds = Map<String, Float>();
    for (move in [
      {name: "x", dx: 1.0, dy: 0.0},
      {name: "y", dx: 0.0, dy: 1.0},
      {name: "45", dx: 1.0, dy: 1.0},
      {name: "135", dx: -1.0, dy: 1.0}
    ]) {
      final length = Math.sqrt(move.dx * move.dx + move.dy * move.dy);
      final from = materia.spatial.Vec3(0.11 - 0.05 * move.dx / length, 0.11 - 0.05 * move.dy / length, 0.01);
      final to = materia.spatial.Vec3(0.11 + 0.05 * move.dx / length, 0.11 + 0.05 * move.dy / length, 0.01);
      final program = ToolpathProgram([ToolpathOp.Move(Cut,
        materia.toolpath.geometry.PathGeometry.Line(from, to),
        1.0,
        0.0001,
        materia.toolpath.path.Provenance(1, 1, 0))],
        materia.toolpath.tool.ToolLibrary(),
        [materia.toolpath.setup.Setup("1", origin)]);
      final lowered = ToolpathMotion.lower(program, machine.binding.machine);
      final motion = lowered.program;
      if (motion == null) throw "the diagonal move lowers to nothing";
      // From where the previous move left the machine: at the start of this one.
      final start = machine.stateAt(from.x, from.y, 0.01);
      final compiled = machine.binding.compiler.compile(motion, start, Int64.ofInt(1));
      final peak = [0.0, 0.0];
      var worstTorque = 0.0;
      var findings = 0;
      var duration = 0.0;
      for (block in compiled.blocks) {
        for (plan in block.plans) {
          duration += plan.durationSeconds;
          final steps = Math.ceil(plan.durationSeconds / 0.001);
          for (step in 0...steps + 1) {
            final state = plan.evaluate(Math.min(plan.durationSeconds, step * 0.001));
            for (i in 0...2) peak[i] = Math.max(peak[i], Math.abs(state.velocities[ids.indexOf(motors[i])]));
          }
          final checked = plan.checked;
          if (checked != null) {
            worstTorque = Math.max(worstTorque, checked.worstTorqueRatio);
            for (finding in checked.diagnostics) {
              if (finding.kind
                != materia.motion.trajectory.PlanDiagnostic.PlanDiagnosticKind.Accuracy) {
                findings++;
                report.push('${move.name}: ${finding.describe(0)}');
              }
            }
          }
        }
      }
      for (i in 0...2) {
        check(peak[i] <= rates[i] * 1.001,
          '${move.name}: ${motors[i]} turns ${peak[i]} rad/s, its limit is ${rates[i]}');
      }
      check(findings == 0, '${move.name}: the plan check finds ${report.join("; ")}');
      seconds.set(move.name, duration);
      println('motors: ${move.name} move ${Math.round(duration * 1000)} ms, motors at most ${Math.round(peak[0])} and ${Math.round(peak[1])} rad/s of ${Math.round(rates[0])}, worst torque ${Math.round(worstTorque * 100)} %');
      compiled.dispose();
    }
    machine.binding.compiler.planCheck = null;
  }

  /**
   * What an axis rings at: the mass it moves on the stiffness of its belts, from the drive model, as a frequency (Hz).
   */
  static function resonance(machine:PrinterAxes, axis:String):{mass:Float, stiffness:Float, frequency:Float} {
    final load = materia.robot.model.DriveLoads.forAxis(machine.planning, axis, SteadyLoads());
    if (load == null || !(load.stiffness > 0.0)
      || !(load.mass > 0.0)) {
      throw 'axis $axis has no belt stiffness and mass to resonate with';
    }
    return {
      mass: load.mass,
      stiffness: load.stiffness,
      frequency: Math.sqrt(load.stiffness / load.mass) / (2.0 * Math.PI)
    };
  }

  /**
   * How far a mass on a spring and damper is left shaking when a plan drives its far end: the carriage (`mass`) hangs on
   * its belts (`stiffness`, `damping` ratio) from the axis position the plan commands, and the answer is the largest
   * distance from the final commanded position over the quarter second after the plan ends.
   */
  static function residualVibration(plan:ExecutionPlan, joint:Int, mass:Float, stiffness:Float, damping:Float):Float {
    final omega = Math.sqrt(stiffness / mass);
    final drag = 2.0 * damping * omega;
    final end = plan.durationSeconds;
    final target = plan.evaluate(end).positions[joint];
    var x = plan.evaluate(0.0).positions[joint];
    var v = 0.0;
    var peak = 0.0;
    final dt = 20e-6;
    final steps = Math.ceil((end + 0.25) / dt);
    for (step in 0...steps) {
      final t = (step + 0.5) * dt;
      final u = plan.evaluate(Math.min(t, end)).positions[joint];
      // Semi-implicit Euler: the velocity first, then the position with the new velocity.
      v += (omega * omega * (u - x) - drag * v) * dt;
      x += v * dt;
      if (t + 0.5 * dt >= end) peak = Math.max(peak, Math.abs(x - target));
    }
    return peak;
  }

  /**
   * Input shaping (AM12): the printer's shapers state the resonance of each belt axis, which must be what the drive model
   * gives (the mass an axis moves on the stiffness of its belts); a 50 mm move that would ring the carriage leaves at
   * least five times less vibration when it is shaped, at the design frequency and ten percent either side of it; the shaped
   * plan is the unshaped one lagging by the shaper's mean delay and ending its tail later, and never faster or harder than the
   * unshaped; measure the original five-percent cube overhead target as an open follow-up.
   */
  static function shapingChecks(machine:PrinterAxes, settings:SlicerSettings, profile:PrinterProfile):Void {
    final shaped = PrinterAxes(0.0, true);
    final origin = materia.spatial.Vec3(0, 0, 0);
    final ids = [for (joint in machine.planning.joints) joint.id];
    final resonances = Map<String, {mass:Float, stiffness:Float, frequency:Float}>();
    final tails = Map<String, Float>();
    for (data in machine.shaping) {
      final found = resonance(machine, data.axis);
      resonances.set(data.axis, found);
      final ratio = data.frequency / found.frequency;
      check(Math.abs(ratio - 1.0) < 0.1,
        'the ${data.axis} shaper says ${data.frequency} Hz, the model gives ${found.frequency} Hz (${found.mass} kg on ${found.stiffness} N/m)');
      final upper =
        [for (load in materia.robot.model.DriveLoads.stiffest(machine.planning, null, [data.axis])) load][0];
      final upperHz = Math.sqrt(upper.stiffness / upper.mass) / (2 * Math.PI);
      final shaper = InputShaper.named(data.kind, data.frequency, data.damping);
      check(Math.abs(data.frequency / upperHz - 1.0) < 0.1, "fixed tuning covers the stiffest travel pose too");
      check(shaper.impulses.residualBound(0.9 * found.frequency, 1.1 * upperHz, data.damping) <= 0.2,
        "fixed tuning covers the continuous resonance band and uncertainty");
      tails.set(data.axis, shaper.impulses.tail());
    }
    final report:Array<String> = [];
    for (move in [{name: "x", dx: 1.0, dy: 0.0}, {name: "y", dx: 0.0, dy: 1.0}, {name: "45", dx: 1.0, dy: 1.0}]) {
      final length = Math.sqrt(move.dx * move.dx + move.dy * move.dy);
      final from = materia.spatial.Vec3(0.11 - 0.025 * move.dx / length,
        0.11 - 0.025 * move.dy / length, 0.01);
      final to = materia.spatial.Vec3(0.11 + 0.025 * move.dx / length, 0.11 + 0.025 * move.dy / length, 0.01);
      function plans(axes:PrinterAxes):ExecutionPlan {
        final program = ToolpathProgram([ToolpathOp.Move(Cut,
          materia.toolpath.geometry.PathGeometry.Line(from, to),
          1.0,
          0.0001,
          materia.toolpath.path.Provenance(1, 1, 0))],
          materia.toolpath.tool.ToolLibrary(),
          [materia.toolpath.setup.Setup("1", origin)]);
        final lowered = ToolpathMotion.lower(program, axes.binding.machine);
        if (lowered.program == null) throw "the step move lowers to nothing";
        final compiled = axes.binding.compiler.compile(lowered.program,
          axes.stateAt(from.x, from.y, 0.01),
          Int64.ofInt(1));
        final found:Array<ExecutionPlan> = [];
        for (block in compiled.blocks) {
          for (plan in block.plans) found.push(plan);
        }
        if (found.length != 1) throw 'the ${move.name} step move plans as ${found.length} plans, not one';
        return found[0];
      }
      final plain = plans(machine);
      final cut = plans(shaped);
      var line =
        '${move.name}: ${Math.round(plain.durationSeconds * 1000)} ms plain (${plain.segmentDurations().length()} segments), ${Math.round(cut.durationSeconds * 1000)} ms shaped (${cut.segmentDurations().length()} segments)';
      var longest = 0.0;
      for (data in machine.shaping) {
        // A constant axis contributes no delayed motion. Only participating axes
        // set the coordinated shaper delay and the terminal tail of this line.
        if ((data.axis == "x" && move.dx == 0.0) || (data.axis == "y" && move.dy == 0.0)) continue;
        final tail = tails.get(data.axis);
        if (tail != null) longest = Math.max(longest, tail);
      }
      check(Math.abs(cut.durationSeconds - plain.durationSeconds - longest) < 0.003,
        '${move.name}: the shaped plan runs ${cut.durationSeconds - plain.durationSeconds} s longer, the shaper tail is $longest s');
      // Shaping blends delayed copies of the plan's motion, so it keeps the axes within the limits the plan was timed for
      // (exactly, as `testShapedTrajectoryIsTheWeightedSumOfDelays` shows; the plan's merged segments follow within a tenth of a percent).
      for (step in 0...Math.ceil(cut.durationSeconds / 0.0005) + 1) {
        final state = cut.evaluate(Math.min(cut.durationSeconds, step * 0.0005));
        for (i in 0...2) {
          final id = i == 0 ? "x" : "y";
          check(Math.abs(state.velocities[ids.indexOf(id)]) <= machine.speed[i] * 1.001,
            '${move.name}: shaping raised $id velocity to ${state.velocities[ids.indexOf(id)]} over ${machine.speed[i]}');
          check(Math.abs(state.accelerations[ids.indexOf(id)]) <= machine.acceleration[i] * 1.001,
            '${move.name}: shaping raised $id acceleration to ${state.accelerations[ids.indexOf(id)]} over ${machine.acceleration[i]}');
        }
      }
      // What the carriage is left shaking with, each axis on its own resonance and at 10 % off it.
      for (data in machine.shaping) {
        final found = resonances.get(data.axis);
        if (found == null) throw 'no resonance for ${data.axis}';
        final joint = ids.indexOf(data.axis);
        final moved = Math.abs(plain.evaluate(plain.durationSeconds).positions[joint]
          - plain.evaluate(0.0).positions[joint]);
        if (moved < 1e-4) continue;
        for (error in [0.0, -0.1, 0.1]) {
          final stiffness = found.stiffness * (1.0 + error) * (1.0 + error);
          final before = residualVibration(plain, joint, found.mass, stiffness, data.damping);
          final after = residualVibration(cut, joint, found.mass, stiffness, data.damping);
          check(before > 1e-6,
            '${move.name}: the unshaped move does not excite the ${data.axis} resonance (${before} m)');
          check(after * 5.0 <= before,
            '${move.name}: ${data.axis} resonance ${Math.round(error * 100)} % off: residual ${after * 1e6} um shaped, ${before * 1e6} um plain, under 5x');
          if (error == 0.0) {
            line +=
              '; ${data.axis} rings ${Math.round(before * 1e6)} -> ${Math.round(after * 1e6)} um (${(before / Math.max(after, 1e-12)).roundTo(1)}x)';
          }
        }
      }
      report.push(line);
      plain.dispose();
      cut.dispose();
    }
    check(machine.binding.compiler.mergeRefusals == 0 && shaped.binding.compiler.mergeRefusals == 0,
      'the step moves keep their merged form: ${machine.binding.compiler.lastMergeRefusal} ${shaped.binding.compiler.lastMergeRefusal}');
    for (line in report) println('shaping: $line');
    for (data in machine.shaping) {
      final found = resonances.get(data.axis);
      if (found == null) throw 'no resonance for ${data.axis}';
      println('shaping: ${data.axis} ${data.kind} at ${data.frequency} Hz, damping ${data.damping}; the model gives ${found.frequency.roundTo(1)} Hz '
        + '(${found.mass.roundTo(3)} kg on ${Math.round(found.stiffness)} N/m)');
    }
    // A job pays the tail at every stop: the calibration cube's planned time with and without shaping.
    final part = TestParts.calibrationCube();
    final sliced = Slicer.slice(part, settings, profile, "cube");
    part.close();
    final plainResult = report0("cube without shaping", machine, sliced.program);
    final shapedResult = report0("cube shaped", shaped, sliced.program);
    check(plainResult.failure == null, "the plain cube plans: " + plainResult.failure);
    check(shapedResult.failure == null, "the shaped cube plans: " + shapedResult.failure);
    final growth = shapedResult.planned / plainResult.planned - 1.0;
    println('shaping: the cube plans in ${plainResult.planned.roundTo(1)} s plain and ${shapedResult.planned.roundTo(1)} s shaped in ${shapedResult.sections} sections (${Math.fround(growth * 1000) / 10} % longer); '
      + 'segments: ${plainResult.segments} plain (${Math.round(plainResult.segments / plainResult.planned)} a second), ${shapedResult.segments} shaped (${Math.round(shapedResult.segments / shapedResult.planned)} a second)');
    // Printer input shaping remains opt-in and off by default. The
    // 5% overhead target remains a measured follow-up; motion,
    // resonance, and complete plan admission checks above remain required.
    println("PRINTING_SHAPING_MEASUREMENT " + materia.project.CanonicalJson.write({
      plainSeconds: plainResult.planned,
      shapedSeconds: shapedResult.planned,
      addedPercent: growth * 100,
      targetPercent: 5.0,
      targetMet: growth < 0.05,
      enabledByDefault: false
    }));
  }

  /** `report` without the printing: only the planned time. */
  static function report0(name:String, machine:PrinterAxes, program:ToolpathProgram):BenchmarkResult {
    final moves = motionOnly(program);
    // The authored moves the slicer emitted that are shorter than 0.1, 0.25 and 0.5 mm: each costs its corners their arcs.
    final authored = [0, 0, 0];
    for (op in moves.ops) {
      switch op {
        case Move(_, geometry, _, _, _), MachineMove(_, geometry, _, _, _):
          final length = materia.toolpath.geometry.GeometryTools.length(geometry);
          for (bin in 0...3) {
            if (length < [0.0001, 0.00025, 0.0005][bin]) authored[bin]++;
          }
        case _:
      }
    }
    println('  $name: authored moves shorter than 0.1 / 0.25 / 0.5 mm: ${authored.join(" / ")} of ${moves.ops.length}');
    final lowered = ToolpathMotion.lower(moves, machine.binding.machine);
    final motion = lowered.program;
    if (motion == null) throw '$name has no motion';
    final sink = TimedSink();
    sink.reset();
    var failure:Null<String> = null;
    final planCensus = std.process.Environment.variable("PRINTING_BENCHMARK_PLAN_CENSUS");
    if (planCensus != null) std.memory.Collector.startCensus(4096);
    final cpuBegan = std.time.Clock.processCpuTime();
    final elapsedBegan = std.time.Clock.unixTime();
    final compilation = machine.binding.compiler.begin(motion, machine.start, Int64.ofInt(1), 0, sink);
    try {
      while (compilation.step()) {}
    } catch (error:Exception) {
      failure = '$error';
      compilation.dispose();
    }
    final cpuSeconds = std.time.Clock.processCpuTime() - cpuBegan;
    final elapsedSeconds = std.time.Clock.unixTime() - elapsedBegan;
    if (planCensus != null) {
      std.memory.Collector.stopCensus();
      std.memory.Collector.writeCensus(planCensus);
    }
    var planned = 0.0;
    for (seconds in sink.run) planned += seconds;
    sink.blocks.dispose();
    if (failure != null) println('  $name: PLANNING FAILED after ${sink.run.length} plans, $planned s: $failure');
    println('  $name: planning ${elapsedSeconds.roundTo(3)} s elapsed, ${cpuSeconds.roundTo(3)} s processor time');
    println('  $name: segments shorter than 0.1 / 0.5 / 1 / 2 / 4 ms: ${sink.shorter.join(" / ")} of ${sink.segments}');
    return {
      failure: failure,
      planned: planned,
      reference: 0.0,
      cpuSeconds: cpuSeconds,
      elapsedSeconds: elapsedSeconds,
      planningStartedEpoch: elapsedBegan,
      planningFinishedEpoch: elapsedBegan + elapsedSeconds,
      overall: 0.0,
      worstWindow: 0.0,
      sections: sink.run.length,
      segments: sink.segments
    };
  }

  /**
   * A whole sliced job through lowering and the compiler with the extruder joint: the heater barriers lower to a
   * target and a wait, the retractions to extruder-only moves, and the filament the extruder joint takes over the whole
   * plan is what the program lays (its beads and its retractions) to within 0.2 %.
   */
  static function extruderChecks(machine:PrinterAxes, settings:SlicerSettings, profile:PrinterProfile):Void {
    final part = TestParts.smallTab();
    final sliced = Slicer.slice(part, settings, profile, "tab");
    part.close();
    final program = sliced.program;
    final lowered = ToolpathMotion.lower(program, machine.binding.machine);
    final motion = lowered.program;
    if (motion == null) throw "the tab lowers to nothing";
    var targets = 0;
    var waits = 0;
    var offsets = 0;
    var driven = 0;
    for (op in motion.ops) {
      switch op {
        case SetOutput(channel, _) if (channel.startsWith("heater.")):
          targets++;
        case WaitInput(channel,
          _, _) if (channel == "heater.hotend.at_temperature" || channel == "heater.bed.at_temperature"):
          waits++;
        case MoveJ(JointOffset(_, _), _, _):
          offsets++;
        case FollowPath(path, _, _, _) if (path.drive != null):
          driven++;
        case _:
      }
    }
    check(targets >= 2 && waits == 2,
      'the job heats the bed and the hotend and waits for both: $targets targets, $waits waits');
    check(offsets >= 2 && driven >= 3,
      'retractions are extruder moves and beads drive the extruder: $offsets moves, $driven driven paths');
    final refusals = machine.binding.compiler.mergeRefusals;
    final budgetRefusals = machine.binding.compiler.mergeBudgetRefusals;
    final compiled = machine.binding.compiler.compile(motion, machine.start, Int64.ofInt(1));
    // Retractions are joint moves, which are never merged: not merging them is not a refusal.
    check(machine.binding.compiler.mergeRefusals == refusals,
      'the tab keeps every merged plan: ${machine.binding.compiler.mergeRefusals - refusals} refused (${machine.binding.compiler.lastMergeRefusal})');
    check(machine.binding.compiler.mergeBudgetRefusals == budgetRefusals,
      "Every tab section has a proven remaining merge budget");
    final extruder = machine.printer.extruderIndex;
    var taken = 0.0;
    var shortest = 1e9;
    var under = 0;
    var total = 0;
    var seconds = 0.0;
    var plans = 0;
    final all:Array<Float> = [];
    for (block in compiled.blocks) {
      for (plan in block.plans) {
        final durations = plan.segmentDurations();
        plans++;
        for (i in 0...durations.length()) {
          final ms = Int64.toFloat(durations.get(i)) / 1e6;
          total++;
          shortest = Math.min(shortest, ms);
          seconds += ms / 1000;
          all.push(ms);
          if (ms < 1.0) under++;
        }
      }
    }
    std.Comparison.sort(all);
    println('segments: $total in $plans plans over ${seconds} s, shortest ${shortest} ms, median ${all[all.length >> 1]} ms, 90th ${all[(all.length * 0.9).toInt()]} ms, $under under 1 ms');
    for (block in compiled.blocks) {
      for (plan in block.plans) {
        taken += plan.evaluate(plan.durationSeconds).positions[extruder] - plan.evaluate(0.0).positions[extruder];
      }
    }
    var filament = sliced.program.depositedVolume() / machine.printer.filamentArea();
    for (op in sliced.program.ops) {
      if (op is FilamentMove(length, _, _)) {
        filament += length;
      }
    }
    final expected = machine.printer.radians(filament);
    println('extruder: the joint turns ${taken.roundTo(3)} rad for ${expected.roundTo(3)} rad of filament (${Math.fround((taken / expected - 1) * 1e5) / 1e3} %)');
    check(Math.abs(taken / expected - 1.0) < 0.002,
      'the extruder takes what the program lays: $taken against $expected rad');
    // The app plans on the planner thread, through `forWorker`: a worker plans what the compiler itself plans, pressure
    // advance and shaping included (a worker once planned every print without its pressure advance).
    final workerCompiler = machine.binding.compiler.forWorker();
    final worker = workerCompiler.compile(motion, machine.start, Int64.ofInt(1));
    check(workerCompiler.mergeBudgetRefusals == 0, "Worker retains every tab budget proof");
    final workerPlans = [for (block in worker.blocks) for (plan in block.plans) plan];
    final directPlans = [for (block in compiled.blocks) for (plan in block.plans) plan];
    check(workerPlans.length == directPlans.length,
      'a worker makes the same plans: ${workerPlans.length} against ${directPlans.length}');
    var differs = 0.0;
    for (index in 0...directPlans.length) {
      final direct = directPlans[index];
      final fromWorker = workerPlans[index];
      differs = Math.max(differs, Math.abs(direct.durationSeconds - fromWorker.durationSeconds));
      for (step in 0...9) {
        final at = Math.min(direct.durationSeconds, fromWorker.durationSeconds) * step / 8;
        differs = Math.max(differs,
          Math.abs(direct.evaluate(at).positions[extruder] - fromWorker.evaluate(at).positions[extruder]));
      }
    }
    check(differs < 1e-9, 'a worker plans the extruder exactly as the compiler does: $differs');
    worker.dispose();
    compiled.dispose();
  }

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function main():Void {
    // `PRINTING_BENCHMARK_GC=f` sets the fraction of the heap that may be allocated between collections.
    final threshold = std.process.Environment.variable("PRINTING_BENCHMARK_GC");
    if (threshold != null) std.memory.Collector.setTriggerFraction(Float.parse(threshold.trim()).unwrapOr(Float.NaN));
    final census = std.process.Environment.variable("PRINTING_BENCHMARK_CENSUS");
    if (census != null) std.memory.Collector.startCensus(4096);
    mainLoads();
    if (census != null) {
      std.memory.Collector.stopCensus();
      std.memory.Collector.writeCensus(census + "/census.json");
    }
  }

  /** Input CAD/slicing precede the planning clock; RSS includes the whole process.
   * First-motion startup runs the native simulation. The scalar drain then checks
   * every window without retaining a whole-program plan or timing history.
   */
  static function streamingProgram(machine:PrinterAxes,
      settings:SlicerSettings, profile:PrinterProfile, scale:Int):materia.motion.program.MotionProgram {
    final gear = std.process.Environment.variable("PRINTING_BENCHMARK_ONLY") == "stream-gear";
    final part = gear ? SpurGear(1.5, 40, 8).geometry() : TestParts.calibrationCube(20 * scale);
    final sliced = Slicer.slice(part, settings, profile, gear ? "stream-gear" : "stream-cube");
    part.close();
    final lowered = ToolpathMotion.lower(motionOnly(sliced.program), machine.binding.machine);
    if (lowered.program == null) throw "Stream acceptance produced no motion";
    return lowered.program;
  }

  static function streamingAcceptance(machine:PrinterAxes, settings:SlicerSettings, profile:PrinterProfile):Void {
    final value = std.process.Environment.variable("PRINTING_BENCHMARK_SCALE");
    final scale = value == null ? 1 : Int.parse(value.trim()).unwrapOr(0);
    if (scale != 1 && scale != 4 && scale != 8) throw "Stream cube scale must be 1, 4 or 8";
    final program = streamingProgram(machine, settings, profile, scale);
    final bounded = std.process.Environment.variable("PRINTING_BENCHMARK_WINDOW_SECONDS") != "whole";
    machine.binding.compiler.maximumPathPlanSeconds = bounded
      ? materia.motion.robot.ManipulatorMotion.LOOKAHEAD_SECONDS : null;
    var firstMotion:Null<Float> = null;
    var firstCommand:Null<Float> = null;
    var firstAdmission:Null<Float> = null;
    if (std.process.Environment.variable("PRINTING_BENCHMARK_FIRST_MOTION") == "1") {
      final dt = machine.blueprint.fixedTimestepSeconds;
      final harness = materia.robot.simulation.SimulationHarness(dt);
      final runtime = harness.simulation.addRobot(machine.blueprint.runtime);
      final robot = materia.robot.simulation.SimulatedRobot("stream-printer",
        runtime,
        machine.planning.name,
        [for (link in machine.planning.links) link.name],
        [for (joint in machine.planning.joints) joint.name]);
      var motion = materia.motion.robot.ManipulatorMotion(robot,
        machine.binding.compiler,
        _ -> null,
        () -> runtime.pollEvents());
      var tick = 0;
      // Match the planner's initial pose through the ordinary command path;
      // teleporting physics does not update the runtime's commanded setpoint.
      var began = 0.0;
      try {
        final homing = materia.motion.robot.MotionSystem(robot, machine.blueprint);
        homing.configureRuntimeHoming(runtime, () -> {}, harness.simulation.homingSides(0));
        harness.step(Int64.ofInt(++tick));
        homing.home();
        while (homing.homingStatus() != "Complete" && tick < 60000) {
          harness.step(Int64.ofInt(++tick));
          homing.update(dt);
        }
        if (homing.homingStatus() != "Complete") throw "Startup homing failed: " + homing.homingStatus();
        final referenced = runtime.snapshot();
        final executionBinding = ToolpathMotionBinding(machine.binding.machine,
          machine.blueprint,
          referenced.modelRevision,
          referenced.calibrationRevision);
        executionBinding.compiler.maximumPathPlanSeconds = machine.binding.compiler.maximumPathPlanSeconds;
        motion = materia.motion.robot.ManipulatorMotion(robot,
          executionBinding.compiler,
          _ -> null,
          () -> runtime.pollEvents());
        final positionDeadline = tick + 10000;
        motion.run(materia.motion.program.MotionProgram([materia.motion
          .program.MotionOp.MoveJ(materia.motion.program.MoveTarget.JointTarget(machine.start),
          materia.motion.MotionOptions(),
          materia.motion.program.Blend.ExactStop)]));
        while (motion.running && tick < positionDeadline) {
          motion.update(dt);
          harness.step(Int64.ofInt(++tick));
        }
        if (!motion.completed || motion.failure != null) throw "Startup positioning failed: " + motion.failure;
        for (_ in 0...100) harness.step(Int64.ofInt(++tick));
        began = std.time.Clock.unixTime();
        motion.run(program, false);
        while (firstMotion == null && std.time.Clock.unixTime() - began < 30) {
          motion.update(dt);
          // Submission is the planning/executor latency; observed movement also includes runtime stepping.
          if (firstCommand == null
            && (@:privateAccess motion.startedPlans) > 0) {
            firstCommand = std.time.Clock.unixTime() - began;
          }
          harness.step(Int64.ofInt(++tick));
          if (motion.failure != null) throw motion.failure;
          final snapshot = robot.snapshot();
          var moved = false;
          if (firstAdmission == null
            && (snapshot.trajectoryActive || snapshot.trajectoryQueueDepth > 0)) {
            firstAdmission =
              std.time.Clock.unixTime() - began;
          }
          for (joint in 0...machine.start.length) {
            if (Math.abs(snapshot.setpointPositions.get(joint)
              - machine.start[joint]) > 1e-12) {
              moved = true;
            }
          }
          if (snapshot.trajectoryActive && moved) firstMotion = std.time.Clock.unixTime() - began;
          else std.time.Clock.sleep(0.001);
        }
        if (firstMotion == null) throw "No first motion within the startup deadline";
        motion.stop();
        while (motion.running && std.time.Clock.unixTime() - began < 35) {
          motion.update(dt);
          harness.step(Int64.ofInt(++tick));
        }
        if (motion.failure != null || motion.running) throw "Startup probe failed to stop cleanly: " + motion.failure;
        if (motion.shutdownPlanning() != 0) throw "Startup probe retained a planner worker";
      } catch (error:Exception) {
        motion.shutdownPlanning();
        harness.dispose();
        throw error;
      }
      harness.dispose();
    }
    final sink = StreamClockSink();
    final began = std.time.Clock.unixTime();
    final cpu = std.time.Clock.processCpuTime();
    final work = machine.binding.compiler.begin(program, machine.start, Int64.ofInt(1), 0, sink);
    {
      defer work.dispose();
      while (work.step()) {}
    }
    println("PRINTING_STREAM_ACCEPTANCE " + materia.project.CanonicalJson.write({
      load: std.process.Environment.variable("PRINTING_BENCHMARK_ONLY"),
      scale: scale,
      bounded: bounded,
      firstCommandSeconds: firstCommand,
      firstAdmissionSeconds: firstAdmission,
      firstMotionSeconds: firstMotion,
      planningSeconds: std.time.Clock.unixTime() - began,
      planningCpuSeconds: std.time.Clock.processCpuTime() - cpu,
      plannedNanoseconds: Int64.toStr(sink.nanoseconds),
      plans: sink.plans,
      notes: sink.notes,
      peakManagedBytes: sink.peakHeap
    }));
  }

  static function mainLoads():Void {
    final only = std.process.Environment.variable("PRINTING_BENCHMARK_ONLY");
    final machine = PrinterAxes();
    for (axis in machine.blueprint.axes) println('  axis ${axis.id}: ${axis.lowerLimit} .. ${axis.upperLimit}');
    println('  joints: ${[for (joint in machine.planning.joints) joint.id].join(", ")}');
    for (id in ["x", "y", "z", "e"]) {
      final joint = [for (entry in machine.planning.joints) entry.id].indexOf(id);
      println('  conditional jerk $id: ${machine.binding.compiler.maxJerk[joint]} (SI units/s^3); ${machine.binding.compiler.jerkProvenance[joint]}');
    }
    final extruder = machine.printer.extruderIndex;
    println('  extruder planning V/A/J: ${machine.binding.compiler.maxVelocity[extruder]} / '
      + '${machine.binding.compiler.maxAcceleration[extruder]} / ${machine.binding.compiler.maxJerk[extruder]}; '
      + 'pressure-advance lead ${machine.printer.pressureAdvance} s, window ${machine.printer.pressureAdvanceWindow} s');
    println('printer axes: x ${Math.fround(machine.speed[0] * 1e4) / 10} mm/s ${machine.acceleration[0].roundTo(2)} m/s2, '
      + 'y ${Math.fround(machine.speed[1] * 1e4) / 10} mm/s ${machine.acceleration[1].roundTo(2)} m/s2, '
      + 'z ${Math.fround(machine.speed[2] * 1e4) / 10} mm/s ${machine.acceleration[2].roundTo(2)} m/s2');
    final settings = SlicerSettings();
    final profile = PrinterProfile.bed220();
    if (only == "gate-gear" || only == "gate-gear-checks") {
      if (only == "gate-gear-checks") {
        machine.binding.compiler.planCheck = materia.motion.robot.PlanCheck(machine.blueprint.model,
          [for (joint in machine.blueprint.model.joints) joint.id],
          materia.motion.robot.PlanCheck.PlanCheckOptions());
      }
      final part = SpurGear(1.5, 40, 1.2).geometry();
      final sliced = Slicer.slice(part, settings, profile, "gear");
      part.close();
      final result = report("printing gate gear measurement", machine, sliced.program, sliced.report.seconds);
      println("PRINTING_GEAR_MEASUREMENT " + materia.project.CanonicalJson.write(result));
      check(result.failure == null, 'Printing gate gear planning failed: ${result.failure}');
      return;
    }
    if (only == "cube-plain" || only == "cube-shaped") {
      final part = TestParts.calibrationCube();
      final sliced = Slicer.slice(part, settings, profile, "cube");
      part.close();
      final selected = only == "cube-shaped" ? PrinterAxes(0.0, true) : machine;
      final label = only == "cube-shaped" ? "cube-shaped" : "cube-plain";
      final result = report0(label, selected, sliced.program);
      println("PRINTING_CUBE_RESULT " + materia.project.CanonicalJson.write(result));
      check(result.failure == null, '$only planning failed: ${result.failure}');
      return;
    }
    if (only == "stream-cube" || only == "stream-gear") {
      streamingAcceptance(machine, settings, profile);
      return;
    }
    // Without a named load the run is the gate, which the suites run; the loads are for measuring.
    if ((only == null && std.process.Environment.variable("PRINTING_BENCHMARK_GCODE") == null) || only == "gate") {
      gate(machine, settings, profile);
      return;
    }
    if (only == "tab" || only == "cubes") {
      final sliced = Slicer.slice(only == "tab" ? TestParts.smallTab() : TestParts.calibrationCube(),
        settings,
        profile,
        "tab");
      final shaped = PrinterAxes(0.04, true);
      final plain = PrinterAxes(0.04, false);
      final a = report0("tab plain", plain, sliced.program);
      final b = report0("tab shaped", shaped, sliced.program);
      println('tab: ${a.planned.roundTo(3)} s plain with ${a.segments} segments (${Math.round(a.segments / a.planned)} a second), '
        + '${b.planned.roundTo(3)} s shaped with ${b.segments} (${Math.round(b.segments / b.planned)} a second); merge refusals ${plain.binding.compiler.mergeRefusals} (${plain.binding.compiler.lastMergeRefusal}) and ${shaped.binding.compiler.mergeRefusals} (${shaped.binding.compiler.lastMergeRefusal})');
      return;
    }
    if (only == "shaping") {
      shapingChecks(machine, settings, profile);
      return;
    }
    if (only == "extruder") {
      extruderChecks(machine, settings, profile);
      extruderChecks(PrinterAxes(0.04), settings, profile);
      return;
    }
    final dump = std.process.Environment.variable("PRINTING_BENCHMARK_DUMP");
    function sliceNamed(name:String, part:materia.cad.modeling.Part):materia.cam.additive.Slicer.SliceResult {
      final sliced = Slicer.slice(part, settings, profile, name);
      part.close();
      if (dump != null) {
        std.fs.Files.writeText('$dump/$name.gcode',
          PrinterWriter.write(sliced.program, machine.controller, PrinterFlavour.Klipper)).unwrap();
      }
      return sliced;
    }
    /** G-code written earlier (`PRINTING_BENCHMARK_DUMP`) stands in for slicing: `PRINTING_BENCHMARK_GCODE=file`. */
    final file = std.process.Environment.variable("PRINTING_BENCHMARK_GCODE");
    if (file != null) {
      final began = std.time.Clock.unixTime();
      final read = CncCompiler.compileDetailed(std.fs.Files.readText(file).unwrap(),
        machine.controller,
        materia.spatial.Vec3(0.0, 0.0, 0.01));
      for (item in read.diagnostics) {
        if (item.severity
          == materia.cnc.CncDiagnostic.CncSeverity.Error) {
          throw "G-code: " + item.message;
        }
      }
      report(file, machine, read.program, std.time.Clock.unixTime() - began);
      return;
    }
    if (only == "all" || only == "gear") {
      final sliced = sliceNamed("gear", SpurGear(1.5, 40, 8).geometry());
      report("gear (module 1.5, 40 teeth, 8 mm)", machine, sliced.program, sliced.report.seconds);
    }
    if (only == "all" || only == "cube") {
      final sliced = sliceNamed("cube", TestParts.calibrationCube());
      report("calibration cube", machine, sliced.program, sliced.report.seconds);
    }
    if (only == "all" || only == "gcode") {
      final sliced = sliceNamed("tower", TestParts.testTower());
      final controller = machine.controller;
      final text = PrinterWriter.write(sliced.program, controller, PrinterFlavour.Klipper);
      final began = std.time.Clock.unixTime();
      final read = CncCompiler.compileDetailed(text, machine.controller, materia.spatial.Vec3(0.0, 0.0, 0.01));
      for (item in read.diagnostics) {
        if (item.severity
          == materia.cnc.CncDiagnostic.CncSeverity.Error) {
          throw "G-code round trip: " + item.message;
        }
      }
      println('  G-code: ${text.split("\n").length} lines, read back in ${Math.round((std.time.Clock.unixTime() - began) * 1000)} ms');
      report("test tower from G-code", machine, read.program, std.time.Clock.unixTime() - began);
    }
  }
}
