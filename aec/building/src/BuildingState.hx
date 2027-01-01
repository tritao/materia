package materia.building;

import materia.arch.Plan;
import materia.arch.ServiceReview;
import materia.arch.ServiceReview.ServiceClash;
import materia.building.BuildingRules.BuildingRuleResult;
import materia.building.BuildingRules.BuildingRuleStatus;
import materia.building.BuildingSteel.BuildingSteelFinding;
import materia.building.KitLockfile.KitBlueprintPin;
import materia.building.KitLockfile.KitLockReport;
import materia.supply.SupplyAccounting.QuantityAccount;
import std.Exception;
import std.Observable;
import std.document.Document;
import std.fs.Files;
import std.fs.Path;

/**
 * Headless, WASM-safe live AEC delivery, compliance, accounting, wall-linings, ADR-006 kit lockfile,
 * and multi-building site review state.
 */
class BuildingState implements Observable {
  public private(set) var revision:Int = 0;
  public private(set) var buildingLabel:String = "";
  public private(set) var sourcePath:Null<String> = null;

  // House check (clashes, steel audit, Portuguese rules, cost)
  public private(set) var houseCheck:Null<BuildingCheck> = null;
  public private(set) var houseCheckError:Null<String> = null;
  public private(set) var serviceClashes:Array<ServiceClash> = [];
  public private(set) var clashCount:Int = 0;
  public private(set) var steelFindings:Array<BuildingSteelFinding> = [];
  public private(set) var steelErrorCount:Int = 0;
  public private(set) var steelWarningCount:Int = 0;
  public private(set) var steelSummary:String = "";
  public private(set) var rulesTotal:Int = 0;
  public private(set) var rulesPassed:Int = 0;
  public private(set) var rulesFailed:Int = 0;
  public private(set) var rulesReview:Int = 0;
  public private(set) var ruleResults:Array<BuildingRuleResult> = [];
  public private(set) var housingCost:Null<HousingCost> = null;
  public private(set) var buildingBudget:Null<BuildingBudget> = null;
  public private(set) var teamHouseCost:Null<Float> = null;
  public private(set) var hiredHouseCost:Null<Float> = null;
  public private(set) var costError:Null<String> = null;

  // Quantity accounting
  public private(set) var accounting:Null<QuantityAccount> = null;
  public private(set) var accountedCount:Int = 0;
  public private(set) var unresolvedCount:Int = 0;
  public private(set) var accountingError:Null<String> = null;

  // Wall-linings budget
  public private(set) var wallLiningBudget:Null<WallLiningBudget> = null;
  public private(set) var wallLiningError:Null<String> = null;

  // ADR-006 KitLockfile
  public private(set) var kitPins:Array<KitBlueprintPin> = [];
  public private(set) var kitPinCount:Int = 0;
  public private(set) var lockfilePath:Null<String> = null;
  public private(set) var lockfileSource:Null<String> = null;
  public private(set) var kitLockReport:Null<KitLockReport> = null;
  public private(set) var kitLockError:Null<String> = null;

  // Multi-building Site review
  public private(set) var siteDocument:Null<SiteDocument> = null;
  public private(set) var siteCheck:Null<SiteCheck> = null;
  public private(set) var siteBudget:Null<SiteBudget> = null;
  public private(set) var siteBudgetError:Null<String> = null;
  public private(set) var siteError:Null<String> = null;

  public var hasBuildingReport:Bool {
    get return houseCheck != null || houseCheckError != null || kitPinCount > 0;
  }

  public var hasSiteReport:Bool {
    get return siteCheck != null || siteError != null;
  }

  public var problemCount:Int {
    get {
      final sc = siteCheck;
      if (sc != null) return sc.problems.length;
      final hc = houseCheck;
      return hc?.problems?.length ?? 0;
    }
  }

  public var kitLockClean:Bool {
    get {
      final report = kitLockReport;
      return report != null && report.clean;
    }
  }

  public var wallLiningWastePercent:Float {
    get {
      final budget = wallLiningBudget;
      if (budget == null || budget.totalNetAreaM2 <= 0) return 0.0;
      return Math.fround(Math.max(0.0, budget.totalOrderedAreaM2 - budget.totalNetAreaM2)
        / budget.totalNetAreaM2 * 10000.0) / 100.0;
    }
  }

