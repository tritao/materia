package bimkit.core;

class Assembly {
  public final id:String;
  public final label:String;
  public final thickness:Float;
  public final layers:Array<Layer>;
  public final wallContribution:String;
  public final coreThickness:Float;
  public final interiorFinish:Float;
  public final exteriorFinish:Float;
  /** Infill occupies the core and adds no overall thickness. */
  public final cavity:Null<Layer>;
  public final openingLiner:Null<Layer>;
  /** Face layers run from the core outwards. Infill and reveals occupy other volumes. */
  public static function framed(id:String, label:String, contribution:String, core:Layer,
      parts:Array<Layer>):Result<Assembly, String> {
    final inside:Array<Layer> = [], outside:Array<Layer> = [];
    var liner:Null<Layer> = null, fill:Null<Layer> = null;
    var total = core.thickness;
    for (part in parts) {
      if (!part.thickness.isFinite() || part.thickness <= 0 || part.material.trim() == "")
        return Err('Invalid material or thickness on layer #${part.id}');
      switch part.face {
        case "interior": inside.push(part);
        case "exterior": outside.push(part);
        case "opening":
          if (liner != null) return Err('Assembly #$id has multiple opening liners');
          liner = part;
          continue;
        case "cavity":
          if (fill != null || part.thickness > core.thickness)
            return Err('Assembly #$id accepts one cavity fill up to ${core.thickness} mm');
          fill = part;
          continue;
        default: return Err('Set face to interior, exterior, cavity or opening on layer #${part.id}');
      }
      total += part.thickness;
    }
    if (inside.length == 0 || outside.length == 0)
      return Err('Assembly #$id needs an interior and an exterior face');
    if (total > 2147483647) return Err('Assembly #$id exceeds thickness range');
    return Ok(new Assembly(id, label, total, [core].concat(inside).concat(outside), contribution, core.thickness, liner,
      fill));
  }

  public function new(id:String, label:String, thickness:Float, layers:Array<Layer>, wallContribution:String = "",
      coreThickness:Float = 0, ?openingLiner:Layer, ?cavity:Layer) {
    this.id = id;
    this.label = label;
    this.thickness = thickness;
    this.layers = layers;
    this.wallContribution = wallContribution;
    this.coreThickness = coreThickness;
    this.cavity = cavity;
    this.openingLiner = openingLiner;
    var interior = 0.0, exterior = 0.0;
    for (layer in layers) {
      switch layer.face {
        case "interior": interior += layer.thickness;
        case "exterior": exterior += layer.thickness;
        default:
      }
    }
    interiorFinish = interior;
    exteriorFinish = exterior;
  }
}
