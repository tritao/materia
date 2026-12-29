package materia.cnc.hotwire;

/**
  Export budgets, in metres and seconds. Output settling is a controller
  configuration value, separate from the CAM operation's wire preheat.
 **/
class HotWirePostSettings {
  public final settleSeconds:Null<Float>;
  public final rapidGuideSpeed:Null<Float>;

  public function new(public final tolerance:Float = 0.00001,
      public final maxSegments:Int = 100000,
      ?settleSeconds:Float,
      public final relativeTimeTolerance:Float = 0.000001,
      ?rapidGuideSpeed:Float) {
    if (!Math.isFinite(tolerance) || tolerance < 1e-8 || maxSegments < 1 || !Math.isFinite(relativeTimeTolerance)
      || relativeTimeTolerance <= 0 || relativeTimeTolerance > 0.01) {
      throw "Hot-wire post needs finite positive geometry/time budgets";
    }
    if (settleSeconds != null && (!Math.isFinite(settleSeconds) || settleSeconds < 0))
      throw "Output settling must be finite nonnegative seconds";
    if (rapidGuideSpeed != null && (!Math.isFinite(rapidGuideSpeed) || rapidGuideSpeed <= 0))
      throw "Post rapid guide speed must be finite and positive";
    this.rapidGuideSpeed = rapidGuideSpeed;
    this.settleSeconds = settleSeconds;
  }
}
