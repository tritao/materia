package materia.framing;

import materia.bim.core.Assembly;
import materia.bim.core.Layer;

/** Face layers are ordered from the steel core outwards, as in FreeCAD. */
class SteelAssembly {
  public static function names():Array<String> return [
    "InteriorGypsumBothSides", "InteriorGypsumBothSidesWithRockWool80", "InteriorDoubleGypsumBothSides",
    "ExteriorWithEPS60", "ExteriorWithEPS60AndVaporBarrier", "ExteriorWithCavityRockWool80",
    "ExteriorWithCavityRockWool80AndVaporBarrier"
  ];

  public static inline final CUSTOM = "Custom";

  public static function custom(id:String, label:String, core:Float, layers:Array<Layer>):Result<Assembly, String> {
    if (!SteelPreset.catalog().any(preset -> preset.web == core))
      return Err('Unsupported steel core depth in assembly #$id');
    return Assembly.framed(id, label, SteelFraming.ID, Layer(id + "/core", "Steel framing", core), layers);
  }

  public static function resolve(id:String, label:String, name:String, core:Float):Result<Assembly, String> {
    if (!names().contains(name)) return Err('Unknown steel assembly "$name" on #$id');
    final eps = name.startsWith("ExteriorWithEPS60");
    final exterior = name.startsWith("Exterior");
    final doubled = name == "InteriorDoubleGypsumBothSides";
    final layers:Array<Layer> = [];
    if (name.endsWith("AndVaporBarrier"))
      layers.push(Layer(id + "/barrier", "Polyethylene", 0.2, "interior"));
    layers.push(Layer(id + "/interior-gypsum", "Gypsum", 12.5, "interior"));
    if (doubled) layers.push(Layer(id + "/interior-finish", "Gypsum", 12.5, "interior"));
    if (exterior) {
      if (eps) {
        layers.push(Layer(id + "/inner-mgo", "MGO", 12, "exterior"));
        layers.push(Layer(id + "/eps", "EPS", 60, "exterior"));
      }
      layers.push(Layer(id + "/outer-mgo", "MGO", 12, "exterior"));
    } else {
      layers.push(Layer(id + "/exterior-gypsum", "Gypsum", 12.5, "exterior"));
      if (doubled) layers.push(Layer(id + "/exterior-finish", "Gypsum", 12.5, "exterior"));
    }
    layers.push(Layer(id + "/liner", if (exterior) "MGO" else "Gypsum", if (exterior) 12 else if (doubled) 25 else 12.5,
      "opening"));
    if (name.contains("RockWool80")) layers.push(Layer(id + "/wool", "Rock wool", 80, "cavity"));
    return custom(id, label, core, layers);
  }
}
