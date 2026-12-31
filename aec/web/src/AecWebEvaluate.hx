package aec.web;

import materia.framing.authoring.FramingAuthoring;
import materia.building.delivery.AecBuildingDefaults;
import aec.web.AecWebJson.errorJson;
import aec.web.AecWebJson.millworkToJson;
import aec.web.AecWebJson.okJson;
import aec.web.AecWebJson.round1;
import aec.web.AecWebJson.round2;
import aec.web.AecWebJson.verifyChecksToJson;
import aec.web.AecWebJson.verifyMetricsToJson;
import aec.web.AecWebJson.verifyResultToJson;
import materia.arch.DrawingSet;
import materia.arch.Plan;
import materia.arch.Sheets;
import materia.building.BuildingBudget;
import materia.cabinetry.BuildingMillwork;
import materia.building.BuildingVerify;
import materia.building.BuildingVerify.BuildingVerifyOptions;
import materia.building.BuildingVerify.BuildingVerifyResult;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.Rule.RuleStatus;
import materia.codes.pt.ServiceRules;
import materia.drawing.SheetSvg;
import materia.framing.ConnectionAudit;
import materia.framing.ManufacturingAudit;
import materia.framing.authoring.FramingPipeline;
import materia.framing.authoring.FramingPipeline.FramingPipelineResult;
import std.document.Document;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Single-building evaluation: framing/MEP pipeline, 3D scene, 2D drawings, PT code checks,
 * budget, millwork, verification, and AST-preserving quick-control edits.
 *
 * Multi-building inputs are routed to `AecWebSite`.
 */
internal class AecWebEvaluate {
  public static function evaluatePreset(presetId:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    if (preset == null) return errorJson('Unknown building preset "$presetId"');
    return evaluateSource(preset.id, preset.source);
  }

  public static function evaluateSource(presetId:String, source:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = AecWebSource.pathOf(preset);
    final category = preset != null ? preset.category : "Custom AEC";

    if (AecWebSource.isSite(sourcePath, source)) {
      return AecWebSite.evaluate(preset, source, sourcePath, category);
    }

    final plan = switch AecWebSource.loadPlan(source, sourcePath) {
      case Ok(p): p;
      case Err(e): return errorJson(e);
    };
    final pipe = switch FramingPipeline.run(plan) {
      case Ok(r): r;
      case Err(e): return errorJson('Framing/MEP pipeline failed: $e');
    };
    final budget = switch BuildingBudget.compute(pipe.plan, domains: AecBuildingDefaults.domains()) {
      case Ok(b): b;
      case Err(e): return errorJson('BuildingBudget failed: $e');
    };

    final building = pipe.plan.building;
    final residential = BuildingBudget.isResidential(building);
    final millwork = BuildingMillwork.analyze(pipe.plan, framing: FramingAuthoring.extension());
    final verifyRes = switch BuildingVerify.verifyPlan(pipe.plan, domains: AecBuildingDefaults.domains()) {
      case Ok(v): v;
      case Err(e): return errorJson('Verification failed: $e');
    };

    // Portuguese compliance rules: full RGEU + Access + RTIEBT + ITED for dwellings,
    // RTIEBT/ITED service checks for non-residential buildings (e.g. Warehouse 500).
    final codeResults = switch (residential ? RuleResult.all(pipe.plan) : ServiceRules.check(pipe.plan)) {
      case Ok(r): r;
      case Err(e): return errorJson('codes-pt evaluation failed: $e');
    };

    // 2D Floor Plans & Roof Plan SVGs rendered directly in Wasm-GC via DrawingSet + SheetSvg.
    final drawingsJson = switch renderDrawings(pipe.plan) {
      case Ok(list): list;
      case Err(e): return errorJson('2D drawing generation failed: $e');
    };

    final scene = AecWebSceneBuilder.build(pipe.plan, pipe.framing, pipe.routes);

    var wallCount = 0;
    var openingCount = 0;
    var roomCount = 0;
    final storeysJson:Array<JsonValue> = [];
    for (s in building.storeys) {
      wallCount += s.walls.length;
      roomCount += s.spaces.length + s.polygons.length;
      for (w in s.walls) openingCount += w.openings.length;
      storeysJson.push(Object(JsonObject.of([
        JsonField("id", Text(s.id)),
        JsonField("label", Text(s.label)),
        JsonField("elevation", Integer(s.elevation)),
        JsonField("height", Integer(s.height)),
        JsonField("clearHeight", Integer(s.clearHeight)),
        JsonField("areaM2", Number(round2(s.areaM2()))),
        JsonField("roomCount", Integer(s.spaces.length + s.polygons.length))
      ])));
    }

    final controls = extractQuickControls(pipe.plan);

    return okJson([
      JsonField("kind", Text("building")),
      JsonField("presetId", Text(preset != null ? preset.id : "custom")),
      JsonField("buildingId", Text(building.id)),
      JsonField("label", Text(building.label)),
      JsonField("category", Text(category)),
      JsonField("isResidential", Bool(residential)),
      JsonField("sourcePath", Text(sourcePath)),
      JsonField("source", Text(source)),
      JsonField("summary", Object(JsonObject.of([
        JsonField("grossAreaM2", Number(round2(building.areaM2()))),
        JsonField("usableAreaM2", Number(round2(pipe.plan.usableAreaM2()))),
        JsonField("storeyCount", Integer(building.storeys.length)),
        JsonField("roomCount", Integer(roomCount)),
        JsonField("wallCount", Integer(wallCount)),
        JsonField("openingCount", Integer(openingCount)),
        JsonField("roofCount", Integer(building.roofs.length)),
        JsonField("stairCount", Integer(building.stairs.length)),
        JsonField("serviceSegmentCount", Integer(pipe.routes.segments.length))
      ]))),
      JsonField("storeys", List(storeysJson)),
      JsonField("quickControls", List(controls)),
      JsonField("scene", scene),
      JsonField("drawings", List(drawingsJson)),
      JsonField("engineering", Object(JsonObject.of([
        JsonField("framing", framingJson(pipe.framing)),
        JsonField("clashes", clashesJson(pipe)),
        JsonField("codesPt", codesJson(codeResults, residential)),
        JsonField("budget", budgetJson(budget)),
        JsonField("millwork", millworkToJson(millwork)),
        JsonField("verification", verifyResultToJson(verifyRes))
      ])))
    ]);
  }

