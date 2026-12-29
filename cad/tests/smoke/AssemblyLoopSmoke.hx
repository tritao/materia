import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;

/** Closure solving on small planar mechanisms, in millimetres. */
class AssemblyLoopSmoke {
  public static function run():Void {
    final fourBar = AssemblyState(fourBarDefinition(2200, null, null, 1.4));
    final result = fourBar.solveClosures(["coupler", "rocker"]);
    check(result.converged && result.status == "converged" && result.degreesOfFreedom == 0,
      'four-bar closes (${result.status})');
    check(fourBar.joint("crank") == 0.6, "the driving crank is not moved");
    fourBar.checkClosures();

    final slider = AssemblyState(sliderCrankDefinition());
    check(slider.solveClosures(["rod", "slide"]).converged, "slider-crank closes through its prismatic joint");
    slider.checkClosures();

    final chain = AssemblyState(fixedChainDefinition());
    final welded = chain.solveClosures(["j1", "j2", "j3"]);
    check(welded.converged && welded.degreesOfFreedom == 0, "a fixed closure pins a three-link chain");
    chain.checkClosures();

    final impossible = AssemblyState(fourBarDefinition(5000, null, null, 1.4));
    final failed = impossible.solveClosures(["coupler", "rocker"]);
    check(!failed.converged && failed.status != "converged" && failed.closureIds.join(",") == "pin",
      "an unclosable loop fails and names its closure");
    check(impossible.joint("coupler") == 0.2 && impossible.joint("rocker") == 1.4,
      "a failed solve leaves the state untouched");

    final limited = AssemblyState(fourBarDefinition(2200, 1.8, 2.0, 1.9));
    final blocked = limited.solveClosures(["coupler", "rocker"]);
    check(blocked.status == "limit-blocked", 'a limit in the way reports limit-blocked (${blocked.status})');
    check(limited.joint("rocker") == 1.9, "a limit-blocked solve leaves the state untouched");

    checkDrivers();
    checkReports();
    throws(() -> fourBar.solveClosures(["pin"]), "a closure joint cannot be a dependent coordinate");
    throws(() -> fourBar.solveClosures(["coupler", "coupler"]), "dependent coordinates must be distinct");
  }

  public static function frame(x:Float, y:Float, z:Float, angle:Float = 0.0):AssemblyFrame return AssemblyFrame(x,
    y, z, 0, 0, Math.sin(angle / 2), Math.cos(angle / 2));

  public static function bar(id:String, length:Float):AssemblyComponentDefinition return {
    id: id,
    connectors: [{name: "a", frame: frame(0, 0, 0)}, {name: "b", frame: frame(length, 0, 0)}]
  };

  public static function joint(spec:SmokeJointSpec):KinematicJoint return {
    id: spec.id,
    type: spec.type,
    role: spec.role,
    parent: spec.parent,
    parentConnector: spec.parentConnector,
    child: spec.child,
    childConnector: spec.childConnector,
    axis: spec.alongX == true ? AssemblyVector(1.0, 0.0, 0.0) : AssemblyVector(0.0, 0.0, 1.0),
    limits: {lower: spec.lower, upper: spec.upper, velocity: null, effort: null},
    defaultValue: spec.value
  };

  public static function definition(id:String, parts:Array<AssemblyComponentDefinition>,
      joints:Array<KinematicJoint>):AssemblyDefinition return {
        schemaVersion: AssemblyDefinitionCodec.VERSION,
        id: id,
        lengthUnit: "mm",
        definitions: parts,
        occurrences: [for (part in parts) {
          id: part.id, definition: part.id, initialPose: frame(0, 0, 0)
        }],
        joints: joints
      };

  /** Ground pivots 2000 apart, crank 1000 (driven), coupler, rocker 1500. */
  public static function fourBarDefinition(coupler:Float,
      lower:Null<Float>, upper:Null<Float>, rocker:Float):AssemblyDefinition return definition("four-bar",
    [bar("ground", 2000), bar("crank", 1000), bar("coupler", coupler), bar("rocker", 1500)],
    [
      joint({
        id: "crank",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Tree,
        parent: "ground",
        parentConnector: "a",
        child: "crank",
        childConnector: "a",
        value: 0.6
      }),
      joint({
        id: "coupler",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Tree,
        parent: "crank",
        parentConnector: "b",
        child: "coupler",
        childConnector: "a",
        value: 0.2
      }),
      joint({
        id: "rocker",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Tree,
        parent: "ground",
        parentConnector: "b",
        child: "rocker",
        childConnector: "a",
        value: rocker,
        lower: lower,
        upper: upper
      }),
      joint({
        id: "pin",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Closure,
        parent: "coupler",
        parentConnector: "b",
        child: "rocker",
        childConnector: "b",
        value: 0.0
      })
    ]);

