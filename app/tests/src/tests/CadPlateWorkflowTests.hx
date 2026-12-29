package tests;

import CadKit;
import app.Present;
import app.core.ui.PerspectiveCamera;
import app.persistence.SceneCodec;
import app.project.ProjectDocumentSession;
import app.scene.EditorScene;
import materia.cad.Shape;
import materia.cad.parametric.EvaluationCancelled;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.TopologyReference;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.scene.CadBracketModel;
import materia.cad.scene.CadPlateModel;
import materia.cad.scene.CadPlateModel.CadPlateParameters;
import materia.cad.sketch.SketchConstraint;
import materia.cad.ui.CadDocumentSession;
import materia.cad.ui.CadFeatureEditing;
import materia.cad.ui.CadReferenceRepair;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.spatial.Degrees;
import materia.spatial.Millimetres;

/** End-to-end parametric plate edit, history, persistence, and interchange. */
class CadPlateWorkflowTests {
  /** The suite runs from either the repository root or app/tests; artifacts stay in this worktree. */
  static function artifactRoot():String {
    final repository = std.fs.Files.metadata("cad/haxeon.toml").isOk() ? "." : "../..";
    if (!std.fs.Files.metadata(repository + "/cad/haxeon.toml").isOk())
      throw "Cannot locate the CAD test worktree";
    final root = std.fs.Files.canonical(repository).unwrap().toString() + "/app/build";
    if (!std.fs.Files.metadata(root).isOk()) std.fs.Files.createDirectory(root).unwrap();
    return root;
  }
  static function check(value:Bool, message:String):Void if (!value) throw message;
  static function object(scene:EditorScene,
      id:String):app.scene.EditorScene.EditorSceneObject return Present.of(scene.object(id));
  static function near(actual:Float,
      expected:Float, message:String):Void nearWithin(actual, expected, 0.00001, message);

  static function nearWithin(actual:Float, expected:Float, tolerance:Float,
      message:String):Void check(Math.abs(actual - expected) < tolerance,
    message + " (expected " + expected + ", got " + actual + ")");

  static function extrusionDepth(feature:ExtrudeFeature):Float {
    if (feature.amount == null) throw "test extrusion has no depth parameter";
    return feature.amount.value;
  }

  static function parameter(scene:EditorScene, name:String):Float {
    final values:CadPlateParameters = scene.cad.cadParameters(scene.selectedId);
    return switch name {
      case CadPlateModel.WIDTH:
        values.width;
      case CadPlateModel.HEIGHT:
        values.height;
      case CadPlateModel.THICKNESS:
        values.thickness;
      case CadPlateModel.HOLE_DIAMETER:
        values.holeDiameter;
      case CadPlateModel.HOLE_X:
        values.holeX;
      case CadPlateModel.HOLE_Y:
        values.holeY;
      default:
        throw "Unknown CAD parameter";
    };
  }

  /**
   * Reference dimensions in the sketch draft (plan C5.2): the height made a reference shows its measured value
   * read-only and frees a degree of freedom; made driving again it keeps that value.
   */
  static function checkReferenceDimension(scene:EditorScene):Void {
    final height = scene.cad.sketchDraftSolution();
    if (height == null) throw "the draft has no solution";
    final measuredHeight = height.y("p2") - height.y("p1");
    check((toggle(scene, "Reference height (measured)", true)).isApplied(),
      "the height can become a reference");
    check(Present.of(scene.cad.sketchEditSummary()).contains("1 degree"),
      'a reference height frees the rectangle: ${scene.cad.sketchEditSummary()}');
    final row = [for (descriptor in scene.properties()) if (descriptor.label == "Reference height") descriptor];
    check(row.length == 1 && row[0].readOnly, "the reference height is shown read-only");
    final shown = switch (row[0].readValue()) {
      case PropertyValue.Float(value):
        value;
      default:
        -1.0;
    };
    near(shown, Math.abs(measuredHeight), "and shows the measured height");

    // Soft drag (plan C5.3): with the height measured, dragging the top corner stretches the rectangle.
    final before = scene.cad.sketchDraftSolution();
    if (before == null) throw "the draft has no solution";
    final top = before.point("p2");
    final bottom = before.point("p1");
    check(scene.cad.sketchDraftPointNear(top[0] + 0.01, top[1], 0.1) == "p2", "a press near a corner finds it");
    check(scene.cad.beginSketchDraftPointDrag("p2"), "the corner can be dragged");
    check(scene.cad.dragSketchDraftPoint(top[0] + 3, top[1] + 4), "the drag solves");
    final dragging = scene.cad.sketchDraftSolution();
    if (dragging == null) throw "the drag has no solution";
    near(dragging.y("p2"), top[1] + 4, "the corner rises with the cursor");
    near(dragging.x("p2"), top[0], "but stays on its vertical edge");
    near(dragging.y("p1"), bottom[1], "the bottom corner stays put");
    scene.cad.endSketchDraftPointDrag(false);
    final restored = scene.cad.sketchDraftSolution();
    if (restored == null) throw "the cancelled drag left no solution";
    near(restored.y("p2"), top[1], "a cancelled drag restores the draft");
    check(scene.cad.beginSketchDraftPointDrag("p2") && scene.cad.dragSketchDraftPoint(top[0], top[1] + 4),
      "drag again");
    scene.cad.endSketchDraftPointDrag(true);
    final kept = scene.cad.sketchDraftSnapshot();
    if (kept == null) throw "the kept drag left no draft";
    near([for (point in kept.points()) if (point.id == "p2") point.y][0],
      top[1] + 4,
      "a finished drag becomes the draft");

    check((toggle(scene, "Reference height (measured)", false)).isApplied(), "and driving again");
    check(Present.of(scene.cad.sketchEditSummary()).contains("0 degrees of freedom"),
      'which fixes the rectangle again: ${scene.cad.sketchEditSummary()}');
  }

  static function toggle(scene:EditorScene, label:String, value:Bool):PropertyEditResult {
    for (descriptor in scene.properties()) {
      if (descriptor.label == label) {
        return PropertyBinding(descriptor,
          scene.context()).apply(PropertyValue.Bool(value));
      }
    }
    throw "Missing CAD inspector property: " + label;
  }

  static function edit(scene:EditorScene, label:String, value:Float):PropertyEditResult {
    for (descriptor in scene.properties()) {
      if (descriptor.label == label) {
        return PropertyBinding(descriptor,
          scene.context()).apply(PropertyValue.Float(value));
      }
    }
    throw "Missing CAD inspector property: " + label;
  }

  static function emptyCadPartWorkflow():Void {
    final scene = EditorScene([]);
    defer scene.dispose();
    check(scene.cad.createCadPart(), "editor creates a generic empty CAD part");
    final id = scene.selectedId;
    check(object(scene, id).kind == "cad-part", "empty CAD part has its own persistent object kind");
    final session = scene.cad.cadSession(id);
    check(session.document.featureCount() == 0 && session.document.outputFeatureOrNull() == null,
      "new CAD part starts with no features or selected output");
    check(session.geometry().vertexCount() == 0, "empty CAD part publishes an empty render resource");

    final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    defer reopened.dispose();
    final restoredId = reopened.selectedId;
    check(object(reopened, restoredId).kind == "cad-part" && reopened.cad.cadSession(restoredId).document.featureCount()
      == 0 && reopened.cad.cadSession(restoredId).document.outputFeatureOrNull() == null,
      "empty authored CAD documents survive editor save and reopen");
  }

