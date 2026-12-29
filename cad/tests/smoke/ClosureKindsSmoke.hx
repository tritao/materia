import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.cad.modeling.AssemblyKinematics;
import materia.cad.modeling.AssemblyState;
import materia.kinematics.ClosureTask;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.kinematics.solve.JacobianCheck;

/** Spherical, cylindrical and planar closures close real linkages, and their rows match central differences. */
class ClosureKindsSmoke {
  static function replaceJoint(definition:AssemblyDefinition,
      index:Int,
      ?type:AssemblyJointType,
      ?driven:Bool,
      ?axis:materia.assembly.AssemblyDefinition.AssemblyVector):Void {
    final joint = definition.joints[index];
    definition.joints[index] = {
      id: joint.id,
      type: type ?? joint.type,
      role: joint.role,
      parent: joint.parent,
      parentConnector: joint.parentConnector,
      child: joint.child,
      childConnector: joint.childConnector,
      axis: axis ?? joint.axis,
      limits: joint.limits,
      defaultValue: joint.defaultValue,
      closureTolerance: joint.closureTolerance,
      driven: driven ?? joint.driven,
      includePath: joint.includePath,
      passive: joint.passive,
      stop: joint.stop,
      biasForce: joint.biasForce
    };
  }

  public static function run():Void {
    // A four-bar pinned by a ball joint: the ball's out-of-plane row is redundant by design.
    final ball = AssemblyLoopSmoke.fourBarDefinition(2200, null, null, 1.4);
    replaceJoint(ball, 0, null, true);
    replaceJoint(ball, 3, AssemblyJointType.Spherical);
    solveAndCheck("spherical four-bar", ball, "redundant(pin)-1");

    // A slider on a rod, held on the ground's x line by a cylindrical closure.
    final slider = AssemblyLoopSmoke.definition("cylindrical-slider",
      [
        AssemblyLoopSmoke.bar("ground", 1500),
        AssemblyLoopSmoke.bar("crank", 500),
        AssemblyLoopSmoke.bar("rod", 1500),
        AssemblyLoopSmoke.bar("slider", 0)
      ],
      [
        AssemblyLoopSmoke.joint({
          id: "crank",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "ground",
          parentConnector: "a",
          child: "crank",
          childConnector: "a",
          value: 0.9
        }),
        AssemblyLoopSmoke.joint({
          id: "rod",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "crank",
          parentConnector: "b",
          child: "rod",
          childConnector: "a",
          value: -0.5
        }),
        AssemblyLoopSmoke.joint({
          id: "swivel",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "rod",
          parentConnector: "b",
          child: "slider",
          childConnector: "a",
          value: -0.4
        }),
        AssemblyLoopSmoke.joint({
          id: "guide",
          type: AssemblyJointType.Cylindrical,
          role: AssemblyJointRole.Closure,
          parent: "slider",
          parentConnector: "a",
          child: "ground",
          childConnector: "a",
          value: 0.0,
          alongX: true
        })
      ]);
    replaceJoint(slider, 0, null, true);
    solveAndCheck("cylindrical slider", slider, "redundant(guide)-2");
    // The same guide as a prismatic closure also holds the twist about the axis: one more row, zero in a plane.
    for (i in 0...slider.joints.length) {
      if (slider.joints[i].id == "guide")
        replaceJoint(slider, i, AssemblyJointType.Prismatic);
    }
    solveAndCheck("prismatic slider", slider, "redundant(guide)-3");

    // A three-link leg whose foot stands flat on a raised floor: a planar closure.
    final ground:AssemblyComponentDefinition = {
      id: "ground",
      connectors: [
        {name: "a", frame: AssemblyLoopSmoke.frame(0, 0, 0)},
        {name: "floor", frame: AssemblyLoopSmoke.frame(0, 300, 0)}
      ]
    };
    final leg = AssemblyLoopSmoke.definition("planar-leg",
      [
        ground,
        AssemblyLoopSmoke.bar("thigh", 1000),
        AssemblyLoopSmoke.bar("shin", 800),
        AssemblyLoopSmoke.bar("foot", 0)
      ],
      [
        AssemblyLoopSmoke.joint({
          id: "hip",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "ground",
          parentConnector: "a",
          child: "thigh",
          childConnector: "a",
          value: 0.6
        }),
        AssemblyLoopSmoke.joint({
          id: "knee",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "thigh",
          parentConnector: "b",
          child: "shin",
          childConnector: "a",
          value: -1.2
        }),
        AssemblyLoopSmoke.joint({
          id: "ankle",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "shin",
          parentConnector: "b",
          child: "foot",
          childConnector: "a",
          value: 0.5
        }),
        AssemblyLoopSmoke.joint({
          id: "stand",
          type: AssemblyJointType.Planar,
          role: AssemblyJointRole.Closure,
          parent: "ground",
          parentConnector: "floor",
          child: "foot",
          childConnector: "a",
          value: 0.0
        })
      ]);
    for (i in 0...leg.joints.length) {
      if (leg.joints[i].id == "stand")
        replaceJoint(leg, i, null, null, AssemblyVector(0, 1, 0));
    }
    replaceJoint(leg, 0, null, true);
    solveAndCheck("planar foot", leg, "redundant(stand)-1");

    final badTree = AssemblyLoopSmoke.fourBarDefinition(2200, null, null, 1.4);
    replaceJoint(badTree, 1, AssemblyJointType.Spherical);
    var threw = false;
    try AssemblyDefinitionCodec.validate(badTree) catch (_:Exception) threw = true;
    check(threw, "a spherical joint cannot be a tree joint");
  }

  /** Closes the loop from the driven joints, checks the diagnosis, then the closure rows at the solution. */
  static function solveAndCheck(label:String, definition:AssemblyDefinition, expectedGroups:String):Void {
    final state = AssemblyState(definition);
    final result = state.solveClosures();
    final groups = result.report
      == null ? "none" : [for (group in result.report.dependencyGroups) group.toString()].join(" ");
    check(result.converged && groups == expectedGroups, '$label closes (${result.status}, $groups)');
    state.checkClosures();

    final model = AssemblyKinematics.compile(AssemblyDefinitionFlattener.flatten(definition)).model;
    final dofs = [for (id in state.dependentJoints()) model.dofIndex(id)];
    final problem = KinematicProblem(model).setActiveDofs(dofs);
    for (closure in 0...model.closureCount()) problem.add(ClosureTask(model, closure, 1e-3, 1e-5));
    final base = KinematicState(model);
    for (dof in 0...model.dofCount()) base.q[dof] = state.joint(model.dofId(dof));
    final snapshot = KinematicSnapshot(model);
    final rows = problem.rowCount();
    final width = problem.layout().width;
    final evaluate = (x:Array<Float>) -> {
      final trial = base.copy();
      for (i in 0...dofs.length) trial.q[dofs[i]] = x[i];
      final residual = [for (_ in 0...rows) 0.0];
      final jacobian = [for (_ in 0...rows * width) 0.0];
      problem.evaluate(trial, snapshot, residual, jacobian);
      return {residual: residual, jacobian: jacobian};
    };
    // Tasks return residual −value with Jacobian ∂value/∂q, so the value is the negated residual.
    final check = JacobianCheck.compare(x -> [for (value in evaluate(x).residual) -value],
      x -> evaluate(x).jacobian,
      [for (dof in dofs) base.q[dof]],
      1e-5);
    if (!check.passed) throw '$label closure rows: $check';
  }

  static function check(value:Bool, label:String):Void {
    if (!value) throw label;
  }
}
