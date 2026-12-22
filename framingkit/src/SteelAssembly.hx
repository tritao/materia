package framingkit;

import bimkit.core.Assembly;
import bimkit.core.Layer;

/** Face layers are ordered from the steel core outwards, as in FreeCAD. */
class SteelAssembly {
  public static function names():Array<String> return [
    "InteriorGypsumBothSides","InteriorGypsumBothSidesWithRockWool80","InteriorDoubleGypsumBothSides",
    "ExteriorWithEPS60","ExteriorWithEPS60AndVaporBarrier","ExteriorWithCavityRockWool80",
    "ExteriorWithCavityRockWool80AndVaporBarrier"
  ];

  public static function resolve(id:String, label:String, name:String, core:Float):Result<Assembly, String> {
    if (!SteelPreset.catalog().exists(preset -> preset.web == core))
      return Err('Unsupported steel core depth in assembly #$id');
    if (!names().contains(name)) return Err('Unknown steel assembly "$name" on #$id');
    final eps = name.startsWith("ExteriorWithEPS60");
    final exterior = name.startsWith("Exterior");
    final doubled = name == "InteriorDoubleGypsumBothSides";
    final layers = [new Layer(id + "/core","Steel framing",core)];
    if (name.endsWith("AndVaporBarrier"))
      layers.push(new Layer(id + "/barrier","Polyethylene",0.2,"interior"));
    layers.push(new Layer(id + "/interior-gypsum","Gypsum",12.5,"interior"));
    if (doubled) layers.push(new Layer(id + "/interior-finish","Gypsum",12.5,"interior"));
    if (exterior) {
      if (eps) {
        layers.push(new Layer(id + "/inner-mgo","MGO",12,"exterior"));
        layers.push(new Layer(id + "/eps","EPS",60,"exterior"));
      }
      layers.push(new Layer(id + "/outer-mgo","MGO",12,"exterior"));
    } else {
      layers.push(new Layer(id + "/exterior-gypsum","Gypsum",12.5,"exterior"));
      if (doubled) layers.push(new Layer(id + "/exterior-finish","Gypsum",12.5,"exterior"));
    }
    final liner = new Layer(id + "/liner",exterior ? "MGO" : "Gypsum",exterior ? 12 : doubled ? 25 : 12.5);
    final cavity = name.contains("RockWool80") ? new Layer(id + "/wool","Rock wool",80,"cavity") : null;
    var thickness = 0.0;
    for (layer in layers) thickness += layer.thickness;
    return Ok(new Assembly(id,label,thickness,layers,SteelFraming.ID,core,liner,cavity));
  }
}
