package materia.cam;

import std.collections.ReadonlyMap;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.thread.Once;

/** Cutting data for machining a material. */
typedef MachiningMaterial = {
  /** Specific cutting force kc in N/mm²: cutting force per square millimetre of chip section. */
  final specificCuttingForce:Float;
}

@:Block("machiningMaterials")
@:Labels(0)
private struct MachiningMaterialData {
  public final header:BlockHeader;
  public final material:Array<MachiningMaterialBlock>;
}

@:Block("material")
@:Labels(1)
private struct MachiningMaterialBlock {
  public final header:BlockHeader;
  @:Quantity("pressure") public final specificCuttingForce:Float;

  /** The catalog states pascals; N/mm² is MPa. */
  public function definition():MachiningMaterial return {specificCuttingForce: specificCuttingForce / 1e6};
}

private typedef MachiningMaterialIndex = {
  final ids:Array<String>;
  final byId:ReadonlyMap<String, MachiningMaterialBlock>;
}

/** Machining data of built-in materials (`machining-materials.hxon`), keyed by `MaterialLibrary` ID. */
class MachiningMaterialCatalog {
  @:processWide("the compile-time embedded machining catalog and its index, made once and never changed")
  static final catalog = Once<MachiningMaterialIndex>();

  public static function ids():Array<String> return index().ids.copy();

  /** Null when the material states no machining data. */
  public static function get(materialId:String):Null<MachiningMaterial>
    return index().byId.get(materialId)?.definition();

  /** Throws unless the specific cutting force is finite and positive. */
  public static function validate(data:MachiningMaterial):Void {
    if (!Math.isFinite(data.specificCuttingForce) || data.specificCuttingForce <= 0)
      throw "Invalid material machining properties";
  }

  static function index():MachiningMaterialIndex return catalog.get(load);

  static function load():MachiningMaterialIndex {
    final data = Embed.hxon<MachiningMaterialData>("../machining-materials.hxon");
    final ids:Array<String> = [];
    final byId:Map<String, MachiningMaterialBlock> = [];
    for (block in data.material) {
      final id = block.header.labels[0];
      if (byId.exists(id)) throw 'Duplicate machining material "$id"';
      validate(block.definition());
      ids.push(id);
      byId.set(id, block);
    }
    return {ids: ids, byId: byId};
  }
}
