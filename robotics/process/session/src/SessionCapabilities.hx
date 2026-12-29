package materia.process.session;

import materia.robot.world.RobotWorld;

/** A member that follows the session starting and stopping in realtime. */
interface SessionRunState {
  function setRunning(running:Bool):Void;
}

/** A member that may plan ahead beside a realtime run; told before each feed whether the session runs in realtime. */
interface SessionPlanAhead {
  function setPlanAhead(realtime:Bool):Void;
}

/** A member that also advances on the wall clock (or the fixed tick of a deterministic step) before it is fed. */
interface SessionWallClock {
  function advance(seconds:Float):Void;
}

/** A member presented with whether the scene shows live physics rather than through `present()`. */
interface SessionPhysicsPresentation {
  function presentPhysics(physics:Bool):Void;
}

/** A member with equipment to make safe when the session stops. */
interface SessionStopSafety {
  function makeSafe():Void;
}

/** A member bound to the world it was prepared in, rebound when its session is installed in another. */
interface SessionWorldBinding {
  function inWorld(world:RobotWorld):SessionMember;
}

/** A member that must run on the session owner's thread, so the session cannot play back in the background. */
interface SessionOwnerThread {
  function needsOwnerThread():Bool;
}

/** A member that is not fed until the session's virtual devices are ready. */
interface SessionVirtualDeviceWait {}

/** A member whose simulated devices may be virtual: the robots to wait on before such members are fed. */
interface SessionVirtualDevices {
  /** The robot of the first welder, or -1 without one. */
  function welderRobot():Int;
  /** The robot of the first screwdriver, or -1 without one. */
  function nutrunnerRobot():Int;
}

/** A member that can retry a failed step on its own robot. */
interface SessionRetry {
  /** The robot whose step failed, or null while nothing failed. */
  function failedRobot():Null<String>;
  function retryFailedStep():Bool;
}

/** A provider that fixes the session's tick rate for the project it reads. */
interface SessionTimestep {
  /** The tick in seconds the project needs, or null to keep the configured one. */
  function timestep(context:Null<SessionBuildContext>):Null<Float>;
}