  static function sketchCreationWorkflow():Void {
    final scene = EditorScene([]);
    defer scene.dispose();
    check(scene.cad.createCadPart(), "create a CAD part for sketch authoring");
    final id = scene.selectedId;
    check(scene.cad.createSketch(), "start a new sketch draft in an empty part");
    check(scene.cad.hasActiveSketchEdit()
      && Present.of(scene.cad.sketchEditSummary()).contains("empty")
      && scene.cad.cadSession(id).document.featureCount() == 0,
      "an empty sketch remains a transient draft without creating an invalid feature");
    check(!scene.cad.canApplySelectedSketchEdit(), "an empty draft cannot be applied as a profile");
    final editor = scene.cad.sketchEditor();
    final revision = scene.cad.cadSession(id).revision;
    var rejected = false;
    try scene.cad.applySelectedSketchEdit() catch (_:Exception) rejected = true;
    check(rejected && editor != null && scene.cad.sketchEditor() == editor
      && scene.cad.cadSession(id).revision == revision
      && scene.cad.cadSession(id).document.featureCount() == 0, "failed Apply keeps the unpublished draft editable");
    check(!scene.cad.addSketchDraftRectangleBetween(4, 5, 4, 15), "a zero-width viewport rectangle is ignored");
    check(scene.cad.addSketchDraftRectangleBetween(3, 4, -17, 24),
      "draw a rectangle by dragging between arbitrary workplane points");
    final drawn = scene.cad.sketchDraftSnapshot();
    final drawnSolution = scene.cad.sketchDraftSolution();
    check(drawn != null && drawn.points().length == 4 && drawn.entities().length == 4
      && drawn.constraints().length == 7 && drawnSolution != null && scene.cad.canApplySelectedSketchEdit(),
      "the drawn rectangle becomes a solved, fully constrained profile");
    near(Present.of(drawnSolution).x("rect1.p0"), -17, "dragged rectangle preserves its lower-left point");
    near(Present.of(drawnSolution).y("rect1.p0"), 4, "dragged rectangle preserves its lower-left point height");
    near(Present.of(drawnSolution).x("rect1.p1") - Present.of(drawnSolution).x("rect1.p0"),
      20,
      "dragged rectangle width follows the pointer span");
    near(Present.of(drawnSolution).y("rect1.p2") - Present.of(drawnSolution).y("rect1.p1"),
      20,
      "dragged rectangle height follows the pointer span");
    check(scene.cad.clearSketchDraft(), "clear an interactively drawn sketch before starting another profile");
    check(scene.cad.addSketchDraftRectangle(), "add starter geometry to the empty draft");
    check(scene.cad.canApplySelectedSketchEdit()
      && Present.of(scene.cad.sketchEditSummary()).contains("0 degrees of freedom"),
      "the draft exposes solver state and enables apply after it forms a closed profile");
    check(edit(scene, "Dimension width", 30).isApplied(),
      "starter sketch width can be edited before the feature is created");
    checkReferenceDimension(scene);
    check(scene.cad.applySelectedSketchEdit(), "apply the created sketch draft");
    final feature = cast(scene.cad.cadSession(id).document.featureAt(0), ConstrainedSketchFeature);
    near(feature.dimension("width").value, 30, "applied sketch width is authored in the document");
    check(object(scene, id).depth >= 0.000001,
      "planar sketch dimensions stay serializable: " + object(scene, id).depth);
    check(scene.cad.cadSession(id).collisionBounds == null && !scene.cad.hasCollisionBody(id),
      "a part showing only a sketch profile has no collision body");

    final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    {
      defer reopened.dispose();
      final restored = cast(reopened.cad.cadSession(id).document.featureAt(0), ConstrainedSketchFeature);
      near(restored.dimension("width").value, 30, "created sketch dimensions survive editor save and reopen");
    }
    check(scene.treeSelectionKey() == id + ":feature:0" && scene.cad.beginSelectedSketchEdit(),
      "an applied sketch can reopen as a separate transient draft");
    check(edit(scene, "Dimension width", 32).isApplied(),
      "an existing sketch dimension can be edited in the draft");
    final pendingEditReload = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    {
      defer pendingEditReload.dispose();
      final persistedFeature = cast(pendingEditReload.cad.cadSession(id).document.featureAt(0),
        ConstrainedSketchFeature);
      var pendingWidth:Float = -1;
      final pendingDraft = pendingEditReload.cad.sketchDraftSnapshot();
      if (pendingDraft == null) throw "reopened existing sketch draft is missing";
      for (constraint in pendingDraft.constraints()) {
        if (constraint.id == "width") pendingWidth = constraint.value;
      }
      check(pendingEditReload.cad.hasActiveSketchEdit() && pendingEditReload.treeSelectionKey() == id + ":feature:0"
        && persistedFeature.dimension("width").value == 30 && pendingWidth == 32,
        "save and reopen retain an unapplied edit separately from the evaluated feature");
    }
    check(scene.cad.applySelectedSketchEdit(), "apply the existing sketch edit");
    near(feature.dimension("width").value, 32, "applied edit updates the authored dimension");
    check(scene.document.undo(), "undo sketch dimension edit");
    near(feature.dimension("width").value, 30, "undo restores the previous sketch width");
    check(scene.document.redo(), "redo sketch dimension edit");
    near(feature.dimension("width").value, 32, "redo restores the edited sketch width");
    check(scene.document.undo() && scene.document.undo(), "undo the dimension edit and sketch creation");
    check(scene.cad.cadSession(id).document.outputFeatureOrNull() == null,
      "undoing the only sketch restores the empty part output");

    check(scene.cad.createSketch(), "create another sketch after undoing feature creation");
    check(scene.treeSelectionKey() == id
      && scene.cad.hasActiveSketchEdit() && scene.cad.addSketchDraftRectangle() && scene.cad.applySelectedSketchEdit(),
      "a new draft can be applied after an earlier feature was undone");
    check(scene.treeSelectionKey() == id + ":feature:1",
      "tree selection retains stable document indexes across inactive undone nodes");
    check(scene.treeSelectionKey() == id + ":feature:1" && scene.cad.beginSelectedSketchEdit(),
      "the second sketch can be reopened for a draft");
    check(scene.cad.clearSketchDraft() && !scene.cad.canApplySelectedSketchEdit(),
      "clearing sketch geometry returns to an unappliable empty draft");
    scene.cad.cancelSelectedSketchEdit();
  }

  static function sketchDraftPersistenceWorkflow():Void {
    final file = "/tmp/cadkit-sketch-draft-roundtrip.scene";
    if (std.fs.Files.metadata(file).isOk()) std.fs.Files.delete(file).unwrap();
    final session = ProjectDocumentSession();
    try {
      var scene = session.scene;
      check(scene.cad.createCadPart(), "create a part for draft persistence");
      final id = scene.selectedId;
      check(scene.cad.createSketch() && session.isDirty(), "starting an empty sketch marks the editor document dirty");
      session.save(file);
      check(!session.isDirty(), "saving an empty sketch draft establishes a savepoint");
      session.open(file);
      scene = session.scene;
      check(scene.selectedId == id && scene.cad.hasActiveSketchEdit()
        && scene.cad.cadSession(id).document.featureCount() == 0 && !scene.cad.canApplySelectedSketchEdit(),
        "an empty, unappliable sketch draft survives save and reopen");

      check(scene.cad.addSketchDraftRectangleBetween(1, 2, 11, 8) && session.isDirty(),
        "editing a restored draft marks the document dirty");
      session.save(file);
      session.open(file);
      scene = session.scene;
      final restoredDraft = Present.of(scene.cad.sketchDraftSnapshot());
      final restoredSolution = scene.cad.sketchDraftSolution();
      check(scene.cad.hasActiveSketchEdit() && scene.cad.canApplySelectedSketchEdit()
        && restoredDraft.points().length == 4
        && restoredSolution != null && scene.cad.cadSession(id).document.featureCount() == 0,
        "saved draft geometry reopens as an isolated, solved profile");
      near(Present.of(restoredSolution).x("rect1.p0"), 1, "saved draft retains its workplane position");
      near(Present.of(restoredSolution).y("rect1.p0"), 2, "saved draft retains its workplane position");

      check(scene.cad.cancelSelectedSketchEdit() && session.isDirty(),
        "cancelling a saved draft marks its removal for persistence");
      session.save(file);
      session.open(file);
      check(!session.scene.cad.hasActiveSketchEdit() && !session.isDirty(),
        "saving a cancelled draft removes its checkpoint on reopen");
    } catch (error:Exception) {
      session.dispose();
      if (std.fs.Files.metadata(file).isOk()) std.fs.Files.delete(file).unwrap();
      throw error;
    }
    session.dispose();
    if (std.fs.Files.metadata(file).isOk()) std.fs.Files.delete(file).unwrap();
  }

