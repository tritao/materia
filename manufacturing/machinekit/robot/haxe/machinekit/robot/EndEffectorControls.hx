package machinekit.robot;

import machinekit.component.PortKind;
import machinekit.component.PortRole;
import machinekit.robotics.ChangerLockFacet;
import machinekit.robotics.EndEffector;
import machinekit.robotics.GripFacet;

/** One digital control of an end effector: the channel that works it and the inlet it drives. */
enum EndEffectorControl {
  Gripper(channel:String, member:String, openPort:String, closePort:String);
  Vacuum(channel:String, member:String, inletPort:String);
  Lock(channel:String, member:String, inletPort:String);
  /** An arc torch's trigger: the channel that lights its arc and the control inlet it drives. */
  Arc(channel:String, member:String, controlPort:String);
  /** Start, reverse, program selection and vacuum are worked by the screwdriving process. */
  Driver(channel:String,
    directionChannel:String,
    programChannel:String,
    vacuumChannel:String,
    member:String,
    controlPort:String);
}

/** Where a suction cup meets what it holds: its member and its contact connector. */
typedef SuctionContact = {member:String, connector:String};

/** Physical jaws, their grasp-state switch, and the connector at the finger workspace. */
typedef GripperContact = {
  member:String,
  connector:String,
  sensor:String,
  padMembers:Array<String>,
  envelopeMembers:Array<String>,
  minimumPartWidthMm:Float,
  nominalPartWidthMm:Float,
  maximumPartWidthMm:Float,
  fingerLengthMm:Float,
  fingerPadFrictionCoefficient:Float,
  fingerPadTorsionalFrictionMm:Float
};

/**
 * An arc torch and the channels that work it, named `<prefix>/<member>.<signal>`:
 * - `channel`, digital: lights the arc (the `Arc` control);
 * - `wireSpeedChannel`, analog: the wire feed speed, in metres per minute;
 * - `voltageChannel`, analog: the voltage setpoint, in volts;
 * - `sensor`, a `tool_weld` frame: arc established, current (A), voltage (V), touch, fault code and the
 *   mains power the supply draws (W), in that order.
 * `controlPort` is the inlet the channels drive through the feeder and the supply, and
 * `tcpConnector` is the wire tip.
 */
typedef ArcTorchControl = {
  member:String,
  channel:String,
  wireSpeedChannel:String,
  voltageChannel:String,
  sensor:String,
  controlPort:String,
  tcpConnector:String,
  stickoutMm:Float
};

/**
 * Spindle control and sensed feed, derived from the mounted carrier and its bit.
 * Start and vacuum are digital; direction is digital (true reverses), and program
 * is an integral analogue slot number, with zero meaning no selected program.
 */
typedef ScrewdriverControl = {
  member:String,
  channel:String,
  directionChannel:String,
  programChannel:String,
  vacuumChannel:String,
  sensor:String,
  controlPort:String,
  tcpConnector:String,
  bitMember:String,
  feedJoint:String,
  spindleJoint:String,
  strokeEncoder:String,
  bit:materia.project.SceneArtifact.SceneArtifactScrewdriverBit,
  maxTorque:Float,
  maxSpeed:Float,
  strokeMm:Float,
  springRate:Float
};

/**
 * What it takes to run an end effector, read from the facets its parts declare: the digital
 * controls that work its gripper, vacuum and changer lock, each on a channel named
 * `<prefix>/<member>.<action>`; the vacuum pressure sensor, if it has one, as
 * `<prefix>/<member>.<signal port>`; where its suction cups touch; and its arc torches, each with
 * the arc channel `<prefix>/<member>.arc` and, with it, the wire speed, voltage and weld sensor of an
 * `ArcTorchControl`. Each control drives a consumer inlet of the right
 * service that its configuration supplies. A runtime, real or simulated, binds these; nothing here
 * depends on one.
 */
class EndEffectorControls {
  public final controls:Array<EndEffectorControl>;
  public final vacuumSensor:Null<String>;
  public final suctions:Array<SuctionContact>;
  public final grippers:Array<GripperContact>;
  public final arcs:Array<ArcTorchControl>;
  public final drivers:Array<ScrewdriverControl>;

