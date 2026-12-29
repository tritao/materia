package materia.machine.process.pressbrake;

import materia.motion.event.EventValue;
import std.Int64;

/** A positioned press axis other than the ram, which the hydraulic valve drives. */
enum PressAxis {
  Depth;
  GaugeX;
  GaugeR;
}

struct PressAxisTarget {
  public final axis:PressAxis;
  public final mm:Float;
}

/**
 * The measured press and its actuators as a hosted press controller sees them, whatever simulates or
 * drives them. Positions are millimetres of travel, forces newtons and time seconds.
 */
interface PressBrakeMachine {
  /** Take one measured image; the measurement queries below answer from it until the next sample. */
  function sample():Void;
  /** Null while the machine's runtime is ready; otherwise why it is not. */
  function runtimeFault():Null<String>;
  function hasGaugeR():Bool;
  /** Downward ram travel from the top. */
  function ramTravelMm():Float;
  function ramVelocityMmPerSecond():Float;
  function ramReturnSpeedMmPerSecond():Float;
  /** Sequence of the measured image retained by sample(). */
  function sampleSequence():Int64;
  function axisMm(axis:PressAxis):Float;
  function axisLowerMm(axis:PressAxis):Float;
  function axisUpperMm(axis:PressAxis):Float;
  /** Hydraulic ram stroke. */
  function strokeMm():Float;
  /** The measured state of switch `id`, or null when it has no valid sample. */
  function switchClosed(id:String):Null<Bool>;
  /** Net closing load of the ram cylinders. */
  function closingForceN():Float;
  /** Consume the machine's pending process events; false when its queue overflowed. */
  function drainEvents():Bool;
  /** Replace any axis move with one to `targets`. */
  function moveAxes(targets:Array<PressAxisTarget>, toleranceMm:Float):Void;
  /** Advance the current axis move; the failure message, or null. */
  function feedAxes():Null<String>;
  function axesReached():Bool;
  function axesRunning():Bool;
  /** Stop every axis move and the machine's motion. */
  function stop():Void;
  /** The shared closed-centre valve's extend and retract coils. */
  function setValves(extend:Bool, retract:Bool):Void;
  function writeOutput(channel:String, value:EventValue):Void;
  function simulationTime():Float;
  function timestep():Float;
}
