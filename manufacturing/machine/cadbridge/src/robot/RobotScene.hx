package materia.cadbridge.robot;

import materia.machine.assembly.MachineAssembly;
import materia.machine.robotics.EndEffector;
import materia.machine.welding.WeldingEquipment.WeldingEquipmentData;
import materia.process.SuctionArtifact;
import materia.process.WeldingArtifact;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;

/**
 * The robot records of a scene, read from the facets of a machine's parts: the tools its end
 * effector works and the sensors it carries. MachineKit says what the parts are; this says how a
 * robot runtime sees them.
 */
class RobotScene {
  /**
   * A robot's tools as its end effector `tool` declares them, its members' occurrences under
   * `prefix`: each suction cup's contact, worked by the effector's vacuum control channel and
   * reporting on its pressure sensor when it has one.
   */
  public static function robotTools(tool:EndEffector,
      prefix:String,
      ?welding:WeldingEquipmentData,
      ?suction:materia.process.SceneArtifactSuction):Array<SceneArtifactRobotTool> {
    final controls = EndEffectorControls.derive(tool, prefix);
    final members = [for (member in tool.components()) prefix + "/" + member.id];
    if (controls.drivers.length > 0) {
      return [for (driver in controls.drivers) {
        kind: "screwdriver", members: members.copy(), contact: {
          occurrence: prefix + "/" + driver.member,
          connector: driver.tcpConnector
        }, channel: driver.channel, sensor: driver.sensor, extensions: [ScrewdrivingArtifact.screwdriverExtension({
          bit: driver.bit,
          bitMember: prefix + "/" + driver.bitMember,
          directionChannel: driver.directionChannel,
          programChannel: driver.programChannel,
          vacuumChannel: driver.vacuumChannel,
          feedJoint: driver.feedJoint,
          spindleJoint: driver.spindleJoint,
          strokeEncoder: driver.strokeEncoder,
          maxTorque: driver.maxTorque,
          maxSpeed: driver.maxSpeed,
          strokeMm: driver.strokeMm,
          springRate: driver.springRate
        })]
      }];
    }
    if (controls.arcs.length > 0) return torchTools(controls, prefix, welding, members);
    if (controls.grippers.length > 0) {
      if (controls.suctions.length != 0) throw "A robot end effector cannot mix physical grippers and suction contacts";
      return [for (grip in controls.grippers) {
        final channel = controls.gripperChannel(grip.member);
        if (channel == null) throw 'Parallel gripper "${grip.member}" has no close control';
        final entry:SceneArtifactRobotTool = {
          kind: "gripper",
          members: members.copy(),
          contact: {occurrence: prefix + "/" + grip.member, connector: grip.connector},
          channel: channel,
          sensor: grip.sensor,
          gripper: {
            padMembers: [for (member in grip.padMembers) prefix + "/" + member],
            envelopeMembers: [for (member in grip.envelopeMembers) prefix + "/" + member],
            minimumPartWidthMm: grip.minimumPartWidthMm,
            nominalPartWidthMm: grip.nominalPartWidthMm,
            maximumPartWidthMm: grip.maximumPartWidthMm,
            fingerLengthMm: grip.fingerLengthMm,
            fingerPadFrictionCoefficient: grip.fingerPadFrictionCoefficient,
            fingerPadTorsionalFrictionMm: grip.fingerPadTorsionalFrictionMm
          }
        };
        entry;
      }];
    }
    final cupContacts = [
      for (cup in controls.suctions) {occurrence: prefix + "/" + cup.member, connector: cup.connector}
    ];
    final model = suction ?? materia.process.SceneArtifactSuction.SuctionModels.standard();
    final channel = controls.vacuumChannel();
    if (channel == null) throw "The suction tool has no vacuum control";
    if (controls.suctions.length > 1) {
      final primary = tool.primaryFrame;
      if (primary == null) throw "A multi-cup suction tool needs an explicit primary working frame";
      final contact = tool.workingFrameReference(primary);
      final group:SceneArtifactRobotTool = controls.vacuumSensor != null ? {
        kind: "suction",
        members: members.copy(),
        contact: {occurrence: prefix + "/" + contact.instanceId, connector: contact.connectorName},
        channel: channel,
        sensor: controls.vacuumSensor,
        extensions: [SuctionArtifact.toolExtension(model, cupContacts)]
      } : {
        kind: "suction",
        members: members.copy(),
        contact: {occurrence: prefix + "/" + contact.instanceId, connector: contact.connectorName},
        channel: channel,
        extensions: [SuctionArtifact.toolExtension(model, cupContacts)]
      };
      return [group];
    }
    return [for (cup in controls.suctions) {
      final entry:SceneArtifactRobotTool = controls.vacuumSensor != null ? {
        kind: "suction",
        members: members.copy(),
        contact: {occurrence: prefix + "/" + cup.member, connector: cup.connector},
        channel: channel,
        sensor: controls.vacuumSensor,
        extensions: [SuctionArtifact.toolExtension(model, cupContacts)]
      } : {
        kind: "suction",
        members: members.copy(),
        contact: {occurrence: prefix + "/" + cup.member, connector: cup.connector},
        channel: channel,
        extensions: [SuctionArtifact.toolExtension(model, cupContacts)]
      };
      entry;
    }];
  }

