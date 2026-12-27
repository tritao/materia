package buildingkit.commands;

import archkit.Plan;
import buildingkit.AecDeliveryState;
import buildingkit.BuildingBudget;
import buildingkit.BuildingWarnings;
import buildingkit.HouseCheck;
import buildingkit.SiteBudget;
import buildingkit.SiteCheck;
import buildingkit.SiteDocument;
import codes.pt.Rule.RuleStatus;
import haxeon.mcp.CommandError;
import materia.project.HxonInput;
import supplykit.SupplyCatalog;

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

/** Collects what one check found. */
private class CheckFindings {
  public final errors:Array<String> = [];
  public final warnings:Array<String> = [];
  public var summary:String = "";
  /** The document has nothing for this check to look at. */
  public var empty:Bool = false;

  public function new(public final name:String) {}

  public function finish(strict:Bool):AecVerifyCheck {
    final failed = errors.length > 0 || (strict && warnings.length > 0);
    final status = if (failed) "fail" else if (warnings.length > 0) "warn" else if (empty) "skip" else "pass";
    final issues = [for (text in errors) 'error: $text'].concat([for (text in warnings) 'warning: $text']);
    return AecVerifyCheck(name, status, summary, issues);
  }
}

/** The checks of one building that need no budget, and what they measured. */
private class BuildingFindings {
  public final architecture = CheckFindings("architecture");
  public final codes = CheckFindings("codes_pt");
  public final framing = CheckFindings("framing");
  public final millwork = CheckFindings("millwork_mep");
  public final floorAreaM2:Float;
  public final steelKg:Float;
  public final sheets:Int;
  public final mepIssues:Int;
  public final rulesPassed:Int;
  public final rulesFailed:Int;

  public function new(plan:Plan, public final house:HouseCheck) {
    floorAreaM2 = plan.building.areaM2();
    steelKg = house.budget?.totalSteelKg ?? 0.0;
    sheets = house.millwork.sheetCount();
    mepIssues = house.millworkIssues.length;
    rulesPassed = house.ruleResults.count(r -> r.status == RuleStatus.Pass);
    rulesFailed = house.ruleResults.count(r -> r.status == RuleStatus.Fail);

    for (finding in house.findings) {
      final check = switch finding.section {
        case Clashes: architecture;
        case Millwork: millwork;
        case Steel: framing;
        case Rules: codes;
      };
      (finding.blocking ? check.errors : check.warnings).push(finding.message);
    }
    addWarnings(plan);
    summarise(plan);
  }

  public function checks():Array<CheckFindings> return [architecture, codes, framing, millwork];

  function addWarnings(plan:Plan):Void {
    for (w in BuildingWarnings.planWarnings(plan).concat(BuildingWarnings.drainageWarnings(plan.building)))
      architecture.warnings.push(describe(w));

    final audit = house.steelAudit;
    if (audit != null) {
      final issues = audit.findings.filter(f -> f.severity != "info");
      for (w in BuildingWarnings.framingWarnings(plan.building, audit)) {
        // The audit's errors are already problems of the house check.
        final isError = switch w.target {
          case FramingIssue(index): issues[index].severity == "error";
          default: false;
        };
        if (!isError) framing.warnings.push(describe(w));
      }
    }

    final nestingError = house.millwork.nestingError;
    if (nestingError != null) millwork.warnings.push('Panels do not nest on sheet stock: $nestingError');
  }

  function summarise(plan:Plan):Void {
    final storeys = plan.building.storeys;
    final rooms = storeys.fold(0, (sum, level) -> sum + level.spaces.length + level.polygons.length);
    architecture.summary = '${storeys.length} storey(s), $rooms room(s), ${floorAreaM2.roundTo(2)} m², '
      + '${architecture.errors.length} clash(es)';

    final review = house.ruleResults.length - rulesPassed - rulesFailed;
    codes.empty = house.ruleResults.length == 0;
    codes.summary = codes.empty ? "no Portuguese rules apply"
      : '$rulesPassed of ${house.ruleResults.length} rules met, $rulesFailed broken, $review to decide';

    framing.empty = steelKg == 0.0;
    framing.summary = framing.empty ? "no steel framing"
      : '${steelKg.roundTo(1)} kg steel, ${house.steelAudit?.summary() ?? "not audited"}';

    millwork.empty = !house.millwork.hasMillwork();
    millwork.summary = millwork.empty ? "no millwork"
      : '${house.millwork.units.length} unit(s) on $sheets sheet(s), ${house.millwork.mepErrorCount()} MEP error(s), '
      + '${house.millwork.mepWarningCount()} MEP warning(s)';
  }

  static function describe(w:BuildingWarning):String return '${w.levelLabel} / ${w.elementLabel}: ${w.reason}';
}

