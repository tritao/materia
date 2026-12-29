package materia.cam;

typedef HobbingPassSpec = {
  depth:Float,
  shift:Float,
  centreDistance:Float,
  engagement:HobbingEngagement,
  zStart:Float,
  zEnd:Float,
  revolutions:Float,
  seconds:Float,
  tablePhase:Float
}

/** Planned cutting pass, mm/radians/seconds. Excludes positioning and spindle settling. */
class HobbingPass {
  public final depth:Float;
  public final shift:Float;
  public final centreDistance:Float;
  public final engagement:HobbingEngagement;
  public final zStart:Float;
  public final zEnd:Float;
  public final revolutions:Float;
  public final seconds:Float;
  public final tablePhase:Float;

  public function new(spec:HobbingPassSpec) {
    depth = spec.depth;
    shift = spec.shift;
    centreDistance = spec.centreDistance;
    engagement = spec.engagement;
    zStart = spec.zStart;
    zEnd = spec.zEnd;
    revolutions = spec.revolutions;
    seconds = spec.seconds;
    tablePhase = spec.tablePhase;
  }
}
