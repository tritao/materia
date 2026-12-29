import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyKinematics;
import materia.kinematics.ClosureTask;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.kinematics.LevenbergMarquardt;
import materia.kinematics.solve.JacobianCheck;

/**
  Every mate kind compiles to closure rows that a solve can satisfy and that
  match central differences. The mated part hangs from ground on three slides
  and three hinges, so its pose is plain joint coordinates.
 */
class MateRowsSmoke {
  public static function run():Void {
    for (kind in [
      AssemblyMateKind.Coincident,
      AssemblyMateKind.Coaxial,
      AssemblyMateKind.Planar,
      AssemblyMateKind.Parallel,
      AssemblyMateKind.Perpendicular,
      AssemblyMateKind.Distance,
      AssemblyMateKind.Angle,
      AssemblyMateKind.Lock
    ]) {
      final value:Null<Float> = switch kind {
        case AssemblyMateKind.Planar:
          15.0;
        case AssemblyMateKind.Distance:
          120.0;
        case AssemblyMateKind.Angle:
          0.6;
        default:
          null;
      };
      solveAndCheck(kind, value);
    }
    // Angles 0 and π are two-row alignments, each settling on its own direction.
    for (angle in [0.0, Math.PI]) solveAndCheck(AssemblyMateKind.Angle, angle);
    checkCodec();
    checkNesting();
  }

  static function solveAndCheck(kind:AssemblyMateKind, value:Null<Float>):Void {
    final baseDef = floatingPart();
    final mate:AssemblyMate = {
      id: "mate",
      kind: kind,
      first: "ground",
      firstConnector: "g",
      second: "part",
      secondConnector: "p",
      axis: AssemblyVector(0, 0, 1),
      value: value
    };
    final definition:AssemblyDefinition = {
      schemaVersion: baseDef.schemaVersion,
      id: baseDef.id,
      lengthUnit: baseDef.lengthUnit,
      definitions: baseDef.definitions,
      occurrences: baseDef.occurrences,
      joints: baseDef.joints,
      couplings: baseDef.couplings,
      assemblies: baseDef.assemblies,
      exposedConnectors: baseDef.exposedConnectors,
      mates: [mate],
      actuators: baseDef.actuators,
      encoders: baseDef.encoders,
      elasticNetworks: baseDef.elasticNetworks,
      sensors: baseDef.sensors,
      switches: baseDef.switches
    };
    AssemblyDefinitionCodec.validate(definition);
    final model = AssemblyKinematics.compile(AssemblyDefinitionFlattener.flatten(definition), true).model;
    check(model.closureCount() == 1, '$kind compiles to one closure');
    final dofs = [for (dof in 0...model.dofCount()) dof];
    final problem = KinematicProblem(model).setActiveDofs(dofs).add(ClosureTask(model, 0, 1e-6, 1e-8));
    final seed = KinematicState(model);
    final solution = LevenbergMarquardt.solve(problem, seed, {
      maxIterations: 200,
      initialDamping: 1e-3,
      rankTolerance: 1e-8,
      translationScale: 100,
      levenberg: true
    });
    check(solution.converged(),
      '$kind ${value == null ? "" : ("" + value)} is satisfiable from a generic pose (${solution.status})');
    if (kind == AssemblyMateKind.Angle && value != null) {
      // The task reports the miss in radians, the opposite direction included.
      check(solution.tasks[0].orientationError <= 1e-8,
        'the angle $value holds: ${solution.tasks[0].orientationError}');
    }

    final snapshot = KinematicSnapshot(model);
    final rows = problem.rowCount();
    final width = problem.layout().width;
    final evaluate = (x:Array<Float>) -> {
      final trial = solution.state.copy();
      for (i in 0...dofs.length) trial.q[dofs[i]] = x[i];
      final residual = [for (_ in 0...rows) 0.0];
      final jacobian = [for (_ in 0...rows * width) 0.0];
      problem.evaluate(trial, snapshot, residual, jacobian);
      return {residual: residual, jacobian: jacobian};
    };
    // Tasks return residual −value with Jacobian ∂value/∂q; checked where the rows are exact (at the solution).
    final result = JacobianCheck.compare(x -> [for (r in evaluate(x).residual) -r],
      x -> evaluate(x).jacobian,
      [for (dof in dofs) solution.state.q[dof]],
      1e-5);
    if (!result.passed) throw '$kind mate rows: $result';
  }

