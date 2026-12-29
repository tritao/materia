package materia.machine.assembly;

import materia.assembly.AssemblyDefinition;
import materia.machine.component.ControllerCabinetFacet;
import materia.machine.component.DigitalSensorFacet;
import materia.machine.component.MachineComponent;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;

typedef CellWiring = {
  var controllers:Array<SceneArtifactCellController>;
  var signals:Array<SceneArtifactCellSignal>;
}

/** Derives control domains from cabinet terminals, drive inputs and valve coils. */
class ControllerWiring {
  public static function of(assembly:MachineAssembly, definition:AssemblyDefinition):Null<CellWiring> {
    final cabinets = Map<String, {component:MachineComponent, facet:ControllerCabinetFacet}>();
    final heads = Map<String, DigitalSensorFacet>();
    for (member in assembly.components()) {
      final cabinet = ControllerCabinetFacet.of(member.component);
      if (cabinet != null) {
        cabinets.set(member.id, {component: member.component, facet: cabinet});
      }
      else {
        final sensor = DigitalSensorFacet.of(member.component);
        if (sensor != null) heads.set(member.id, sensor);
      }
    }
    final ids = [for (id in cabinets.keys()) id];
    std.Comparison.sort(ids);
    if (ids.length == 0) return null;
    final flat = assembly.derived();
    final owner = Map<String, String>();
    final byId = Map<String, SceneArtifactCellController>();
    final controllers:Array<SceneArtifactCellController> = [];
    for (id in ids) {
      final cabinet = cabinets.get(id);
      final entry:SceneArtifactCellController = {
        id: id,
        kind: cabinet.facet.kind,
        joints: [],
        sensors: [],
        channels: [],
        analogChannels: []
      };
      controllers.push(entry);
      byId.set(id, entry);
    }
    function owned(id:String):SceneArtifactCellController {
      final entry = byId.get(id);
      if (entry == null) throw 'Unknown controller "$id"';
      return entry;
    }
    function terminal(instance:String, port:String):Null<String> {
      for (wire in flat.connections) {
        if (wire.toInstance == instance
          && wire.toPort == port && cabinets.exists(wire.fromInstance)) {
          return wire.fromInstance;
        }
      }
      return null;
    }
    function claim(joint:String, cabinet:String):Void {
      final prior = owner.get(joint);
      if (prior != null && prior != cabinet) throw 'Joint "$joint" is wired to both "$prior" and "$cabinet"';
      owner.set(joint, cabinet);
    }
    if (flat.motors != null) {
      for (motor in flat.motors) {
        var cabinet = terminal(motor.driver, "bus");
        if (cabinet == null) cabinet = terminal(motor.driver, "step-dir");
        if (cabinet == null) throw 'Motor "${motor.actuator}" has no controller wiring';
        claim(motor.joint, cabinet);
        final process = motor.processVelocity;
        if (process != null) {
          owned(cabinet).channels.push(process.speedChannel);
          owned(cabinet).channels.push(process.directionChannel);
        }
        // The drive bus carries the integrated brake release and contact, like motor feedback.
        final brake = motor.brake;
        if (brake != null) owned(cabinet).channels.push(brake.releaseChannel);
      }
    }
    if (flat.cylinders != null) {
      for (cylinder in flat.cylinders) {
        final cabinet = terminal(cylinder.valve, "coilA");
        if (cabinet == null) throw 'Cylinder "${cylinder.actuator}" has no controller wiring';
        final other = terminal(cylinder.valve, "coilB");
        if (other != null && other != cabinet) throw 'Valve "${cylinder.valve}" has coils on different controllers';
        claim(cylinder.joint, cabinet);
        owned(cabinet).channels.push(cylinder.valve + "/coilA");
        if (other != null) owned(cabinet).channels.push(cylinder.valve + "/coilB");
      }
    }
    // A passive coordinate is observed by its wired switch head; it needs no invented actuator.
    final sourceSensors = Map<String, Bool>();
    for (source in flat.switchSources) {
      if (sourceSensors.exists(source.sensor)) throw 'Joint switch "${source.sensor}" has multiple physical sources';
      sourceSensors.set(source.sensor, true);
      final port = flat.member(source.instanceId).port(source.portName);
      if (port.kind != materia.machine.component.PortKind.Signal
        || port.role != materia.machine.component.PortRole.Supply) {
        throw 'Joint switch "${source.sensor}" has no signal output at "${source.instanceId}/${source.portName}"';
      }
      var cabinet:Null<String> = null;
      for (wire in flat.connections) {
        if (wire.fromInstance == source.instanceId && wire.fromPort == source.portName
          && cabinets.exists(wire.toInstance)) {
          final targetCabinet = cabinets.get(wire.toInstance);
          if (targetCabinet == null) continue;
          final input = targetCabinet.component.port(wire.toPort);
          if (input.kind != materia.machine.component.PortKind.Signal
            || input.role != materia.machine.component.PortRole.Consumer) {
            throw 'Joint switch "${source.sensor}" is not wired to a controller input';
          }
          if (cabinet != null && cabinet != wire.toInstance)
            throw 'Joint switch "${source.sensor}" is wired to multiple controllers';
          cabinet = wire.toInstance;
        }
      }
      if (cabinet == null) throw 'Joint switch "${source.sensor}" has no controller input wire';
      final sensors:Array<AssemblyDefinition.AssemblySensor> = definition.sensors ?? [];
      final matches = [for (sensor in sensors) if (sensor.id == source.sensor && sensor.kind == "joint_switch") sensor];
      final joint = matches.length == 1 ? matches[0].joint : null;
      if (joint == null)
        throw 'Physical source "${source.instanceId}/${source.portName}" does not name one measured joint switch';
      claim(joint, cabinet);
    }
    // Process equipment can drive its own joint through a discrete control service rather than a motor bus.
    for (joint in definition.joints) {
      if ('${joint.role}' == "tree" && '${joint.type}' != "fixed") {
        final cabinet = terminal(joint.child, "control");
        if (cabinet != null) claim(joint.id, cabinet);
      }
    }
    // A transmission follower is part of the same motion domain as its leader.
    var changed = true;
    while (changed) {
      changed = false;
      if (definition.couplings != null) {
        for (coupling in definition.couplings) {
          final source = owner.get(coupling.source);
          final target = owner.get(coupling.target);
          if (source != null && target == null) {
            claim(coupling.target, source);
            changed = true;
          } else if (target != null && source == null) {
            claim(coupling.source, target);
            changed = true;
          } else if (source != null
            && target != null && source != target) {
            throw 'Coupling "${coupling.id}" crosses controllers';
          }
        }
      }
    }
    // Unactuated tool joints (a screwdriver's spring feed and process spindle, for example) live in
    // the carrying arm's runtime. Motors and cylinders were required to have explicit wiring above;
    // only the remaining passive/process joints inherit their nearest driven ancestor's domain.
    final bodyOwner = Map<String, String>();
    for (joint in definition.joints) {
      if ('${joint.role}' == "tree") {
        final cabinet = owner.get(joint.id);
        if (cabinet != null) bodyOwner.set(joint.child, cabinet);
      }
    }
    changed = true;
    while (changed) {
      changed = false;
      for (joint in definition.joints) {
        if ('${joint.role}' == "tree" && !bodyOwner.exists(joint.child)) {
          final cabinet = bodyOwner.get(joint.parent);
          if (cabinet != null) {
            bodyOwner.set(joint.child, cabinet);
            if ('${joint.type}' != "fixed") claim(joint.id, cabinet);
            changed = true;
          }
        }
      }
    }
    for (joint in definition.joints) {
      if ('${joint.role}' == "tree" && '${joint.type}' != "fixed") {
        final cabinet = owner.get(joint.id);
        if (cabinet == null) throw 'Joint "${joint.id}" has no controller';
        owned(cabinet).joints.push(joint.id);
      }
    }
    if (definition.sensors != null) {
      for (sensor in definition.sensors) {
        var cabinet:Null<String> = null;
        if (sensor.kind == "at_speed"
          || sensor.kind == "brake_released" || sensor.kind == "joint_switch") {
          cabinet = sensor.joint == null ? null : owner.get(sensor.joint);
        }
        else {
          final head = heads.get(sensor.id);
          final expected = if (sensor.kind == "presence") "presence" else if (sensor.kind == "robot_zone") "scanner"
            else if (sensor.kind
            == "pressure_switch") "pressure" else "reed";
          if (head == null || head.kind != expected) throw 'Sensor "${sensor.id}" has no matching field head';
          for (wire in flat.connections) {
            if (wire.fromInstance == sensor.id
              && wire.fromPort == "signal" && cabinets.exists(wire.toInstance)) {
              if (cabinet != null
                && cabinet != wire.toInstance) {
                throw 'Sensor "${sensor.id}" is wired to multiple controllers';
              }
              cabinet = wire.toInstance;
            }
          }
        }
        if (cabinet == null) throw 'Sensor "${sensor.id}" has no controller';
        if (sensor.joint != null && owner.exists(sensor.joint) && owner.get(sensor.joint)
          != cabinet) {
          throw 'Sensor "${sensor.id}" observes joint "${sensor.joint}" owned by "${owner.get(sensor.joint)}", '
            + 'but is wired to "$cabinet"; wire its field head to the joint owner and route a cell signal to the other controller';
        }
        owned(cabinet).sensors.push(sensor.id);
      }
    }
    // Tool and field commands belong to the cabinet's actual general output terminal.
    for (wire in flat.connections) {
      if (!cabinets.exists(wire.toInstance)) {
        final cabinet = cabinets.get(wire.fromInstance);
        if (cabinet != null && cabinet.facet.signalOutputs().contains(wire.fromPort)) {
          owned(wire.fromInstance).channels.push(wire.id);
          if (cabinet.facet.analogTerminal(wire.fromPort)) owned(wire.fromInstance).analogChannels.push(wire.id);
        }
      }
    }
    final signals:Array<SceneArtifactCellSignal> = [];
    for (wire in flat.connections) {
      if (cabinets.exists(wire.fromInstance) && cabinets.exists(wire.toInstance)) {
        final fromCabinet = cabinets.get(wire.fromInstance);
        final toCabinet = cabinets.get(wire.toInstance);
        if (fromCabinet == null || toCabinet == null) continue;
        final source = fromCabinet.component.port(wire.fromPort);
        final target = toCabinet.component.port(wire.toPort);
        if (source.kind != materia.machine.component.PortKind.Signal
          || target.kind != materia.machine.component.PortKind.Signal
          || source.role != materia.machine.component.PortRole.Supply
          || target.role != materia.machine.component.PortRole.Consumer) {
          throw 'Cell signal "${wire.id}" must connect a controller output to a controller input';
        }
        final analog = fromCabinet.facet.analogTerminal(wire.fromPort);
        if (analog != toCabinet.facet.analogTerminal(wire.toPort))
          throw 'Cell signal "${wire.id}" connects an analog terminal to a digital one';
        owned(wire.fromInstance).channels.push(wire.id);
        if (analog) owned(wire.fromInstance).analogChannels.push(wire.id);
        signals.push({
          name: wire.id,
          from: {controller: wire.fromInstance, port: wire.fromPort},
          to: {controller: wire.toInstance, port: wire.toPort},
          analog: analog
        });
      }
    }
    for (i in 0...controllers.length) {
      final entry = controllers[i];
      final channels:Array<String> = [];
      for (channel in entry.channels) {
        if (!channels.contains(channel)) channels.push(channel);
      }
      std.Comparison.sort(entry.joints);
      std.Comparison.sort(entry.sensors);
      std.Comparison.sort(channels);
      controllers[i] = {
        id: entry.id,
        kind: entry.kind,
        joints: entry.joints,
        sensors: entry.sensors,
        channels: channels,
        analogChannels: entry.analogChannels
      };
    }
    signals.sort((a, b) -> std.Comparison.compare(a.name, b.name));
    return {controllers: controllers, signals: signals};
  }
}
