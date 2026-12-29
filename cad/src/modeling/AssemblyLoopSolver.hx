package materia.cad.modeling;

import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.cad.modeling.AssemblySolve.AssemblySolveOptions;
import materia.kinematics.ClosureTask;
import materia.kinematics.KinematicProblem;
import materia.kinematics.solve.ConstraintDiagnosis;

/** Tolerances and iteration settings for joint-coordinate loop solving (see `AssemblySolveOptions`). */
typedef AssemblyLoopSolveOptions = AssemblySolveOptions;

/** Fields used to construct an `AssemblyLoopSolveResult`. */
typedef AssemblyLoopSolveResultData = {
  status:String,
  converged:Bool,
  residual:Float,
  positionResidual:Float,
  angularResidual:Float,
  degreesOfFreedom:Int,
  iterations:Int,
  closureIds:Array<String>,
  message:String,
  ?report:DiagnosisReport,
  ?degenerate:Bool
}

/** Outcome of solving a set of assembly closure joints. */
class AssemblyLoopSolveResult {
  public final status:String;
  public final converged:Bool;
  /** Euclidean norm of all closure residuals after scaling by the requested tolerances. */
  public final residual:Float;
  public final positionResidual:Float;
  public final angularResidual:Float;
  public final degreesOfFreedom:Int;
  public final iterations:Int;
  /** Closure joint IDs that remain outside tolerance; empty on success. */
  public final closureIds:Array<String>;
  public final message:String;
  /**
    The closures' diagnosis over the dependent coordinates (see `ConstraintDiagnosis`). Owners are closure
    IDs; a planar linkage modelled with 3D closures shows its out-of-plane rows as satisfied (redundant by
    design) groups.
   */
  public final report:Null<DiagnosisReport>;
  /**
    The closures' dependency belongs to the solved pose only (a linkage at a toggle): at a nearby pose reached
    by nudging the driven joints, the rows are independent. `report` is then that pose's diagnosis.
   */
  public final degenerate:Bool;

  public function new(data:AssemblyLoopSolveResultData) {
    this.status = data.status;
    this.converged = data.converged;
    this.residual = data.residual;
    this.positionResidual = data.positionResidual;
    this.angularResidual = data.angularResidual;
    this.degreesOfFreedom = data.degreesOfFreedom;
    this.iterations = data.iterations;
    this.closureIds = data.closureIds.copy();
    this.message = data.message;
    this.report = data.report;
    this.degenerate = data.degenerate ?? false;
  }
}

/**
  Solves closed mechanisms by varying selected tree-joint coordinates. Other
  tree coordinates remain fixed and closure joints contribute geometric
  residuals; closure joints are never treated as additional FK edges. Runs
  `materia.kinematics.LevenbergMarquardt` on closure tasks with analytic Jacobians.
 */
class AssemblyLoopSolver {
  /**
    Adjusts only the named tree-joint coordinates. The supplied state is
    updated when all closure residuals meet tolerance; on failure it is left
    at its original configuration.
   */
  public static function solve(state:AssemblyState,
      dependentJointIds:Array<String>, ?options:AssemblyLoopSolveOptions):AssemblyLoopSolveResult {
    if (state == null) throw "Assembly loop solve needs a state";
    if (dependentJointIds == null
      || dependentJointIds.length == 0) {
      throw "Assembly loop solve needs at least one dependent tree joint";
    }
    final settings = AssemblySolve.settings(state.definition.lengthUnit, options);
    final kinematics = state.kinematicModel();
    final model = kinematics.model;
    if (model.closureCount() == 0) throw "Assembly loop solve needs at least one closure joint";

    final jointById = Map<String, KinematicJoint>();
    for (joint in state.definition.joints) jointById.set(joint.id, joint);
    final dofs:Array<Int> = [];
    final seen = Map<String, Bool>();
    for (id in dependentJointIds) {
      final joint = jointById.get(id);
      if (joint == null || joint.role != AssemblyJointRole.Tree || (joint.type != AssemblyJointType.Revolute
        && joint.type != AssemblyJointType.Continuous && joint.type != AssemblyJointType.Prismatic)
        || model.dofIndex(id) < 0) {
        throw 'Dependent assembly coordinate "$id" is not a movable tree joint';
      }
      if (seen.exists(id)) throw 'Dependent assembly coordinate "$id" is listed more than once';
      seen.set(id, true);
      dofs.push(model.dofIndex(id));
    }

    final problem = KinematicProblem(model).setActiveDofs(dofs);
    for (closure in 0...model.closureCount()) {
      problem.add(ClosureTask(model,
        closure,
        settings.positionTolerance,
        settings.angularTolerance));
    }
    final scale = AssemblySolve.scale(state.definition);
    // A witness pose of the same mechanism: nudge the inputs (the driven joints), close the loops again.
    final driven = [for (joint in state.definition.joints) if (joint.driven == true
      && model.dofIndex(joint.id) >= 0) model.dofIndex(joint.id)];
    final outcome = AssemblySolve.run(problem,
      state.kinematicSeed(), settings, scale, false, (solved, sign) -> {
        if (driven.length == 0) return null;
        final seed = solved.copy();
        for (dof in driven) seed.q[dof] += sign * AssemblySolve.WITNESS_STEP * (model.dofIsAngular(dof) ? 1 : scale);
        return seed;
      });
    final solution = outcome.solution;

    var positionResidual = 0.0;
    var angularResidual = 0.0;
    for (task in solution.tasks) {
      positionResidual = Math.max(positionResidual, task.positionError);
      angularResidual = Math.max(angularResidual, task.orientationError);
    }
    if (outcome.status == "converged") {
      for (dof in dofs) state.setJoint(model.dofId(dof), solution.state.q[dof]);
      return AssemblyLoopSolveResult({
        status: "converged",
        converged: true,
        residual: solution.residualNorm,
        positionResidual: positionResidual,
        angularResidual: angularResidual,
        degreesOfFreedom: solution.freeDofs,
        iterations: solution.iterations,
        closureIds: [],
        message: outcome.degenerate
          ? "assembly closures converged at a degenerate pose" : "assembly closures converged",
        report: outcome.report,
        degenerate: outcome.degenerate
      });
    }
    final message = switch outcome.status {
      case "limit-blocked":
        "joint limits blocked further motion before the closure tolerances were met";
      case "conflicting":
        "closure residuals stopped at a locally stationary configuration; this does not prove global inconsistency";
      default:
        "assembly loop solve exhausted its iteration limit while a local descent direction remained";
    };
    return AssemblyLoopSolveResult({
      status: outcome.status,
      converged: false,
      residual: solution.residualNorm,
      positionResidual: positionResidual,
      angularResidual: angularResidual,
      degreesOfFreedom: solution.freeDofs,
      iterations: solution.iterations,
      closureIds: solution.unsatisfied(),
      message: message,
      report: outcome.report
    });
  }
}
