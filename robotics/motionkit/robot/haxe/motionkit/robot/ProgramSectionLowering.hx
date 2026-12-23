package motionkit.robot;

import motionkit.MotionOptions;
import motionkit.event.EventValue;
import motionkit.event.PathEvent;
import motionkit.event.TimedEvent;
import motionkit.kinematics.PathRequest;
import motionkit.path.PoseArc;
import motionkit.path.PoseLine;
import motionkit.path.PoseMath;
import motionkit.path.PosePath;
import motionkit.path.PoseWaypoint;
import motionkit.planner.JointPathSamples;
import motionkit.planner.StreamingPathTimingBackend;
import motionkit.program.Blend;
import motionkit.program.MoveTarget;
import motionkit.robot.ProgramCompiler.PendingMotion;
import motionkit.trajectory.Trajectory;
import spatialkit.Transform3;
import std.Int64;

/** Program op lowering, path section sequencing, and streaming advancement for `ProgramCompiler`. */
class ProgramSectionLowering {
  public static function lowerMoveJ(compiler:ProgramCompiler,
      c:ProgramCompilation,
      index:Int,
      target:MoveTarget,
      options:MotionOptions,
      blend:Blend):Void {
    compiler.retire(c);
    var q = c.q;
    var chainEnd = ProgramJointMoves.flyByChainEnd(compiler, c.program, index);
    if (chainEnd > index) {
      var pending = ProgramJointMoves.flyBy(compiler, c.program, index, chainEnd, q);
      c.pending = pending;
      attachLeadingOutputs(pending, c.leadingOutputs);
      c.q = pending.endQ.copy();
      c.skip = chainEnd - index;
      c.sink.note('Motion program ops $index to $chainEnd fly by their joint targets where certified clear');
      return;
    }
    ProgramJointMoves.noteBlend(blend, index, c.sink);
    var goal = ProgramJointMoves.resolveTarget(compiler, target, q, index);
    ProgramPathLowering.checkJointPosition(compiler, goal, index, null);
    var velocity = ProgramJointMoves.effective(compiler.maxVelocity, options.maxVelocity);
    var acceleration = ProgramJointMoves.effective(compiler.maxAcceleration, options.maxAcceleration);
    var jerk = ProgramJointMoves.effective(compiler.maxJerk, options.maxJerk);
    // The limits of a joint offset are its driven joint's: what moves with it is held in proportion.
    switch target {
      case JointPosition(driven, _), JointOffset(driven, _):
        var delta = goal[driven] - q[driven];
        for (joint in 0...goal.length) {
          var share = delta == 0 ? 0.0 : Math.abs(goal[joint] - q[joint]) / Math.abs(delta);
          if (share <= 0.0) continue;
          if (options.maxVelocity > 0.0) velocity[joint] = Math.min(compiler.maxVelocity[joint],
            options.maxVelocity * share);
          if (options.maxAcceleration > 0.0) acceleration[joint] = Math.min(compiler.maxAcceleration[joint],
            options.maxAcceleration * share);
          if (options.maxJerk > 0.0) jerk[joint] = Math.min(compiler.maxJerk[joint], options.maxJerk * share);
        }
      case _:
    }
    var generated = options.planned ? ProgramJointMoves.plannedMove(compiler,
      q,
      goal,
      velocity,
      acceleration,
      jerk,
      index) : ProgramJointMoves.freeMove(compiler, q, goal, velocity, acceleration, jerk);
    var pending = new PendingMotion(index, q, goal, generated, [], null, null);
    c.pending = pending;
    attachLeadingOutputs(pending, c.leadingOutputs);
    c.q = goal;
  }

