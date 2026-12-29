package materia.bim.core;

/** Wall straps and internal blocking. Dimensions in millimetres. */
struct WallBracing {
  public final pattern:String = "none";
  public final width:Int = 30;
  public final gauge:Float = 1;
  public final bridge:Int = 0;
  public final blockHeight:Int = 0;
  public final blockSpacing:Int = 0;

  public function active():Bool return pattern != "none" || bridge > 0 || blockHeight > 0;
  public function same(other:WallBracing):Bool
    return pattern == other.pattern && width == other.width && gauge == other.gauge && bridge == other.bridge
      && blockHeight == other.blockHeight && blockSpacing == other.blockSpacing;

  public static final defaults = WallBracing();
}
