package tests;

import CadKit;
import app.Present;
import app.persistence.SceneCodec;
import app.scene.EditorScene;
import cadkit.modeling.Plane;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SketchProfile;
import cadkit.sketch.edit.EllipseTool;
import cadkit.sketch.edit.FilletTool;
import cadkit.sketch.edit.MirrorTool;
import cadkit.sketch.edit.OffsetTool;
import cadkit.sketch.edit.PatternTool;
import cadkit.sketch.edit.PolygonTool;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchPointerEvent;
import cadkit.sketch.edit.SketchSpace;
import cadkit.sketch.edit.SlotTool;
import cadkit.sketch.edit.TrimTool;
import cadkit.ui.SketchAnnotationPainter;
import cadkit.ui.SketchCommands;
import cadkit.ui.SketchDraft;
import cadkit.ui.SketchEditController;
import cadkit.ui.ViewportSketchOverlay;

/**
 * Track W1 (#1): Interactive 2D Sketcher Wave 2 tests.
 * Covers Wave 7 geometry tools (Slot, Polygon across_flats, Ellipse), Modify & Pattern tools
 * (Trim, Offset, Fillet, Mirror, Linear & Circular Pattern), live DOF color classification,
 * clickable constraint badge hit-testing & deletion, inline dimension editing with .part.hxon
 * round-trip sync, and zero OCCT handle leaks.
 */