  /**
   * Run unified pure-data engineering verification (`BuildingVerify`) on a single building or
   * multi-building `Site` preset or custom HXON source, with optional cost/mass ceilings and strict warnings.
   */
  public static function verify(presetId:String, source:Null<String>, maxCost:Null<Float> = null,
      maxMass:Null<Float> = null, strictWarnings:Bool = false):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = AecWebSource.pathOf(preset);
    final effectiveSource = AecWebSource.effective(preset, source);
    if (effectiveSource == null) {
      return errorJson('verify requires "source" or a valid "presetId"');
    }
    if (BuildingVerify.validateCeiling(maxCost, "maxCost") is Err(msg)) return errorJson(msg);
    if (BuildingVerify.validateCeiling(maxMass, "maxMass") is Err(msg)) return errorJson(msg);
    final opts = BuildingVerifyOptions(maxCost, maxMass, strictWarnings, null);

    final result:BuildingVerifyResult = if (AecWebSource.isSite(sourcePath, effectiveSource)) {
      switch AecWebSite.verify(effectiveSource, sourcePath, opts) {
        case Ok(v): v;
        case Err(e): return errorJson(e);
      }
    } else {
      final plan = switch AecWebSource.loadPlan(effectiveSource, sourcePath) {
        case Ok(p): p;
        case Err(e): return errorJson(e);
      };
      switch BuildingVerify.verifyPlan(plan, opts, AecBuildingDefaults.domains()) {
        case Ok(v): v;
        case Err(e): return errorJson('Building verification failed: $e');
      }
    };

