package cadkit.sheetmetal.process;

/** Inner radii of one air bend in mm: released (the part) and loaded (under the punch). */
typedef BendRadii = {
  final innerRadius:Float;
  final loadedRadius:Float;
  /** The measurement that set the released radius, when a lot was given and matched. */
  final calibration:Null<CalibrationEntry>;
  /** The punch tip, not the die opening, governs the radius. */
  final radiusBend:Bool;
}
