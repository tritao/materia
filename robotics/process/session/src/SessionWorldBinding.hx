package materia.process.session;

import materia.robot.world.RobotWorld;
import materia.sim.runtime.SessionMember;

/** A member bound to the world it was prepared in, rebound when its session is installed in another. */
interface SessionWorldBinding {
  function inWorld(world:RobotWorld):SessionMember;
}
