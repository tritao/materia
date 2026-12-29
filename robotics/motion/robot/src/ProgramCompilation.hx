package materia.motion.robot;

import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.path.PosePath;
import materia.motion.program.MotionProgram;

/**
  A program being planned one op at a time, so execution can start on the
  first plans while later ones are still to be made. Each step delivers what
  it plans to `sink`, which owns the plans from then on; a compilation owns
  only the motion it has not finished planning.
 **/
class ProgramCompilation implements ProgramPlanningWork implements std.Disposable {
  /** Whether every op is planned. */
  public private(set) var done:Bool = false;
  /** The speed of paths planned from now on, as a fraction of their programmed speed. */

  internal var q:Array<Float>;
  internal var nextId:Int64;
  internal var cursor:Int;
  internal var currentIndex:Int = -1;
  /** Following ops already compiled into the motion just lowered (blends and fly-bys). */
  internal var skip:Int = 0;
  internal var pending:Null<ProgramCompiler.PendingMotion> = null;
  internal var leadingOutputs:Array<{channel:String, value:EventValue}> = [];
  /** The current path op's stretches between sharp corners, planned one a step. */
  internal var sections:Array<{path:PosePath, offset:Float}> = [];
  internal var sectionIndex:Int = 0;
  internal var sectionCursor:Null<materia.motion.robot.PathSampler.TimingSectionCursor> = null;
  internal var streaming:Null<StreamingPathMotion> = null;
  internal var streamingComplete:Null<() -> Void> = null;
  internal var streamingCleanup:Null<() -> Void> = null;
  internal var sectionCurves:Null<Array<materia.motion.planner.JointPathSamples>> = null;
  internal var sectionFeed:Float = 0.0;
  internal var sectionEvents:Array<PathEvent> = [];

  public function new(public final compiler:ProgramCompiler,
      public final program:MotionProgram,
      initialQ:Array<Float>,
      firstPlanId:Int64,
      firstOp:Int,
      public final sink:ProgramSink) {
    if (sink == null) throw "Program compilation needs a sink";
    if (program == null || initialQ == null || initialQ.length
      != compiler.solver.jointCount()) {
      throw "Program compiler needs a program and complete start position";
    }
    for (value in initialQ) {
      if (!Math.isFinite(value)) throw "Non-finite program start position";
    }
    this.q = initialQ.copy();
    this.nextId = firstPlanId;
    this.cursor = firstOp;
  }

  internal function markDone():Void done = true;

  public function workerCompiler():ProgramCompiler return compiler;

  /** Plans the next op, or the next stretch of a path op. Returns false once the whole program is planned. */
  public function step():Bool return compiler.advance(this);

  /** The id the next plan will take. */
  public function nextPlanId():Int64 return nextId;

  /** Disposes the motion not yet delivered; delivered plans belong to the sink. */
  public function dispose():Void {
    final unfinished = pending;
    if (unfinished != null) {
      unfinished.trajectory.dispose();
      final abandon = unfinished.abandon;
      if (abandon != null) abandon();
    }
    streaming?.dispose();
    final cleanup = streamingCleanup;
    if (cleanup != null) cleanup();
    streaming = null;
    streamingComplete = null;
    streamingCleanup = null;
    pending = null;
    sectionCurves = null;
    sectionCursor = null;
    sections = [];
  }
}
