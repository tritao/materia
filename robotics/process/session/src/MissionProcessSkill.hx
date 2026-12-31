package materia.process.session;

import materia.motion.kinematics.SixAxisConfiguration;
import materia.motion.planner.MotionPlanner;
import materia.motion.program.MotionOp;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.ManipulatorPlannerSpace;
import materia.cnc.controller.RobotCellAlarm;
import materia.collision.CollisionWorld;
import materia.process.session.MissionJointMotions.CachedJointMotion;
import materia.process.session.MissionRegistration.RegisteredWorkEvidence;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.robot.collision.CollisionSceneBuilder;
import materia.collision.CollisionBuild;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.localization.Localization;
import materia.robot.manipulation.Manipulator;
import materia.robot.simulation.Simulation;
import materia.robot.skill.Skill;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionBuildContext;
import materia.sim.runtime.SessionKey;
import std.collections.ReadonlyArray;

private final class ContributorsSlot {
  public final value:Array<MissionProcessSkillContributor>;

  public function new(value:Array<MissionProcessSkillContributor>) this.value = value;
}

/** What a mission process skill reads and drives on its mission player. */
typedef MissionProcessHost = {
  var mission:SceneArtifactMission;
  var robot:AssemblyRobot;
  var robotIndex:Int;
  var cellRobots:Array<AssemblyRobot>;
  var simulation:Simulation;
  var timestep:Float;
  var project:SessionBuildContext;
  var ownTools:Array<SceneArtifactRobotTool>;
  var assemblyParts:SimulationAssemblyParts;
  var handling:MissionHandling;
  var localization:Localization;
  var signals:MissionCellSignals;
  var viaMove:(SceneArtifactMissionStep) -> Skill;
  var configurationFor:(SceneArtifactMissionStep) -> Null<SixAxisConfiguration>;
  /** The accepted contact registration of a work frame, or null. */
  var registeredWork:(String) -> Null<RegisteredWorkEvidence>;
  /** A planner from `reference` among the cell as it stands, with the parts in the last argument on the links it names. */
  var planner:(Manipulator, Array<Float>, Null<Map<String, String>>, Null<MissionCollisionPolicy>) -> {
    planner:MotionPlanner,
    space:ManipulatorPlannerSpace
  };
  /** Keeps a planner's motion with the joint moves', to be stopped and disposed with them. */
  var keepMotion:(String, CachedJointMotion) -> Void;
  var startingJointPositions:(ManipulatorMotion, ReadonlyArray<Int>) -> Array<Float>;
}

/** One program as the session provider builds its player. */
typedef MissionProgram = {
  var work:SceneArtifactMission;
  var robot:AssemblyRobot;
  var robotIndex:Int;
  /** The tools the program's controller carries. */
  var tools:Array<SceneArtifactRobotTool>;
  /** The session's simulated tools, holding the environment's objects. */
  var simulatedTools:SimulatedTools;
}

/** The collision scene a planner is made for, for `MissionCollisionPolicy.planner`. */
typedef MissionPlanningContext = {
  var scene:CollisionSceneBuilder;
  var build:CollisionBuild;
  var world:CollisionWorld;
  var space:ManipulatorPlannerSpace;
  var kinematics:ManipulatorKinematics;
  var reference:Array<Float>;
}

/** What a process adds to the collision scenes its robot plans in. */
interface MissionCollisionPolicy {
  function apply(scene:CollisionSceneBuilder):Void;

  /** The contact refinement depth the checked space needs, or null for its default. */
  function depthLimit():Null<Int> return null;

  /** A planner to use instead of the default one over `context.space`, or null. */
  function planner(context:MissionPlanningContext):Null<MotionPlanner> return null;
}

/** A mounted process tool that `findWork` steps can touch the work with. */
typedef MissionProbeTool = {
  var sensorId:String;
  var sensorKind:String;
  /** Outputs that leave the tool's process off while it probes. */
  var safeOutputs:Array<MotionOp>;
  /** The member of the tool that touches the work, or null for the whole tool. */
  var contactMember:Null<String>;
  /** The arm working the tool as it now stands; throws the argument without its observer. */
  var arm:(String) -> Manipulator;
}

/** A finished step that stops the mission. */
typedef MissionStepFault = {
  var message:String;
  var alarm:RobotCellAlarm;
}

/** One process's part of a mission player: the skills of its step kinds and what they keep between steps. */
interface MissionProcessSkill {
  function id():String;

  function handles(kind:String):Bool;

  /** The skill of a step whose kind this handles. */
  function skill(step:SceneArtifactMissionStep, configuration:Null<SixAxisConfiguration>):Skill;

  /** Called once the player is built, before its first step. */
  function initialize():Void {}

  function reset():Void {}

  /** Called for every step that succeeded or failed; a fault stops the mission after a successful one. */
  function finished(step:SceneArtifactMissionStep, succeeded:Bool):Null<MissionStepFault> return null;

  /** Whether an emergency stop may resume the interrupted step of this kind. */
  function resumesAfterStop(kind:String):Bool return false;

  /** The handling channel `step` may release right now, or null. */
  function releasingChannel(step:SceneArtifactMissionStep):Null<String> return null;

  /** Applied to every planned motion of the mission, unless the planner is given another policy. */
  function collisionPolicy():Null<MissionCollisionPolicy> return null;

  /** How contact registration probes with `tool`, or null when this process does not work it. */
  function probeTool(tool:SceneArtifactRobotTool):Null<MissionProbeTool> return null;
}

/** Makes one program's `MissionProcessSkill`. */
interface MissionProcessSkillFactory {
  /** Whether `step` works a part with the robot's handling tool. */
  function usesHandling(step:SceneArtifactMissionStep):Bool return false;

  /** Whether `step` needs its handling tool seated in an explicit orientation. */
  function orientsHandlingTool(step:SceneArtifactMissionStep):Bool return false;

  function create(host:MissionProcessHost):MissionProcessSkill;
}

/** A process's share of the cell's mission programs, registered on the session build. */
interface MissionProcessSkillContributor {
  /** Process channels the program works its devices through on `control`'s robot, or null. */
  function channels(program:SceneArtifactMission,
      control:SceneArtifactCellController):Null<Array<ProcessChannelDeclaration>> return null;

  /** The user-facing label of a step this process qualifies, or null for the default one. */
  function label(step:SceneArtifactMissionStep):Null<String> return null;

  /** Builds what the program needs of the session, after the tools are mounted and before its player is made. */
  function prepare(build:SessionBuild, program:MissionProgram):MissionProcessSkillFactory;
}

/** Where process packages register their mission skills on a session build. */
class MissionProcessSkills {
  static final KEY = SessionKey<Array<MissionProcessSkillContributor>>("missions.processSkills",
    raw -> (raw as? ContributorsSlot)?.value, value -> ContributorsSlot(value));

  public static function register(build:SessionBuild, contributor:MissionProcessSkillContributor):Void {
    final registered = of(build);
    registered.push(contributor);
    build.put(KEY, registered);
  }

  public static function of(build:SessionBuild):Array<MissionProcessSkillContributor> return build.get(KEY)?.copy()
    ?? [];
}
