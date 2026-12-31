package aec.web;

import materia.framing.authoring.FramingAuthoring;
import aec.web.AecBuildingCatalog.AecBuildingPreset;
import aec.web.AecWebJson.errorJson;
import aec.web.AecWebJson.okJson;
import aec.web.AecWebJson.round1;
import aec.web.AecWebJson.round2;
import aec.web.AecWebJson.verifyResultToJson;
import materia.cabinetry.BuildingMillwork;
import materia.building.BuildingVerify;
import materia.building.BuildingVerify.BuildingVerifyOptions;
import materia.building.BuildingVerify.BuildingVerifyResult;
import materia.building.SiteBudget;
import materia.building.SiteCheck;
import materia.framing.ManufacturingAudit;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Multi-building `.site.hxon` evaluation and site verification.
 */
internal class AecWebSite {
  /** Evaluate a site into the same JSON shape as a single building, plus a `site` summary. */
  public static function evaluate(preset:Null<AecBuildingPreset>, source:String, sourcePath:String,
      category:String):JsonValue {
    final doc = switch AecWebSource.loadSite(source, sourcePath) {
      case Ok(d): d;
      case Err(e): return errorJson(e);
    };
    final siteCheck = SiteCheck.forDocument(doc);
    final siteBudget = switch SiteBudget.compute(doc) {
      case Ok(b): b;
      case Err(e): return errorJson('SiteBudget failed: $e');
    };
    final verifyRes = switch BuildingVerify.verifySiteDocument(doc) {
      case Ok(v): v;
      case Err(e): return errorJson('Site verification failed: $e');
    };
    final scene = AecWebSceneBuilder.buildSite(doc);
    final site = doc.site;

    var totalWalls = 0;
    var totalOpenings = 0;
    var totalRooms = 0;
    var totalSteelKg = 0.0;
    var totalMembers = 0;
    var totalUnits = 0;
    var totalPanels = 0;
    var totalSheets = 0;
    var totalMepErrors = 0;
    var totalMepWarnings = 0;
    final storeysJson:Array<JsonValue> = [];
    final buildingsJson:Array<JsonValue> = [];
    final catItems:Array<JsonValue> = [];

    for (placed in site.buildings) {
      final b = placed.building;
      var rooms = 0;
      for (s in b.storeys) {
        totalWalls += s.walls.length;
        rooms += s.spaces.length + s.polygons.length;
        for (w in s.walls) totalOpenings += w.openings.length;
      }
      totalRooms += rooms;
      storeysJson.push(Object(JsonObject.of([
        JsonField("id", Text(placed.id)),
        JsonField("label", Text(placed.displayLabel())),
        JsonField("elevation", Integer(Math.round(placed.elevation))),
        JsonField("height", Integer(0)),
        JsonField("clearHeight", Integer(0)),
        JsonField("areaM2", Number(round2(b.areaM2()))),
        JsonField("roomCount", Integer(rooms))
      ])));
      buildingsJson.push(Object(JsonObject.of([
        JsonField("id", Text(placed.id)),
        JsonField("label", Text(placed.displayLabel())),
        JsonField("x", Number(round2(placed.x))),
        JsonField("y", Number(round2(placed.y))),
        JsonField("elevation", Number(round2(placed.elevation))),
        JsonField("rotationDeg", Number(round1(placed.rotationDeg))),
        JsonField("footprintM2", Number(round2(placed.footprintAreaM2()))),
        JsonField("floorAreaM2", Number(round2(b.areaM2())))
      ])));

      final plan = doc.plans.get(placed.id);
      if (plan != null) {
        final mw = BuildingMillwork.analyze(plan, framing: FramingAuthoring.extension());
        totalUnits += mw.units.length;
        totalPanels += mw.panelCount();
        totalSheets += mw.sheetCount();
        totalMepErrors += mw.mepErrorCount();
        totalMepWarnings += mw.mepWarningCount();
        final framing = materia.framing.ResolvedFraming(plan.building);
        final mfg = ManufacturingAudit.resolve(framing);
        totalMembers += mfg.totalMembers();
        totalSteelKg += mfg.totalKg();
      }
    }

    for (entry in siteBudget.buildings) {
      catItems.push(Object(JsonObject.of([
        JsonField("category", Text(entry.id)),
        JsonField("title", Text(entry.label)),
        JsonField("lineCount", Integer(1)),
        JsonField("materialsExVat", Number(round2(entry.selfHouseEur))),
        JsonField("labourExVat", Number(0.0)),
        JsonField("totalExVat", Number(round2(entry.selfHouseEur))),
        JsonField("totalIncVat", Number(round2(entry.selfHouseEur)))
      ])));
    }

    final accessJson:Array<JsonValue> = [for (a in siteCheck.accessChecks) Object(JsonObject.of([
      JsonField("id", Text(a.id)),
      JsonField("label", Text(a.label)),
      JsonField("widthMm", Number(round1(a.widthMm))),
      JsonField("turningRadiusMm", Number(round1(a.turningRadiusMm))),
      JsonField("routeLengthM", Number(round1(a.routeLengthM))),
      JsonField("compliant", Bool(a.compliant())),
      JsonField("issues", List([for (i in a.issues) Text(i)]))
    ]))];

    final ew = siteBudget.earthworks;
    final unresolvedCount = siteBudget.account.unresolved().length;
    final eurPerM2 = siteCheck.totalFloorAreaM2 > 0 ? siteBudget.totalSelfEur / siteCheck.totalFloorAreaM2 : 0.0;
    final problemItems:Array<JsonValue> = [for (p in siteCheck.problems) Object(JsonObject.of([
      JsonField("run", Text("site")),
      JsonField("segment", Integer(0)),
      JsonField("other", Text(p)),
      JsonField("overlapMm", Number(0.0))
    ]))];

    return okJson([
      JsonField("kind", Text("site")),
      JsonField("presetId", Text(preset != null ? preset.id : "custom-site")),
      JsonField("buildingId", Text(site.id)),
      JsonField("label", Text(site.label)),
      JsonField("category", Text(category)),
      JsonField("isResidential", Bool(false)),
      JsonField("sourcePath", Text(sourcePath)),
      JsonField("source", Text(source)),
      JsonField("summary", Object(JsonObject.of([
        JsonField("grossAreaM2", Number(round2(siteCheck.totalFloorAreaM2))),
        JsonField("usableAreaM2", Number(round2(siteCheck.totalFootprintM2))),
        JsonField("storeyCount", Integer(site.buildings.length)),
        JsonField("roomCount", Integer(totalRooms)),
        JsonField("wallCount", Integer(totalWalls)),
        JsonField("openingCount", Integer(totalOpenings)),
        JsonField("roofCount", Integer(site.buildings.length)),
        JsonField("stairCount", Integer(0)),
        JsonField("serviceSegmentCount", Integer(siteCheck.accessChecks.length))
      ]))),
      JsonField("site", Object(JsonObject.of([
        JsonField("buildingCount", Integer(site.buildings.length)),
        JsonField("plotAreaM2", siteCheck.plotAreaM2 == null ? Null : Number(round2(siteCheck.plotAreaM2))),
        JsonField("buildableAreaM2",
          siteCheck.buildableAreaM2 == null ? Null : Number(round2(siteCheck.buildableAreaM2))),
        JsonField("totalFootprintM2", Number(round2(siteCheck.totalFootprintM2))),
        JsonField("totalFloorAreaM2", Number(round2(siteCheck.totalFloorAreaM2))),
        JsonField("coveragePercent",
          siteCheck.coveragePercent == null ? Null : Number(round1(siteCheck.coveragePercent))),
        JsonField("floorAreaRatio",
          siteCheck.floorAreaRatio == null ? Null : Number(round2(siteCheck.floorAreaRatio))),
        JsonField("problems", List([for (p in siteCheck.problems) Text(p)])),
        JsonField("buildings", List(buildingsJson)),
        JsonField("accessChecks", List(accessJson)),
        JsonField("earthworks", Object(JsonObject.of([
          JsonField("present", Bool(ew.present)),
          JsonField("excavationM3", Number(round2(ew.totalExcavationM3))),
          JsonField("fillM3", Number(round2(ew.totalFillM3))),
          JsonField("netBalanceM3", Number(round2(ew.netBalanceM3)))
        ])))
      ]))),
      JsonField("storeys", List(storeysJson)),
      JsonField("quickControls", List([])),
      JsonField("scene", scene),
      JsonField("drawings", List([])),
      JsonField("engineering", Object(JsonObject.of([
        JsonField("framing", Object(JsonObject.of([
          JsonField("totalMembers", Integer(totalMembers)),
          JsonField("shopMembers", Integer(totalMembers)),
          JsonField("roofMembers", Integer(0)),
          JsonField("totalKg", Number(round2(totalSteelKg))),
          JsonField("shopKg", Number(round2(totalSteelKg))),
          JsonField("roofKg", Number(0.0)),
          JsonField("wallHosts", Integer(0)),
          JsonField("floorHosts", Integer(0)),
          JsonField("roofHosts", Integer(0)),
          JsonField("cassetteHosts", Integer(0)),
          JsonField("generalRoofHosts", Integer(0)),
          JsonField("purlinRoofs", Integer(0)),
          JsonField("connectionErrors", Integer(0)),
          JsonField("connectionWarnings", Integer(0))
        ]))),
        JsonField("clashes", Object(JsonObject.of([
          JsonField("count", Integer(siteCheck.problems.length)),
          JsonField("items", List(problemItems))
        ]))),
        JsonField("codesPt", Object(JsonObject.of([
          JsonField("applicable", Bool(false)),
          JsonField("scope", Text("site")),
          JsonField("passCount", Integer(verifyRes.metrics.rulesPassed)),
          JsonField("failCount", Integer(verifyRes.metrics.rulesFailed)),
          JsonField("reviewCount", Integer(0)),
          JsonField("totalCount", Integer(verifyRes.metrics.rulesPassed + verifyRes.metrics.rulesFailed)),
          JsonField("items", List([]))
        ]))),
        JsonField("budget", Object(JsonObject.of([
          JsonField("grandTotalExVat", Number(round2(siteBudget.totalSelfEur))),
          JsonField("grandTotalIncVat", Number(round2(siteBudget.totalSelfEur))),
          JsonField("totalMaterialsIncVat", Number(round2(siteBudget.totalSelfEur))),
          JsonField("totalLabourIncVat", Number(0.0)),
          JsonField("eurPerM2", Number(round2(eurPerM2))),
          JsonField("hasRateSheet", Bool(true)),
          JsonField("teamTotalIncVat", Number(round2(siteBudget.totalSelfEur))),
          JsonField("hiredTotalIncVat", Number(round2(siteBudget.totalHiredEur))),
          JsonField("account", Object(JsonObject.of([
            JsonField("totalItems", Integer(siteBudget.account.items.length)),
            JsonField("unresolvedCount", Integer(unresolvedCount)),
            JsonField("verified", Bool(siteBudget.account.verifyComplete().isOk()))
          ]))),
          JsonField("quantities", Object(JsonObject.of([
            JsonField("floorAreaM2", Number(round2(siteCheck.totalFloorAreaM2))),
            JsonField("totalSteelKg", Number(round2(totalSteelKg))),
            JsonField("totalConcreteM3", Number(round2(siteBudget.totalConcreteM3))),
            JsonField("totalFloorFinishM2", Number(0.0)),
            JsonField("totalRoofAreaM2", Number(0.0)),
            JsonField("totalWallCladdingM2", Number(0.0)),
            JsonField("totalWallLiningM2", Number(0.0)),
            JsonField("totalOpenings", Integer(totalOpenings))
          ]))),
          JsonField("categories", List(catItems)),
          JsonField("lines", List([]))
        ]))),
        JsonField("millwork", Object(JsonObject.of([
          JsonField("hasMillwork", Bool(totalUnits > 0)),
          JsonField("unitCount", Integer(totalUnits)),
          JsonField("panelCount", Integer(totalPanels)),
          JsonField("sheetCount", Integer(totalSheets)),
          JsonField("utilizationPercent", Number(0.0)),
          JsonField("totalEdgeBandingM", Number(0.0)),
          JsonField("mepErrorCount", Integer(totalMepErrors)),
          JsonField("mepWarningCount", Integer(totalMepWarnings)),
          JsonField("nestingError", Null),
          JsonField("summary", Text(totalUnits > 0
            ? 'Site total: $totalUnits units · $totalPanels panels · $totalSheets nested sheets'
            : "No millwork units across site.")),
          JsonField("hardware", List([])),
          JsonField("mepIssues", List([]))
        ]))),
        JsonField("verification", verifyResultToJson(verifyRes))
      ])))
    ]);
  }

  /** Load and verify a site against the given ceilings. */
  public static function verify(source:String, sourcePath:String,
      options:BuildingVerifyOptions):Result<BuildingVerifyResult, String> {
    final doc = try AecWebSource.loadSite(source, sourcePath);
    return BuildingVerify.verifySiteDocument(doc, options).mapErr(e -> 'Site verification failed: $e');
  }
}