  function new(controls:Array<EndEffectorControl>,
      vacuumSensor:Null<String>,
      suctions:Array<SuctionContact>,
      grippers:Array<GripperContact>,
      arcs:Array<ArcTorchControl>,
      drivers:Array<ScrewdriverControl>) {
    this.controls = controls;
    this.vacuumSensor = vacuumSensor;
    this.suctions = suctions;
    this.grippers = grippers;
    this.arcs = arcs;
    this.drivers = drivers;
  }

  /** The first arc torch's channel, or null when the effector has none. */
  public function arcChannel():Null<String> return arcs.length == 0 ? null : arcs[0].channel;

  /** The vacuum control's channel, or null when the effector has none. */
  public function vacuumChannel():Null<String> {
    for (control in controls) {
      if (control is Vacuum(channel, _, _)) {
        return channel;
      }
    }
    return null;
  }

  /** A physical gripper's logical close channel, by its assembly member ID. */
  public function gripperChannel(member:String):Null<String> {
    for (control in controls) {
      switch control {
        case Gripper(channel, owner, _, _) if (owner == member):
          return channel;
        case _:
      }
    }
    return null;
  }

  public static function derive(configuration:EndEffector, prefix:String):EndEffectorControls {
    if (configuration == null) throw "End effector configuration is required";
    var controls:Array<EndEffectorControl> = [];
    var suctions:Array<SuctionContact> = [];
    var grippers:Array<GripperContact> = [];
    var arcs:Array<ArcTorchControl> = [];
    var drivers:Array<ScrewdriverControl> = [];
    var sensorId:Null<String> = null;
    var occurrences = materia.assembly.AssemblyDefinitionFlattener.flatten(configuration.definition()).occurrences;
    var hasVacuum = false, hasLock = false;
    var hasExplicitVacuumValve = false;
    for (member in configuration.components()) {
      if (machinekit.pneumatic.VacuumValveFacet.of(member.component)
        != null) {
        hasExplicitVacuumValve = true;
      }
    }
    for (member in configuration.components()) {
      for (facet in member.component.facets()) {
        var name = '$prefix/${member.id}';
        switch facet {
          case grip is GripFacet:
            if (grip.openPort == grip.closePort) throw "Ambiguous gripper runtime ports";
            requireInlet(configuration, member.id, grip.openPort, [PortKind.Pneumatic, PortKind.Signal]);
            requireInlet(configuration, member.id, grip.closePort, [PortKind.Pneumatic, PortKind.Signal]);
            controls.push(Gripper('$name.close', member.id, grip.openPort, grip.closePort));
            var owners = [for (occurrence in occurrences) if (occurrence.id == member.id) occurrence];
            if (owners.length != 1) throw "Gripper contact lost its CAD occurrence";
            var scope = owners[0].includePath == null ? "" : owners[0].includePath;
            var pads = [for (pad in grip.padMembers) scope == "" ? pad : scope + "/" + pad];
            var envelope = [for (occurrence in occurrences) if ((occurrence.includePath ?? "") == scope) occurrence.id];
            for (pad in pads) {
              if (!envelope.contains(pad)) throw 'Gripper has no CAD contact member "$pad"';
            }
            var sensorParts:Array<String> = [];
            if (prefix != null && prefix != "") sensorParts.push(prefix);
            if (scope != "") sensorParts.push(scope);
            sensorParts.push(grip.graspSensor);
            grippers.push({
              member: member.id,
              connector: grip.contactConnector,
              sensor: sensorParts.join("/"),
              padMembers: pads,
              envelopeMembers: envelope,
              minimumPartWidthMm: grip.minimumPartWidthMm,
              nominalPartWidthMm: grip.nominalPartWidthMm,
              maximumPartWidthMm: grip.maximumPartWidthMm,
              fingerLengthMm: grip.fingerLengthMm,
              fingerPadFrictionCoefficient: grip.fingerPadFrictionCoefficient,
              fingerPadTorsionalFrictionMm: grip.fingerPadTorsionalFrictionMm
            });
          case actuator is machinekit.pneumatic.VacuumActuatorFacet:
            if (hasExplicitVacuumValve) continue;
            if (hasVacuum) throw "Ambiguous vacuum runtime ports";
            requireInlet(configuration, member.id, actuator.inletPort, [PortKind.Pneumatic, PortKind.Signal]);
            controls.push(Vacuum('$name.enable', member.id, actuator.inletPort));
            hasVacuum = true;
          case valve is machinekit.pneumatic.VacuumValveFacet:
            if (hasVacuum) throw "Ambiguous vacuum runtime ports";
            requireInlet(configuration, member.id, valve.controlPort, [PortKind.Signal]);
            controls.push(Vacuum('$name.enable', member.id, valve.controlPort));
            hasVacuum = true;
          case lock is ChangerLockFacet:
            if (hasLock) throw "Ambiguous changer-lock runtime ports";
            requireInlet(configuration, member.id, lock.inletPort, [PortKind.Pneumatic]);
            controls.push(Lock('$name.lock', member.id, lock.inletPort));
            hasLock = true;
          case sensor is machinekit.pneumatic.VacuumPressureSensorFacet:
            if (sensorId != null) throw "Ambiguous vacuum pressure sensors";
            requireInlet(configuration, member.id, sensor.vacuumPort, [PortKind.Vacuum]);
            var signal = member.component.port(sensor.signalPort);
            if (signal.role != PortRole.Supply
              || signal.kind != PortKind.Signal) {
              throw 'Pressure sensor "$name" needs a signal supply';
            }
            sensorId = '$name.${sensor.signalPort}';
          case suction is machinekit.pneumatic.SuctionFacet:
            suctions.push({member: member.id, connector: suction.contactConnector});
          case driver is machinekit.screwdriving.ScrewdriverFacet:
            requireInlet(configuration, member.id, driver.controlPort, [PortKind.Signal]);
            if (drivers.length > 0) throw "Ambiguous screwdriver runtime ports";
            var bitMembers = [for (candidate in configuration.components()) if (candidate.component
              == driver.bit) candidate.id];
            if (bitMembers.length != 1) throw 'Screwdriver "${member.id}" lost its unique CAD bit occurrence';
            var parent = name.splitOnceLast("/")?.before;
            var scope = parent == null ? "" : parent + "/";
            controls.push(Driver('$name.drive',
              '$name.direction',
              '$name.program',
              '$name.vacuum',
              member.id,
              driver.controlPort));
            drivers.push({
              member: member.id,
              channel: '$name.drive',
              directionChannel: '$name.direction',
              programChannel: '$name.program',
              vacuumChannel: '$name.vacuum',
              sensor: '$name.screwdriver',
              controlPort: driver.controlPort,
              tcpConnector: driver.tcpConnector,
              bitMember: bitMembers[0],
              feedJoint: scope + driver.feedJoint,
              spindleJoint: scope + driver.spindleJoint,
              strokeEncoder: scope + driver.strokeEncoder,
              bit: driver.bit.driveData(),
              maxTorque: driver.maxTorque,
              maxSpeed: driver.maxSpeed,
              strokeMm: driver.strokeMm,
              springRate: driver.springRate
            });
          case torch is machinekit.welding.ArcTorchFacet:
            requireInlet(configuration, member.id, torch.controlPort, [PortKind.Signal]);
            if (arcs.length > 0) throw "Ambiguous arc torch runtime ports";
            controls.push(Arc('$name.arc', member.id, torch.controlPort));
            arcs.push({
              member: member.id,
              channel: '$name.arc',
              wireSpeedChannel: '$name.wire_speed',
              voltageChannel: '$name.voltage',
              sensor: '$name.weld',
              controlPort: torch.controlPort,
              tcpConnector: torch.tcpConnector,
              stickoutMm: torch.stickoutMm
            });
          case _:
        }
      }
    }
    if (sensorId != null && !hasVacuum) throw "Vacuum pressure sensor has no bound vacuum actuator";
    if (drivers.length > 0 && (arcs.length > 0 || grippers.length > 0
      || suctions.length > 0)) {
      throw "A screwdriver cannot share its mounted end effector with another process tool";
    }
    return new EndEffectorControls(controls, sensorId, suctions, grippers, arcs, drivers);
  }

  static function requireInlet(configuration:EndEffector,
      instanceId:String, portName:String, allowed:Array<PortKind>):Void {
    for (member in configuration.components()) {
      if (member.id == instanceId) {
        var port = member.component.port(portName);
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