  static function sheetEditorWorkflow():Void {
    final scene = EditorScene([]);
    final file = artifactRoot() + "/sheet-editor-p2.dxf";
    try {
      check(scene.cad.createCadPart() && scene.cad.createSketch() && scene.cad.addSketchDraftRectangle(),
        "start an editor sheet sketch");
      final id = scene.selectedId;
      check(edit(scene, "Dimension width", 55).isApplied(), "set P2 web width");
      check(edit(scene, "Dimension height", 120).isApplied(), "set P2 web length");
      check(scene.cad.applySelectedSketchEdit(), "publish P2 base profile");
      final stock = materia.cad.sheetmetal.SheetDemoParts.materialA();
      check(scene.cad.sheetAuthoring.materialId == "" && scene.cad.sheetAuthoring.kFactor == "",
        "the editor requires an explicit material identity and bend rule");
      check(CadFeatureEditing.createSheetBase(scene.cad, stock), "create a sheet base with explicit stock");
      check(CadFeatureEditing.selectedSheetFeature(scene.cad) != null, "sheet selection is typed");
      check(edit(scene, "Sheet thickness", 1.2).isApplied(), "edit sheet thickness in inspector");
      check(edit(scene, "Sheet thickness", 1.5).isApplied(), "restore P2 stock thickness");
      check(scene.selectAtRay(0.1, 0.05, -0.00075, -1, 0, 0) == id, "pick P2 right wall-side face");
      check(CadFeatureEditing.createSheetFlange(scene.cad, Millimetres.of(37.5), Degrees.of(90.0).toRadians(),
        Millimetres.of(1.0)),
        "bend first P2 flange through editor");
      check(scene.selectAtRay(-0.1, 0.05, -0.00075, 1, 0, 0) == id, "pick P2 left wall-side face");
      check(CadFeatureEditing.createSheetFlange(scene.cad, Millimetres.of(37.5), Degrees.of(90.0).toRadians(),
        Millimetres.of(1.0)),
        "bend second P2 flange through editor");
      check(CadFeatureEditing.selectedSheetBends(scene.cad).length == 2, "P2 exposes two sorted bend records");
      final output = CadFeatureEditing.selectedSheetFeature(scene.cad);
      if (output == null) throw "P2 has no selected sheet output";
      final graph = output.sheet();
      final foldedBounds = graph.evaluate(graph.folded()).bounds();
      nearWithin(foldedBounds.maxX - foldedBounds.minX, 60, 0.00001, "P2 outside width");
      nearWithin(foldedBounds.maxY - foldedBounds.minY, 120, 0.00001, "P2 length");
      nearWithin(foldedBounds.maxZ - foldedBounds.minZ, 40, 0.00001, "P2 outside height");
      check(edit(scene, "Flange length", 42).isApplied(), "edit flange length in inspector");
      check(edit(scene, "Flange length", 37.5).isApplied(), "restore P2 flange length");
      final encoded = scene.cad.currentCadGraph(id);
      CadFeatureEditing.setSelectedSheetFlatView(scene.cad, true);
      check(scene.cad.cadSession(id).sheetFlatView && scene.cad.currentCadGraph(id) == encoded,
        "flat view leaves authored graph unchanged");
      final flatShape = scene.cad.cadSession(id).copyPublishedShape();
      {
        defer flatShape.close();
        final bounds = flatShape.bounds();
        nearWithin(bounds.get_max().get_z() - bounds.get_min().get_z(),
          1.5,
          0.00001,
          "flat viewport has stock thickness");
      }
      CadFeatureEditing.exportSelectedSheet(scene.cad, file);
      check(std.fs.Files.readText(file).unwrap().contains("AC1009")
        && std.fs.Files.readText(file).unwrap().contains("BEND_UP"),
        "editor exports P2 DXF with bend layer");
      CadFeatureEditing.setSelectedSheetFlatView(scene.cad, false);
      check(!scene.cad.cadSession(id).sheetFlatView && scene.cad.currentCadGraph(id) == encoded,
        "folded view restores without authoring changes");
    } catch (error:Exception) {
      scene.dispose();
      if (std.fs.Files.metadata(file).isOk()) std.fs.Files.delete(file).unwrap();
      throw error;
    }
    scene.dispose();
    if (std.fs.Files.metadata(file).isOk()) std.fs.Files.delete(file).unwrap();
  }

  static function sketchExtrusionWorkflow():Void {
    final scene = EditorScene([]);
    defer scene.dispose();
    check(scene.cad.createCadPart(), "create a CAD part for extrusion authoring");
    final id = scene.selectedId;
    check(scene.cad.createSketch(), "create a sketch to extrude");
    check(scene.cad.addSketchDraftRectangle(), "draw a rectangular extrusion profile");
    check(edit(scene, "Dimension width", 30).isApplied(), "edit the sketch before extrusion");
    check(scene.cad.applySelectedSketchEdit(), "apply the sketch before extrusion");
    check(scene.cad.canCreateExtrusion(), "a selected solved sketch offers an extrusion action");
    check(scene.cad.createExtrusion(), "extrude the selected sketch into a solid");
    final extrusion = cast(scene.cad.cadSession(id).document.featureAt(1), ExtrudeFeature);
    nearWithin(scene.cad.cadSession(id).document.result().volume(),
      6000,
      0.001,
      "default extrusion uses the authored sketch dimensions");
    check(edit(scene, "Extrusion depth", 12).isApplied(),
      "extrusion depth can be edited from its feature inspector");
    near(extrusionDepth(extrusion), 12, "extrusion depth edit updates the authored feature");
    nearWithin(scene.cad.cadSession(id).document.result().volume(),
      7200,
      0.001,
      "editing extrusion depth recomputes the solid");

    final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    {
      defer reopened.dispose();
      check(reopened.cad.cadSession(id).document.featureCount() == 2,
        "sketch and extrusion survive editor save and reopen");
      nearWithin(reopened.cad.cadSession(id).document.result().volume(),
        7200,
        0.001,
        "reopened extrusion has the same expected solid volume");
    }
    check(scene.document.undo(), "undo extrusion depth edit");
    near(extrusionDepth(extrusion), 10, "undo restores the default extrusion depth");
    check(scene.document.redo(), "redo extrusion depth edit");
    near(extrusionDepth(extrusion), 12, "redo restores the edited extrusion depth");
    check(scene.document.undo() && scene.document.undo(), "undo depth edit then extrusion creation");
    check(!extrusion.active
      && scene.cad.cadSession(id).document.outputFeatureOrNull() == scene.cad.cadSession(id).document.featureAt(0),
      "undoing extrusion restores the sketch as the active output");
    check(scene.cad.cadFeatureNameAt(id, 1) == "Inactive · extrude",
      "feature tree keeps the stable index of an undone extrusion");
    check(scene.document.redo() && scene.document.redo(), "redo extrusion then its depth edit");
    near(extrusionDepth(extrusion), 12, "redo restores the complete extrusion edit sequence");
  }

  static function faceSketchPocketWorkflow():Void {
    final scene = EditorScene([]);
    var step = "create part";
    try {
      check(scene.cad.createCadPart(), "create an editable part for a face-supported pocket");
      final id = scene.selectedId;
      step = "create base sketch";
      check(scene.cad.createSketch(), "create the base profile");
      check(scene.cad.addSketchDraftRectangle(), "draw the base profile");
      check(scene.cad.applySelectedSketchEdit(), "apply the base profile");
      step = "create base extrusion";
      check(scene.cad.createExtrusion(), "create the base solid");
      nearWithin(scene.cad.cadSession(id).document.result().volume(),
        4000, 0.001, "base extrusion has the expected volume");

      step = "select support face";
      check(scene.selectAtRay(0, 0, 1, 0, 0, -1) == id, "ray selection identifies a face on the new solid");
      check(scene.cad.canCreateFaceSketch(), "a selected solid face offers a face sketch");
      step = "create attached sketch";
      check(scene.cad.createFaceSketch() && scene.cad.hasActiveSketchEdit(),
        "face sketch starts in the constrained sketch editor");
      check(!scene.cad.canCreatePocket(), "an unfinished face sketch cannot create a pocket");
      step = "apply attached sketch";
      check(scene.cad.applySelectedSketchEdit(), "apply the face sketch while retaining the solid output");
      check(scene.cad.cadSession(id).document.outputFeatureOrNull() == scene.cad.cadSession(id).document.featureAt(1),
        "face sketch remains an input while the base solid stays visible");
      step = "create pocket";
      check(scene.cad.canCreatePocket() && scene.cad.createPocket(), "a solved face sketch creates a through pocket");
      nearWithin(scene.cad.cadSession(id).document.result().volume(),
        3640,
        0.001,
        "through pocket removes the authored sketch area through the solid");

      step = "edit upstream sketch";
      check(scene.selectTreeKey(id + ":feature:0") && scene.cad.beginSelectedSketchEdit(),
        "the upstream base sketch remains editable after pocket creation");
      step = "change upstream dimension";
      check(edit(scene, "Dimension width", 24).isApplied(),
        "upstream sketch dimensions can change below a face-supported pocket");
      step = "recompute downstream pocket";
      check(scene.cad.applySelectedSketchEdit(), "publish the upstream dimension change");
      nearWithin(scene.cad.cadSession(id).document.result().volume(),
        4440,
        0.001,
        "the selected support face follows its extrusion when the base width changes");
      check(scene.document.undo(), "undo the upstream sketch edit");
      nearWithin(scene.cad.cadSession(id).document.result().volume(),
        3640,
        0.001,
        "undo restores the previous pocket result");
      check(scene.document.redo(), "redo the upstream sketch edit");
      nearWithin(scene.cad.cadSession(id).document.result().volume(),
        4440,
        0.001,
        "redo recomputes the face-supported pocket");

      step = "save and reopen";
      final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      defer reopened.dispose();
      final document = reopened.cad.cadSession(id).document;
      check(document.featureCount() == 4, "base, face sketch, and pocket survive save and reopen");
      nearWithin(document.result().volume(),
        4440,
        0.001,
        "saved face reference rebuilds the same pocket after reopen");
    } catch (error:Exception) {
      scene.dispose();
      var detail:Exception = error;
      while ((detail is materia.cad.parametric.RecomputeError)) {
        detail =
          cast(detail, materia.cad.parametric.RecomputeError).cause;
      }
      throw "face sketch pocket workflow failed at " + step + ": " + detail.message;
    }
    scene.dispose();
  }

