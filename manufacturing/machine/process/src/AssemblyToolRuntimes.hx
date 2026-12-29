package materia.machine.process;

import NativeKitSim;
import materia.cadbridge.AssemblySimulationBridge.AssemblySimulationSubtree;
import materia.cadbridge.AssemblyToolPartition;
import materia.cadbridge.AssemblyToolPartition.AssemblyToolPartitionResult;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.session.AssemblyRobot;
import materia.process.session.AssemblyRobot.AssemblyPart;
import materia.process.session.CellSignals.CellSignalInputOverride;
import materia.process.session.SessionMember;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.project.SceneArtifact.SceneArtifactToolChangerTool;
import materia.robot.simulation.Simulation;
import nativekit.sim.SimObject;
import materia.project.scene.ProjectSceneId;

class AssemblyToolRuntime {
  public var robot:Null<AssemblyRobot> = null;
  public var robotIndex:Int = -1;
  public var mount:Null<nksim_joint> = null;
  public var atMaster:Bool = false;

  public function new(public final program:SceneArtifactMission,
      public final tool:SceneArtifactToolChangerTool,
      public final source:AssemblySimulationSubtree) {}
}

/** Physical ownership and initial placement; mission selection is a separate measured operation. */
class AssemblyToolRuntimes implements SessionMember {
  public final partition:AssemblyToolPartitionResult;
  public final tools:Array<AssemblyToolRuntime> = [];
  public final feedback:Array<AssemblyChangerFeedback> = [];
  var restoreMounts:Null<() -> Void>;
  var releaseMounts:Null<() -> Void>;

  public function new(definition:AssemblyDefinition,
      state:Null<AssemblyStateRecord>,
      programs:Array<SceneArtifactMission>) {
    final roots:Array<String> = [];
    for (program in programs) {
      final changer = program.toolChanger;
      if (changer != null) {
        for (tool in changer.tools) roots.push(tool.occurrence);
      }
    }
    partition = AssemblyToolPartition.split(definition, roots, state);
    var index = 0;
    for (program in programs) {
      final changer = program.toolChanger;
      if (changer != null) {
        for (tool in changer.tools) {
          tools.push(AssemblyToolRuntime(program, tool,
            partition.tools[index++]));
        }
      }
    }
  }

  public function forChannel(channel:String):Null<AssemblyToolRuntime> {
    for (entry in tools) {
      if (entry.tool.channel == channel) return entry;
    }
    return null;
  }

  /** Reserved physical inputs must not be republished by the cabinet wire bus. */
  public function input(controller:String, channel:String):Null<CellSignalInputOverride> {
    for (source in feedback) {
      if (source.program.controllerId == controller) {
        final value = source.input(channel);
        if (value != null) return value;
      }
    }
    return null;
  }

  /** Align connectors once, then let the native fixed joint carry the articulated tool. */
  public function attachInitial(simulation:Simulation,
      definition:AssemblyDefinition,
      metres:Float,
      robots:Array<AssemblyRobot>,
      objects:Map<String, SimObject>,
      center:(String) -> Null<Array<Float>>,
      simulationTime:() -> Float):Void {
    final centers = Map<String, Array<Float>>();
    for (part in AssemblyDefinitionFlattener.flattenView(definition).occurrences) {
      final value = center(part.id);
      if (value != null) centers.set(part.id, value.copy());
    }
    restoreMounts = () -> createInitial(simulation, definition, metres, robots, objects, id -> centers.get(id));
    createInitial(simulation, definition, metres, robots, objects, id -> centers.get(id));
    final programs:Array<SceneArtifactMission> = [];
    for (entry in tools) {
      if (!programs.contains(entry.program)) programs.push(entry.program);
    }
    for (program in programs) {
      final changer = program.toolChanger;
      if (changer == null) continue;
      final owners = [
        for (robot in robots) for (part in robot.parts)
          if (part.id == ProjectSceneId.of(changer.master.occurrence)) robot
      ];
      if (owners.length != 1) throw "Changer master needs exactly one physical runtime owner";
      final source = AssemblyChangerFeedback(program,
        owners[0].runtime,
        simulation,
        [for (entry in tools) if (entry.program == program) entry],
        simulationTime);
      feedback.push(source);
      simulation.addStepObserver(source);
    }
    releaseMounts = () -> {
      for (entry in tools) {
        final mount = entry.mount;
        if (mount != null) {
          simulation.destroyRobotJoint(mount);
          entry.mount = null;
        }
      }
    };
  }

