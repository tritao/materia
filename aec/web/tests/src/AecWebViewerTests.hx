import aec.web.AecWebConfigurator;
import aec.web.AecWebMain;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;

/**
 * Pure-data Host + Wasm32 test suite for the AEC browser viewer & configurator (`aec/web/`).
 *
 * Verifies all 5 canonical buildings (Casa Pátio T1/T2/T3, Casa Serra T3 2-Storey Hip, Warehouse 500):
 * 3D geometry across architecture/openings/interiors/framing/mep layers, 2D floor & roof plan SVGs,
 * zero MEP service clashes, zero PT code failures, positive reconciled BuildingBudget, and live HXON edits.
 */
class AecWebViewerTests {
  static function asObject(value:JsonValue):JsonObject {
    return switch value {
      case Object(o): o;
      default: throw new Exception('Expected JSON object, got $value');
    };
  }

  static function asList(value:JsonValue):Array<JsonValue> {
    return switch value {
      case List(items): items;
      default: throw new Exception('Expected JSON list, got $value');
    };
  }

  static function getBool(obj:JsonObject, key:String):Bool {
    final v = obj.bool(key);
    if (v == null) throw new Exception('Expected bool field "$key"');
    return v;
  }

  static function getString(obj:JsonObject, key:String):String {
    final v = obj.string(key);
    if (v == null) throw new Exception('Expected string field "$key"');
    return v;
  }

  static function getInt(obj:JsonObject, key:String):Int {
    final v = obj.int(key);
    if (v == null) throw new Exception('Expected int field "$key"');
    return v;
  }

  static function getFloat(obj:JsonObject, key:String):Float {
    final v = obj.number(key);
    if (v == null) throw new Exception('Expected float field "$key"');
    return v;
  }

  static function testAllFiveCanonicalBuildingsEvaluateCleanly():Void {
    final list = asObject(AecWebConfigurator.listPresets());
    Expect.that(getBool(list, "ok"));
    final presets = asList(list.field("presets") ?? Null);
    Expect.equal(presets.length, 5);

    for (entry in presets) {
      final p = asObject(entry);
      final id = getString(p, "id");
      final snap = asObject(AecWebConfigurator.evaluatePreset(id));
      Expect.that(getBool(snap, "ok"), 'Preset $id failed: ${snap.string("error") ?? ""}');

      final summary = asObject(snap.field("summary") ?? Null);
      Expect.that(getFloat(summary, "grossAreaM2") > 40.0, '$id grossAreaM2');
      Expect.that(getInt(summary, "storeyCount") >= 1, '$id storeyCount');
      Expect.that(getInt(summary, "wallCount") >= 4, '$id wallCount');
      Expect.that(getInt(summary, "openingCount") >= 4, '$id openingCount');

      // 3D scene has architecture, openings, framing, and MEP geometry.
      final scene = asObject(snap.field("scene") ?? Null);
      final boxes = asList(scene.field("boxes") ?? Null);
      final meshes = asList(scene.field("meshes") ?? Null);
      final pipes = asList(scene.field("pipes") ?? Null);
      Expect.that(boxes.length > 50, '$id boxes');
      Expect.that(meshes.length >= 2, '$id meshes');
      Expect.that(pipes.length >= 5, '$id pipes');

      var hasArch = false;
      var hasOpenings = false;
      var hasFraming = false;
      for (b in boxes) {
        final layer = getString(asObject(b), "layer");
        if (layer == "architecture") hasArch = true;
        else if (layer == "openings") hasOpenings = true;
        else if (layer == "framing") hasFraming = true;
      }
      Expect.that(hasArch, '$id architecture layer');
      Expect.that(hasOpenings, '$id openings layer');
      Expect.that(hasFraming, '$id framing layer');

      // 2D drawings include per-storey floor plan(s) and roof plan SVG.
      final drawings = asList(snap.field("drawings") ?? Null);
      final storeyCount = getInt(summary, "storeyCount");
      var floorPlans = 0;
      var roofPlans = 0;
      for (d in drawings) {
        final doc = asObject(d);
        final kind = getString(doc, "kind");
        final svg = getString(doc, "svg");
        Expect.that(svg.startsWith("<svg "), '$id drawing svg header');
        Expect.that(svg.contains("</svg>"), '$id drawing svg footer');
        if (kind == "floor") floorPlans++;
        else if (kind == "roof") roofPlans++;
      }
      Expect.equal(floorPlans, storeyCount);
      Expect.equal(roofPlans, 1);

      // Engineering report: framing, 0 clashes, 0 PT code failures, positive verified budget.
      final eng = asObject(snap.field("engineering") ?? Null);
      final framing = asObject(eng.field("framing") ?? Null);
      Expect.that(getInt(framing, "totalMembers") > 100, '$id steel members');
      Expect.that(getFloat(framing, "totalKg") > 500.0, '$id steel kg');
      Expect.equal(getInt(framing, "connectionErrors"), 0);

      final clashes = asObject(eng.field("clashes") ?? Null);
      Expect.equal(getInt(clashes, "count"), 0);

      final codesPt = asObject(eng.field("codesPt") ?? Null);
      Expect.equal(getInt(codesPt, "failCount"), 0);
      if (getBool(snap, "isResidential")) {
        Expect.that(getInt(codesPt, "passCount") > 0, '$id codesPt passCount');
      }

      final budget = asObject(eng.field("budget") ?? Null);
      Expect.that(getFloat(budget, "grandTotalIncVat") > 10000.0, '$id grandTotalIncVat');
      final account = asObject(budget.field("account") ?? Null);
      Expect.that(getBool(account, "verified"), '$id account verified');
      Expect.equal(getInt(account, "unresolvedCount"), 0);
      if (getBool(snap, "isResidential")) {
        Expect.that(getBool(budget, "hasRateSheet"), '$id residential rate sheet');
        Expect.that(getFloat(budget, "teamTotalIncVat") > 10000.0, '$id team total');
        Expect.that(getFloat(budget, "hiredTotalIncVat") > getFloat(budget, "teamTotalIncVat"), '$id hired > team');
      }
    }
  }

