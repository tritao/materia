package materia.material;

import materia.material.MaterialCatalog.MaterialBlock;
import materia.material.MaterialDef;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.thread.Once;

private typedef MaterialIndex = {
  final catalog:MaterialCatalog;
  final byId:ReadonlyMap<String, MaterialBlock>;
  final byLookupKey:ReadonlyMap<String, MaterialBlock>;
}

/**
 * Built-in material definitions shared by generators, the BOM, and the editor. They are written in `materials.hxon`, which is
 * checked and lowered to constants when this file compiles.
 *
 * Every definition returned is a new record, so changing one never changes the library.
 */
class MaterialLibrary {
  @:processWide("the compile-time embedded material catalog and its indexes, made once and never changed; accessors return copies")
  static final library = Once<MaterialIndex>();

  public static function all():Array<MaterialDef> return [for (block in index().catalog.material) block.definition()];

  public static function sheetMaterials():Array<MaterialDef>
    return [for (block in index().catalog.material) if (block.sheet != null) block.definition()];

  public static function get(id:String):Null<MaterialDef> return index().byId.get(id)?.definition();

  public static function require(id:String):MaterialDef {
    final result = get(id);
    if (result == null) throw 'Unknown material "$id"';
    return result;
  }

  /**
   * The built-in material an authored name refers to: its ID, a common alias or trade name, its specification or its
   * display name. Case, spaces, dots and underscores do not matter, and "aluminum" is read as "aluminium".
   */
  public static function resolve(query:String):Null<MaterialDef> return find(query)?.definition();

  static function index():MaterialIndex return library.get(load);

  static function load():MaterialIndex {
    // The type is written in the call because an inferred `T` leaves its constructors out of programs that name them nowhere else.
    final catalog = Embed.hxon<MaterialCatalog>("../materials.hxon");
    final byId:ReadonlyMap<String, MaterialBlock> = [for (block in catalog.material) block.id() => block];
    return {catalog: catalog, byId: byId, byLookupKey: indexLookupKeys(catalog)};
  }

  /** IDs and aliases come before specifications and display names, and of equal names the first material's counts. */
  static function indexLookupKeys(catalog:MaterialCatalog):Map<String, MaterialBlock> {
    final index:Map<String, MaterialBlock> = [];
    function add(key:String, block:MaterialBlock):Void {
      if (!index.exists(key)) index.set(key, block);
    }
    for (block in catalog.material) add(block.id(), block);
    for (block in catalog.material) {
      for (alias in block.aliases ?? []) add(alias, block);
    }
    for (block in catalog.material) {
      add(lookupKey(block.spec), block);
      add(lookupKey(block.name), block);
    }
    return index;
  }

  static function find(query:String):Null<MaterialBlock> return index().byLookupKey.get(lookupKey(query));

  /** Density in kg/m3 of the material `query` resolves to, or `fallback` when it is missing or unknown. */
  public static function densityKgPerM3(query:Null<String>, fallback:Float = 1000.0):Float {
    final block = query == null ? null : find(query);
    return block == null ? fallback : block.density;
  }

  static function lookupKey(text:String):String return text.trim().toLowerCase().replace(" ", "-").replace("_", "-")
    .replace(".", "-").replace("aluminum", "aluminium");

  /**
   * The materials of a project's own `materials.hxon`, which has the shape of the built-in one. Each is a complete definition:
   * one with a built-in ID replaces that material in `merge` and inherits nothing from it.
   */
  public static function parseOverlay(hxonSource:String):Result<Array<MaterialDef>, String> {
    final blocks = try MaterialCatalogOverlay.read(hxonSource);
    final seen:Map<String, Bool> = [];
    final items:Array<MaterialDef> = [];
    for (block in blocks) {
      final id = block.id();
      if (seen.exists(id)) return Err('Duplicate material "$id"');
      if (block.aliases != null) return Err('Material "$id": only built-in materials can have aliases');
      seen.set(id, true);
      final item = block.definition();
      try {
        validateDefinition(item);
      } catch (error:Exception) {
        return Err('Material "$id": ${error.message}');
      }
      items.push(item);
    }
    return Ok(items);
  }

  /** `base` with each override in the place of the material that has its ID, or else at the end. The last of equal IDs counts. */
  public static function merge(base:ReadonlyArray<MaterialDef>,
      overrides:ReadonlyArray<MaterialDef>):Array<MaterialDef> {
    final merged = [for (item in base) item];
    final places:Map<String, Int> = [for (i in 0...merged.length) merged[i].id => i];
    for (item in overrides) {
      final place = places.get(item.id);
      if (place != null) {
        merged[place] = item;
      } else {
        places.set(item.id, merged.length);
        merged.push(item);
      }
    }
    return merged;
  }

