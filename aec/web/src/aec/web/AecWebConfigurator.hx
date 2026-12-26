package aec.web;

import archkit.DrawingSet;
import archkit.Plan;
import archkit.Sheets;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import codes.pt.ServiceRules;
import deliverykit.BuildingBudget;
import drawingkit.SheetSvg;
import framingkit.ConnectionAudit;
import framingkit.ManufacturingAudit;
import framingkit.authoring.FramingPipeline;
import std.document.Document;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Pure-data AEC browser configurator & engineering evaluator.
 *
 * Evaluates any of the 5 canonical buildings or custom live-edited HXON source entirely in memory:
 *   HXON + embedded kit imports -> Plan -> ResolvedFraming -> ServiceRoutes & Clashes ->
 *   3D Scene JSON + 2D Floor/Roof Plan SVGs + PT Codes + BuildingBudget.
 */
class AecWebConfigurator {
  public static function listPresets():JsonValue {
    final items:Array<JsonValue> = [];
    for (p in AecBuildingCatalog.all()) {
      items.push(Object(JsonObject.of([
        new JsonField("id", Text(p.id)),
        new JsonField("name", Text(p.name)),
        new JsonField("category", Text(p.category)),
        new JsonField("summary", Text(p.summary)),
        new JsonField("sourcePath", Text(p.sourcePath))
      ])));
    }
    return Object(JsonObject.of([
      new JsonField("ok", Bool(true)),
      new JsonField("count", Integer(items.length)),
      new JsonField("presets", List(items))
    ]));
  }

  public static function evaluatePreset(presetId:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    if (preset == null) return errorJson('Unknown building preset "$presetId"');
    return evaluateSource(preset.id, preset.source);
  }

