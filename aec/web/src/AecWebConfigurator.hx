package aec.web;

import aec.web.AecWebJson.okJson;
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
        JsonField("id", Text(p.id)),
        JsonField("name", Text(p.name)),
        JsonField("category", Text(p.category)),
        JsonField("summary", Text(p.summary)),
        JsonField("sourcePath", Text(p.sourcePath)),
        JsonField("kind", Text(p.kind))
      ])));
    }
    return okJson([
      JsonField("count", Integer(items.length)),
      JsonField("presets", List(items))
    ]);
  }

  public static function evaluatePreset(presetId:String):JsonValue {
    return AecWebEvaluate.evaluatePreset(presetId);
  }

  public static function evaluateSource(presetId:String, source:String):JsonValue {
    return AecWebEvaluate.evaluateSource(presetId, source);
  }

  /**
   * Run unified pure-data engineering verification (`BuildingVerify`) on a single building or
   * multi-building `Site` preset or custom HXON source, with optional cost/mass ceilings and strict warnings.
   */
  public static function verify(presetId:String, source:Null<String>, maxCost:Null<Float> = null,
      maxMass:Null<Float> = null, strictWarnings:Bool = false):JsonValue {
    return AecWebEvaluate.verify(presetId, source, maxCost, maxMass, strictWarnings);
  }

  /**
   * Pure-data millwork export returning `cut-list.csv`, `hardware-bom.csv`, `mep-audit.csv`,
   * structured MEP audit summary, nested AutoCAD R12 CNC `sheet-*.dxf` cutting diagrams,
   * and optional pure-data CNC router G-code (`cnc/*.nc` + `cnc/cnc-summary.csv`) when `cncDialect` is set.
   */
  public static function exportMillwork(presetId:String, source:Null<String>,
      cncDialect:Null<String> = null, cncBores:Bool = false, cncHoldDown:Null<String> = null):JsonValue {
    return AecWebExports.exportMillwork(presetId, source, cncDialect, cncBores, cncHoldDown);
  }

  /**
   * Build a complete client-side PKZIP handover bundle in memory (base64-encoded for browser download).
   * Supports both single buildings and multi-building `Site` documents, with optional CNC router G-code
   * (`millwork/cnc/cnc-summary.csv` and `millwork/cnc/*.nc`) when `cncDialect` is set.
   */
  public static function exportBundle(presetId:String, source:Null<String>,
      cncDialect:Null<String> = null, cncBores:Bool = false, cncHoldDown:Null<String> = null):JsonValue {
    return AecWebExports.exportBundle(presetId, source, cncDialect, cncBores, cncHoldDown);
  }

  /**
   * Apply one AST-preserving field edit to `source` and re-evaluate the building.
   * Preserves formatting, comments, and imports cleanly via `std.document.Document.setField`.
   */
  public static function setControl(presetId:String, source:String, blockId:String, fieldName:String,
      rawValue:String):JsonValue {
    return AecWebEvaluate.setControl(presetId, source, blockId, fieldName, rawValue);
  }

  /**
   * Pure-data HXON language intelligence powered by `std.schema.HxonAssist` against `materia.arch.Plan.schema()`.
   *
   * Coordinates (`line`, `column`) are **1-based** (1-based line number, 1-based Unicode code-point column),
   * matching `HxonAssist.offsetAt`, `HxonDiagnostic`, and `HxonCodeBlock`.
   */
  public static function assist(presetId:String, source:String, line:Int = 1, column:Int = 1):JsonValue {
    return AecWebAssist.assist(presetId, source, line, column);
  }

  /**
   * Compose one sheet from a preset or custom HXON source and export it as pure in-memory
   * AutoCAD R12 DXF (`"dxf"`), SVG (`"svg"`), or PDF/A-2b (`"pdf"`, base64-encoded).
   */
  public static function exportSheet(presetId:String, source:Null<String>, sheetId:Null<String>,
      sheetNumber:Null<String>, format:String):JsonValue {
    return AecWebExports.exportSheet(presetId, source, sheetId, sheetNumber, format);
  }

  /**
   * Export a preset or custom HXON building as a pure-data Wasm-safe IFC4 STEP (`ISO-10303-21`) file.
   */
  public static function exportIfc(presetId:String, source:Null<String>):JsonValue {
    return AecWebExports.exportIfc(presetId, source);
  }

  /**
   * Parse and validate an IFC4 STEP (`.ifc`) file offline in Wasm-GC using pure-data `materia.bim.IfcReader`.
   */
  public static function inspectIfc(source:String, ?fileName:String, strictWarnings:Bool = false):JsonValue {
    return AecWebIfc.inspect(source, fileName, strictWarnings).fullJson;
  }

  public static function errorJson(message:String):JsonValue {
    return AecWebJson.errorJson(message);
  }
}
