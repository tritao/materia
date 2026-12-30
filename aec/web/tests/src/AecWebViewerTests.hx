import aec.web.AecWebConfigurator;
import aec.web.AecWebMain;
import std.encoding.Base64;
import std.json.Json;
import std.json.JsonField;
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
      default: throw Exception('Expected JSON object, got $value');
    };
  }

  static function asList(value:JsonValue):Array<JsonValue> {
    return switch value {
      case List(items): items;
      default: throw Exception('Expected JSON list, got $value');
    };
  }

  static function getBool(obj:JsonObject, key:String):Bool {
    final v = obj.bool(key);
    if (v == null) throw Exception('Expected bool field "$key"');
    return v;
  }

  static function getString(obj:JsonObject, key:String):String {
    final v = obj.string(key);
    if (v == null) throw Exception('Expected string field "$key"');
    return v;
  }

  static function getInt(obj:JsonObject, key:String):Int {
    final v = obj.int(key);
    if (v == null) throw Exception('Expected int field "$key"');
    return v;
  }

  static function getFloat(obj:JsonObject, key:String):Float {
    final v = obj.number(key);
    if (v == null) throw Exception('Expected float field "$key"');
    return v;
  }

  static function testAllFiveCanonicalBuildingsEvaluateCleanly():Void {
    final list = asObject(AecWebConfigurator.listPresets());
    Expect.that(getBool(list, "ok"));
    final presets = asList(list.field("presets") ?? Null);
    Expect.equal(presets.length, 6);

    for (entry in presets) {
      final p = asObject(entry);
      final id = getString(p, "id");
      final kind = getString(p, "kind");
      if (kind == "site") continue;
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
        final drawingKind = getString(doc, "kind");
        final svg = getString(doc, "svg");
        Expect.that(svg.startsWith("<svg "), '$id drawing svg header');
        Expect.that(svg.contains("</svg>"), '$id drawing svg footer');
        if (drawingKind == "floor") floorPlans++;
        else if (drawingKind == "roof") roofPlans++;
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
    Expect.equal(getInt(listRes, "count"), 6);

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

  static function testHxonAssistCompletionsHoverSymbolsAndDiagnostics():Void {
    // 1. Canonical Casa Pátio T2: 0 diagnostics + rich #id symbol outline.
    final t2Eval = asObject(AecWebConfigurator.evaluatePreset("housing-t2"));
    Expect.that(getBool(t2Eval, "ok"));
    final t2Source = getString(t2Eval, "source");

    final t2Assist = asObject(AecWebMain.dispatchJson(Json.print(Object(JsonObject.of([
      JsonField("op", Text("assist")),
      JsonField("presetId", Text("housing-t2")),
      JsonField("source", Text(t2Source)),
      JsonField("line", Integer(1)),
      JsonField("column", Integer(1))
    ])))));
    Expect.that(getBool(t2Assist, "ok"));
    Expect.equal(asList(t2Assist.field("diagnostics") ?? Null).length, 0);
    final symbols = asList(t2Assist.field("symbols") ?? Null);
    Expect.that(symbols.length >= 3, "Casa Pátio T2 should expose #id symbols");
    var foundBuilding = false;
    for (s in symbols) {
      final sym = asObject(s);
      Expect.that(getInt(sym, "line") >= 1);
      if (getString(sym, "kind") == "Building") foundBuilding = true;
    }
    Expect.that(foundBuilding, "Symbol outline should include root Building block");

    // 2. Top-level completion on empty document suggests Building.
    final rootAssist = asObject(AecWebConfigurator.assist("custom", "", 1, 1));
    Expect.that(getBool(rootAssist, "ok"));
    final rootComps = asList(rootAssist.field("completions") ?? Null);
    Expect.that(rootComps.exists(c -> getString(asObject(c), "label") == "Building"),
      "Empty document should suggest top-level Building block");

    // 3. Inside a space block: schema completions (width/depth/door/window), hover doc, and symbolAtCursor.
    final sample = 'Building "Demo" #b1 {\n'
      + '  level "Ground" #l1 {\n'
      + '    space "Living" #s1 {\n'
      + '      use = "living"\n'
      + '      width = 4000mm\n'
      + '      \n'
      + '    }\n'
      + '  }\n'
      + '}\n';
    final insideSpace = asObject(AecWebConfigurator.assist("custom", sample, 6, 7));
    Expect.that(getBool(insideSpace, "ok"));
    final spaceComps = asList(insideSpace.field("completions") ?? Null);
    Expect.that(spaceComps.exists(c -> getString(asObject(c), "label") == "depth"),
      "Inside space block should suggest depth field");
    Expect.that(spaceComps.exists(c -> getString(asObject(c), "label") == "door"),
      "Inside space block should suggest door child block");
    final symAtCursor = asObject(insideSpace.field("symbolAtCursor") ?? Null);
    Expect.equal(getString(symAtCursor, "id"), "s1");
    Expect.equal(getString(symAtCursor, "kind"), "space");

    // 4. Hover doc on `width = 4000mm` (line 5, col 8).
    final hoverWidth = asObject(AecWebConfigurator.assist("custom", sample, 5, 8));
    Expect.that(getBool(hoverWidth, "ok"));
    final hoverObj = asObject(hoverWidth.field("hover") ?? Null);
    Expect.that(getString(hoverObj, "title").contains("width"), "Hover title should mention width");
    Expect.that(getString(hoverObj, "doc").trim() != "", "Hover doc should be non-empty");

    // 5. Intentional syntax error and intentional schema error both produce structured diagnostics.
    final syntaxBad = asObject(AecWebConfigurator.assist("custom", 'Building "Broken" #b1 {\n  invalid\n', 2, 3));
    Expect.that(getBool(syntaxBad, "ok"));
    final syntaxDiags = asList(syntaxBad.field("diagnostics") ?? Null);
    Expect.that(syntaxDiags.length >= 1, "Syntax error must report diagnostic");
    final d0 = asObject(syntaxDiags[0]);
    Expect.equal(getString(d0, "severity"), "error");
    Expect.that(getInt(d0, "line") >= 1);
    Expect.that(getString(d0, "message").trim() != "");

    final schemaBadSrc = 'Building "BadField" #b1 {\n'
      + '  level "Ground" #l1 {\n'
      + '    space "Living" #s1 {\n'
      + '      bogusField = 123\n'
      + '    }\n'
      + '  }\n'
      + '}\n';
    final schemaBad = asObject(AecWebConfigurator.assist("custom", schemaBadSrc, 4, 7));
    Expect.that(getBool(schemaBad, "ok"));
    final schemaDiags = asList(schemaBad.field("diagnostics") ?? Null);
    Expect.that(schemaDiags.length >= 1, "Unknown schema field must report diagnostic");
  }

  static function testExportSheetDxfAndSvgAcrossCanonicalBuildings():Void {
    for (presetId in ["housing-t2", "housing-two-storey-hip"]) {
      final eval = asObject(AecWebConfigurator.evaluatePreset(presetId));
      Expect.that(getBool(eval, "ok"));
      final drawings = asList(eval.field("drawings") ?? Null);
      Expect.that(drawings.length >= 2);
      final firstFloor = asObject(drawings[0]);
      final sheetId = getString(firstFloor, "id");
      final sheetNumber = getString(firstFloor, "number");

      // Export DXF R12 via JSON op
      final dxfRes =
        asObject(AecWebMain.dispatchJson('{"op":"exportSheet","presetId":"$presetId","sheetId":"$sheetId","format":"dxf"}'));
      Expect.that(getBool(dxfRes, "ok"), '$presetId DXF export failed: ${dxfRes.string("error") ?? ""}');
      Expect.equal(getString(dxfRes, "mimeType"), "application/dxf");
      Expect.that(getString(dxfRes, "filename").endsWith(".dxf"), '$presetId DXF filename');
      final dxf = getString(dxfRes, "content");
      Expect.that(dxf.contains("AC1009"), '$presetId DXF AC1009 header');
      Expect.that(dxf.contains("ENTITIES"), '$presetId DXF ENTITIES section');
      Expect.that(dxf.contains("\nARC\n") || dxf.contains("\nCIRCLE\n"),
        '$presetId DXF should contain native ARC/CIRCLE door swings');

      // Export SVG via sheetNumber fallback
      final svgRes =
        asObject(AecWebMain.dispatchJson('{"op":"exportSheet","presetId":"$presetId","sheetNumber":"$sheetNumber","format":"svg"}'));
      Expect.that(getBool(svgRes, "ok"), '$presetId SVG export failed: ${svgRes.string("error") ?? ""}');
      Expect.equal(getString(svgRes, "mimeType"), "image/svg+xml");
      Expect.that(getString(svgRes, "filename").endsWith(".svg"), '$presetId SVG filename');
      final svg = getString(svgRes, "content");
      Expect.that(svg.startsWith("<svg ") && svg.contains("</svg>"), '$presetId valid SVG');

      // Export PDF/A-2b via JSON op (base64-encoded pure-Haxe SheetPdf bytes)
      final pdfRes =
        asObject(AecWebMain.dispatchJson('{"op":"exportSheet","presetId":"$presetId","sheetId":"$sheetId","format":"pdf"}'));
      Expect.that(getBool(pdfRes, "ok"), '$presetId PDF export failed: ${pdfRes.string("error") ?? ""}');
      Expect.equal(getString(pdfRes, "mimeType"), "application/pdf");
      Expect.equal(getString(pdfRes, "encoding"), "base64");
      Expect.that(getString(pdfRes, "filename").endsWith(".pdf"), '$presetId PDF filename');
      final decodedPdf = switch Base64.decode(getString(pdfRes, "content")) {
        case Ok(bytes): bytes;
        case Err(e): throw Exception('$presetId PDF base64 decode failed: $e');
      };
      Expect.that(decodedPdf.length > 1000, '$presetId PDF byte length');
      final pdfAscii = bytesToLatin1(decodedPdf);
      Expect.that(pdfAscii.startsWith("%PDF-1.7"), '$presetId PDF-1.7 header');
      Expect.that(pdfAscii.contains("OutputIntent"), '$presetId PDF OutputIntent');
      Expect.that(pdfAscii.contains("GTS_PDFA1"), '$presetId PDF GTS_PDFA1');
      Expect.that(pdfAscii.contains("pdfaid:part"), '$presetId PDF XMP pdfaid:part');
    }

    // Unsupported format returns structured ok=false
    final badFmt =
      asObject(AecWebMain.dispatchJson('{"op":"exportSheet","presetId":"housing-t2","sheetNumber":"A101","format":"bmp"}'));
    Expect.that(!getBool(badFmt, "ok"));
  }

  static function testExportIfcAcrossCanonicalBuildings():Void {
    for (presetId in ["housing-t2", "housing-two-storey-hip"]) {
      final ifcRes = asObject(AecWebMain.dispatchJson('{"op":"exportIfc","presetId":"$presetId"}'));
      Expect.that(getBool(ifcRes, "ok"), '$presetId IFC4 export failed: ${ifcRes.string("error") ?? ""}');
      Expect.equal(getString(ifcRes, "format"), "ifc");
      Expect.equal(getString(ifcRes, "mimeType"), "application/x-step");
      Expect.equal(getString(ifcRes, "encoding"), "utf-8");
      Expect.that(getString(ifcRes, "filename").endsWith(".ifc"), '$presetId IFC4 filename');
      final ifc = getString(ifcRes, "content");
      Expect.that(ifc.contains("ISO-10303-21;"), '$presetId IFC4 ISO-10303-21 header');
      Expect.that(ifc.contains("FILE_SCHEMA(('IFC4'))"), '$presetId IFC4 schema');
      Expect.that(ifc.contains("IFCBUILDINGSTOREY"), '$presetId IFCBUILDINGSTOREY');
      Expect.that(ifc.contains("IFCWALL"), '$presetId IFCWALL');
      Expect.that(ifc.contains("IFCROOF"), '$presetId IFCROOF');
      Expect.that(ifc.contains("IFCSLAB"), '$presetId IFCSLAB');
      Expect.that(ifc.contains("END-ISO-10303-21;"), '$presetId IFC4 footer');
    }

    // Unknown preset without source returns structured ok=false
    final badIfc = asObject(AecWebMain.dispatchJson('{"op":"exportIfc","presetId":"does-not-exist"}'));
    Expect.that(!getBool(badIfc, "ok"));
  }

  static function testInspectIfcRoundTripAndInvalidInput():Void {
    // Export Casa Pátio T2 to IFC4, then inspect it offline via `inspectIfc` op.
    final exported = asObject(AecWebMain.dispatchJson('{"op":"exportIfc","presetId":"housing-t2"}'));
    Expect.that(getBool(exported, "ok"));
    final ifcText = getString(exported, "content");
    final reqJson = Json.print(Object(JsonObject.of([
      JsonField("op", Text("inspectIfc")),
      JsonField("source", Text(ifcText)),
      JsonField("fileName", Text("housing-t2.ifc"))
    ])));
    final inspected = asObject(AecWebMain.dispatchJson(reqJson));
    Expect.that(getBool(inspected, "ok"), 'inspectIfc failed on housing-t2.ifc');
    Expect.that(getBool(inspected, "parsed"));
    Expect.equal(getString(inspected, "schema"), "IFC4");
    Expect.equal(getInt(inspected, "errorCount"), 0);
    Expect.that(getInt(inspected, "entityCount") > 20);
    Expect.that(getInt(inspected, "elementCount") > 10);
    Expect.equal(asList(inspected.field("storeyNames") ?? Null).length, 1);
    final counts = asList(inspected.field("elementCounts") ?? Null);
    Expect.that(counts.exists(entry -> {
      final obj = asObject(entry);
      return getString(obj, "entityType") == "IFCWALL" && getInt(obj, "count") > 0;
    }), "Expected IFCWALL count > 0");
    final meshes = asList(inspected.field("meshes") ?? Null);
    Expect.that(meshes.length > 0, "Expected inspectIfc to return 3D display meshes");

    // Negative test: missing source returns ok=false.
    final missing = asObject(AecWebMain.dispatchJson('{"op":"inspectIfc"}'));
    Expect.that(!getBool(missing, "ok"));

    // Negative test: invalid STEP text fails validation with error diagnostics.
    final invalid = asObject(AecWebMain.dispatchJson('{"op":"inspectIfc","source":"NOT A STEP FILE"}'));
    Expect.that(!getBool(invalid, "ok"));
    Expect.that(getInt(invalid, "errorCount") >= 1);
    Expect.that(asList(invalid.field("diagnostics") ?? Null).length >= 1);
  }

  static function testVerifySiteMillworkAndHandoverBundle():Void {
    // 1. Multi-building Site preset evaluates cleanly with 3D scene and BuildingVerify report.
    final siteEval = asObject(AecWebConfigurator.evaluatePreset("plot-two-houses-warehouse"));
    Expect.that(getBool(siteEval, "ok"), 'Site eval failed: ${siteEval.string("error") ?? ""}');
    Expect.equal(getString(siteEval, "kind"), "site");
    final siteObj = asObject(siteEval.field("site") ?? Null);
    Expect.equal(getInt(siteObj, "buildingCount"), 3);
    final siteScene = asObject(siteEval.field("scene") ?? Null);
    Expect.that(asList(siteScene.field("boxes") ?? Null).length > 100);
    Expect.that(asList(siteScene.field("meshes") ?? Null).length >= 4);

    final siteVerify = asObject(AecWebMain.dispatchJson('{"op":"verify","presetId":"plot-two-houses-warehouse"}'));
    Expect.that(getBool(siteVerify, "ok"));
    Expect.equal(getString(siteVerify, "kind"), "site");
    Expect.equal(asList(siteVerify.field("checks") ?? Null).length, 3);

    // 2. Building verify op enforces optional maxCost / maxMass thresholds cleanly.
    final t2Verify = asObject(AecWebMain.dispatchJson('{"op":"verify","presetId":"housing-t2"}'));
    Expect.that(getBool(t2Verify, "ok"));
    Expect.equal(getString(t2Verify, "kind"), "building");
    Expect.that(getBool(t2Verify, "passed"), 'Expected housing-t2 verify pass: ${t2Verify.string("summary") ?? ""}');
    Expect.equal(asList(t2Verify.field("checks") ?? Null).length, 5);

    final t2OverBudget =
      asObject(AecWebMain.dispatchJson('{"op":"verify","presetId":"housing-t2","maxCost":1000}'));
    Expect.that(getBool(t2OverBudget, "ok"));
    Expect.that(!getBool(t2OverBudget, "passed"), "Expected maxCost=1000 to fail verify");

    final badCeiling =
      asObject(AecWebMain.dispatchJson('{"op":"verify","presetId":"housing-t2","maxCost":-5}'));
    Expect.that(!getBool(badCeiling, "ok"));

    // 3. Millwork export op on Casa Pátio T2 produces CSVs and valid nested CNC sheet DXFs.
    final mwRes = asObject(AecWebMain.dispatchJson('{"op":"exportMillwork","presetId":"housing-t2"}'));
    Expect.that(getBool(mwRes, "ok"), 'exportMillwork failed: ${mwRes.string("error") ?? ""}');
    Expect.that(getBool(mwRes, "hasMillwork"));
    Expect.that(getInt(mwRes, "unitCount") >= 4);
    Expect.that(getInt(mwRes, "panelCount") > 20);
    Expect.that(getInt(mwRes, "sheetCount") >= 3);
    final mwFiles = asList(mwRes.field("files") ?? Null);
    Expect.that(mwFiles.exists(f -> getString(asObject(f), "name") == "cut-list.csv"));
    Expect.that(mwFiles.exists(f -> getString(asObject(f), "name") == "hardware-bom.csv"));
    Expect.that(mwFiles.exists(f -> getString(asObject(f), "name") == "mep-audit.csv"));
    final partLabelsFile = mwFiles.find(f -> getString(asObject(f), "name") == "part-labels.csv");
    Expect.that(partLabelsFile != null, "Expected part-labels.csv in exportMillwork");
    Expect.that(getString(asObject(partLabelsFile ?? Null), "content")
      .startsWith("sheet_index,panel_id,unit_id,label,material,thickness_mm,width_mm,height_mm,rotated,"
      + "edge_banding,tape_mm,drill_count,dado_count\n"));
    Expect.that(mwFiles.exists(f -> getString(asObject(f), "name").endsWith(".dxf")));

    // 3b. Optional CNC G-code dialect appends cnc/cnc-summary.csv (zero kerf warnings) and per-sheet .nc programs.
    final mwGrbl =
      asObject(AecWebMain.dispatchJson('{"op":"exportMillwork","presetId":"housing-t2","cncDialect":"grbl"}'));
    Expect.that(getBool(mwGrbl, "ok"), 'exportMillwork grbl failed: ${mwGrbl.string("error") ?? ""}');
    Expect.equal(getString(mwGrbl, "cncDialect"), "grbl");
    Expect.equal(getString(mwGrbl, "cncHoldDown"), "tabs");
    Expect.that(!getBool(mwGrbl, "cncBores"));
    final mwGrblFiles = asList(mwGrbl.field("files") ?? Null);
    final grblSheetCount = getInt(mwGrbl, "sheetCount");
    Expect.equal(mwGrblFiles.length, 4 + grblSheetCount + 1 + grblSheetCount);
    final cncSummary = mwGrblFiles.find(f -> getString(asObject(f), "name") == "cnc/cnc-summary.csv");
    Expect.that(cncSummary != null, "Expected cnc/cnc-summary.csv in GRBL millwork export");
    final cncSummaryText = getString(asObject(cncSummary ?? Null), "content");
    Expect.that(cncSummaryText.startsWith("sheet_index,filename,material,thickness_mm,dialect,panel_count,cutout_count,dado_count,drill_count,"
      + "hinge_bore_count,pass_count,"));
    Expect.that(cncSummaryText.contains(",grbl,"));
    Expect.that(!cncSummaryText.contains("kerf"), "Expected CNC-safe kerf with zero kerf warnings");
    final firstNc = mwGrblFiles.find(f -> getString(asObject(f), "name").endsWith(".nc"));
    Expect.that(firstNc != null, "Expected at least one .nc G-code file");
    Expect.that(getString(asObject(firstNc ?? Null), "content").contains("G21 G90 G17 G61"));

    // 3c. cncBores=true + cncHoldDown="onion-skin" emits multi-tool T2/T3 and onion-skin rough/skim depths without tabs.
    final mwShop =
      asObject(AecWebMain.dispatchJson('{"op":"exportMillwork","presetId":"housing-t2","cncDialect":"linuxcnc","cncBores":true,"cncHoldDown":"onion-skin"}'));
    Expect.that(getBool(mwShop, "ok"), 'exportMillwork onion-skin failed: ${mwShop.string("error") ?? ""}');
    Expect.that(getBool(mwShop, "cncBores"));
    Expect.equal(getString(mwShop, "cncHoldDown"), "onion-skin");
    final mwShopFiles = asList(mwShop.field("files") ?? Null);
    Expect.that(mwShopFiles.exists(f -> {
      final o = asObject(f);
      return getString(o, "name").endsWith(".nc") && getString(o, "content").contains("T2 M6");
    }), "Expected T2 5 mm drill tool change when cncBores=true");
    Expect.that(mwShopFiles.exists(f -> {
      final o = asObject(f);
      return getString(o, "name").endsWith(".nc") && getString(o, "content").contains("T3 M6");
    }), "Expected T3 35 mm hinge tool change when cncBores=true");
    Expect.that(mwShopFiles.exists(f -> {
      final o = asObject(f);
      final name = getString(o, "name");
      final content = getString(o, "content");
      return name.endsWith(".nc") && name.contains("carcass-18mm")
        && content.contains("Z-17.7") && content.contains("Z-18.2") && !content.contains("Z-15.5");
    }), "Expected 0.3 mm onion-skin rough/skim depths and zero holding tabs");

    final mwBadDialect =
      asObject(AecWebMain.dispatchJson('{"op":"exportMillwork","presetId":"housing-t2","cncDialect":"bogus"}'));
    Expect.that(!getBool(mwBadDialect, "ok"), "Expected invalid cncDialect to fail exportMillwork");

    final mwBadHoldDown =
      asObject(AecWebMain.dispatchJson('{"op":"exportMillwork","presetId":"housing-t2","cncDialect":"linuxcnc","cncHoldDown":"bogus"}'));
    Expect.that(!getBool(mwBadHoldDown, "ok"), "Expected invalid cncHoldDown to fail exportMillwork");

    // 4. Client-side PKZIP handover bundle op for building and site.
    final bundleRes = asObject(AecWebMain.dispatchJson('{"op":"exportBundle","presetId":"housing-t2"}'));
    Expect.that(getBool(bundleRes, "ok"), 'exportBundle failed: ${bundleRes.string("error") ?? ""}');
    Expect.equal(getString(bundleRes, "format"), "zip");
    Expect.equal(getString(bundleRes, "mimeType"), "application/zip");
    Expect.equal(getString(bundleRes, "encoding"), "base64");
    Expect.that(getString(bundleRes, "filename").endsWith(".zip"));
    final zipNames = [for (n in asList(bundleRes.field("files") ?? Null)) switch n {
      case Text(t): t;
      default: "";
    }];
    Expect.that(zipNames.contains("README.txt"));
    Expect.that(zipNames.contains("verify.json"));
    Expect.that(zipNames.contains("drawings.pdf"));
    Expect.that(zipNames.contains("model.ifc"));
    Expect.that(zipNames.contains("budget.csv"));
    Expect.that(zipNames.contains("check.json"));
    Expect.that(zipNames.contains("millwork/cut-list.csv"));
    Expect.that(zipNames.contains("millwork/hardware-bom.csv"));
    Expect.that(zipNames.contains("millwork/part-labels.csv"));
    Expect.that(!zipNames.exists(n -> n.startsWith("millwork/cnc/")));
    final ifcSelfCheck = asObject(bundleRes.field("ifcValidation") ?? Null);
    Expect.that(getBool(ifcSelfCheck, "ok"), "Expected handover bundle IFC self-check to pass");
    Expect.equal(getString(ifcSelfCheck, "schema"), "IFC4");
    Expect.equal(getInt(ifcSelfCheck, "errorCount"), 0);
    final zipBytes = switch Base64.decode(getString(bundleRes, "content")) {
      case Ok(bytes): bytes;
      case Err(e): throw Exception('Bundle base64 decode failed: $e');
    };
    Expect.equal(zipBytes.length, getInt(bundleRes, "byteLength"));
    Expect.equal(zipBytes.get(0), 0x50); // 'P'
    Expect.equal(zipBytes.get(1), 0x4B); // 'K'
    Expect.equal(zipBytes.get(2), 0x03);
    Expect.equal(zipBytes.get(3), 0x04);

    // 4b. Handover bundle with optional cncDialect="grbl" + cncHoldDown="onion-skin" appends millwork/cnc/* programs.
    final cncBundleRes =
      asObject(AecWebMain.dispatchJson('{"op":"exportBundle","presetId":"housing-t2","cncDialect":"grbl","cncHoldDown":"onion-skin"}'));
    Expect.that(getBool(cncBundleRes, "ok"), 'cnc exportBundle failed: ${cncBundleRes.string("error") ?? ""}');
    Expect.equal(getString(cncBundleRes, "cncDialect"), "grbl");
    Expect.equal(getString(cncBundleRes, "cncHoldDown"), "onion-skin");
    final cncZipNames = [for (n in asList(cncBundleRes.field("files") ?? Null)) switch n {
      case Text(t): t;
      default: "";
    }];
    Expect.that(cncZipNames.contains("millwork/cnc/cnc-summary.csv"),
      "Expected millwork/cnc/cnc-summary.csv in GRBL handover bundle");
    final cncNcCount = cncZipNames.count(n -> n.startsWith("millwork/cnc/") && n.endsWith(".nc"));
    Expect.equal(cncNcCount, getInt(mwRes, "sheetCount"));
    Expect.equal(cncZipNames.length, zipNames.length + 1 + cncNcCount);
    Expect.that(getInt(cncBundleRes, "byteLength") > getInt(bundleRes, "byteLength"));

    final badCncBundle =
      asObject(AecWebMain.dispatchJson('{"op":"exportBundle","presetId":"housing-t2","cncDialect":"bogus"}'));
    Expect.that(!getBool(badCncBundle, "ok"), "Expected invalid cncDialect to fail exportBundle");

    final badHoldDownBundle =
      asObject(AecWebMain.dispatchJson('{"op":"exportBundle","presetId":"housing-t2","cncDialect":"grbl","cncHoldDown":"bogus"}'));
    Expect.that(!getBool(badHoldDownBundle, "ok"), "Expected invalid cncHoldDown to fail exportBundle");

    final siteBundle =
      asObject(AecWebMain.dispatchJson('{"op":"exportBundle","presetId":"plot-two-houses-warehouse"}'));
    Expect.that(getBool(siteBundle, "ok"), 'site exportBundle failed: ${siteBundle.string("error") ?? ""}');
    Expect.that(getInt(siteBundle, "fileCount") >= 5);
  }

  static function bytesToLatin1(bytes:std.bytes.Bytes):String {
    final buf = std.text.StringBuilder();
    for (i in 0...bytes.length) {
      final b = bytes.get(i);
      buf.appendChar(b >= 32 && b < 127 ? b : 32);
    }
    return buf.toString();
  }

  static function main():Int {
    return TestRun.run([
      TestCase("allFiveCanonicalBuildingsEvaluateCleanly", testAllFiveCanonicalBuildingsEvaluateCleanly),
      TestCase("liveHxonEditAndQuickControlUpdatesGeometryAndBudget",
        testLiveHxonEditAndQuickControlUpdatesGeometryAndBudget),
      TestCase("wasmJsonDispatchProtocol", testWasmJsonDispatchProtocol),
      TestCase("hxonAssistCompletionsHoverSymbolsAndDiagnostics",
        testHxonAssistCompletionsHoverSymbolsAndDiagnostics),
      TestCase("exportSheetDxfAndSvgAcrossCanonicalBuildings", testExportSheetDxfAndSvgAcrossCanonicalBuildings),
      TestCase("exportIfcAcrossCanonicalBuildings", testExportIfcAcrossCanonicalBuildings),
      TestCase("inspectIfcRoundTripAndInvalidInput", testInspectIfcRoundTripAndInvalidInput),
      TestCase("verifySiteMillworkAndHandoverBundle", testVerifySiteMillworkAndHandoverBundle)
    ]);
  }
}
