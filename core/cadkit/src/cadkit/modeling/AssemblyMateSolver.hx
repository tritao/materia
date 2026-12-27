package cadkit.modeling;

import cadkit.modeling.AssemblySolve.AssemblySolveOptions;
import cadkit.modeling.AssemblySolve.AssemblySolveSettings;
import kinematicskit.ClosureTask;
import kinematicskit.KinematicProblem;
import kinematicskit.KinematicState;
import kinematicskit.RootMotion;
import kinematicskit.solve.ConstraintDiagnosis;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointCoordinate;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyRootPose;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

typedef AssemblyMateSolveOptions = AssemblySolveOptions;

/** Fields used to construct an `AssemblyMateSolveResult`. */
typedef AssemblyMateSolveResultData = {
  status:String,
  converged:Bool,
  iterations:Int,
  unsatisfied:Array<String>,
  message:String,
  report:DiagnosisReport,
  degenerate:Bool,
  implied:Array<String>,
  movable:Array<String>,
  freeRoots:Array<String>,
  rootPoses:Array<AssemblyRootPose>,
  jointCoordinates:Array<AssemblyJointCoordinate>
}

/** Outcome of placing an assembly's parts by its mates (see `AssemblyMateSolver`). */
class AssemblyMateSolveResult {
  public final status:String;
  public final converged:Bool;
  public final iterations:Int;
  /** Mates and closures outside tolerance; empty on success. */
  public final unsatisfied:Array<String>;
  public final message:String;
  /** The mates' and closures' diagnosis: what is still free, redundant or conflicting (owners are their IDs). */
  public final report:DiagnosisReport;
  /** The mates are dependent only at the solved placement (see `AssemblySolveOutcome.degenerate`); `report` is a nearby one's. */
  public final degenerate:Bool;
  /**
    Mates and closures that add nothing (`AssemblyClosureDiagnosis.impliedOwners`): what to tell a user is
    redundant. `report.redundantOwners()` also lists overlapping ones, such as a planar and a coaxial mate
    that both hold one axis, which is how such pairs are meant to be used.
   */
  public final implied:Array<String>;
  /** Occurrences the mates still let move (a free root, or a part on a movable joint that is still free), when converged. */
  public final movable:Array<String>;
  /** Occurrences the solve could move as whole parts, in definition order. */
  public final freeRoots:Array<String>;
  /** Solved poses of the free roots and coordinates of the joints the mates reached. */
  public final rootPoses:Array<AssemblyRootPose>;
  public final jointCoordinates:Array<AssemblyJointCoordinate>;

  public function new(data:AssemblyMateSolveResultData) {
    this.status = data.status;
    this.converged = data.converged;
    this.iterations = data.iterations;
    this.unsatisfied = data.unsatisfied;
    this.message = data.message;
    this.report = data.report;
    this.degenerate = data.degenerate;
    this.implied = data.implied;
    this.movable = data.movable;
    this.freeRoots = data.freeRoots;
    this.rootPoses = data.rootPoses;
    this.jointCoordinates = data.jointCoordinates;
  }

  /** The solved placement as a configuration of `definition` (its other coordinates stay at their defaults). */
  public function state(definition:AssemblyDefinition):AssemblyStateRecord {
    final record:AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: definition.id,
      jointCoordinates: jointCoordinates.copy(),
      rootPoses: rootPoses.copy()
    };
    AssemblyDefinitionCodec.validateState(definition, record);
    return record;
  }
}

/*
	Places parts by their mates (plan C4.3). Every root occurrence except the
	grounded ones (or, when none is grounded, the first root) is a free rigid
	body; the movable joints between a mated occurrence and its root that are
	neither driven nor coupled may move too. Mates and joint closures are all
	equalities, solved by Levenberg-Marquardt in its Levenberg mode (the
	problem is usually under-determined: mates rarely fix everything), then
	diagnosed: the report's degrees of freedom are what the mates leave free.
*/
/** Fields used to construct an `AssemblyMateSetup`. */
typedef AssemblyMateSetupData = {
  flat:AssemblyDefinition,
  kinematics:AssemblyKinematics,
  problem:KinematicProblem,
  dofs:Array<Int>,
  freeRoots:Array<String>,
  seed:KinematicState,
  settings:AssemblySolveSettings,
  scale:Float
}

/**
  What a mate solve works on (see `AssemblyMateSolver.setup`): the flattened definition and its kinematics, the
  problem of every mate and closure over what may move, the seed state, and the solve settings.
 */
