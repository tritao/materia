package steelkit;

/** Density in kg/m³. Strength is optional and must be supplied by the catalog owner. */
class SteelGrade {
  public static final unspecified = new SteelGrade("Unspecified");
  public final name:String;
  public final density:Float;
  public final yieldMPa:Null<Float>;

  public function new(name:String, density:Float = 7850, ?yieldMPa:Float) {
    if (name == "" || density <= 0 || !Math.isFinite(density)
      || (yieldMPa != null && (!Math.isFinite(yieldMPa) || yieldMPa <= 0))) {
      throw new Exception("Invalid steel grade");
    }
    this.name = name;
    this.density = density;
    this.yieldMPa = yieldMPa;
  }
}