  static function supportFaceRepairWorkflow():Void {
    final scene = EditorScene([]);
    var step = "create a face-supported sketch";
    try {
      check(scene.cad.createCadPart(), "create an editable part for support-reference repair");
      final id = scene.selectedId;
      check(scene.cad.createSketch() && scene.cad.addSketchDraftRectangle() && scene.cad.applySelectedSketchEdit(),
        "create the base sketch");
      check(scene.cad.createExtrusion(), "create the source solid");
      check(scene.selectAtRay(0, 0, 1, 0, 0, -1) == id && scene.cad.createFaceSketch(),
        "create a sketch attached to a selected planar face");
      check(scene.cad.applySelectedSketchEdit(), "apply the attached sketch");
      final feature = cast(scene.cad.cadSession(id).document.featureAt(2), ConstrainedSketchFeature);
      final support = feature.support;
      final sourceReference:TopologyReference = Present.of(feature.supportFaceReference);
      if (support == null || sourceReference == null
        || sourceReference.currentShape() == null) {
        throw "attached sketch has no support face to copy";
      }
      // Exercise the genuinely unresolved case: this attached sketch has no
      // geometric fallback recipe, so undo must restore the unresolved identity.
      final repairTarget = ConstrainedSketchFeature(feature.sketch(), {
        support: support,
        xDirection: feature.supportXDirection,
        offset: feature.supportOffset,
        flipped: feature.supportFlipped,
        face: sourceReference.currentShape()
      });
      scene.cad.cadSession(id).perform(owner -> {
        owner.document.add(repairTarget);
        owner.document.recompute();
      });
      check(scene.selectTreeKey(id + ":feature:3"), "select the attached sketch without a fallback recipe");
      final reference:TopologyReference = Present.of(repairTarget.supportFaceReference);
      if (reference == null || !reference.isResolved()) throw "attached sketch did not store a resolved face identity";

      // Model a saved reference whose original support face disappeared. The UI must
      // require an explicit replacement pick before it allows the authored repair.
      final broken = TopologyFingerprint.fromData({
        kind: CadKit.ShapeKind.Face,
        surfaceKind: CadKit.SurfaceKind.Plane,
        curveKind: CadKit.CurveKind.Unknown,
        x: 1000000000.0,
        y: 1000000000.0,
        z: 1000000000.0,
        dx: 0.0,
        dy: 0.0,
        dz: 1.0,
        measure: 1.0
      });
      reference.restore(null, broken, ReferenceState.Unresolved);
      check(CadReferenceRepair.selectedSketchSupportStatus(scene.cad) != null
        && !CadReferenceRepair.canRepairSelectedSketchSupportFace(scene.cad),
        "broken support identity is explained and cannot be repaired without selecting a face");

      step = "select a replacement face";
      check(scene.selectAtRay(0, 0, 1,
        0, 0, -1) == id && scene.treeSelectionKey() == id + ":feature:3"
        && CadReferenceRepair.canRepairSelectedSketchSupportFace(scene.cad),
        "picking a replacement face keeps the target sketch selected for repair");
      // TN9: the generic list offers the pick for any reference of the right kind, and names it in words.
      final pickIssues = CadReferenceRepair.selectedReferenceIssues(scene.cad);
      check(pickIssues.length == 1 && pickIssues[0].pickable && pickIssues[0].kind == "face",
        "the picked face can repair the broken reference: " + '$pickIssues');
      final picked = CadReferenceRepair.selectedElementLabel(scene.cad);
      final arrowAt = picked?.find("\u203A");
      check(picked != null && arrowAt != null && !arrowAt.equals(picked.startIndex()),
        "the picked face reads as words: " + picked);
      step = "repair the support face";
      check(CadReferenceRepair.repairSelectedSketchSupportFace(scene.cad) && reference.isResolved(),
        "repair rebinds the sketch to the explicit face selection");
      final repairedFingerprint = reference.fingerprintData();
      check(scene.document.undo()
        && reference.state == ReferenceState.Unresolved && reference.fingerprintData().x == broken.x,
        "project undo restores the prior unresolved reference identity");
      check(scene.document.redo() && reference.isResolved() && reference.fingerprintData().x == repairedFingerprint.x
        && reference.fingerprintData().y == repairedFingerprint.y
        && reference.fingerprintData().z == repairedFingerprint.z,
        "project redo reapplies the selected support identity");

      step = "save and reopen the repaired face reference";
      final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      defer reopened.dispose();
      final restored = cast(reopened.cad.cadSession(id).document.featureAt(3), ConstrainedSketchFeature);
      final restoredReference:TopologyReference = Present.of(restored.supportFaceReference);
      check(restoredReference != null && restoredReference.isResolved(),
        "the repaired face identity survives save and reopen");
      check(restored.workplane() != null, "the reopened face sketch keeps its support workplane");
    } catch (error:Exception) {
      scene.dispose();
      throw "support-face repair workflow failed at " + step + ": " + '$error';
    }
    scene.dispose();
  }

  /**
    A document that loads with a sketch whose support face was split (plans/TOPOLOGICAL_NAMING.md, TN5): the inspector
    lists the two pieces, choosing one repairs the sketch, and project undo/redo restore and reapply the choice.
   */
  static function splitSupportRepairWorkflow():Void {
    final scene = EditorScene([]);
    var step = "build a plate that a slot will split";
    try {
      check(scene.cad.createCadPart(), "create an editable part for split-face repair");
      final id = scene.selectedId;
      final session = scene.cad.cadSession(id);
      var slot:Null<materia.cad.parametric.features.PlaceFeature> = null;
      var sketchIndex = -1;
      session.perform(owner -> {
        final d = owner.document;
        final plate = d.add(materia.cad.parametric.features.BlockFeature.corner(60, 40, 10));
        final tool = d.add(materia.cad.parametric.features.PlaceFeature
          .offset(d.add(materia.cad.parametric.features.BlockFeature.corner(4, 60, 30)),
          -50,
          -10,
          -5));
        slot = tool;
        final body = d.add(materia.cad.parametric.features.BooleanFeature(plate,
          tool,
          materia.cad.parametric.features.BooleanOperation.Cut));
        d.recompute();
        final shape = Present.of(body.currentShape());
        final names = Present.of(shape).elementNames(CadKit.ShapeKind.Face);
        final top = names.indexOf("f" + plate.id.toInt() + ":box.+z");
        final face = shape.subshape(CadKit.ShapeKind.Face, top);
        d.add(ConstrainedSketchFeature(square(), {
          support: body,
          xDirection: materia.cad.modeling.Vector.X(),
          offset: 0,
          flipped: false,
          face: face
        }));
        face.close();
        d.recompute();
        sketchIndex = d.featureCount() - 1;
      });
      final feature = cast(session.document.featureAt(sketchIndex), ConstrainedSketchFeature);
      final reference:TopologyReference = Present.of(feature.supportFaceReference);
      check(reference.isResolved(), "the sketch sits on the plate's top face");

      step = "load it with the slot across the plate";
      // As a document saved before its support was split would load: the reference stays broken, with its candidates.
      final moving:materia.cad.parametric.features.PlaceFeature = Present.of(slot);
      session.perform(owner -> {
        moving.x.set(28);
        try owner.document.recompute() catch (_:Exception) {
          // Recomputing with the split support fails; the reference it leaves is checked next.
        }
      });
      check(reference.state == ReferenceState.Ambiguous, "the split support face is ambiguous");
      check(scene.selectTreeKey(id + ":feature:" + sketchIndex), "select the broken sketch");
      final issues = CadReferenceRepair.selectedReferenceIssues(scene.cad);
      check(issues.length == 1
        && issues[0].broken && issues[0].candidates.length == 2 && issues[0].message.contains("2 elements"),
        "the inspector lists the two pieces: " + '$issues');
      // TN9: candidates read as words, the feature tags as the features.
      final topPieceAt = issues[0].candidates[0].find("top (piece)");
      check(issues[0].candidates[0].startsWith("block ") && topPieceAt != null
        && !topPieceAt.equals(issues[0].candidates[0].startIndex()),
        "candidates name their feature and role: " + issues[0].candidates[0]);

      step = "choose the right-hand piece";
      final candidates = reference.candidates();
      final right = candidates[0].x > candidates[1].x ? 0 : 1;
      check(CadReferenceRepair.repairSelectedReference(scene.cad, 0, right),
        "repair the reference with the chosen piece");
      check(reference.isResolved() && Present.of(reference.currentShape()).center().get_x() > 30,
        "the sketch now sits on the chosen piece");
      check(CadReferenceRepair.selectedReferenceIssues(scene.cad).length == 0, "nothing is left to repair");

      step = "undo and redo the repair";
      check(scene.document.undo() && reference.state == ReferenceState.Ambiguous,
        "project undo restores the broken reference");
      check(scene.document.redo() && reference.isResolved()
        && Present.of(reference.currentShape()).center().get_x() > 30,
        "project redo reapplies the choice");
    } catch (error:Exception) {
      scene.dispose();
      throw "split-face repair workflow failed at " + step + ": " + '$error';
    }
    scene.dispose();
  }

