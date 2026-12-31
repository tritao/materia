package materia.process.screwdriving.session;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.screwdriving.simulation.SimulatedScrewdriver;
import materia.process.session.AssemblyRobot;
import materia.process.session.AssemblyRobot.AssemblyPart;
import materia.process.session.SimulatedToolDevice;
import materia.process.session.SimulatedTools;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.robot.simulation.Simulation;
import materia.sim.SimObject;
import materia.sim.runtime.SessionBuildContext;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** The mounted screwdrivers of a session, their feeders and the probes on their tips. */
class ScrewdrivingTools implements SimulatedToolDevice {
  public final drivers:Array<SimulatedScrewdriver> = [];
  public final screwFeeders:Array<SimulatedScrewFeeder> = [];
  public final blowFeeds:Array<SimulatedBlowFeed> = [];
  final contactProbes:Array<SimulatedToolContact> = [];
  final forceTorqueProbes:Array<SimulatedToolForceTorque> = [];

  function new() {}

  /** The screwdriving devices of `tools`, adding an empty set when it has none. */
  public static function of(tools:SimulatedTools):ScrewdrivingTools {
    for (device in tools.devices) {
      final found = device as? ScrewdrivingTools;
      if (found != null) return found;
    }
    final created = ScrewdrivingTools();
    tools.devices.push(created);
    return created;
  }

  /** An idle observer for the authored driver. A qualified joint is configured explicitly before use. */
  public function driverFor(simulation:Simulation,
      robot:AssemblyRobot,
      robotIndex:Int,
      tool:SceneArtifactRobotTool,
      project:SessionBuildContext):SimulatedScrewdriver {
    final driver = ScrewdrivingArtifact.screwdriver(tool);
    final sensor = tool.sensor;
    final definition = project.assemblyDefinition();
    if (driver == null
      || sensor == null || definition == null) {
      throw "A screwdriver needs its capability, sensor and assembly";
    }
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    final physical = project.physical();
    final metres = physical?.metresPerUnit ?? 1.0;
    var contact:Null<AssemblyFrame> = null;
    for (occurrence in flat.occurrences) {
      if (occurrence.id
        == tool.contact.occurrence) {
        for (component in flat.definitions) {
          if (component.id
            == occurrence.definition) {
            for (connector in component.connectors) {
              if (connector.name
                == tool.contact.connector) {
                contact = connector.frame;
              }
            }
          }
        }
      }
    }
    if (contact
      == null) {
      throw 'Screwdriver connector "${tool.contact.occurrence}/${tool.contact.connector}" does not exist';
    }
    final part = robot.part("project:" + tool.contact.occurrence);
    final tip = AssemblyFrames.compose(part.offset,
      AssemblyFrame(contact.x * metres, contact.y * metres, contact.z * metres, contact.qx, contact.qy, contact.qz,
      contact.qw));
    var feed = -1;
    var spindle = -1;
    for (i in 0...robot.model.joints.length) {
      if (robot.model.joints[i].id == driver.feedJoint) feed = i;
      if (robot.model.joints[i].id == driver.spindleJoint) spindle = i;
    }
    if (feed < 0 || spindle < 0) throw "Screwdriver's declared tool joints are absent from its robot";
    final spindleDefinition = robot.model.joints[spindle];
    final spindleParent = robot.model.links.indexOf(spindleDefinition.parent);
    if (spindleParent < 0) throw "Screwdriver's spindle joint has no parent link in its robot";
    final parentPose = simulation.linkPose(robotIndex, spindleParent);
    final parentRotation = Quat(parentPose.rotation[0],
      parentPose.rotation[1],
      parentPose.rotation[2],
      parentPose.rotation[3]);
    final spindleFrameRotation = Quat.fromArray(spindleDefinition.parentFrameRotation);
    final spindleAxisWorld = parentRotation.rotate(spindleFrameRotation.rotate(Vec3.fromArray(spindleDefinition.axis)));
    final toolPose = simulation.linkPose(robotIndex, part.linkIndex);
    final toolRotation = Quat(toolPose.rotation[0], toolPose.rotation[1], toolPose.rotation[2], toolPose.rotation[3]);
    final toolAxisLocal = AssemblyRobot.rotate([tip.qx, tip.qy, tip.qz, tip.qw], [0.0, 0.0, 1.0]);
    final toolAxisWorld = toolRotation.rotate(Vec3.fromArray(toolAxisLocal));
    final spindleAxisAlignment = spindleAxisWorld.dot(toolAxisWorld);
    final tcpFrame = Transform3.from(Vec3(tip.x, tip.y, tip.z), Quat(tip.qx, tip.qy, tip.qz, tip.qw));
    final contactSensors = [for (candidate in project.robotSensors()) if (candidate.kind == "tool_contact"
      && candidate.mount.occurrence == tool.contact.occurrence
      && candidate.mount.connector == tool.contact.connector) candidate];
    for (candidate in contactSensors) {
      final probe = SimulatedToolContact(simulation,
        robot.runtime,
        robotIndex,
        part.linkIndex,
        candidate.id,
        tcpFrame);
      contactProbes.push(probe);
      simulation.addStepObserver(probe);
    }
    if (simulation.supportsContactWrenches()) {
      for (candidate in project.robotSensors()) {
        if (candidate.kind != "force_torque") continue;
        final sensorOccurrence = [for (occurrence in flat.occurrences) if (occurrence.id
          == candidate.mount.occurrence) occurrence];
        if (sensorOccurrence.length != 1) continue;
        var sensorPart:Null<AssemblyPart> = null;
        try sensorPart = robot.part("project:" + candidate.mount.occurrence) catch (_:Exception) {
          // Occurrence is absent from this robot's assembly; skip optional force/torque probe.
        }
        if (sensorPart == null) continue;
        final contactLinks = downstreamContactLinks(robot.model, sensorPart.linkIndex, part.linkIndex);
        if (contactLinks == null) continue;
        var sensorConnector:Null<AssemblyFrame> = null;
        for (component in flat.definitions) {
          if (component.id
            == sensorOccurrence[0].definition) {
            for (connector in component.connectors) {
              if (connector.name
                == candidate.mount.connector) {
                sensorConnector = connector.frame;
              }
            }
          }
        }
        if (sensorConnector
          == null) {
          throw 'Force/torque sensor "${candidate.id}" has no connector "${candidate.mount.connector}"';
        }
        final sensorFrame = AssemblyFrames.compose(sensorPart.offset,
          AssemblyFrame(sensorConnector.x * metres, sensorConnector.y * metres, sensorConnector.z * metres,
          sensorConnector.qx, sensorConnector.qy, sensorConnector.qz, sensorConnector.qw));
        final probe = SimulatedToolForceTorque(simulation,
          robot.runtime,
          robotIndex,
          sensorPart.linkIndex,
          contactLinks,
          candidate.id,
          Transform3.from(Vec3(sensorFrame.x, sensorFrame.y, sensorFrame.z),
          Quat(sensorFrame.qx, sensorFrame.qy, sensorFrame.qz, sensorFrame.qw)));
        forceTorqueProbes.push(probe);
        simulation.addStepObserver(probe);
      }
    }
    return SimulatedScrewdriver(simulation,
      robot.runtime,
      {
        robotIndex: robotIndex,
        linkIndex: part.linkIndex,
        feedJoint: feed,
        spindleJoint: spindle,
        tipPosition: [tip.x, tip.y, tip.z],
        axis: toolAxisLocal,
        spindleAxisAlignment: spindleAxisAlignment
      },
      {
        start: tool.channel,
        direction: driver.directionChannel,
        program: driver.programChannel,
        vacuum: driver.vacuumChannel
      },
      sensor,
      {
        strokeLimitMm: driver.strokeMm,
        maxSpeed: driver.maxSpeed,
        maxTorque: driver.maxTorque,
        springRate: driver.springRate,
        spindleInertia: robot.model.turningInertia(robot.model.joints[spindle]),
        feedMass: robot.model.turningInertia(robot.model.joints[feed])
      });
  }

