package materia.building.commands;

import materia.building.delivery.AecBuildingDefaults;
import materia.building.BuildingState;
import materia.building.BuildingVerify;
import materia.building.BuildingVerify.BuildingVerifyOptions;
import materia.building.BuildingVerify.BuildingVerifyResult;
import haxeon.mcp.CommandError;
import materia.project.HxonInput;

/** Parameters for `aec.verify` (`materia verify` on a building or a site). Provide either `path` or `source`. */
@:wire struct AecVerifyRequest {
  /** Path to a building `.hxon` file (or variant), or to a `Site` `.hxon` file. */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building or `Site` `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve imports and placed buildings when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
  /** Optional path to a `SupplyCatalog` `.hxon` file for catalog-backed pricing. */
  @:minLength(1) public final catalog_path:Null<String> = null;
  /** Optional budget ceiling in EUR including VAT. */
  public final max_cost:Null<Float> = null;
  /** Optional structural steel mass ceiling in kilograms. */
  public final max_steel_kg:Null<Float> = null;
  /** Fail a check that has only warnings. */
  public final strict_warnings:Bool = false;
}

/** Outcome of one check of the gate. */
@:wire struct AecVerifyCheck {
  public final name:String;
  /** `"pass"`, `"warn"`, `"fail"`, or `"skip"` when the document has nothing to check. */
  public final status:String;
  public final summary:String;
  /** What was found, each starting with `error: ` or `warning: `. Errors come first. */
  public final issues:Array<String>;
}

/** Quantities the gate measured, added up over the buildings of a site. */
@:wire struct AecVerifyMetrics {
  public final building_count:Int;
  public final floor_area_m2:Float;
  public final steel_kg:Float;
  public final millwork_sheets:Int;
  public final millwork_mep_issues:Int;
  public final rules_passed:Int;
  public final rules_failed:Int;
  /**
   * Total in EUR including VAT, or null when it could not be priced. A house is priced by the housing rate sheet
   * with the team assembling its frame, any other building by general rates and the catalog.
   */
  public final estimated_cost_eur:Null<Float>;
}

/** Unified engineering verification report returned by `aec.verify`. */
@:wire struct AecVerifyResult {
  public final passed:Bool;
  /** `"building"` or `"site"`. */
  public final kind:String;
  public final target_id:String;
  public final target_label:String;
  public final checks:Array<AecVerifyCheck>;
  public final metrics:AecVerifyMetrics;
  public final summary:String;
}

/**
 * Headless engineering verification gate for AEC documents, the counterpart of `project.verify` for buildings and
 * sites. Thin RPC adapter over the shared pure-data `materia.building.BuildingVerify` core.
 */
class AecVerificationGate {
  public static function verify(request:AecVerifyRequest):Result<AecVerifyResult, CommandError> {
    try BuildingVerify.validateCeiling(request.max_cost, "max_cost")
      .mapErr(msg -> CommandError("invalid_budget", msg));
    try BuildingVerify.validateCeiling(request.max_steel_kg, "max_steel_kg")
      .mapErr(msg -> CommandError("invalid_budget", msg));
    final site = try isSite(request);
    final catalog = try AecDocumentLoader.catalog(request.catalog_path);
    final options = BuildingVerifyOptions(request.max_cost, request.max_steel_kg, request.strict_warnings, catalog);
    final core = if (site) {
      final doc = try AecDocumentLoader.site(request.path, request.source, request.source_path);
      try BuildingVerify.verifySiteDocument(doc, options).mapErr(msg -> CommandError("check_failed", msg));
    } else {
      final plan = try AecDocumentLoader.plan(request.path, request.source, request.source_path);
      try BuildingVerify.verifyPlan(plan, options,
        AecBuildingDefaults.domains()).mapErr(msg -> CommandError("check_failed", msg));
    };
    return Ok(toWireResult(core));
  }

  /** Human-readable gate summary for `--human` CLI output. */
  public static function formatHuman(result:AecVerifyResult):String {
    final checks = [for (c in result.checks) materia.building.BuildingVerify.BuildingVerifyCheck(c.name, c.status,
      c.summary, c.issues)];
    final m = result.metrics;
    final metrics = materia.building.BuildingVerify.BuildingVerifyMetrics(m.building_count, m.floor_area_m2, m.steel_kg,
      m.millwork_sheets, m.millwork_mep_issues, m.rules_passed, m.rules_failed, m.estimated_cost_eur);
    return BuildingVerify.formatHuman(BuildingVerifyResult(result.passed, result.kind, result.target_id,
      result.target_label, checks, metrics, result.summary));
  }

  static function toWireResult(result:BuildingVerifyResult):AecVerifyResult {
    final checks = [for (c in result.checks) AecVerifyCheck(c.name, c.status, c.summary, c.issues)];
    final m = result.metrics;
    final metrics = AecVerifyMetrics(m.buildingCount, m.floorAreaM2, m.steelKg, m.millworkSheets,
      m.millworkMepIssues, m.rulesPassed, m.rulesFailed, m.estimatedCostEur);
    return AecVerifyResult(result.passed, result.kind, result.targetId, result.targetLabel, checks, metrics,
      result.summary);
  }

  static function isSite(request:AecVerifyRequest):Result<Bool, CommandError> {
    final choice = try HxonInput.choose(request.path, request.source).mapErr(AecDocumentLoader.inputError);
    return switch choice {
      case FromPath(path):
        if (isSitePath(path)) return Ok(true);
        final text = try AecDocumentLoader.readFile(HxonInput.absolutePath(path))
          .mapErr(msg -> CommandError("load_failed", msg));
        Ok(BuildingState.isSiteSource(text));
      case FromSource(text):
        Ok(isSitePath(request.source_path ?? "") || BuildingState.isSiteSource(text));
    };
  }

  static function isSitePath(path:String):Bool return path.toLowerCase().endsWith(".site.hxon");
}