  /** Ground, and a part reached through slides x, y, z and hinges z, y, x, starting away from any mate. */
  static function floatingPart():AssemblyDefinition {
    final links = ["sx", "sy", "sz", "rz", "ry", "part"];
    final definitions:Array<AssemblyComponentDefinition> = [{
      id: "ground",
      connectors: [{name: "a", frame: frame(0, 0, 0)}, {name: "g", frame: frame(100, 50, 25, 0.4)}]
    }];
    for (id in links) {
      definitions.push({
        id: id,
        connectors: id == "part" ? [
          {name: "a", frame: frame(0, 0, 0)},
          {name: "b", frame: frame(0, 0, 0)},
          {name: "p", frame: frame(30, 20, 10, -0.3)}
        ] : [
          {name: "a", frame: frame(0, 0, 0)},
          {name: "b", frame: frame(0, 0, 0)}
        ]
      });
    }
    final axes = [
      AssemblyVector(1.0, 0.0, 0.0),
      AssemblyVector(0.0, 1.0, 0.0),
      AssemblyVector(0.0, 0.0, 1.0),
      AssemblyVector(0.0, 0.0, 1.0),
      AssemblyVector(0.0, 1.0, 0.0),
      AssemblyVector(1.0, 0.0, 0.0)
    ];
    final starts = [5.0, -3.0, 2.0, 0.2, -0.15, 0.3];
    final parents = ["ground", "sx", "sy", "sz", "rz", "ry"];
    final joints:Array<KinematicJoint> = [for (i in 0...links.length) {
      id: "j" + i, type: i < 3 ? AssemblyJointType.Prismatic : AssemblyJointType.Revolute,
      role: AssemblyJointRole.Tree, parent: parents[i],
      parentConnector: i == 0 ? "a" : "b", child: links[i], childConnector: "a", axis: axes[i], limits: {
        lower: null,
        upper: null,
        velocity: null,
        effort: null
      }, defaultValue: starts[i]
    }];
    return {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "floating",
      lengthUnit: "mm",
      definitions: definitions,
      occurrences: [for (definition in definitions) {
        id: definition.id, definition: definition.id, initialPose: frame(0, 0, 0)
      }],
      joints: joints
    };
  }