    return okJson([
      JsonField("passed", Bool(result.passed)),
      JsonField("kind", Text(result.kind)),
      JsonField("targetId", Text(result.targetId)),
      JsonField("targetLabel", Text(result.targetLabel)),
      JsonField("summary", Text(result.summary)),
      JsonField("human", Text(BuildingVerify.formatHuman(result))),
      JsonField("metrics", verifyMetricsToJson(result)),
      JsonField("checks", verifyChecksToJson(result))
    ]);
  }

  /**
   * Apply one AST-preserving field edit to `source` and re-evaluate the building.
   * Preserves formatting, comments, and imports cleanly via `std.document.Document.setField`.
   */
  public static function setControl(presetId:String, source:String, blockId:String, fieldName:String,
      rawValue:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = AecWebSource.pathOf(preset);
    final doc = switch Document.parseWithImports(source, AecBuildingCatalog.importResolver(), sourcePath) {
      case Ok(d): d;
      case Err(problem): return errorJson('Cannot parse HXON: ${problem.describe(source)}');
    };
    final block = doc.byId(blockId);
    if (block == null) return errorJson('Block "#$blockId" not found in document');
    if (block.file != doc.files[0]) {
      return errorJson('Block "#$blockId" is defined in an imported kit; edit the HXON source directly');
    }
    final nextDoc = switch doc.setField(block, fieldName, rawValue.trim()) {
      case Ok(d): d;
      case Err(problem): return errorJson('Failed to edit #$blockId.$fieldName: ${problem.message}');
    };
    final updatedSource = nextDoc.files[0].text;
    return evaluateSource(presetId, updatedSource);
  }

  static function framingJson(framing:materia.framing.ResolvedFraming):JsonValue {
    final mfg = ManufacturingAudit.resolve(framing);
    final connAudit = ConnectionAudit(framing);
    var wallHosts = 0;
    var floorHosts = 0;
    var roofHosts = 0;
    for (h in framing.hosts()) {
      if (h.isWall()) wallHosts++;
      else if (h.isFloor()) floorHosts++;
      else if (h.isRoof()) roofHosts++;
    }

    return Object(JsonObject.of([
      JsonField("totalMembers", Integer(mfg.totalMembers())),
      JsonField("shopMembers", Integer(mfg.members)),
      JsonField("roofMembers", Integer(mfg.roofMembers)),
      JsonField("totalKg", Number(round2(mfg.totalKg()))),
      JsonField("shopKg", Number(round2(mfg.kg))),
      JsonField("roofKg", Number(round2(mfg.roofKg))),
      JsonField("wallHosts", Integer(wallHosts)),
      JsonField("floorHosts", Integer(floorHosts)),
      JsonField("roofHosts", Integer(roofHosts)),
      JsonField("cassetteHosts", Integer(framing.cassettes.length)),
      JsonField("generalRoofHosts", Integer(framing.generalRoofs.length)),
      JsonField("purlinRoofs", Integer(framing.purlins.length)),
      JsonField("connectionErrors", Integer(connAudit.errors)),
      JsonField("connectionWarnings", Integer(connAudit.reviews))
    ]));
  }

  static function clashesJson(pipe:FramingPipelineResult):JsonValue {
    final clashItems:Array<JsonValue> = [for (c in pipe.clashes) Object(JsonObject.of([
      JsonField("run", Text(c.run)),
      JsonField("segment", Integer(c.segment)),
      JsonField("other", Text(c.other)),
      JsonField("overlapMm", Number(round2(c.overlap)))
    ]))];
    return Object(JsonObject.of([
      JsonField("count", Integer(pipe.clashes.length)),
      JsonField("items", List(clashItems))
    ]));
  }

  static function codesJson(results:Array<RuleResult>, residential:Bool):JsonValue {
    var passCount = 0;
    var failCount = 0;
    var reviewCount = 0;
    final codeItems:Array<JsonValue> = [];
    for (r in results) {
      switch r.status {
        case RuleStatus.Pass: passCount++;
        case RuleStatus.Fail: failCount++;
        case RuleStatus.Review: reviewCount++;
      }
      codeItems.push(Object(JsonObject.of([
        JsonField("rule", Text(r.rule)),
        JsonField("subject", Text(r.subject)),
        JsonField("found", Text(r.found)),
        JsonField("required", Text(r.required)),
        JsonField("status", Text(r.status)),
        JsonField("law", Text(r.law.title)),
        JsonField("edition", Text(r.law.edition)),
        JsonField("article", Text(r.article))
      ])));
    }
    return Object(JsonObject.of([
      JsonField("applicable", Bool(residential)),
      JsonField("scope", Text(residential ? "residential" : "services")),
      JsonField("passCount", Integer(passCount)),
      JsonField("failCount", Integer(failCount)),
      JsonField("reviewCount", Integer(reviewCount)),
      JsonField("totalCount", Integer(results.length)),
      JsonField("items", List(codeItems))
    ]));
  }

  static function budgetJson(budget:BuildingBudget):JsonValue {
    final catItems:Array<JsonValue> = [for (c in budget.byCategory) Object(JsonObject.of([
      JsonField("category", Text(c.category.rawValue)),
      JsonField("title", Text(c.title)),
      JsonField("lineCount", Integer(c.lineCount)),
      JsonField("materialsExVat", Number(round2(c.materialsExVat))),
      JsonField("labourExVat", Number(round2(c.labourExVat))),
      JsonField("totalExVat", Number(round2(c.totalExVat))),
      JsonField("totalIncVat", Number(round2(c.totalIncVat)))
    ]))];

    final lineItems:Array<JsonValue> = [for (l in budget.lines) Object(JsonObject.of([
      JsonField("category", Text(l.category.rawValue)),
      JsonField("id", Text(l.id)),
      JsonField("label", Text(l.label)),
      JsonField("unit", Text(l.unit)),
      JsonField("netQuantity", Number(round2(l.netQuantity))),
      JsonField("orderedQuantity", Number(round2(l.orderedQuantity))),
      JsonField("wastePercent", Number(round1(l.wastePercent))),
      JsonField("materialsIncVat", Number(round2(l.materialsIncVat))),
      JsonField("labourIncVat", Number(round2(l.labourIncVat))),
      JsonField("totalIncVat", Number(round2(l.totalIncVat)))
    ]))];

    final accountVerified = budget.account.verifyComplete().isOk();
    final unresolvedCount = budget.account.unresolved().length;
    final eurPerM2 = budget.floorAreaM2 > 0 ? budget.grandTotalIncVat / budget.floorAreaM2 : 0.0;
    return Object(JsonObject.of([
      JsonField("grandTotalExVat", Number(round2(budget.grandTotalExVat))),
      JsonField("grandTotalIncVat", Number(round2(budget.grandTotalIncVat))),
      JsonField("totalMaterialsIncVat", Number(round2(budget.totalMaterialsIncVat))),
      JsonField("totalLabourIncVat", Number(round2(budget.totalLabourIncVat))),
      JsonField("eurPerM2", Number(round2(eurPerM2))),
      JsonField("hasRateSheet", Bool(budget.rateSheet != null)),
      JsonField("teamTotalIncVat", Number(round2(budget.teamTotalIncVat()))),
      JsonField("hiredTotalIncVat", Number(round2(budget.hiredTotalIncVat()))),
      JsonField("account", Object(JsonObject.of([
        JsonField("totalItems", Integer(budget.account.items.length)),
        JsonField("unresolvedCount", Integer(unresolvedCount)),
        JsonField("verified", Bool(accountVerified))
      ]))),
      JsonField("quantities", Object(JsonObject.of([
        JsonField("floorAreaM2", Number(round2(budget.floorAreaM2))),
        JsonField("totalSteelKg", Number(round2(budget.totalSteelKg))),
        JsonField("totalConcreteM3", Number(round2(budget.totalConcreteM3))),
        JsonField("totalFloorFinishM2", Number(round2(budget.totalFloorFinishM2))),
        JsonField("totalRoofAreaM2", Number(round2(budget.totalRoofAreaM2))),
        JsonField("totalWallCladdingM2", Number(round2(budget.totalWallCladdingM2))),
        JsonField("totalWallLiningM2", Number(round2(budget.totalWallLiningM2))),
        JsonField("totalOpenings", Integer(budget.totalOpenings))
      ]))),
      JsonField("categories", List(catItems)),
      JsonField("lines", List(lineItems))
    ]));
  }

  static function renderDrawings(plan:Plan):Result<Array<JsonValue>, String> {
    final sheeted = plan.binding.value.sheet.length > 0 ? plan : try DrawingSet.createDeliverySet(plan);
    final out:Array<JsonValue> = [];
    for (sheetDef in sheeted.binding.value.sheet) {
      final id = sheetDef.header.id ?? "";
      if (id == "") continue;
      // Include per-storey Floor Plans, Roof Plan, Elevations, and Sections (skip bulky schedule tables).
      final isPlanOrOrtho = sheetDef.viewport.exists(v -> !Sheets.isTable(sheeted, v.view));
      if (!isPlanOrOrtho) continue;

      final kind = if (sheetDef.viewport.exists(v -> v.view == Sheets.roofPlanView)) "roof"
        else if (sheetDef.viewport.exists(v -> sheeted.levels.exists(l -> l.id == v.view))) "floor"
        else if (sheetDef.number.startsWith("A2")) "elevation"
        else "section";

      // Keep payload crisp: render Floor Plans & Roof Plan (plus Elevations & Sections!).
      if (kind != "floor" && kind != "roof" && kind != "elevation" && kind != "section") continue;

      final composed = try Sheets.compose(sheeted, id);
      final svg = try SheetSvg.render(composed);
      final scale = sheetDef.viewport.length > 0 ? sheetDef.viewport[0].scale : 100;
      out.push(Object(JsonObject.of([
        JsonField("id", Text(id)),
        JsonField("number", Text(sheetDef.number)),
        JsonField("title", Text(sheetDef.header.labels[0])),
        JsonField("kind", Text(kind)),
        JsonField("paper", Text(sheetDef.paper)),
        JsonField("scale", Integer(scale)),
        JsonField("widthMm", Number(composed.width)),
        JsonField("heightMm", Number(composed.height)),
        JsonField("svg", Text(svg))
      ])));
    }
    return Ok(out);
  }

  /** Extract safe, literal-valued quick-edit controls from the main HXON source file. */
  static function extractQuickControls(plan:Plan):Array<JsonValue> {
    final out:Array<JsonValue> = [];
    final doc = plan.binding.document;
    final mainFile = doc.files[0];

    function tryAdd(blockId:String, label:String, fieldName:String, unit:String, minVal:Float, maxVal:Float,
        stepVal:Float):Void {
      final block = doc.byId(blockId);
      if (block == null || block.file != mainFile) return;
      final field = block.field(fieldName);
      if (field == null) return;
      final current:Null<Float> = switch field.expression {
        case Decimal(raw, _): switch Float.parse(raw) {
            case Ok(v): v;
            case Err(_): null;
          };
        default: null;
      };
      if (current == null || !current.isFinite()) return;
      out.push(Object(JsonObject.of([
        JsonField("blockId", Text(blockId)),
        JsonField("label", Text(label)),
        JsonField("field", Text(fieldName)),
        JsonField("unit", Text(unit)),
        JsonField("value", Number(current)),
        JsonField("min", Number(minVal)),
        JsonField("max", Number(maxVal)),
        JsonField("step", Number(stepVal))
      ])));
    }

    for (r in plan.building.roofs) {
      if (r.spec.form != "flat") {
        tryAdd(r.spec.id, '${r.spec.label} pitch', "pitch", "%", 10.0, 50.0, 1.0);
      }
      tryAdd(r.spec.id, '${r.spec.label} overhang', "overhang", "mm", 100.0, 800.0, 50.0);
    }
    for (l in plan.building.storeys) {
      tryAdd(l.id, '${l.label} storey height', "height", "mm", 2600.0, 7500.0, 100.0);
    }
    var addedRooms = 0;
    for (l in plan.building.storeys) {
      for (s in l.spaces) {
        if (addedRooms >= 4) break;
        final before = out.length;
        tryAdd(s.id, '${s.label} width', "width", "mm", 2000.0, 20000.0, 100.0);
        tryAdd(s.id, '${s.label} depth', "depth", "mm", 2000.0, 22000.0, 100.0);
        if (out.length > before) addedRooms++;
      }
    }
    return out;
  }
}
