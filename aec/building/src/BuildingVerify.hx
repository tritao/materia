package materia.building;

import materia.arch.Plan;
import materia.building.BuildingBudget;
import materia.building.BuildingCheck;
import materia.building.BuildingRules.BuildingRuleStatus;
import materia.building.BuildingWarnings;
import materia.building.SiteBudget;
import materia.building.SiteCheck;
import materia.building.SiteDocument;
import materia.supply.SupplyCatalog;

/** Threshold and pricing options for `BuildingVerify`. */
struct BuildingVerifyOptions {
  /** Optional budget ceiling in EUR including VAT. */
  public final maxCost:Null<Float> = null;
  /** Optional structural steel mass ceiling in kilograms. */
  public final maxSteelKg:Null<Float> = null;
  /** Fail a check that has only warnings. */
  public final strictWarnings:Bool = false;
  /** Optional `SupplyCatalog` for catalog-backed pricing. */
  public final catalog:Null<SupplyCatalog> = null;
}

/** Outcome of one engineering verification check. */
struct BuildingVerifyCheck {
  public final name:String;
  /** `"pass"`, `"warn"`, `"fail"`, or `"skip"` when the document has nothing to check. */
  public final status:String;
  public final summary:String;
  /** What was found, each starting with `error: ` or `warning: `. Errors come first. */
  public final issues:Array<String>;
}

/** Aggregate quantities measured by `BuildingVerify`, summed across all buildings of a site. */
struct BuildingVerifyMetrics {
  public final buildingCount:Int;
  public final floorAreaM2:Float;
  public final steelKg:Float;
  public final millworkSheets:Int;
  public final millworkMepIssues:Int;
  public final rulesPassed:Int;
  public final rulesFailed:Int;
  /**
   * Total in EUR including VAT, or null when it could not be priced. A house is priced by the housing rate sheet
   * with the team assembling its frame, any other building by general rates and the catalog.
   */
  public final estimatedCostEur:Null<Float>;
}

/** Unified pure-data engineering verification report for a building or multi-building site. */
struct BuildingVerifyResult {
  public final passed:Bool;
  /** `"building"` or `"site"`. */
  public final kind:String;
  public final targetId:String;
  public final targetLabel:String;
  public final checks:Array<BuildingVerifyCheck>;
  public final metrics:BuildingVerifyMetrics;
  public final summary:String;
}

/** Collects what one check found. */
private class VerifyFindings {
  public final errors:Array<String> = [];
  public final warnings:Array<String> = [];
  public var summary:String = "";
  /** The document has nothing for this check to look at. */
  public var empty:Bool = false;

  public function new(public final name:String) {}

  public function finish(strict:Bool):BuildingVerifyCheck {
    final failed = errors.length > 0 || (strict && warnings.length > 0);
    final status = if (failed) "fail" else if (warnings.length > 0) "warn" else if (empty) "skip" else "pass";
    final issues = [for (text in errors) 'error: $text'].concat([for (text in warnings) 'warning: $text']);
    return BuildingVerifyCheck(name, status, summary, issues);
  }
}

/** The checks of one building that need no budget, and what they measured. */
private class VerifyBuildingFindings {
  public final architecture = VerifyFindings("architecture");
  public final codes = VerifyFindings("codes_pt");
  public final framing = VerifyFindings("framing");
  public final millwork = VerifyFindings("millwork_mep");
  public final floorAreaM2:Float;
  public final steelKg:Float;
  public final sheets:Int;
  public final mepIssues:Int;
  public final rulesPassed:Int;
  public final rulesFailed:Int;

  public function new(plan:Plan, public final house:BuildingCheck, final rulesTitle:String) {
    floorAreaM2 = plan.building.areaM2();
    steelKg = house.budget?.totalSteelKg ?? 0.0;
    sheets = house.millwork.sheetCount;
    mepIssues = house.millworkIssues.length;
    rulesPassed = house.ruleResults.count(r -> r.status == BuildingRuleStatus.Pass);
    rulesFailed = house.ruleResults.count(r -> r.status == BuildingRuleStatus.Fail);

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

  public function checks():Array<VerifyFindings> return [architecture, codes, framing, millwork];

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
    codes.summary = codes.empty ? 'no $rulesTitle apply'
      : '$rulesPassed of ${house.ruleResults.length} rules met, $rulesFailed broken, $review to decide';

    framing.empty = steelKg == 0.0;
    framing.summary = framing.empty ? "no steel framing"
      : '${steelKg.roundTo(1)} kg steel, ${house.steelAudit?.summary ?? "not audited"}';

    millwork.empty = !house.millwork.hasMillwork();
    millwork.summary = millwork.empty ? "no millwork"
      : '${house.millwork.unitCount} unit(s) on $sheets sheet(s), ${house.millwork.mepErrorCount()} MEP error(s), '
      + '${house.millwork.mepWarningCount()} MEP warning(s)';
  }

