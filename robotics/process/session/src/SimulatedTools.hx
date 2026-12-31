package materia.process.session;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.SuctionArtifact;
import materia.process.WeldingArtifact;
import materia.process.simulation.SimulatedWelder;
import materia.process.tool.GroundedWork;
import materia.process.tool.WeldArcModel.WeldArcConfig;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.robot.control.PneumaticGripperController;
import materia.robot.simulation.SimulatedGripperContacts;
import materia.robot.simulation.SimulatedSuctionTool;
import materia.robot.simulation.Simulation;
import materia.robot.tool.ConvexSolid;
import materia.sim.SimObject;
import materia.sim.runtime.SessionBuildContext;
import materia.sim.runtime.SessionCapabilities.SessionStopSafety;
import materia.sim.runtime.SessionCapabilities.SessionVirtualDevices;
import materia.sim.runtime.SessionMember;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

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
  /** The simulated devices process packages have mounted. */
  public final devices:Array<SimulatedToolDevice> = [];

  public function new(final objects:Array<GripObject>, final simulation:Simulation) {}

  public function add(tool:SimulatedSuctionTool):SimulatedSuctionTool {
    tools.push(tool);
    return tool;
  }

  /** Declared sealing face frames in their carrier link frame; connector +Y points out of the cup. */
  public static function suctionContactFrames(robot:AssemblyRobot,
      tool:SceneArtifactRobotTool,
      project:SessionBuildContext):Null<Array<materia.robot.simulation.SimulatedSuctionTool.SuctionContactFrame>> {
    final references = SuctionArtifact.suction(tool)?.contacts;
    if (references == null) return null;
    final definition = project.assemblyDefinition();
    final physical = project.physical();
    if (definition == null || physical == null) throw "Suction contacts need the project's assembly";
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    final result:Array<materia.robot.simulation.SimulatedSuctionTool.SuctionContactFrame> = [];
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
      final part = robot.part("project:" + reference.occurrence);
      final scale = physical.metresPerUnit;
      final pose = AssemblyFrames.compose(part.offset, AssemblyFrame(connector.x * scale, connector.y * scale,
        connector.z * scale, connector.qx, connector.qy, connector.qz, connector.qw));
      result.push(SuctionContactFrame(linkIndex: part.linkIndex,
        linkFromContact: Transform3.from(Vec3(pose.x, pose.y, pose.z),
        Quat(pose.qx, pose.qy, pose.qz, pose.qw))));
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
    final welding = WeldingArtifact.torch(tool);
    final sensor = tool.sensor;
    if (welding == null || sensor == null) throw 'Robot tool "${tool.channel}" is not a torch with a weld sensor';
    final physical = project.physical();
    final metres = physical?.metresPerUnit ?? 1.0;
    final definition = project.assemblyDefinition();
    if (definition == null) throw "A torch needs the project's assembly";
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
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
    final part = robot.part("project:" + tool.contact.occurrence);
    final tip = AssemblyFrames.compose(part.offset,
      AssemblyFrame(contact.x * metres, contact.y * metres, contact.z * metres, contact.qx, contact.qy, contact.qz,
      contact.qw));
    final wire = AssemblyRobot.rotate([tip.qx, tip.qy, tip.qz, tip.qw], [0.0, 0.0, 1.0]);
    final work = GroundedWork();
    final parts = SimulationAssemblyParts(simulation, [robot], objects, project);
    for (id in welding.groundedWork) {
      final body = parts.get("project:" + id);
      if (body.pieces.length == 0) throw 'Grounded work "$id" has no CAD collision hull';
      for (piece in body.pieces) {
        work.add(ConvexSolid(piece), () -> {
          final live = body.pose();
          return Transform3.fromArrays(live.position, live.rotation);
        });
      }
    }
    return SimulatedWelder(simulation,
      robot.runtime,
      {
        robotIndex: robotIndex,
        linkIndex: part.linkIndex,
        tipPosition: [tip.x, tip.y, tip.z],
        wireDirection: wire
      },
      work,
      {
        arcChannel: tool.channel,
        wireSpeedChannel: welding.wireSpeedChannel,
        voltageChannel: welding.voltageChannel,
        sensorId: sensor
      },
      WeldArcConfig(maxCurrentA: welding.maxCurrentA,
      efficiency: welding.efficiency,
      wireDiameterMm: welding.wireDiameterMm,
      stickoutMm: welding.stickoutMm));
  }

  /** Scene ids of the objects the tools hold right now. */
  public function heldIds():Array<String> {
    final result:Array<String> = [];
    for (device in devices) {
      for (held in device.heldObjects()) {
        for (entry in objects) {
          if (entry.object == held) result.push(entry.id);
        }
      }
    }
    for (tool in tools) {
      final held = tool.carriedObject();
      if (held != null) {
        for (entry in objects) {
          if (entry.object == held) result.push(entry.id);
        }
      }
    }
    final runtimes:Array<materia.robot.runtime.RobotRuntime> = [];
    final images:Array<Array<materia.robot.runtime.RobotContact>> = [];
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
    for (device in devices) device.feed();
  }

  public function beforeReset():Void {
    for (device in devices) device.beforeReset();
  }

  /** A stopped session leaves its welders and process devices safe. */
  public function makeSafe():Void {
    safeWelders();
    for (device in devices) device.makeSafe();
  }

  public function welderRobot():Int return welders.length == 0 ? -1 : welders[0].robotIndex;

  public function nutrunnerRobot():Int {
    for (device in devices) {
      final robot = device.nutrunnerRobot();
      if (robot >= 0) return robot;
    }
    return -1;
  }

  public function safeWelders():Void {
    for (welder in welders) welder.supply?.safe();
  }

  public function reset():Void {
    for (tool in tools) tool.reset();
    for (controller in gripperControllers) controller.reset();
    for (welder in welders) welder.reset();
    for (device in devices) device.reset();
  }

  public function present():Void {}
  /** Nothing to retire: the session's own release takes what this member holds. */
  public function dispose(?releases:Array<() -> Void>):Void {}
}