  /** A project's own material, or else a built-in one, by exact ID. */
  public static function requireIn(id:String, custom:Null<Array<MaterialDef>>):MaterialDef {
    if (custom != null) {
      for (item in custom) {
        if (item.id == id) return item;
      }
    }
    return require(id);
  }

  /** Dry static friction coefficient against steel, defaulting to 0.5 when unset on legacy custom materials. */
  public static function frictionOf(item:MaterialDef):Float {
    final value = item.physical.friction;
    return value ?? 0.5;
  }

  /** Whether the material is declared electrically insulating; unspecified materials count as conducting. */
  public static function isInsulator(item:MaterialDef):Bool return item.physical.conductive == false;

  public static function specs():Array<String> {
    final result:Array<String> = [];
    for (block in index().catalog.material) {
      if (!result.contains(block.spec)) result.push(block.spec);
    }
    return result;
  }

  public static function validateCustom(items:Array<MaterialDef>):Void {
    if (items == null || items.length > 1000) throw "Invalid custom material library";
    final seen = Map<String, Bool>();
    final builtIns = index().byId;
    for (item in items) {
      if (item == null || item.id == null || builtIns.exists(item.id) || seen.exists(item.id))
        throw "Invalid custom material";
      validateDefinition(item);
      seen.set(item.id, true);
    }
  }

  static function validateDefinition(item:MaterialDef):Void {
    if (item.id.trim() == "" || item.name == null || item.name.trim() == "" || item.visual == null
      || item.visual.baseColor == null || item.visual.baseColor.length != 3 || item.physical == null
      || !Math.isFinite(item.physical.density) || item.physical.density <= 0 || item.physical.spec == null
      || item.physical.spec.trim() == "" || !Math.isFinite(item.visual.metallic)
      || item.visual.metallic < 0 || item.visual.metallic > 1 || !Math.isFinite(item.visual.roughness)
      || item.visual.roughness < 0 || item.visual.roughness > 1) {
      throw "Invalid custom material";
    }
    for (channel in item.visual.baseColor) {
      if (!Math.isFinite(channel)
        || channel < 0 || channel > 1) {
        throw "Invalid custom material color";
      }
    }
    final emissive = item.visual.emissive;
    if (emissive != null) {
      if (emissive.length != 3) throw "Invalid custom material emissive color";
      for (channel in emissive) {
        if (!Math.isFinite(channel)
          || channel < 0 || channel > 1) {
          throw "Invalid custom material emissive color";
        }
      }
    }
    final alpha = item.visual.alpha;
    if (alpha != null && (!Math.isFinite(alpha) || alpha < 0 || alpha > 1)) throw "Invalid custom material alpha";
    final friction = item.physical.friction;
    if (friction != null && (!Math.isFinite(friction) || !(friction > 0) || friction > 10))
      throw "Invalid custom material friction";
    validateSheetProperties(item);
    validateMachiningProperties(item);
  }

  /** Validate optional cutting data without assigning defaults. */
  public static function validateMachiningProperties(item:MaterialDef):Void {
    final machining = item.machining;
    if (machining != null && (!Math.isFinite(machining.specificCuttingForce) || machining.specificCuttingForce <= 0))
      throw "Invalid material machining properties";
  }

  /** Validate optional structural and development data without assigning defaults. */
  public static function validateSheetProperties(item:MaterialDef):Void {
    final mechanical = item.mechanical;
    if (mechanical != null) {
      materia.material.sheetmetal.SheetMechanical(mechanical.uts, mechanical.yield, mechanical.youngs);
    }
    final sheet = item.sheet;
    if (sheet == null) return;
    if (!Math.isFinite(sheet.defaultRadiusRatio) || !Math.isFinite(sheet.minRadiusRatio)
      || sheet.minRadiusRatio < 0 || sheet.defaultRadiusRatio < sheet.minRadiusRatio) {
      throw materia.material.sheetmetal.SheetDiagnosis("sheet.invalid-material-radius",
        "Radius ratios must be finite and nonnegative, with default no smaller than minimum");
    }
    if (sheet.kFactorTable == null)
      throw materia.material.sheetmetal.SheetDiagnosis("sheet.invalid-k-table", "A sheet needs a K-factor table");
    materia.material.sheetmetal.KFactorTable([for (row in sheet.kFactorTable) row.ratio],
      [for (row in sheet.kFactorTable) row.k]);
  }

  public static function fromSpec(spec:Null<String>):String {
    if (spec == null) return "painted";
    for (block in index().catalog.material) {
      if (block.spec == spec) return block.id();
    }
    throw 'Unknown material specification "$spec"';
  }
}