  static function describe(w:BuildingWarning):String return '${w.levelLabel} / ${w.elementLabel}: ${w.reason}';
}

/**
 * Pure-data, zero-filesystem engineering verification gate shared by `AecVerificationGate` (CLI `materia verify`
 * and MCP `aec.verify`) and the browser Wasm-GC viewer (`aec/web`).
 *
 * A building gets 5 checks:
 *   1. `architecture` — service clashes, with room, opening and drainage warnings
 *   2. `codes_pt` — Portuguese rules (RGEU, RTIEBT, ITED, DL 163/2006, DR 23/95)
 *   3. `framing` — steel connection audit, and the optional `maxSteelKg` ceiling
 *   4. `millwork_mep` — cabinetry against services and nesting errors
 *   5. `budget` — priced total, and the optional `maxCost` ceiling
 *
 * A site gets 3 checks: `site_urbanism` (`SiteCheck`), `buildings` (checks 1 to 4 of each placed building, and
 * `maxSteelKg` over all of them), and `site_budget` with the `maxCost` ceiling.
 */
class BuildingVerify {
  static inline final TOLERANCE = 1e-6;

  /** Validate an optional numeric ceiling (`maxCost` or `maxSteelKg`). */
  public static function validateCeiling(value:Null<Float>, name:String):Result<Void, String> {
    if (value != null && (!value.isFinite() || value < 0.0))
      return Err('$name must be finite and non-negative');
    return Ok();
  }

  /** Run the 5-check verification gate on a single evaluated building `plan`. */
  public static function verifyPlan(plan:Plan, ?options:BuildingVerifyOptions,
      ?domains:BuildingDomains):Result<BuildingVerifyResult, String> {
    final opts = options ?? BuildingVerifyOptions();
    try validateCeiling(opts.maxCost, "max_cost");
    try validateCeiling(opts.maxSteelKg, "max_steel_kg");

    final found = try inspect(plan, domains ?? BuildingDomains());
    limitSteel(found.framing, found.steelKg, opts.maxSteelKg);

    final budget = VerifyFindings("budget");
    final catalog = opts.catalog;
    final priced = catalog == null ? Ok(found.house.budget) : priceBuilding(plan, catalog, domains);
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
    limitCost(budget, cost, opts.maxCost);

    final metrics = measure([found], 1, cost);
    final building = plan.building;
    return Ok(report("building", {id: building.id, label: building.label}, found.checks().concat([budget]), metrics,
      opts.strictWarnings));
  }

