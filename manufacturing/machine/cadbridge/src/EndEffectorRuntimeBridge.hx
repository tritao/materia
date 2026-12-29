package materia.cadbridge;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.machine.component.PortKind;
import materia.machine.component.PortRole;
import materia.machine.fluid.pneumatic.VacuumPressureSensorFacet;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorFrames;
import materia.machine.robotics.EndEffectorSet;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeSensorBlueprint;
import materia.robot.tool.ChangerLock;
import materia.robot.tool.SimulatedChangerLock;
import materia.robot.tool.SimulatedGripper;
import materia.robot.tool.SimulatedToolSensorAdapter;
import materia.robot.tool.SimulatedVacuum;
import materia.robot.tool.ToolChangeTransaction;
import materia.robot.tool.ToolRuntime;
import materia.robot.tool.ToolRuntimeSelection;
import std.Int64;

typedef EndEffectorRuntimeBindings = {
  var controls:Array<EndEffectorControlBinding>;
  var vacuumSensorId:Null<String>;
  var gripperSensorId:Null<String>;
}

typedef EndEffectorRuntimeBundle = {
  var runtime:ToolRuntime;
  var bindings:EndEffectorRuntimeBindings;
}

/** All CAD-declared changer tools sharing one measured lock and runtime selection. */
typedef EndEffectorChangerRuntimeBundle = {
  var lock:ChangerLock;
  var selection:ToolRuntimeSelection;
  var transaction:ToolChangeTransaction;
  var tools:Map<String, EndEffectorRuntimeBundle>;
  var sensors:SimulatedToolSensorAdapter;
}

/** Build the mounted runtime and its output channels for one coupled EOAT. */
class EndEffectorRuntimeBridge {
  public static function toRuntime(set:EndEffectorSet,
      configurationId:String,
      frameName:String,
      controls:Array<EndEffectorControlBinding>,
      ?state:AssemblyState,
      ?sharedChangerLock:ChangerLock):ToolRuntime {
    if (set == null || controls == null) throw "End effector set and control bindings are required";
    final configuration = set.configuration(configurationId);
    var gripper:Null<SimulatedGripper> = null;
    var vacuum:Null<SimulatedVacuum> = null;
    var changerLock:Null<ChangerLock> = null;
    for (control in controls) {
      if (control == null) throw "End effector control binding is required";
      switch control {
        case Gripper(_, instanceId, openPort, closePort):
          if (gripper != null) throw "End effector has duplicate gripper bindings";
          if (openPort == closePort) throw "Gripper open and close need distinct ports";
          requireInlet(configuration, instanceId, openPort, [PortKind.Pneumatic, PortKind.Signal]);
          requireInlet(configuration, instanceId, closePort, [PortKind.Pneumatic, PortKind.Signal]);
          gripper = SimulatedGripper();
        case Vacuum(_, instanceId, inletPort):
          if (vacuum != null) throw "End effector has duplicate vacuum bindings";
          requireInlet(configuration, instanceId, inletPort, [PortKind.Pneumatic, PortKind.Vacuum, PortKind.Signal]);
          vacuum = SimulatedVacuum();
        case Lock(_, instanceId, inletPort):
          if (changerLock != null) throw "End effector has duplicate changer-lock bindings";
          requireInlet(configuration, instanceId, inletPort, [PortKind.Pneumatic]);
          changerLock = sharedChangerLock ?? SimulatedChangerLock(configurationId);
        case Driver(_, _, _, _, instanceId, controlPort):
          requireInlet(configuration, instanceId, controlPort, [PortKind.Signal]);
        case Arc(_, instanceId, controlPort):
          // The arc has no tool runtime: the robot's welder works it over its channels. The inlet still has to be fed.
          requireInlet(configuration, instanceId, controlPort, [PortKind.Signal]);
      }
    }
    if (sharedChangerLock != null
      && changerLock == null) {
      throw 'End effector configuration "$configurationId" has no changer lock to share';
    }
    final tool = EndEffectorBridge.toTool(configuration, frameName, state, configurationId + "/" + frameName);
    final runtime = ToolRuntime(tool,
      gripper,
      vacuum,
      null,
      null,
      null,
      changerLock == null ? null : {lock: changerLock, toolId: configurationId});
    for (control in controls) {
      switch control {
        case Gripper(channel, _, _, _):
          runtime.bindGripper(channel);
        case Vacuum(channel, _, _):
          runtime.bindVacuum(channel);
        case Lock(channel, _, _):
          runtime.bindChangerLock(channel);
        case Driver(_, _, _, _, _, _):
        case Arc(_, _, _):
      }
    }
    return runtime;
  }