  public static function evaluateSource(presetId:String, source:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
    final category = preset != null ? preset.category : "Custom AEC";

    final plan = switch FramingPipeline.loadWithImports(source, AecBuildingCatalog.importResolver(), sourcePath) {
      case Ok(p): p;
      case Err(e): return errorJson('HXON parse/validation failed: $e');
    };
    final pipe = switch FramingPipeline.run(plan) {
      case Ok(r): r;
      case Err(e): return errorJson('Framing/MEP pipeline failed: $e');
    };
    final budget = switch BuildingBudget.compute(pipe.plan) {
      case Ok(b): b;
      case Err(e): return errorJson('BuildingBudget failed: $e');
    };

    final building = pipe.plan.building;
    final residential = BuildingBudget.isResidential(building);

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

    final mfg = ManufacturingAudit.resolve(pipe.framing);
    final connAudit = new ConnectionAudit(pipe.framing);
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
        new JsonField("id", Text(s.id)),
        new JsonField("label", Text(s.label)),
        new JsonField("elevation", Integer(s.elevation)),
        new JsonField("height", Integer(s.height)),
        new JsonField("clearHeight", Integer(s.clearHeight)),
        new JsonField("areaM2", Number(round2(s.areaM2()))),
        new JsonField("roomCount", Integer(s.spaces.length + s.polygons.length))
      ])));
    }

    final controls = extractQuickControls(pipe.plan);

    // Framing host breakdown
    var wallHosts = 0;
    var floorHosts = 0;
    var roofHosts = 0;
    for (h in pipe.framing.hosts()) {
      if (h.isWall()) wallHosts++;
      else if (h.isFloor()) floorHosts++;
      else if (h.isRoof()) roofHosts++;
    }

    // Clashes
    final clashItems:Array<JsonValue> = [for (c in pipe.clashes) Object(JsonObject.of([
      new JsonField("run", Text(c.run)),
      new JsonField("segment", Integer(c.segment)),
      new JsonField("other", Text(c.other)),
      new JsonField("overlapMm", Number(round2(c.overlap)))
    ]))];

    // PT codes summary
    var passCount = 0;
    var failCount = 0;
    var reviewCount = 0;
    final codeItems:Array<JsonValue> = [];
    for (r in codeResults) {
      switch r.status {
        case RuleStatus.Pass: passCount++;
        case RuleStatus.Fail: failCount++;
        case RuleStatus.Review: reviewCount++;
      }
      codeItems.push(Object(JsonObject.of([
        new JsonField("rule", Text(r.rule)),
        new JsonField("subject", Text(r.subject)),
        new JsonField("found", Text(r.found)),
        new JsonField("required", Text(r.required)),
        new JsonField("status", Text(r.status)),
        new JsonField("law", Text(r.law.title)),
        new JsonField("edition", Text(r.law.edition)),
        new JsonField("article", Text(r.article))
      ])));
    }

    // Budget categories & line items
    final catItems:Array<JsonValue> = [for (c in budget.byCategory) Object(JsonObject.of([
      new JsonField("category", Text(c.category.rawValue)),
      new JsonField("title", Text(c.title)),
      new JsonField("lineCount", Integer(c.lineCount)),
      new JsonField("materialsExVat", Number(round2(c.materialsExVat))),
      new JsonField("labourExVat", Number(round2(c.labourExVat))),
      new JsonField("totalExVat", Number(round2(c.totalExVat))),
      new JsonField("totalIncVat", Number(round2(c.totalIncVat)))
    ]))];

    final lineItems:Array<JsonValue> = [for (l in budget.lines) Object(JsonObject.of([
      new JsonField("category", Text(l.category.rawValue)),
      new JsonField("id", Text(l.id)),
      new JsonField("label", Text(l.label)),
      new JsonField("unit", Text(l.unit)),
      new JsonField("netQuantity", Number(round2(l.netQuantity))),
      new JsonField("orderedQuantity", Number(round2(l.orderedQuantity))),
      new JsonField("wastePercent", Number(round1(l.wastePercent))),
      new JsonField("materialsIncVat", Number(round2(l.materialsIncVat))),
      new JsonField("labourIncVat", Number(round2(l.labourIncVat))),
      new JsonField("totalIncVat", Number(round2(l.totalIncVat)))
    ]))];

    final accountVerified = budget.account.verifyComplete().isOk();
    final unresolvedCount = budget.account.unresolved().length;
    final eurPerM2 = budget.floorAreaM2 > 0 ? budget.grandTotalIncVat / budget.floorAreaM2 : 0.0;

    return Object(JsonObject.of([
      new JsonField("ok", Bool(true)),
      new JsonField("presetId", Text(preset != null ? preset.id : "custom")),
      new JsonField("buildingId", Text(building.id)),
      new JsonField("label", Text(building.label)),
      new JsonField("category", Text(category)),
      new JsonField("isResidential", Bool(residential)),
      new JsonField("sourcePath", Text(sourcePath)),
      new JsonField("source", Text(source)),
      new JsonField("summary", Object(JsonObject.of([
        new JsonField("grossAreaM2", Number(round2(building.areaM2()))),
        new JsonField("usableAreaM2", Number(round2(pipe.plan.usableAreaM2()))),
        new JsonField("storeyCount", Integer(building.storeys.length)),
        new JsonField("roomCount", Integer(roomCount)),
        new JsonField("wallCount", Integer(wallCount)),
        new JsonField("openingCount", Integer(openingCount)),
        new JsonField("roofCount", Integer(building.roofs.length)),
        new JsonField("stairCount", Integer(building.stairs.length)),
        new JsonField("serviceSegmentCount", Integer(pipe.routes.segments.length))
      ]))),
      new JsonField("storeys", List(storeysJson)),
      new JsonField("quickControls", List(controls)),
      new JsonField("scene", scene),
      new JsonField("drawings", List(drawingsJson)),
      new JsonField("engineering", Object(JsonObject.of([
        new JsonField("framing", Object(JsonObject.of([
          new JsonField("totalMembers", Integer(mfg.totalMembers())),
          new JsonField("shopMembers", Integer(mfg.members)),
          new JsonField("roofMembers", Integer(mfg.roofMembers)),
          new JsonField("totalKg", Number(round2(mfg.totalKg()))),
          new JsonField("shopKg", Number(round2(mfg.kg))),
          new JsonField("roofKg", Number(round2(mfg.roofKg))),
          new JsonField("wallHosts", Integer(wallHosts)),
          new JsonField("floorHosts", Integer(floorHosts)),
          new JsonField("roofHosts", Integer(roofHosts)),
          new JsonField("cassetteHosts", Integer(pipe.framing.cassettes.length)),
          new JsonField("generalRoofHosts", Integer(pipe.framing.generalRoofs.length)),
          new JsonField("purlinRoofs", Integer(pipe.framing.purlins.length)),
          new JsonField("connectionErrors", Integer(connAudit.errors)),
          new JsonField("connectionWarnings", Integer(connAudit.reviews))
        ]))),
        new JsonField("clashes", Object(JsonObject.of([
          new JsonField("count", Integer(pipe.clashes.length)),
          new JsonField("items", List(clashItems))
        ]))),
        new JsonField("codesPt", Object(JsonObject.of([
          new JsonField("applicable", Bool(residential)),
          new JsonField("scope", Text(residential ? "residential" : "services")),
          new JsonField("passCount", Integer(passCount)),
          new JsonField("failCount", Integer(failCount)),
          new JsonField("reviewCount", Integer(reviewCount)),
          new JsonField("totalCount", Integer(codeResults.length)),
          new JsonField("items", List(codeItems))
        ]))),
        new JsonField("budget", Object(JsonObject.of([
          new JsonField("grandTotalExVat", Number(round2(budget.grandTotalExVat))),
          new JsonField("grandTotalIncVat", Number(round2(budget.grandTotalIncVat))),
          new JsonField("totalMaterialsIncVat", Number(round2(budget.totalMaterialsIncVat))),
          new JsonField("totalLabourIncVat", Number(round2(budget.totalLabourIncVat))),
          new JsonField("eurPerM2", Number(round2(eurPerM2))),
          new JsonField("hasRateSheet", Bool(budget.rateSheet != null)),
          new JsonField("teamTotalIncVat", Number(round2(budget.teamTotalIncVat()))),
          new JsonField("hiredTotalIncVat", Number(round2(budget.hiredTotalIncVat()))),
          new JsonField("account", Object(JsonObject.of([
            new JsonField("totalItems", Integer(budget.account.items.length)),
            new JsonField("unresolvedCount", Integer(unresolvedCount)),
            new JsonField("verified", Bool(accountVerified))
          ]))),
          new JsonField("quantities", Object(JsonObject.of([
            new JsonField("floorAreaM2", Number(round2(budget.floorAreaM2))),
            new JsonField("totalSteelKg", Number(round2(budget.totalSteelKg))),
            new JsonField("totalConcreteM3", Number(round2(budget.totalConcreteM3))),
            new JsonField("totalFloorFinishM2", Number(round2(budget.totalFloorFinishM2))),
            new JsonField("totalRoofAreaM2", Number(round2(budget.totalRoofAreaM2))),
            new JsonField("totalWallCladdingM2", Number(round2(budget.totalWallCladdingM2))),
            new JsonField("totalWallLiningM2", Number(round2(budget.totalWallLiningM2))),
            new JsonField("totalOpenings", Integer(budget.totalOpenings))
          ]))),
          new JsonField("categories", List(catItems)),
          new JsonField("lines", List(lineItems))
        ])))
      ])))
    ]));
  }

  /**
   * Apply one AST-preserving field edit to `source` and re-evaluate the building.
   * Preserves formatting, comments, and imports cleanly via `std.document.Document.setField`.
   */
  public static function setControl(presetId:String, source:String, blockId:String, fieldName:String,
      rawValue:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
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
        new JsonField("id", Text(id)),
        new JsonField("number", Text(sheetDef.number)),
        new JsonField("title", Text(sheetDef.header.labels[0])),
        new JsonField("kind", Text(kind)),
        new JsonField("paper", Text(sheetDef.paper)),
        new JsonField("scale", Integer(scale)),
        new JsonField("widthMm", Number(composed.width)),
        new JsonField("heightMm", Number(composed.height)),
        new JsonField("svg", Text(svg))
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
        new JsonField("blockId", Text(blockId)),
        new JsonField("label", Text(label)),
        new JsonField("field", Text(fieldName)),
        new JsonField("unit", Text(unit)),
        new JsonField("value", Number(current)),
        new JsonField("min", Number(minVal)),
        new JsonField("max", Number(maxVal)),
        new JsonField("step", Number(stepVal))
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

  public static function errorJson(message:String):JsonValue {
    return Object(JsonObject.of([
      new JsonField("ok", Bool(false)),
      new JsonField("error", Text(message))
    ]));
  }

  static function round1(v:Float):Float return Math.floor(v * 10.0 + 0.5) / 10.0;

  static function round2(v:Float):Float return Math.floor(v * 100.0 + 0.5) / 100.0;
}
