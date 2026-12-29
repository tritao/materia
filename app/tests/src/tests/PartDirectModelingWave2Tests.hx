package tests;

import CadKit;
import app.core.ui.PerspectiveCamera;
import app.scene.GeneratedMeshes;
import app.scene.SelectionReference.PickedFace;
import haxeon.ui.editing.EditorDocument;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.PartContextPopover;
import materia.cad.ui.PartHandles;
import materia.cad.ui.PartThreadDraft;
import materia.cad.ui.SceneCadAdapter;

/**
 * Headless end-to-end tests for Track D1: Interactive 3D Viewport Direct Modeling Wave 2
 * (Surface-aware `PartContextPopover`, Wave 5-7 feature drafts, `PartHandles` drags, 60fps
 * `HxonPartFastPreview` Manifold templates, undo/redo round-trips, and zero OCCT handle leaks).
 */
@:access(materia.cad.ui.PartHandles) @:access(app.scene.EditorScene)
class PartDirectModelingWave2Tests {
  static function editorScene(part:HxonPartProject):app.scene.EditorScene
    return ((part.scene as? SceneCadAdapter)?.host as? app.scene.EditorScene)
      ?? throw Exception("Expected EditorScene");

  static function openPart(source:String, owner:EditorDocument):HxonPartProject
    return HxonPartProject.openWith(source, owner, (item, doc,
      meshes) -> SceneCadAdapter.of(app.scene.EditorScene([item], doc, null, GeneratedMeshes(meshes)))).part;

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "PartDirectModelingWave2Tests failed: " + message;
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.5):Void {
    if (Math.abs(actual - expected) > tolerance) {
      throw 'PartDirectModelingWave2Tests failed ($message): expected $expected, got $actual';
    }
  }

  static function findFace(shape:materia.cad.Shape, predicate:(materia.cad.Shape) -> Bool):Int {
    final count = shape.subshapeCount(CadKit.ShapeKind.Face);
    for (i in 0...count) {
      final f = shape.subshape(CadKit.ShapeKind.Face, i);
      defer f.close();
      if (predicate(f)) return i;
    }
    return -1;
  }

  static function findLineEdge(shape:materia.cad.Shape, predicate:(materia.cad.Shape) -> Bool):Int {
    final count = shape.subshapeCount(CadKit.ShapeKind.Edge);
    for (i in 0...count) {
      final e = shape.subshape(CadKit.ShapeKind.Edge, i);
      defer e.close();
      if (e.curveKind() == CadKit.CurveKind.Line && predicate(e)) return i;
    }
    return -1;
  }

  static function rectSketchSource(extra:String = ""):String {
    return 'part "Direct Wave2" #dw1 {\n'
      + '  length_unit = "mm"\n'
      + '  constrained "Base" #s1 {\n'
      + '    plane = "XY"\n'
      + '    point #p1 { x = 0mm y = 0mm }\n'
      + '    point #p2 { x = 80mm y = 0mm }\n'
      + '    point #p3 { x = 80mm y = 50mm }\n'
      + '    point #p4 { x = 0mm y = 50mm }\n'
      + '    line #l1 { start = "p1" end = "p2" }\n'
      + '    line #l2 { start = "p2" end = "p3" }\n'
      + '    line #l3 { start = "p3" end = "p4" }\n'
      + '    line #l4 { start = "p4" end = "p1" }\n'
      + '    fixed #c1 { point = "p1" }\n'
      + '    horizontal #c2 { line = "l1" }\n'
      + '    vertical #c3 { line = "l2" }\n'
      + '    horizontal #c4 { line = "l3" }\n'
      + '    vertical #c5 { line = "l4" }\n'
      + '    distance "Width" #c6 { start = "p1" end = "p2" length = 80mm }\n'
      + '    distance "Height" #c7 { start = "p2" end = "p3" length = 50mm }\n'
      + '  }\n'
      + extra
      + '}\n';
  }

  static function isoPitchTableTrack():Void {
    final expected:Array<{d:Float, p:Float, label:String}> = [
      {d: 3.0, p: 0.5, label: "M3×0.5"},
      {d: 4.0, p: 0.7, label: "M4×0.7"},
      {d: 5.0, p: 0.8, label: "M5×0.8"},
      {d: 6.0, p: 1.0, label: "M6×1.0"},
      {d: 8.0, p: 1.25, label: "M8×1.25"},
      {d: 10.0, p: 1.5, label: "M10×1.5"},
      {d: 12.0, p: 1.75, label: "M12×1.75"},
      {d: 16.0, p: 2.0, label: "M16×2.0"},
      {d: 20.0, p: 2.5, label: "M20×2.5"},
      {d: 24.0, p: 3.0, label: "M24×3.0"}
    ];
    for (row in expected) {
      final inferred = PartThreadDraft.inferIsoMetric(row.d, false);
      near(inferred.nominal, row.d, "ISO nominal " + row.label, 1e-6);
      near(inferred.pitch, row.p, "ISO pitch " + row.label, 1e-6);
      check(inferred.designation == row.label, 'Expected ${row.label}, got ${inferred.designation}');
    }
    // Internal tap-drill bore Ø6.8mm -> M8×1.25
    final tap = PartThreadDraft.inferIsoMetric(6.8, true);
    check(tap.designation == "M8×1.25", 'Tap drill Ø6.8mm inferred as M8×1.25 (got ${tap.designation})');
  }

  static function splitBodyTrack():Void {
    final owner = EditorDocument("test-split");
    final source = 'part "Split Block" #sb1 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Base" #b1 { x = 40mm y = 30mm z = 20mm align = ["min", "min", "min"] }\n'
      + '}\n';
    final part = openPart(source, owner);
    defer part.close();
    final scene = editorScene(part);
    final handles = PartHandles(part, SceneCadAdapter.of(scene));
    defer handles.dispose();

    final origVol = (part.current.partDocument ?? throw Exception("Missing doc")).result().volume();
    near(origVol, 24000.0, "Initial block volume 40*30*20 = 24000", 1.0);

    // 1. Pick planar top face -> PartContextPopover offers "Split body" (id = "split").
    final topFaceIdx = findFace((part.current.partDocument ?? throw Exception("Missing doc")).result(),
      f -> f.surfaceKind() == CadKit.SurfaceKind.Plane && f.faceNormal().get_z() > 0.99);
    check(topFaceIdx >= 0, "Found planar top face");
    scene.select(part.objectId);
    scene.selection.pickedFace = PickedFace(topFaceIdx, [0.0, 0.0, 10.0], "b1.top");

    final faceCtx = PartContextPopover.describe(SceneCadAdapter.of(scene));
    check(faceCtx != null && faceCtx.actions.exists(a -> a.id == "split" && a.label == "Split body")
      && faceCtx.actions.exists(a -> a.id == "sketch-on-face")
      && faceCtx.actions.exists(a -> a.id == "hole"),
      "Planar face popover exposes Split body alongside Sketch on face and Hole");

    // 2. Execute Split body -> opens live PartSplitDraft + PartHandles offset/flip handle.
    check(PartContextPopover.execute(SceneCadAdapter.of(scene), "split") && part.splitDraft != null,
      "Executing split action opens live PartSplitDraft");
    final specs = handles.activeHandles();
    check(specs.length == 1 && specs[0].id.startsWith("split:offset:") && specs[0].canFlip,
      "Split draft exposes reversible offset drag handle");

    // 3. Drive 60fps Manifold fast preview ticks for offset drag and keep-side flip.
    check(specs[0].apply(-6.0, true, true), "First fast split tick (-6mm, keep negative) succeeds");
    check(specs[0].apply(-8.0, true, true), "Second fast split tick (-8mm) hits zero-reparse template");
    check(part.fastPreviewActive && part.fastTemplateHits >= 1 && part.exactFallbackCount == 0,
      'Split drag ran on 60fps Manifold template (fast=${part.fastPreviewCount}, tmpl=${part.fastTemplateHits}, fallback=${part.exactFallbackCount})');

    // Commit with offset = -8mm, keep = negative -> keeps z in [0..12], volume = 40*30*12 = 14400.
    check(specs[0].apply(-8.0, true, false), "Exact OCCT reconcile at -8mm keep negative");
    switch part.applyFeature() {
      case Ok(true):
      case other: throw 'Expected split commit, got $other';
    }
    check(part.current.source.contains("split "), "Committed source contains block split");
    final volNeg = (part.current.partDocument ?? throw Exception("Missing doc")).result().volume();
    near(volNeg, 14400.0, "Split (-8mm, keep negative) leaves 40*30*12 = 14400 mm³", 1.0);

    // 4. Re-open the split feature, flip keep-side via PartHandles.flipHandle(), commit -> keeps z in [12..20] = 9600!
    final splitIdx = part.timeline.map(s -> s.id).indexOf("sp1");
    check(splitIdx >= 0 && part.beginFeature(splitIdx), "Reopens committed split feature");
    check(handles.flipHandle(), "PartHandles.flipHandle flips keep side negative -> positive");
    check(part.splitDraft?.keep == "positive", "Flipped split draft keep side is positive");
    switch part.applyFeature() {
      case Ok(true):
      case other: throw 'Expected flipped split commit, got $other';
    }
    final volPos = (part.current.partDocument ?? throw Exception("Missing doc")).result().volume();
    near(volPos, 9600.0, "Flipped split (-8mm, keep positive) leaves 40*30*8 = 9600 mm³", 1.0);
    near(volNeg + volPos, origVol, "Negative + positive split halves sum to exact original volume", 2.0);

    // 5. Undo/redo round-trip.
    check(owner.undo(), "Undo flipped split");
    near((part.current.partDocument ?? throw Exception("Missing doc")).result().volume(), 14400.0,
      "Undo restores negative split volume", 1.0);
    check(owner.undo(), "Undo initial split");
    near((part.current.partDocument ?? throw Exception("Missing doc")).result().volume(), 24000.0,
      "Second undo restores full unsplit block volume", 1.0);
    check(owner.redo(), "Redo initial split");
    near((part.current.partDocument ?? throw Exception("Missing doc")).result().volume(), 14400.0,
      "Redo restores split block volume", 1.0);

    // 6. Datum plane pick -> PartContextPopover offers Sketch on plane + Split body (`plane = #dp1`).
    switch part.addDatumPlane("XY", 7.0) {
      case Ok(true):
      case other: throw 'Expected datum plane creation, got $other';
    }
    scene.selection.pickedFace = null;
    scene.selection.selectedCadEdgeIndex = -1;
    check(part.selectDatumPlane("dp1"), "Selects datum plane dp1");
    final dpCtx = PartContextPopover.describe(SceneCadAdapter.of(scene));
    check(dpCtx != null && dpCtx.actions.exists(a -> a.id == "sketch-on-plane" && a.primary)
      && dpCtx.actions.exists(a -> a.id == "split"),
      "Datum plane popover offers Sketch on plane (primary) and Split body");
    check(PartContextPopover.execute(SceneCadAdapter.of(scene), "split") && part.splitDraft != null,
      "Executing Split body on datum plane opens live PartSplitDraft");
    check(part.splitDraft?.planeRef == "dp1", "Datum split draft references dp1");
    switch part.applyFeature() {
      case Ok(true):
      case other: throw 'Expected datum split commit, got $other';
    }
    check(part.current.source.contains("plane = #dp1"),
      "Datum plane split wrote clean `plane = #dp1` reference in .part.hxon");
    near((part.current.partDocument ?? throw Exception("Missing doc")).result().volume(), 6000.0,
      "Split by Z=7mm datum plane on [0..12] block leaves 40*30*5 = 6000 mm³", 1.0);
  }

  static function holeWave56Track():Void {
    final owner = EditorDocument("test-hole-wave56");
    final source = 'part "Flange Plate" #fp1 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Plate" #b1 { x = 80mm y = 80mm z = 12mm align = ["centre", "centre", "min"] }\n'
      + '}\n';
    final part = openPart(source, owner);
    defer part.close();
    final scene = editorScene(part);
    final handles = PartHandles(part, SceneCadAdapter.of(scene));
    defer handles.dispose();

    final topFaceIdx = findFace((part.current.partDocument ?? throw Exception("Missing doc")).result(),
      f -> f.surfaceKind() == CadKit.SurfaceKind.Plane && f.faceNormal().get_z() > 0.99);
    check(topFaceIdx >= 0, "Found top planar face on plate");
    scene.select(part.objectId);
    scene.selection.pickedFace = PickedFace(topFaceIdx, [0.0, 0.0, 6.0], "b1.top");

    check(PartContextPopover.execute(SceneCadAdapter.of(scene), "hole") && part.featureDraft?.hole != null,
      "Popover Hole action opens live PartHoleDraft");
    final hole = part.featureDraft?.hole ?? throw Exception("Missing PartHoleDraft");

    // Verify through_all disables manual depth and blind re-enables it.
    check(hole.throughAll && !hole.visible("depth"), "through_all = true auto-disables manual depth field");
    hole.throughAll = false;
    check(hole.visible("depth"), "through_all = false enables manual depth field");
    check(handles.activeHandles().exists(h -> h.id.startsWith("hole:depth:")),
      "Blind hole exposes 3D depth handle");

    // Configure Wave 5-6: counterbore + through_all = true + 6x bolt-circle pattern!
    hole.throughAll = true;
    hole.style = "counterbore";
    check(hole.setField("diameter", "6 mm"), "Sets bore diameter = 6mm");
    check(hole.setField("counterbore_diameter", "10 mm"), "Sets counterbore_diameter = 10mm");
    check(hole.setField("counterbore_depth", "3 mm"), "Sets counterbore_depth = 3mm");
    hole.setBoltCircle(40.0, 6, 0.0, 360.0);

    final specs = handles.activeHandles();
    check(!specs.exists(h -> h.id.startsWith("hole:depth:")), "through_all = true hides depth handle");
    final cbHandle = specs.find(h -> h.id.startsWith("hole:cbore-depth:"));
    final bcHandle = specs.find(h -> h.id.startsWith("hole:bolt-circle:"));
    check(cbHandle != null && bcHandle != null,
      "Counterbore + bolt-circle hole exposes CB Depth and BC R drag handles");

    // Drive 60fps Manifold fast preview ticks for CBore depth and bolt-circle radius!
    if (cbHandle != null && bcHandle != null) {
      check(cbHandle.apply(4.0, false, true), "First fast hole tick (CB depth 4mm) activates OP_MESH_INPUT prefix");
      check(bcHandle.apply(22.0, false, true), "Second fast hole tick (BC R 22mm -> Ø44mm) mutates template in-place");
      check(part.fastPreviewActive && part.prefixCacheHits >= 1 && part.fastTemplateHits >= 1
        && part.exactFallbackCount == 0,
        'Hole CBore+bolt-circle drag ran 100% on Manifold fast preview (prefix=${part.prefixCacheHits}, tmpl=${part.fastTemplateHits}, fallback=${part.exactFallbackCount})');
      check(bcHandle.apply(22.0, false, false), "Exact OCCT reconcile for 6x CBore bolt-circle");
    }

    switch part.applyFeature() {
      case Ok(true):
      case other: throw 'Expected committed CBore bolt-circle hole, got $other';
    }
    check(part.current.source.contains("counterbore_diameter = 10mm")
      && part.current.source.contains("counterbore_depth = 4mm")
      && part.current.source.contains("through_all = true")
      && part.current.source.contains("bolt_circle_diameter = 44mm")
      && part.current.source.contains("count = 6"),
      "Committed .part.hxon contains clean Wave 5-6 counterbore, through_all, and bolt-circle fields");

    // Expected volume: 80*80*12 - 6 * (pi * 3^2 * 8 + pi * 5^2 * 4) = 76800 - 6 * pi * (72 + 100) = 76800 - 1032*pi
    final expectedVol = 76800.0 - 1032.0 * Math.PI;
    final actualVol = (part.current.partDocument ?? throw Exception("Missing doc")).result().volume();
    near(actualVol, expectedVol, "6x counterbored through-hole bolt-circle exact OCCT volume", 2.0);

    // Undo / redo round-trip.
    check(owner.undo(), "Undo 6x CBore bolt-circle hole");
    near((part.current.partDocument ?? throw Exception("Missing doc")).result().volume(), 76800.0,
      "Undo restores exact unperforated plate volume", 1.0);
    check(owner.redo(), "Redo 6x CBore bolt-circle hole");
    near((part.current.partDocument ?? throw Exception("Missing doc")).result().volume(), expectedVol,
      "Redo restores exact 6x CBore bolt-circle volume", 2.0);
  }

  static function cylinderThreadAndCoaxialHoleTrack():Void {
    final owner = EditorDocument("test-thread-shaft");
    final source = 'part "M8 Shaft" #ms1 {\n'
      + '  length_unit = "mm"\n'
      + '  cylinder "Shaft" #b1 { radius = 4mm from = 0mm to = 20mm }\n'
      + '}\n';
    final part = openPart(source, owner);
    defer part.close();
    final scene = editorScene(part);
    final handles = PartHandles(part, SceneCadAdapter.of(scene));
    defer handles.dispose();

    final shape = (part.current.partDocument ?? throw Exception("Missing doc")).result();
    final origVol = shape.volume();
    near(origVol, Math.PI * 16.0 * 20.0, "Initial Ø8x20mm shaft volume", 1.0);

    final cylFaceIdx = findFace(shape, f -> f.surfaceKind() == CadKit.SurfaceKind.Cylinder);
    check(cylFaceIdx >= 0, "Found cylindrical shaft face");
    scene.select(part.objectId);
    scene.selection.pickedFace = PickedFace(cylFaceIdx, [4.0, 0.0, 0.0], "b1.side");

    // 1. Verify cylindrical face geometry detection (external shaft Ø8mm) & popover actions!
    final cylInfo = part.pickedCylinderInfo();
    check(cylInfo != null && !cylInfo.isInternal, "Detected external cylindrical shaft");
    near(cylInfo?.diameterMm ?? 0.0, 8.0, "Shaft diameter is 8mm", 0.01);

    final cylCtx = PartContextPopover.describe(SceneCadAdapter.of(scene));
    check(cylCtx != null && cylCtx.actions.exists(a -> a.id == "thread" && a.primary && a.label == "Thread M8×1.25")
      && cylCtx.actions.exists(a -> a.id == "coaxial-hole"),
      'Cylindrical face popover exposes primary "Thread M8×1.25" and "Coaxial Hole"');

    // 2. Execute Thread -> opens live PartThreadDraft auto-populated with M8x1.25 external!
    check(PartContextPopover.execute(SceneCadAdapter.of(scene), "thread") && part.threadDraft != null,
      "Popover Thread action opens live PartThreadDraft");
    final td = part.threadDraft ?? throw Exception("Missing PartThreadDraft");
    near(td.diameterMm(), 8.0, "Auto-inferred diameter 8mm", 0.01);
    near(td.pitchMm(), 1.25, "Auto-inferred ISO coarse pitch 1.25mm", 0.01);
    check(td.side == "external", "Auto-selected external thread side for shaft");

    // 3. Verify PartHandles exposes thread length handle & drives 60fps Manifold preview!
    final specs = handles.activeHandles();
    check(specs.length == 1 && specs[0].id.startsWith("thread:length:"),
      "Thread draft exposes thread length drag handle along cylinder axis");
    check(specs[0].apply(10.0, false, true), "Thread length fast preview tick (10mm) runs on Manifold");
    check(part.fastPreviewActive && part.exactFallbackCount == 0,
      'Thread length drag ran on Manifold fast preview (fast=${part.fastPreviewCount}, fallback=${part.exactFallbackCount})');
    check(specs[0].apply(10.0, false, false), "Exact OCCT reconcile for 10mm M8×1.25 thread");

    switch part.applyFeature() {
      case Ok(true):
      case other: throw 'Expected committed thread feature, got $other';
    }
    check(part.current.source.contains("thread ") && part.current.source.contains("diameter = 8mm")
      && part.current.source.contains("pitch = 1.25mm") && part.current.source.contains("length = 10mm")
      && part.current.source.contains('side = "external"'),
      "Committed .part.hxon contains clean M8×1.25 external thread block");
    final threadedVol = (part.current.partDocument ?? throw Exception("Missing doc")).result().volume();
    check(threadedVol < origVol - 10.0 && threadedVol > origVol * 0.5,
      'Physical 3D thread cut reduced shaft volume cleanly (orig=$origVol, threaded=$threadedVol)');

    // Undo / redo round-trip.
    check(owner.undo(), "Undo thread feature");
    near((part.current.partDocument ?? throw Exception("Missing doc")).result().volume(), origVol,
      "Undo restores unthreaded shaft volume", 1.0);
    check(owner.redo(), "Redo thread feature");
    near((part.current.partDocument ?? throw Exception("Missing doc")).result().volume(), threadedVol,
      "Redo restores threaded shaft volume", 1.0);

    // 4. Verify Coaxial Hole on cylindrical shaft locks center to axis + internal bore detection!
    final shaftPart = openPart(source, EditorDocument("test-coaxial-hole"));
    defer shaftPart.close();
    final shaftScene = editorScene(shaftPart);
    final shaftShape = (shaftPart.current.partDocument ?? throw Exception("Missing doc")).result();
    final shaftCylIdx = findFace(shaftShape, f -> f.surfaceKind() == CadKit.SurfaceKind.Cylinder);
    shaftScene.select(shaftPart.objectId);
    shaftScene.selection.pickedFace = PickedFace(shaftCylIdx, [4.0, 0.0, 8.0], "b1.side");

    check(PartContextPopover.execute(SceneCadAdapter.of(shaftScene),
      "coaxial-hole") && shaftPart.featureDraft?.hole != null,
      "Popover Coaxial Hole opens live PartHoleDraft on cylinder end face");
    final coaxHole = shaftPart.featureDraft?.hole ?? throw Exception("Missing coaxial hole draft");
    near(materia.cad.sketch.edit.DimensionInput.parse(coaxHole.field("x")?.text ?? "99",
      materia.cad.parametric.ParameterKind.Length, "mm").canonical, 0.0, "Coaxial hole X locked to 0", 0.01);
    near(materia.cad.sketch.edit.DimensionInput.parse(coaxHole.field("y")?.text ?? "99",
      materia.cad.parametric.ParameterKind.Length, "mm").canonical, 0.0, "Coaxial hole Y locked to 0", 0.01);
    switch shaftPart.applyFeature() {
      case Ok(true):
      case other: throw 'Expected committed coaxial hole, got $other';
    }
    // Now pick the newly cut internal bore cylinder face and verify internal detection!
    final boredShape = (shaftPart.current.partDocument ?? throw Exception("Missing doc")).result();
    final boreFaceIdx = findFace(boredShape, f -> {
      if (f.surfaceKind() != CadKit.SurfaceKind.Cylinder) return false;
      return f.faceAxis().get_radius() < 3.0;
    });
    check(boreFaceIdx >= 0, "Found internal bore cylindrical face");
    shaftScene.selection.pickedFace = PickedFace(boreFaceIdx, [0.0, 0.0, 0.0]);
    final boreInfo = shaftPart.pickedCylinderInfo();
    check(boreInfo != null && boreInfo.isInternal, "Internal bore normal orientation detected as isInternal = true");
    final boreCtx = PartContextPopover.describe(SceneCadAdapter.of(shaftScene));
    check(boreCtx != null && boreCtx.actions.exists(a -> a.id == "thread" && a.primary),
      "Internal bore face popover offers primary Thread action");
    check(PartContextPopover.execute(SceneCadAdapter.of(shaftScene),
      "thread") && shaftPart.threadDraft?.side == "internal",
      "Thread draft on internal bore auto-selects side = internal");
    shaftPart.cancelFeature();
  }

  static function sheetFlangeDraftTrack():Void {
    final owner = EditorDocument("test-sheet-flange-wave2");
    final part = openPart(rectSketchSource(), owner);
    defer part.close();
    final scene = editorScene(part);
    final handles = PartHandles(part, SceneCadAdapter.of(scene));
    defer handles.dispose();

    switch part.addSheetBase(2.0, "steel.mild", 0.4) {
      case Ok(true):
      case other: throw 'Expected sheetBase creation, got $other';
    }
    check(part.isSheetPart, "Part is a sheet-metal part");

    // Pick a straight boundary edge along the +X wall side (x = 80, parallel to Y).
    final shape = (part.current.partDocument ?? throw Exception("Missing doc")).result();
    final edgeIdx = findLineEdge(shape, e -> {
      final eb = e.bounds();
      final mx = (eb.get_min().get_x() + eb.get_max().get_x()) * 0.5;
      final t = e.tangentAt(0.5);
      return Math.abs(mx - 80.0) < 0.05 && Math.abs(t.get_y()) > 0.99;
    });
    check(edgeIdx >= 0, "Found straight +X boundary edge on sheetBase");
    scene.select(part.objectId);
    scene.selection.selectedCadEdgeIndex = edgeIdx;

    // 1. Verify PartContextPopover offers "+ Sheet Flange" as primary action on sheet-metal edge!
    final edgeCtx = PartContextPopover.describe(SceneCadAdapter.of(scene));
    check(edgeCtx != null && edgeCtx.actions.length >= 3
      && edgeCtx.actions[0].id == "sheet-flange" && edgeCtx.actions[0].primary
      && edgeCtx.actions[0].label == "+ Sheet Flange",
      "Sheet-metal edge popover offers primary + Sheet Flange action");

    // 2. Execute + Sheet Flange -> opens live SheetFlangeDraft + length & bend angle PartHandles!
    check(PartContextPopover.execute(SceneCadAdapter.of(scene), "sheet-flange") && part.sheetFlangeDraft != null,
      "Popover + Sheet Flange opens live SheetFlangeDraft");
    final specs = handles.activeHandles();
    final lenHandle = specs.find(h -> h.id.startsWith("sheetFlange:length:"));
    final angHandle = specs.find(h -> h.id.startsWith("sheetFlange:angle:"));
    check(lenHandle != null && lenHandle.canFlip && angHandle != null,
      "Sheet flange draft exposes reversible length handle and bend angle handle");

    // 3. Drive 60fps Manifold fast preview ticks for length drag and bend angle drag!
    if (lenHandle != null && angHandle != null) {
      check(lenHandle.apply(30.0, false, true), "First fast sheetFlange tick (length 30mm) lowers to Manifold");
      check(lenHandle.apply(35.0, false, true),
        "Second fast sheetFlange tick (length 35mm) hits zero-reparse template");
      check(part.fastPreviewActive && part.fastTemplateHits >= 1 && part.exactFallbackCount == 0,
        'Sheet flange length drag ran on Manifold template (fast=${part.fastPreviewCount}, tmpl=${part.fastTemplateHits}, fallback=${part.exactFallbackCount})');
      check(angHandle.apply(60.0, false, true), "Fast sheetFlange bend angle tick (60deg) runs on Manifold");
      check(part.fastPreviewActive && part.exactFallbackCount == 0,
        "Sheet flange angle drag ran on Manifold with zero OCCT fallback");
      check(angHandle.apply(90.0, false, false), "Exact OCCT reconcile for 35mm @ 90deg flange");
    }

    // 4. Commit and verify bend table + geometry + undo/redo!
    switch part.applyFeature() {
      case Ok(true):
      case other: throw 'Expected committed sheetFlange, got $other';
    }
    check(part.current.source.contains("sheetFlange ") && part.current.source.contains("length = 35mm")
      && part.current.source.contains("angle = 90deg"),
      "Committed .part.hxon contains clean sheetFlange block (35mm @ 90deg)");
    check(part.sheetBends().length == 1, "Committed sheet flange produces 1 bend");
    final zMax = (part.current.partDocument ?? throw Exception("Missing doc")).result().bounds().get_max().get_z();
    check(zMax > 30.0, '90deg 35mm flange extends above Z=30mm (got $zMax)');

    check(owner.undo(), "Undo sheet flange");
    check(part.sheetBends().length == 0, "Undo removes flange bend");
    check(owner.redo(), "Redo sheet flange");
    check(part.sheetBends().length == 1, "Redo restores flange bend");
  }

  static function cameraHandleDragSmoke():Void {
    // End-to-end 3D viewport projection + pointer drag through PartHandles on a live split draft!
    final owner = EditorDocument("test-split-pointer-drag");
    final source = 'part "Drag Split" #ds1 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Base" #b1 { x = 40mm y = 30mm z = 20mm align = ["min", "min", "min"] }\n'
      + '}\n';
    final part = openPart(source, owner);
    defer part.close();
    final scene = editorScene(part);
    final handles = PartHandles(part, SceneCadAdapter.of(scene));
    defer handles.dispose();

    final topFaceIdx = findFace((part.current.partDocument ?? throw Exception("Missing doc")).result(),
      f -> f.surfaceKind() == CadKit.SurfaceKind.Plane && f.faceNormal().get_z() > 0.99);
    scene.select(part.objectId);
    scene.selection.pickedFace = PickedFace(topFaceIdx, [0.0, 0.0, 10.0], "b1.top");
    check(PartContextPopover.execute(SceneCadAdapter.of(scene), "split"), "Opens split draft for pointer drag");

    final camera = PerspectiveCamera();
    camera.setAngle(-Math.PI / 4, 0.6);
    camera.setTarget(0.02, 0.015, 0.01, 0.18);
    final specs = handles.activeHandles();
    check(specs.length == 1, "Split draft has 1 handle");
    final proj = PartHandles.projectHandle(specs[0], camera, 900.0, 650.0);
    check(proj != null, "Split handle projects onto camera viewport");
    if (proj != null) {
      final beforeVal = specs[0].value;
      check(handles.begin(camera, 900.0, 650.0, proj.tx, proj.ty), "Pointer press on handle tip starts drag");
      handles.move(-proj.dx * 20.0, -proj.dy * 20.0);
      final movedVal = handles.drag?.value ?? beforeVal;
      check(Math.abs(movedVal - beforeVal) > 0.2, 'Pointer drag moved split offset ($beforeVal -> $movedVal)');
      handles.finish(false); // Cancel drag restores original offset
      near(part.splitDraft?.offsetMm() ?? 99.0, beforeVal, "Cancelled drag restores original offset", 0.05);
    }
    part.cancelFeature();
  }

  public static function run():Void {
    // Warm up once before capturing baseline OCCT resource counts so lazy static caches don't skew counts.
    isoPitchTableTrack();
    final before = CadKit.resourceCountsGetChecked();
    splitBodyTrack();
    holeWave56Track();
    cylinderThreadAndCoaxialHoleTrack();
    sheetFlangeDraftTrack();
    cameraHandleDragSmoke();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(),
      'Zero OCCT shape leaks (before=${before.get_shapeCount()}, after=${after.get_shapeCount()})');
    check(after.get_meshCount() == before.get_meshCount(),
      'Zero OCCT mesh leaks (before=${before.get_meshCount()}, after=${after.get_meshCount()})');
    check(after.get_operationCount() == before.get_operationCount(),
      'Zero OCCT operation leaks (before=${before.get_operationCount()}, after=${after.get_operationCount()})');
    println("Part direct modeling Wave 2 tests passed (0 OCCT handle leaks)");
  }
}
