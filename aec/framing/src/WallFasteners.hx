package materia.framing;

import materia.bim.core.WallFastening;
import materia.framing.ConnectionPattern.Rivet;

struct RivetSpec {
  public final diameter:Float;
  public final hole:Float;
  public final headRadius:Float;
  public final headHeight:Float;
}

/** Proposed hardware dimensions, independent of capacity or supplier approval. */
class WallFasteners {
  // Modeled stock for a nested U153 track around a C150 stud.
  public static inline final shimThickness = 1.5;
  public static function junctionShim(gap:Float):Float
    return Math.abs(gap - shimThickness) < 0.001 ? shimThickness : 0;
  static final small = RivetSpec(4, 4.3, 4, 1.2);
  static final standard = RivetSpec(ConnectionPattern.diameter, ConnectionPattern.hole,
    ConnectionPattern.headRadius, ConnectionPattern.headHeight);

  public static function spec(code:String):RivetSpec return switch code {
    case "R40": small;
    case "R48": standard;
    default: throw Exception('Unknown steel rivet $code');
  };

  public static function problem(rule:WallFastening):String {
    if (rule.rivet != "R40" && rule.rivet != "R48") return "Select R40 or R48";
    if (rule.flangeSide != "negative" && rule.flangeSide != "positive") return "Select negative or positive flange";
    if (rule.rowSide != "owner" && rule.rowSide != "mate") return "Select owner or mate for the row head";
    if (rule.edgeDistance < 8 || rule.edgeDistance > 20) return "Edge distance must be 8 to 20 mm on a 41 mm flange";
    if (rule.endDistance < rule.edgeDistance) return "End distance must cover the edge distance";
    if (rule.pitch < 2 * rule.edgeDistance) return "Rivet pitch must be at least twice the edge distance";
    return "";
  }

  /** Reverse the axis and exchange grip lengths together on mixed-gauge joints. */
  public static function install(pin:Rivet, rule:WallFastening):Rivet
    return rule.rowSide == "owner" ? pin.with(code: rule.rivet)
      : pin.with(dz: -pin.dz, front: pin.back, back: pin.front, dx: -pin.dx, code: rule.rivet,
      jointOffset: -pin.jointOffset);
}