  public static function lowerMoveL(compiler:ProgramCompiler,
      c:ProgramCompilation,
      index:Int,
      pose:Transform3,
      requestedFrame:String,
      feed:Float,
      blend:Blend,
      freedom:Null<motionkit.path.OrientationPolicy>):Void {
    compiler.retire(c);
    var q = c.q;
    ProgramPathLowering.requireFrame(compiler, requestedFrame, index);
    ProgramPathLowering.requireFixedOrientation(compiler, compiler.solver.forward(q), [pose], freedom, index);
    var blended:Null<PosePath> = null;
    var blendTolerance = 0.0;
    var blendNextPose:Null<Transform3> = null;
    switch blend {
      case ToleranceBlend(metres):
        blendTolerance = metres;
        if (index + 1 < c.program.ops.length) switch c.program.ops[index + 1] {
          case MoveL(nextPose, nextFrame, nextFeed, ExactStop, nextFreedom):
            if (nextFrame == compiler.frameId && ToolFreedom.isFull(freedom) && ToolFreedom.isFull(nextFreedom)) {
              blended = ProgramPathLowering.blendLinear(compiler,
                compiler.solver.forward(q),
                pose,
                nextPose,
                metres,
                feed,
                nextFeed);
              blendNextPose = nextPose;
            }
          case _:
        }
      // Program validation admits a fly-by only between planned joint moves.
      case ExactStop, FlyBy:
    }
    var pending:PendingMotion;
    var nextPose = blendNextPose;
    if (blended != null && nextPose != null) {
      var nextFeed = switch c.program.ops[index + 1] {
        case MoveL(_, _, speed, _, _):
          speed;
        case _:
          feed;
      };
      pending = ProgramPathLowering.lowerPath(compiler,
        blended,
        q,
        Math.max(feed, nextFeed),
        [],
        index,
        [compiler.solver.forward(q), pose, nextPose],
        blendTolerance);
      c.skip = 1;
      c.sink.note('Motion program ops $index and ${index + 1} tolerance blended');
    } else {
      ProgramJointMoves.noteBlend(blend, index, c.sink);
      var start = new PoseWaypoint(compiler.solver.forward(q),
        compiler.positionTolerance,
        compiler.orientationTolerance);
      var end = new PoseWaypoint(pose, compiler.positionTolerance, compiler.orientationTolerance);
      var policy = freedom == null ? motionkit.path.OrientationPolicy.Interpolated : freedom;
      // Recovery can return to the same tip within floating-point roundoff.
      // Keep a controller tick so leading outputs and op completion still run.
      if (Math.isFinite(feed) && feed > 0 && PoseMath.distance(start.pose, pose) <= 1e-10
        && ProgramPathLowering.orientationError(start.pose, pose, policy) <= 1e-7) {
        var hold = Trajectory.fromSegments([{
          timeFromStartNs: Int64.ofInt(0),
          durationNs: Trajectory.nanoseconds(compiler.controllerPeriodSeconds),
          coefficients: [for (position in q)[position, 0.0]]
        }]);
        pending = new PendingMotion(index, q, q, hold, [], null, null);
      } else {
        pending = ProgramPathLowering.lowerPath(compiler,
          new PosePath(compiler.frameId, [new PoseLine(start, end, policy, 0.1, feed)]),
          q,
          feed,
          [],
          index);
      }
    }
    c.pending = pending;
    c.q = pending.endQ.copy();
    attachLeadingOutputs(pending, c.leadingOutputs);
  }

  public static function lowerMoveC(compiler:ProgramCompiler,
      c:ProgramCompilation,
      index:Int,
      via:Transform3,
      endPose:Transform3,
      requestedFrame:String,
      feed:Float,
      blend:Blend,
      freedom:Null<motionkit.path.OrientationPolicy>):Void {
    compiler.retire(c);
    var q = c.q;
    ProgramJointMoves.noteBlend(blend, index, c.sink);
    ProgramPathLowering.requireFrame(compiler, requestedFrame, index);
    ProgramPathLowering.requireFixedOrientation(compiler,
      compiler.solver.forward(q),
      [via, endPose],
      freedom,
      index);
    var pending = ProgramPathLowering.lowerPath(compiler,
      new PosePath(compiler.frameId,
      [new PoseArc(new PoseWaypoint(compiler.solver.forward(q),
      compiler.positionTolerance,
      compiler.orientationTolerance),
      new PoseWaypoint(via, compiler.positionTolerance, compiler.orientationTolerance),
      new PoseWaypoint(endPose, compiler.positionTolerance, compiler.orientationTolerance),
      freedom == null ? motionkit.path.OrientationPolicy.Interpolated : freedom,
      feed)]),
      q,
      feed,
      [],
      index);
    c.pending = pending;
    c.q = pending.endQ.copy();
    attachLeadingOutputs(pending, c.leadingOutputs);
  }

