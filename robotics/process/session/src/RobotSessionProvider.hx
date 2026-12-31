package materia.process.session;

import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionProvider;

/** A provider that takes part in building each robot controller of the cell. */
interface RobotSessionProvider extends SessionProvider {
  /** Before `controller`'s robot is built: declare the process channels it needs on that robot. */
  function channels(build:SessionBuild, controller:SessionController):Void;

  /** After `controller`'s robot is built. */
  function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void;
}
