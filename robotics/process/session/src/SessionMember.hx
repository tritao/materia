package materia.process.session;

/**
 * Something that lives in the application simulation's session and follows its
 * lifecycle: it is fed before every tick, presented once per frame, reset
 * with the session, and retired when the session is replaced or cleared. The simulation drives every member the same way, so a new
 * kind of member needs no special case there.
 */
interface SessionMember {
  /** Runs before each tick, to supply what that tick will consume. */
  function feed():Void;

  /**
   * The session is about to be reset, and its robots' runtimes still answer: stop what is running through
   * them (a cancel after the reset would stop the fresh runtime, or find it unready).
   */
  function beforeReset():Void;

  /** The session has just been reset to its start; return to it too. */
  function reset():Void;

  /** Publishes the current state to the scene: once per presented frame, and after a reset. */
  function present():Void;

  /**
   * Retires the member when its session is replaced or cleared, at the point `SessionOrder` gives its kind.
   * A release that may block (a worker join, a native world) can be pushed to `releases` instead of run now.
   */
  function dispose(?releases:Array<() -> Void>):Void;
}