  public static function lowerFollowPath(compiler:ProgramCompiler,
      c:ProgramCompilation,
      index:Int,
      path:PosePath,
      requestedFrame:String,
      feed:Float,
      events:Array<PathEvent>):Void {
    ProgramPathLowering.requireFrame(compiler, requestedFrame, index);
    if (path.frameId != compiler.frameId)
      throw 'Motion program op $index path frame does not match ${compiler.frameId}';
    // Following a sharp corner exactly means stopping there, so each
    // stretch between corners is its own plan of this op, one a step.
    if ((compiler.jointPathPlanner is StructuredJointPathPlanner)) {
      c.sections = ProgramCompiler.timingSections(path);
      c.sectionCursor = null;
    } else {
      c.sections = [];
      c.sectionCursor = new PathSampler.TimingSectionCursor(path);
    }
    c.sectionCurves = null;
    c.sectionIndex = 0;
    c.sectionFeed = feed;
    c.sectionEvents = events;
    lowerSection(compiler, c);
  }

  /** Output-only phases still need one endpoint-owned event carrier. */
  public static function retireOutputs(compiler:ProgramCompiler, c:ProgramCompilation):Void {
    if (c.leadingOutputs.length > 0) {
      // Leading outputs run at the held pose before a wait or program completion.
      var trajectory = Trajectory.fromSegments([{
        timeFromStartNs: Int64.ofInt(0),
        durationNs: Trajectory.nanoseconds(compiler.controllerPeriodSeconds),
        coefficients: [for (position in c.q)[position, 0.0]]
      }]);
      var pending = new PendingMotion(c.currentIndex, c.q, c.q, trajectory, [], null, null);
      attachLeadingOutputs(pending, c.leadingOutputs);
      c.pending = pending;
      compiler.retire(c);
    }
  }

