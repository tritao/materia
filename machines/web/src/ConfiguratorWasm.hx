package machines.web;

import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

/**
 * Wasm-GC entry point for the Materia 20-machine pure-data web configurator.
 *
 * Follows Materia's scalar Wasm-GC bridge convention (`docs/runtime/`):
 * the JS host feeds UTF-8/Unicode code points via `char(code)` (a JSON command object),
 * then calls `dispatch()` (or `listMachines()`), and receives one JSON line on stdout.
 */
class ConfiguratorWasm {
  @:processWide("single-threaded Wasm GC configurator session, kept across @:expose calls")
  static final session = ConfiguratorSession();

  static function main():Void {
    ensureReady();
  }

  static function ensureReady():Null<MachineConfigurator> {
    if (session.instance != null) return session.instance;
    if (session.initError != null) return null;
    switch MachineConfigurator.create() {
      case Ok(cfg):
        session.instance = cfg;
        return cfg;
      case Err(e):
        session.initError = e;
        return null;
    }
  }

  /** Append one Unicode code point to the pending JSON request payload. */
  @:expose("cfg_char") public static function char(code:Int):Void {
    session.input.appendChar(code);
  }

  /** Clear any buffered input characters. */
  @:expose("cfg_clear") public static function clear():Void {
    session.input = StringBuilder();
  }

  /** Print the JSON catalog of all 20 machines and return 0 on success, 1 on error. */
  @:expose("cfg_list_machines") public static function listMachines():Int {
    final cfg = ensureReady();
    if (cfg == null) {
      printError(session.initError ?? "Configurator failed to initialize");
      return 1;
    }
    println(Json.print(cfg.listMachines()));
    return 0;
  }

  /**
   * Execute one JSON command buffered via `cfg_char`:
   * - `{"op": "listMachines"}`
   * - `{"op": "openMachine", "machineId": "..."}`
   * - `{"op": "listVariants", "machineId": "..."}`
   * - `{"op": "setVariant", "machineId": "...", "variantId": "..."}`
   * - `{"op": "evaluateJobOverlay", "machineId": "...", "variantId": "...", "paramsJson": "..."}`
   * - `{"op": "exportCam", "machineId": "...", "variantId": "...", "format": "auto"}`
   * - `{"op": "setParam", "machineId": "...", "occId": "...", "paramName": "...", "rawText": "..."}`
   * - `{"op": "setAssemblyParam", "machineId": "...", "paramName": "...", "rawText": "..."}`
   * - `{"op": "setJointValue", "machineId": "...", "jointKey": "...", "value": 150}`
   * - `{"op": "beginDrag", "machineId": "...", "occId": "...", "grabX": 0, "grabY": 0, "grabZ": 0}`
   * - `{"op": "updateDrag", "machineId": "...", "dxMm": 10, "dyMm": 0, "dzMm": 0}`
   * - `{"op": "endDrag", "machineId": "..."}`
   * - `{"op": "resetJoints", "machineId": "..."}`
   * - `{"op": "renderDrawingSvg", "machineId": "..."}`
   * - `{"op": "evaluatePartHxon", "source": "...", "paramsJson": "..."}`
   * - `{"op": "listPartPresets"}`
   * - `{"op": "resetMachine", "machineId": "..."}`
   *
   * Prints one JSON line to stdout and returns 0 when `ok == true`, else 1.
   */
  @:expose("cfg_dispatch") public static function dispatch():Int {
    final payload = session.input.toString();
    session.input = StringBuilder();
    final cfg = ensureReady();
    if (cfg == null) {
      printError(session.initError ?? "Configurator failed to initialize");
      return 1;
    }
    final result = dispatchJson(cfg, payload);
    println(Json.print(result));
    return isOk(result) ? 0 : 1;
  }