/**
 * Headless engineering verification gate for AEC documents, the counterpart of `project.verify` for buildings and
 * sites. Pure data, so it also runs in Wasm.
 *
 * A building gets 5 checks:
 *   1. `architecture` — service clashes, with room, opening and drainage warnings
 *   2. `codes_pt` — Portuguese rules (RGEU, RTIEBT, ITED, DL 163/2006, DR 23/95)
 *   3. `framing` — steel connection audit, and the optional `max_steel_kg` ceiling
 *   4. `millwork_mep` — cabinetry against services
 *   5. `budget` — priced total, and the optional `max_cost` ceiling
 *
 * A site gets 3: `site_urbanism` (`SiteCheck`), `buildings` (checks 1 to 4 of each placed building, and
 * `max_steel_kg` over all of them), and `site_budget` with the `max_cost` ceiling.
 */
class AecVerificationGate {
  static inline final TOLERANCE = 1e-6;

  public static function verify(request:AecVerifyRequest):Result<AecVerifyResult, CommandError> {
    try validateCeiling(request.max_cost, "max_cost");
    try validateCeiling(request.max_steel_kg, "max_steel_kg");
    final site = try isSite(request);
    final catalog = try AecDocumentLoader.catalog(request.catalog_path);
    return site ? verifySite(request, catalog) : verifyBuilding(request, catalog);
  }

  /** Human-readable gate summary for `--human` CLI output. */
  public static function formatHuman(result:AecVerifyResult):String {
    final m = result.metrics;
    final cost = m.estimated_cost_eur;
    final lines =
      ['${result.passed ? "PASS" : "FAIL"} ${result.target_label} (#${result.target_id}) ${result.summary}'];
    for (i => check in result.checks)
      lines.push('  ${i + 1}. [${check.status.toUpperCase()}] ${check.name}: ${check.summary}');
    lines.push('  metrics: ${m.building_count} building(s), ${m.floor_area_m2} m², ${m.steel_kg} kg steel, '
      + '${m.millwork_sheets} millwork sheet(s), ${m.millwork_mep_issues} millwork MEP issue(s), '
      + '${m.rules_passed} rules met, ${m.rules_failed} broken, ${cost == null ? "not priced" : '€$cost inc. VAT'}');
    for (check in result.checks) {
      for (issue in check.issues) lines.push('  ${check.name}: $issue');
    }
    return lines.join("\n");
  }

  static function validateCeiling(value:Null<Float>, name:String):Result<Void, CommandError> {
    if (value != null && (!value.isFinite() || value < 0.0))
      return Err(CommandError("invalid_budget", '$name must be finite and non-negative'));
    return Ok();
  }

  static function isSite(request:AecVerifyRequest):Result<Bool, CommandError> {
    final choice = try HxonInput.choose(request.path, request.source).mapErr(AecDocumentLoader.inputError);
    return switch choice {
      case FromPath(path):
        if (isSitePath(path)) return Ok(true);
        final text = try AecDocumentLoader.readFile(HxonInput.absolutePath(path))
          .mapErr(msg -> CommandError("load_failed", msg));
        Ok(AecDeliveryState.isSiteSource(text));
      case FromSource(text):
        Ok(isSitePath(request.source_path ?? "") || AecDeliveryState.isSiteSource(text));
    };
  }

  static function isSitePath(path:String):Bool return path.toLowerCase().endsWith(".site.hxon");

  // ---- Building ----

  static function verifyBuilding(request:AecVerifyRequest,
      catalog:Null<SupplyCatalog>):Result<AecVerifyResult, CommandError> {
    final plan = try AecDocumentLoader.plan(request.path, request.source, request.source_path);
    final found = try inspect(plan).mapErr(msg -> CommandError("check_failed", msg));
    limitSteel(found.framing, found.steelKg, request.max_steel_kg);

    final budget = CheckFindings("budget");
    final priced = catalog == null ? Ok(found.house.budget) : priceBuilding(plan, catalog);
    var cost:Null<Float> = null;
    switch priced {
      case Ok(total) if (total != null):
        // The same total as `SiteBudget` counts for the building, so a house costs the same alone and on a site.
        final team = total.teamTotalIncVat();
        cost = team;
        final area = found.floorAreaM2;
        final perArea = area > 0.0 ? ', €${(team / area).roundTo(2)}/m²' : "";
        final basis = total.rateSheet == null ? "general rates"
          : 'housing rate sheet, €${total.hiredTotalIncVat().roundTo(2)} with a hired crew';
        budget.summary = '€${team.roundTo(2)} inc. VAT$perArea ($basis)';
        warnUnpriced(budget, total.account.unresolved().length);
      case Ok(_): budget.errors.push("The building has no budget");
      case Err(reason): budget.errors.push(reason);
    }
    limitCost(budget, cost, request.max_cost);

    final metrics = measure([found], 1, cost);
    final building = plan.building;
    return Ok(report("building", {id: building.id, label: building.label}, found.checks().concat([budget]), metrics,
      request.strict_warnings));
  }

