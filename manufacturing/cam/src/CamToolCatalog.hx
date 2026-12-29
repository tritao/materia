package materia.cam;

import materia.material.MaterialLibrary;
import std.collections.ReadonlyArray;
import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

/** The root of `tools.hxon`. */
@:Block("tools")
@:Labels(0)
struct CamToolCatalogData {
  public final header:BlockHeader;
  public final tool:Array<CamToolBlock>;
}

/** One `tool "<id>"` block. */
@:Block("tool")
@:Labels(1)
struct CamToolBlock {
  public final header:BlockHeader;
  public final name:String;
  public final type:String;
  @:Quantity("length") public final diameter:Float;
  public final flutes:Int;
  @:Quantity("length") public final fluteLength:Float;

  public function definition():CamCatalogTool
    return CamCatalogTool(header.labels[0], name, type, millimetres(diameter), flutes, millimetres(fluteLength));

  /** HXON keeps lengths in metres; rounding to a whole nanometre gives back the millimetre number the file states. */
  static function millimetres(metres:Float):Float return Math.fround(metres * 1e9) / 1e6;
}

/**
 * A cutting tool; lengths in millimetres. `type` is `flat`, `ball`, `drill`, `chamfer` or `face_mill` for a mill, and
 * `turn_rough`, `turn_finish`, `groove`, `bore` or `thread` for a lathe.
 */
struct CamCatalogTool {
  public final id:String;
  public final name:String;
  public final type:String;
  public final diameter:Float;
  public final flutes:Int;
  public final fluteLength:Null<Float>;
}

/** Conservative starting values for one tool in one material. */
struct CamCutRecommendation {
  public final rpm:Float;
  /** Cutting speed at `rpm`, which the spindle limit may hold below the material's target. */
  public final surfaceSpeedMPerMin:Float;
  public final chipLoadMm:Float;
  public final feedMmPerMin:Float;
  public final plungeFeedMmPerMin:Float;
  public final stepdownMm:Float;
  public final stepoverFraction:Float;
  public final specificCuttingForceNPerMm2:Float;
}

/** Cutting data of one material family; chip load and depth of cut scale with the tool diameter. */
private struct CamCutFamily {
  public final surfaceSpeed:Float;
  public final chipPerDiameter:Float;
  public final stepdownPerDiameter:Float;
  public final stepover:Float;
  /** Used when the material does not state its own specific cutting force. */
  public final specificCuttingForce:Float;
}

/** The built-in cutting tools (`tools.hxon`) and material-aware feeds and speeds. */
class CamToolCatalog {
  public static inline final MAX_SPINDLE_RPM:Float = 24000.0;
  public static inline final MAX_LATHE_RPM:Float = 4000.0;
  /** Work diameter a lathe tool's values are given at when no workpiece is known. */
  public static inline final REFERENCE_WORK_DIAMETER_MM:Float = 25.0;

  public static function isTurning(type:String):Bool
    return type == "turn_rough" || type == "turn_finish" || type == "groove" || type == "bore" || type == "thread";

  @:processWide("immutable compile-time embedded tool catalog of value records")
  static final catalog = Embed.hxon<CamToolCatalogData>("../tools.hxon");

  public static function all():Array<CamCatalogTool> return [for (block in catalog.tool) block.definition()];

  public static function lookup(id:String):Null<CamCatalogTool>
    return catalog.tool.find(block -> block.header.labels[0] == id)?.definition();

  /**
   * Feeds and speeds for `tool` in the `MaterialLibrary` material that `materialId` resolves to. A lathe tool's are
   * those on a `REFERENCE_WORK_DIAMETER_MM` workpiece.
   */
  public static function recommendCut(tool:CamCatalogTool, materialId:String):Result<CamCutRecommendation, String> {
    if (isTurning(tool.type)) return recommendTurning(tool, materialId, REFERENCE_WORK_DIAMETER_MM);
    final material = MaterialLibrary.resolve(materialId);
    if (material == null) return Err('Unknown material "$materialId"');
    final family = familyOf(material.id);
    if (family == null) return Err('No cutting data for material "${material.id}"');
    if (!(tool.diameter > 0) || tool.flutes < 1) return Err('Tool "${tool.id}" needs a positive diameter and flutes');
    final drilling = tool.type == "drill" || tool.type == "chamfer";
    final speed = family.surfaceSpeed * (drilling ? 0.5 : 1.0);
    final rpm = Math.min(MAX_SPINDLE_RPM, speed * 1000.0 / (Math.PI * tool.diameter)).roundTo(0);
    final chip = family.chipPerDiameter * tool.diameter * (drilling ? 1.5 : 1.0);
    final feed = (rpm * tool.flutes * chip).roundTo(1);
    return Ok(CamCutRecommendation(rpm, rpm * Math.PI * tool.diameter / 1000.0, chip, feed,
      drilling ? feed : (feed * 0.3).roundTo(1), family.stepdownPerDiameter * tool.diameter, family.stepover,
      MachiningMaterialCatalog.get(material.id)?.specificCuttingForce ?? family.specificCuttingForce));
  }

