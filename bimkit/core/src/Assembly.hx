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
    for (layer in layers) switch layer.face {
      case "interior": interior += layer.thickness;
      case "exterior": exterior += layer.thickness;
      default:
    }
    interiorFinish = interior;
    exteriorFinish = exterior;
  }
}
