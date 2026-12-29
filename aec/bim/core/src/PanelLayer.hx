package materia.bim.core;

/** A vertical course over a plan area. Offset from the underside in mm, volume in mm³. */
struct PanelLayer {
  public final layer:Layer;
  public final offset:Float;
  public final volume:Float;

  public static function resolve(assembly:Null<Assembly>, area:Float):Array<PanelLayer> {
    final parts:Array<PanelLayer> = [];
    var offset = 0.0;
    if (assembly != null) {
      for (layer in assembly.layers) {
        parts.push(PanelLayer(layer, offset, area * layer.thickness));
        offset += layer.thickness;
      }
    }
    return parts;
  }
}
