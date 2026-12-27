package processkit.pressbrake;

/** The complete handshake image and requests after one controller update. */
class PressBrakeOutputs {
  /** Unloaded neutral hold with measured ram standstill, distinct from the top switch. */
  public final extractionReady:Bool;

  public function new(public final phase:PressBrakePhase,
      public final alarm:PressBrakeAlarm,
      public final command:PressBrakeCommand,
      public final ready:Bool,
      public final backgaugeInPosition:Bool,
      public final atTop:Bool,
      public final clamping:Bool,
      public final atBottom:Bool,
      public final decompressed:Bool,
      public final retractBackgauge:Bool,
      public final ramPositionMm:Float,
      public final fingerLeft:Bool,
      public final fingerRight:Bool,
      extractionReady:Bool = false) {
    this.extractionReady = extractionReady;
  }
}
