package toolpathkit.motion;

/** Declared process envelope. Settling is output readiness, not a fictitious
    temperature measurement. Kerf must bound the whole run, including cool
    retraction. Stock and fixtures are supplied by every placed setup. */
class WireProcessSettings {
  public final wireDiameter:Float;
  public final maxKerf:Float;
  public final settlingSeconds:Float;
  public final maxDepth:Int;
  public final maxCells:Int;

  public function new(wireDiameter:Float, maxKerf:Float, settlingSeconds:Float, maxDepth:Int = 24,
      maxCells:Int = 100000) {
    if (!Math.isFinite(wireDiameter) || wireDiameter <= 0 || !Math.isFinite(maxKerf) || maxKerf < wireDiameter
      || !Math.isFinite(settlingSeconds) || settlingSeconds < 0 || maxDepth < 0 || maxDepth > 40 || maxCells < 1) {
      throw "Wire process needs a physical diameter, bounding kerf, output settling time and bounded budgets";
    }
    this.wireDiameter = wireDiameter;
    this.maxKerf = maxKerf;
    this.settlingSeconds = settlingSeconds;
    this.maxDepth = maxDepth;
    this.maxCells = maxCells;
  }
}
