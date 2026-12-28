package camkit;

import materialkit.MaterialLibrary;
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

/** A cutting tool; lengths in millimetres. `type` is `flat`, `ball`, `drill`, `chamfer` or `face_mill`. */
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

  @:processWide("immutable compile-time embedded tool catalog of value records")
  static final catalog = Embed.hxon<CamToolCatalogData>("../tools.hxon");

  public static function all():Array<CamCatalogTool> return [for (block in catalog.tool) block.definition()];

  public static function lookup(id:String):Null<CamCatalogTool>
    return catalog.tool.find(block -> block.header.labels[0] == id)?.definition();

  /** Feeds and speeds for `tool` in the `MaterialLibrary` material that `materialId` resolves to. */
  public static function recommendCut(tool:CamCatalogTool, materialId:String):Result<CamCutRecommendation, String> {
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
      material.machining?.specificCuttingForce ?? family.specificCuttingForce));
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