  /** Build control channels and pressure feedback from component port intents. */
  public static function deriveBindings(set:EndEffectorSet, configurationId:String):EndEffectorRuntimeBindings {
    if (set == null) throw "End effector set is required";
    final derived = materia.cadbridge.robot.EndEffectorControls.derive(set.configuration(configurationId),
      configurationId);
    final controls:Array<EndEffectorControlBinding> = [for (control in derived.controls) switch control {
      case Gripper(channel, member, openPort, closePort):
        EndEffectorControlBinding.Gripper(channel, member, openPort, closePort);
      case Vacuum(channel, member, inletPort):
        EndEffectorControlBinding.Vacuum(channel, member, inletPort);
      case Lock(channel, member, inletPort):
        EndEffectorControlBinding.Lock(channel, member, inletPort);
      case Driver(channel, direction, program, vacuum, member, port):
        EndEffectorControlBinding.Driver(channel, direction, program, vacuum, member, port);
      case Arc(channel, member, controlPort):
        EndEffectorControlBinding.Arc(channel, member, controlPort);
    }];
    if (derived.grippers.length
      > 1) {
      throw 'End effector configuration "$configurationId" has more than one physical gripper feedback channel';
    }
    return {
      controls: controls,
      vacuumSensorId: derived.vacuumSensor,
      gripperSensorId: derived.grippers.length == 0 ? null : derived.grippers[0].sensor
    };
  }

  /** Build a runtime using only declarations on the coupled components. */
  public static function toRuntimeFromDesign(set:EndEffectorSet,
      configurationId:String,
      frameName:String,
      ?state:AssemblyState,
      ?sharedChangerLock:ChangerLock):EndEffectorRuntimeBundle {
    final bindings = deriveBindings(set, configurationId);
    return {
      runtime: toRuntime(set, configurationId, frameName, bindings.controls, state, sharedChangerLock),
      bindings: bindings
    };
  }

  /** Build all CAD changer configurations; omitting the lock uses an in-memory simulation lock. */
  public static function toChangerRuntimeFromDesign(set:EndEffectorSet,
      frameName:String,
      initialToolId:String,
      timestampNs:Int64,
      maximumObservationAgeNs:Int64,
      ?stateForTool:(String) -> Null<AssemblyState>,
      ?sharedChangerLock:ChangerLock):EndEffectorChangerRuntimeBundle {
    if (set == null || frameName == null || frameName == "" || initialToolId == null
      || initialToolId == "" || timestampNs == null || maximumObservationAgeNs == null
      || Int64.compare(maximumObservationAgeNs,
      Int64.ofInt(0)) <= 0) {
      throw "Changer runtime needs CAD, an initial tool, event time and a positive feedback-age limit";
    }
    final ids = set.toolIds();
    if (ids.length < 2 || !ids.contains(initialToolId))
      throw 'Changer runtime has no initial tool "$initialToolId" or fewer than two tools';
    final lock = sharedChangerLock ?? SimulatedChangerLock(initialToolId);
    final observed = lock.observation();
    if (observed == null || observed.sourceClockId == null
      || observed.sourceClockId == "") {
      throw "Changer runtime needs clocked lock and tool-identity feedback";
    }
    if (Int64.compare(timestampNs, Int64.ofInt(0)) < 0 || Int64.compare(observed.sourceTimestampNs,
      Int64.ofInt(0)) < 0) {
      throw "Changer runtime event and feedback times must be non-negative";
    }
    if (Int64.compare(observed.sourceTimestampNs,
      timestampNs) > 0) {
      throw "Changer runtime feedback is newer than its initialization event";
    }
    if (Int64.compare(Int64.sub(timestampNs, observed.sourceTimestampNs),
      maximumObservationAgeNs) > 0) {
      throw "Changer runtime lock and tool-identity feedback is stale";
    }
    if (!observed.locked
      || observed.toolId != initialToolId) {
      throw 'Changer runtime expected locked initial tool "$initialToolId"';
    }

    final selection = ToolRuntimeSelection();
    final sensors = SimulatedToolSensorAdapter(selection);
    final tools:Map<String, EndEffectorRuntimeBundle> = Map();
    final runtimes:Array<ToolRuntime> = [];
    for (id in ids) {
      final state = stateForTool == null ? null : stateForTool(id);
      final bundle = toRuntimeFromDesign(set, id, frameName, state, lock);
      tools.set(id, bundle);
      runtimes.push(bundle.runtime);
      if (bundle.bindings.vacuumSensorId != null) {
        sensors.bindVacuumPressure(bundle.runtime,
          bundle.bindings.vacuumSensorId);
      }
      if (bundle.bindings.gripperSensorId != null) {
        sensors.bindGripperContact(bundle.runtime,
          bundle.bindings.gripperSensorId);
      }
    }
    final selected = tools.get(initialToolId);
    if (selected == null) throw 'Changer runtime lost initial tool "$initialToolId"';
    selection.select(selected.runtime, timestampNs, observed.sourceClockId);
    final transaction = ToolChangeTransaction(selection, runtimes, maximumObservationAgeNs);
    return {lock: lock, selection: selection, transaction: transaction, tools: tools, sensors: sensors};
  }

