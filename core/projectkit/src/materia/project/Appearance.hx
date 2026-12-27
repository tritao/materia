package materia.project;

import materialkit.MaterialLibrary;

/** Portable surface finish. Physical/BOM material is a separate property. */
typedef Appearance = {
  var finish:String;
  var metallic:Float;
  var roughness:Float;
}

class Appearances {
  public static function same(a:Null<Appearance>, b:Null<Appearance>):Bool {
    var left = a == null ? neutral() : a;
    var right = b == null ? neutral() : b;
    return left.finish == right.finish
      && Math.abs(left.metallic - right.metallic) < 1e-6 && Math.abs(left.roughness - right.roughness) < 1e-6;
  }
  public static function presets():Array<Appearance> return [
    neutral(),
    painted(),
    machinedSteel(),
    blackOxide(),
    bearingSteel(),
    aluminium(),
    rubber()
  ];
  public static function preset(id:String):Null<Appearance> return switch (id) {
    case "neutral":
      neutral();
    case "painted":
      painted();
    case "machined-steel":
      machinedSteel();
    case "black-oxide":
      blackOxide();
    case "bearing-steel":
      bearingSteel();
    case "aluminium":
      aluminium();
    case "rubber":
      rubber();
    default:
      null;
  }
  /** Surface finish derived from a material's catalog visual properties. */
  public static function forMaterial(id:String):Appearance {
    var item = MaterialLibrary.require(id);
    return {finish: item.id, metallic: item.visual.metallic, roughness: item.visual.roughness};
  }
  // Finishes are the material library's visuals, so a finish and its material never disagree.
  public static function neutral():Appearance return forMaterial("neutral");
  public static function painted():Appearance return forMaterial("painted");
  public static function machinedSteel():Appearance return forMaterial("machined-steel");
  public static function blackOxide():Appearance return forMaterial("black-oxide");
  public static function bearingSteel():Appearance return forMaterial("bearing-steel");
  public static function aluminium():Appearance return forMaterial("aluminium");
  public static function rubber():Appearance return forMaterial("rubber");
}
