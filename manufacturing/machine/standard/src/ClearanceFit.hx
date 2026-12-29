package materia.machine.standard;

/** ISO 273 clearance hole series. */
enum ClearanceFit {
  Fine;
  Medium;
  Coarse;
}

class ClearanceFitTools {
  public static function fromToken(value:String):ClearanceFit return switch value {
    case "Fine":
      Fine;
    case "Medium":
      Medium;
    case "Coarse":
      Coarse;
    default:
      throw 'Unknown clearance fit "$value"';
  };
}
