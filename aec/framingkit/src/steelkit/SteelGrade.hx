package steelkit;

/** Density in kg/m³. Strength is optional and must be supplied by the catalog owner. */
class SteelGrade {
  public static final unspecified = SteelGrade("Unspecified");
  public final yieldMPa:Null<Float>;

  public function new(public final name:String, public final density:Float = 7850, ?yieldMPa:Float) {
    if (name == "" || density <= 0 || !Math.isFinite(density)
      || (yieldMPa != null && (!Math.isFinite(yieldMPa) || yieldMPa <= 0))) {
      throw Exception("Invalid steel grade");
    }
    this.yieldMPa = yieldMPa;
  }
}
