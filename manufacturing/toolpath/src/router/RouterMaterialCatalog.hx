package materia.toolpath.router;

import std.collections.ReadonlyMap;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.thread.Once;

/** Assumed router ranges for stated diameter bands, not supplier recommendations. */
typedef RouterMaterialCutting = {
  var assumed:Bool;
  var specificEnergyJPerMm3:Float;
  var chipLoads:Array<RouterChipLoad>;
}

typedef RouterChipLoad = {
  var minDiameterMm:Float;
  var maxDiameterMm:Float;
  var minChipMm:Float;
  var nominalChipMm:Float;
  var maxChipMm:Float;
}

@:Block("routerMaterials")
@:Labels(0)
private struct RouterMaterialData {
  public final header:BlockHeader;
  public final material:Array<RouterMaterialBlock>;
}

@:Block("material")
@:Labels(1)
private struct RouterMaterialBlock {
  public final header:BlockHeader;
  public final assumed:Bool;
  public final specificEnergyJPerMm3:Float;
  public final chipLoads:Array<RouterChipLoadRecord>;

  public function definition():RouterMaterialCutting return {
    assumed: assumed,
    specificEnergyJPerMm3: specificEnergyJPerMm3,
    chipLoads: [for (row in chipLoads) {
      minDiameterMm: row.minDiameterMm,
      maxDiameterMm: row.maxDiameterMm,
      minChipMm: row.minChipMm,
      nominalChipMm: row.nominalChipMm,
      maxChipMm: row.maxChipMm
    }]
  };
}

private struct RouterChipLoadRecord {
  public final minDiameterMm:Float;
  public final maxDiameterMm:Float;
  public final minChipMm:Float;
  public final nominalChipMm:Float;
  public final maxChipMm:Float;
}

private typedef RouterMaterialIndex = {
  final ids:Array<String>;
  final byId:ReadonlyMap<String, RouterMaterialBlock>;
}

/** Router cutting data of built-in materials (`router-materials.hxon`), keyed by material ID. */
class RouterMaterialCatalog {
  @:processWide("the compile-time embedded router catalog and its index, made once and never changed; accessors return copies")
  static final catalog = Once<RouterMaterialIndex>();

  public static function ids():Array<String> return index().ids.copy();

  /** A new record, or null when the material has no router data. */
  public static function get(materialId:String):Null<RouterMaterialCutting>
    return index().byId.get(materialId)?.definition();

  /** Throws unless the energy is positive and every band has ordered, positive diameters and chip loads. */
  public static function validate(data:RouterMaterialCutting):Void {
    if (!positive(data.specificEnergyJPerMm3) || data.chipLoads.length == 0) throw "Invalid router cutting data";
    for (row in data.chipLoads) {
      if (!positive(row.minDiameterMm) || !positive(row.maxDiameterMm) || row.minDiameterMm > row.maxDiameterMm
        || !positive(row.minChipMm) || !positive(row.nominalChipMm) || !positive(row.maxChipMm)
        || row.minChipMm > row.nominalChipMm || row.nominalChipMm > row.maxChipMm) {
        throw "Invalid router chip load";
      }
    }
  }

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;

  static function index():RouterMaterialIndex return catalog.get(load);

  static function load():RouterMaterialIndex {
    final data = Embed.hxon<RouterMaterialData>("../../router-materials.hxon");
    final ids:Array<String> = [];
    final byId:Map<String, RouterMaterialBlock> = [];
    for (block in data.material) {
      final id = block.header.labels[0];
      if (byId.exists(id)) throw 'Duplicate router material "$id"';
      validate(block.definition());
      ids.push(id);
      byId.set(id, block);
    }
    return {ids: ids, byId: byId};
  }
}