  /** Tool contact links below the sensor, stopping at the named sensor-bearing link. */
  static function downstreamContactLinks(model:materia.robot.model.RobotModel,
      sensorLink:Int, toolLink:Int):Null<Array<Int>> {
    if (model == null || sensorLink < 0
      || toolLink < 0 || sensorLink >= model.links.length || toolLink >= model.links.length) {
      return null;
    }
    if (sensorLink == toolLink) return [toolLink];
    var current = toolLink;
    final result:Array<Int> = [];
    final visited = Map<Int, Bool>();
    while (current != sensorLink) {
      if (current < 0 || current >= model.links.length || visited.exists(current)) return null;
      visited.set(current, true);
      result.push(current);
      final child = model.links[current];
      final parents = [for (joint in model.joints) if (joint.child == child) joint.parent];
      if (parents.length != 1) return null;
      current = model.links.indexOf(parents[0]);
    }
    return result;
  }

  public function feed():Void {
    for (driver in drivers) driver.prepareCarriage();
  }

  public function beforeReset():Void {
    for (driver in drivers) driver.beforeReset();
  }

  public function reset():Void {
    for (probe in contactProbes) probe.reset();
    for (probe in forceTorqueProbes) probe.reset();
    for (driver in drivers) driver.reset();
    for (feeder in screwFeeders) feeder.reset();
    for (feeder in blowFeeds) feeder.reset();
  }

  public function makeSafe():Void {
    for (feeder in screwFeeders) feeder.safe();
    for (feeder in blowFeeds) feeder.safe();
  }

  public function heldObjects():Array<SimObject> {
    final result:Array<SimObject> = [];
    for (driver in drivers) {
      final held = driver.carried();
      if (held != null) result.push(held);
    }
    return result;
  }

  public function nutrunnerRobot():Int return drivers.length == 0 ? -1 : drivers[0].robotIndex;
}