  /** The framing, codes and cabinetry that the checks are made with. Set before refreshing. */
  public var domains:BuildingDomains;

  public function new(?domains:BuildingDomains) {
    this.domains = domains ?? BuildingDomains();
  }

  public function reset():Void {
    buildingLabel = "";
    sourcePath = null;
    houseCheck = null;
    houseCheckError = null;
    serviceClashes = [];
    clashCount = 0;
    steelFindings = [];
    steelErrorCount = 0;
    steelWarningCount = 0;
    steelSummary = "";
    rulesTotal = 0;
    rulesPassed = 0;
    rulesFailed = 0;
    rulesReview = 0;
    ruleResults = [];
    housingCost = null;
    buildingBudget = null;
    teamHouseCost = null;
    hiredHouseCost = null;
    costError = null;
    accounting = null;
    accountedCount = 0;
    unresolvedCount = 0;
    accountingError = null;
    wallLiningBudget = null;
    wallLiningError = null;
    kitPins = [];
    kitPinCount = 0;
    lockfilePath = null;
    lockfileSource = null;
    kitLockReport = null;
    kitLockError = null;
    siteDocument = null;
    siteCheck = null;
    siteBudget = null;
    siteBudgetError = null;
    siteError = null;
    revision++;
  }

  /**
   * Refresh live delivery diagnostics from an open building `Plan`, optionally auto-detecting
   * a sibling `materia.lock.hxon` beside `documentPath`.
   */
  public function refreshFromPlan(plan:Plan, ?documentPath:String, ?before:Plan):Void {
    var detectedLockPath:Null<String> = lockfilePath;
    var detectedLockSource:Null<String> = lockfileSource;
    if (documentPath != null && documentPath.trim() != "") {
      final sibling = siblingLockfilePath(documentPath);
      if (Files.metadata(sibling).isOk()) {
        if (Files.readText(sibling) is Ok(content)) {
          detectedLockPath = sibling;
          detectedLockSource = content;
        }
      }
    }
    refreshPlan(plan, detectedLockSource, detectedLockPath, before, documentPath);
  }

