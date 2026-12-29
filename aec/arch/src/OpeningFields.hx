package materia.arch;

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
    if (name == "") return "";
    final next = name.indexAfter(name.startIndex());
    var result = name.slice(name.startIndex(), next).toUpperCase();
    var cursor = next;
    final end = name.endIndex();
    while (cursor.isBefore(end)) {
      final after = name.indexAfter(cursor);
      final c = name.slice(cursor, after);
      result += c == c.toLowerCase() ? c : " " + c.toLowerCase();
      cursor = after;
    }
    return result;
  }

  public static function choices(kind:String, name:String):Array<String>
    return materia.arch.OpeningTypes.choices(kind, name);

  public static function tint(material:Null<materia.material.MaterialDef>, fallback:Int):Int
    return material == null ? fallback : materia.material.MaterialProperties.rgb(material);

  public static function finish(material:Null<materia.material.MaterialDef>, preset:String):Int
    return tint(material, switch preset {
      case "white": 0xf3f1e8;
      case "black": 0x22272b;
      case "timber": 0x885631;
      default: 0x384759;
    });
}
