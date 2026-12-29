package materia.cad.sheetmetal.process;

/** Inner radii of one air bend in mm: released (the part) and loaded (under the punch). */
struct BendRadii {
  public final innerRadius:Float;
  public final loadedRadius:Float;
  /** The measurement that set the released radius, when a lot was given and matched. */
  public final calibration:Null<CalibrationEntry>;
  /** The punch tip, not the die opening, governs the radius. */
  public final radiusBend:Bool;
}
