package aec.web;

import std.json.Json;
import std.json.JsonValue;
import std.text.StringBuilder;

/**
 * Wasm-GC entry point for the Materia Pure-Data AEC Browser Viewer & Configurator (`aec/web/`).
 *
 * Follows Materia's scalar Wasm-GC bridge convention (`machines/web/ConfiguratorWasm.hx`):
 * the JS host feeds Unicode code points of a JSON request via `aec_char(code)`,
 * then calls `aec_dispatch()` (or `aec_list_presets()`), and reads one JSON line on stdout.
 */
class AecWebMain {
  @:processWide("single-threaded Wasm GC AEC viewer input buffer accumulated across @:expose calls")
  static var input = StringBuilder();

  static function main():Void {}

  /** Append one Unicode code point to the pending JSON request payload. */
  @:expose("aec_char") public static function char(code:Int):Void {
    input.appendChar(code);
  }

  /** Clear any buffered input characters. */
  @:expose("aec_clear") public static function clear():Void {
    input = StringBuilder();
  }

  /** Print the JSON list of all 5 canonical buildings and return 0. */
  @:expose("aec_list_presets") public static function listPresets():Int {
    println(Json.print(AecWebConfigurator.listPresets()));
    return 0;
  }

  /**
   * Execute one JSON command buffered via `aec_char`:
   * - `{"op": "listPresets"}`
   * - `{"op": "evaluatePreset", "presetId": "..."}`
   * - `{"op": "evaluateSource", "presetId": "...", "source": "..."}`
   * - `{"op": "setControl", "presetId": "...", "source": "...", "blockId": "...", "field": "...", "value": "..."}`
   * - `{"op": "assist", "presetId": "...", "source": "...", "line": 1, "column": 1}` (1-based line & code-point column)
   * - `{"op": "exportSheet", "presetId": "...", "source": "...", "sheetId": "...", "sheetNumber": "...", "format": "dxf"|"svg"|"pdf"}`
   * - `{"op": "exportIfc", "presetId": "...", "source": "..."}`
   * - `{"op": "inspectIfc", "source": "...", "fileName": "...", "strictWarnings": false}`
   * - `{"op": "exportMillwork", "presetId": "...", "source": "...", "cncDialect": "grbl"|"linuxcnc"|"fanuc", "cncBores": false, "cncHoldDown": "tabs"|"onion-skin"|"none"}`
   * - `{"op": "exportBundle", "presetId": "...", "source": "...", "cncDialect": "grbl"|"linuxcnc"|"fanuc", "cncBores": false, "cncHoldDown": "tabs"|"onion-skin"|"none"}`
   * - `{"op": "verify", "presetId": "...", "source": "...", "maxCost": null, "maxMass": null, "strictWarnings": false}`
   *
   * Prints one JSON line to stdout and returns 0 when `ok == true`, else 1.
   */
  @:expose("aec_dispatch") public static function dispatch():Int {
    final payload = input.toString();
    input = StringBuilder();
    final result = dispatchJson(payload);
    println(Json.print(result));
    return isOk(result) ? 0 : 1;
  }

  /** Pure-data JSON command dispatcher usable directly from Wasm-GC, wasm32, and Host tests. */
  public static function dispatchJson(payload:String):JsonValue {
    final parsed = switch Json.parse(payload) {
      case Ok(v): v;
      case Err(e): return AecWebConfigurator.errorJson('Invalid JSON request: $e');
    };
    final obj = switch parsed {
      case Object(o): o;
      default: return AecWebConfigurator.errorJson("Expected JSON object request");
    };
    final op = obj.string("op");
    if (op == null || op == "") return AecWebConfigurator.errorJson('Missing "op" field in request');

    return switch op {
      case "listPresets":
        AecWebConfigurator.listPresets();
      case "evaluatePreset":
        final id = obj.string("presetId");
        id == null ? AecWebConfigurator.errorJson('Missing "presetId"') : AecWebConfigurator.evaluatePreset(id);
      case "evaluateSource":
        final id = obj.string("presetId") ?? "custom";
        final source = obj.string("source");
        source == null
          ? AecWebConfigurator.errorJson('Missing "source"')
          : AecWebConfigurator.evaluateSource(id, source);
      case "setControl":
        final id = obj.string("presetId") ?? "custom";
        final source = obj.string("source");
        final blockId = obj.string("blockId");
        final field = obj.string("field");
        final value = obj.string("value");
        if (source == null || blockId == null || field == null || value == null) {
          AecWebConfigurator.errorJson('setControl requires "source", "blockId", "field", and "value"');
        } else {
          AecWebConfigurator.setControl(id, source, blockId, field, value);
        }
      case "assist":
        final id = obj.string("presetId") ?? "custom";
        final source = obj.string("source");
        final line = obj.int("line") ?? 1;
        final column = obj.int("column") ?? 1;
        source == null
          ? AecWebConfigurator.errorJson('assist requires "source"')
          : AecWebConfigurator.assist(id, source, line, column);
      case "exportSheet":
        final id = obj.string("presetId") ?? "custom";
        final source = obj.string("source");
        final sheetId = obj.string("sheetId");
        final sheetNumber = obj.string("sheetNumber");
        final format = obj.string("format");
        format == null || format.trim() == ""
          ? AecWebConfigurator.errorJson('exportSheet requires "format" ("dxf", "svg", or "pdf")')
          : AecWebConfigurator.exportSheet(id, source, sheetId, sheetNumber, format);
      case "exportIfc":
        final id = obj.string("presetId") ?? "custom";
        final source = obj.string("source");
        AecWebConfigurator.exportIfc(id, source);
      case "inspectIfc":
        final source = obj.string("source");
        final fileName = obj.string("fileName");
        final strictWarnings = obj.bool("strictWarnings") == true;
        source == null
          ? AecWebConfigurator.errorJson('inspectIfc requires "source"')
          : AecWebConfigurator.inspectIfc(source, fileName, strictWarnings);
      case "exportMillwork":
        final id = obj.string("presetId") ?? "custom";
        final source = obj.string("source");
        final cncDialect = obj.string("cncDialect");
        final cncBores = obj.bool("cncBores") == true;
        final cncHoldDown = obj.string("cncHoldDown");
        AecWebConfigurator.exportMillwork(id, source, cncDialect, cncBores, cncHoldDown);
      case "exportBundle":
        final id = obj.string("presetId") ?? "custom";
        final source = obj.string("source");
        final cncDialect = obj.string("cncDialect");
        final cncBores = obj.bool("cncBores") == true;
        final cncHoldDown = obj.string("cncHoldDown");
        AecWebConfigurator.exportBundle(id, source, cncDialect, cncBores, cncHoldDown);
      case "verify":
        final id = obj.string("presetId") ?? "custom";
        final source = obj.string("source");
        final maxCost = obj.number("maxCost");
        final maxMass = obj.number("maxMass");
        final strictWarnings = obj.bool("strictWarnings") == true;
        AecWebConfigurator.verify(id, source, maxCost, maxMass, strictWarnings);
      default:
        AecWebConfigurator.errorJson('Unknown op "$op"');
    };
  }

  static function isOk(value:JsonValue):Bool {
    if (value is Object(obj)) {
      return obj.bool("ok") == true;
    }
    return false;
  }
}
