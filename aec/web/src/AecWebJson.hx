package aec.web;

import materia.cabinetry.BuildingMillwork;
import materia.cabinetry.BuildingMillwork.BuildingMillworkReport;
import materia.building.BuildingVerify.BuildingVerifyResult;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Shared JSON envelopes, rounding, and engineering report serializers for the AEC browser ops.
 */
internal class AecWebJson {
  /** Successful op envelope: `ok: true` followed by `fields` in order. */
  public static function okJson(fields:Array<JsonField>):JsonValue {
    return Object(JsonObject.of([JsonField("ok", Bool(true))].concat(fields)));
  }

  /** Failed op envelope: `ok: false` with a readable `error`. */
  public static function errorJson(message:String):JsonValue {
    return Object(JsonObject.of([
      JsonField("ok", Bool(false)),
      JsonField("error", Text(message))
    ]));
  }

  public static function round1(v:Float):Float return v.roundTo(1);

  public static function round2(v:Float):Float return v.roundTo(2);

  public static function millworkToJson(report:BuildingMillworkReport):JsonValue {
    final hwItems:Array<JsonValue> = [for (item in report.hardware.items) Object(JsonObject.of([
      JsonField("code", Text(item.code)),
      JsonField("label", Text(item.label)),
      JsonField("quantity", Integer(item.quantity)),
      JsonField("unit", Text(item.unit))
    ]))];
    final issueItems:Array<JsonValue> = [for (i in report.issueSummaries()) Object(JsonObject.of([
      JsonField("severity", Text(i.severity)),
      JsonField("code", Text(i.code)),
      JsonField("unitId", Text(i.unitId)),
      JsonField("serviceId", Text(i.serviceId)),
      JsonField("message", Text(i.message))
    ]))];
    return Object(JsonObject.of([
      JsonField("hasMillwork", Bool(report.hasMillwork())),
      JsonField("unitCount", Integer(report.units.length)),
      JsonField("panelCount", Integer(report.panelCount())),
      JsonField("sheetCount", Integer(report.sheetCount())),
      JsonField("utilizationPercent", Number(round1(report.utilizationPercent()))),
      JsonField("totalEdgeBandingM", Number(round2(report.hardware.totalEdgeBandingM))),
      JsonField("mepErrorCount", Integer(report.mepErrorCount())),
      JsonField("mepWarningCount", Integer(report.mepWarningCount())),
      JsonField("nestingError", report.nestingError == null ? Null : Text(report.nestingError)),
      JsonField("summary", Text(BuildingMillwork.summaryMarkdown(report))),
      JsonField("hardware", List(hwItems)),
      JsonField("mepIssues", List(issueItems))
    ]));
  }

  public static function millworkAuditToJson(report:BuildingMillworkReport):JsonValue {
    final issues = [for (i in report.issueSummaries()) Object(JsonObject.of([
      JsonField("severity", Text(i.severity)),
      JsonField("code", Text(i.code)),
      JsonField("unitId", Text(i.unitId)),
      JsonField("serviceId", Text(i.serviceId)),
      JsonField("message", Text(i.message))
    ]))];
    return Object(JsonObject.of([
      JsonField("passed", Bool(report.mepErrorCount() == 0)),
      JsonField("errorCount", Integer(report.mepErrorCount())),
      JsonField("warningCount", Integer(report.mepWarningCount())),
      JsonField("issues", List(issues))
    ]));
  }

  public static function verifyMetricsToJson(result:BuildingVerifyResult):JsonValue {
    final m = result.metrics;
    return Object(JsonObject.of([
      JsonField("buildingCount", Integer(m.buildingCount)),
      JsonField("floorAreaM2", Number(m.floorAreaM2)),
      JsonField("steelKg", Number(m.steelKg)),
      JsonField("millworkSheets", Integer(m.millworkSheets)),
      JsonField("millworkMepIssues", Integer(m.millworkMepIssues)),
      JsonField("rulesPassed", Integer(m.rulesPassed)),
      JsonField("rulesFailed", Integer(m.rulesFailed)),
      JsonField("estimatedCostEur", m.estimatedCostEur == null ? Null : Number(m.estimatedCostEur))
    ]));
  }

  public static function verifyChecksToJson(result:BuildingVerifyResult):JsonValue {
    return List([for (c in result.checks) Object(JsonObject.of([
      JsonField("name", Text(c.name)),
      JsonField("status", Text(c.status)),
      JsonField("summary", Text(c.summary)),
      JsonField("issues", List([for (i in c.issues) Text(i)]))
    ]))]);
  }

  public static function verifyResultToJson(result:BuildingVerifyResult):JsonValue {
    return Object(JsonObject.of([
      JsonField("passed", Bool(result.passed)),
      JsonField("kind", Text(result.kind)),
      JsonField("targetId", Text(result.targetId)),
      JsonField("targetLabel", Text(result.targetLabel)),
      JsonField("summary", Text(result.summary)),
      JsonField("metrics", verifyMetricsToJson(result)),
      JsonField("checks", verifyChecksToJson(result))
    ]));
  }
}
