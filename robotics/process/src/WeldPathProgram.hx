package materia.process;

import materia.motion.MotionOptions;
import materia.motion.event.EventValue;
import materia.motion.event.PathEvent;
import materia.motion.planner.JointPathSamples;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.CompiledProgram;
import materia.motion.robot.ProgramCompiler;
import materia.motion.robot.SelectedJointPathPlanner;
import materia.motion.robot.StructuredJointPathPlanner;
import materia.process.WeldPathProblem.WeldPathPhase;
import materia.process.WelderProcessDevice.WelderChannels;
import materia.robot.manipulation.ClearanceWorld;
import materia.robot.manipulation.KinematicGroup;

/** One engagement program over globally selected weld sections. Construction
 * does not solve, time or submit motion. Compilation reuses the selection. */
class WeldPathProgram {
  public final program:MotionProgram;
  public final sectionOps:Array<Int>;
  final problem:WeldPathProblem;
  final curves:Array<JointPathSamples>;
  final channels:WelderChannels;
  final lastWeldOp:Int;
  final phases:Array<WeldPathPhase>;
  final quantity:Float;
  final endRate:Float;
  final lengths:Array<Float>;
  final seamOffsets:Array<Float>;
  final coveredPrefix:Float;
  public final ignitionOp:Int;

  public function new(problem:WeldPathProblem,
      curves:Array<JointPathSamples>,
      channels:WelderChannels,
      ?interruptedAt:Float) {
    if (problem == null || curves == null || curves.length != problem.sections.length
      || channels == null) {
      throw "Weld execution requires aligned globally selected sections and channels";
    }
    final recovering = interruptedAt != null;
    if (interruptedAt == null) {
      if (problem.startDistance != 0) throw "A sliced weld requires explicit recovery engagement";
      coveredPrefix = 0.0;
    } else {
      if (!Math.isFinite(interruptedAt) || interruptedAt < problem.startDistance
        || interruptedAt >= problem.fullSeamLength) {
        throw "Weld recovery interruption lies outside the remaining seam";
      }
      coveredPrefix = interruptedAt - problem.startDistance;
    }
    this.problem = problem;
    this.channels = {arc: channels.arc, wireSpeed: channels.wireSpeed, voltage: channels.voltage};
    this.curves = [for (curve in curves) {
      final copy = JointPathSamples(curve.s, curve.q, curve.qPrime, curve.qDoublePrime, curve.qDoublePrimeBefore);
      copy.clearanceProof = curve.clearanceProof;
      copy;
    }];
    final parameters = problem.plan.parameters;
    phases = problem.phases.copy();
    quantity = parameters.wireSpeed / parameters.travelSpeed;
    endRate = parameters.wireSpeed;
    final ops = WeldEngagementPolicy.preparation(parameters, channels);
    ops.push(MotionOp.MoveJ(MoveTarget.JointTarget(this.curves[0].q[0].copy()), MotionOptions(), Blend.ExactStop));
    lengths = [for (path in problem.sections) path.length()];
    seamOffsets = [];
    var seamProgress = 0.0;
    for (i in 0...phases.length) {
      seamOffsets.push(seamProgress);
      if (phases[i] == Weld) seamProgress += lengths[i];
    }
    sectionOps = [];
    var engaged = false;
    var finalWeld = -1;
    var ignition = -1;
    for (i in 0...problem.sections.length) {
      final phase = phases[i];
      final path = problem.sections[i];
      if (phase == Weld && !engaged) {
        ignition = ops.length + 2;
        for (op in WeldEngagementPolicy.ignition(parameters, channels, recovering)) ops.push(op);
        engaged = true;
      }
      if (phase == Burnback) {
        for (op in WeldEngagementPolicy.crater(parameters, channels)) ops.push(op);
      }
      sectionOps.push(ops.length);
      if (phase == Weld) finalWeld = ops.length;
      final events = phase == Burnback ? [PathEvent(path.length(), channels.arc, EventValue.Digital(false))] : [];
      final feed = if (phase == Weld) parameters.travelSpeed else if (phase == Burnback)
        Math.max(WeldPathPlanner.LIFT / parameters.burnback,
        0.01) else path.primitives[0].speedLimit();
      ops.push(MotionOp.FollowPath(path, path.frameId, feed, events));
    }
    ignitionOp = ignition;
    lastWeldOp = finalWeld;
    program = MotionProgram(ops);
  }

  /** Pure progress mapping; barriers use the adopted compilation's block
   * metadata. Air/lift travel never counts toward deposited seam distance. */
  public function progress(compiled:CompiledProgram,
      current:materia.motion.robot.ManipulatorProgress,
      completed:Bool = false):WeldPathProgress {
    if (compiled == null || current == null) throw "Weld progress requires its compilation and motion cursor";
    final end = problem.fullSeamLength;
    final start = problem.startDistance;
    if (completed) return WeldPathProgress(Complete, end);
    final section = sectionOps.indexOf(current.op);
    if (section >= 0) {
      final distance = Math.max(0.0, Math.min(lengths[section], current.pathDistance));
      return switch phases[section] {
        case Approach:
          WeldPathProgress(Approaching, start);
        case Weld:
          WeldPathProgress(Depositing, Math.min(end, start + seamOffsets[section] + distance));
        case Burnback:
          WeldPathProgress(BurningBack, end);
        case Retreat:
          WeldPathProgress(Retreating, end);
      };
    }
    if (current.barrier != null) {
      return switch current.barrier {
        case WaitInput(_, _, _):
          WeldPathProgress(WaitingForArc, start);
        case Dwell(_):
          var welded = false;
          for (block in 0...Math.min(compiled.blocks.length,
            current.block + 1).toInt()) {
            for (op in compiled.blocks[block].opIndices) {
              final index = sectionOps.indexOf(op);
              if (index >= 0 && phases[index] == Weld) welded = true;
            }
          }
          WeldPathProgress(welded ? FillingCrater : Pooling, welded ? end : start);
      };
    }
    if (current.op >= ignitionOp
      && current.op < firstWeldOp()) {
      return WeldPathProgress(current.op == ignitionOp ? WaitingForArc : Pooling,
        start);
    }
    if (current.op > lastWeldOp) return WeldPathProgress(FillingCrater, end);
    return WeldPathProgress(Approaching, start);
  }
  function firstWeldOp():Int {
    for (i in 0...phases.length) {
      if (phases[i] == Weld) return sectionOps[i];
    }
    throw "Weld program has no deposition section";
  }