  static function testLiveHxonEditAndQuickControlUpdatesGeometryAndBudget():Void {
    final base = asObject(AecWebConfigurator.evaluatePreset("housing-t1"));
    Expect.that(getBool(base, "ok"));
    final baseSource = getString(base, "source");
    final baseEng = asObject(base.field("engineering") ?? Null);
    final baseBudget = getFloat(asObject(baseEng.field("budget") ?? Null), "grandTotalIncVat");
    final baseRoofM2 = getFloat(asObject(asObject(baseEng.field("budget") ?? Null).field("quantities") ?? Null),
      "totalRoofAreaM2");

    // 1. Live quick-control edit: raise roof pitch from 20% to 35% on housing-t1 (#f9)
    final pitched = asObject(AecWebConfigurator.setControl("housing-t1", baseSource, "f9", "pitch", "35"));
    Expect.that(getBool(pitched, "ok"), 'Pitch edit failed: ${pitched.string("error") ?? ""}');
    final pitchedEng = asObject(pitched.field("engineering") ?? Null);
    final pitchedBudget = getFloat(asObject(pitchedEng.field("budget") ?? Null), "grandTotalIncVat");
    final pitchedRoofM2 = getFloat(asObject(asObject(pitchedEng.field("budget") ?? Null).field("quantities") ?? Null),
      "totalRoofAreaM2");
    Expect.that(pitchedRoofM2 > baseRoofM2, "Steeper pitch must increase roof surface area");
    Expect.that(pitchedBudget > baseBudget, "Steeper pitch must increase budget");

    // 2. Direct live HXON text edit: deepen Living + kitchen (#a1) from 4200mm to 4600mm
    final editedSource =
      baseSource.replace("use = \"living\"\n      width = #a2.width + #a3.width\n      depth = 4200mm",
      "use = \"living\"\n      width = #a2.width + #a3.width\n      depth = 4600mm");
    Expect.that(editedSource != baseSource);
    final deeper = asObject(AecWebConfigurator.evaluateSource("housing-t1", editedSource));
    Expect.that(getBool(deeper, "ok"), 'Live edit failed: ${deeper.string("error") ?? ""}');
    final baseArea = getFloat(asObject(base.field("summary") ?? Null), "grossAreaM2");
    final deeperArea = getFloat(asObject(deeper.field("summary") ?? Null), "grossAreaM2");
    Expect.that(deeperArea > baseArea + 2.5, "Deeper Living room must increase gross area");

    // 3. Also test quick-control room width edit on Bedroom 1 (#a2)
    final widerBed = asObject(AecWebConfigurator.setControl("housing-t1", baseSource, "a2", "width", "4200mm"));
    Expect.that(getBool(widerBed, "ok"), 'Bedroom width control failed: ${widerBed.string("error") ?? ""}');
    final widerArea = getFloat(asObject(widerBed.field("summary") ?? Null), "grossAreaM2");
    Expect.that(widerArea > baseArea + 4.0, "Wider Bedroom 1 must increase gross area");

    // 4. Invalid HXON returns clean structured error without throwing
    final invalid = asObject(AecWebConfigurator.evaluateSource("housing-t1", "Building \"Broken\" { invalid"));
    Expect.that(!getBool(invalid, "ok"));
    Expect.that(getString(invalid, "error").trim() != "");
  }

  static function testWasmJsonDispatchProtocol():Void {
    final listRes = asObject(AecWebMain.dispatchJson('{"op":"listPresets"}'));
    Expect.that(getBool(listRes, "ok"));
    Expect.equal(getInt(listRes, "count"), 5);

    final evalRes = asObject(AecWebMain.dispatchJson('{"op":"evaluatePreset","presetId":"housing-two-storey-hip"}'));
    Expect.that(getBool(evalRes, "ok"));
    final summary = asObject(evalRes.field("summary") ?? Null);
    Expect.equal(getInt(summary, "storeyCount"), 2);
    Expect.equal(getInt(summary, "stairCount"), 1);
    final encoded = Json.print(Object(evalRes));
    Expect.that(encoded.contains("Casa Serra T3"));

    final badOp = asObject(AecWebMain.dispatchJson('{"op":"unknown"}'));
    Expect.that(!getBool(badOp, "ok"));
  }

  static function main():Int {
    return TestRun.run([
      new TestCase("allFiveCanonicalBuildingsEvaluateCleanly", testAllFiveCanonicalBuildingsEvaluateCleanly),
      new TestCase("liveHxonEditAndQuickControlUpdatesGeometryAndBudget",
        testLiveHxonEditAndQuickControlUpdatesGeometryAndBudget),
      new TestCase("wasmJsonDispatchProtocol", testWasmJsonDispatchProtocol)
    ]);
  }
}