  public static function sliderCrankDefinition():AssemblyDefinition return definition("slider-crank",
    [bar("ground", 0), bar("crank", 500), bar("rod", 1500), bar("slider", 0)],
    [
      joint({
        id: "crank",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Tree,
        parent: "ground",
        parentConnector: "a",
        child: "crank",
        childConnector: "a",
        value: 0.9
      }),
      joint({
        id: "rod",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Tree,
        parent: "crank",
        parentConnector: "b",
        child: "rod",
        childConnector: "a",
        value: -0.5
      }),
      joint({
        id: "slide",
        type: AssemblyJointType.Prismatic,
        role: AssemblyJointRole.Tree,
        parent: "ground",
        parentConnector: "b",
        child: "slider",
        childConnector: "a",
        value: 1500,
        lower: 0,
        upper: 3000,
        alongX: true
      }),
      joint({
        id: "pin",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Closure,
        parent: "rod",
        parentConnector: "b",
        child: "slider",
        childConnector: "a",
        value: 0.0
      })
    ]);

  /** Three links welded at their tip to a ground connector placed where q = (0.5, -0.9, 0.7) puts it. */
  public static function fixedChainDefinition():AssemblyDefinition {
    final lengths = [800.0, 600.0, 400.0];
    final q = [0.5, -0.9, 0.7];
    var x = 0.0;
    var y = 0.0;
    var angle = 0.0;
    for (i in 0...3) {
      angle += q[i];
      x += lengths[i] * Math.cos(angle);
      y += lengths[i] * Math.sin(angle);
    }
    final ground:AssemblyComponentDefinition = {
      id: "ground",
      connectors: [{name: "a", frame: frame(0, 0, 0)}, {name: "b", frame: frame(x, y, 0, angle)}]
    };
    return definition("fixed-chain",
      [ground, bar("l1", 800), bar("l2", 600), bar("l3", 400)],
      [
        joint({
          id: "j1",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "ground",
          parentConnector: "a",
          child: "l1",
          childConnector: "a",
          value: 0.45
        }),
        joint({
          id: "j2",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "l1",
          parentConnector: "b",
          child: "l2",
          childConnector: "a",
          value: -0.8
        }),
        joint({
          id: "j3",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "l2",
          parentConnector: "b",
          child: "l3",
          childConnector: "a",
          value: 0.6
        }),
        joint({
          id: "weld",
          type: AssemblyJointType.Fixed,
          role: AssemblyJointRole.Closure,
          parent: "l3",
          parentConnector: "b",
          child: "ground",
          childConnector: "b",
          value: 0.0
        })
      ]);
  }

  static function withDriven(definition:AssemblyDefinition, index:Int):AssemblyDefinition {
    final joint = definition.joints[index];
    definition.joints[index] = {
      id: joint.id,
      type: joint.type,
      role: joint.role,
      parent: joint.parent,
      parentConnector: joint.parentConnector,
      child: joint.child,
      childConnector: joint.childConnector,
      axis: joint.axis,
      limits: joint.limits,
      defaultValue: joint.defaultValue,
      closureTolerance: joint.closureTolerance,
      driven: true,
      includePath: joint.includePath,
      passive: joint.passive,
      stop: joint.stop,
      biasForce: joint.biasForce
    };
    return definition;
  }

  /** Closure solves carry a diagnosis: planar loops built from 3D closures show consistent redundant rows. */
  static function checkReports():Void {
    final driven = withDriven(fourBarDefinition(2200, null, null, 1.4), 0);
    final closed = AssemblyState(driven).solveClosures();
    check(closed.report != null && groups(closed.report) == "redundant(pin)-3",
      'a planar four-bar has three out-of-plane closure rows, satisfied: ${groups(closed.report)}');
    final impossible = withDriven(fourBarDefinition(5000, null, null, 1.4), 0);
    final failed = AssemblyState(impossible).solveClosures();
    check(failed.status == "conflicting" && failed.report != null
      && failed.report.conflictingOwners().join(",") == "pin",
      'an unclosable four-bar is conflicting at its pin: ${failed.status} ${groups(failed.report)}');
    check(!closed.degenerate, "an ordinary four-bar pose is not degenerate");

    // Authored exactly at its toggle (coupler folded over the rocker): generically rigid, singular here.
    final tipX = 1000 * Math.cos(0.6);
    final tipY = 1000 * Math.sin(0.6);
    final reach = Math.sqrt((2000 - tipX) * (2000 - tipX) + tipY * tipY);
    final heading = Math.atan2(-tipY, 2000 - tipX);
    final toggle = withDriven(fourBarDefinition(reach + 1500, null, null, heading), 0);
    final j1 = toggle.joints[1];
    toggle.joints[1] = {
      id: j1.id,
      type: j1.type,
      role: j1.role,
      parent: j1.parent,
      parentConnector: j1.parentConnector,
      child: j1.child,
      childConnector: j1.childConnector,
      axis: j1.axis,
      limits: j1.limits,
      defaultValue: heading - 0.6,
      closureTolerance: j1.closureTolerance,
      driven: j1.driven,
      includePath: j1.includePath,
      passive: j1.passive,
      stop: j1.stop,
      biasForce: j1.biasForce
    };
    final atToggle = AssemblyState(toggle).solveClosures();
    check(atToggle.converged && atToggle.degenerate && groups(atToggle.report) == "redundant(pin)-3",
      'a four-bar at its toggle is degenerate, with the general diagnosis: ${atToggle.degenerate} ${groups(atToggle.report)}');

    final excavator = AssemblyState(ProceduralExcavatorAssembly.buildDefinition()).solveClosures();
    check(excavator.converged && excavator.report != null
      && excavator.report.conflictingOwners().length == 0 && excavator.report.redundantOwners().length == 4,
      'the excavator\'s four closures are consistent and redundant only by design: ${groups(excavator.report)}');
  }

