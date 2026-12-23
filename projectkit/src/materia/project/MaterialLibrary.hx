package materia.project;

import materia.project.Appearance;
import materia.project.MaterialDef;

/** Legacy project API. MaterialKit owns the catalog and validation rules. */
class MaterialLibrary {
  public static function all():Array<MaterialDef> return materialkit.MaterialLibrary.all();
  public static function sheetMaterials():Array<MaterialDef> return materialkit.MaterialLibrary.sheetMaterials();
  public static function get(id:String):Null<MaterialDef> return materialkit.MaterialLibrary.get(id);
  public static function require(id:String):MaterialDef return materialkit.MaterialLibrary.require(id);
  public static function resolve(id:String, custom:Null<Array<MaterialDef>>):MaterialDef
    return materialkit.MaterialLibrary.resolve(id, custom);
  public static function frictionOf(item:MaterialDef):Float return materialkit.MaterialLibrary.frictionOf(item);
  public static function isInsulator(item:MaterialDef):Bool return materialkit.MaterialLibrary.isInsulator(item);
  public static function validateMachiningProperties(item:MaterialDef):Void
    materialkit.MaterialLibrary.validateMachiningProperties(item);
  public static function specs():Array<String> return materialkit.MaterialLibrary.specs();
  public static function validateCustom(items:Array<MaterialDef>):Void materialkit.MaterialLibrary
    .validateCustom(items);
  public static function validateSheetProperties(item:MaterialDef):Void materialkit.MaterialLibrary
    .validateSheetProperties(item);
  public static function fromSpec(spec:Null<String>):String return materialkit.MaterialLibrary.fromSpec(spec);

  public static function appearance(id:String):Appearance {
    var item = require(id);
    return {finish: item.id, metallic: item.visual.metallic, roughness: item.visual.roughness};
  }
}