  /** One compiler pass, including generated entry, drive/task/clearance checks
   * and rates derived from the final timed deposition sections. */
  public function compile(compiler:ProgramCompiler,
      group:KinematicGroup,
      start:Array<Float>,
      planId:Int64,
      ?clearance:ClearanceWorld,
      ?configuration:materia.motion.kinematics.SixAxisConfiguration):CompiledProgram
    return compileProgram(compiler, group, start, planId, clearance, configuration, program);

  /** Retain the checked selection through the approach, ending at rest before
   * ignition so measured tracking can acquire the arm exclusively. */
  public function compileApproach(compiler:ProgramCompiler,
      group:KinematicGroup,
      start:Array<Float>,
      planId:Int64,
      ?clearance:ClearanceWorld,
      ?configuration:materia.motion.kinematics.SixAxisConfiguration):CompiledProgram
    return compileProgram(compiler, group, start, planId, clearance, configuration,
      MotionProgram(program.ops.slice(0, ignitionOp - 2)));

  function compileProgram(compiler:ProgramCompiler,
      group:KinematicGroup,
      start:Array<Float>,
      planId:Int64,
      clearance:Null<ClearanceWorld>,
      configuration:Null<materia.motion.kinematics.SixAxisConfiguration>,
      source:MotionProgram):CompiledProgram {
    final checking = StructuredJointPathPlanner(group,
      null,
      null,
      clearance,
      {contactPose: problem.contact, contactGuard: problem.contactNeighborhood});
    final selected = SelectedJointPathPlanner(compiler.solver, checking, problem.sections, curves);
    final execution = compiler.withJointPathPlanner(selected);
    final quantity = this.quantity;
    final sectionOps = this.sectionOps.copy();
    final phases = this.phases.copy();
    final channel = channels.wireSpeed;
    // Cartesian corner paths retain drive-limited timing; redundant serial
    // paths must already sustain the process feed after drive-aware refinement.
    final fixedProcessFeed = !(materia.motion.robot.BranchIk.of(group) is materia.motion.robot.CartesianAnalyticIk);
    execution.requireFeasiblePath = op -> {
      final section = sectionOps.indexOf(op);
      return fixedProcessFeed && section >= 0 && phases[section] == Weld;
    };
    final lastOp = lastWeldOp;
    final endRate = this.endRate;
    final overlap = this.coveredPrefix;
    final seamOffsets = this.seamOffsets.copy();
    execution.pathEventSchedule = (op, offset, last, distances, times, events) -> {
      final section = sectionOps.indexOf(op);
      return section < 0 || phases[section] != Weld ? events : ProcessRateSchedule.timedSection({
        channel: channel,
        quantity: quantity,
        endRate: endRate,
        coveredPrefix: Math.max(0.0, Math.min(lengths[section], overlap - seamOffsets[section])),
        maintenanceRate: materia.process.tool.WeldArcModel.MIN_WIRE_SPEED
      },
        distances,
        times,
        events,
        op == lastOp && last);
    };
    final began = std.time.Clock.unixTime();
    final compiled = execution.compile(configuration == null ? source : MotionProgram(source.ops, configuration),
      start,
      planId);
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1") {
      final rows:Array<std.json.JsonValue> = [];
      for (block in compiled.blocks) {
        for (i in 0...block.plans.length) {
          final section = sectionOps.indexOf(block.opIndices[i]);
          rows.push(std.json.JsonValue.Object(std.json.JsonObject.of([
            std.json.JsonField("op", std.json.JsonValue.Integer(std.Int64.ofInt(block.opIndices[i]))),
            std.json.JsonField("phase",
              std.json.JsonValue.Text(section < 0 ? "entry/dwell" : '${phases[section]}')),
            std.json.JsonField("lengthMetres", std.json.JsonValue.Number(block.pathLengths[i])),
            std.json.JsonField("durationSeconds", std.json.JsonValue.Number(block.plans[i].durationSeconds))
          ])));
        }
      }
      println("PROCESS_PATH_WELD_CLOCK " + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        std.json.JsonField("compileSeconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - began)),
        std.json.JsonField("authoredTravelSpeed", std.json.JsonValue.Number(problem.plan.parameters.travelSpeed)),
        std.json.JsonField("sections", std.json.JsonValue.List(rows)),
        std.json.JsonField("maxVelocity",
          std.json.JsonValue.List([for (v in compiler.maxVelocity) std.json.JsonValue.Number(v)])),
        std.json.JsonField("maxAcceleration",
          std.json.JsonValue.List([for (v in compiler.maxAcceleration) std.json.JsonValue.Number(v)]))
      ]))));
    }
    return compiled;
  }
}

/** Explicit engagement state and authored deposited distance for recovery. */
class WeldPathProgress {
  public function new(public final phase:WeldExecutionPhase, public final seamDistance:Float) {}
}
enum WeldExecutionPhase {
  Approaching;
  WaitingForArc;
  Pooling;
  Depositing;
  FillingCrater;
  BurningBack;
  Retreating;
  Complete;
}