  /**
    An edit that splits the face a sketch sits on (plans/TOPOLOGICAL_NAMING.md, TN7): it stops and asks which piece the
    sketch means; cancelling keeps the previous model, choosing applies the edit with that piece, and undo/redo work.
   */
  static function splitDuringEditWorkflow():Void {
    final scene = EditorScene([]);
    var step = "build a plate with a slot beside it";
    try {
      check(scene.cad.createCadPart(), "create an editable part for an edit that splits a face");
      final id = scene.selectedId;
      final session = scene.cad.cadSession(id);
      var slotId = -1;
      var sketchIndex = -1;
      session.perform(owner -> {
        final d = owner.document;
        final plate = d.add(materia.cad.parametric.features.BlockFeature.corner(60, 40, 10));
        final tool = d.add(materia.cad.parametric.features.PlaceFeature
          .offset(d.add(materia.cad.parametric.features.BlockFeature.corner(4, 60, 30)),
          -50,
          -10,
          -5));
        slotId = tool.id.toInt();
        final body = d.add(materia.cad.parametric.features.BooleanFeature(plate,
          tool,
          materia.cad.parametric.features.BooleanOperation.Cut));
        d.recompute();
        final shape = Present.of(body.currentShape());
        final top = Present.of(shape).elementNames(CadKit.ShapeKind.Face).indexOf("f" + plate.id.toInt() + ":box.+z");
        final face = shape.subshape(CadKit.ShapeKind.Face, top);
        d.add(ConstrainedSketchFeature(square(), {
          support: body,
          xDirection: materia.cad.modeling.Vector.X(),
          offset: 0,
          flipped: false,
          face: face
        }));
        face.close();
        d.recompute();
        sketchIndex = d.featureCount() - 1;
      });
      final feature = cast(session.document.featureAt(sketchIndex), ConstrainedSketchFeature);
      final reference:TopologyReference = Present.of(feature.supportFaceReference);
      check(reference.isResolved() && CadReferenceRepair.pendingReferenceChoice(scene.cad) == null,
        "the sketch sits on the top face");

      step = "move the slot across the plate";
      var failed = false;
      try scene.cad.setCadFeatureParameter(id, slotId, "place.x", 28) catch (_:Exception) failed = true;
      final asked = CadReferenceRepair.pendingReferenceChoice(scene.cad);
      check(failed && asked != null, "the edit stops and asks which piece the sketch means");
      final pending:{message:String, candidates:Array<String>} = Present.of(asked);
      check(pending.candidates.length == 2 && pending.message.contains("2 elements"),
        "it offers the two pieces: " + '$pending');

      step = "cancel the edit";
      CadReferenceRepair.cancelPendingReferenceChoice(scene.cad);
      final slot = Present.of(session.document.featureById(slotId));
      check(CadReferenceRepair.pendingReferenceChoice(scene.cad) == null
        && slot.parameter("place.x").value == -50
        && reference.isResolved(),
        "cancelling keeps the previous model");

      step = "make the edit again and choose the right-hand piece";
      try scene.cad.setCadFeatureParameter(id, slotId, "place.x", 28) catch (_:Exception) {
        // The edit fails with a choice to make, which is checked next.
      }
      check(CadReferenceRepair.pendingReferenceChoice(scene.cad) != null, "the edit asks again");
      final choices = reference.candidates();
      check(choices.length == 2, "the reference holds both pieces");
      final right = choices[0].x > choices[1].x ? 0 : 1;
      check(CadReferenceRepair.resolvePendingReferenceChoice(scene.cad, right),
        "apply the edit with the chosen piece");
      check(Present.of(session.document.featureById(slotId)).parameter("place.x").value == 28
        && reference.isResolved() && Present.of(reference.currentShape()).center().get_x() > 30,
        "the slot moved and the sketch sits on the right-hand piece");

      step = "undo and redo the edit";
      check(scene.document.undo()
        && Present.of(session.document.featureById(slotId)).parameter("place.x").value == -50 && reference.isResolved()
        && Present.of(reference.currentShape()).center().get_x() < 31
        && Present.of(reference.currentShape()).center().get_x() > 29,
        "undo puts the slot and the sketch's face back");
      check(scene.document.redo() && reference.isResolved()
        && Present.of(reference.currentShape()).center().get_x() > 30,
        "redo moves the slot and keeps the chosen piece");
    } catch (error:Exception) {
      scene.dispose();
      throw "split-during-edit workflow failed at " + step + ": " + '$error';
    }
    scene.dispose();
  }

  /** A broken fillet edge is repaired by picking an edge in the viewport (plans/TOPOLOGICAL_NAMING.md, TN9). */
  static function edgePickRepairWorkflow():Void {
    final scene = EditorScene([]);
    var step = "fillet one edge of a box";
    try {
      check(scene.cad.createCadPart(), "create an editable part for edge repair");
      final id = scene.selectedId;
      final session = scene.cad.cadSession(id);
      var filletIndex = -1;
      var boxId = -1;
      session.perform(owner -> {
        final d = owner.document;
        final box = d.add(materia.cad.parametric.features.BlockFeature.corner(30, 20, 10));
        d.recompute();
        boxId = box.id.toInt();
        final shape = Present.of(box.currentShape());
        final rim = Present.of(shape).elementNames(CadKit.ShapeKind.Edge).indexOf('E(f$boxId:box.+x|f$boxId:box.+z)');
        final edge = materia.cad.Edge(shape.subshape(CadKit.ShapeKind.Edge, rim));
        final fillet:materia.cad.parametric.features.FilletFeature =
          d.add(materia.cad.parametric.features.FilletFeature(box,
          1,
          [edge]));
        edge.close();
        d.setOutput(fillet);
        d.recompute();
        filletIndex = d.featureCount() - 1;
      });
      final fillet = cast(session.document.featureAt(filletIndex), materia.cad.parametric.features.FilletFeature);
      final reference:TopologyReference = fillet.edgeReferences[0];
      check(reference.isResolved(), "the fillet's edge resolves");

      step = "break the edge reference and pick a replacement";
      // As a saved reference whose edge is gone would load.
      final broken = TopologyFingerprint.fromData({
        kind: CadKit.ShapeKind.Edge,
        surfaceKind: CadKit.SurfaceKind.Unknown,
        curveKind: CadKit.CurveKind.Line,
        x: 1e9,
        y: 1e9,
        z: 1e9,
        dx: 0,
        dy: 1,
        dz: 0,
        measure: 1,
        midpoint: true,
        name: "f99:gone"
      });
      reference.restore(null, broken, ReferenceState.Unresolved);
      check(scene.selectTreeKey(id + ":feature:" + filletIndex), "select the fillet");
      final output = Present.of(Present.of(session.document.outputFeatureOrNull()).currentShape());
      final wanted = 'E(f$boxId:box.+y|f$boxId:box.+z)';
      final pickedEdge = output.elementNames(CadKit.ShapeKind.Edge).indexOf(wanted);
      check(pickedEdge >= 0, "the untouched top/back edge is on the output");
      @:privateAccess scene.selection.selectedCadEdgeIndex = pickedEdge;
      final issues = CadReferenceRepair.selectedReferenceIssues(scene.cad);
      check(issues.length == 1 && issues[0].kind == "edge" && issues[0].pickable,
        "the picked edge can repair it: " + '$issues');
      final selectedEdgeLabel = Present.of(CadReferenceRepair.selectedElementLabel(scene.cad));
      final edgeRoleAt = selectedEdgeLabel.find("edge between back and top");
      check(selectedEdgeLabel.startsWith("block ") && edgeRoleAt != null
        && !edgeRoleAt.equals(selectedEdgeLabel.startIndex()),
        "the pick reads as words: " + CadReferenceRepair.selectedElementLabel(scene.cad));

      step = "repair with the picked edge";
      check(CadReferenceRepair.repairSelectedReferenceWithPick(scene.cad, 0)
        && reference.isResolved() && reference.fingerprintData().name == wanted,
        "the fillet now rounds the picked edge");
      check(scene.document.undo() && reference.state == ReferenceState.Unresolved, "undo restores the broken edge");
    } catch (error:Exception) {
      scene.dispose();
      throw "edge-pick repair workflow failed at " + step + ": " + '$error';
    }
    scene.dispose();
  }