class AssemblyMateSetup {
  public final flat:AssemblyDefinition;
  public final kinematics:AssemblyKinematics;
  /** Mates and closures as equalities, over the reached joints and the free roots. */
  public final problem:KinematicProblem;
  /** The movable joint coordinates (model DOF indices). */
  public final dofs:Array<Int>;
  /** Root occurrences the solve moves as rigid bodies. */
  public final freeRoots:Array<String>;
  public final seed:KinematicState;
  public final settings:AssemblySolveSettings;
  /** The assembly's characteristic length (see `AssemblySolve.scale`). */
  public final scale:Float;

  public function new(data:AssemblyMateSetupData) {
    this.flat = data.flat;
    this.kinematics = data.kinematics;
    this.problem = data.problem;
    this.dofs = data.dofs;
    this.freeRoots = data.freeRoots;
    this.seed = data.seed;
    this.settings = data.settings;
    this.scale = data.scale;
  }

  /** The free root poses and movable coordinates of `state`, as a solve reports them. */
  public function placement(state:KinematicState):{
    rootPoses:Array<AssemblyRootPose>,
    jointCoordinates:Array<AssemblyJointCoordinate>
  } {
    final model = kinematics.model;
    return {
      rootPoses: [for (id in freeRoots) {
        occurrence: id, pose: AssemblyFrames.fromTransform(state.rootPose(kinematics.body(id)))
      }],
      jointCoordinates: [for (dof in dofs) {
        joint: model.dofId(dof), value: state.q[dof]
      }]
    };
  }
}

class AssemblyMateSolver {
  public static function solve(definition:AssemblyDefinition,
      ?state:AssemblyStateRecord,
      ?options:AssemblyMateSolveOptions):AssemblyMateSolveResult {
    final setup = setup(definition, state, options);
    final problem = setup.problem;
    final kinematics = setup.kinematics;
    final model = kinematics.model;
    final dofs = setup.dofs;
    final freeRoots = setup.freeRoots;
    final scale = setup.scale;
    // Mates are usually under-determined, hence Levenberg's damping. A witness placement: nudge everything the
    // mates move (by a fixed uneven pattern, so the nudges do not cancel) and place the parts again.
    final outcome = AssemblySolve.run(problem,
      setup.seed, setup.settings, scale, true, (solved, sign) -> {
        var nudged = solved.copy(), k = 0;
        for (dof in dofs) {
          nudged.q[dof] += sign * nudge(k++) * (model.dofIsAngular(dof) ? 1 : scale);
        }
        for (id in freeRoots) {
          final body = kinematics.body(id), pose = AssemblyFrames.fromTransform(nudged.rootPose(body));
          final hx = sign * nudge(k + 3) / 2, hy = sign * nudge(k + 4) / 2, hz = sign * nudge(k + 5) / 2;
          final norm = Math.sqrt(1 + hx * hx + hy * hy + hz * hz);
          final turn = AssemblyFrames.compose(pose,
            AssemblyFrame(sign * nudge(k) * scale, sign * nudge(k + 1) * scale, sign * nudge(k + 2) * scale,
            hx / norm, hy / norm, hz / norm, 1 / norm));
          k += 6;
          nudged.setRootPose(body, AssemblyFrames.toTransform(turn));
        }
        return nudged;
      });
    final solution = outcome.solution;
    final report = outcome.report;
    final redundant = report.redundantOwners();
    final implied = (outcome.status == "converged"
      && redundant.length > 0) ? AssemblyClosureDiagnosis.impliedOwners(problem,
      solution.state,
      scale,
      redundant) : [];
    final message = switch outcome.status {
      case "converged":
        final free = report.degreesOfFreedom
          == 0 ? "the mates place every part" : 'the mates leave ${report.degreesOfFreedom} degrees of freedom';
        outcome.degenerate ? free + " (the solved placement is singular)" : free;
      case "conflicting":
        "the mates cannot all hold; see the report's conflicting groups";
      case "limit-blocked":
        "joint limits stop the mates from closing";
      default:
        "the mate solve ran out of iterations while still improving";
    };
    final movable = outcome.status == "converged" && report.degreesOfFreedom > 0 ? movableOccurrences(setup,
      solution.state) : [];
    final placed = setup.placement(solution.state);
    return AssemblyMateSolveResult({
      status: outcome.status,
      converged: solution.converged(),
      iterations: solution.iterations,
      unsatisfied: solution.unsatisfied(),
      message: message,
      report: report,
      degenerate: outcome.degenerate,
      implied: implied,
      movable: movable,
      freeRoots: freeRoots,
      rootPoses: placed.rootPoses,
      jointCoordinates: placed.jointCoordinates
    });
  }