  /** Refresh all building-level AEC delivery checks from `plan`. */
  public function refreshPlan(plan:Plan, ?explicitLockSource:String, ?explicitLockPath:String, ?before:Plan,
      ?documentPath:String):Void {
    siteDocument = null;
    siteCheck = null;
    siteBudget = null;
    siteBudgetError = null;
    siteError = null;
    buildingLabel = plan.label;
    sourcePath = documentPath;

    // 1. Live BuildingCheck (clashes, steel audit, Portuguese rules, team/hired cost)
    houseCheck = null;
    houseCheckError = null;
    try {
      switch BuildingCheck.read(plan, before, domains) {
        case Ok(check): houseCheck = check;
        case Err(reason): houseCheckError = reason;
      }
    } catch (e:Exception) {
      houseCheckError = e.message;
    }

    serviceClashes = switch ServiceReview.clashes(plan, plan.framing ?? domains.framing, plan.mep ?? domains.mep) {
      case Ok(found): found;
      case Err(_): [];
    };
    clashCount = serviceClashes.length;

    steelFindings = [];
    steelErrorCount = 0;
    steelWarningCount = 0;
    steelSummary = "";
    final steel = domains.steel;
    if (steel != null) {
      try {
        final audit = steel.audit(plan.building);
        steelFindings = audit.findings.filter(f -> f.severity == "error" || f.severity == "warning"
          || f.severity == "review");
        steelErrorCount = audit.errors;
        steelWarningCount = audit.findings.count(f -> f.severity == "warning");
        steelSummary = audit.summary;
      } catch (e:Exception) {
        steelSummary = e.message;
      }
    }

    ruleResults = [];
    rulesTotal = 0;
    rulesPassed = 0;
    rulesFailed = 0;
    rulesReview = 0;
    for (set in domains.rules) {
      if (set.evaluate(plan) is Ok(results)) {
        ruleResults = ruleResults.concat(results);
        rulesTotal += results.length;
        for (r in results) {
          switch r.status {
            case BuildingRuleStatus.Pass: rulesPassed++;
            case BuildingRuleStatus.Fail: rulesFailed++;
            case BuildingRuleStatus.Review: rulesReview++;
          }
        }
      }
    }

    housingCost = null;
    buildingBudget = null;
    teamHouseCost = null;
    hiredHouseCost = null;
    costError = null;
    accounting = null;
    accountedCount = 0;
    unresolvedCount = 0;
    accountingError = null;

    // 2. Unified BuildingBudget, rate-sheet comparison & quantity accounting
    wallLiningBudget = null;
    wallLiningError = null;
    try {
      switch BuildingBudget.compute(plan, domains:) {
        case Err(reason):
          costError = reason;
          accountingError = reason;
        case Ok(budget):
          buildingBudget = budget;
          wallLiningBudget = budget.wallLining;
          final rateSheet = budget.rateSheet;
          if (rateSheet != null) {
            housingCost = rateSheet;
            teamHouseCost = rateSheet.get("self_house");
            hiredHouseCost = rateSheet.get("hired_house");
            final accounted = domains.steel?.accounting(plan, rateSheet, "self", "")
              ?? Err("No structural steel to account for");
            switch accounted {
              case Ok(account):
                accounting = account;
                accountedCount = account.items.length;
                unresolvedCount = account.unresolved().length;
              case Err(_):
                accounting = budget.account;
                accountedCount = budget.account.items.length;
                unresolvedCount = budget.account.unresolved().length;
            }
          } else {
            accounting = budget.account;
            accountedCount = budget.account.items.length;
            unresolvedCount = budget.account.unresolved().length;
          }
      }
    } catch (e:Exception) {
      costError = e.message;
      accountingError = e.message;
    }

    // 3. Wall-Linings Budget (already computed inside BuildingBudget when wallFinishes are populated)
    if (wallLiningBudget == null) {
      try {
        switch WallLiningBudget.compute(plan) {
          case Ok(budget): wallLiningBudget = budget;
          case Err(reason): wallLiningError = reason;
        }
      } catch (e:Exception) {
        wallLiningError = e.message;
      }
    }

    // 4. ADR-006 KitLockfile pins & drift verification
    kitPins = [];
    kitPinCount = 0;
    lockfilePath = explicitLockPath;
    lockfileSource = explicitLockSource;
    kitLockReport = null;
    kitLockError = null;
    try {
      switch KitLockfile.pinsFromPlan(plan, domains:) {
        case Err(reason):
          kitLockError = reason;
        case Ok(pins):
          kitPins = pins;
          kitPinCount = pins.length;
          if (explicitLockSource != null) {
            switch KitLockfile.verify(explicitLockSource, pins) {
              case Ok(report): kitLockReport = report;
              case Err(reason): kitLockError = reason;
            }
          }
      }
    } catch (e:Exception) {
      kitLockError = e.message;
    }

    revision++;
  }

  /** Capture a canonical `.lock.hxon` for `plan` and immediately verify it in state. */
  public function captureKitLockfile(plan:Plan):Result<String, String> {
    final captured = switch KitLockfile.capturePlan(plan, domains:) {
      case Ok(text): text;
      case Err(reason):
        kitLockError = reason;
        revision++;
        return Err(reason);
    };
    lockfileSource = captured;
    final pins = switch KitLockfile.pinsFromPlan(plan, domains:) {
      case Ok(list): list;
      case Err(reason):
        kitLockError = reason;
        revision++;
        return Err(reason);
    };
    kitPins = pins;
    kitPinCount = pins.length;
    switch KitLockfile.verify(captured, pins) {
      case Ok(report):
        kitLockReport = report;
        kitLockError = null;
      case Err(reason):
        kitLockReport = null;
        kitLockError = reason;
    }
    revision++;
    return Ok(captured);
  }

