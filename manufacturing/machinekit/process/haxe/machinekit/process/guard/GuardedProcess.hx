package machinekit.process.guard;

/** Where a guarded process stands, as its enclosure guard reports it. */
typedef GuardedProcessState = {
  /** The process runs no program. */
  idle:Bool,
  /** The process stopped on a failure. */
  failed:Bool,
  /** Opening the guard interrupted the process. */
  interrupted:Bool,
  completed:Bool,
  started:Bool
};

/**
 * A machine process behind an enclosure guard: the guard grants or withdraws permission to move,
 * starts it once the door is secured and reads its state for the operator.
 */
interface GuardedProcess {
  /** Grants or withdraws the guard's permission to move. */
  function setGuardPermission(allowed:Bool):Void;

  /** Whether the process waits for the guard to start it. */
  function canStartGuardedCut():Bool;

  /** Whether the process is moving. */
  function guardMotionActive():Bool;

  /** Advances the process's scripted scenario, which may operate the guard. */
  function advanceScenario(guard:EnclosureGuardPlayer):Void;

  function guardedState():GuardedProcessState;
}
