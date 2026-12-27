package processkit.session;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import nativekit.sim.SimObject;
import processkit.session.AssemblyRobot.AssemblyPart;
import processkit.session.SessionCapabilities.SessionStopSafety;
import processkit.session.SessionCapabilities.SessionVirtualDevices;
import processkit.simulation.SimulatedWelder;
import processkit.tool.GroundedWork;
import processkit.tool.WeldArcModel.WeldArcConfig;
import robotkit.control.PneumaticGripperController;
import robotkit.simulation.SimulatedGripperContacts;
import robotkit.simulation.SimulatedSuctionTool;
import robotkit.simulation.Simulation;
import robotkit.tool.ConvexSolid;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** A scene object the simulation owns, by scene id. */
typedef GripObject = {id:String, object:SimObject};

/**
 * The simulated tools of a session's robots, as a member of the session: they act after each step
 * on their own, so this only resets them with the session and reports what they hold.
 */
class SimulatedTools implements SessionMember implements SessionStopSafety implements SessionVirtualDevices {
  public final tools:Array<SimulatedSuctionTool> = [];
  public final grippers:Array<SimulatedGripperContacts> = [];
  /** The grippers' controller logic, reset with the session like the valves it drives. */
  public final gripperControllers:Array<PneumaticGripperController> = [];
  public final welders:Array<SimulatedWelder> = [];
  public final screwdrivers:Array<processkit.screwdriving.simulation.SimulatedScrewdriver> = [];
  public final screwFeeders:Array<SimulatedScrewFeeder> = [];
  public final blowFeeds:Array<SimulatedBlowFeed> = [];
  final contactProbes:Array<SimulatedToolContact> = [];
  final forceTorqueProbes:Array<SimulatedToolForceTorque> = [];
  final objects:Array<GripObject>;
  final simulation:Simulation;

  public function new(objects:Array<GripObject>, simulation:Simulation) {
    this.objects = objects;
    this.simulation = simulation;
  }

  public function add(tool:SimulatedSuctionTool):SimulatedSuctionTool {
    tools.push(tool);
    return tool;
  }

  /** Declared sealing face frames in their carrier link frame; connector +Y points out of the cup. */
  public static function suctionContactFrames(robot:AssemblyRobot,
      tool:SceneArtifactRobotTool,
      project:SessionBuildContext):Null<Array<robotkit.simulation.SimulatedSuctionTool.SuctionContactFrame>> {
    var references = tool.suctionContacts;
    if (references == null) return null;
    var definition = project.assemblyDefinition(), physical = project.physical();
    if (definition == null || physical == null) throw "Suction contacts need the project's assembly";
    var flat = AssemblyDefinitionFlattener.flattenView(definition);
    var result:Array<robotkit.simulation.SimulatedSuctionTool.SuctionContactFrame> = [];
    for (reference in references) {
      var connector:Null<AssemblyFrame> = null;
      for (item in flat.occurrences) {
        if (item.id
          == reference.occurrence) {
          for (component in flat.definitions) {
            if (component.id
              == item.definition) {
              for (value in component.connectors) {
                if (value.name
                  == reference.connector) {
                  connector = value.frame;
                }
              }
            }
          }
        }
      }
      if (connector == null) throw 'Suction contact "${reference.occurrence}/${reference.connector}" is missing';
      var part = robot.part("project:" + reference.occurrence), scale = physical.metresPerUnit;
      var pose = AssemblyFrames.compose(part.offset, new AssemblyFrame(connector.x * scale, connector.y * scale,
        connector.z * scale, connector.qx, connector.qy, connector.qz, connector.qw));
      result.push(new SuctionContactFrame(linkIndex: part.linkIndex,
        linkFromContact: Transform3.from(new Vec3(pose.x, pose.y, pose.z),
        new Quat(pose.qx, pose.qy, pose.qz, pose.qw))));
    }
    if (result.length == 0) throw "Suction tool has no declared contact faces";
    return result;
  }

