package tests;

import app.persistence.SceneCodec;
import app.scene.EditorScene;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import materia.cabinetry.CabinetUnits;
import materia.cabinetry.CabinetUnits.CountertopCutoutSpec;
import materia.cabinetry.CabinetUnits.CountertopSpec;
import materia.cabinetry.PanelCnc;
import materia.cabinetry.PanelCnc.HoldDownStrategy;
import materia.cabinetry.PanelCnc.RouterProfile;
import materia.cabinetry.PanelNesting;
import materia.cabinetry.PanelNesting.SheetBoardSpec;
import materia.cabinetry.PanelTargetMesh;
import materia.cabinetry.ui.CabinetryCncExtension;
import materia.machine.process.cnc.StockSimulationSession;
import materia.machine.stock.ui.StockSimulationKind;
import materia.machine.stock.ui.StockSimulationKind.StockSimulationStore;
import materia.machine.stock.ui.StockSimulationRenderContributor;
import materia.project.scene.SceneObjectData;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** The editor's stock-simulation object: scrubbing, colouring, and picking back to G-code. */
class StockSimulationTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function apply(scene:EditorScene, label:String, value:PropertyValue):Void {
    for (descriptor in scene.properties()) {
      if (descriptor.label == label) {
        switch PropertyBinding(descriptor, scene.context()).apply(value) {
          case Rejected(message):
            throw 'Stock simulation property "$label" rejected the edit: $message';
          case Pending(_):
            throw 'An editor property edit stayed pending; scene edits commit at once';
          case Applied, Unchanged:
        }
        return;
      }
    }
    throw 'Missing stock simulation property: $label';
  }

  static function text(scene:EditorScene, label:String):String {
    for (descriptor in scene.properties()) {
      if (descriptor.label
        == label) {
        return switch descriptor.readValue() {
          case PropertyValue.Text(value):
            value;
          case PropertyValue.Int(value):
            '$value';
          case PropertyValue.Enum(value):
            value;
          default:
            throw 'Unexpected value for "$label"';
        };
      }
    }
    throw 'Missing stock simulation property: $label';
  }

  public static function main():Int {
    final scene = EditorScene([]);
    try {
      check(StockSimulationKind.createStockSimulation(scene), "editor adds a stock simulation");
      final id = scene.selectedId;
      final created = scene.object(id);
      check(created != null && created.kind == StockSimulationSession.KIND, "the new object is a stock simulation");
      final simulation = StockSimulationRenderContributor.sessionFor(scene, id);
      check(simulation.moveCount() > 50, "the demo program has moves to simulate");
      check(text(scene, "Moves cut") == '${simulation.moveCount()}',
        "the simulation starts at the program's end");
      check(text(scene, "Rapids through stock") == "0", "the demo program never rapids through stock");
      check(text(scene, "Deepest gouge") == "0 mm", "the demo program does not gouge its part");

      // The block is 60 x 40 mm centred on the object; the pocket floor lies 15 mm left of
      // centre. Rays aim inside a column, off the mesh's quad edges.
      final pocketX = -0.0151;
      final pocketY = 0.0001;
      check(scene.selectAtRay(pocketX, pocketY, 1, 0, 0, -1) == id, "a ray onto the pocket floor hits the stock");
      final picked = text(scene, "Picked surface");
      check(picked.startsWith("Operation 1 · line "), 'the pocket floor names its operation: $picked');
      final lineText = picked.removePrefix("Operation 1 · line ").splitOnce(":")?.before ?? "";
      final line = (switch Int.parse(lineText.trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      check(line != null && line > 1 && line <= simulation.gcode.length, "the picked line is in the program");
      final gAt = picked.find("G");
      check(gAt != null && !gAt.equals(picked.startIndex()), "the picked surface shows its G-code line");
      check(scene.selectAtRay(0.0001, 0.0001, 1, 0, 0, -1) == id, "a ray onto the boss hits the stock");
      check(text(scene, "Picked surface").startsWith("Click"),
        'the boss top is untouched stock: ${text(scene, "Picked surface")}');

      // Scrub back to the start: the same point is uncut.
      apply(scene, "Moves cut", PropertyValue.Int(0));
      check(simulation.position() == 0, "the timeline moves to the start");
      scene.selectAtRay(pocketX, pocketY, 1, 0, 0, -1);
      check(text(scene, "Picked surface").startsWith("Click"), "before any move the pocket is uncut stock");
      apply(scene, "Moves cut", PropertyValue.Int(simulation.moveCount()));

      apply(scene, "Colour by", PropertyValue.Enum("deviation"));
      check(simulation.colorBy == "deviation", "colouring switches to deviation");
      apply(scene, "Colour by", PropertyValue.Enum("operation"));

      final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      {
        defer reopened.dispose();
        final loaded = reopened.object(id);
        check(loaded != null && loaded.kind == StockSimulationSession.KIND
          && StockSimulationRenderContributor.sessionFor(reopened, id).moveCount() == simulation.moveCount(),
          "a saved stock simulation reopens with the same program");
      }
      scene.dispose();

      testExtensionsCodecAndLegacyJobPath();
      testCabinetryUriHelpers();
      testUnresolvedOversizedFallbackClamping();
      testSourceResolverUndoRedoReloadAndSwitcher();
    } catch (error:Exception) {
      scene.dispose();
      println("Stock simulation test failed: " + '$error');
      return 1;
    }
    println("Stock simulation tests passed");
    return 0;
  }

  static function rejects(action:() -> Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  static function testExtensionsCodecAndLegacyJobPath():Void {
    final stock = SceneObjectData {
      id = "stock-ext",
      label = "Stock Ext",
      type = StockSimulationKind.KIND,
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = 0.06,
      height = 0.04,
      depth = 0.02,
      mass = 1.0,
      red = 1.0,
      green = 1.0,
      blue = 1.0,
      visible = true
    };
    stock.setExtension("z.custom", "last");
    stock.setExtension(StockSimulationKind.SOURCE_EXTENSION_KEY, "millwork://sheet/1");
    stock.setExtension("a.custom", "first");
    final encoded = SceneCodec.encode({recordsForSave: () -> [stock]}, null, null, BuiltinSceneValidators.all());
    check(!encoded.contains('"job_path"'), "new scene encoding writes extensions instead of legacy job_path");
    final parsed = Json.parse(encoded).unwrap().asObject() ?? throw "Expected JSON object";
    final objList = parsed.array("objects") ?? throw "Expected objects array";
    final obj0 = objList[0].asObject() ?? throw "Expected encoded stock object";
    final extObj = obj0.field("extensions")?.asObject() ?? throw "Expected extensions object";
    final keys = [for (entry in extObj) entry.name];
    check(keys.length == 3 && keys[0] == "a.custom" && keys[1] == StockSimulationKind.SOURCE_EXTENSION_KEY
      && keys[2] == "z.custom", 'extensions serialize with deterministic sorted keys: $keys');

    final decoded = SceneCodec.decode(encoded, BuiltinSceneValidators.all());
    check(decoded.length == 1, "decoded one stock object");
    check(decoded[0].extension("a.custom") == "first"
      && decoded[0].extension(StockSimulationKind.SOURCE_EXTENSION_KEY) == "millwork://sheet/1"
      && decoded[0].extension("z.custom") == "last", "extensions round-trip cleanly");

    // Removing the last extension clears the map to null.
    decoded[0].setExtension("a.custom", null);
    decoded[0].setExtension(StockSimulationKind.SOURCE_EXTENSION_KEY, null);
    decoded[0].setExtension("z.custom", null);
    check(decoded[0].extensions == null, "removing all extensions normalizes map to null");

    // Legacy "job_path" JSON decodes into extensions["materia.stock.source"].
    function replaceObject(root:JsonObject, replacement:JsonObject):String {
      final rootFields = [for (f in root) if (f.name != "objects") f];
      rootFields.push(JsonField("objects", JsonValue.List([JsonValue.Object(replacement)])));
      return Json.print(JsonValue.Object(JsonObject.of(rootFields)));
    }
    final legacyFields = [for (f in obj0) if (f.name != "extensions") f];
    legacyFields.push(JsonField("job_path", JsonValue.Text("legacy/mount-plate.job.hxon")));
    final legacyDecoded = SceneCodec.decode(replaceObject(parsed, JsonObject.of(legacyFields)),
      BuiltinSceneValidators.all());
    check(legacyDecoded[0].extension(StockSimulationKind.SOURCE_EXTENSION_KEY) == "legacy/mount-plate.job.hxon",
      "legacy job_path maps into extensions[materia.stock.source]");

    // Reject empty extension key, NUL bytes, non-text values, and stock source on non-stock objects.
    function withExt(ext:JsonObject, ?overrideType:String):String {
      final fields = [for (f in obj0) if (f.name != "extensions" && (overrideType == null || f.name != "type")) f];
      if (overrideType != null) fields.push(JsonField("type", JsonValue.Text(overrideType)));
      fields.push(JsonField("extensions", JsonValue.Object(ext)));
      return replaceObject(parsed, JsonObject.of(fields));
    }
    rejects(() -> SceneCodec.decode(withExt(JsonObject.of([JsonField("", JsonValue.Text("x"))])),
      BuiltinSceneValidators.all()),
      "empty extension key rejected");
    rejects(() -> SceneCodec.decode(withExt(JsonObject.of([JsonField("badkey", JsonValue.Text("x"))]))
      .replace('"badkey"', '"bad\\u0000key"'), BuiltinSceneValidators.all()), "NUL in extension key rejected");
    rejects(() -> SceneCodec.decode(withExt(JsonObject.of([JsonField("k", JsonValue.Text("badval"))]))
      .replace('"badval"', '"bad\\u0000val"'), BuiltinSceneValidators.all()), "NUL in extension value rejected");
    rejects(() -> SceneCodec.decode(withExt(JsonObject.of([JsonField("k", JsonValue.Number(42))])),
      BuiltinSceneValidators.all()),
      "non-text extension value rejected");
    rejects(() -> SceneCodec.decode(withExt(JsonObject.of([
      JsonField(StockSimulationKind.SOURCE_EXTENSION_KEY, JsonValue.Text("millwork://sheet/1"))
    ]), "rectangle"), BuiltinSceneValidators.all()), "stock source extension on non-stock object rejected");
  }

  static function testCabinetryUriHelpers():Void {
    check(CabinetryCncExtension.sheetUri(1) == "millwork://sheet/1", "sheetUri(1)");
    check(CabinetryCncExtension.sheetUri(12) == "millwork://sheet/12", "sheetUri(12)");
    check(CabinetryCncExtension.parseSheetIndex("millwork://sheet/1") == 1, "parseSheetIndex(1)");
    check(CabinetryCncExtension.parseSheetIndex("millwork://sheet/12") == 12, "parseSheetIndex(12)");
    check(CabinetryCncExtension.parseSheetIndex("millwork://sheet/0") == null, "rejects sheet 0");
    check(CabinetryCncExtension.parseSheetIndex("millwork://sheet/-3") == null, "rejects negative sheet");
    check(CabinetryCncExtension.parseSheetIndex("millwork://sheet/abc") == null, "rejects non-numeric");
    check(CabinetryCncExtension.parseSheetIndex("millwork://sheet/1/extra") == null, "rejects trailing path");
    check(CabinetryCncExtension.parseSheetIndex("other://sheet/1") == null, "rejects other scheme");
  }

  static function testUnresolvedOversizedFallbackClamping():Void {
    final oversized = SceneObjectData {
      id = "millwork-oversized",
      label = "Millwork Sheet 1 (Plywood 18mm)",
      type = StockSimulationKind.KIND,
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = 2.44,
      height = 1.22,
      depth = 0.018,
      mass = 1.0,
      red = 1.0,
      green = 1.0,
      blue = 1.0,
      visible = true
    };
    oversized.setExtension(StockSimulationKind.SOURCE_EXTENSION_KEY, "millwork://sheet/1");
    final scene = EditorScene([oversized]);
    defer scene.dispose();
    final first = StockSimulationRenderContributor.sessionFor(scene, "millwork-oversized");
    check(!first.customProgram, "unresolved source falls back to demo");
    check(first.width == 0.5 && first.height == 0.5 && Math.abs(first.depth - 0.018) < 1e-9,
      'oversized demo fallback clamps to safe bounds: ${first.width} x ${first.height} x ${first.depth}');
    final second = StockSimulationRenderContributor.sessionFor(scene, "millwork-oversized");
    check(first == second, "clamped demo fallback stays cached across reads");
  }

  static function buildCabinetrySheetSession(lengthMm:Float, widthMm:Float):StockSimulationSession {
    final worktop = CabinetUnits.countertop(CountertopSpec("wt_test", runLengthMm: lengthMm - 200.0,
      baseDepthMm: widthMm - 200.0, thicknessMm: 28.0, backsplashHeightMm: 0.0, cutouts: [
        CountertopCutoutSpec("sink_1", "sink", 150.0, 60.0, 350.0, 280.0)
      ])).unwrap();
    final nesting = PanelNesting.nest(worktop.panels, SheetBoardSpec(lengthMm:, widthMm:,
      thicknessMm: 28.0, kerfMm: 8.0, trimMarginMm: 20.0, grainLocked: true)).unwrap();
    final sheet = nesting.sheets[0];
    final prog = PanelCnc.generateSheet(sheet, RouterProfile(toolDiameterMm: 6.0, cutDepthPerPassMm: 12.0,
      holdDown: HoldDownStrategy.Tabs(2, 12.0, 2.5), spoilboardClearanceMm: 0.2, dialect: "linuxcnc"));
    final targetMesh = PanelTargetMesh.build(sheet);
    return switch StockSimulationSession.fromToolpathProgram(prog.program, 0.004, {
      positions: targetMesh.positions,
      indices: targetMesh.indices
    }) {
      case Ok(session): session;
      case Err(reason): throw 'Failed to build test sheet session: $reason';
    };
  }

  static function testSourceResolverUndoRedoReloadAndSwitcher():Void {
    final scene = EditorScene([]);
    defer scene.dispose();
    var resolvedCalls = 0;
    function installMillworkResolver(target:EditorScene):Void {
      final store = target.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());
      store.registerSourceResolver("millwork://", uri -> {
        final idx = CabinetryCncExtension.parseSheetIndex(uri);
        if (idx == null) return null;
        resolvedCalls++;
        return switch idx {
          case 1: buildCabinetrySheetSession(1400.0, 800.0);
          case 2: buildCabinetrySheetSession(1600.0, 900.0);
          default: null;
        };
      });
      store.registerSourcePropertyProvider("millwork://", (stockScene, id, source, prefix) -> {
        final current = CabinetryCncExtension.parseSheetIndex(source) ?? 1;
        final opts = PropertyDescriptorOptions {
          category = "Simulation",
          recordHistory = false,
          minimum = 1,
          maximum = 2,
          step = 1
        };
        return [PropertyDescriptor(prefix + "millwork-sheet", "Millwork sheet",
          haxeon.ui.properties.PropertyValue.PropertyType.Int, () -> {
            final live = StockSimulationKind.sourceOf(stockScene.sceneObject(id)?.extensions);
            return PropertyValue.Int((live == null ? null : CabinetryCncExtension.parseSheetIndex(live)) ?? current);
          }, (_, value) -> {
          switch value {
            case PropertyValue.Int(nextSheet):
              final uri = CabinetryCncExtension.sheetUri(nextSheet);
              final dims = nextSheet == 1 ? {width: 1.4, height: 0.8, depth: 0.028}
                : {width: 1.6, height: 0.9, depth: 0.028};
              _ = StockSimulationKind.setStockSimulationSource(stockScene, id, uri, dims, 'Millwork Sheet $nextSheet');
            default:
              throw "Expected integer sheet index";
          }
        }, opts)];
      });
    }

    installMillworkResolver(scene);
    final initialSession = buildCabinetrySheetSession(1400.0, 800.0);
    final store = scene.extensions.getOrCreate(StockSimulationStore.SCENE_KEY, () -> StockSimulationStore());
    final uri1 = CabinetryCncExtension.sheetUri(1);
    store.offer(uri1, initialSession);
    defer store.withdraw(uri1);
    check(StockSimulationKind.createStockSimulation(scene, uri1, {width: 1.4, height: 0.8, depth: 0.028},
      "Millwork Sheet 1"),
      "create millwork sheet 1 stock simulation");
    final id = scene.selectedId;
    check(resolvedCalls == 0, "offered session avoids compiling Sheet 1 twice on create");
    check(StockSimulationRenderContributor.sessionFor(scene, id).customProgram, "Sheet 1 is custom program");

    // Undo creation (clears the empty scene!) then Redo creation: resolver must rebuild Sheet 1 without crashing!
    check(scene.document.undo(), "undo millwork stock creation");
    check(scene.object(id) == null, "undo removes the stock object");
    check(scene.document.redo(), "redo millwork stock creation succeeds via source resolver");
    final afterRedo = StockSimulationRenderContributor.sessionFor(scene, id);
    check(resolvedCalls == 1 && afterRedo.customProgram && Math.abs(afterRedo.width - 1.4) < 1e-6,
      "redo rebuilds Sheet 1 via millwork:// resolver");

    // Switch to Sheet 2 via the Inspector property, then Undo back to Sheet 1 and Redo to Sheet 2.
    check(text(scene, "Millwork sheet") == "1", "inspector shows Millwork sheet = 1");
    apply(scene, "Millwork sheet", PropertyValue.Int(2));
    final sheet2 = StockSimulationRenderContributor.sessionFor(scene, id);
    check(sheet2.customProgram && Math.abs(sheet2.width - 1.6) < 1e-6 && text(scene, "Millwork sheet") == "2"
      && scene.object(id)?.label == "Millwork Sheet 2",
      "switching Millwork sheet to 2 updates session, bounds, and label");
    check(scene.document.undo(), "undo sheet switch restores Sheet 1");
    check(Math.abs(StockSimulationRenderContributor.sessionFor(scene, id).width - 1.4) < 1e-6
      && text(scene, "Millwork sheet") == "1", "undo restores Sheet 1");
    check(scene.document.redo(), "redo sheet switch restores Sheet 2");
    check(Math.abs(StockSimulationRenderContributor.sessionFor(scene, id).width - 1.6) < 1e-6
      && text(scene, "Millwork sheet") == "2", "redo restores Sheet 2");

    // Save/Reload round-trip: even when decoded onto a fresh scene with the resolver registered, it rebuilds Sheet 2!
    final savedText = SceneCodec.encode(scene, null, null, BuiltinSceneValidators.all());
    final reloaded = EditorScene([]);
    defer reloaded.dispose();
    installMillworkResolver(reloaded);
    reloaded.replaceObjects(SceneCodec.decode(savedText, BuiltinSceneValidators.all()), id);
    final reloadedSession = StockSimulationRenderContributor.sessionFor(reloaded, id);
    check(reloadedSession.customProgram && Math.abs(reloadedSession.width - 1.6) < 1e-6
      && StockSimulationKind.sourceOf(reloaded.object(id)?.extensions) == "millwork://sheet/2",
      "save/reload restores durable millwork://sheet/2 source and rebuilds session");
  }
}
