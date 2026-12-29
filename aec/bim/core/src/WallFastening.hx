package materia.bim.core;

/** Wall-local steel connection settings. Dimensions in millimetres. */
struct WallFastening {
  public final rivet:String = "R48";
  public final pitch:Int = 600;
  public final endDistance:Int = 100;
  public final edgeDistance:Int = 8;
  public final flangeSide:String = "negative";
  public final rowSide:String = "owner";

  public function same(other:WallFastening):Bool
    return rivet == other.rivet && pitch == other.pitch && endDistance == other.endDistance
      && edgeDistance == other.edgeDistance && flangeSide == other.flangeSide && rowSide == other.rowSide;

  public static final defaults = WallFastening();
}
