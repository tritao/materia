package materia.stock.hobbing;

/** How one inspection domain changed between two refinements; the indices are -1 and the position null when it did not. */
struct HobbingDomainChange {
  public final domain:Int;
  public final maxArcChangeMm:Float;
  public final radialIndex:Int;
  public final axialIndex:Int;
  public final radiusMm:Null<Float>;
  public final zMm:Null<Float>;
}

/** What `HobbingSweep.cutMany` reports while it refines; `seconds` counts from the start of the refinement `level`. */
enum HobbingSweepProgress {
  /** A refinement begins. */
  Start(level:Int, pathToleranceMm:Float, domains:Int, windows:Int);
  /** `completed` of the `windows` gash passes are cut, sampling `poses` poses. */
  Cut(level:Int, completed:Int, windows:Int, poses:Int, seconds:Float);
  /** The stock was compared with the previous refinement; `worst` is the largest of the `domains` changes, or null for none. */
  Comparison(level:Int, pathToleranceMm:Float, toleranceMm:Float, maxArcChangeMm:Float, converged:Bool,
    worst:Null<HobbingDomainChange>, domains:Array<HobbingDomainChange>, poses:Int, seconds:Float);
}