  static function checkCodec():Void {
    final baseDef = floatingPart();
    final occ0 = baseDef.occurrences[0];
    baseDef.occurrences[0] = {
      id: occ0.id,
      definition: occ0.definition,
      initialPose: occ0.initialPose,
      assembly: occ0.assembly,
      grounded: true,
      includePath: occ0.includePath,
      visible: occ0.visible,
      groupPath: occ0.groupPath,
      selectionKinds: occ0.selectionKinds,
      includeFolder: occ0.includeFolder
    };
    final definition:AssemblyDefinition = {
      schemaVersion: baseDef.schemaVersion,
      id: baseDef.id,
      lengthUnit: baseDef.lengthUnit,
      definitions: baseDef.definitions,
      occurrences: baseDef.occurrences,
      joints: baseDef.joints,
      couplings: baseDef.couplings,
      assemblies: baseDef.assemblies,
      exposedConnectors: baseDef.exposedConnectors,
      mates: [{
        id: "seat",
        kind: AssemblyMateKind.Distance,
        first: "ground",
        firstConnector: "g",
        second: "part",
        secondConnector: "p",
        axis: AssemblyVector(0, 0, 1),
        value: 40
      }],
      actuators: baseDef.actuators,
      encoders: baseDef.encoders,
      elasticNetworks: baseDef.elasticNetworks,
      sensors: baseDef.sensors,
      switches: baseDef.switches
    };
    final decoded = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(definition));
    final decodedMates = decoded.mates;
    check(decodedMates != null
      && decodedMates.length == 1 && decodedMates[0].value == 40.0 && decoded.occurrences[0].grounded == true,
      "mates and grounded occurrences survive the codec");
    final invalid:Array<{label:String,
      change:(AssemblyMate) -> AssemblyMate}> = [
        {
          label: "a distance mate without a value",
          change: m -> {
            id: m.id,
            kind: m.kind,
            first: m.first,
            firstConnector: m.firstConnector,
            second: m.second,
            secondConnector: m.secondConnector,
            axis: m.axis
          }
        },
        {
          label: "a negative distance",
          change: m -> {
            id: m.id,
            kind: m.kind,
            first: m.first,
            firstConnector: m.firstConnector,
            second: m.second,
            secondConnector: m.secondConnector,
            axis: m.axis,
            value: -1
          }
        },
        {
          label: "a zero distance",
          change: m -> {
            id: m.id,
            kind: m.kind,
            first: m.first,
            firstConnector: m.firstConnector,
            second: m.second,
            secondConnector: m.secondConnector,
            axis: m.axis,
            value: 0
          }
        },
        {
          label: "an angle beyond π",
          change: m -> {
            id: m.id,
            kind: AssemblyMateKind.Angle,
            first: m.first,
            firstConnector: m.firstConnector,
            second: m.second,
            secondConnector: m.secondConnector,
            axis: m.axis,
            value: 4
          }
        },
        {
          label: "a missing connector",
          change: m -> {
            id: m.id,
            kind: m.kind,
            first: m.first,
            firstConnector: m.firstConnector,
            second: m.second,
            secondConnector: "nowhere",
            axis: m.axis,
            value: m.value
          }
        },
        {
          label: "a mate of a part with itself",
          change: m -> {
            id: m.id,
            kind: m.kind,
            first: m.first,
            firstConnector: m.firstConnector,
            second: "ground",
            secondConnector: m.secondConnector,
            axis: m.axis,
            value: m.value
          }
        },
        {
          label: "a mate id that is also a joint id",
          change: m -> {
            id: "j0",
            kind: m.kind,
            first: m.first,
            firstConnector: m.firstConnector,
            second: m.second,
            secondConnector: m.secondConnector,
            axis: m.axis,
            value: m.value
          }
        },
      ];
    for (entry in invalid) {
      final copy = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(definition));
      final copyMates = copy.mates;
      if (copyMates != null) copyMates[0] = entry.change(copyMates[0]);
      var threw = false;
      try AssemblyDefinitionCodec.validate(copy) catch (_:Exception) threw = true;
      check(threw, '${entry.label} is refused');
    }
  }

  /** A mate inside a nested assembly is scoped like its joints, and its connectors resolve through the nesting. */
  static function checkNesting():Void {
    final nested:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "nested",
      lengthUnit: "mm",
      definitions: [{id: "plate", connectors: [{name: "top", frame: frame(0, 0, 5)}]}],
      occurrences: [
        {id: "base", definition: "plate", initialPose: frame(0, 0, 0)},
        {id: "module", definition: "pair", assembly: "pair", initialPose: frame(50, 0, 0)}
      ],
      joints: [],
      assemblies: [{
        id: "pair",
        definitions: [{id: "block", connectors: [{name: "face", frame: frame(0, 0, 0)}]}],
        occurrences: [
          {id: "left", definition: "block", initialPose: frame(0, 0, 0)},
          {id: "right", definition: "block", initialPose: frame(10, 0, 0)}
        ],
        joints: [],
        mates: [{
          id: "flush",
          kind: AssemblyMateKind.Planar,
          first: "left",
          firstConnector: "face",
          second: "right",
          secondConnector: "face",
          axis: AssemblyVector(0, 0, 1)
        }],
        exposedConnectors: [{name: "face", occurrence: "left", connector: "face"}]
      }],
      mates: [{
        id: "seat",
        kind: AssemblyMateKind.Coincident,
        first: "base",
        firstConnector: "top",
        second: "module",
        secondConnector: "face",
        axis: AssemblyVector(0, 0, 1)
      }]
    };
    AssemblyDefinitionCodec.validate(nested);
    final flat = AssemblyDefinitionFlattener.flatten(nested);
    final flatMates = flat.mates ?? [];
    final mates = [for (mate in flatMates) mate.id
      + ":" + mate.first + "/" + mate.firstConnector + "-" + mate.second + "/" + mate.secondConnector];
    std.Comparison.sort(mates);
    check(mates.join(" ") == "module/flush:module/left/face-module/right/face seat:base/top-module/left/face",
      'nested mates are scoped and resolved: $mates');
  }

  static function frame(x:Float, y:Float, z:Float, angle:Float = 0.0):AssemblyFrame return AssemblyFrame(x, y, z,
    0, 0, Math.sin(angle / 2), Math.cos(angle / 2));

  static function check(value:Bool, label:String):Void {
    if (!value) throw label;
  }
}
