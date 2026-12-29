package materia.cad.sheetmetal;

import materia.cad.sheetmetal.ir.SheetStockRecord.KFactorRow;
import materia.material.MaterialDef;
import materia.material.MaterialLibrary;
import std.collections.ReadonlyMap;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.thread.Once;

/** Sheet development defaults; grain indicates that the authored rolling direction matters. */
typedef SheetMaterialDefaults = {
  var kFactorTable:Array<KFactorRow>;
  var defaultRadiusRatio:Float;
  var minRadiusRatio:Float;
  var grain:Bool;
}

@:Block("sheetMaterials")
@:Labels(0)
private struct SheetMaterialData {
  public final header:BlockHeader;
  public final material:Array<SheetMaterialBlock>;
}

@:Block("material")
@:Labels(1)
private struct SheetMaterialBlock {
  public final header:BlockHeader;
  public final kFactorTable:Array<SheetKFactorRecord>;
  public final defaultRadiusRatio:Float;
  public final minRadiusRatio:Float;
  public final grain:Bool;

  public function definition():SheetMaterialDefaults return {
    kFactorTable: [for (row in kFactorTable) {ratio: row.ratio, k: row.k}],
    defaultRadiusRatio: defaultRadiusRatio,
    minRadiusRatio: minRadiusRatio,
    grain: grain
  };
}

private struct SheetKFactorRecord {
  public final ratio:Float;
  public final k:Float;
}

private typedef SheetMaterialIndex = {
  final ids:Array<String>;
  final byId:ReadonlyMap<String, SheetMaterialBlock>;
}

/**
 * Sheet development defaults of built-in materials (`sheet-materials.hxon`), keyed by `MaterialLibrary` ID. A material
 * without an entry is not a sheet grade.
 */
class SheetMaterialCatalog {
  @:processWide("the compile-time embedded sheet catalog and its index, made once and never changed; accessors return copies")
  static final catalog = Once<SheetMaterialIndex>();

  /** IDs of the sheet grades, in catalog order. */
  public static function ids():Array<String> return index().ids.copy();

  /** A new record, or null when the material is not a sheet grade. */
  public static function get(materialId:String):Null<SheetMaterialDefaults>
    return index().byId.get(materialId)?.definition();

  /** The library materials that are sheet grades. */
  public static function materials():Array<MaterialDef> return [for (id in index().ids) MaterialLibrary.require(id)];

  /** Throws a `SheetDiagnosis` for radius ratios or K-factor rows that cannot develop a sheet. */
  public static function validate(defaults:SheetMaterialDefaults):Void {
    if (!Math.isFinite(defaults.defaultRadiusRatio) || !Math.isFinite(defaults.minRadiusRatio)
      || defaults.minRadiusRatio < 0 || defaults.defaultRadiusRatio < defaults.minRadiusRatio) {
      throw SheetDiagnosis("sheet.invalid-material-radius",
        "Radius ratios must be finite and nonnegative, with default no smaller than minimum");
    }
    KFactorTable([for (row in defaults.kFactorTable) row.ratio], [for (row in defaults.kFactorTable) row.k]);
  }

  static function index():SheetMaterialIndex return catalog.get(load);

  static function load():SheetMaterialIndex {
    final data = Embed.hxon<SheetMaterialData>("../sheet-materials.hxon");
    final ids:Array<String> = [];
    final byId:Map<String, SheetMaterialBlock> = [];
    for (block in data.material) {
      final id = block.header.labels[0];
      if (byId.exists(id)) throw 'Duplicate sheet material "$id"';
      validate(block.definition());
      ids.push(id);
      byId.set(id, block);
    }
    return {ids: ids, byId: byId};
  }
}