  /**
   * Each arc torch as a `torch` tool: its wire tip as the contact, its three channels and weld sensor, and the
   * welder behind it (`welding`: the supply's limits, the wire, and the work the circuit returns through, found by
   * `WeldingEquipment.of`).
   */
  static function torchTools(controls:EndEffectorControls,
      prefix:String,
      welding:Null<WeldingEquipmentData>,
      members:Array<String>):Array<SceneArtifactRobotTool> {
    if (welding == null) throw "A torch needs the welding equipment of its cell: pass WeldingEquipment.of(...)";
    return [for (arc in controls.arcs) {
      kind: "torch", members: members.copy(), contact: {
        occurrence: prefix + "/" + arc.member,
        connector: arc.tcpConnector
      }, channel: arc.channel, sensor: arc.sensor, extensions: [WeldingArtifact.torchExtension({
        wireSpeedChannel: arc.wireSpeedChannel,
        voltageChannel: arc.voltageChannel,
        groundedWork: welding.groundedWork.copy(),
        maxCurrentA: welding.maxCurrentA,
        efficiency: welding.efficiency,
        wireDiameterMm: welding.wireDiameterMm,
        stickoutMm: arc.stickoutMm,
        maxWireSpeedMPerMin: welding.maxWireSpeedMPerMin,
        depositionEfficiency: welding.depositionEfficiency
      })]
    }];
  }

  /**
   * The sensors `robot` declares, its members' occurrences under `prefix`: each planar scanner and camera,
   * mounted at its scan or optical connector and named after its occurrence.
   */
  public static function robotSensors(robot:MachineAssembly, prefix:String):Array<SceneArtifactRobotSensor> {
    final result:Array<SceneArtifactRobotSensor> = [];
    for (entry in robot.components()) {
      final scanner = materia.machine.sensing.PlanarScannerFacet.of(entry.component);
      if (scanner != null) {
        result.push({
          kind: "lidar",
          id: prefix + entry.id,
          mount: {occurrence: prefix + entry.id, connector: scanner.scanConnector},
          updateRate: scanner.rateHz,
          lidar: {rayCount: scanner.rayCount, maxRange: scanner.maxRangeMeters}
        });
      }
      final camera = materia.machine.sensing.CameraFacet.of(entry.component);
      if (camera != null) {
        result.push({
          kind: "camera",
          id: prefix + entry.id,
          mount: {occurrence: prefix + entry.id, connector: camera.opticalConnector},
          updateRate: camera.rateHz,
          camera: camera.model
        });
      }
      final profiler = LaserLineProfilerFacet.of(entry.component);
      if (profiler != null) {
        result.push({
          kind: "laser",
          id: prefix + entry.id,
          mount: {occurrence: prefix + entry.id, connector: profiler.cameraConnector},
          updateRate: profiler.rateHz,
          laser: profiler.configuration()
        });
      }
      final driver = materia.machine.screwdriving.ScrewdriverFacet.of(entry.component);
      if (driver != null) {
        result.push({
          kind: "tool_contact",
          id: prefix + entry.id + "/contact",
          mount: {occurrence: prefix + entry.id, connector: driver.tcpConnector}
        });
      }
    }
    return result;
  }

}
