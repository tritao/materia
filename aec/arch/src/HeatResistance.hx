package materia.arch;

import materia.bim.core.Assembly;
import materia.bim.core.Layer;

/** Thermal resistances in m²K/W, from design conductivities of the materials in a house. */
class HeatResistance {
  /** Still air at an inside face. */
  public static inline final INSIDE = 0.10;
  /** The same at a wall, where the heat flows sideways. */
  public static inline final WALL_INSIDE = 0.13;
  public static inline final OUTSIDE = 0.04;
  /** What is left of the wool between 150 mm steel studs at 400 mm, because the steel leads heat past it. */
  static inline final STEEL_STUDS = 0.37;

  /** Design conductivity in W/mK. */
  static function conductivity(material:String):Null<Float> return switch material {
    case "Gypsum": 0.25;
    case "Mineral wool": 0.04;
    case "Exterior board": 0.35;
    case "EPS": 0.038;
    case "Render": 0.8;
    case "Floor insulation": 0.036;
    case "Screed", "Sand porcelain": 1.3;
    case "Tile adhesive": 1;
    case "Damp proof membrane": 0.2;
    default: null;
  }

  static function layer(layer:Layer):Result<Float, String> {
    final k = conductivity(layer.material);
    return k == null ? Err('Missing conductivity for ${layer.material}') : Ok(layer.thickness / 1000 / k);
  }

  public static function layers(parts:Array<Layer>):Result<Float, String> {
    var total = 0.0;
    for (part in parts) total += try layer(part);
    return Ok(total);
  }

  /** Declared thermal resistance in m²K/W for prefabricated roof sandwich panels, without surface films. */
  public static function roofPanelResistance(material:String):Null<Float> return switch material {
    case "Alaço C5-1000 PIR 60": 2.53;
    case "Alaço C5-1000 PIR 80": 3.39;
    case "Alaço C5-1000 PIR 100": 4.26;
    default: null;
  }

  /** A steel-framed wall between its two air films. */
  public static function wall(assembly:Assembly):Result<Float, String> {
    final fill = assembly.cavity;
    final faces = try layers(assembly.layers.filter(part -> part.face == "interior" || part.face == "exterior"));
    return Ok(WALL_INSIDE + faces + (fill == null ? 0 : STEEL_STUDS * try layer(fill)) + OUTSIDE);
  }
}