class SketcherWave2Tests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw 'SketcherWave2Tests failed: $message';
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-4):Void {
    check(Math.abs(actual - expected) <= tolerance,
      '$message (expected $expected, got $actual)');
  }

  static function click(editor:SketchEditor, x:Float, y:Float, pixel:Float = 0.05):Void {
    final ev = SketchPointerEvent(x, y, pixel, false, false, 1);
    editor.pointerMove(ev);
    editor.pointerDown(ev);
    editor.pointerUp(ev);
  }

  static function move(editor:SketchEditor, x:Float, y:Float, pixel:Float = 0.05):Void {
    editor.pointerMove(SketchPointerEvent(x, y, pixel, false, false, 1));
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

  static function commandsRegistered():Void {
    final ids = [for (t in SketchCommands.tools()) t[0]];
    for (name in [
      "slot",
      "polygon",
      "ellipse",
      "trim",
      "offset",
      "fillet",
      "mirror",
      "linear-pattern",
      "circular-pattern"
    ]) {
      check(ids.contains(name), 'SketchCommands registers $name');
    }
  }

  static function slotCenterAndOverall():Void {
    // Center-to-center mode
    final editor = SketchEditor(ConstrainedSketch(Plane.XY(), "mm"));
    defer editor.close();
    final tool = SlotTool();
    editor.setTool(tool);
    click(editor, 0, 0);
    move(editor, 10, 0);
    final lenField = editor.hud.fields()[0];
    check(lenField.name == "length" && lenField.label == "Length", "Slot default HUD label is Length");
    editor.hud.type("20");
    check(editor.hud.enter().ok, "Slot locks center distance");
    move(editor, 10, 4);
    editor.hud.type("6");
    check(editor.hud.enter().ok, "Slot commits with width");
    final sol = editor.solution() ?? throw "Slot must solve";
    final face = SketchProfile.build(editor.peek(), sol);
    defer face.close();
    near(face.shape.area(), 20.0 * 6.0 + Math.PI * 9.0, "Center-to-center slot area", 0.05);

    // Overall-length mode toggle via M key
    final overallTool = SlotTool();
    editor.setTool(overallTool);
    click(editor, 0, 20);
    move(editor, 15, 20);
    check(editor.keyDown("m") && overallTool.mode == "overall", "M toggles slot to overall-length mode");
    final overallField = editor.hud.fields()[0];
    check(overallField.label == "Overall", "Overall mode HUD label says Overall");
    editor.hud.type("18");
    check(editor.hud.enter().ok, "Locks overall length 18");
    move(editor, 9, 23);
    editor.hud.type("6");
    check(editor.hud.enter().ok, "Commits overall slot (center dist = 12, width = 6)");
    final dists = editor.peek().viewConstraints().filter(c -> c.kind == "distance");
    check(dists.exists(c -> Math.abs(c.value - 12.0) < 1e-4), "Overall slot constrains center distance to 18 - 6 = 12");
  }

  static function polygonAcrossFlatsAndClamp():Void {
    check(PolygonTool(1).sides == 3, "Polygon clamps sides below 3 up to 3");
    check(PolygonTool(48).sides == 24, "Polygon clamps sides above 24 down to 24");

    final editor = SketchEditor(ConstrainedSketch(Plane.XY(), "mm"));
    defer editor.close();
    final poly = PolygonTool(6, "inscribed");
    editor.setTool(poly);
    click(editor, 0, 0);
    move(editor, 10, 0);
    check(editor.hud.fields().length == 2, "Inscribed polygon shows radius and sides HUD fields");
    check(editor.keyDown("m") && poly.mode == "circumscribed", "M toggles polygon to circumscribed mode");
    final fields = editor.hud.fields();
    check(fields.length == 3 && fields[0].label == "Apothem" && fields[2].name == "acrossFlats"
      && fields[2].label == "Across flats", "Circumscribed polygon exposes Apothem and Across flats");
    near(fields[2].value, 20.0, "Across flats is twice apothem", 1e-3);

    // Tab to Across flats (index 2) and lock to 12 mm (apothem 6 mm).
    check(editor.hud.tab().ok && editor.hud.tab().ok && editor.hud.focus() == 2, "Focus moves to Across flats");
    editor.hud.type("12");
    check(editor.hud.enter().ok, "Commits hex polygon with across_flats = 12");
    final lines = editor.peek().viewEntities().filter(e -> e.kind == "line");
    check(lines.length == 6, "Hexagon creates 6 line edges");
    final sol = editor.solution() ?? throw "Polygon must solve";
    final face = SketchProfile.build(editor.peek(), sol);
    defer face.close();
    // Area of regular hexagon with apothem r = 6: 2 * sqrt(3) * r^2
    near(face.shape.area(), 2.0 * Math.sqrt(3.0) * 36.0, "Across-flats 12 hexagon area", 0.05);
  }

  static function ellipseHudAndSolve():Void {
    final editor = SketchEditor(ConstrainedSketch(Plane.XY(), "mm"));
    defer editor.close();
    final tool = EllipseTool();
    editor.setTool(tool);
    click(editor, 0, 0);
    move(editor, 10, 0);
    final f1 = editor.hud.fields();
    check(f1.length == 2 && f1[0].name == "major" && f1[1].name == "rotation",
      "Ellipse shows Major and Rotation HUD fields");
    editor.hud.type("12");
    check(editor.hud.tab().ok && editor.hud.focus() == 1, "Locks major radius 12");
    editor.hud.type("30");
    check(editor.hud.enter().ok, "Locks rotation 30 deg and places major axis");
    move(editor, 0, 5);
    final f2 = editor.hud.fields();
    check(f2.length == 1 && f2[0].name == "minor", "Ellipse shows Minor HUD field");
    editor.hud.type("5");
    check(editor.hud.enter().ok, "Commits rotated ellipse");
    final ellipses = editor.peek().viewEntities().filter(e -> e.kind == "ellipse");
    check(ellipses.length == 1, "Created one ellipse entity");
    final sol = editor.solution() ?? throw "Ellipse must solve";
    near(sol.radius(ellipses[0].id), 5.0, "Ellipse minor radius is 5");
    final center = sol.viewPoint(ellipses[0].first);
    final majorEnd = sol.viewPoint(ellipses[0].second ?? throw "missing major");
    final dx = majorEnd[0] - center[0];
    final dy = majorEnd[1] - center[1];
    near(Math.sqrt(dx * dx + dy * dy), 12.0, "Ellipse major radius is 12", 1e-3);
    near(Math.atan2(dy, dx) * 180.0 / Math.PI, 30.0, "Ellipse rotation is 30 deg", 0.05);
  }

  static function modifyAndPatternTools():Void {
    // 1. Fillet: round a corner between two lines with tangent arc + radius dimension.
    final filletEd = SketchEditor(ConstrainedSketch(Plane.XY(), "mm"));
    defer filletEd.close();
    check(filletEd.apply("L-corner", sk -> {
      sk.addPoint(SketchPoint("p0", 0, 0));
      sk.addPoint(SketchPoint("p1", 20, 0));
      sk.addPoint(SketchPoint("p2", 20, 20));
      sk.addEntity(SketchEntity.line("l0", "p0", "p1"));
      sk.addEntity(SketchEntity.line("l1", "p1", "p2"));
      sk.addConstraint(SketchConstraint.fixed("f0", "p0"));
      sk.addConstraint(SketchConstraint.horizontal("h0", "l0"));
      sk.addConstraint(SketchConstraint.vertical("v0", "l1"));
    }).ok, "L-corner setup");
    final filletTool = FilletTool(4.0);
    filletEd.setTool(filletTool);
    click(filletEd, 20, 0);
    check(filletTool.lastResult?.ok == true, "Fillet succeeds on corner");
    check(filletEd.peek().viewEntities().count(e -> e.kind == "arc") == 1, "Fillet inserts tangent arc");
    check(filletEd.peek().viewConstraints().count(c -> c.kind == "tangent") == 2,
      "Fillet adds 2 tangent constraints");
    check(filletEd.undo() && !filletEd.peek().viewEntities().any(e -> e.kind == "arc"),
      "Fillet undo removes arc");
    check(filletEd.redo() && filletEd.peek().viewEntities().count(e -> e.kind == "arc") == 1,
      "Fillet redo restores arc");

    // 2. Trim: trim an overhanging segment at intersection.
    final trimEd = SketchEditor(ConstrainedSketch(Plane.XY(), "mm"));
    defer trimEd.close();
    check(trimEd.apply("cross", sk -> {
      sk.addPoint(SketchPoint("a0", 0, 0));
      sk.addPoint(SketchPoint("a1", 20, 0));
      sk.addPoint(SketchPoint("b0", 10, -5));
      sk.addPoint(SketchPoint("b1", 10, 5));
      sk.addEntity(SketchEntity.line("la", "a0", "a1"));
      sk.addEntity(SketchEntity.line("lb", "b0", "b1"));
    }).ok, "Cross setup");
    final trimTool = TrimTool();
    trimEd.setTool(trimTool);
    click(trimEd, 16, 0);
    check(trimTool.lastResult?.ok == true, "Trim succeeds on overhang");
    final solTrim = trimEd.solution() ?? throw "Trim must solve";
    final la = trimEd.peek().viewEntities().find(e -> e.id == "la") ?? throw "Missing la";
    near(solTrim.x(la.second ?? throw "Missing end"), 10.0, "Trimmed line stops at intersection x=10", 1e-3);
    check(trimEd.undo(), "Trim undo succeeds");
    final laRestored = trimEd.peek().viewEntities().find(e -> e.id == "la") ?? throw "Missing la after undo";
    near((trimEd.solution() ?? throw "Missing sol").x(laRestored.second ?? throw "Missing end"), 20.0,
      "Trim undo restores x=20", 1e-3);

    // 3. Offset: offset a closed square outward with HUD distance + flip.
    final offEd = SketchEditor(ConstrainedSketch(Plane.XY(), "mm"));
    defer offEd.close();
    check(offEd.apply("square", sk -> {
      sk.addPoint(SketchPoint("p0", 0, 0));
      sk.addPoint(SketchPoint("p1", 10, 0));
      sk.addPoint(SketchPoint("p2", 10, 10));
      sk.addPoint(SketchPoint("p3", 0, 10));
      sk.addEntity(SketchEntity.line("l0", "p0", "p1"));
      sk.addEntity(SketchEntity.line("l1", "p1", "p2"));
      sk.addEntity(SketchEntity.line("l2", "p2", "p3"));
      sk.addEntity(SketchEntity.line("l3", "p3", "p0"));
    }).ok, "Square setup");
    final offTool = OffsetTool();
    offEd.setTool(offTool);
    click(offEd, 5, 0);
    move(offEd, 5, -3);
    check(offEd.keyDown("f") && offTool.flip, "F toggles offset flip");
    check(offEd.keyDown("f") && !offTool.flip, "F toggles offset flip back");
    check(offEd.hud.fields().length == 1 && offEd.hud.fields()[0].name == "distance", "Offset shows Distance HUD");
    offEd.hud.type("2");
    check(offEd.hud.enter().ok, "Offset commits closed loop offset");
    check(offEd.peek().viewEntities().length > 4, "Offset added new entities");
    check(offEd.undo() && offEd.peek().viewEntities().length == 4, "Offset undo restores 4 lines");

    // 4. Mirror: reflect geometry across construction axis with symmetric constraints.
    final mirEd = SketchEditor(ConstrainedSketch(Plane.XY(), "mm"));
    defer mirEd.close();
    check(mirEd.apply("mirror-setup", sk -> {
      sk.addPoint(SketchPoint("ax0", 0, -10));
      sk.addPoint(SketchPoint("ax1", 0, 10));
      sk.addEntity(SketchEntity.line("axis", "ax0", "ax1", true));
      sk.addPoint(SketchPoint("p0", 4, 2));
      sk.addPoint(SketchPoint("p1", 8, 6));
      sk.addEntity(SketchEntity.line("src", "p0", "p1"));
    }).ok, "Mirror setup");
    mirEd.selection.selectEntity("src");
    final mirTool = MirrorTool();
    mirEd.setTool(mirTool);
    click(mirEd, 0, 0);
    check(mirTool.lastResult?.ok == true, "Mirror succeeds");
    check(mirEd.peek().viewConstraints().count(c -> c.kind == "symmetric") == 2,
      "Mirror adds symmetric constraints");
    check(mirEd.undo() && mirEd.peek().viewEntities().length == 2, "Mirror undo restores original count");

    // 5. Linear pattern
    final linEd = SketchEditor(ConstrainedSketch(Plane.XY(), "mm"));
    defer linEd.close();
    check(linEd.apply("seed", sk -> {
      sk.addPoint(SketchPoint("c0", 0, 0));
      sk.addEntity(SketchEntity.circle("circ", "c0", 2.0));
    }).ok, "Linear seed");
    linEd.selection.selectEntity("circ");
    linEd.setTool(PatternTool(false));
    click(linEd, 0, 0);
    move(linEd, 8, 0);
    linEd.hud.type("4");
    check(linEd.hud.enter().ok, "Linear pattern creates 4 circles");
    check(linEd.peek().viewEntities().count(e -> e.kind == "circle") == 4, "4 circles after linear pattern");
    check(linEd.undo() && linEd.peek().viewEntities().count(e -> e.kind == "circle") == 1,
      "Linear pattern undo");

    // 6. Circular pattern
    final circEd = SketchEditor(ConstrainedSketch(Plane.XY(), "mm"));
    defer circEd.close();
    check(circEd.apply("seed", sk -> {
      sk.addPoint(SketchPoint("c0", 10, 0));
      sk.addEntity(SketchEntity.circle("circ", "c0", 1.5));
    }).ok, "Circular seed");
    circEd.selection.selectEntity("circ");
    circEd.setTool(PatternTool(true));
    click(circEd, 0, 0);
    circEd.hud.type("6");
    check(circEd.hud.enter().ok, "Circular pattern creates 6 circles");
    check(circEd.peek().viewEntities().count(e -> e.kind == "circle") == 6,
      "6 circles after circular pattern");
    check(circEd.undo() && circEd.peek().viewEntities().count(e -> e.kind == "circle") == 1,
      "Circular pattern undo");
  }

  static function dofColorsAndConstraintBadges():Void {
    final sk = ConstrainedSketch(Plane.XY(), "mm");
    sk.addPoint(SketchPoint("p0", 0, 0));
    sk.addPoint(SketchPoint("p1", 10, 0));
    sk.addPoint(SketchPoint("c0", 20, 0));
    sk.addEntity(SketchEntity.line("l0", "p0", "p1"));
    sk.addEntity(SketchEntity.line("guide", "p0", "c0", true));

    final ctrl = SketchEditController(() -> {});
    defer ctrl.close();
    ctrl.open(SketchDraft(sk), () -> SketchSpace(sk.plane));

    // Under-constrained & construction
    final underCurves = ctrl.overlay(0.05);
    final l0Under = underCurves.find(c -> c.entityId == "l0") ?? throw "Missing l0";
    final guideUnder = underCurves.find(c -> c.entityId == "guide") ?? throw "Missing guide";
    check(l0Under.dofState == "under", 'Expected under, got ${l0Under.dofState}');
    check(guideUnder.dofState == "construction", 'Expected construction, got ${guideUnder.dofState}');
    check(ViewportSketchOverlay.computeDofSummary(ctrl.snapshot() ?? sk, ctrl.solution()).status == "under",
      "DOF summary reports under");

    // Fully constrained
    ctrl.edit(d -> {
      d.addConstraint(SketchConstraint.fixed("f0", "p0"));
      d.addConstraint(SketchConstraint.horizontal("h0", "l0"));
      d.addConstraint(SketchConstraint.distance("d0", "p0", "p1", 10));
      d.addConstraint(SketchConstraint.fixed("f1", "c0"));
    });
    final fullCurves = ctrl.overlay(0.05);
    final l0Full = fullCurves.find(c -> c.entityId == "l0") ?? throw "Missing l0";
    check(l0Full.dofState == "constrained", 'Expected constrained, got ${l0Full.dofState}');
    check(ViewportSketchOverlay.computeDofSummary(ctrl.snapshot() ?? sk, ctrl.solution()).status == "constrained",
      "DOF summary reports constrained");

    // Redundant (amber)
    ctrl.edit(d -> {
      d.addConstraint(SketchConstraint.horizontal("h_dup", "l0"));
    });
    final redDiag = ctrl.editor()?.diagnostic();
    check(redDiag != null && redDiag.status == "redundant",
      'Duplicate horizontal reports redundant (got ${redDiag?.status})');
    final redSummary = ViewportSketchOverlay.computeDofSummary(ctrl.snapshot() ?? sk, ctrl.solution());
    check(redSummary.status == "redundant", 'DOF summary reports redundant (got ${redSummary.status})');
    final redCurve = ctrl.overlay(0.05).find(c -> c.entityId == "l0") ?? throw "Missing l0";
    check(redCurve.dofState == "redundant", 'Expected redundant curve state, got ${redCurve.dofState}');

    // Delete redundant constraint badge & verify recovery
    check(ctrl.deleteConstraint("h_dup"), "Deleting redundant constraint badge succeeds");
    check(ctrl.editor()?.diagnostic()?.status == "fully-constrained", "Restored to fully-constrained after delete");

    // Conflicting (red)
    ctrl.edit(d -> {
      d.addConstraint(SketchConstraint.distance("d_bad", "p0", "p1", 25));
    });
    final confDiag = ctrl.editor()?.diagnostic();
    check(confDiag != null && confDiag.status == "conflicting", "Conflicting distance detected");
    final confCurve = ctrl.overlay(0.05).find(c -> c.entityId == "l0") ?? throw "Missing l0";
    check(confCurve.dofState == "conflicting", 'Expected conflicting curve state, got ${confCurve.dofState}');
    check(ctrl.undo() && ctrl.editor()?.diagnostic()?.status == "fully-constrained", "Undo restores clean state");

    // Color distinctness check
    final blue = ViewportSketchOverlay.colorForDof("under");
    final green = ViewportSketchOverlay.colorForDof("constrained");
    final amber = ViewportSketchOverlay.colorForDof("redundant");
    final red = ViewportSketchOverlay.colorForDof("conflicting");
    check(blue != green && green != amber && amber != red && blue != red,
      "All DOF colors are distinct");

    // Hover constraint badge tracking
    ctrl.setHoverConstraint("h0");
    check(ctrl.hoverConstraintId == "h0", "Tracks hovered constraint id");
    ctrl.setHoverConstraint(null);
    check(ctrl.hoverConstraintId == null, "Clears hovered constraint id");

    // Annotation glyph tokens cover key constraints
    check(SketchAnnotationPainter.displayGlyph("//") == "∥"
      && SketchAnnotationPainter.displayGlyph("L") == "⊥"
      && SketchAnnotationPainter.displayGlyph("T") == "⌒"
      && SketchAnnotationPainter.displayGlyph("O") == "◎"
      && SketchAnnotationPainter.displayGlyph("S") == "⇄",
      "Constraint badge symbols mapped");
  }

  static function inlineDimensionAndHxonRoundTrip():Void {
    final scene = EditorScene([]);
    defer scene.dispose();
    check(scene.createCadPart() && scene.createSketch(), "Start part sketch");
    final partId = scene.selectedId;

    // Draw a slot via controller and apply to .part.hxon
    check(scene.sketchSetTool("tool:slot"), "Select slot tool");
    scene.sketchPointer(0, 0, 0, 0.05);
    scene.sketchPointer(2, 0, 0, 0.05);
    scene.sketchPointer(1, 20, 0, 0.05);
    check(scene.sketchKey("2") && scene.sketchKey("0") && scene.sketchKey("Enter"), "Lock slot length 20");
    scene.sketchPointer(1, 10, 4, 0.05);
    check(scene.sketchKey("8") && scene.sketchKey("Enter"), "Lock slot width 8");

    // Find slot length dimension & test inline editing + undo/redo
    final snap = Present.of(scene.sketchDraftSnapshot());
    final distConstraint = snap.viewConstraints().find(c -> c.kind == "distance")
      ?? throw "Slot missing length distance constraint";
    final distId = distConstraint.id;
    check(scene.sketchBeginDimensionEdit(distId), "Begin inline dimension edit");
    check(scene.sketchKey("3") && scene.sketchKey("0") && scene.sketchKey("Enter"), "Commit inline length 30");
    check(scene.sketchEditingDimension() == null, "Inline edit closes after Enter");
    near(Present.of(scene.sketchDraftSnapshot()).viewConstraints().find(c -> c.id == distId)?.value ?? 0, 30.0,
      "Inline edit updated distance to 30");
    check(scene.sketchUndo(), "Undo inline dimension edit");
    near(Present.of(scene.sketchDraftSnapshot()).viewConstraints().find(c -> c.id == distId)?.value ?? 0, 20.0,
      "Undo restored distance to 20");
    check(scene.sketchRedo(), "Redo inline dimension edit");
    near(Present.of(scene.sketchDraftSnapshot()).viewConstraints().find(c -> c.id == distId)?.value ?? 0, 30.0,
      "Redo restored distance to 30");

    // Add a regular polygon and an ellipse inside the same sketch & verify .part.hxon round-trip
    check(scene.sketchSetTool("tool:polygon"), "Select polygon tool");
    scene.sketchPointer(0, 60, 0, 0.05);
    scene.sketchPointer(2, 60, 0, 0.05);
    scene.sketchPointer(1, 68, 0, 0.05);
    scene.sketchPointer(0, 68, 0, 0.05);
    scene.sketchPointer(2, 68, 0, 0.05);

    check(scene.sketchSetTool("tool:ellipse"), "Select ellipse tool");
    scene.sketchPointer(0, -40, 0, 0.05);
    scene.sketchPointer(2, -40, 0, 0.05);
    scene.sketchPointer(0, -30, 0, 0.05);
    scene.sketchPointer(2, -30, 0, 0.05);
    scene.sketchPointer(0, -40, 5, 0.05);
    scene.sketchPointer(2, -40, 5, 0.05);

    check(scene.applySelectedSketchEdit(), "Apply sketch with slot, polygon, and ellipse to .part.hxon");

    // Round-trip encode/decode through SceneCodec
    final encoded = SceneCodec.encode(scene);
    final loaded = EditorScene(SceneCodec.decode(encoded));
    defer loaded.dispose();
    final loadedFeature = loaded.cadSession(partId).document.featureAt(0) as? ConstrainedSketchFeature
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
    commandsRegistered();
    slotCenterAndOverall();
    polygonAcrossFlatsAndClamp();
    ellipseHudAndSolve();
    modifyAndPatternTools();
    dofColorsAndConstraintBadges();
    inlineDimensionAndHxonRoundTrip();
    assertNoLeaks(before.get_shapeCount(), before.get_meshCount(), before.get_operationCount(),
      "SketcherWave2Tests");
    println("Sketcher wave 2 tests passed (0 OCCT handle leaks)");
  }
}