  /**
    The problem a mate solve or drag works on. Every root occurrence except the grounded ones (or, when none is
    grounded, the first root) is a free rigid body; the movable joints between a mated occurrence and its root
    that are neither driven nor coupled may move too.
   */
  public static function setup(definition:AssemblyDefinition,
      ?state:AssemblyStateRecord,
      ?options:AssemblyMateSolveOptions):AssemblyMateSetup {
    AssemblyDefinitionCodec.validate(definition);
    if (state != null) AssemblyDefinitionCodec.validateState(definition, state);
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final flatState = state == null ? null : AssemblyDefinitionFlattener.flattenState(definition, state);
    final kinematics = AssemblyKinematics.compile(flat, true);
    final model = kinematics.model;
    final settings = AssemblySolve.settings(flat.lengthUnit, options);
    final roots = AssemblyDefinitionCodec.rootOccurrences(flat);
    final rootIds = [for (occurrence in flat.occurrences) if (roots.exists(occurrence.id)) occurrence];
    final grounded = [for (occurrence in rootIds) if (occurrence.grounded == true) occurrence.id];
    if (grounded.length == 0 && rootIds.length > 0) grounded.push(rootIds[0].id);
    final freeRoots = [for (occurrence in rootIds) if (!grounded.contains(occurrence.id)) occurrence.id];
    final dofs = reachedDofs(flat, model);
    final seed = KinematicState(model);
    if (flatState != null) {
      for (coordinate in flatState.jointCoordinates) {
        final dof = model.dofIndex(coordinate.joint);
        if (dof >= 0) seed.q[dof] = coordinate.value;
      }
      for (root in flatState.rootPoses) {
        seed.setRootPose(kinematics.body(root.occurrence),
          AssemblyFrames.toTransform(root.pose));
      }
    }
    final problem = KinematicProblem(model).setActiveDofs(dofs);
    for (id in freeRoots) problem.setRootMotion(kinematics.body(id), RootMotion.Floating);
    for (closure in 0...model.closureCount()) {
      problem.add(ClosureTask(model,
        closure,
        settings.positionTolerance,
        settings.angularTolerance));
    }
    return AssemblyMateSetup({
      flat: flat,
      kinematics: kinematics,
      problem: problem,
      dofs: dofs,
      freeRoots: freeRoots,
      seed: seed,
      settings: settings,
      scale: AssemblySolve.scale(flat)
    });
  }

  /**
    `state` with `rootPoses` and `jointCoordinates` written over it: a solve's or drag's placement as a
    configuration of `definition` that keeps every coordinate the mates did not move.
   */
  public static function merge(definition:AssemblyDefinition,
      state:AssemblyStateRecord,
      rootPoses:Array<AssemblyRootPose>,
      jointCoordinates:Array<AssemblyJointCoordinate>):AssemblyStateRecord {
    final coordinates = [for (coordinate in state.jointCoordinates) {
      joint: coordinate.joint, value: coordinate.value
    }];
    for (solved in jointCoordinates) {
      var found = false;
      for (i in 0...coordinates.length) {
        if (coordinates[i].joint == solved.joint) {
          coordinates[i] = {joint: coordinates[i].joint, value: solved.value};
          found = true;
        }
      }
      if (!found) coordinates.push({joint: solved.joint, value: solved.value});
    }
    final poses = [for (root in state.rootPoses) {
      occurrence: root.occurrence, pose: root.pose
    }];
    for (solved in rootPoses) {
      var found = false;
      for (i in 0...poses.length) {
        if (poses[i].occurrence == solved.occurrence) {
          poses[i] = {occurrence: poses[i].occurrence, pose: solved.pose};
          found = true;
        }
      }
      if (!found) poses.push({occurrence: solved.occurrence, pose: solved.pose});
    }
    final record:AssemblyStateRecord = {
      schemaVersion: state.schemaVersion,
      definition: state.definition,
      jointCoordinates: coordinates,
      rootPoses: poses
    };
    AssemblyDefinitionCodec.validateState(definition, record);
    return record;
  }

  /** The occurrences a still-free column moves: through a free root's block, or a free joint on their chain. */
  static function movableOccurrences(setup:AssemblyMateSetup, state:KinematicState):Array<String> {
    final freedom = AssemblyClosureDiagnosis.columnFreedom(setup.problem, state, setup.scale);
    final layout = setup.problem.layout();
    final kinematics = setup.kinematics;
    final model = kinematics.model;
    final freeColumn = (column:Int) -> freedom[column] > ConstraintDiagnosis.FREE_TOLERANCE;
    final result:Array<String> = [];
    for (occurrence in setup.flat.occurrences) {
      final body = kinematics.body(occurrence.id);
      var moves = false;
      final block = layout.blockOfRoot[model.bodyRoot[body]];
      if (block >= 0) {
        final firstColumn = layout.rootColumns[block];
        for (k in 0...kinematicskit.JacobianLayout.columnsFor(layout.rootModes[block])) {
          if (freeColumn(firstColumn
            + k)) {
            moves = true;
          }
        }
      }
      for (joint in model.bodyChain[body]) {
        for (term in model.jointTermStart[joint]...model.jointTermStart[joint + 1]) {
          final column = layout.columnOfDof[model.jointTermDof[term]];
          if (column >= 0 && freeColumn(column)) moves = true;
        }
      }
      if (moves) result.push(occurrence.id);
    }
    return result;
  }

