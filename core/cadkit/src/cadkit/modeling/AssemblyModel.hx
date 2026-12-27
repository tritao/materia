package cadkit.modeling;

import materia.assembly.AssemblyCodec;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.LengthUnit;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** One occurrence and connector name naming one side of an assembly joint. */
typedef AssemblyJointEnd = {
  occurrence:String,
  connector:String
}

/** Optional efficiency, compliance, backlash, drag, assumption, and calibration settings for a joint coupling. */
typedef AssemblyCouplingOptions = {
  ?efficiency:Float,
  ?stiffness:Float,
  ?backlash:Float,
  ?drag:Float,
  ?assumed:Array<String>,
  ?assumptions:Array<materia.assembly.AssemblyDefinition.QuantityAssumption>,
  ?dampingRatio:Float,
  ?stiffnessLaw:Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring>,
  ?calibration:materia.assembly.BeltCalibration
}

/** Records an assembly definition and solves its poses lazily through AssemblyState. */
class AssemblyModel {
  final data:AssemblyDefinition;
  final couplings:Array<materia.assembly.AssemblyDefinition.AssemblyJointCoupling> = [];
  final actuators:Array<materia.assembly.AssemblyDefinition.AssemblyActuator> = [];
  final encoders:Array<materia.assembly.AssemblyDefinition.AssemblyEncoder> = [];
  final sensors:Array<materia.assembly.AssemblyDefinition.AssemblySensor> = [];
  final switches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch> = [];
  final elasticNetworks:Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork> = [];
  final byId:Map<String, AssemblyComponentOccurrence> = [];
  final components:Map<String, AssemblyComponentDefinition> = [];
  final attached:Map<String, Bool> = [];
  var solved:Null<AssemblyState> = null;
  public final metresPerUnit:Float;

