package materia.toolpath.motion;

import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.program.Blend;
import materia.motion.program.InputPredicate;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.SessionState;
import materia.process.ProcessPathSlice;
import materia.spatial.Transform3;

/** Runs a machining program and prepares a safe mid-path continuation. */
class MachiningRun {
  public private(set) var spindleFaulted:Bool = false;

  public function new(public final recipe:MachiningRecipe,
      public final program:MotionProgram,
      public final motion:ManipulatorMotion,
      public final channels:ToolpathChannels) {
    if (recipe == null || program == null
      || motion == null || channels == null) {
      throw "machining run needs a recipe, program and motion controller";
    }
  }

  public function start():Void {
    if (spindleFaulted) throw "reset spindle fault before machining";
    motion.run(program);
  }

  public function feedHold():Void {
    if (!motion.running) throw "feed hold needs active machining";
    motion.hold();
  }

  /** Aborts a held execution and returns the program to submit once idle. */
  public function prepareRestart(opIndex:Int, distance:Float):MachiningContinuation {
    if (spindleFaulted) throw "cannot restart after spindle fault";
    if (!(switch (motion.sessionState()) {
      case SessionState.Held: true;
      default: false;
    })) {
      throw "machining restart needs a completed feed hold";
    }
    final continuation = continuationFrom(opIndex, distance);
    motion.abort();
    return continuation;
  }

  /**
    The program that resumes machining at `distance` along path op
    `opIndex`, from where the machine stands: it loads the tool the program
    had loaded there, restores the spindle and coolant, approaches (over
    the recipe's clearance, when it has one) and carries on.
   **/
  public function continuationFrom(opIndex:Int, distance:Float):MachiningContinuation {
    if (opIndex < 0 || opIndex >= program.ops.length) throw "machining restart operation is outside the program";
    final extracted = switch program.ops[opIndex] {
      case FollowPath(value, frameId, timing, events):
        {path: value, frame: frameId, feed: timing, sourceEvents: events};
      case _:
        throw "machining restart requires a path operation";
    };
    final path = extracted.path;
    final frame = extracted.frame;
    final feed = extracted.feed;
    final sourceEvents = extracted.sourceEvents;
    if (!Math.isFinite(distance)
      || distance < 0.0 || distance >= path.length()) {
      throw "machining restart distance lies outside the path";
    }
    final start = Math.max(0.0, distance - recipe.restartBackoff);
    final states:Map<String, EventValue> = Map();
    var toolChange:Null<MotionOp> = null;
    for (index in 0...(opIndex + 1)) {
      final limit = index == opIndex ? start : Math.POSITIVE_INFINITY;
      switch program.ops[index] {
        case SetOutput(channel, value):
          states.set(channel, value);
        case WaitInput(channel, _, _) if (channel.startsWith(channels.toolChangePrefix)):
          toolChange = program.ops[index];
        case FollowPath(_, _, _, events):
          for (event in events) {
            if (event.distance <= limit) states.set(event.channel, event.value);
          }
        case _:
      }
    }
    final continuation = ProcessPathSlice.from(path, start);
    final remaining:Array<PathEvent> = [];
    // The slice sums its primitives' lengths, which can fall a rounding error short
    // of the source's; an event at the source's end stays at the slice's.
    for (event in sourceEvents) {
      if (event.distance > start) {
        remaining.push(PathEvent(Math.min(continuation.length(), event.distance - start),
          event.channel,
          event.value,
          event.leadSeconds,
          event.holdPolicy));
      }
    }
    final result:Array<MotionOp> = [];
    final clearance = recipe.clearanceZ;
    final target = continuation.waypointAt(0.0).pose;
    if (clearance != null) {
      final here = motion.compiler.solver.forward(currentJoints());
      final up = Transform3(here.x, here.y, clearance);
      final across = Transform3(target.x, target.y, clearance);
      if (Math.abs(here.z - clearance) > 1e-9) {
        result.push(MotionOp.MoveL(up,
          frame,
          recipe.approachFeed,
          Blend.ExactStop));
      }
      if (up.x != across.x || up.y != across.y) {
        result.push(MotionOp.MoveL(across,
          frame,
          recipe.approachFeed,
          Blend.ExactStop));
      }
    }
    // The tool goes in before the spindle starts, as the program did.
    if (toolChange != null) result.push(toolChange);
    for (channel in [channels.spindleDirection, channels.spindleSpeed, channels.coolantMist, channels.coolantFlood]) {
      final value = states.get(channel);
      if (value != null) result.push(MotionOp.SetOutput(channel, value));
    }
    final spindle = states.get(channels.spindleSpeed);
    if (spindle != null && switch spindle {
      case Analog(rpm):
        rpm > 0.0;
      case _:
        false;
    }) {
      result.push(MotionOp.WaitInput(channels.spindleAtSpeed, InputPredicate.Equals(EventValue.Digital(true)), null));
    }
    result.push(MotionOp.MoveL(target, frame, recipe.approachFeed, Blend.ExactStop));
    final resumeOp = result.length;
    result.push(MotionOp.FollowPath(continuation, frame, feed, remaining));
    for (index in (opIndex + 1)...program.ops.length) result.push(program.ops[index]);
    return MachiningContinuation(MotionProgram(result), opIndex, start, resumeOp);
  }

  /** Where the machine's joints stand: at rest, when a restart is planned. */
  function currentJoints():Array<Float> {
    final positions = motion.robot.snapshot().positions;
    return [for (index in motion.jointIndices) positions.get(index)];
  }

  public function resumePrepared(continuation:MachiningContinuation):Void {
    if (spindleFaulted) throw "cannot resume after spindle fault";
    final snapshot = motion.robot.snapshot();
    if (motion.running || !(switch (motion.sessionState()) {
      case SessionState.Idle: true;
      default: false;
    }) || snapshot.trajectoryActive
      || snapshot.trajectoryQueueDepth > 0 || snapshot.safety != 0) {
      throw "machining restart needs a controlled stop";
    }
    motion.run(continuation.program);
  }

  /** Requests a controlled stop; call safeShutdown after the stop completes. */
  public function spindleFault():Void {
    spindleFaulted = true;
    motion.abort();
  }

  public function safeShutdown():MotionProgram {
    final snapshot = motion.robot.snapshot();
    if (!spindleFaulted || motion.running
      || !(switch (motion.sessionState()) {
        case SessionState.Idle: true;
        default: false;
      }) || snapshot.trajectoryActive || snapshot.trajectoryQueueDepth > 0
        || snapshot.safety != 0) {
      throw "spindle fault shutdown waits for a controlled stop";
    }
    return MotionProgram([
      MotionOp.SetOutput(channels.spindleSpeed, EventValue.Analog(0.0)),
      MotionOp.SetOutput(channels.spindleDirection, EventValue.Analog(0.0)),
      MotionOp.SetOutput(channels.coolantMist, EventValue.Digital(false)),
      MotionOp.SetOutput(channels.coolantFlood, EventValue.Digital(false))
    ]);
  }
}
