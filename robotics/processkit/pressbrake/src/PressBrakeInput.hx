package processkit.pressbrake;

/** One immutable controller image; ram travel is millimetres downward from top. */
class PressBrakeInput {
  /** Return mode latched on the open request: pause after unloading until fresh robot clearance. */
  public final holdAfterDecompression:Bool;
  /** Measured standstill; absence of a measurement cannot acknowledge extraction. */
  public final ramStationary:Bool;

  public function new(public final requestStroke:Bool,
      public final requestClampOnly:Bool,
      public final requestOpen:Bool,
      public final programStep:Int,
      public final clear:Bool,
      public final holding:Bool,
      public final faultReset:Bool,
      public final safetyReady:Bool,
      public final fingerLeft:Bool,
      public final fingerRight:Bool,
      public final configuredStep:Int,
      public final axesInPosition:Bool,
      public final depthStopInPosition:Bool,
      public final backgaugeWithdrawn:Bool,
      public final atTop:Bool,
      public final atClamp:Bool,
      public final atBottom:Bool,
      public final decompressed:Bool,
      public final ramPositionMm:Float,
      holdAfterDecompression:Bool = false,
      ramStationary:Bool = false) {
    this.holdAfterDecompression = holdAfterDecompression;
    this.ramStationary = ramStationary;
  }
}