  /** Run the 3-check verification gate on a loaded multi-building `SiteDocument`. */
  public static function verifySiteDocument(doc:SiteDocument,
      ?options:BuildingVerifyOptions):Result<BuildingVerifyResult, String> {
    final opts = options ?? BuildingVerifyOptions();
    try validateCeiling(opts.maxCost, "max_cost");
    try validateCeiling(opts.maxSteelKg, "max_steel_kg");

    final site = doc.site;
    final urbanism = VerifyFindings("site_urbanism");
    final siteCheck = SiteCheck.forDocument(doc);
    for (problem in siteCheck.problems) urbanism.errors.push(problem);
    final coverage = siteCheck.coveragePercent;
    final ratio = siteCheck.floorAreaRatio;
    urbanism.summary = '${siteCheck.totalFootprintM2.roundTo(2)} m² footprint'
      + (coverage == null ? "" : ', ${coverage.roundTo(1)}% coverage')
      + (ratio == null ? "" : ', floor area ratio ${ratio.roundTo(2)}');

    final buildings = VerifyFindings("buildings");
    final found:Array<VerifyBuildingFindings> = [];
    var sound = 0;
    for (placed in site.buildings) {
      final prefix = '${placed.displayLabel()} (#${placed.id})';
      final plan = doc.plans.get(placed.id);
      final inspected = plan == null ? Err("no loaded plan") : inspect(plan, doc.domains);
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
    limitSteel(buildings, steelKg, opts.maxSteelKg);

    final budget = VerifyFindings("site_budget");
    var cost:Null<Float> = null;
    switch priceSite(doc, opts.catalog) {
      case Ok(total):
        cost = total.totalSelfEur;
        budget.summary = '€${total.totalSelfEur.roundTo(2)} inc. VAT for ${total.buildings.length} building(s)';
        warnUnpriced(budget, total.account.unresolved().length);
      case Err(reason): budget.errors.push(reason);
    }
    limitCost(budget, cost, opts.maxCost);

    final metrics = measure(found, site.buildings.length, cost);
    return Ok(report("site", {id: site.id, label: site.label}, [urbanism, buildings, budget], metrics,
      opts.strictWarnings));
  }

  /** Human-readable gate summary matching CLI `materia verify --human`. */
  public static function formatHuman(result:BuildingVerifyResult):String {
    final m = result.metrics;
    final cost = m.estimatedCostEur;
    final lines =
      ['${result.passed ? "PASS" : "FAIL"} ${result.targetLabel} (#${result.targetId}) ${result.summary}'];
    for (i => check in result.checks)
      lines.push('  ${i + 1}. [${check.status.toUpperCase()}] ${check.name}: ${check.summary}');
    lines.push('  metrics: ${m.buildingCount} building(s), ${m.floorAreaM2} m², ${m.steelKg} kg steel, '
      + '${m.millworkSheets} millwork sheet(s), ${m.millworkMepIssues} millwork MEP issue(s), '
      + '${m.rulesPassed} rules met, ${m.rulesFailed} broken, ${cost == null ? "not priced" : '€$cost inc. VAT'}');
    for (check in result.checks) {
      for (issue in check.issues) lines.push('  ${check.name}: $issue');
    }
    return lines.join("\n");
  }

  static function inspect(plan:Plan, domains:BuildingDomains):Result<VerifyBuildingFindings, String> {
    try {
      return Ok(VerifyBuildingFindings(plan, try BuildingCheck.read(plan, domains:),
        domains.rulesTitle()));
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  static function priceBuilding(plan:Plan, catalog:SupplyCatalog,
      domains:Null<BuildingDomains>):Result<Null<BuildingBudget>, String> {
    try {
      return Ok(try BuildingBudget.compute(plan, null, catalog, domains:));
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  static function priceSite(doc:SiteDocument, catalog:Null<SupplyCatalog>):Result<SiteBudget, String> {
    try {
      return SiteBudget.compute(doc, catalog == null ? null : {catalog: catalog});
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  static function limitSteel(check:VerifyFindings, steelKg:Float, ceiling:Null<Float>):Void {
    if (ceiling != null && steelKg > ceiling + TOLERANCE)
      check.errors.push('Steel mass (${steelKg.roundTo(3)} kg) exceeds max_steel_kg ($ceiling kg)');
  }

  /** A ceiling on a cost that is not known fails: `check` then already holds the reason. */
  static function limitCost(check:VerifyFindings, cost:Null<Float>, ceiling:Null<Float>):Void {
    if (cost == null) check.summary = "not priced";
    else if (ceiling != null && cost > ceiling + TOLERANCE)
      check.errors.push('Estimated cost (€${cost.roundTo(2)}) exceeds max_cost (€$ceiling)');
  }

  static function warnUnpriced(check:VerifyFindings, count:Int):Void {
    if (count > 0) check.warnings.push('$count quantities have no resolved supply, so the total may be too low');
  }

  static function measure(found:Array<VerifyBuildingFindings>, buildingCount:Int,
      cost:Null<Float>):BuildingVerifyMetrics
    return BuildingVerifyMetrics(buildingCount,
      found.fold(0.0, (sum, entry) -> sum + entry.floorAreaM2).roundTo(3),
      found.fold(0.0, (sum, entry) -> sum + entry.steelKg).roundTo(3),
      found.fold(0, (sum, entry) -> sum + entry.sheets),
      found.fold(0, (sum, entry) -> sum + entry.mepIssues),
      found.fold(0, (sum, entry) -> sum + entry.rulesPassed),
      found.fold(0, (sum, entry) -> sum + entry.rulesFailed), cost?.roundTo(2));

  static function report(kind:String, target:{id:String, label:String}, findings:Array<VerifyFindings>,
      metrics:BuildingVerifyMetrics, strict:Bool):BuildingVerifyResult {
    final checks = [for (entry in findings) entry.finish(strict)];
    final failed = checks.count(check -> check.status == "fail");
    final errors = findings.fold(0, (sum, entry) -> sum + entry.errors.length);
    final warnings = findings.fold(0, (sum, entry) -> sum + entry.warnings.length);
    final summary = '$kind: ${checks.length - failed}/${checks.length} checks, $errors errors, $warnings warnings';
    return BuildingVerifyResult(failed == 0, kind, target.id, target.label, checks, metrics, summary);
  }
}