  static function square():materia.cad.sketch.ConstrainedSketch {
    final sketch = materia.cad.sketch.ConstrainedSketch();
    final corners = [[-2.0, -2.0], [2.0, -2.0], [2.0, 2.0], [-2.0, 2.0]];
    for (index in 0...4) {
      sketch.addPoint(materia.cad.sketch.SketchPoint("p" + index, corners[index][0], corners[index][1]));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + index, "p" + index));
    }
    for (index in 0...4) {
      sketch.addEntity(materia.cad.sketch.SketchEntity.line("edge" + index,
        "p" + index,
        "p" + ((index + 1) % 4)));
    }
    return sketch;
  }

  static function verticalFilletWorkflow():Void {
    final scene = EditorScene([]);
    defer scene.dispose();
    check(scene.cad.createCadPart(), "create an editable part for edge finishing");
    final id = scene.selectedId;
    check(scene.cad.createSketch(), "create the base profile for edge finishing");
    check(scene.cad.addSketchDraftRectangle(), "draw the edge-finishing profile");
    check(scene.cad.applySelectedSketchEdit(), "apply the edge-finishing profile");
    check(scene.cad.createExtrusion(), "create the solid to fillet");
    final unfilletedVolume = scene.cad.cadSession(id).document.result().volume();
    check(scene.cad.canCreateVerticalFillet() && scene.cad.createVerticalFillet(),
      "the editor creates an explicit vertical-edge fillet query");
    final fillet = cast(scene.cad.cadSession(id).document.featureAt(2), materia.cad.parametric.features.FilletFeature);
    final defaultVolume = scene.cad.cadSession(id).document.result().volume();
    check(defaultVolume > 0 && defaultVolume < unfilletedVolume,
      "filleting the outside vertical edges preserves a solid and removes corner material");

    check(edit(scene, "Fillet radius", 1).isApplied(),
      "fillet radius can be edited from the feature inspector");
    near(fillet.radius.value, 1, "fillet radius edit updates the authored feature");
    final editedVolume = scene.cad.cadSession(id).document.result().volume();
    check(editedVolume > 0 && editedVolume < defaultVolume, "a larger fillet recomputes the part");
    check(scene.document.undo(), "undo fillet radius edit");
    near(fillet.radius.value, 0.5, "undo restores the starter fillet radius");
    check(scene.document.redo(), "redo fillet radius edit");
    near(fillet.radius.value, 1, "redo restores the edited fillet radius");

    check(scene.selectTreeKey(id + ":feature:0") && scene.cad.beginSelectedSketchEdit(),
      "the sketch remains editable below the fillet");
    check(edit(scene, "Dimension width", 24).isApplied(),
      "upstream profile dimensions can change below the fillet");
    check(scene.cad.applySelectedSketchEdit(), "recompute the fillet after the upstream edit");
    final resizedVolume = scene.cad.cadSession(id).document.result().volume();
    check(resizedVolume > editedVolume, "the vertical-edge query follows the resized extrusion");

    final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    defer reopened.dispose();
    final document = reopened.cad.cadSession(id).document;
    check(document.featureCount() == 3, "sketch, extrusion, and fillet survive save and reopen");
    final restored = cast(document.featureAt(2), materia.cad.parametric.features.FilletFeature);
    near(restored.radius.value, 1, "fillet radius survives save and reopen");
    nearWithin(document.result().volume(),
      resizedVolume,
      0.001,
      "the edge query restores the same finished solid after reopen");
  }

  static function stepImportWorkflow():Void {
    final session = ProjectDocumentSession();
    final root = TestPaths.of("app/build-cad");
    if (!std.fs.Files.metadata(root).isOk()) std.fs.Files.createDirectory(root).unwrap();
    final sourceFile = root + "/generic-import.step";
    final sceneFile = root + "/generic-import.scene";
    final exportFile = root + "/generic-import-roundtrip.step";
    defer {
      session.dispose();
      for (file in [sourceFile, sceneFile, exportFile]) {
        if (std.fs.Files.metadata(file).isOk())
          std.fs.Files.delete(file).unwrap();
      }
    }
    {
      final source = Shape.box(20, 40, 60);
      defer source.close();
      source.exportStep(sourceFile);
    }
    var scene = session.scene;
    check(scene.cad.importStep(sourceFile), "import generic STEP body");
    final id = scene.selectedId;
    final importedObject:app.scene.EditorScene.EditorSceneObject = Present.of(scene.object(id));
    check(importedObject.kind == "cad-step", "imported body has a persistent generic CAD kind");
    final cadSession = scene.cad.cadSession(id);
    final imported = cadSession.copyPublishedShape();
    near(imported.volume(), 48000, "generic STEP body has the expected volume");
    imported.close();
    final collision:materia.cad.scene.CadCollisionBounds = Present.of(cadSession.collisionBounds);
    near(collision.halfExtents.x, 0.01, "imported collision width follows the source shape");
    near(collision.halfExtents.y, 0.02, "imported collision depth follows the source shape");
    near(collision.halfExtents.z, 0.03, "imported collision height follows the source shape");
    final workerTarget = materia.human.sim.WorkerSceneTargets(scene.records(), scene.simulated).box(id);
    if (workerTarget == null) throw "CAD body is unavailable as a worker target";
    near(workerTarget.center[0],
      importedObject.x + collision.center.x,
      "worker target follows the CAD collision centre");
    near(workerTarget.halfExtents[1], collision.halfExtents.y, "worker target follows the CAD collision box");
    session.save(sceneFile);
    session.open(sceneFile);
    scene = session.scene;
    final reopenedObject:app.scene.EditorScene.EditorSceneObject = Present.of(scene.object(id));
    check(reopenedObject != null && reopenedObject.kind == "cad-step",
      "scene save and reopen retain a generic imported CAD body");
    scene.select(id);
    scene.cad.exportSelectedCad(exportFile);
    check(std.fs.Files.metadata(exportFile).isOk()
      && std.fs.Files.readText(exportFile).unwrap().contains("ISO-10303-21"),
      "generic imported body exports STEP after reopening");
  }

  static function sketchDraftWorkflow():Void {
    final transientOptions = PropertyDescriptorOptions();
    transientOptions.recordHistory = false;
    final transientDescriptor = PropertyDescriptor("test.transient",
      "Transient", PropertyType.Float, () -> PropertyValue.Float(0), (_,
      _) -> {}, transientOptions);
    check(!transientDescriptor.recordHistory, "property options preserve transient history policy");
    final model = CadBracketModel.create(0.06, 0.04, 0.03);
    final session = CadDocumentSession(model);
    defer session.close();
    final feature = cast(session.document.featureAt(0), ConstrainedSketchFeature);
    final draft = session.beginSketchEdit(0);
    final originalRevision = session.revision;
    check(draft.sketch.isSolved && draft.sketch.degreesOfFreedom == 0,
      "editor opens an isolated draft of a constrained feature");
    check(draft.edit(sketch -> {
      sketch.replaceConstraint(SketchConstraint.distance("width", "p0", "p1", 61));
    }), "editor draft solves a dimensional change");
    near(feature.dimension("width").value, 60, "draft edits do not change the authored feature before apply");
    draft.apply();
    near(feature.dimension("width").value, 61, "applying the draft updates its named dimension binding");
    near(model.sceneDimensions().width, 0.061, "applying a sketch draft recomputes and publishes the new body");
    check(session.revision == originalRevision + 1 && !draft.active,
      "applying a sketch draft publishes one revision and closes the draft");

    final cancelled = session.beginSketchEdit(0);
    check(cancelled.edit(sketch -> {
      sketch.replaceConstraint(SketchConstraint.distance("width", "p0", "p1", 62));
    }), "second draft remains independently solvable");
    cancelled.cancel();
    near(feature.dimension("width").value, 61, "cancelling a draft leaves the published authored feature unchanged");
    check(session.revision == originalRevision + 1, "cancelling a draft does not publish another revision");
  }

  static function run():Void {
    final session = ProjectDocumentSession();
    final root = TestPaths.of("app/build-cad");
    if (!std.fs.Files.metadata(root).isOk()) std.fs.Files.createDirectory(root).unwrap();
    final sceneFile = root + "/plate-workflow.scene";
    final stepFile = root + "/plate-workflow.step";
    try {
      var scene = session.scene;
      check(scene.cad.createMountingPlate(), "create CAD plate");
      final id = scene.selectedId;
      final plate = object(scene, id);
      final cadSession = scene.cad.cadSession(id);
      final initialCollision:materia.cad.scene.CadCollisionBounds = Present.of(cadSession.collisionBounds);
      near(initialCollision.center.x, 0.0, "plate collision proxy is centered on the visual origin");
      near(initialCollision.halfExtents.x, 0.04, "plate collision proxy uses the CAD body's width");
      near(initialCollision.halfExtents.y, 0.025, "plate collision proxy uses the CAD body's height");
      near(initialCollision.halfExtents.z, 0.003, "plate collision proxy uses the CAD body's thickness");
      final sessionRevision = cadSession.revision;
      final retainedShape = cadSession.copyPublishedShape();
      final retainedVolume = retainedShape.volume();
      check(plate.kind == "cad-plate", "selected plate has CAD kind");
      check(scene.pick(0.0, 0.0) == "scene", "initial hole is pick-through");
      check(edit(scene, "Width", 0.1).isApplied(), "edit width");
      check(scene.cad.cadSession(id) == cadSession && cadSession.revision > sessionRevision,
        "parameter editing keeps one live CAD document session and publishes a new result revision");
      near(retainedShape.volume(),
        retainedVolume,
        "a retained published shape stays valid after the session publishes a new revision");
      retainedShape.close();
      check(edit(scene, "Height", 0.06).isApplied(), "edit height");
      check(edit(scene, "Depth", 0.008).isApplied(), "edit thickness");
      check(edit(scene, "Hole diameter", 0.01).isApplied(), "edit hole diameter");
      check(edit(scene, "Hole X", 0.02).isApplied(), "edit hole X");
      check(edit(scene, "Hole Y", 0.01).isApplied(), "edit hole Y");
      final editedCollision:materia.cad.scene.CadCollisionBounds = Present.of(cadSession.collisionBounds);
      near(editedCollision.halfExtents.x, 0.05, "published collision proxy follows changed CAD width");
      near(editedCollision.halfExtents.y, 0.03, "published collision proxy follows changed CAD height");
      near(editedCollision.halfExtents.z, 0.004, "published collision proxy follows changed CAD thickness");
      near(parameter(scene, CadPlateModel.WIDTH), 0.1, "width recomputed");
      near(parameter(scene, CadPlateModel.HOLE_X), 0.02, "hole offset recomputed");
      check(scene.pick(0.02, 0.01) == "scene", "moved hole remains pick-through");
      check(scene.pick(0.0, 0.0) == id, "old hole location becomes material");
      check(scene.pick(0.049, 0.0) == id && scene.pick(0.051, 0.0) == "scene",
        "resized mesh and picking agree at the boundary");

      object(scene, id);
      final graph = scene.cad.currentCadGraph(id);
      final undoCount = scene.document.history.undoCount;
      check(!edit(scene, "Hole diameter", 0.2).isApplied(), "invalid hole recompute is rejected");
      check(scene.cad.currentCadGraph(id) == graph && scene.document.history.undoCount == undoCount,
        "failed recompute keeps last valid mesh and history");
      check(scene.document.undo(), "undo hole Y");
      near(parameter(scene, CadPlateModel.HOLE_Y), 0.0, "undo restores hole Y");
      check(scene.document.redo(), "redo hole Y");
      near(parameter(scene, CadPlateModel.HOLE_Y), 0.01, "redo restores hole Y");

      check(scene.duplicateSelected(), "duplicate CAD plate");
      final copyId = scene.selectedId;
      check(copyId != id && scene.cad.currentCadGraph(copyId) == scene.cad.currentCadGraph(id),
        "duplicate preserves editable feature graph");
      session.save(sceneFile);
      check(!session.isDirty(), "save marks plate document clean");
      session.open(sceneFile);
      scene = session.scene;
      check(object(scene, id) != null && object(scene, copyId) != null, "save and reopen restore both plates");
      scene.select(id);
      near(parameter(scene, CadPlateModel.WIDTH), 0.1, "reopen restores width parameter");
      near(parameter(scene, CadPlateModel.HOLE_X), 0.02, "reopen restores hole position");
      scene.cad.exportSelectedCad(stepFile);
      check(std.fs.Files.metadata(stepFile).isOk()
        && std.fs.Files.readText(stepFile).unwrap().contains("ISO-10303-21"),
        "selected plate exports STEP");
      check(!session.isDirty(), "STEP export does not dirty the document");
    } catch (error:Exception) {
      session.dispose();
      if (std.fs.Files.metadata(sceneFile).isOk()) std.fs.Files.delete(sceneFile).unwrap();
      if (std.fs.Files.metadata(stepFile).isOk()) std.fs.Files.delete(stepFile).unwrap();
      throw error;
    }
    session.dispose();
    if (std.fs.Files.metadata(sceneFile).isOk()) std.fs.Files.delete(sceneFile).unwrap();
    if (std.fs.Files.metadata(stepFile).isOk()) std.fs.Files.delete(stepFile).unwrap();
  }

  static function faceHoleWorkflow():Void {
    final session = ProjectDocumentSession();
    final root = TestPaths.of("app/build-cad");
    if (!std.fs.Files.metadata(root).isOk()) std.fs.Files.createDirectory(root).unwrap();
    final sceneFile = root + "/face-hole-workflow.scene";
    try {
      var scene = session.scene;
      check(scene.cad.createMountingPlate(), "create plate for face operation");
      final id = scene.selectedId;
      final camera = PerspectiveCamera();
      camera.frame(0.02, 0.0, 0.0, 0.08, 0.05, 0.006, 4.0 / 3.0);
      final point:app.core.ui.PerspectiveCamera.PerspectiveScreenPoint = Present.of(camera.project(0.02, 0.0, 0.0, 800,
        600));
      check(point != null, "project target point into perspective viewport");
      final ray = camera.screenRay(point.x, point.y, 800, 600);
      check(scene.selectAtRay(ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY, ray.directionZ)
        == id,
        "perspective ray selects CAD plate material");
      check(scene.cad.canAddHoleOnSelectedFace(), "ray hit retains a selectable CAD face");
      final hitX = scene.selectedCadFaceX;
      final hitY = scene.selectedCadFaceY;
      check(scene.pick(hitX, hitY) == id, "picked face location initially contains material");
      final originalGraph = scene.cad.currentCadGraph(id);
      final originalFeatures = scene.cad.cadFeatureNames(id);
      final undoCount = scene.document.history.undoCount;
      var rejected = false;
      try scene.cad.addHoleOnSelectedFace(0.2) catch (error:ParametricError) {
        rejected = error.message == "Hole must fit inside the plate";
      }
      check(rejected && scene.cad.currentCadGraph(id) == originalGraph
        && scene.document.history.undoCount == undoCount && scene.cad.canAddHoleOnSelectedFace(),
        "invalid face hole preserves geometry, selection, and history");
      check(scene.cad.addHoleOnSelectedFace(), "add through hole at selected face point");
      check(scene.document.history.undoCount == undoCount + 1, "face operation creates exactly one undo step");
      check(scene.cad.currentCadGraph(id) != originalGraph, "face operation updates feature graph");
      check(scene.cad.canAddHoleOnSelectedFace(), "top face selection remaps after recompute");
      check(scene.pick(hitX, hitY) == "scene", "new hole is pick-through at the picked point");
      check(scene.pick(hitX + 0.01, hitY) == id, "material beside new hole stays pickable");
      check(scene.document.undo(), "undo face operation");
      check(scene.cad.cadFeatureNames(id).length == originalFeatures.length && scene.pick(hitX, hitY) == id,
        "undo restores the active feature tree and geometry");
      check(scene.document.redo(), "redo face operation");
      check(scene.pick(hitX, hitY) == "scene", "redo restores new hole geometry");
      session.save(sceneFile);
      check(!session.isDirty(), "face operation savepoint is clean");
      session.open(sceneFile);
      scene = session.scene;
      check(scene.pick(hitX, hitY) == "scene" && scene.pick(hitX + 0.01, hitY) == id,
        "reopen retains face-created hole and material picking");
      check(!session.isDirty(), "reopen preserves clean savepoint");
    } catch (error:Exception) {
      session.dispose();
      if (std.fs.Files.metadata(sceneFile).isOk()) std.fs.Files.delete(sceneFile).unwrap();
      throw error;
    }
    session.dispose();
    if (std.fs.Files.metadata(sceneFile).isOk()) std.fs.Files.delete(sceneFile).unwrap();
  }

  static function bracketWorkflow():Void {
    final session = ProjectDocumentSession();
    final root = TestPaths.of("app/build-cad");
    if (!std.fs.Files.metadata(root).isOk()) std.fs.Files.createDirectory(root).unwrap();
    final sceneFile = root + "/bracket-workflow.scene";
    try {
      var scene = session.scene;
      check(scene.cad.createBracket(), "create constrained L bracket");
      final id = scene.selectedId;
      final modelSession = scene.cad.cadSession(id);
      final metrics = modelSession.performanceMetrics();
      check(metrics.recomputeAttempts > 0 && metrics.evaluatedFeatures > 0 && metrics.sketchSolveCount >= 2,
        "published bracket metrics include feature and sketch work");
      check(metrics.recomputeSeconds >= 0
        && metrics.sketchSolveSeconds >= 0 && metrics.sketchProfileSeconds >= 0 && metrics.tessellationSeconds >= 0
        && metrics.geometryConversionSeconds >= 0 && metrics.publicationSeconds >= 0,
        "bracket metrics separate recompute, solve, tessellation, conversion, and publication time");
      check(metrics.nativeShapeHandles >= 0 && metrics.nativeMeshHandles >= 0 && metrics.nativeOperationHandles >= 0,
        "native live-handle diagnostics are available for editing-session memory checks");
      final expected = ["constrained-sketch", "extrude", "constrained-sketch", "pocket", "fillet"];
      final actual = scene.cad.cadFeatureNames(id);
      check(actual.length == expected.length, "bracket exposes its authored feature tree");
      for (index in 0...expected.length) {
        check(actual[index] == expected[index],
          "bracket feature order includes sketch, extrusion, supported pocket, and fillet");
      }
      final profile = cast(modelSession.document.featureAt(0), ConstrainedSketchFeature);
      final solvedProfile = profile.solvedSketch();
      check(solvedProfile != null && solvedProfile.diagnostic.degreesOfFreedom == 0,
        "bracket profile is fully constrained before solid construction");
      final bracketCollision:materia.cad.scene.CadCollisionBounds = Present.of(modelSession.collisionBounds);
      check(bracketCollision.halfExtents.x > 0 && bracketCollision.halfExtents.y > 0
        && bracketCollision.halfExtents.z > 0,
        "bracket exposes an explicit collision proxy from its published solid bounds");
      var bracketModel = cast(modelSession.model, CadBracketModel);
      final retained = modelSession.copyPublishedShape();
      final volume = retained.volume();
      check(scene.selectTreeKey(id + ":feature:0") && scene.cad.canBeginSelectedSketchEdit(),
        "feature-tree sketch selection exposes constrained sketch editing");
      check(scene.cad.beginSelectedSketchEdit(), "feature-tree command opens a sketch draft");
      final historyBeforeDraftEdit = scene.document.history.undoCount;
      var draftPropertyFound = false;
      for (descriptor in scene.properties()) {
        if (descriptor.label == "Dimension width") {
          draftPropertyFound = true;
          check(!descriptor.recordHistory, "draft dimension properties are transient");
        }
      }
      check(draftPropertyFound, "draft exposes its dimensional constraint in the inspector");
      check(edit(scene, "Dimension width", 61).isApplied(),
        "sketch inspector edits a draft constraint value");
      check(scene.document.history.undoCount == historyBeforeDraftEdit,
        "transient sketch draft edits do not enter project undo history: " + historyBeforeDraftEdit
        + " -> " + scene.document.history.undoCount + " (" + scene.document.history.undoLabel() + ")");
      near(scene.cad.cadSession(id).document.parameter(CadBracketModel.WIDTH).valueIn("mm"),
        60,
        "inspector draft leaves the part unchanged before apply");
      final authoredBeforeApply = cast(scene.cad.cadSession(id).document.featureAt(0), ConstrainedSketchFeature);
      var rawBeforeApply = 0.0;
      for (constraint in authoredBeforeApply.sketch().constraints()) {
        if (constraint.id
          == "width") {
          rawBeforeApply = constraint.value;
        }
      }
      near(rawBeforeApply, 60, "inspector draft does not edit the authored constraint before apply: " + rawBeforeApply);
      check(scene.cad.applySelectedSketchEdit(), "applying the sketch inspector draft succeeds");
      check(scene.document.history.undoCount == historyBeforeDraftEdit + 1,
        "applying a sketch draft creates exactly one project undo operation");
      bracketModel = cast(scene.cad.cadSession(id).model, CadBracketModel);
      near(bracketModel.document.parameter(CadBracketModel.WIDTH).valueIn("mm"),
        61,
        "applying the sketch inspector draft updates its bound model parameter");
      check(scene.document.history.undoLabel() == "Edit constrained sketch",
        "applying the sketch draft contributes one project undo operation");
      check(scene.document.undo(), "undo sketch inspector draft");
      bracketModel = cast(scene.cad.cadSession(id).model, CadBracketModel);
      final undoWidth = bracketModel.document.parameter(CadBracketModel.WIDTH).valueIn("mm");
      final restoredProfile = cast(bracketModel.document.featureAt(0), ConstrainedSketchFeature);
      var restoredRawWidth = 0.0;
      for (constraint in restoredProfile.sketch().constraints()) {
        if (constraint.id
          == "width") {
          restoredRawWidth = constraint.value;
        }
      }
      near(undoWidth, 60, "project undo restores the prior sketch graph: " + undoWidth + " raw " + restoredRawWidth);
      check(scene.document.redo(), "redo sketch inspector draft");
      bracketModel = cast(scene.cad.cadSession(id).model, CadBracketModel);
      near(bracketModel.document.parameter(CadBracketModel.WIDTH).valueIn("mm"),
        61,
        "project redo restores the edited sketch graph");
      check(scene.document.undo(), "return sketch inspector test to its baseline");
      bracketModel = cast(scene.cad.cadSession(id).model, CadBracketModel);
      final initialRadius = bracketModel.holeRadius();
      check(edit(scene, "Hole radius", 0.002).isApplied(),
        "inspector edits the bracket's supported hole sketch");
      near(bracketModel.holeRadius(), 0.002, "hole sketch radius edits the pocket feature");
      check(scene.document.undo(), "undo bracket hole radius edit");
      near(bracketModel.holeRadius(), initialRadius, "undo restores the bracket hole radius");
      check(scene.document.redo(), "redo bracket hole radius edit");
      near(bracketModel.holeRadius(), 0.002, "redo restores the edited bracket hole radius");
      check(edit(scene, "Wall thickness", 0.007).isApplied(),
        "inspector edits the bracket's constrained wall dimension");
      near(bracketModel.wallThickness(), 0.007, "wall edit updates both constrained profile dimensions");
      near(bracketModel.holeRadius(), 0.00175, "wall edit keeps the supported hole inside the upright");
      check(scene.document.undo(), "undo bracket wall thickness edit");
      near(bracketModel.wallThickness(), 0.006, "undo restores bracket wall thickness");
      near(bracketModel.holeRadius(), 0.002, "undo restores the previous hole radius with the wall");
      check(scene.document.redo(), "redo bracket wall thickness edit");
      near(bracketModel.wallThickness(), 0.007, "redo restores bracket wall thickness");
      scene.setDimensions(id, 0.07, 0.045, 0.035);
      near(modelSession.model.sceneDimensions().width, 0.07, "upstream width edit recomputes the bracket");
      check(modelSession.revision > 1 && retained.volume() == volume,
        "recompute publishes a new bracket result while retained geometry remains valid");
      var failed = false;
      final revision = modelSession.revision;
      final undoCount = scene.document.history.undoCount;
      try scene.setDimensions(id, 0.01, 0.045, 0.035) catch (_:ParametricError) failed = true;
      check(failed && modelSession.revision == revision && scene.document.history.undoCount == undoCount,
        "an invalid bracket edit preserves its published result and project history");
      retained.close();
      check(scene.document.undo(), "undo bracket dimension edit");
      near(modelSession.model.sceneDimensions().width, 0.06, "undo restores the authored bracket dimension");
      check(scene.document.redo(), "redo bracket dimension edit");
      near(modelSession.model.sceneDimensions().width, 0.07, "redo reapplies the bracket dimension");
      session.save(sceneFile);
      session.open(sceneFile);
      scene = session.scene;
      scene.select(id);
      check(scene.cad.cadFeatureNames(id).length == expected.length,
        "save and reopen preserve the complete bracket feature graph");
      near(scene.cad.cadSession(id).model.sceneDimensions().height,
        0.045,
        "save and reopen preserve upstream sketch dimensions");
      final reopenedBracket = cast(scene.cad.cadSession(id).model, CadBracketModel);
      near(reopenedBracket.wallThickness(), 0.007, "save and reopen preserve bracket feature parameters");
      near(reopenedBracket.holeRadius(), 0.00175, "save and reopen preserve the supported pocket dimension");
    } catch (error:Exception) {
      session.dispose();
      if (std.fs.Files.metadata(sceneFile).isOk()) std.fs.Files.delete(sceneFile).unwrap();
      throw error;
    }
    session.dispose();
    if (std.fs.Files.metadata(sceneFile).isOk()) std.fs.Files.delete(sceneFile).unwrap();
  }

  static function latestOnlyPublication():Void {
    final resourcesBefore = CadKit.resourceCountsGetChecked();
    final session = ProjectDocumentSession();
    {
      defer session.dispose();
      final scene = session.scene;
      check(scene.cad.createBracket(), "create bracket for cancellation checks");
      final cadSession = scene.cad.cadSession(scene.selectedId);
      final dimensions = cadSession.model.sceneDimensions();
      final revision = cadSession.revision;
      final published = cadSession.copyPublishedShape();
      final volume = published.volume();

      final olderPreview = cadSession.beginPreview();
      final newerPreview = cadSession.beginPreview();
      check(!cadSession.publishPreview(olderPreview, published), "superseded preview tickets cannot publish");
      check(cadSession.publishPreview(newerPreview, published) && cadSession.previewResult != null,
        "current preview tickets publish an owned snapshot");
      cadSession.cancelPreview(olderPreview);
      check(cadSession.previewResult != null, "cancelling an old preview preserves the current preview");
      cadSession.cancelPreview(newerPreview);
      check(cadSession.previewResult == null, "cancelling the current preview releases its snapshot");

      cadSession.document.afterRecompute = () -> cadSession.cancelPendingEvaluation();
      var cancelled = false;
      try cadSession.perform(active -> {
        active.model.setSceneDimensions(dimensions.width + 0.005, dimensions.height, dimensions.depth);
      }) catch (_:EvaluationCancelled) cancelled = true;
      cadSession.document.afterRecompute = null;
      final restored = cadSession.model.sceneDimensions();
      check(cancelled, "a superseded recompute is reported as cancellation");
      check(restored.width == dimensions.width && restored.height == dimensions.height
        && restored.depth == dimensions.depth && cadSession.revision == revision,
        "cancellation rolls authored inputs back without publishing a stale revision");
      check(published.volume() == volume && cadSession.document.evaluationCancellationCheck == null,
        "cancellation preserves the prior shape and restores the document callback");
      published.close();
    }
    final resourcesAfter = CadKit.resourceCountsGetChecked();
    check(resourcesAfter.get_shapeCount() == resourcesBefore.get_shapeCount() && resourcesAfter.get_meshCount()
      == resourcesBefore.get_meshCount() && resourcesAfter.get_operationCount() == resourcesBefore.get_operationCount(),
      "closing the edited session releases its native shapes, meshes, and operations");
  }

  @:allow(tests.AppTests) @:allow(tests.SketchSceneMain) static function main():Int {
    try {
      emptyCadPartWorkflow();
      sketchCreationWorkflow();
      sketchDraftPersistenceWorkflow();
      sketchExtrusionWorkflow();
      sheetEditorWorkflow();
      faceSketchPocketWorkflow();
      supportFaceRepairWorkflow();
      splitSupportRepairWorkflow();
      splitDuringEditWorkflow();
      edgePickRepairWorkflow();
      verticalFilletWorkflow();
      stepImportWorkflow();
      sketchDraftWorkflow();
      bracketWorkflow();
      faceHoleWorkflow();
      latestOnlyPublication();
      run();
      println("CAD part workflow tests passed");
      return 0;
    } catch (error:Exception) {
      println("CAD plate workflow tests failed: " + '$error');
      return 1;
    }
  }
}