  public static function lowerSection(compiler:ProgramCompiler, c:ProgramCompilation):Void {
    compiler.retire(c);
    var cursor = c.sectionCursor;
    var lazyLast = false;
    if (cursor != null) {
      var next = cursor.next();
      c.sections = [{path: next.path, offset: next.offset}];
      c.sectionIndex = 0;
      lazyLast = next.last;
    }
    var k = c.sectionIndex++;
    var section = c.sections[k], last = cursor == null ? k == c.sections.length - 1 : lazyLast;
    var end = section.offset + section.path.length();
    var distanceColumns = DistanceDriveColumns.forPath(section.path, c.q, compiler.solver, compiler.projection);
    var curve:Null<JointPathSamples> = null;
    var pathStart = c.q;
    var entryTrajectory:Null<Trajectory> = null;
    var exitTrajectory:Null<Trajectory> = null;
    var retreat = last && compiler.jointPathPlanner != null ? compiler.jointPathPlanner.retreatTarget() : null;
    function releaseTransitions():Void {
      var entry = entryTrajectory;
      if (entry != null) {
        entry.dispose();
        entryTrajectory = null;
      }
      var exit = exitTrajectory;
      if (exit != null) {
        exit.dispose();
        exitTrajectory = null;
      }
    }
    try {
      if (k == 0 && c.sections.length > 1 && (compiler.jointPathPlanner is StructuredJointPathPlanner)) {
        var structured = cast(compiler.jointPathPlanner, StructuredJointPathPlanner);
        var distances:Array<Float> = [],
          poses:Array<Transform3> = [],
          freedoms:Array<motionkit.path.OrientationPolicy> = [],
          plannedOffset = 0.0;
        for (part in c.sections) {
          var samples = ProgramPathLowering.pathSamples(compiler, part.path);
          // The outgoing section owns the shared ladder knot; its incoming
          // endpoint is checked by the planner and refined independently.
          if (distances.length > 0) {
            distances.pop();
            poses.pop();
            freedoms.pop();
          }
          for (sample in samples) {
            distances.push(plannedOffset + sample.distance);
            poses.push(sample.primitive.waypointAt(sample.local).pose);
            freedoms.push(sample.primitive.orientationPolicy());
          }
          plannedOffset += part.path.length();
        }
        PathSampler.requireBudget(distances.length - 1, false, c.currentIndex);
        var destination = structured.retreatTarget();
        var sectionCurves = structured.planSections([for (part in c.sections) part.path], new PathRequest(distances,
          poses,
          c.q,
          compiler.ikTolerance,
          compiler.perJointMaxJump,
          compiler.maxVelocity,
          48,
          freedoms), !structured.allowsFreeStart(), (from,
          to) -> {
            var oldEntry = entryTrajectory;
            if (oldEntry != null) {
              oldEntry.dispose();
              entryTrajectory = null;
            }
            var generated = compiler.generateEntry(from, to);
            entryTrajectory = generated;
            return structured.checkMotion(generated);
          }, destination == null ? null : {final exitDestination = destination;
        from -> {
          var generated = compiler.generateEntry(from, exitDestination);
          defer generated.dispose();
          var failure = structured.checkMotion(generated);
          return failure;
        };
        });
        // Subtracting a global prefix can change a local distance by an ulp.
        // Retain the compiler's original local grid for exact timing alignment.
        for (part in 0...c.sections.length) {
          var partCurve = sectionCurves[part],
            local = [for (sample in ProgramPathLowering.pathSamples(compiler, c.sections[part].path)) sample.distance];
          if (local.length != partCurve.s.length) throw "Global section refinement changed its sample count";
          for (sample in 0...local.length) if (Math.abs(local[sample] - partCurve.s[sample])
            > 1e-12) throw "Global section refinement changed its local sample grid";
          sectionCurves[part] = new JointPathSamples(local,
            partCurve.q,
            partCurve.qPrime,
            partCurve.qDoublePrime,
            partCurve.qDoublePrimeBefore);
          sectionCurves[part].clearanceProof = partCurve.clearanceProof;
        }
        c.sectionCurves = sectionCurves;
      }
      if (c.sectionCurves != null) {
        curve = c.sectionCurves[k];
        if (distanceColumns != null) distanceColumns.applyOwned(curve);
        pathStart = curve.q[0];
        if (k > 0) for (joint in 0...c.q.length) if (Math.abs(pathStart[joint] - c.q[joint])
          > 1e-7) throw "Globally selected timing sections disagree at their shared configuration";
      }
      var planner = compiler.jointPathPlanner;
      if (c.sectionCurves == null
        && planner != null && (k == 0 && planner.allowsFreeStart() || retreat != null)) {
        final activePlanner = planner;
        var freeStart = k == 0 && activePlanner.allowsFreeStart();
        var samples = ProgramPathLowering.pathSamples(compiler, section.path);
        PathSampler.requireBudget(samples.length - 1, false, c.currentIndex);
        var exitCheck = retreat == null ? null : {final exitTarget = retreat;
        (from:Array<Float>) -> {
          var oldExit = exitTrajectory;
          if (oldExit != null) {
            oldExit.dispose();
            exitTrajectory = null;
          }
          var generated = compiler.generateEntry(from, exitTarget);
          exitTrajectory = generated;
          return activePlanner.checkMotion(generated);
        };
        };
        curve = activePlanner.plan(section.path, new PathRequest([for (sample in samples) sample.distance],
          [for (sample in samples) sample.primitive.waypointAt(sample.local).pose],
          c.q,
          compiler.ikTolerance,
          compiler.perJointMaxJump,
          compiler.maxVelocity,
          48,
          [for (sample in samples) sample.primitive.orientationPolicy()]), !freeStart, (from,
          to) -> {
            var oldEntry = entryTrajectory;
            if (oldEntry != null) {
              oldEntry.dispose();
              entryTrajectory = null;
            }
            var generated = compiler.generateEntry(from, to);
            entryTrajectory = generated;
            return activePlanner.checkMotion(generated);
          }, exitCheck);
        if (distanceColumns != null) distanceColumns.applyOwned(curve);
        pathStart = curve.q[0];
      }
    } catch (error:Exception) {
      releaseTransitions();
      throw error;
    }
    // IK checked transitions before the process columns were written. Rebuild from the actual endpoints.
    if (distanceColumns != null) releaseTransitions();
    var authoredEvents = [for (event in c.sectionEvents) if (event.distance >= section.offset
      && (last || event.distance < end)) new PathEvent(event.distance - section.offset,
      event.channel,
      event.value,
      event.leadSeconds,
      event.holdPolicy)];
    // Whole-section scheduling callbacks retain their existing contract; native path timing otherwise streams.
    if ((compiler.timing is StreamingPathTimingBackend) && compiler.pathEventSchedule == null) {
      var work:Null<StreamingPathMotion> = null;
      var stream:Null<motionkit.planner.PathTimingStream> = null;
      var context:Null<TimedMotionBuffer> = null;
      try {
        var prepared = ProgramPathLowering.preparePath(compiler,
          section.path,
          pathStart,
          c.sectionFeed,
          c.currentIndex,
          curve);
        var native:StreamingPathTimingBackend = compiler.publicationClock == null
          ? cast(compiler.timing, StreamingPathTimingBackend)
          : new PublishedPathTiming(cast(compiler.timing, StreamingPathTimingBackend),
          compiler.limits,
          compiler.publicationClock);
        // The immutable sample budget bounds the queue without duplicating native grid-window constants.
        var capacity = prepared.jointPath.s.length - 1;
        var preparedStream = compiler.motorSpace == null ? native.prepareStream(prepared.jointPath,
          prepared.limits, capacity) : compiler.motorSpace.prepareStream(native,
          prepared.jointPath,
          prepared.limits,
          capacity);
        stream = preparedStream;
        var lead = 0.0;
        for (event in authoredEvents) lead = Math.max(lead, event.leadSeconds);
        var preparedContext = new TimedMotionBuffer(compiler.filterSettings(prepared.jointPath),
          compiler.projection,
          section.path.drive == null ? null : section.path.drive.joint,
          compiler.maximumPathPlanSeconds,
          lead);
        context = preparedContext;
        // Every publication shares this immutable section's geometry proof.
        // A custom factory may depend on the individual chunk, so keep calling it there.
        var currentTiming = compiler.timing;
        var mergeProof = currentTiming != null && compiler.mergeSegmentsSeconds > 0
          && compiler.mergeBudgetForMotion == null && (compiler.solver is AxisKinematics)
          ? new PathMergeBudget(cast(compiler.solver, AxisKinematics),
          currentTiming,
          section.path,
          prepared.jointPath,
          compiler.mergeSegmentsSeconds,
          compiler.projection) : null;
        work = new StreamingPathMotion(preparedStream,
          preparedContext,
          section.path,
          new motionkit.robot.StreamingPathMotion.StreamingPathGeometry(prepared.jointPath,
          prepared.distances,
          prepared.refined),
          pathStart,
          c.currentIndex,
          c.sectionFeed,
          section.offset,
          authoredEvents,
          compiler.solver.affineMap() != null,
          mergeProof,
          null,
          0,
          compiler.retimingBudget());
        var moved = false;
        for (joint in 0...c.q.length) if (Math.abs(pathStart[joint] - c.q[joint]) > 1e-7) moved = true;
        if (moved) {
          ProgramPathLowering.checkJointPosition(compiler, pathStart, c.currentIndex, null);
          var generated = entryTrajectory == null ? compiler.generateEntry(c.q, pathStart) : entryTrajectory;
          entryTrajectory = null;
          c.pending = new PendingMotion(c.currentIndex, c.q, pathStart, generated, [], null, null);
          attachLeadingOutputs(c.pending, c.leadingOutputs);
          compiler.retire(c);
        }
        if (entryTrajectory != null) {
          entryTrajectory.dispose();
          entryTrajectory = null;
        }
        c.streaming = work;
        c.streamingCleanup = releaseTransitions;
        c.streamingComplete = () -> {
          var exit = exitTrajectory;
          exitTrajectory = null;
          completeSection(compiler, c, last, retreat, distanceColumns, exit, releaseTransitions);
        };
        return;
      } catch (error:Exception) {
        if (work != null) work.dispose();
        else {
          if (stream != null) stream.dispose();
          if (context != null) context.dispose();
        }
        releaseTransitions();
        throw error;
      }
    }
    var pending:PendingMotion;
    try {
      pending = ProgramPathLowering.lowerPath(compiler,
        section.path,
        pathStart,
        c.sectionFeed,
        authoredEvents,
        c.currentIndex,
        null,
        0.0,
        curve,
        section.offset,
        last);
    } catch (error:Exception) {
      releaseTransitions();
      throw error;
    }
    try {
      var moved = false;
      for (joint in 0...c.q.length) if (Math.abs(pathStart[joint] - c.q[joint]) > 1e-7) moved = true;
      if (moved) {
        ProgramPathLowering.checkJointPosition(compiler, pathStart, c.currentIndex, null);
        var generated = entryTrajectory == null ? compiler.generateEntry(c.q, pathStart) : entryTrajectory;
        entryTrajectory = null; // PendingMotion now owns the accepted trajectory.
        c.pending = new PendingMotion(c.currentIndex, c.q, pathStart, generated, [], null, null);
        // Explicit preceding outputs retain program order; distance events stay on the path.
        attachLeadingOutputs(c.pending, c.leadingOutputs);
        compiler.retire(c);
      }
    } catch (error:Exception) {
      releaseTransitions();
      pending.trajectory.dispose();
      var abandon = pending.abandon;
      if (abandon != null) abandon();
      throw error;
    }
    if (entryTrajectory != null) {
      entryTrajectory.dispose();
      entryTrajectory = null;
    }
    pending.distanceOffset = section.offset;
    c.pending = pending;
    c.q = pending.endQ.copy();
    if (k == 0) attachLeadingOutputs(pending, c.leadingOutputs);
    var exit = exitTrajectory;
    exitTrajectory = null;
    completeSection(compiler, c, last, retreat, distanceColumns, exit, releaseTransitions);
  }

