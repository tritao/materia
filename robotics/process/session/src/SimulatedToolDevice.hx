package materia.process.session;

import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.sim.SimObject;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionBuildContext;
import materia.sim.runtime.SessionKey;

private final class ToolContributorsSlot {
  public final value:Array<SimulatedToolContributor>;

  public function new(value:Array<SimulatedToolContributor>) this.value = value;
}

/** A process's simulated devices within `SimulatedTools`, which forwards the session's lifecycle to them. */
interface SimulatedToolDevice {
  /** Before each tick. */
  function feed():Void {}

  function beforeReset():Void {}

  function reset():Void {}

  /** Leaves the devices safe in a stopped session. */
  function makeSafe():Void {}

  /** The objects the devices hold right now. */
  function heldObjects():Array<SimObject> return [];

  /** The robot whose virtual device the session waits for, or -1. */
  function nutrunnerRobot():Int return -1;
}

/** A robot tool to mount and the robot that carries it. */
typedef SimulatedToolMount = {
  var robots:RobotSessionBuild;
  var tools:SimulatedTools;
  var robot:AssemblyRobot;
  var robotIndex:Int;
  var tool:SceneArtifactRobotTool;
  var project:SessionBuildContext;
}

/** Mounts the robot tools of one process, registered on the session build. */
interface SimulatedToolContributor {
  function handles(tool:SceneArtifactRobotTool):Bool;

  function mount(mount:SimulatedToolMount):Void;
}

/** Where process packages register their simulated tools on a session build. */
class SimulatedToolContributors {
  static final KEY = SessionKey<Array<SimulatedToolContributor>>("tools.contributors",
    raw -> (raw as? ToolContributorsSlot)?.value, value -> ToolContributorsSlot(value));

  public static function register(build:SessionBuild, contributor:SimulatedToolContributor):Void {
    final registered = of(build);
    registered.push(contributor);
    build.put(KEY, registered);
  }

  public static function of(build:SessionBuild):Array<SimulatedToolContributor> return build.get(KEY)?.copy() ?? [];
}
