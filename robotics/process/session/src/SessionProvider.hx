package materia.process.session;

/**
 * Builds one kind of session member from the project it reads, in the phases of a session build. Each hook
 * may add members (`build.add`), claim what it runs (`build.claim`) and share what it built (`build.put`).
 */
interface SessionProvider {
  /** Names the provider; its members are added under this id. */
  function id():String;

  /** Before `controller`'s robot is built: declare the process channels it needs on that robot. */
  function channels(build:SessionBuild, controller:SessionController):Void;

  /** After `controller`'s robot is built. */
  function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void;

  /** After every robot and the environment's free objects exist, before the robots' zone monitors. */
  function environmentBuilt(build:SessionBuild):Void;

  /** After the robots' zone monitors: the tools, programs and people that act on the whole cell. */
  function sessionBuilt(build:SessionBuild):Void;
}
