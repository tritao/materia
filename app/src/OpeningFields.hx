package app;

class OpeningFields {
  public static function group(name:String):String {
    if (name.endsWith("Material")) return "Materials";
    return switch name {
      case "width", "height", "sill": "Size";
      case "operation", "handle", "mullions", "transoms": "Operation";
      case "panelThickness", "shadeProjection", "frameWidth", "frameDepth", "framePosition", "setback",
        "frameFinish": "Frame";
      case "interiorCasing", "exteriorCasing", "casingWidth", "casingDepth", "casingFinish": "Casing";
      case "threshold", "thresholdThickness", "thresholdRecess", "thresholdFinish": "Threshold";
      default: "Lintel and sill";
    };
  }

  public static function label(name:String):String {
    var result = name.charAt(0).toUpperCase();
    for (i in 1...name.length) {
      final c = name.charAt(i);
      result += c == c.toLowerCase() ? c : " " + c.toLowerCase();
    }
    return result;
  }

  public static function choices(kind:String, name:String):Array<String>
    return archkit.OpeningTypes.choices(kind, name);

  public static function tint(material:Null<materialkit.MaterialDef>, fallback:Int):Int
    return material == null ? fallback : materialkit.MaterialProperties.rgb(material);

  public static function finish(material:Null<materialkit.MaterialDef>, preset:String):Int
    return tint(material, switch preset {
      case "white": 0xf3f1e8;
      case "black": 0x22272b;
      case "timber": 0x885631;
      default: 0x384759;
    });
}
