package materia.motion.robot;

import std.Int64;
/** The runtime boundary used by homing; all commands are classified as homing motion. */
interface HomingDriver {
  function observe(joint:Int):HomingObservation;
  function velocity(joint:Int, velocity:Float, acceleration:Float):Void;
  function stop(joint:Int, acceleration:Float):Void;
  /** Finite rest-to-rest move; completion is observed through calibrationReady. */
  function moveTo(joint:Int, position:Float, velocity:Float, acceleration:Float):Void;
  /** Establish the runtime zero and reset encoder/slip monitors at the captured latch. */
  function latch(switchId:String, counterPosition:Float, leaderCounterPosition:Null<Float>):Void;
  function returnHome(joint:Int, position:Float, velocity:Float, acceleration:Float):Void;
}

/** Source freshness metadata for a homing switch reading. */
typedef HomingSwitchTimestamp = {
  sequence:Int64,
  timestampNs:Int64,
  clockId:String
}

/** Optional hardware closing-edge capture details for a homing switch reading. */
typedef HomingSwitchCapture = {
  ?edgePosition:Float,
  ?closingEdges:Int,
  ?capturesEdges:Bool
}

/** One fresh digital home signal with an optional captured closing-edge counter coordinate. */
class HomingSwitchObservation {
  public final sequence:Int64;
  public final timestampNs:Int64;
  public final clockId:String;
  public final edgePosition:Null<Float>;
  public final closingEdges:Null<Int>;
  /** True only when the source promises hardware/endpoint crossing capture. */
  public final capturesEdges:Bool;

  public function new(public final id:String,
      public final active:Bool,
      source:HomingSwitchTimestamp,
      ?capture:HomingSwitchCapture) {
    if (source == null) throw "Home signal requires source freshness";
    final sequence = source.sequence;
    final timestampNs = source.timestampNs;
    final clockId = source.clockId;
    final edgePosition:Null<Float> = capture?.edgePosition;
    final closingEdges:Null<Int> = capture?.closingEdges;
    final capturesEdges = capture?.capturesEdges ?? false;
    if (id == null || id == "" || (edgePosition != null
      && !Math.isFinite(edgePosition))) {
      throw "Home signal requires an ID and finite edge coordinate";
    }
    if (sequence == null || timestampNs == null || Int64.compare(sequence, Int64.ofInt(0)) <= 0
      || Int64.compare(timestampNs,
      Int64.ofInt(0)) < 0 || clockId == null || clockId == ""
      || (closingEdges != null && closingEdges < 0) || (edgePosition != null && (closingEdges == null
      || closingEdges == 0))) {
      throw "Home signal requires source freshness and captured-edge identity";
    }
    if (capturesEdges ? closingEdges == null : edgePosition != null
      || closingEdges != null) {
      throw "Switch capture payload disagrees with its capability";
    }
    this.sequence = sequence;
    this.timestampNs = timestampNs;
    this.clockId = clockId;
    this.edgePosition = edgePosition;
    this.closingEdges = closingEdges;
    this.capturesEdges = capturesEdges;
  }
}

/** Observed joint state and held controller target, with fresh switch readings. */
class HomingObservation {
  /** The whole endpoint has drained its stop and is stationary for calibration. */
  public final calibrationReady:Bool;
  /**
   * Coordinate held by the endpoint after its motion drains. Mechanical
   * following error remains in position; it must not change the reference.
   */
  public final setpointPosition:Float;
  public final switches:Array<HomingSwitchObservation>;
  public function new(public final position:Float,
      public final velocity:Float,
      switches:Array<HomingSwitchObservation>,
      public final timestampNs:Int64,
      public final clockId:String,
      calibrationReady:Bool = true,
      ?setpointPosition:Float) {
    if (!Math.isFinite(position) || !Math.isFinite(velocity) || switches == null
      || (setpointPosition != null && !Math.isFinite(setpointPosition))) {
      throw "Homing observation requires finite position/velocity and switch readings";
    }
    if (timestampNs == null || Int64.compare(timestampNs,
      Int64.ofInt(0)) < 0 || clockId == null || clockId == "") {
      throw "Homing position requires a source clock";
    }
    final ids = Map<String, Bool>();
    for (signal in switches) {
      if (signal == null || ids.exists(signal.id)) throw "Homing switch observations must be distinct";
      ids.set(signal.id, true);
    }
    this.setpointPosition = setpointPosition ?? position;
    this.switches = switches.copy();
    this.calibrationReady = calibrationReady;
  }
}