  static function inspect(plan:Plan):Result<BuildingFindings, String> {
    try {
      return Ok(BuildingFindings(plan, try HouseCheck.read(plan)));
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  static function priceBuilding(plan:Plan, catalog:SupplyCatalog):Result<Null<BuildingBudget>, String> {
    try {
      return Ok(try BuildingBudget.compute(plan, null, catalog));
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  // ---- Site ----

  static function verifySite(request:AecVerifyRequest,
      catalog:Null<SupplyCatalog>):Result<AecVerifyResult, CommandError> {
    final doc = try AecDocumentLoader.site(request.path, request.source, request.source_path);
    final site = doc.site;

    final urbanism = CheckFindings("site_urbanism");
    final siteCheck = SiteCheck.forDocument(doc);
    for (problem in siteCheck.problems) urbanism.errors.push(problem);
    final coverage = siteCheck.coveragePercent;
    final ratio = siteCheck.floorAreaRatio;
    urbanism.summary = '${siteCheck.totalFootprintM2.roundTo(2)} m² footprint'
      + (coverage == null ? "" : ', ${coverage.roundTo(1)}% coverage')
      + (ratio == null ? "" : ', floor area ratio ${ratio.roundTo(2)}');

    final buildings = CheckFindings("buildings");
    final found:Array<BuildingFindings> = [];
    var sound = 0;
    for (placed in site.buildings) {
      final prefix = '${placed.displayLabel()} (#${placed.id})';
      final plan = doc.plans.get(placed.id);
      final inspected = plan == null ? Err("no loaded plan") : inspect(plan);
      switch inspected {
        case Err(reason): buildings.errors.push('$prefix: $reason');
        case Ok(entry):
          found.push(entry);
          if (entry.checks().all(check -> check.errors.length == 0)) sound++;
          for (check in entry.checks()) {
            for (text in check.errors) buildings.errors.push('$prefix ${check.name}: $text');
            for (text in check.warnings) buildings.warnings.push('$prefix ${check.name}: $text');
          }
      }
    }
    final steelKg = found.fold(0.0, (sum, entry) -> sum + entry.steelKg);
    buildings.summary = '$sound of ${site.buildings.length} building(s) without errors, ${steelKg.roundTo(1)} kg steel';
    limitSteel(buildings, steelKg, request.max_steel_kg);

    final budget = CheckFindings("site_budget");
    var cost:Null<Float> = null;
    switch priceSite(doc, catalog) {
      case Ok(total):
        cost = total.totalSelfEur;
        budget.summary = '€${total.totalSelfEur.roundTo(2)} inc. VAT for ${total.buildings.length} building(s)';
        warnUnpriced(budget, total.account.unresolved().length);
      case Err(reason): budget.errors.push(reason);
    }
    limitCost(budget, cost, request.max_cost);

    final metrics = measure(found, site.buildings.length, cost);
    return Ok(report("site", {id: site.id, label: site.label}, [urbanism, buildings, budget], metrics,
      request.strict_warnings));
  }

  static function priceSite(doc:SiteDocument, catalog:Null<SupplyCatalog>):Result<SiteBudget, String> {
    try {
      return SiteBudget.compute(doc, catalog == null ? null : {catalog: catalog});
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  // ---- Shared ----

  static function limitSteel(check:CheckFindings, steelKg:Float, ceiling:Null<Float>):Void {
    if (ceiling != null && steelKg > ceiling + TOLERANCE)
      check.errors.push('Steel mass (${steelKg.roundTo(3)} kg) exceeds max_steel_kg ($ceiling kg)');
  }

  /** A ceiling on a cost that is not known fails: `check` then already holds the reason. */
  static function limitCost(check:CheckFindings, cost:Null<Float>, ceiling:Null<Float>):Void {
    if (cost == null) check.summary = "not priced";
    else if (ceiling != null && cost > ceiling + TOLERANCE)
      check.errors.push('Estimated cost (€${cost.roundTo(2)}) exceeds max_cost (€$ceiling)');
  }

  static function warnUnpriced(check:CheckFindings, count:Int):Void {
    if (count > 0) check.warnings.push('$count quantities have no resolved supply, so the total may be too low');
  }

  static function measure(found:Array<BuildingFindings>, buildingCount:Int, cost:Null<Float>):AecVerifyMetrics
    return AecVerifyMetrics(buildingCount,
      found.fold(0.0, (sum, entry) -> sum + entry.floorAreaM2).roundTo(3),
      found.fold(0.0, (sum, entry) -> sum + entry.steelKg).roundTo(3),
      found.fold(0, (sum, entry) -> sum + entry.sheets),
      found.fold(0, (sum, entry) -> sum + entry.mepIssues),
      found.fold(0, (sum, entry) -> sum + entry.rulesPassed),
      found.fold(0, (sum, entry) -> sum + entry.rulesFailed), cost?.roundTo(2));

  static function report(kind:String, target:{id:String, label:String}, findings:Array<CheckFindings>,
      metrics:AecVerifyMetrics, strict:Bool):AecVerifyResult {
    final checks = [for (entry in findings) entry.finish(strict)];
    final failed = checks.count(check -> check.status == "fail");
    final errors = findings.fold(0, (sum, entry) -> sum + entry.errors.length);
    final warnings = findings.fold(0, (sum, entry) -> sum + entry.warnings.length);
    final summary = '$kind: ${checks.length - failed}/${checks.length} checks, $errors errors, $warnings warnings';
    return AecVerifyResult(failed == 0, kind, target.id, target.label, checks, metrics, summary);
  }
}