  public function feed():Void {}

  public function present():Void {}

  public function beforeReset():Void {
    final release = releaseMounts;
    if (release != null) release();
  }

  public function reset():Void {
    final restore = restoreMounts;
    if (restore != null) restore();
    for (source in feedback) source.reset();
  }

  public function dispose(?releases:Array<() -> Void>):Void {}

  function createInitial(simulation:Simulation,
      definition:AssemblyDefinition,
      metres:Float,
      robots:Array<AssemblyRobot>,
      objects:Map<String, SimObject>,
      center:(String) -> Null<Array<Float>>):Void {
    function local(at:SceneArtifactPlace):AssemblyFrame {
      final frame = AssemblyRobot.connectorFrame(definition, at);
      return AssemblyFrame(frame.x * metres, frame.y * metres, frame.z * metres, frame.qx, frame.qy, frame.qz,
        frame.qw);
    }
    for (entry in tools) {
      final robot = entry.robot;
      final changer = entry.program.toolChanger;
      if (robot == null || changer == null
        || entry.robotIndex < 0) {
        throw "Tool runtime must be built before attachment";
      }
      final at = entry.tool.id == changer.initialToolId ? changer.master : entry.tool.dock;
      entry.atMaster = entry.tool.id == changer.initialToolId;
      var carrier:Null<AssemblyPart> = null;
      for (owner in robots) {
        for (part in owner.parts) {
          if (part.id == ProjectSceneId.of(at.occurrence)) {
            if (carrier != null) throw 'Tool support "${at.occurrence}" has multiple physical owners';
            carrier = part;
          }
        }
      }
      final body = objects.get(ProjectSceneId.of(at.occurrence));
      var world:AssemblyFrame;
      if (carrier != null) {
        final pose = AssemblyRobot.partPose(simulation, carrier);
        world = AssemblyFrame(pose.position[0], pose.position[1], pose.position[2], pose.rotation[0],
          pose.rotation[1], pose.rotation[2], pose.rotation[3]);
      } else if (body != null) {
        final pose = simulation.objectPose(body);
        final offset = center(at.occurrence);
        if (offset == null) throw 'Tool dock "${at.occurrence}" has no CAD preview centre';
        world = AssemblyFrames.compose(AssemblyFrame(pose.x, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw),
          AssemblyFrames.translation(-offset[0] * metres, -offset[1] * metres, -offset[2] * metres));
      } else {
        throw 'Tool support "${at.occurrence}" has no physical body';
      }
      final root = robot.part(ProjectSceneId.of(entry.tool.occurrence));
      final mount = AssemblyFrames.compose(root.offset,
        local({occurrence: entry.tool.occurrence, connector: entry.tool.connector}));
      final base = AssemblyFrames.compose(AssemblyFrames.compose(world, local(at)), AssemblyFrames.inverse(mount));
      simulation.teleportRobot(entry.robotIndex, [base.x, base.y, base.z], [base.qx, base.qy, base.qz, base.qw]);
      final rootIndex = [for (link in robot.model.links) link.id].indexOf(robot.rootLink);
      if (carrier != null) {
        entry.mount = simulation.createRobotFixedFollower(carrier.robotIndex,
          carrier.linkIndex,
          entry.robotIndex,
          rootIndex);
      }
      else if (body != null)
        entry.mount = simulation.createRobotBodyFixedFollower(body, entry.robotIndex, rootIndex);
    }
  }
}