  /**
   * Lathe values on a workpiece `workDiameterMm` across: the spindle turns the work, so the speed follows its
   * diameter. `chipLoadMm` is the feed per revolution and `stepdownMm` the depth of one pass.
   */
  public static function recommendTurning(tool:CamCatalogTool, materialId:String,
      workDiameterMm:Float):Result<CamCutRecommendation, String> {
    final material = MaterialLibrary.resolve(materialId);
    if (material == null) return Err('Unknown material "$materialId"');
    final family = familyOf(material.id);
    if (family == null) return Err('No cutting data for material "${material.id}"');
    if (!(workDiameterMm > 0)) return Err('Tool "${tool.id}" needs a positive work diameter');
    final hardness = (family.chipPerDiameter / 0.005).clamp(0.6, 1.5);
    final values = switch tool.type {
      case "turn_rough": {speed: 1.0, feed: 0.25, depth: 1.5};
      case "turn_finish": {speed: 1.2, feed: 0.1, depth: 0.25};
      case "groove": {speed: 0.6, feed: 0.06, depth: 1.0};
      case "bore": {speed: 0.8, feed: 0.1, depth: 0.75};
      case "thread": {speed: 0.5, feed: 1.0, depth: 0.25};
      default: return Err('Tool "${tool.id}" is not a lathe tool');
    };
    final rpm = Math.min(MAX_LATHE_RPM,
      family.surfaceSpeed * values.speed * 1000.0 / (Math.PI * workDiameterMm)).roundTo(0);
    // A threading feed is its pitch, which the operation states.
    final feedPerRevolution = tool.type == "thread" ? values.feed : values.feed * hardness;
    final feed = (rpm * feedPerRevolution).roundTo(1);
    return Ok(CamCutRecommendation(rpm, rpm * Math.PI * workDiameterMm / 1000.0, feedPerRevolution, feed, feed,
      values.depth * hardness, 1.0,
      MachiningMaterialCatalog.get(material.id)?.specificCuttingForce ?? family.specificCuttingForce));
  }

  static function familyOf(id:String):Null<CamCutFamily> {
    if (id.startsWith("aluminium") || id == "al-honeycomb") return CamCutFamily(250, 0.006, 0.5, 0.45, 800);
    if (id.startsWith("stainless")) return CamCutFamily(60, 0.0035, 0.2, 0.35, 2400);
    if (id.startsWith("titanium")) return CamCutFamily(40, 0.003, 0.15, 0.3, 1700);
    if (id.startsWith("steel-")) return CamCutFamily(90, 0.004, 0.25, 0.4, 2000);
    if (id.startsWith("abs-")) return CamCutFamily(300, 0.012, 0.75, 0.5, 150);
    return switch id {
      case "mild-steel" | "machined-steel" | "painted" | "black-oxide" | "bearing-steel" | "spring-steel" | "cast-iron":
        CamCutFamily(90, 0.004, 0.25, 0.4, 2000);
      case "brass" | "bronze" | "copper": CamCutFamily(150, 0.005, 0.4, 0.45, 900);
      case "delrin-pom" | "hdpe" | "uhmw-pe" | "pp" | "ptfe" | "pa12-nylon" | "plastic" | "acrylic" | "polycarbonate"
        | "polyurethane" | "pla" | "petg": CamCutFamily(300, 0.012, 0.75, 0.5, 150);
      case "mdf" | "plywood-birch" | "tooling-coated-board" | "tooling-eps" | "eps" | "xps":
        CamCutFamily(450, 0.02, 1.0, 0.6, 40);
      case "carbon-fiber" | "grp" | "fr4-pcb" | "compact-laminate" | "phenolic": CamCutFamily(150, 0.006, 0.25, 0.4,
        400);
      default: null;
    };
  }
}
