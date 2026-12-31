package usability;

import app.viewport.EditorPerspectiveViewport;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.cad.ui.SceneCadAdapter;
import std.fs.Files;
import std.fs.Path;

/**
 * A beginner's complete first parametric part from scratch: Start page -> New part -> draw & dimension a closed
 * rectangle on XY -> delete and undo a constraint (P0-4) -> Apply & Pad into a 3D solid -> pick a flat face & add a
 * Hole -> edit a dimension in the Inspector, rename a feature, and Undo/Redo -> Save to `.part.hxon` -> close & reopen
 * and verify the timeline and solid geometry survived round-trip.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
@:access(app.viewport.EditorPerspectiveViewport)
class CadFirstPartJourney {
  static inline final PAD_DEPTH = "Depth (mm)";
  static inline final HOLE_DIAMETER = "Diameter (mm)";

  public static function run(suite:UsabilitySuite):Void {
    final folder = suite.newFolder();
    final savedPath = Path.of(folder).join("first-part.part.hxon").toString();

    final editor = suite.launch(UiHostContext.detached(suite.fonts, suite.events));
    startNewPart(suite, editor);
    drawAndConstrainRectangle(suite, editor);
    applyAndPad(suite, editor);
    addHoleOnTopFace(suite, editor);
    editRenameAndUndo(suite, editor);

    final expectedSteps = editor.timelineSteps();
    final expectedSource = editor.partSource();
    final expectedVolume = partVolume(editor);
    check(expectedVolume > 0.0, "the authored part has positive 3D solid volume");

    savePartThroughDialog(suite, editor, savedPath);
    suite.closeEditor();

    final reopened = suite.launchDocument(folder, savedPath);
    reopened.waitFor("reopened part timeline", _ -> reopened.timelineSteps().length == expectedSteps.length);
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final checkReopened = () -> {
        final at = UsabilitySuite.resizePart(reopened, size);
        check(reopened.timelineSteps().join("|") == expectedSteps.join("|"),
          "reopened part preserves every timeline feature" + at + ", got " + reopened.timelineSteps().join(" | "));
        check(reopened.partSource() == expectedSource,
          "reopened part preserves the exact authored HXON source" + at);
        final actualVolume = partVolume(reopened);
        check(Math.abs(actualVolume - expectedVolume) < Math.max(1e-6, expectedVolume * 1e-6),
          'reopened part preserves solid volume ($expectedVolume vs $actualVolume)$at');
        suite.step("reopened saved part" + at, null,
          "Reopen the saved .part.hxon file and confirm every feature and solid volume survived round-trip.");
      };
      if (i == 0) checkReopened() else suite.withVideoPaused(checkReopened);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(reopened, UsabilitySuite.PART_WINDOWS[0]));
  }

  /** Opens the Start page, clicks New part, and checks the initial XY sketch opens ready to draw. */
  static function startNewPart(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.click("More editor actions");
    editor.click("Show Start page", AccessibilityRole.MenuItem);
    editor.click("New part", AccessibilityRole.Button);
    check(!editor.visible("EXAMPLES", AccessibilityRole.Text), "New part leaves the Start page");
    check(editor.visible("Untitled"), "the new part is untitled");
    check(editor.sketching(), "the new part opens its initial XY sketch ready to draw");
    check(editor.timelineSteps().length == 0, "a new part starts with an empty timeline");
    check(editor.sketchStatus() == "Empty", "the initial XY sketch starts empty, got " + editor.sketchStatus());
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final auditStart = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        UsabilitySuite.checkPartLeads(editor, "Part", at);
        check(editor.shows("Draw a closed profile, then Apply and Pad"),
          "PART TOOLS guides the first sketch" + at);
        suite.step("new part sketch" + at, UsabilitySuite.SKETCH_PANEL_REPEATS,
          "Create a new parametric part from the Start page; it opens ready with an initial XY sketch.");
      };
      if (i == 0) auditStart() else suite.withVideoPaused(auditStart);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));
  }

  /** Draws a rectangle on XY, adds and edits a driving dimension, and verifies P0-4 constraint delete + undo. */
  static function drawAndConstrainRectangle(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.clickNode(editor.sketchTool("Rectangle"));
    check(editor.activeSketchTool() == "rectangle", "Rectangle tool is active");
    editor.clickSketch(-30.0, -20.0);
    check(editor.sketchHints().contains("click the opposite corner"),
      "Rectangle asks for the opposite corner, got " + editor.sketchHints().join(" | "));
    editor.clickSketch(30.0, 20.0);
    check(editor.sketchStatus() == "Fully defined",
      "the dimensioned rectangle is fully defined out of the box, got " + editor.sketchStatus());
    final afterRect = editor.sketchConstraints();
    check(afterRect.length > 0, "the rectangle created geometric and dimensional constraints");
    suite.step("rectangle drawn", UsabilitySuite.SKETCH_PANEL_REPEATS,
      "Draw a dimensioned rectangle on the XY plane; constraints keep the profile fully defined.");

    // Edit the rectangle's driving width dimension (distance = 60 -> 80).
    final dimRows = [for (row in afterRect) if (row.contains("distance") && row.contains(" = 60")) row];
    check(dimRows.length == 1,
      "the dimensioned rectangle lists its width distance = 60: " + afterRect.join(" | "));
    final dimRow = dimRows[0];
    editor.clickNode(editor.reveal(dimRow, AccessibilityRole.Button));
    final dimField = findConstraintValueField(editor)
      ?? throw "selecting the driving dimension shows an editable value field";
    editor.replaceIn(dimField, "80");
    editor.pressKey(UiKey.Enter);
    final editedDimRows = [for (row in editor.sketchConstraints()) if (row.contains("distance") && row.contains("= 80"))
      row];
    check(editedDimRows.length >= 1,
      "editing the dimension updates it to 80, got " + editor.sketchConstraints().join(" | "));
    suite.step("dimension edited", UsabilitySuite.SKETCH_PANEL_REPEATS,
      "Update the driving width from 60 mm to 80 mm directly in the constraint list.");

    // P0-4: Delete a selected constraint with the Delete key, Undo restores it, then Delete button + Undo too.
    final beforeDelete = editor.sketchConstraints();
    final targetRows = [for (row in beforeDelete) if (!row.contains(" = ")) row];
    check(targetRows.length >= 1, "at least one geometric constraint is available to test P0-4 delete");
    final target = targetRows[0];

    editor.clickNode(editor.reveal(target, AccessibilityRole.Button));
    check(editor.isOn(target, AccessibilityRole.Button), "clicking a constraint row selects it");
    editor.pressKey(UiKey.Delete);
    final afterKeyDelete = editor.sketchConstraints();
    check(afterKeyDelete.length == beforeDelete.length - 1 && !afterKeyDelete.contains(target),
      'Delete key removes only "$target" (${beforeDelete.length} -> ${afterKeyDelete.length}): '
      + afterKeyDelete.join(" | "));
    check(editor.sketching(), "Delete in a part sketch keeps sketching open (P0-4)");
    suite.step("constraint deleted", UsabilitySuite.SKETCH_PANEL_REPEATS,
      "Press Delete to remove a single geometric constraint without closing the sketch, then Undo.");

    editor.click("Undo", AccessibilityRole.Button);
    check(editor.sketchConstraints().join("|") == beforeDelete.join("|"),
      "sketch Undo restores the constraint deleted via key (P0-4)");
    check(editor.sketchStatus() == "Fully defined",
      "sketch Undo restores Fully defined status after constraint delete (P0-4)");

    editor.clickNode(editor.reveal(target, AccessibilityRole.Button));
    final deleteBtn = findSketchPanelButton(editor, "Delete")
      ?? throw "Sketch panel shows a Delete button (P0-4)";
    check(UiDriver.isEnabled(deleteBtn), "Sketch panel Delete button is enabled (P0-4)");
    editor.clickNode(deleteBtn);
    check(editor.sketchConstraints().length == beforeDelete.length - 1,
      "Sketch panel Delete button removes the selected constraint (P0-4)");
    editor.click("Undo", AccessibilityRole.Button);
    check(editor.sketchConstraints().join("|") == beforeDelete.join("|"),
      "sketch Undo restores the constraint deleted via button (P0-4)");
  }

  /** Applies the sketch, pads it to 12 mm, and checks the new 3D solid body is on the timeline. */
  static function applyAndPad(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.click("Apply", AccessibilityRole.Button);
    check(!editor.sketching(), "Apply closes the initial sketch");
    check(editor.timelineSteps().length == 1,
      "the applied sketch appears as step 1 on the timeline, got " + editor.timelineSteps().join(" | "));
    suite.step("sketch applied", null,
      "Apply the sketch to add it as the first feature on the parametric timeline.");

    editor.click("Inspector", AccessibilityRole.Tab);
    editor.clickNode(editor.reveal("Pad", AccessibilityRole.Button));
    check(editor.find("ADD • Pad", AccessibilityRole.Text) != null
      || editor.find("ADD • pad", AccessibilityRole.Text) != null,
      "clicking Pad opens the Pad feature draft");
    editor.replaceText(PAD_DEPTH, "12 mm");
    editor.clickNode(editor.reveal("Apply", AccessibilityRole.Button));
    check(editor.timelineSteps().length == 2,
      "applying Pad adds the extrusion feature on the timeline, got " + editor.timelineSteps().join(" | "));
    final part = SceneCadAdapter.of(editor.app.scene).part ?? throw "Missing part after Pad";
    check(part.hasSolid, "Pad creates a real 3D solid body");
    final vol = partVolume(editor);
    check(Math.abs(vol - 80.0 * 40.0 * 12.0) < 1.0,
      'padded 80x40x12 mm solid has volume ~38400 mm^3, got $vol');
    waitForCamera(editor);

    suite.stepAtEverySize("padded solid",
      "Extrude the sketch 12 mm with Pad to create a solid 80 by 40 by 12 mm block.");
  }

  /** Picks the top flat face of the padded solid and adds a through Hole. */
  static function addHoleOnTopFace(suite:UsabilitySuite, editor:UiDriver):Void {
    clickTopFlatFace(editor);
    check(editor.shows("FACE TOOLS"), "picking the top flat face shows FACE TOOLS");
    check(UsabilitySuite.isEnabledAfterReveal(editor, "Sketch on face"),
      "Sketch on face is enabled on the flat top face");
    check(UsabilitySuite.isEnabledAfterReveal(editor, "Hole"), "Hole is enabled on the flat top face");

    final beforeVol = partVolume(editor);
    editor.clickNode(editor.reveal("Hole", AccessibilityRole.Button));
    check(editor.find("ADD • hole", AccessibilityRole.Text) != null
      || editor.find("ADD • Hole", AccessibilityRole.Text) != null,
      "clicking Hole opens the Hole feature draft");
    editor.replaceText(HOLE_DIAMETER, "10");
    editor.pressKey(UiKey.Enter);
    check(editor.timelineSteps().length == 3,
      "applying Hole adds step 3 on the timeline, got " + editor.timelineSteps().join(" | "));
    final afterVol = partVolume(editor);
    check(afterVol < beforeVol - 100.0,
      'through Hole removes material from the solid ($beforeVol -> $afterVol)');

    suite.stepAtEverySize("hole added",
      "Pick the top flat face and drill a 10 mm through hole directly from Face Tools.");
  }

  /** Edits Pad thickness in the Inspector, renames the Hole, and verifies Undo/Redo. */
  static function editRenameAndUndo(suite:UsabilitySuite, editor:UiDriver):Void {
    editor.selectStep("Pad 1");
    editor.click("Inspector", AccessibilityRole.Tab);
    final beforeVol = partVolume(editor);
    editor.editInspector("Pad 1", "Amount (mm)", "18");
    check(editor.inspectorValue("Pad 1", "Amount (mm)") == "18", "Inspector commits the edited pad thickness");
    final afterVol = partVolume(editor);
    check(afterVol > beforeVol, 'increasing pad thickness grows the solid volume ($beforeVol -> $afterVol)');
    check(editor.partSource().contains("amount = 18mm"), "Inspector edit writes 18mm into HXON source");

    // Rename Hole 2 -> Center bore, then Undo & Redo.
    editor.selectStep("Hole 2");
    editor.clickNode(editor.reveal("Rename feature", AccessibilityRole.Button));
    editor.replaceText("Feature name", "Center bore");
    editor.pressKey(UiKey.Enter);
    check(editor.timelineSteps().exists(step -> step.contains("Center bore")),
      "renaming updates the timeline, got " + editor.timelineSteps().join(" | "));
    editor.click("Undo", AccessibilityRole.Button);
    check(editor.timelineSteps().exists(step -> step.contains("Hole 2")),
      "Undo restores the previous feature name");
    editor.click("Redo", AccessibilityRole.Button);
    check(editor.timelineSteps().exists(step -> step.contains("Center bore")),
      "Redo restores the renamed feature");

    suite.stepAtEverySize("edited and renamed",
      "Change the pad thickness to 18 mm, rename the hole to Center bore, and verify Undo and Redo.");
  }

  /** Saves through the editor's Save button using a stubbed save dialog so no OS window opens. */
  static function savePartThroughDialog(suite:UsabilitySuite, editor:UiDriver, savedPath:String):Void {
    final prevDialog = editor.app.documents.chooseSaveDialog;
    var suggested:Null<String> = null;
    editor.app.documents.chooseSaveDialog = (_, _, name, complete) -> {
      suggested = name;
      complete(savedPath, null);
    };
    defer editor.app.documents.chooseSaveDialog = prevDialog;

    editor.click("Save", AccessibilityRole.Button);
    editor.settle();
    check(suggested == "Untitled.part.hxon",
      'Save suggests "Untitled.part.hxon" for a new part, got "$suggested"');
    final diskSource = switch Files.readText(savedPath) {
      case Ok(text): text;
      case Err(err): throw 'Save did not write "$savedPath" to disk: $err';
    };
    check(!editor.visible("Untitled.part.hxon (unsaved)", AccessibilityRole.Button)
      && !editor.visible("Untitled (unsaved)", AccessibilityRole.Button),
      "the saved tab clears its unsaved marker");
    check(diskSource == editor.partSource(),
      "the saved file on disk matches the open part source");
    suite.step("saved part", null,
      "Save the part cleanly to disk as a .part.hxon file and clear the unsaved tab indicator.");
  }

  static function waitForCamera(editor:UiDriver):Void {
    final maybeViewport = editor.app.perspectiveViewport;
    if (maybeViewport == null) return;
    final viewport:EditorPerspectiveViewport = maybeViewport;
    if (viewport.cameraAnimating())
      _ = editor.waitFor("camera to settle", _ -> !viewport.cameraAnimating(), 5.0);
  }

  /** Projects the center of the solid's top flat face into the 3D view and sends a real click. */
  static function clickTopFlatFace(editor:UiDriver):Void {
    final part = SceneCadAdapter.of(editor.app.scene).part ?? throw "No part is open";
    final doc = part.current.partDocument ?? throw "No part document";
    final shape = doc.result();
    final box = shape.bounds();
    final low = box.get_min();
    final high = box.get_max();
    final scale = doc.document.metresPerUnit;
    final viewport:EditorPerspectiveViewport = editor.app.perspectiveViewport ?? throw "No 3D view";
    waitForCamera(editor);
    // HxonPartDraftSupport places the object at center * scale, so world coords match un-centered shape coords * scale.
    final worldX = (low.get_x() + high.get_x()) * 0.5 * scale;
    final worldY = (low.get_y() + high.get_y()) * 0.5 * scale;
    final worldZ = high.get_z() * scale;
    final shown = editor.require(UiDriver.MODEL_VIEW, AccessibilityRole.Image).viewportBounds();
    final pt = viewport.camera.project(worldX, worldY, worldZ, shown.width, shown.height)
      ?? throw "Top face center is behind the camera";
    editor.clock += UiDriver.CLICK_SPACING;
    editor.press({x: shown.x + pt.x, y: shown.y + pt.y}, 0, 0.0);
    editor.settle();
  }

  /** Finds the editable text field for the selected dimension constraint in the Sketch panel. */
  static function findConstraintValueField(editor:UiDriver):Null<haxeon.ui.core.RenderNode> {
    var found:Null<haxeon.ui.core.RenderNode> = null;
    editor.tree().walk(node -> {
      if (found != null) return;
      final semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.TextField) return;
      final label = semantics.label ?? "";
      if (label.startsWith("distance ") || label.startsWith("horizontal distance ")
        || label.startsWith("vertical distance ")) {
        found = node;
      }
    });
    return found;
  }

  /** Finds a button inside the scrolling Sketch dock panel (distinguishing it from top toolbar buttons). */
  static function findSketchPanelButton(editor:UiDriver, label:String):Null<haxeon.ui.core.RenderNode> {
    var found:Null<haxeon.ui.core.RenderNode> = null;
    editor.tree().walk(node -> {
      if (found != null) return;
      final semantics = node.semantics;
      if (semantics == null || semantics.role != AccessibilityRole.Button || semantics.label != label) return;
      if (editor.scrollViewport(node) != null) found = node;
    });
    return found;
  }

  /** Current evaluated solid volume in mm^3. */
  static function partVolume(editor:UiDriver):Float {
    final part = SceneCadAdapter.of(editor.app.scene).part ?? throw "No part is open";
    final doc = part.current.partDocument ?? throw "No part document";
    final mm = doc.document.metresPerUnit * 1000.0;
    return doc.result().volume() * mm * mm * mm;
  }

  static function check(value:Bool, message:String):Void UsabilitySuite.check(value, message);
}