  static function groups(report:Null<materia.kinematics.solve.ConstraintDiagnosis.DiagnosisReport>):String return report
    == null
    ? "none" : [for (group in report.dependencyGroups) group.toString()].join(" ");

  /** Driven joints are inputs; the dependent coordinates of every loop are derived from them. */
  static function checkDrivers():Void {
    final free = AssemblyState(fourBarDefinition(2200, null, null, 1.4));
    check(free.dependentJoints().join(",") == "crank,coupler,rocker",
      'with nothing driven, every loop joint is dependent: ${free.dependentJoints()}');

    final driven = withDriven(fourBarDefinition(2200, null, null, 1.4), 0);
    final fourBar = AssemblyState(driven);
    check(fourBar.dependentJoints().join(",") == "coupler,rocker",
      'a driven crank leaves coupler and rocker: ${fourBar.dependentJoints()}');
    final result = fourBar.solveClosures();
    check(result.converged && result.degreesOfFreedom == 0 && fourBar.joint("crank") == 0.6,
      "the derived dependents close the four-bar without moving the driver");

    final slider = withDriven(sliderCrankDefinition(), 0);
    check(AssemblyState(slider).dependentJoints().join(",") == "rod,slide",
      "a driven crank leaves the rod and the slide");

    final excavator = AssemblyState(ProceduralExcavatorAssembly.buildDefinition());
    // The old hand-written list spelled these "boom-cylinder-…" and was filtered by name, so the cylinders were
    // silently never dependent; deriving them from the loops cannot miss one.
    check(excavator.dependentJoints().join(",")
      == "link-one-hinge,link-two-hinge,Boom-cylinder-hinge,Boom-cylinder-slide,"
      + "Stick-cylinder-hinge,Stick-cylinder-slide,Bucket-cylinder-hinge,Bucket-cylinder-slide",
      'the excavator derives its links and cylinders from its driven hinges: ${excavator.dependentJoints()}');

    final decoded = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(driven));
    check(decoded.joints[0].driven == true && decoded.joints[1].driven != true,
      "the codec keeps which joints are driven");
    final document = materia.cad.parametric.Document();
    final fromDocument =
      materia.cad.parametric.AssemblyDocuments
      .toDefinition(materia.cad.parametric.AssemblyDocuments.fromDefinition(document,
      driven));
    // Documents return joints sorted by id.
    final drivenIds = [for (joint in fromDocument.joints) if (joint.driven == true) joint.id];
    check(drivenIds.join(",") == "crank", 'assembly documents keep which joints are driven: $drivenIds');
    document.close();

    final closureDriven = withDriven(fourBarDefinition(2200, null, null, 1.4), 3);
    throws(() -> AssemblyDefinitionCodec.validate(closureDriven), "a closure cannot be driven");
    final baseCoupled = withDriven(fourBarDefinition(2200, null, null, 1.4), 2);
    final coupledDriven:AssemblyDefinition = {
      schemaVersion: baseCoupled.schemaVersion,
      id: baseCoupled.id,
      lengthUnit: baseCoupled.lengthUnit,
      definitions: baseCoupled.definitions,
      occurrences: baseCoupled.occurrences,
      joints: baseCoupled.joints,
      couplings: [{id: "gear", source: "crank", target: "rocker", ratio: 1, offset: 0.8}],
      assemblies: baseCoupled.assemblies,
      exposedConnectors: baseCoupled.exposedConnectors,
      mates: baseCoupled.mates,
      actuators: baseCoupled.actuators,
      encoders: baseCoupled.encoders,
      elasticNetworks: baseCoupled.elasticNetworks,
      sensors: baseCoupled.sensors,
      switches: baseCoupled.switches
    };
    throws(() -> AssemblyDefinitionCodec.validate(coupledDriven), "a coupling target cannot be driven");
  }

  static function check(value:Bool, label:String):Void {
    if (!value) throw label;
  }

  static function throws(action:() -> Void, label:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    if (!threw) throw label;
  }
}

/** Parameters for building a planar smoke-test kinematic joint. */
typedef SmokeJointSpec = {
  id:String,
  type:AssemblyJointType,
  role:AssemblyJointRole,
  parent:String,
  parentConnector:String,
  child:String,
  childConnector:String,
  value:Float,
  ?lower:Float,
  ?upper:Float,
  ?alongX:Bool
}