  /** The k-th witness nudge: `AssemblySolve.WITNESS_STEP` times one of 1, 0.6, 0.8, cycling. */
  static function nudge(k:Int):Float return AssemblySolve.WITNESS_STEP * [1.0, 0.6, 0.8][k % 3];

  /**
    `definition` with each solved free root's initial pose and each reached
    joint's default value replaced by the solve: the design-time placement.
    Only for definitions without nested assemblies (a nested member's pose
    is not an occurrence of the root definition).
   */
  public static function place(definition:AssemblyDefinition, result:AssemblyMateSolveResult):AssemblyDefinition {
    if (definition.assemblies != null && definition.assemblies.length
      > 0) {
      throw "Placing mates into a definition with nested assemblies is not supported; use the solve's state instead";
    }
    final copy = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(definition));
    final occurrences = [for (occurrence in copy.occurrences) {
      var nextPose = occurrence.initialPose;
      for (root in result.rootPoses) {
        if (occurrence.id == root.occurrence) nextPose = root.pose;
      }
      nextPose == occurrence.initialPose ? occurrence : {
        id: occurrence.id,
        definition: occurrence.definition,
        assembly: occurrence.assembly,
        initialPose: nextPose,
        grounded: occurrence.grounded,
        includePath: occurrence.includePath,
        visible: occurrence.visible,
        groupPath: occurrence.groupPath,
        selectionKinds: occurrence.selectionKinds,
        includeFolder: occurrence.includeFolder
      };
    }];
    final joints = [for (joint in copy.joints) {
      var nextValue = joint.defaultValue;
      for (coordinate in result.jointCoordinates) {
        if (joint.id == coordinate.joint) nextValue = coordinate.value;
      }
      nextValue == joint.defaultValue ? joint : {
        id: joint.id,
        type: joint.type,
        role: joint.role,
        parent: joint.parent,
        parentConnector: joint.parentConnector,
        child: joint.child,
        childConnector: joint.childConnector,
        defaultValue: nextValue,
        axis: joint.axis,
        limits: joint.limits,
        closureTolerance: joint.closureTolerance,
        driven: joint.driven,
        passive: joint.passive,
        stop: joint.stop,
        biasForce: joint.biasForce,
        includePath: joint.includePath
      };
    }];
    final placed:AssemblyDefinition = {
      schemaVersion: copy.schemaVersion,
      id: copy.id,
      lengthUnit: copy.lengthUnit,
      definitions: copy.definitions,
      occurrences: occurrences,
      joints: joints,
      couplings: copy.couplings,
      mates: copy.mates,
      assemblies: copy.assemblies,
      exposedConnectors: copy.exposedConnectors,
      actuators: copy.actuators,
      encoders: copy.encoders,
      sensors: copy.sensors,
      switches: copy.switches,
      elasticNetworks: copy.elasticNetworks
    };
    AssemblyDefinitionCodec.validate(placed);
    return placed;
  }

  /** Movable tree joints between each mate's occurrences and their roots that are neither driven nor coupled. */
  static function reachedDofs(flat:AssemblyDefinition, model:kinematicskit.KinematicModel):Array<Int> {
    final parentJoint = Map<String, KinematicJoint>();
    for (joint in flat.joints) {
      if (joint.role == AssemblyJointRole.Tree) parentJoint.set(joint.child, joint);
    }
    final coupled = Map<String, Bool>();
    if (flat.couplings != null) {
      for (coupling in flat.couplings) coupled.set(coupling.target, true);
    }
    final reached = Map<String, Bool>();
    if (flat.mates != null) {
      for (mate in flat.mates) {
        for (start in [mate.first, mate.second]) {
          var current:Null<String> = start;
          while (current != null) {
            final joint = parentJoint.get(current);
            if (joint == null) break;
            reached.set(joint.id, true);
            current = joint.parent;
          }
        }
      }
    }
    final dofs:Array<Int> = [];
    for (joint in flat.joints) {
      if (reached.exists(joint.id)
        && AssemblyDefinitionCodec.hasCoordinate(joint.type) && joint.driven != true
        && !coupled.exists(joint.id) && model.dofIndex(joint.id) >= 0) {
        dofs.push(model.dofIndex(joint.id));
      }
    }
    return dofs;
  }
}