  /** Add the design's pressure sensor to a robot blueprint before simulation
   * creation. Its mount is expressed relative to the flange link. */
  public static function addVacuumSensorToBlueprint(set:EndEffectorSet,
      configurationId:String,
      blueprint:RobotRuntimeBlueprint,
      flangeLinkIndex:Int,
      ?flangeLinkId:String,
      ?state:AssemblyState):RobotRuntimeSensorBlueprint {
    if (blueprint == null || flangeLinkIndex < 0
      || flangeLinkIndex >= blueprint.linkCount) {
      throw "Vacuum sensor needs a valid robot flange link";
    }
    final bindings = deriveBindings(set, configurationId);
    final sensorId = bindings.vacuumSensorId;
    if (sensorId == null) throw "End effector has no vacuum pressure sensor";
    if (blueprint.sensorById(sensorId) != null) throw 'Robot blueprint already has sensor "$sensorId"';
    final configuration = set.configuration(configurationId);
    final solved = configuration.solve(state);
    for (member in configuration.components()) {
      final pressure = VacuumPressureSensorFacet.of(member.component);
      if (pressure != null) {
        final port = member.component.port(pressure.signalPort);
        final connector = port.connector ?? "mount";
        final pose = solved.poses.get(member.id);
        if (pose == null) throw 'Missing pressure sensor pose for "${member.id}"';
        final mountWorld = AssemblyFrames.compose(pose, configuration.memberConnectorFrame(member.id, connector));
        final mountRelative = AssemblyFrames.compose(AssemblyFrames.inverse(solved.mountWorld), mountWorld);
        final frame = EndEffectorFrames.toRobotFrame(materia.machine.robotics.ConnectorFrame(mountRelative));
        final mappedLinkId = blueprint.identity?.linkId(flangeLinkIndex);
        if (flangeLinkId != null && mappedLinkId != null
          && flangeLinkId != mappedLinkId) {
          throw "Pressure sensor flange link ID does not match the robot blueprint";
        }
        final linkId = flangeLinkId
          ?? (if (mappedLinkId != null) mappedLinkId else if (flangeLinkIndex == 0) "base_link" else null);
        if (linkId == null) throw "Robot blueprint has no flange link identity";
        final sensor = RobotRuntimeSensorBlueprint(sensorId,
          "tool_vacuum_kpa",
          {
            frameId: sensorId,
            linkId: linkId,
            link: flangeLinkIndex,
            position: frame.positionArray(),
            rotation: frame.rotationArray()
          });
        blueprint.sensors.push(sensor);
        return sensor;
      }
    }
    throw "End effector pressure sensor intent did not resolve";
  }

  /** Register declared pressure feedback on a selected runtime. */
  public static function bindSensors(selection:ToolRuntimeSelection,
      bundle:EndEffectorRuntimeBundle):SimulatedToolSensorAdapter {
    if (selection == null || bundle == null) throw "Tool selection and runtime are required";
    final adapter = SimulatedToolSensorAdapter(selection);
    if (bundle.bindings.vacuumSensorId != null) {
      adapter.bindVacuumPressure(bundle.runtime,
        bundle.bindings.vacuumSensorId);
    }
    if (bundle.bindings.gripperSensorId != null) {
      adapter.bindGripperContact(bundle.runtime,
        bundle.bindings.gripperSensorId);
    }
    return adapter;
  }

  static function requireInlet(configuration:EndEffector,
      instanceId:String, portName:String, allowed:Array<PortKind>):Void {
    for (member in configuration.components()) {
      if (member.id == instanceId) {
        final port = member.component.port(portName);
        if (port.role != PortRole.Consumer) throw 'Control port "$instanceId/$portName" must be a consumer';
        for (kind in allowed) {
          if (port.kind == kind) {
            configuration.upstream(instanceId, portName);
            return;
          }
        }
        throw 'Control port "$instanceId/$portName" has the wrong service kind';
      }
    }
    throw 'Unknown control member "$instanceId"';
  }
}