  /** Verify `plan` against an explicit `.lock.hxon` string and update lockfile drift state. */
  public function verifyKitLockfile(plan:Plan, lockSource:String, ?lockPath:String):Result<KitLockReport, String> {
    lockfileSource = lockSource;
    if (lockPath != null) lockfilePath = lockPath;
    final pins = switch KitLockfile.pinsFromPlan(plan, domains:) {
      case Ok(list): list;
      case Err(reason):
        kitLockReport = null;
        kitLockError = reason;
        revision++;
        return Err(reason);
    };
    kitPins = pins;
    kitPinCount = pins.length;
    return switch KitLockfile.verify(lockSource, pins) {
      case Ok(report):
        kitLockReport = report;
        kitLockError = null;
        revision++;
        Ok(report);
      case Err(reason):
        kitLockReport = null;
        kitLockError = reason;
        revision++;
        Err(reason);
    };
  }

  /** Load a multi-building `Site` `.hxon` file from disk and populate `SiteCheck` summary state. */
  public function refreshSitePath(sitePath:String):Result<SiteCheck, String> {
    reset();
    sourcePath = sitePath;
    return switch SiteDocument.load(sitePath, domains) {
      case Err(reason):
        siteError = reason;
        revision++;
        Err(reason);
      case Ok(doc):
        installSite(doc);
    };
  }

  /** Load a multi-building `Site` `.hxon` document from source text with a custom file loader. */
  public function refreshSiteText(source:String, loader:(String) -> Result<String, String>,
      sitePath:String = ""):Result<SiteCheck, String> {
    reset();
    sourcePath = sitePath == "" ? null : sitePath;
    return switch SiteDocument.loadText(source, loader, sitePath, domains) {
      case Err(reason):
        siteError = reason;
        revision++;
        Err(reason);
      case Ok(doc):
        installSite(doc);
    };
  }

  /** Populate live site check and combined site budget directly from an already-loaded `SiteDocument`. */
  public function installSiteDocument(doc:SiteDocument, ?documentPath:String):Result<SiteCheck, String> {
    reset();
    sourcePath = documentPath ?? (if (doc.sourcePath == "") null else doc.sourcePath);
    return installSite(doc);
  }

  function installSite(doc:SiteDocument):Result<SiteCheck, String> {
    siteDocument = doc;
    buildingLabel = doc.site.label;
    final check = SiteCheck.forDocument(doc);
    siteCheck = check;
    siteError = null;
    siteBudget = null;
    siteBudgetError = null;
    try {
      switch SiteBudget.compute(doc) {
        case Ok(budget):
          siteBudget = budget;
          siteBudgetError = null;
        case Err(reason):
          siteBudget = null;
          siteBudgetError = reason;
      }
    } catch (e:Exception) {
      siteBudget = null;
      siteBudgetError = e.message;
    }
    revision++;
    return Ok(check);
  }

  /** Human-readable single-line status headline suitable for panel headers or status bars. */
  public function headline():String {
    final sc = siteCheck;
    if (sc != null) {
      final status = sc.problems.length == 0 ? "ok" : '${sc.problems.length} issue(s)';
      return '${sc.site.label} · ${sc.buildingCount} buildings · $status';
    }
    if (siteError != null) return 'Site error: $siteError';
    final hc = houseCheck;
    if (hc != null) return hc.brief(buildingLabel == "" ? "Building" : buildingLabel).split("\n")[0];
    if (houseCheckError != null) return 'House check unavailable: $houseCheckError';
    return "No AEC delivery check loaded";
  }

  /** Detect whether an HXON source file is a multi-building `Site` document. */
  public static function isSiteSource(source:String):Bool {
    return switch Document.parse(source) {
      case Ok(doc): doc.roots.length == 1 && doc.roots[0].kind.toLowerCase() == "site";
      case Err(_): false;
    };
  }

  /** Conventional sibling lockfile path (`materia.lock.hxon`) beside a document path. */
  public static function siblingLockfilePath(filePath:String):String
    return siblingPath(filePath, "materia.lock.hxon");

  /** Resolve a relative path against a sibling directory, helper for site loading. */
  public static function siblingPath(baseFile:String, relative:String):String {
    final parent = Path.of(baseFile).parent();
    return parent?.join(relative)?.toString() ?? relative;
  }
}
