package aec.web;

import aec.web.AecBuildingCatalog.AecBuildingPreset;
import materia.arch.Plan;
import materia.building.BuildingState;
import materia.building.SiteDocument;
import materia.building.delivery.AecBuildingDefaults;
import materia.framing.authoring.FramingPipeline;

/**
 * Resolves the HXON text, virtual path, and parsed document an op works on.
 */
internal class AecWebSource {
  static final CUSTOM_PATH = "aec/framing/examples/custom.hxon";

  /** Virtual path used for import resolution: the preset's own path, or a custom example path. */
  public static function pathOf(preset:Null<AecBuildingPreset>):String return preset?.sourcePath ?? CUSTOM_PATH;

  /** Whether the input is a multi-building `Site` document rather than one building. */
  public static function isSite(sourcePath:String, source:String):Bool {
    return sourcePath.toLowerCase().endsWith(".site.hxon") || BuildingState.isSiteSource(source);
  }

  /** Live-edited `source` when present, else the preset's embedded source, else null. */
  public static function effective(preset:Null<AecBuildingPreset>, source:Null<String>):Null<String> {
    if (source != null && source != "") return source;
    if (preset != null) return preset.source;
    return null;
  }

  /** Load one building with the embedded kit imports. */
  public static function loadPlan(source:String, sourcePath:String):Result<Plan, String> {
    return FramingPipeline.loadWithImports(source, AecBuildingCatalog.importResolver(), sourcePath,
      AecBuildingDefaults.extensions())
      .mapErr(e -> 'HXON parse/validation failed: $e');
  }

  /** Load one `.site.hxon` document with the embedded buildings and kits. */
  public static function loadSite(source:String, sourcePath:String):Result<SiteDocument, String> {
    return SiteDocument.loadText(source, AecBuildingCatalog.fileLoader(), sourcePath, AecBuildingDefaults.domains())
      .mapErr(e -> 'Site parse/validation failed: $e');
  }
}