  public function addGripper(gripper:SimulatedGripperContacts, controller:PneumaticGripperController):Void {
    grippers.push(gripper);
    gripperControllers.push(controller);
  }

  public function addWelder(welder:SimulatedWelder):SimulatedWelder {
    welders.push(welder);
    return welder;
  }

  /**
   * The welder a `torch` robot tool describes, on the link of the assembly robot that carries the torch. The wire
   * tip is the tool's contact connector and the wire runs along its +Z. Grounded CAD hulls follow either their
   * robot link or their independent scene object. Missing or disabled collision geometry is refused.
   */
  public function welderFor(simulation:Simulation,
      robot:AssemblyRobot,
      robotIndex:Int,
      tool:SceneArtifactRobotTool,
      project:SessionBuildContext):SimulatedWelder {
    var welding = tool.torch;
    var sensor = tool.sensor;
    if (welding == null || sensor == null) throw 'Robot tool "${tool.channel}" is not a torch with a weld sensor';
    var physical = project.physical();
    var metres = physical?.metresPerUnit ?? 1.0;
    var definition = project.assemblyDefinition();
    if (definition == null) throw "A torch needs the project's assembly";
    var flat = AssemblyDefinitionFlattener.flattenView(definition);
    var contact:Null<AssemblyFrame> = null;
    for (item in flat.occurrences) {
      if (item.id
        == tool.contact.occurrence) {
        for (component in flat.definitions) {
          if (component.id
            == item.definition) {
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
    if (contact == null) throw 'Torch connector "${tool.contact.occurrence}/${tool.contact.connector}" does not exist';
    var part = robot.part("project:" + tool.contact.occurrence);
    var tip = AssemblyFrames.compose(part.offset,
      new AssemblyFrame(contact.x * metres, contact.y * metres, contact.z * metres, contact.qx, contact.qy, contact.qz,
      contact.qw));
    var wire = AssemblyRobot.rotate([tip.qx, tip.qy, tip.qz, tip.qw], [0.0, 0.0, 1.0]);
    var work = new GroundedWork();
    var parts = new SimulationAssemblyParts(simulation, [robot], objects, project);
    for (id in welding.groundedWork) {
      var body = parts.get("project:" + id);
      if (body.pieces.length == 0) throw 'Grounded work "$id" has no CAD collision hull';
      for (piece in body.pieces) {
        work.add(new ConvexSolid(piece), () -> {
          var live = body.pose();
          return Transform3.fromArrays(live.position, live.rotation);
        });
      }
    }
    return new SimulatedWelder(simulation,
      robot.runtime,
      robotIndex,
      part.linkIndex,
      [tip.x, tip.y, tip.z],
      wire,
      work,
      tool.channel,
      welding.wireSpeedChannel,
      welding.voltageChannel,
      sensor,
      new WeldArcConfig(maxCurrentA: welding.maxCurrentA,
      efficiency: welding.efficiency,
      wireDiameterMm: welding.wireDiameterMm,
      stickoutMm: welding.stickoutMm));
  }

  public function addScrewdriver(driver:processkit.screwdriving.simulation.SimulatedScrewdriver):processkit.screwdriving
    .simulation.SimulatedScrewdriver {
    screwdrivers.push(driver);
    return driver;
  }

  /** An idle observer for the authored driver. A qualified joint is configured explicitly before use. */
  public function screwdriverFor(simulation:Simulation,
      robot:AssemblyRobot,
      robotIndex:Int,
      tool:SceneArtifactRobotTool,
      project:SessionBuildContext):processkit.screwdriving.simulation.SimulatedScrewdriver {
    var driver = tool.screwdriver, sensor = tool.sensor, definition = project.assemblyDefinition();
    if (driver == null
      || sensor == null || definition == null) {
      throw "A screwdriver needs its capability, sensor and assembly";
    }
    var flat = AssemblyDefinitionFlattener.flattenView(definition);
    var physical = project.physical();
    var metres = physical?.metresPerUnit ?? 1.0;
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
    var part = robot.part("project:" + tool.contact.occurrence);
    var tip = AssemblyFrames.compose(part.offset,
      new AssemblyFrame(contact.x * metres, contact.y * metres, contact.z * metres, contact.qx, contact.qy, contact.qz,
      contact.qw));
    var feed = -1, spindle = -1;
    for (i in 0...robot.model.joints.length) {
      if (robot.model.joints[i].id == driver.feedJoint) feed = i;
      if (robot.model.joints[i].id == driver.spindleJoint) spindle = i;
    }
    if (feed < 0 || spindle < 0) throw "Screwdriver's declared tool joints are absent from its robot";
    var spindleDefinition = robot.model.joints[spindle];
    var spindleParent = robot.model.links.indexOf(spindleDefinition.parent);
    if (spindleParent < 0) throw "Screwdriver's spindle joint has no parent link in its robot";
    var parentPose = simulation.linkPose(robotIndex, spindleParent);
    var parentRotation = new Quat(parentPose.rotation[0],
      parentPose.rotation[1],
      parentPose.rotation[2],
      parentPose.rotation[3]);
    var spindleFrameRotation = Quat.fromArray(spindleDefinition.parentFrameRotation);
    var spindleAxisWorld = parentRotation.rotate(spindleFrameRotation.rotate(Vec3.fromArray(spindleDefinition.axis)));
    var toolPose = simulation.linkPose(robotIndex, part.linkIndex);
    var toolRotation = new Quat(toolPose.rotation[0], toolPose.rotation[1], toolPose.rotation[2], toolPose.rotation[3]);
    var toolAxisLocal = AssemblyRobot.rotate([tip.qx, tip.qy, tip.qz, tip.qw], [0.0, 0.0, 1.0]);
    var toolAxisWorld = toolRotation.rotate(Vec3.fromArray(toolAxisLocal));
    var spindleAxisAlignment = spindleAxisWorld.dot(toolAxisWorld);
    var tcpFrame = Transform3.from(new Vec3(tip.x, tip.y, tip.z), new Quat(tip.qx, tip.qy, tip.qz, tip.qw));
    var contactSensors = [for (candidate in project.robotSensors()) if (candidate.kind == "tool_contact"
      && candidate.mount.occurrence == tool.contact.occurrence
      && candidate.mount.connector == tool.contact.connector) candidate];
    for (candidate in contactSensors) {
      var probe = new SimulatedToolContact(simulation,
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
        var sensorOccurrence = [for (occurrence in flat.occurrences) if (occurrence.id
          == candidate.mount.occurrence) occurrence];
        if (sensorOccurrence.length != 1) continue;
        var sensorPart:Null<AssemblyPart> = null;
        try sensorPart = robot.part("project:" + candidate.mount.occurrence) catch (_:Exception) {
          // Occurrence is absent from this robot's assembly; skip optional force/torque probe.
        }
        if (sensorPart == null) continue;
        var contactLinks = downstreamContactLinks(robot.model, sensorPart.linkIndex, part.linkIndex);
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
        var sensorFrame = AssemblyFrames.compose(sensorPart.offset,
          new AssemblyFrame(sensorConnector.x * metres, sensorConnector.y * metres, sensorConnector.z * metres,
          sensorConnector.qx, sensorConnector.qy, sensorConnector.qz, sensorConnector.qw));
        var probe = new SimulatedToolForceTorque(simulation,
          robot.runtime,
          robotIndex,
          sensorPart.linkIndex,
          contactLinks,
          candidate.id,
          Transform3.from(new Vec3(sensorFrame.x, sensorFrame.y, sensorFrame.z),
          new Quat(sensorFrame.qx, sensorFrame.qy, sensorFrame.qz, sensorFrame.qw)));
        forceTorqueProbes.push(probe);
        simulation.addStepObserver(probe);
      }
    }
    return new processkit.screwdriving.simulation.SimulatedScrewdriver(simulation,
      robot.runtime,
      robotIndex,
      part.linkIndex,
      feed,
      spindle,
      [tip.x, tip.y, tip.z],
      toolAxisLocal,
      {
        start: tool.channel,
        direction: driver.directionChannel,
        program: driver.programChannel,
        vacuum: driver.vacuumChannel
      },
      sensor,
      driver.strokeMm,
      driver.maxSpeed,
      driver.maxTorque,
      driver.springRate,
      spindleAxisAlignment,
      robot.model.turningInertia(robot.model.joints[spindle]),
      robot.model.turningInertia(robot.model.joints[feed]));
  }

  /** Tool contact links below the sensor, stopping at the named sensor-bearing link. */
  static function downstreamContactLinks(model:robotkit.model.RobotModel,
      sensorLink:Int, toolLink:Int):Null<Array<Int>> {
    if (model == null || sensorLink < 0
      || toolLink < 0 || sensorLink >= model.links.length || toolLink >= model.links.length) {
      return null;
    }
    if (sensorLink == toolLink) return [toolLink];
    var current = toolLink, result:Array<Int> = [], visited = new Map<Int, Bool>();
    while (current != sensorLink) {
      if (current < 0 || current >= model.links.length || visited.exists(current)) return null;
      visited.set(current, true);
      result.push(current);
      var child = model.links[current], parents = [for (joint in model.joints) if (joint.child == child) joint.parent];
      if (parents.length != 1) return null;
      current = model.links.indexOf(parents[0]);
    }
    return result;
  }

  /** Scene ids of the objects the tools hold right now. */
  public function heldIds():Array<String> {
    var result:Array<String> = [];
    for (driver in screwdrivers) {
      var held = driver.carried();
      if (held != null) {
        for (entry in objects) {
          if (entry.object == held) result.push(entry.id);
        }
      }
    }
    for (tool in tools) {
      var held = tool.carriedObject();
      if (held != null) {
        for (entry in objects) {
          if (entry.object == held) result.push(entry.id);
        }
      }
    }
    var runtimes:Array<robotkit.runtime.RobotRuntime> = [];
    var images:Array<Array<robotkit.runtime.RobotContact>> = [];
    for (gripper in grippers) {
      var image = runtimes.indexOf(gripper.runtime);
      if (image < 0) {
        image = runtimes.length;
        runtimes.push(gripper.runtime);
        images.push(simulation.robotContacts(gripper.runtime));
      }
      for (handle in gripper.grippedObjects(images[image])) {
        for (entry in objects) {
          if (entry.object.handle.rawValue
            == handle && !result.contains(entry.id)) {
            result.push(entry.id);
          }
        }
      }
    }
    return result;
  }

  /** The session's free objects, by scene id. */
  public function objectsByScene():Array<GripObject> return objects;

  public function feed():Void {
    for (driver in screwdrivers) driver.prepareCarriage();
  }

  public function beforeReset():Void {
    for (driver in screwdrivers) driver.beforeReset();
  }

  /** A stopped session leaves its welders and feeders safe. */
  public function makeSafe():Void {
    safeWelders();
    safeFeeders();
  }

  public function welderRobot():Int return welders.length == 0 ? -1 : welders[0].robotIndex;

  public function nutrunnerRobot():Int return screwdrivers.length == 0
    ? -1 : screwdrivers[0].robotIndex;

  public function safeFeeders():Void {
    for (feeder in screwFeeders) feeder.safe();
    for (feeder in blowFeeds) feeder.safe();
  }

  public function safeWelders():Void {
    for (welder in welders) welder.supply?.safe();
  }

  public function reset():Void {
    for (probe in contactProbes) probe.reset();
    for (probe in forceTorqueProbes) probe.reset();
    for (tool in tools) tool.reset();
    for (controller in gripperControllers) controller.reset();
    for (welder in welders) welder.reset();
    for (driver in screwdrivers) driver.reset();
    for (feeder in screwFeeders) feeder.reset();
    for (feeder in blowFeeds) feeder.reset();
  }

  public function present():Void {}
  /** Nothing to retire: the session's own release takes what this member holds. */
  public function dispose(?releases:Array<() -> Void>):Void {}
}