  public static function completeSection(compiler:ProgramCompiler,
      c:ProgramCompilation,
      last:Bool,
      retreat:Null<Array<Float>>,
      distanceColumns:Null<DistanceDriveColumns>,
      exitTrajectory:Null<Trajectory>,
      releaseTransitions:Void->Void):Void {
    if (retreat != null) {
      try {
        if (distanceColumns != null) distanceColumns.holdPosition(retreat, c.q);
        var moved = false;
        for (joint in 0...c.q.length) if (Math.abs(retreat[joint] - c.q[joint]) > 1e-7) moved = true;
        if (moved) {
          ProgramPathLowering.checkJointPosition(compiler, retreat, c.currentIndex, null);
          if (exitTrajectory == null) exitTrajectory = compiler.generateEntry(c.q, retreat);
          compiler.retire(c);
          c.pending = new PendingMotion(c.currentIndex, c.q, retreat, exitTrajectory, [], null, null);
          exitTrajectory = null;
          c.q = retreat.copy();
        }
      } catch (error:Exception) {
        if (exitTrajectory != null) exitTrajectory.dispose();
        releaseTransitions();
        throw error;
      }
    }
    if (exitTrajectory != null) exitTrajectory.dispose();
    releaseTransitions();
    if (last) {
      c.sections = [];
      c.sectionCursor = null;
      c.sectionIndex = 0;
      c.sectionEvents = [];
    }
  }

  public static function advanceStreaming(compiler:ProgramCompiler, c:ProgramCompilation):Void {
    var work = c.streaming;
    if (work == null) throw "No active streaming motion";
    var pending = work.step();
    if (pending == null) return;
    c.pending = pending;
    c.q = pending.endQ.copy();
    attachLeadingOutputs(pending, c.leadingOutputs);
    if (work.offeredFinal) {
      c.streaming = null;
      var complete = c.streamingComplete;
      c.streamingComplete = null;
      var cleanup = c.streamingCleanup;
      c.streamingCleanup = null;
      try {
        if (complete != null) complete();
      } catch (error:Exception) {
        if (cleanup != null) cleanup();
        throw error;
      }
    }
  }

  public static function pathLength(pending:PendingMotion):Float return pending.path == null
    ? 0.0 : pending.distanceOffset + (pending.endDistance == null ? pending.path.length() : pending.endDistance);

  public static function attachLeadingOutputs(pending:PendingMotion,
      leading:Array<{channel:String, value:EventValue}>):Void {
    for (output in leading) pending.events.push(new TimedEvent(Int64.ofInt(0), output.channel, output.value));
    while (leading.length > 0) leading.pop();
  }
}
