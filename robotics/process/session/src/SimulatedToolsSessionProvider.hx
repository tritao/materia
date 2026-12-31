package materia.process.session;

import materia.process.SuctionArtifact;
import materia.process.screwdriving.simulation.SimulatedScrewdriver;
import materia.process.simulation.SimulatedWelder;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionKey;
import materia.sim.runtime.SessionMembers;
import materia.sim.runtime.SessionOrder;
import materia.sim.runtime.SessionProvider;

private final class DriversSlot {
  public final value:Map<String, SimulatedScrewdriver>;

  public function new(value:Map<String, SimulatedScrewdriver>) this.value = value;
}

private final class WeldersSlot {
  public final value:Map<String, SimulatedWelder>;

  public function new(value:Map<String, SimulatedWelder>) this.value = value;
}

private final class SuctionPayloadsSlot {
  public final value:Map<String, materia.robot.simulation.SimulatedSuctionPayload>;

  public function new(value:Map<String, materia.robot.simulation.SimulatedSuctionPayload>) this.value = value;
}

private final class ToolRobotsSlot {
  public final value:Map<String, {robot:AssemblyRobot, index:Int}>;

  public function new(value:Map<String, {robot:AssemblyRobot, index:Int}>) this.value = value;
}

/** Mounts the project's tools on the robots that carry them, in the environment's tool registry. */
class SimulatedToolsSessionProvider implements SessionProvider {
  public static inline final ID = "tools";
  /** Each mounted screwdriver and welder by its tool channel, for the programs that drive them. */
  public static final DRIVERS = SessionKey<Map<String, SimulatedScrewdriver>>("tools.drivers",
    raw -> (raw as? DriversSlot)?.value, value -> DriversSlot(value));
  public static final WELDERS = SessionKey<Map<String, SimulatedWelder>>("tools.welders",
    raw -> (raw as? WeldersSlot)?.value, value -> WeldersSlot(value));
  /** Custom suction payloads by scene id (e.g. physical sheet stock), overriding rigid bodies. */
  public static final SUCTION_PAYLOADS =
    SessionKey<Map<String, materia.robot.simulation.SimulatedSuctionPayload>>("tools.suctionPayloads",
    raw -> (raw as? SuctionPayloadsSlot)?.value, value -> SuctionPayloadsSlot(value));
  /** Independent mounted CAD tool runtimes by tool channel, overriding controller lookup. */
  public static final TOOL_ROBOTS =
    SessionKey<Map<String, {robot:AssemblyRobot, index:Int}>>("tools.toolRobots",
    raw -> (raw as? ToolRobotsSlot)?.value, value -> ToolRobotsSlot(value));

  public function new() {}

  public function id():String return ID;

  /** The live session's tools, or null without a session. */
  public static function tools(members:SessionMembers):Null<SimulatedTools> {
    for (member in members.membersOf(ID)) {
      return member as? SimulatedTools
        ?? throw Exception("Expected SimulatedTools session member");
    }
    return null;
  }

  /** Scene ids of the objects the tool links are holding right now. */
  public static function heldIds(members:SessionMembers):Array<String> {
    final tools = tools(members);
    return tools == null ? [] : tools.heldIds();
  }

  /** The simulated welder on the assembly's torch, or null when it has none. */
  public static function welder(members:SessionMembers):Null<SimulatedWelder> {
    final tools = tools(members);
    return tools == null || tools.welders.length == 0 ? null : tools.welders[0];
  }

  public function environmentBuilt(build:SessionBuild):Void {}