  /** Pure-data JSON command dispatcher usable directly from both Wasm-GC and Host tests. */
  public static function dispatchJson(cfg:MachineConfigurator, payload:String):JsonValue {
    final parsed = switch Json.parse(payload) {
      case Ok(v): v;
      case Err(e): return makeError('Invalid JSON request: $e');
    };
    final obj = switch parsed {
      case Object(o): o;
      default: return makeError("Expected JSON object request");
    };
    final op = getString(obj, "op");
    if (op == null || op == "") return makeError('Missing "op" field in request');

    return switch op {
      case "listMachines":
        cfg.listMachines();
      case "openMachine":
        final id = getString(obj, "machineId");
        id == null ? makeError('Missing "machineId"') : cfg.openMachine(id);
      case "listVariants":
        final id = getString(obj, "machineId");
        id == null ? makeError('Missing "machineId"') : cfg.listVariants(id);
      case "setVariant":
        final id = getString(obj, "machineId");
        if (id == null) {
          makeError('Missing "machineId"');
        } else {
          cfg.setVariant(id, getString(obj, "variantId"));
        }
      case "evaluateJobOverlay":
        final id = getString(obj, "machineId");
        if (id == null) {
          makeError('Missing "machineId"');
        } else {
          final paramsJson = getString(obj, "paramsJson");
          cfg.evaluateJobOverlay(id, getString(obj, "variantId"), paramsJson);
        }
      case "exportCam":
        final id = getString(obj, "machineId");
        if (id == null) {
          makeError('Missing "machineId"');
        } else {
          cfg.exportCam(id, getString(obj, "variantId"), getString(obj, "format"));
        }
      case "setParam":
        final id = getString(obj, "machineId");
        final occId = getString(obj, "occId");
        final paramName = getString(obj, "paramName");
        final rawText = getString(obj, "rawText");
        if (id == null || occId == null || paramName == null || rawText == null) {
          makeError('setParam requires "machineId", "occId", "paramName", and "rawText"');
        } else {
          cfg.setParam(id, occId, paramName, rawText);
        }
      case "setAssemblyParam":
        final id = getString(obj, "machineId");
        final paramName = getString(obj, "paramName");
        final rawText = getString(obj, "rawText");
        if (id == null || paramName == null || rawText == null) {
          makeError('setAssemblyParam requires "machineId", "paramName", and "rawText"');
        } else {
          cfg.setAssemblyParam(id, paramName, rawText);
        }
      case "setJointValue":
        final id = getString(obj, "machineId");
        final jointKey = getString(obj, "jointKey");
        final value = getNumber(obj, "value");
        if (id == null || jointKey == null || value == null) {
          makeError('setJointValue requires "machineId", "jointKey", and numeric "value"');
        } else {
          cfg.setJointValue(id, jointKey, value);
        }
      case "beginDrag":
        final id = getString(obj, "machineId");
        final occId = getString(obj, "occId");
        if (id == null || occId == null) {
          makeError('beginDrag requires "machineId" and "occId"');
        } else {
          cfg.beginDrag(id, occId, getNumber(obj, "grabX"), getNumber(obj, "grabY"), getNumber(obj, "grabZ"));
        }
      case "updateDrag":
        final id = getString(obj, "machineId");
        final dx = getNumber(obj, "dxMm");
        final dy = getNumber(obj, "dyMm");
        final dz = getNumber(obj, "dzMm");
        if (id == null || dx == null || dy == null || dz == null) {
          makeError('updateDrag requires "machineId", "dxMm", "dyMm", and "dzMm"');
        } else {
          cfg.updateDrag(id, dx, dy, dz);
        }
      case "endDrag":
        final id = getString(obj, "machineId");
        id == null ? makeError('Missing "machineId"') : cfg.endDrag(id);
      case "resetJoints":
        final id = getString(obj, "machineId");
        id == null ? makeError('Missing "machineId"') : cfg.resetJoints(id);
      case "renderDrawingSvg":
        final id = getString(obj, "machineId");
        id == null ? makeError('Missing "machineId"') : cfg.renderDrawingSvg(id);
      case "evaluatePartHxon":
        final source = getString(obj, "source");
        if (source == null) {
          makeError('evaluatePartHxon requires "source"');
        } else {
          cfg.evaluatePartHxon(source, getString(obj, "paramsJson"));
        }
      case "listPartPresets":
        cfg.listPartPresets();
      case "resetMachine":
        final id = getString(obj, "machineId");
        id == null ? makeError('Missing "machineId"') : cfg.resetMachine(id);
      case "evaluateAssembly":
        final source = getString(obj, "source");
        if (source == null) {
          makeError('Missing "source"');
        } else {
          final jointsField = obj.field("joints");
          var overrides:Null<Map<String, Float>> = null;
          if (jointsField != null) {
            if (jointsField is Object(jObj)) {
              final map = Map<String, Float>();
              for (f in jObj) {
                switch f.value {
                  case Number(n): map.set(f.name, n);
                  case Integer(i): map.set(f.name, i.toFloat());
                  default:
                }
              }
              overrides = map;
            }
          }
          cfg.evaluateAssembly(source, overrides);
        }
      default:
        makeError('Unknown op "$op"');
    };
  }

  static function getString(obj:JsonObject, key:String):Null<String> {
    return obj.string(key);
  }

  static function getNumber(obj:JsonObject, key:String):Null<Float> {
    return obj.number(key);
  }

  static function isOk(value:JsonValue):Bool {
    if (value is Object(obj)) {
      return obj.bool("ok") == true;
    }
    return false;
  }

  static function makeError(message:String):JsonValue {
    return Object(JsonObject.of([
      JsonField("ok", Bool(false)),
      JsonField("error", Text(message))
    ]));
  }

  static function printError(message:String):Void {
    println(Json.print(makeError(message)));
  }
}

/** The pending request, the configurator once made, and why it could not be. */
private class ConfiguratorSession {
  public var input = StringBuilder();
  public var instance:Null<MachineConfigurator> = null;
  public var initError:Null<String> = null;

  public function new() {}
}
