package tests;

import CadKit;
import app.Present;
import app.persistence.SceneCodec;
import app.scene.EditorScene;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.ui.SceneCadAdapter;

/**
 * Inline dimension editing with `.part.hxon` round-trip sync through the editor, and zero OCCT handle leaks. The sketch
 * tools themselves are covered by `materia-cad-ui-tests`.
 */
class SketcherWave2Tests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw 'SketcherWave2Tests failed: $message';
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-4):Void {
    check(Math.abs(actual - expected) <= tolerance,
      '$message (expected $expected, got $actual)');
  }

  static function assertNoLeaks(beforeShapes:Int, beforeMeshes:Int, beforeOps:Int, label:String):Void {
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == beforeShapes,
      '$label leaked OCCT shapes: before=$beforeShapes after=${after.get_shapeCount()}');
    check(after.get_meshCount() == beforeMeshes,
      '$label leaked OCCT meshes: before=$beforeMeshes after=${after.get_meshCount()}');
    check(after.get_operationCount() == beforeOps,
      '$label leaked OCCT ops: before=$beforeOps after=${after.get_operationCount()}');
  }

  static function inlineDimensionAndHxonRoundTrip():Void {
    final scene = EditorScene([]);
    defer scene.dispose();
    check(SceneCadAdapter.of(scene).createCadPart() && SceneCadAdapter.of(scene).createSketch(), "Start part sketch");
    final partId = scene.selectedId;

    // Draw a slot via controller and apply to .part.hxon
    check(SceneCadAdapter.of(scene).sketchSetTool("tool:slot"), "Select slot tool");
    SceneCadAdapter.of(scene).sketchPointer(0, 0, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(2, 0, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(1, 20, 0, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("2") && SceneCadAdapter.of(scene).sketchKey("0")
      && SceneCadAdapter.of(scene).sketchKey("Enter"), "Lock slot length 20");
    SceneCadAdapter.of(scene).sketchPointer(1, 10, 4, 0.05);
    check(SceneCadAdapter.of(scene).sketchKey("8") && SceneCadAdapter.of(scene).sketchKey("Enter"),
      "Lock slot width 8");

    // Find slot length dimension & test inline editing + undo/redo
    final snap = Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot());
    final distConstraint = snap.viewConstraints().find(c -> c.kind == "distance")
      ?? throw "Slot missing length distance constraint";
    final distId = distConstraint.id;
    check(SceneCadAdapter.of(scene).sketchBeginDimensionEdit(distId), "Begin inline dimension edit");
    check(SceneCadAdapter.of(scene).sketchKey("3") && SceneCadAdapter.of(scene).sketchKey("0")
      && SceneCadAdapter.of(scene).sketchKey("Enter"),
      "Commit inline length 30");
    check(SceneCadAdapter.of(scene).sketchEditingDimension() == null, "Inline edit closes after Enter");
    near(Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).viewConstraints().find(c -> c.id == distId)?.value
      ?? 0, 30.0,
      "Inline edit updated distance to 30");
    check(SceneCadAdapter.of(scene).sketchUndo(), "Undo inline dimension edit");
    near(Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).viewConstraints().find(c -> c.id == distId)?.value
      ?? 0, 20.0,
      "Undo restored distance to 20");
    check(SceneCadAdapter.of(scene).sketchRedo(), "Redo inline dimension edit");
    near(Present.of(SceneCadAdapter.of(scene).sketchDraftSnapshot()).viewConstraints().find(c -> c.id == distId)?.value
      ?? 0, 30.0,
      "Redo restored distance to 30");

    // Add a regular polygon and an ellipse inside the same sketch & verify .part.hxon round-trip
    check(SceneCadAdapter.of(scene).sketchSetTool("tool:polygon"), "Select polygon tool");
    SceneCadAdapter.of(scene).sketchPointer(0, 60, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(2, 60, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(1, 68, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(0, 68, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(2, 68, 0, 0.05);

    check(SceneCadAdapter.of(scene).sketchSetTool("tool:ellipse"), "Select ellipse tool");
    SceneCadAdapter.of(scene).sketchPointer(0, -40, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(2, -40, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(0, -30, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(2, -30, 0, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(0, -40, 5, 0.05);
    SceneCadAdapter.of(scene).sketchPointer(2, -40, 5, 0.05);

    check(SceneCadAdapter.of(scene).applySelectedSketchEdit(),
      "Apply sketch with slot, polygon, and ellipse to .part.hxon");

    // Round-trip encode/decode through SceneCodec
    final encoded = SceneCodec.encode(scene, null, null, BuiltinSceneValidators.all());
    final loaded = EditorScene(SceneCodec.decode(encoded, BuiltinSceneValidators.all()));
    defer loaded.dispose();
    final loadedFeature =
      SceneCadAdapter.of(loaded).cadSession(partId).document.featureAt(0) as? ConstrainedSketchFeature
      ?? throw "Expected ConstrainedSketchFeature after reload";
    final saved = loadedFeature.solvedSketch() ?? throw "Expected solved sketch after reload";
    final savedSketch = loadedFeature.sketch();
    check(savedSketch.viewEntities().count(e -> e.kind == "arc") == 2, "Slot arcs survived round-trip");
    check(savedSketch.viewEntities().count(e -> e.kind == "ellipse") == 1, "Ellipse survived round-trip");
    check(savedSketch.viewEntities().count(e -> e.kind == "line") == 8,
      "Slot (2) + hexagon (6) lines survived round-trip");
    final savedDist = savedSketch.viewConstraints().find(c -> c.kind == "distance");
    check(savedDist != null, "Slot dimension survived round-trip");
    near(savedDist?.value ?? 0, 30.0, "Reloaded slot length matches inline-edited value 30", 1e-3);
    check(saved.diagnostic.converged, "Reloaded sketch solver converged");
  }

  public static function run():Void {
    final before = CadKit.resourceCountsGetChecked();
    inlineDimensionAndHxonRoundTrip();
    assertNoLeaks(before.get_shapeCount(), before.get_meshCount(), before.get_operationCount(),
      "SketcherWave2Tests");
    println("Sketcher wave 2 tests passed (0 OCCT handle leaks)");
  }
}