  public function sessionBuilt(build:SessionBuild):Void {
    final robots = RobotSessionBuild.of(build);
    final tools = robots.tools;
    if (tools == null) throw "Tools need the built environment";
    final context = build.context;
    final assembly = robots.assembly;
    final supplyFactory = robots.welderSupplyFactory;
    final driverByChannel = Map<String, SimulatedScrewdriver>();
    final welderByChannel = Map<String, SimulatedWelder>();
    final toolRobots = build.get(TOOL_ROBOTS);
    if (context != null && assembly != null) {
      for (tool in context.robotTools()) {
        var toolRobot = assembly;
        var toolIndex = robots.assemblyIndex;
        final independent = toolRobots?.get(tool.channel);
        if (independent != null) {
          toolRobot = independent.robot;
          toolIndex = independent.index;
        } else if (context.controllers().length > 0) {
          for (control in context.controllers()) {
            final bound = robots.robotOf(control.id);
            if (bound != null && bound.toolFrames.exists(tool.contact.occurrence)) {
              toolRobot = bound;
              final index = robots.indexOf(control.id);
              if (index == null) throw 'Controller "${control.id}" has no simulated robot';
              toolIndex = index;
            }
          }
        }
        if (tool.kind == "screwdriver") {
          final driver = tools.screwdriverFor(robots.simulation, toolRobot, toolIndex, tool, context);
          if (robots.virtualNutrunner) {
            final sensor = tool.sensor;
            if (sensor == null) throw 'Screwdriver tool "${tool.channel}" has no sensor';
            driver.supply = materia.process.screwdriving.simulation.VirtualNutrunnerSupply(robots.simulation,
              toolRobot.runtime,
              {
                robotIndex: toolIndex,
                sensorId: sensor,
                blueprint: toolRobot.blueprint,
                channels: driver.channels,
                feedJoint: driver.feedJoint,
                spindleJoint: driver.spindleJoint
              });
          }
          robots.simulation.addStepObserver(tools.addScrewdriver(driver));
          driverByChannel.set(tool.channel, driver);
          continue;
        }
        if (tool.kind == "torch") {
          final welder = tools.welderFor(robots.simulation, toolRobot, toolIndex, tool, context);
          if (robots.virtualWelder) {
            final sensor = tool.sensor;
            if (sensor == null) throw 'Torch tool "${tool.channel}" has no weld sensor';
            welder.supply = materia.process.simulation.VirtualWelderSupply(robots.simulation,
              toolRobot.runtime,
              toolIndex,
              sensor);
          } else if (supplyFactory != null) welder.supply = supplyFactory(welder);
          robots.simulation.addStepObserver(tools.addWelder(welder));
          welderByChannel.set(tool.channel, welder);
          continue;
        }
        if (tool.kind == "gripper") {
          final sensor = tool.sensor;
          if (sensor == null) throw 'Gripper tool "${tool.channel}" has no jaw switch';
          // The gripper's controller pulses its valve; the simulation only observes what the jaws hold.
          final controller = materia.robot.control.PneumaticGripperController(toolRobot.runtime,
            toolRobot.blueprint,
            tool.channel,
            sensor);
          tools.addGripper(materia.robot.simulation.SimulatedGripperContacts(toolRobot.runtime,
            toolRobot.blueprint,
            sensor),
            controller);
          robots.simulation.addStepObserver(materia.robot.simulation.ControllerTickObserver(controller.update));
          continue;
        }
        final carrier = toolRobot.part("project:" + tool.contact.occurrence);
        final overrides = build.get(SUCTION_PAYLOADS);
        final payloads:Array<materia.robot.simulation.SimulatedSuctionPayload> = [for (entry in build.objects) {
          final custom = overrides?.get(entry.id);
          custom ?? materia.robot.simulation.SimulatedSuctionPayload.RigidSuctionPayload(entry.object);
        }];
        final suction = SuctionArtifact.suction(tool)?.model;
        final sealedKpa = suction == null ? 80.0 : suction.sealedVacuumKpa;
        robots.simulation.addStepObserver(tools.add(materia.robot.simulation.SimulatedSuctionTool(robots.simulation,
          toolRobot.runtime,
          toolIndex,
          carrier.linkIndex,
          tool.channel,
          payloads,
          {
            sealedKpa: sealedKpa,
            sensorId: tool.sensor,
            contactFrames: SimulatedTools.suctionContactFrames(toolRobot, tool, context),
            holdGap: suction?.holdGapMetres
          })));
      }
    }
    build.put(DRIVERS, driverByChannel);
    build.put(WELDERS, welderByChannel);
    build.add(ID, tools, SessionOrder.TOOLS);
  }
}
