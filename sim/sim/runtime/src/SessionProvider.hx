package materia.sim.runtime;

/**
 * Builds one kind of session member from the project it reads, in the phases of a session build. Each hook
 * may add members (`build.add`), claim what it runs (`build.claim`) and share what it built (`build.put`).
 * A domain adds its own phases as capabilities that extend this interface.
 */
interface SessionProvider {
  /** Names the provider; its members are added under this id. */
  function id():String;

  /** After every robot and the environment's free objects exist, before the robots' zone monitors. */
  function environmentBuilt(build:SessionBuild):Void;

  /** After the robots' zone monitors: the tools, programs and people that act on the whole cell. */
  function sessionBuilt(build:SessionBuild):Void;
}
