package camkit;

/** Planned cutting pass, mm/radians/seconds. Excludes positioning and spindle settling. */
class HobbingPass {
  public function new(public final depth:Float,
      public final shift:Float,
      public final centreDistance:Float,
      public final engagement:HobbingEngagement,
      public final zStart:Float,
      public final zEnd:Float,
      public final revolutions:Float,
      public final seconds:Float,
      public final tablePhase:Float) {}
}
