package materia.toolpath.motion;

import materia.toolpath.setup.TravelEnvelope;

typedef MachineBindingTolerances = {
  ?positionTolerance:Float,
  ?orientationTolerance:Float,
  ?maxBlendTurnAngleRadians:Float
}

/** Machine axes and execution limits, independent of a G-code controller. */
class MachineBinding {
  /* Installed runtime joint order and explicitly declared encoder timing (SI). */
  /** Process spindle joint used to resolve per-work-revolution feeds. */
  public var auxiliaryJoints:Array<String> = [];
  public var spindleJointId:String = "";
  /** Installed process spindle conversion; unbound CNC channels use their standard RPM convention. */
  public var spindleDrive:Null<SpindleDriveBinding> = null;
  public var gearFollowers:Array<String> = [];
  public var gearJointIds:Array<String> = [];
  public var gearEncoders:Map<String, GearEncoderTiming> = Map();
  public final heaters:Map<String, HeaterBinding> = Map<String, HeaterBinding>();
  /** Point-machine tip speed, or maximum guide speed for a wire machine. */
  public final rapidSpeed:Float;
  public final positionTolerance:Float;
  public final orientationTolerance:Float;
  public final maxBlendTurnAngleRadians:Float;
  public private(set) var travel:Null<TravelEnvelope> = null;
  /**
    The acceleration the machine gives in the XY plane, metres per second squared: what bounds the speed of a rounded
    corner (`CornerBlender.minimumRadius`). Zero until the motion binding sets it from the axes' limits.
   **/
  public private(set) var cornerAcceleration:Float = 0.0;
  /** Set by the timing binding; unbound geometry requests retain G2 continuity. */
  public private(set) var blendContinuity:materia.motion.path.BlendContinuity = Curvature;
  public function setBlendContinuity(value:materia.motion.path.BlendContinuity):Void blendContinuity = value;
  /**
    Whether `Rapid`, `Link` and `Retract` moves run at their own feed (bounded by `rapidSpeed`) and round
    their corners within their tolerance, as a printer's travels do, instead of at `rapidSpeed` with
    exact stops, as a mill's rapids do.
   **/
  public private(set) var rapidsAtFeed:Bool = false;
  /** The extruder and heaters, when the machine prints. */
  public private(set) var printer:Null<PrinterBinding> = null;
  /** Four tower axes instead of the XYZ controlled point. */
  public private(set) var wire:Null<WireBinding> = null;

  public function new(public final frameId:String,
      public final xAxisId:String,
      public final yAxisId:String,
      public final zAxisId:String,
      rapidSpeed:Float,
      public final channels:ToolpathChannels,
      ?tolerances:MachineBindingTolerances) {
    final positionTolerance = tolerances?.positionTolerance ?? 0.0005;
    final orientationTolerance = tolerances?.orientationTolerance ?? 0.02;
    final maxBlendTurnAngleRadians = tolerances?.maxBlendTurnAngleRadians ?? Math.PI * 5.0 / 6.0;
    if (frameId == null || frameId == "" || xAxisId == null || yAxisId == null
      || zAxisId == null || xAxisId == "" || yAxisId == "" || zAxisId == "" || xAxisId == yAxisId
      || xAxisId == zAxisId || yAxisId == zAxisId) {
      throw "machine binding needs a frame and three distinct axes";
    }
    if (!Math.isFinite(rapidSpeed) || rapidSpeed <= 0.0
      || !Math.isFinite(positionTolerance) || positionTolerance <= 0.0 || !Math.isFinite(orientationTolerance)
      || orientationTolerance <= 0.0 || !Math.isFinite(maxBlendTurnAngleRadians) || maxBlendTurnAngleRadians <= 0.0
      || maxBlendTurnAngleRadians >= Math.PI) {
      throw "machine binding needs positive speed and tolerances";
    }
    if (channels == null) throw "machine binding needs its controller channels";
    this.rapidSpeed = rapidSpeed;
    this.positionTolerance = positionTolerance;
    this.orientationTolerance = orientationTolerance;
    this.maxBlendTurnAngleRadians = maxBlendTurnAngleRadians;
  }

  public static function forWire(frameId:String, wire:WireBinding, rapidSpeed:Float, channels:ToolpathChannels,
      positionTolerance:Float = 0.0005, orientationTolerance:Float = 0.02):MachineBinding {
    if (wire == null) throw "Wire machine needs its four-axis binding";
    // The XYZ names belong only to point bindings. Wire bindings use axisIds.
    final result = MachineBinding(frameId, wire.axisIds[0], wire.axisIds[1], wire.axisIds[2], rapidSpeed, channels, {
      positionTolerance: positionTolerance,
      orientationTolerance: orientationTolerance
    });
    result.setWire(wire);
    return result;
  }

  public function setTravel(value:Null<TravelEnvelope>):Void {
    if (wire != null && value != null) throw "Wire travel has four axes; use WireBinding.setTravel";
    travel = value;
  }

  public function setCornerAcceleration(value:Float):Void {
    if (!(value >= 0.0)
      || !Math.isFinite(value)) {
      throw "machine binding needs a finite non-negative corner acceleration";
    }
    cornerAcceleration = value;
  }

  public function setRapidsAtFeed(value:Bool):Void rapidsAtFeed = value;

  public function setPrinter(value:Null<PrinterBinding>):Void {
    if (value != null && wire != null) throw "A wire machine cannot also bind a printer";
    printer = value;
  }

  public function setWire(value:Null<WireBinding>):Void {
    if (value != null && (printer != null || travel != null))
      throw "A wire binding needs its own four-axis travel and no printer";
    wire = value;
  }
}