  public function new(public final lengthUnit:String = "mm") {
    this.metresPerUnit = LengthUnit.metresPerUnit(lengthUnit);
    data = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "assembly",
      lengthUnit: lengthUnit,
      definitions: [],
      occurrences: [],
      joints: [],
      couplings: couplings
    };
  }

  public function add(id:String, ?pose:AssemblyFrame):Void {
    if (id == null || id == "" || byId.exists(id)) throw 'Duplicate assembly instance "$id"';
    final initialPose = pose ?? AssemblyFrames.identity();
    AssemblyCodec.validateFrame(initialPose);
    final component:AssemblyComponentDefinition = {id: id, connectors: []};
    final occurrence:AssemblyComponentOccurrence = {id: id, definition: id, initialPose: initialPose};
    data.definitions.push(component);
    data.occurrences.push(occurrence);
    components.set(id, component);
    byId.set(id, occurrence);
    solved = null;
  }

  public function connector(id:String, name:String, frame:AssemblyFrame):Void {
    final component = requireComponent(id);
    if (name == null || name == "") throw "Assembly connector needs a name";
    for (existing in component.connectors) {
      if (existing.name == name) throw 'Duplicate connector "$id/$name"';
    }
    AssemblyCodec.validateFrame(frame);
    component.connectors.push({name: name, frame: frame});
    solved = null;
  }

  public function pose(id:String):AssemblyFrame {
    require(id);
    return solvedState().worldPose(id);
  }

  public function worldPoint(id:String, connectorName:String):{x:Float, y:Float, z:Float} {
    final frame = requireConnector(id, connectorName);
    return AssemblyFrames.transformPoint(pose(id), frame.x, frame.y, frame.z);
  }

  function replaceOccurrence(id:String, next:AssemblyComponentOccurrence):Void {
    for (i in 0...data.occurrences.length) {
      if (data.occurrences[i].id == id) {
        data.occurrences[i] = next;
        byId.set(id, next);
        return;
      }
    }
  }

  function replaceJoint(id:String, next:materia.assembly.AssemblyDefinition.KinematicJoint):Void {
    for (i in 0...data.joints.length) {
      if (data.joints[i].id == id) {
        data.joints[i] = next;
        return;
      }
    }
  }

  /**
    Fixes root instance `id` where it stands: mates (`AssemblyMateSolver`, the editor's mate drags) never move it.
    An instance a joint carries cannot be grounded, nor can a grounded one hang from a joint.
   */
  public function ground(id:String):Void {
    final occurrence = require(id);
    if (attached.exists(id)) throw 'Joint-owned instance "$id" cannot be grounded';
    replaceOccurrence(id, {
      id: occurrence.id,
      definition: occurrence.definition,
      initialPose: occurrence.initialPose,
      assembly: occurrence.assembly,
      grounded: true,
      includePath: occurrence.includePath,
      visible: occurrence.visible,
      groupPath: occurrence.groupPath,
      selectionKinds: occurrence.selectionKinds,
      includeFolder: occurrence.includeFolder
    });
  }

  public function place(id:String, pose:AssemblyFrame):Void {
    if (attached.exists(id)) throw 'Joint-owned instance "$id" cannot be placed independently';
    AssemblyCodec.validateFrame(pose);
    final occurrence = require(id);
    replaceOccurrence(id, {
      id: occurrence.id,
      definition: occurrence.definition,
      initialPose: pose,
      assembly: occurrence.assembly,
      grounded: occurrence.grounded,
      includePath: occurrence.includePath,
      visible: occurrence.visible,
      groupPath: occurrence.groupPath,
      selectionKinds: occurrence.selectionKinds,
      includeFolder: occurrence.includeFolder
    });
    solved = null;
  }

  /**
    The child pose makes its named connector coincide with the parent joint frame. A joint that closes a loop
    becomes a closure instead (see `mateOnAxis`).
   */
  public function mate(id:String,
      kind:String,
      parent:String,
      parentConnector:String,
      child:String,
      childConnector:String,
      value:Float = 0):Void {
    mateOnAxis(id, kind, {occurrence: parent, connector: parentConnector},
      {occurrence: child, connector: childConnector}, AssemblyVector(0, 1, 0), value);
  }

  /**
    Creates a joint with an explicit unit axis in the parent connector frame: a tree joint, or a closure when
    the child already hangs from a joint or is an ancestor of the parent (the joint closes a loop). A closure
    has no coordinate of its own, so its value must be 0.
   */
  public function mateOnAxis(id:String,
      kind:String,
      parent:AssemblyJointEnd,
      child:AssemblyJointEnd,
      axis:AssemblyVector,
      value:Float = 0,
      ?limits:AssemblyJointLimits):Void {
    final parentId = parent.occurrence;
    final parentConnector = parent.connector;
    final childId = child.occurrence;
    final childConnector = child.connector;
    require(parentId);
    require(childId);
    if (attached.exists(childId) || isAncestor(childId, parentId) || AssemblyDefinitionCodec.closureOnlyType(kind)) {
      if (value != 0) throw 'Joint "$id" closes a loop, so it has no coordinate of its own; its value must be 0';
      constrainOnAxis(id, kind, parent, child, axis, null, limits);
      return;
    }
    if (!validJointKind(kind)) throw 'Unsupported assembly joint "$kind"';
    if (!Math.isFinite(value)) throw "Assembly joint value must be finite";
    if (kind == "fixed" && value != 0) throw "Fixed assembly joints do not have a coordinate";
    validateAxis(axis);
    validateLimits(limits, value);
    requireConnector(parentId, parentConnector);
    requireConnector(childId, childConnector);
    if (require(childId).grounded == true) throw 'Grounded instance "$childId" cannot hang from joint "$id"';
    attached.set(childId, true);
    data.joints.push({
      id: id,
      type: kind,
      role: AssemblyJointRole.Tree,
      parent: parentId,
      parentConnector: parentConnector,
      child: childId,
      childConnector: childConnector,
      defaultValue: value,
      axis: axis,
      limits: limits ?? noLimits()
    });
    solved = null;
  }

  /**
    Marks a movable tree joint as an input of the mechanism (a motor, a cylinder): closure solves never move it,
    and the other movable joints on its loops follow it.
   */
  public function drive(jointId:String, driven:Bool = true):Void {
    for (joint in data.joints) {
      if (joint.id == jointId) {
        if (joint.role != AssemblyJointRole.Tree || !AssemblyDefinitionCodec.hasCoordinate(joint.type))
          throw 'Assembly joint "$jointId" is not a movable tree joint';
        if (driven && joint.passive == true) throw 'Passive assembly joint "$jointId" cannot be driven';
        replaceJoint(jointId, {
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
          driven: driven ? true : null,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: joint.stop,
          biasForce: joint.biasForce
        });
        solved = null;
        return;
      }
    }
    throw 'Missing assembly joint "$jointId"';
  }

  /** Declare physical motion without host position control or a power-on hold. */
  public function setPassive(jointId:String, passive:Bool = true):Void {
    for (joint in data.joints) {
      if (joint.id == jointId) {
        if (joint.role != AssemblyJointRole.Tree || !AssemblyDefinitionCodec.hasCoordinate(joint.type)
          || (passive && joint.driven == true)) {
          throw 'Assembly joint "$jointId" cannot be passive';
        }
        replaceJoint(jointId, {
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
          driven: joint.driven,
          includePath: joint.includePath,
          passive: passive ? true : null,
          stop: joint.stop,
          biasForce: joint.biasForce
        });
        solved = null;
        return;
      }
    }
    throw 'Missing assembly joint "$jointId"';
  }

  /** Give a bounded moving joint its authored mechanical end-stop response. */
  public function setJointStop(jointId:String, stop:materia.assembly.AssemblyJointStop):Void {
    AssemblyDefinitionCodec.validateStop(stop, jointId);
    for (joint in data.joints) {
      if (joint.id == jointId) {
        if (joint.role != AssemblyJointRole.Tree || !AssemblyDefinitionCodec.hasCoordinate(joint.type)
          || joint.limits.lower == null || joint.limits.upper == null || joint.limits.lower
          >= joint.limits.upper) {
          throw 'Assembly joint "$jointId" needs bounded tree travel for its end stops';
        }
        replaceJoint(jointId, {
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
          driven: joint.driven,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: {timeConstantSec: stop.timeConstantSec, dampingRatio: stop.dampingRatio},
          biasForce: joint.biasForce
        });
        solved = null;
        return;
      }
    }
    throw 'Missing assembly joint "$jointId"';
  }

  /**
    Sets the constant force (N, or N m on a turning joint) along movable tree joint `jointId`'s positive coordinate that
    no controller commands, such as a counterbalance; zero removes it.
   */
  public function setJointBias(jointId:String, force:Float):Void {
    if (!Math.isFinite(force)) throw 'Assembly joint "$jointId" needs a finite bias force';
    for (joint in data.joints) {
      if (joint.id == jointId) {
        if (joint.role != AssemblyJointRole.Tree || !AssemblyDefinitionCodec.hasCoordinate(joint.type))
          throw 'Assembly joint "$jointId" cannot carry a bias force';
        replaceJoint(jointId, {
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
          driven: joint.driven,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: joint.stop,
          biasForce: force == 0 ? null : force
        });
        solved = null;
        return;
      }
    }
    throw 'Missing assembly joint "$jointId"';
  }

  /** Records a closure; its residual is checked against solved poses on read. */
  public function constrain(id:String,
      kind:String,
      parent:String,
      parentConnector:String,
      child:String,
      childConnector:String,
      ?tolerance:Float):Void {
    constrainOnAxis(id, kind, {occurrence: parent, connector: parentConnector},
      {occurrence: child, connector: childConnector}, AssemblyVector(0, 1, 0), tolerance);
  }

  /** Records a closure using its explicit unit axis in the parent connector frame. */
  public function constrainOnAxis(id:String,
      kind:String,
      parent:AssemblyJointEnd,
      child:AssemblyJointEnd,
      axis:AssemblyVector,
      ?tolerance:Float,
      ?limits:AssemblyJointLimits):Void {
    if (!validJointKind(kind)) throw 'Unsupported assembly joint "$kind"';
    validateAxis(axis);
    if (tolerance != null
      && (!Math.isFinite(tolerance) || tolerance < 0)) {
      throw "Assembly tolerance must be finite and nonnegative";
    }
    validateLimits(limits, 0);
    requireConnector(parent.occurrence, parent.connector);
    requireConnector(child.occurrence, child.connector);
    final joint:materia.assembly.AssemblyDefinition.KinematicJoint = {
      id: id,
      type: kind,
      role: AssemblyJointRole.Closure,
      parent: parent.occurrence,
      parentConnector: parent.connector,
      child: child.occurrence,
      childConnector: child.connector,
      defaultValue: 0,
      axis: axis,
      limits: limits ?? noLimits(),
      closureTolerance: tolerance
    };
    data.joints.push(joint);
    solved = null;
  }

  /**
   * Couples a target coordinate to a source using target = source × ratio + offset. `options.efficiency`
   * is the share of power the coupling passes on, such as a lead screw's; null means lossless.
   * `options.stiffness` (force per unit of source travel) with its `options.dampingRatio` (of critical damping; null is critical), `options.backlash` (lost motion in the source's units)
   * and `options.drag` (constant resisting effort at the target) describe a compliant or loose drive; null
   * means rigid, tight and free-running.
   */
  public function couple(id:String,
      source:String,
      target:String,
      ratio:Float,
      offset:Float = 0,
      ?options:AssemblyCouplingOptions):Void {
    final calibration = options?.calibration;
    final stiffnessLaw = options?.stiffnessLaw;
    final assumed = options?.assumed;
    final assumptions = options?.assumptions;
    final coupling:materia.assembly.AssemblyDefinition.AssemblyJointCoupling = {
      id: id,
      source: source,
      target: target,
      ratio: ratio,
      offset: offset,
      efficiency: options?.efficiency,
      stiffness: options?.stiffness,
      calibration: calibration == null ? null : materia.assembly.BeltCalibration.BeltCalibrations.copy(calibration,
        key -> key),
      stiffnessLaw: stiffnessLaw == null
        ? null : materia.assembly.AssemblyDefinitionFlattener.copyComplianceLaw(stiffnessLaw,
        key -> key),
      dampingRatio: options?.dampingRatio,
      backlash: options?.backlash,
      drag: options?.drag,
      assumed: assumed != null && assumed.length > 0 ? [for (label in assumed) label] : null,
      assumptions: assumptions != null && assumptions.length > 0 ? [for (entry in assumptions) {
        quantity: entry.quantity, label: entry.label
      }] : null
    };
    couplings.push(coupling);
    solved = null;
  }

  /** Puts a motor on joint `joint`: its usable effort and rate, in the joint's units, and rotor inertia. */
  public function actuate(id:String,
      joint:String,
      maxEffort:Float,
      maxRate:Float,
      ?rotorInertia:Float,
      ?fullStepsPerRevolution:Float):Void {
    final actuator:materia.assembly.AssemblyDefinition.AssemblyActuator = {
      id: id,
      joint: joint,
      maxEffort: maxEffort,
      maxRate: maxRate,
      rotorInertia: rotorInertia,
      fullStepsPerRevolution: fullStepsPerRevolution
    };
    actuators.push(actuator);
  }

  /**
   * Puts a motor on a joint with everything a drive records: its kind (stepper or servo), torque-speed
   * curve, torques, speeds and encoder counts, as `AssemblyActuator` names them.
   */
  public function actuateDrive(actuator:materia.assembly.AssemblyDefinition.AssemblyActuator):Void {
    actuators.push(materia.assembly.AssemblyDefinitionFlattener.copyActuator(actuator,
      actuator.id,
      actuator.joint,
      ""));
  }

  /**
   * Puts an encoder on a joint: `kind` is "incremental" or "absolute", `counts` per revolution on a turning joint
   * and per millimetre on a sliding one. An encoder on a motor's joint is motor-side, and on a joint the load
   * moves through a drive it is load-side.
   */
  public function addEncoder(encoder:materia.assembly.AssemblyDefinition.AssemblyEncoder):Void {
    encoders.push(materia.assembly.AssemblyDefinitionFlattener.copyEncoder(encoder, encoder.id, encoder.joint));
  }

  /** Adds a native discrete sensor in the current assembly format. */
  public function addSensor(sensor:materia.assembly.AssemblyDefinition.AssemblySensor):Void {
    sensors.push(materia.assembly.AssemblyDefinitionFlattener.copySensor(sensor, sensor.id, ""));
  }

  /** Add a geometry-derived switch record; the definition codec validates its references. */
  public function addSwitch(contact:materia.assembly.AssemblyDefinition.AssemblySwitch):Void {
    switches.push(switch JsonWire.decode<materia.assembly.AssemblyDefinition.AssemblySwitch>(JsonWire.encode(contact)) {
      case Ok(copied): copied;
      case Err(error): throw WireFailure(error);
    });
  }

  /** Add derived span energies separately from nominal motion couplings. */
  public function addElasticNetwork(network:materia.assembly.AssemblyDefinition.AssemblyElasticNetwork):Void {
    elasticNetworks.push(materia.assembly.AssemblyDefinitionFlattener.copyElasticNetwork(network, id -> id));
  }

  /** Exports reusable definitions and explicit tree/closure semantics. */
  public function definition(id:String = "assembly"):AssemblyDefinition {
    final raw:AssemblyDefinition = {
      schemaVersion: data.schemaVersion,
      id: id,
      lengthUnit: data.lengthUnit,
      definitions: data.definitions,
      occurrences: data.occurrences,
      joints: data.joints,
      couplings: couplings,
      assemblies: data.assemblies,
      exposedConnectors: data.exposedConnectors,
      mates: data.mates,
      actuators: actuators.length > 0 ? actuators : null,
      encoders: encoders.length > 0 ? encoders : null,
      elasticNetworks: elasticNetworks.length > 0 ? elasticNetworks : null,
      sensors: sensors.length > 0 ? sensors : null,
      switches: switches.length > 0 ? switches : null
    };
    final copy:AssemblyDefinition = switch JsonWire.decode<AssemblyDefinition>(JsonWire.encode(raw)) {
      case Ok(copied): copied;
      case Err(error): throw WireFailure(error);
    };
    AssemblyDefinitionCodec.validate(copy);
    return copy;
  }

  public function initialState(?definitionId:String):AssemblyState return AssemblyState(definition(definitionId
    ?? data.id));

  /** Returns an independent default solve after checking closure tolerances. */
  public function solve():AssemblyState {
    final state = solvedState();
    return AssemblyState(state.definition, state.record());
  }

  function solvedState():AssemblyState {
    if (solved != null) return solved;
    final state = initialState();
    state.checkClosures();
    solved = state;
    return state;
  }

  /** Whether `ancestor` lies on `occurrence`'s tree path to its root (or is it). */
  function isAncestor(ancestor:String, occurrence:String):Bool {
    var current:Null<String> = occurrence;
    while (current != null) {
      if (current == ancestor) return true;
      var next:Null<String> = null;
      for (joint in data.joints) {
        if (joint.role == AssemblyJointRole.Tree && joint.child == current) {
          next = joint.parent;
          break;
        }
      }
      current = next;
    }
    return false;
  }

  function require(id:String):AssemblyComponentOccurrence {
    final instance = byId.get(id);
    if (instance == null) throw 'Missing assembly instance "$id"';
    return instance;
  }
  function requireComponent(id:String):AssemblyComponentDefinition {
    require(id);
    final component = components.get(id);
    if (component == null) throw 'Missing assembly component "$id"';
    return component;
  }
  function requireConnector(id:String, name:String):AssemblyFrame {
    for (connector in requireComponent(id).connectors) {
      if (connector.name == name) return connector.frame;
    }
    throw 'Missing assembly connector "$id/$name"';
  }

  static function validJointKind(kind:String):Bool return kind == "fixed" || kind == "revolute"
    || kind == "continuous" || kind == "prismatic" || AssemblyDefinitionCodec.closureOnlyType(kind);

  static function validateAxis(axis:AssemblyVector):Void {
    if (axis == null || !Math.isFinite(axis.x) || !Math.isFinite(axis.y)
      || !Math.isFinite(axis.z) || Math.abs(Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z) - 1)
      > 1e-5) {
      throw "Assembly joint axis must be a finite unit vector";
    }
  }

  static function validateLimits(limits:Null<AssemblyJointLimits>, value:Float):Void {
    if (limits == null) return;
    if (limits.jerk != null && (!Math.isFinite(limits.jerk.maximum)
      || limits.jerk.maximum < 0 || limits.jerk.source == null || limits.jerk.source.trim()
      == "")) {
      throw "Assembly joint jerk needs a finite nonnegative ceiling and nonempty source";
    }
    if ((limits.lower != null && !Math.isFinite(limits.lower)) || (limits.upper != null && !Math.isFinite(limits.upper))
      || (limits.velocity != null && (!Math.isFinite(limits.velocity) || limits.velocity < 0)) || (limits.effort != null
      && (!Math.isFinite(limits.effort) || limits.effort < 0)) || (limits.rackingTolerance != null
      && (!Math.isFinite(limits.rackingTolerance) || limits.rackingTolerance <= 0)) || (limits.overtravel != null
      && (!Math.isFinite(limits.overtravel) || limits.overtravel < 0)) || (limits.acceleration != null
      && (!Math.isFinite(limits.acceleration) || limits.acceleration < 0)) || (limits.lower != null
      && limits.upper != null && limits.lower > limits.upper) || (limits.lower != null && value < limits.lower)
      || (limits.upper != null && value > limits.upper) || !materia.assembly.JointDetents.valid(limits.detents,
      limits.lower,
      limits.upper)) {
      throw "Assembly joint limits or default value are invalid";
    }
  }

  static function noLimits():AssemblyJointLimits return {lower: null, upper: null, velocity: null, effort: null};
}
