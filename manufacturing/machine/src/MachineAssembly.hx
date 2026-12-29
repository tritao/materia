package materia.machine.assembly;

import materia.cad.InertiaTensor;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Vector;
import materia.machine.assembly.JointFasteners.FastenerDerivation;
import materia.machine.assembly.JointFasteners.FastenerOptions;
import materia.machine.assembly.MachineAssemblyDescription;
import materia.machine.assembly.MachineAssemblyDescription.BeltPathRecord;
import materia.machine.assembly.MachineAssemblyDescription.CylinderRecord;
import materia.machine.assembly.MachineAssemblyDescription.EncoderRecord;
import materia.machine.assembly.MachineAssemblyDescription.MotorRecord;
import materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord;
import materia.machine.component.Bom;
import materia.machine.component.BomItem;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineComponent;
import materia.machine.component.MassProperties;
import materia.machine.contracts.AxisDriveBuilder.AxisMateSpec;
import materia.machine.fluid.CylinderPhaseSpeeds;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.collections.ReadonlyArray;

typedef MachineAssemblyComponent = {
  var id:String;
  var component:MachineComponent;
}
typedef MachineAssemblyConnector = {
  var instanceId:String;
  var connectorName:String;
}
/** A port connection between two members, by member path. */
typedef MachinePortConnection = {
  var id:String;
  var fromInstance:String;
  var fromPort:String;
  var toInstance:String;
  var toPort:String;
}
typedef PortRef = {
  var instanceId:String;
  var portName:String;
}
typedef UpstreamResult = {
  var port:PortRef;
  var external:Bool;
}
typedef MachineSubassembly = {
  var id:String;
  var assembly:MachineAssembly;
  var pose:Null<AssemblyFrame>;
}
/** One box of a robot zone: its centre and half extents in millimetres, in the zone connector's frame. */
typedef RobotZoneBox = {
  var x:Float;
  var y:Float;
  var z:Float;
  var halfX:Float;
  var halfY:Float;
  var halfZ:Float;
}
/** BOM-only mass is a point-mass estimate, fixed or attached to a member. */
enum AssemblyBomMass {
  Unknown;
  Point(kg:Float, centreOfMass:Vector);
  Attached(kg:Float, instanceId:String, centreOfMass:Vector);
}
typedef MachineAssemblyMassProperties = {
  var mass:Float;
  var centreOfMass:Vector;
  /** Centroidal inertia in kg mm²; null if any component lacks inertia. */
  var inertia:Null<InertiaTensor>;
  var unaccounted:Array<String>;
  var unaccountedInertia:Array<String>;
}
/** Axis direction, closure tolerance, and optional limits for a closure constraint joint. */
typedef ConstraintAxisSpec = {
  axis:AssemblyVector,
  ?tolerance:Float,
  ?limits:AssemblyJointLimits
}
/** Optional compliance, offset, efficiency, and calibration properties for a joint coupling. */
typedef CouplingOptions = {
  ?offset:Float,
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
/** Optional gearbox, process velocity, and servo tuning parameters for `MachineAssembly.addMotor`. */
typedef MotorDriveOptions = {
  ?gearbox:String,
  ?processVelocity:materia.assembly.AssemblyDefinition.AssemblyProcessVelocityDrive,
  ?servoBandwidthHz:Float,
  ?servoDampingRatio:Float
}
/** Optional role, seed, drive joint, and post-homing limit flag for a physical trip switch. */
typedef TripSwitchOptions = {
  ?role:String,
  ?seed:Int,
  ?driveJoint:String,
  ?limitOnceReferenced:Bool
}

/**
 * A reusable machine assembly: MachineComponents, the subassemblies it includes, and how they are
 * mated, coupled, driven, wired and itemised. Checks and exports work on one flattened view built on
 * demand from `MechanicalAssembly`, `ServiceNetwork`, `DriveSystem`, and `AssemblyInventory`.
 */
class MachineAssembly {
  /** Current MachineKit assembly format; older descriptions must be regenerated. */
  public static inline final SCHEMA_VERSION:Int = 29;
  /** Findings from rebuilding sources; invalid transmissions remain available for repair. */
  public final diagnostics:Diagnostics = Diagnostics();
  internal final mechanical:MechanicalAssembly = MechanicalAssembly();
  internal final services:ServiceNetwork = ServiceNetwork();
  internal final drives:DriveSystem = DriveSystem();
  internal final inventory:AssemblyInventory = AssemblyInventory();
  final massByDefinition:Map<String, MassProperties> = [];
  var flatCache:Null<FlatAssembly>;
  internal final memberGroups:Map<String, String> = [];
  /** Includes that are their group: their members sit directly in it, without a folder named after the include. */
  internal final groupIncludes:Map<String, Bool> = [];
  internal var activeGroup:String = "Ungrouped";
  internal final designRequirementList:Array<materia.machine.design.DesignRequirement> = [];
  internal var fastenersDerived:Null<FastenerDerivation>;

  public function new() {}

  // Functional groups & requirements --------------------------------------------------------

  internal static function checkedGroup(path:String):String return MachineAssemblyMechanical.checkedGroup(path);
  public function group(path:String):Void activeGroup = checkedGroup(path);

  public function withGroup(path:String, build:() -> Void):Void {
    final previous = activeGroup;
    activeGroup = MachineAssemblyMechanical.checkedGroup(path);
    try build() catch (error:Exception) {
      activeGroup = previous;
      throw error;
    }
    activeGroup = previous;
  }

  public function assignGroup(id:String, path:String):Void MachineAssemblyMechanical.assignGroup(this, id, path);

  public function functionalGroups():Map<String, String> {
    final result:Map<String, String> = [];
    MachineAssemblyQueries.collectGroups(this, result, "", "");
    return result;
  }

  public function sets():Array<AssemblySets.AssemblySet> return AssemblySets.derive(definition());
  public function checkGroups():Diagnostics return MachineAssemblyQueries.checkGroups(this);
  public function addDesignRequirement(r:materia.machine.design.DesignRequirement):Void
    MachineAssemblyMechanical.addDesignRequirement(this, r);
  public function takeServiceRemoval(id:String):materia.machine.design.DesignRequirement
    return MachineAssemblyMechanical.takeServiceRemoval(this, id);
  public function addServicePrerequisites(id:String, off:Array<String>):Void
    MachineAssemblyMechanical.addServicePrerequisites(this, id, off);
  public function designRequirements():Array<materia.machine.design.DesignRequirement> return [for (r in flat()
    .designRequirements) materia.machine.design.DesignRequirements.copy(r, MachineAssemblySnapshot.same)];

  // Saved form ------------------------------------------------------------------------------

  public function describe():MachineAssemblyDescription return MachineAssemblyCodec.describe(this);
  public function encode():String return MachineAssemblyCodec.encode(describe());
  public static function decode(text:String, ?registry:ComponentRegistry):MachineAssembly
    return fromDescription(MachineAssemblyCodec.decode(text), registry);

  public static function fromDescription(description:MachineAssemblyDescription,
      ?registry:ComponentRegistry):MachineAssembly {
    final result = MachineAssembly();
    MachineAssemblyCodec.read(description, result, registry);
    return result;
  }

  public function copyInto(target:MachineAssembly):Void MachineAssemblySnapshot.copyInto(this, target);
  public function snapshot():MachineAssembly {
    final result = MachineAssembly();
    copyInto(result);
    return result;
  }

  // Mechanical -------------------------------------------------------------------------------

  public function addComponent(id:String, component:MachineComponent, ?pose:AssemblyFrame):Void {
    InstancePath.segment(id);
    addMember(id, component, pose);
  }
  public function replaceComponent(id:String, component:MachineComponent):Void
    MachineAssemblyMechanical.replaceComponent(this, id, component);
  public function addComponentAt(path:InstancePath, component:MachineComponent, ?pose:AssemblyFrame):Void {
    if (mechanical.subassembly(path.segments()[0])
      != null) {
      throw 'Member "$path" would be inside subassembly "${path.segments()[0]}"';
    }
    addMember(path, component, pose);
  }
  internal function addMember(id:String, component:MachineComponent, ?pose:AssemblyFrame):Void
    MachineAssemblyMechanical.addMember(this, id, component, pose);
  public function include(id:String, assembly:MachineAssembly, ?pose:AssemblyFrame):Void
    MachineAssemblyMechanical.include(this, id, assembly, pose);
  public function includeAsGroup(path:String, id:String, assembly:MachineAssembly, ?pose:AssemblyFrame,
      keepMemberIds:Bool = false):Void
    MachineAssemblyMechanical.includeAsGroup(this, path, id, assembly, pose, keepMemberIds);
  public function isGroupInclude(id:String):Bool return groupIncludes.exists(id);
  public function subassemblies():ReadonlyArray<MachineSubassembly> return mechanical.subassemblies;

  public function addMate(id:String, kind:AssemblyJointType, parent:String, parentConnector:String, child:String,
      childConnector:String, value:Float = 0):Void
    addMateOnAxis(id, kind, parent, parentConnector, child, childConnector, {
      axis: AssemblyVector(0, 1, 0),
      value: value
    });
  public function addMateOnAxis(id:String, kind:AssemblyJointType, parent:String, parentConnector:String, child:String,
      childConnector:String, mate:AxisMateSpec):Void
    addJoint({
      id: id,
      type: kind,
      role: AssemblyJointRole.Tree,
      parent: parent,
      parentConnector: parentConnector,
      child: child,
      childConnector: childConnector,
      axis: mate.axis,
      limits: MachineAssemblyMechanical.resolvedLimits(mate.limits),
      defaultValue: mate.value ?? 0
    });
  public function addConstraint(id:String, kind:AssemblyJointType, parent:String, parentConnector:String, child:String,
      childConnector:String, ?tolerance:Float):Void
    addConstraintOnAxis(id, kind, parent, parentConnector, child, childConnector, {
      axis: AssemblyVector(0, 1, 0),
      tolerance: tolerance
    });
  public function addConstraintOnAxis(id:String, kind:AssemblyJointType, parent:String, parentConnector:String,
      child:String, childConnector:String, constraint:ConstraintAxisSpec):Void
    addJoint({
      id: id,
      type: kind,
      role: AssemblyJointRole.Closure,
      parent: parent,
      parentConnector: parentConnector,
      child: child,
      childConnector: childConnector,
      axis: constraint.axis,
      limits: MachineAssemblyMechanical.resolvedLimits(constraint.limits),
      defaultValue: 0
    }, constraint.tolerance);
  function addJoint(joint:KinematicJoint, ?tolerance:Float):Void
    MachineAssemblyMechanical.addJoint(this, joint, tolerance);
  public function setJointJerkLimit(jointId:String, maximum:Float, source:String):Void
    MachineAssemblyMechanical.setJointJerkLimit(this, jointId, maximum, source);
  public function setPassive(jointId:String, passive:Bool = true):Void
    MachineAssemblyMechanical.setPassive(this, jointId, passive);
  public function setJointStop(jointId:String, stop:materia.assembly.AssemblyJointStop):Void
    MachineAssemblyMechanical.setJointStop(this, jointId, stop);
  public function addCoupling(id:String, source:String, target:String, ratio:Float, ?options:CouplingOptions):Void
    MachineAssemblyMechanical.addCoupling(this, id, source, target, ratio, options);
  public function addMemberConnector(instanceId:String, name:String, frame:AssemblyFrame):Void
    MachineAssemblyMechanical.addMemberConnector(this, instanceId, name, frame);
  public function exposeConnector(name:String, instanceId:String, connectorName:String):Void
    MachineAssemblyMechanical.exposeConnector(this, name, instanceId, connectorName);
  public function connectorNames():Array<String> return MachineAssemblyMechanical.connectorNames(this);
  public function connector(name:String, prefix:String = ""):MachineAssemblyConnector
    return MachineAssemblyMechanical.connector(this, name, prefix);

  // Services ---------------------------------------------------------------------------------

  public function connectPorts(id:String, fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      ?line:BomItem, lineMass:AssemblyBomMass = Unknown):Void
    MachineAssemblyMechanical.connectPorts(this, id, {instanceId: fromInstance, portName: fromPort},
      {instanceId: toInstance, portName: toPort}, line, lineMass);
  public function exposePort(name:String, instanceId:String, portName:String):Void
    MachineAssemblyMechanical.exposePort(this, name, instanceId, portName);
  public function portNames():Array<String> return [for (port in services.exposures) port.name];
  public function hasPort(name:String):Bool {
    for (entry in services.exposures) {
      if (entry.name == name) return true;
    }
    return false;
  }
  public function port(name:String, prefix:String = ""):PortRef {
    for (entry in services.exposures) {
      if (entry.name == name) {
        return ServiceNetwork.portRef(join(prefix,
          entry.instanceId), entry.portName);
      }
    }
    throw 'Missing assembly port "$name"';
  }
  public function upstream(instanceId:String, portName:String):UpstreamResult {
    final trace = MachineAssemblyQueries.suppliedTrace(this, instanceId, portName);
    return {port: trace.port, external: trace.external};
  }
  public function upstreamChain(instanceId:String, portName:String):Array<String>
    return MachineAssemblyQueries.suppliedTrace(this, instanceId, portName).chain.copy();

  // Drives -----------------------------------------------------------------------------------

  public function addTransmission(id:String, leader:String, follower:String, source:Transmission, sense:Sense,
      leaderZero:Float = 0):Float
    return MachineAssemblyDrives.addTransmission(this, id, leader, follower, source, sense, leaderZero);
  public function setRackDriveParts(id:String, reducer:Null<String>, preload:Null<String>):Void
    MachineAssemblyDrives.setRackDriveParts(this, id, reducer, preload);
  public function setTransmissionOverrides(id:String, stiffness:AllowanceEdit = Leave, backlash:AllowanceEdit = Leave,
      drag:AllowanceEdit = Leave, dampingRatio:AllowanceEdit = Leave):Void
    MachineAssemblyDrives.setTransmissionOverrides(this, id, stiffness, backlash, drag, dampingRatio);
  public function calibrateBelts(values:Map<String, materia.assembly.BeltCalibration>):Void
    MachineAssemblyDrives.calibrateBelts(this, values);
  public function clearBeltCalibration(belt:String):Void MachineAssemblyDrives.clearBeltCalibration(this, belt);
  public function supportScrew(id:String, near:materia.machine.motion.ScrewSupport,
      far:materia.machine.motion.ScrewSupport,
      ?unsupported:Float):Float
    return MachineAssemblyDrives.supportScrew(this, id, near, far, unsupported);
  public function transmissionFor(id:String):Null<TransmissionRecord>
    return MachineAssemblyDrives.transmissionFor(this, id);
  public function addBeltPath(path:BeltPathRecord):Void MachineAssemblyDrives.addBeltPath(this, path);
  public function addMotor(id:String, joint:String, motor:String, driver:String, margin:Float = 0.5,
      ?options:MotorDriveOptions):Void
    addMotorRecord({
      actuator: id,
      joint: joint,
      motor: motor,
      driver: driver,
      margin: margin,
      gearbox: options?.gearbox,
      processVelocity: options?.processVelocity,
      servoBandwidthHz: options?.servoBandwidthHz,
      servoDampingRatio: options?.servoDampingRatio
    });
  internal function addMotorRecord(record:MotorRecord):Void MachineAssemblyDrives.addMotorRecord(this, record);
  public function actuatorFor(id:String):materia.assembly.AssemblyDefinition.AssemblyActuator
    return MachineAssemblyDrives.actuatorFor(this, id);
  public function addEncoder(id:String, joint:String, part:String, ?actuator:String):Void
    addEncoderRecord({encoder: id, joint: joint, part: part, actuator: actuator});
  internal function addEncoderRecord(record:EncoderRecord):Void MachineAssemblyDrives.addEncoderRecord(this, record);
  public function bindMotorBrake(actuator:String, part:String, releaseChannel:String, releasedSensor:String,
      releaseTimeoutMs:Int, feedbackMaxAgeMs:Int):Void
    MachineAssemblyDrives.bindMotorBrake(this, actuator, part, releaseChannel, releasedSensor, releaseTimeoutMs,
      feedbackMaxAgeMs);
  public function addCylinder(id:String, joint:String, cylinderMember:String, valveMember:String,
      ?phases:CylinderPhaseSpeeds):Void
    MachineAssemblyDrives.addCylinder(this, id, joint, cylinderMember, valveMember, phases);
  public function addCounterbalance(id:String, joint:String, cylinderMember:String):Void
    MachineAssemblyDrives.addCounterbalance(this, id, joint, cylinderMember);
  internal function addCylinderRecord(record:CylinderRecord):Void MachineAssemblyDrives.addCylinderRecord(this, record);
  public function airPressure(instanceId:String, portName:String):Float
    return DriveSystem.airPressure(flat(), instanceId, portName);
  public function fluidPressure(instanceId:String, portName:String):Float
    return DriveSystem.fluidPressure(flat(), instanceId, portName);

  // Sensors & switches -----------------------------------------------------------------------

  public function addTripSwitch(id:String, joint:String, part:String,
      trigger:{instanceId:String, connectorName:String}, side:Int, ?options:TripSwitchOptions):Void
    MachineAssemblySensors.addTripSwitch(this, id, joint, part, trigger, side, options);
  public function homeAfter(joint:String, prerequisites:Array<String>):Void
    MachineAssemblySensors.homeAfter(this, joint, prerequisites);
  public function addSwitch(id:String, joint:String, window:AssemblyJointLimits, hysteresis:Float = 0):Void
    MachineAssemblySensors.addSwitch(this, id, joint, window, hysteresis);
  public function bindSwitchSource(sensor:String, instanceId:String, portName:String):Void
    MachineAssemblySensors.bindSwitchSource(this, sensor, instanceId, portName);
  public function addAtSpeed(id:String, joint:String, tolerance:Float = 0.02, hysteresis:Float = 0.01):Void
    MachineAssemblySensors.addAtSpeed(this, id, joint, tolerance, hysteresis);
  public function addPresence(id:String, connector:String, range:Float):Void
    MachineAssemblySensors.addPresence(this, id, connector, range);
  public function addPressureSwitch(id:String, supply:String, setpointPa:Float, hysteresisPa:Float):Void
    MachineAssemblySensors.addPressureSwitch(this, id, supply, setpointPa, hysteresisPa);
  public function addRobotZone(id:String, connector:String, boxes:Array<RobotZoneBox>):Void
    MachineAssemblySensors.addRobotZone(this, id, connector, boxes);
  public function setSensorRole(id:String, role:String):Void MachineAssemblySensors.setSensorRole(this, id, role);
  internal function addSensorRecord(record:materia.assembly.AssemblyDefinition.AssemblySensor):Void
    MachineAssemblySensors.addSensorRecord(this, record);

  // Inventory --------------------------------------------------------------------------------

  public function deriveFasteners(?options:FastenerOptions):FastenerDerivation
    return MachineAssemblyExport.deriveFasteners(this, options);
  public function checkJointLoads(loads:Array<materia.machine.assembly.JointSlip.JointLoad>):Void
    MachineAssemblyExport.checkJointLoads(this, loads);
  public function derivedFasteners():Null<FastenerDerivation> return fastenersDerived;
  public function addBomItem(item:BomItem, quantity:Int = 1, mass:AssemblyBomMass = Unknown):Void
    MachineAssemblyExport.addBomItem(this, item, quantity, mass);
  public function billOfMaterials():Bom return AssemblyInventory.billOfMaterials(flat());
  public function manufacturingRoutes():Array<{partNumber:String, route:materia.machine.component.ManufacturingRoute}>
    return MachineAssemblyExport.manufacturingRoutes(this);
  public function bomDocument(machineId:String, sourceCommit:String, generatedAt:String,
      ?releases:materia.machine.component.BomReleases):BomDocument
    return BomDocument(machineId, sourceCommit, generatedAt, MachineAssemblyExport.bomTree(this, ""), releases);
  public function massProperties(?state:AssemblyState):MachineAssemblyMassProperties
    return massPropertiesFromPoses(solvedPoses(state));
  public function massPropertiesFromPoses(poses:Map<String, AssemblyFrame>):MachineAssemblyMassProperties
    return AssemblyInventory.massProperties(flat(), poses, massByDefinition);

  // Checks and exports -----------------------------------------------------------------------

  public function check():Diagnostics return MachineAssemblyQueries.check(this);
  public function validateStructure():Void {
    final result = Diagnostics();
    MechanicalAssembly.checkStructure(flat(), result);
    result.throwIfErrors();
  }
  public function validate():Array<String> {
    final result = check();
    result.throwIfErrors();
    return result.warnings();
  }
  public function definition():AssemblyDefinition return MachineAssemblyQueries.definition(this);
  public function addTo(model:AssemblyModel, prefix:String, ?pose:AssemblyFrame):Void
    MachineAssemblyExport.addTo(this, model, prefix, pose);
  public function constructionPose(id:String):AssemblyFrame
    return MachineAssemblyQueries.constructionPose(this, id);
  public function components():Array<MachineAssemblyComponent>
    return [for (member in flat().members) {id: member.id, component: member.component}];
  public function portConnections():Array<MachinePortConnection> return [for (entry in flat().connections) {
    id: entry.id,
    fromInstance: entry.fromInstance,
    fromPort: entry.fromPort,
    toInstance: entry.toInstance,
    toPort: entry.toPort
  }];
  public function mateParents():Map<String, String> return MachineAssemblyQueries.mateParents(this);
  public function matedMembers(instanceId:String):Array<String>
    return MachineAssemblyQueries.matedMembers(this, instanceId);
  public function memberConnectorFrame(instanceId:String, connectorName:String):AssemblyFrame {
    requireConnector(instanceId, connectorName);
    final frame = connectorFrame(instanceId, connectorName);
    if (frame == null) throw 'Unknown connector "$instanceId/$connectorName"';
    return frame;
  }
  public function hasMemberConnector(instanceId:String, connectorName:String):Bool
    return memberAt(instanceId) != null && connectorFrame(instanceId, connectorName) != null;
  public function solvedPoses(?state:AssemblyState):Map<String, AssemblyFrame>
    return MachineAssemblyQueries.solvedPoses(this, state);

  // Flattened view & lookups -----------------------------------------------------------------

  internal function changed():Void flatCache = null;
  internal function flat():FlatAssembly {
    final cached = flatCache;
    if (cached != null) return cached;
    final result = FlatAssembly();
    MachineAssemblyExport.flattenInto(this, result, "", null, true);
    final ownership = functionalGroups();
    final occurrences = result.definition.occurrences;
    for (i in 0...occurrences.length) {
      final occurrence = occurrences[i];
      occurrences[i] = {
        id: occurrence.id,
        definition: occurrence.definition,
        initialPose: occurrence.initialPose,
        assembly: occurrence.assembly,
        grounded: occurrence.grounded,
        includePath: occurrence.includePath,
        visible: occurrence.visible,
        groupPath: ownership.get(occurrence.id),
        selectionKinds: occurrence.selectionKinds,
        includeFolder: occurrence.includeFolder
      };
    }
    MechanicalAssembly.groundPlaced(result.definition.occurrences, result.definition.joints);
    flatCache = result;
    return result;
  }
  internal function derived():FlatAssembly {
    changed();
    final result = flat();
    DriveSystem.derive(result);
    return result;
  }
  internal function memberAt(path:String):Null<MachineComponent> return MachineAssemblyQueries.memberAt(this, path);
  internal function connectorFrame(path:String, name:String):Null<AssemblyFrame>
    return MachineAssemblyQueries.connectorFrame(this, path, name);
  internal function requireMember(path:String):MachineComponent return MachineAssemblyQueries.requireMember(this, path);
  internal function requireConnector(path:String, name:String):Void
    MachineAssemblyQueries.requireConnector(this, path, name);
  internal function resolvePort(instanceId:String, portName:String):PortRef
    return MachineAssemblyQueries.resolvePort(this, instanceId, portName);
  internal function requirePort(reference:PortRef):materia.machine.component.ComponentPort
    return MachineAssemblyQueries.requirePort(this, reference);
  internal function requireOperationId(id:String):Void MachineAssemblyQueries.requireOperationId(this, id);

  public static function join(prefix:String, id:String):String {
    final child = InstancePath.of(id);
    return prefix == null || prefix == "" ? child : InstancePath.of(prefix + "/" + id);
  }
  public static function definitionKey(id:String, component:MachineComponent):String {
    final recipe = component.componentType();
    return recipe == null ? "code:" + id + "|" + component.materialSpec()
      : "typed:" + recipe.id + "|" + recipe.key(component.values()) + "|" + component.materialSpec();
  }
}
