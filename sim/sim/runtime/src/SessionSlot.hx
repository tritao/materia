package materia.sim.runtime;

/** When a member is retired as its session is replaced by a new one. */
enum SessionReplacePhase {
  /** Replacing the session does not retire it. */
  Never;
  /** Before the old robots leave the world, while the native worlds it works in are still there. */
  BeforeWorld;
  /** Once the new session is installed. */
  AfterInstall;
  /** After the new session's authored visuals are shown again, before the old space is released. */
  AfterVisuals;
}

/** When a member is retired as its session is cleared. */
enum SessionClearPhase {
  /** Clearing the session does not retire it. */
  Never;
  /** First, before the session's participants leave. */
  BeforeParticipants;
  /** After the participants have left. */
  AfterParticipants;
}

/**
 * Where one kind of session member stands in its session's lifecycle. Each domain declares the slots of the
 * members it adds; the session feeds, presents and retires members by them alone.
 */
final class SessionSlot {
  /**
   * `order`: members are fed and presented in ascending order, and retired in it when the session is replaced
   * or abandoned half built; members of equal order keep the order they were added in.
   * `clearOrder`: members of one clear phase are retired in ascending clear order, which may differ from
   * `order`.
   * `retireOnFailedBuild`: retired when a build fails after creating it, because it holds native resources of
   * its own.
   */
  public function new(public final order:Int,
      public final replacePhase:SessionReplacePhase = SessionReplacePhase.Never,
      public final clearPhase:SessionClearPhase = SessionClearPhase.Never,
      public final clearOrder:Int = 0,
      public final retireOnFailedBuild:Bool = false) {}
}
