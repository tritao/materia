package tests;

import app.chrome.SceneAddMenu;
import materia.cad.ui.SceneCadAdapter;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.editor.viewport.ViewportOverlayLayer.ViewportOverlayStack;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.PerspectiveCamera;
import app.scene.SelectionReference.PickedFace;
import app.session.EditorSessionManager;
import app.viewport.ViewportClipPlane;
import app.viewport.ViewportClipPlane.SectionClipState;
import app.viewport.ViewportOrientationCube;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.ui.CadFeatureEditing;
import materia.cad.ui.FastPreviewController;
import materia.cad.ui.FastPreviewController.LatestWinsAsyncWorker;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.MechanicalDrawingSession;
import materia.cad.ui.MechanicalDrawingSession.DrawingTool;
import materia.cad.ui.PartContextPopover;
import materia.cad.ui.PartHandles;
import materia.cad.ui.SketchAnnotationPainter;
import materia.cad.ui.ViewportSketchOverlay;
import haxeon.ui.Canvas;
import haxeon.ui.FontCollection;
import haxeon.ui.core.Command;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.UiKey;
import haxeon.ui.editing.EditorDocument;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintContextBar;
import materia.sim.blueprint.ui.BlueprintViewportHandles;
import materia.spatial.Millimetres;
import materia.spatial.Radians;
import std.async.Scheduler;
import std.fs.Files;
import std.fs.TempDir;
import std.thread.Mutex;
import std.time.Clock;
import app.scene.GeneratedMeshes;

/**
 * End-to-end verification for the four interactive CAD parity tracks:
 *   1. 3D viewport drag handles (`PartHandles`) on `.part.hxon` feature drafts
 *   2. Sheet metal in `.part.hxon` (`HxonPartProject` base/flange/flat-view/DXF/SVG) + Add-menu retirement of `cad-part`
 *   3. Datum planes & axes in `.part.hxon` (`addDatumPlane`, `addFaceDatumPlane`, `beginDatumPlaneSketch`)
 *   4. Interactive 3D ViewCube (`ViewportOrientationCube`) hit-testing, hover state, and orientation targets
 */
@:access(materia.cad.ui.PartHandles) @:access(app.scene.EditorScene)
class PartCadParityTests {
  static function editorScene(part:HxonPartProject):app.scene.EditorScene
    return ((part.scene as? SceneCadAdapter)?.host as? app.scene.EditorScene)
      ?? throw Exception("Expected EditorScene");

  static function openPart(source:String, owner:EditorDocument):HxonPartProject
    return HxonPartProject.openWith(source, owner, (item, doc,
      meshes) -> SceneCadAdapter.of(app.scene.EditorScene([item], doc, null, GeneratedMeshes(meshes)))).part;
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "PartCadParityTests failed: " + message;
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.2):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw 'PartCadParityTests failed ($message): expected $expected, got $actual';
  }

  static function rectSketchSource(extra:String = ""):String {
    return 'part "Sheet Test" #sm1 {\n'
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

  static function viewCubeTrack():Void {
    final cube = ViewportOrientationCube();
    defer cube.dispose();
    final camera = PerspectiveCamera();
    camera.setAngle(ViewportOrientationCube.ISO.yaw, ViewportOrientationCube.ISO.pitch);
    camera.setTarget(0.0, 0.0, 0.0, 0.5);
    final w = 1000.0;
    final h = 700.0;

    // Scan top-right cube box to verify TOP, FRONT, RIGHT faces and ISO pill are all hittable from isometric view.
    final seen = Map<String, Bool>();
    var topHitX = -1.0;
    var topHitY = -1.0;
    var y = 6.0;
    while (y < 140.0) {
      var x = w - 130.0;
      while (x < w - 4.0) {
        final target = cube.hit(x, y, w, h, camera);
        if (target != null) {
          seen.set(target.id, true);
          if (target.id == "top" && topHitX < 0) {
            topHitX = x;
            topHitY = y;
          }
        }
        x += 4.0;
      }
      y += 4.0;
    }
    check(seen.get("top") == true, "ViewCube exposes TOP face from isometric view");
    check(seen.get("front") == true, "ViewCube exposes FRONT face from isometric view");
    check(seen.get("right") == true, "ViewCube exposes RIGHT face from isometric view");
    check(seen.get("iso") == true, "ViewCube exposes ISO pill");
    check(cube.hit(20.0, 20.0, w, h, camera) == null, "Misses outside ViewCube region");

    check(topHitX >= 0 && cube.updateHover(topHitX, topHitY, w, h, camera), "Hover transitions to TOP face");
    final revAfterHover = cube.revision;
    check(cube.updateHover(topHitX, topHitY, w, h, camera) && cube.revision == revAfterHover,
      "Repeated hover on same face keeps hover active without revision churn");
    check(cube.clearHover(), "clearHover clears active hover");
    check(!cube.clearHover(), "Repeated clearHover is a no-op");

    // Verify SceneAddMenu creates HXON parts (`editor.new-part`) instead of legacy JSON `cad-part`.
    var invokedNewPart = false;
    var invokedLegacyPart = false;
    final commands = CommandRegistry();
    commands.register(Command("editor.new-part", "New part", () -> invokedNewPart = true));
    commands.register(Command("scene.create-part", "Add empty CAD part", () -> invokedLegacyPart = true));
    final items = SceneAddMenu.items(commands, CommandContext(EditorDocument("test")), () -> {},
      app.workbench.BuiltinWorkbenches.defaultBundle().createObjectKinds());
    final newPartItem = items.find(item -> item.label == "New part");
    check(newPartItem != null, "SceneAddMenu offers New part for modern .part.hxon authoring");
    check(items.find(item -> item.label == "Empty part") == null,
      "SceneAddMenu retires legacy Empty part (cad-part)");
    if (newPartItem != null && newPartItem.onSelect != null) newPartItem.onSelect.call();
    check(invokedNewPart && !invokedLegacyPart, "SceneAddMenu New part executes editor.new-part");
  }

  static function partHandlesTrack():Void {
    final owner = EditorDocument("test");
    final source = rectSketchSource('  extrude "Pad 1" #b1 { source = "s1" amount = 10mm }\n');
    final part = openPart(source, owner);
    defer part.close();
    final handles = PartHandles(part, part.scene);
    defer handles.dispose();

    final camera = PerspectiveCamera();
    camera.setAngle(-Math.PI / 4, 0.6);
    camera.setTarget(0.0, 0.0, 0.0, 0.25);
    final w = 900.0;
    final h = 650.0;

    check(handles.activeHandles().length == 0, "No handles when no feature draft is open");

    final padIdx = part.timeline.map(s -> s.id).indexOf("b1");
    check(padIdx >= 0 && part.beginFeature(padIdx), "Opens Pad draft for 3D handle editing");
    final specs = handles.activeHandles();
    check(specs.length == 1, "Extrude draft exposes one 3D depth handle");
    near(specs[0].value, 10.0, "Handle reads initial 10mm depth");

    // Project handle tip and begin drag at the tip.
    final proj = PartHandles.projectHandle(specs[0], camera, w, h);
    check(proj != null, "Handle projects onto viewport");
    if (proj != null) {
      check(handles.begin(camera, w, h, proj.tx, proj.ty), "Clicking handle tip starts drag");
      check(handles.drag != null, "PartHandles reports active drag");
      // Type "25" for exact 25mm depth and commit.
      check(handles.typeValue(UiKey.Value2), "Typed digit 2 accepted");
      check(handles.typeValue(UiKey.Value5), "Typed digit 5 accepted");
      check(handles.canAccept(), "Typed depth 25 is valid");
      handles.finish(true);
      check(handles.drag == null, "Finish ends drag");
      switch part.applyFeature() {
        case Ok(true):
        case other: throw 'Expected committed handle edit, got $other';
      }
      final doc = part.current.partDocument ?? throw "Missing part doc";
      near(doc.result().bounds().get_max().get_z(), 25.0, "Committed solid height updated to 25mm");
    }
  }

  static function datumGeometryTrack():Void {
    final owner = EditorDocument("test");
    final source = rectSketchSource('  extrude "Pad 1" #b1 { source = "s1" amount = 10mm }\n');
    final part = openPart(source, owner);
    defer part.close();

    switch part.addDatumPlane("XY", 18.0) {
      case Ok(true):
      case other: throw 'Expected datum plane insert, got $other';
    }
    check(part.datumPlanes().length == 1, "Datum plane listed in HxonPartProject");
    final doc = part.current.partDocument ?? throw "Missing part doc";
    final dp = doc.datumPlane("dp1") ?? throw "Missing dp1 plane";
    near(dp.origin.z, 18.0, "Datum plane Z offset is 18mm");

    // Open a sketch directly on the authored datum plane and verify its workplane Z.
    check(part.beginDatumPlaneSketch("dp1"), "Opens constrained sketch on datum plane dp1");
    final sketch = part.activeSketch ?? throw "Missing active sketch on datum plane";
    near(sketch.sketch.plane.origin.z, 18.0, "Sketch on datum plane inherits Z=18mm workplane");
    part.cancelSketch();

    // Add a face-offset datum plane from top planar face (Z=10 -> +5mm = Z=15).
    final shape = doc.result();
    var topFaceIdx = -1;
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final f = shape.subshape(CadKit.ShapeKind.Face, i);
      defer f.close();
      if (f.surfaceKind() == CadKit.SurfaceKind.Plane && f.faceNormal().get_z() > 0.99 && f.center().get_z() > 9.5) {
        topFaceIdx = i;
        break;
      }
    }
    check(topFaceIdx >= 0, "Found top planar face on pad");
    switch part.addFaceDatumPlane(topFaceIdx, 5.0) {
      case Ok(true):
      case other: throw 'Expected face datum plane insert, got $other';
    }
    final doc2 = part.current.partDocument ?? throw "Missing part doc after face datum";
    final dp2 = doc2.datumPlane("dp2") ?? throw "Missing dp2 face-offset plane";
    near(dp2.origin.z, 15.0, "Face-offset datum plane sits at Z=15mm (10 + 5)");
  }

  static function sheetMetalTrack():Void {
    final owner = EditorDocument("test");
    final part = openPart(rectSketchSource(), owner);
    defer part.close();

    check(part.canAddSheetBase(), "Closed constrained sketch can create sheetBase");
    switch part.addSheetBase(2.0, "steel.mild", 0.4) {
      case Ok(true):
      case other: throw 'Expected sheetBase creation, got $other';
    }
    check(part.isSheetPart, "Part reports isSheetPart after addSheetBase");

    // Pick the +X wall-side face of the 80x50x2 base wall and add a 25mm flange.
    final doc = part.current.partDocument ?? throw "Missing sheet doc";
    final shape = doc.result();
    var sideFaceIdx = -1;
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final f = shape.subshape(CadKit.ShapeKind.Face, i);
      defer f.close();
      if (f.surfaceKind() == CadKit.SurfaceKind.Plane && f.faceNormal().get_x() > 0.99) {
        sideFaceIdx = i;
        break;
      }
    }
    check(sideFaceIdx >= 0, "Found +X wall-side face on sheetBase");
    part.scene.select(part.objectId);
    editorScene(part).selection.pickedFace = PickedFace(sideFaceIdx, [0.0, 0.0, 0.0]);
    check(part.canAddSheetFlange(), "Picked wall-side face enables addSheetFlange");
    switch part.addSheetFlange(25.0, 90.0, 2.0) {
      case Ok(true):
      case other: throw 'Expected sheetFlange creation, got $other';
    }
    check(part.sheetBends().length == 1, "Flanged sheet reports 1 bend in bend table");

    // Toggle flat pattern view on and off.
    check(part.setSheetFlatView(true), "Switches to flat pattern preview");
    check(part.sheetFlatView, "sheetFlatView is true");
    check(part.sheetFlatPattern() != null, "Flat pattern available in flat view");
    check(part.setSheetFlatView(false), "Returns to folded sheet view");
    check(!part.sheetFlatView, "sheetFlatView is false");

    // Export DXF and SVG flat patterns.
    final dxf = part.exportSheetFlat(false).unwrap();
    check(dxf.contains("SECTION") && dxf.contains("ENTITIES"), "DXF flat export valid");
    final svg = part.exportSheetFlat(true).unwrap();
    check(svg.contains("<svg") && svg.contains("</svg>"), "SVG flat export valid");
  }

  static function sketcherUnlocksTrack():Void {
    final owner = EditorDocument("test");
    final source = 'part "MultiBody" #mb1 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Left Block" #b1 { x = 20mm y = 20mm z = 10mm }\n'
      + '  cylinder "Right Pin" #b2 { origin_x = 40mm radius = 6mm from = 0mm to = 12mm }\n'
      + '  constrained "Free Sketch" #s1 {\n'
      + '    plane = "XY"\n'
      + '    point #p1 { x = 0mm y = 0mm }\n'
      + '    point #p2 { x = 20mm y = 0mm }\n'
      + '    point #p3 { x = 20mm y = 10mm }\n'
      + '    point #p4 { x = 0mm y = 10mm }\n'
      + '    line #l1 { start = "p1" end = "p2" }\n'
      + '    line #l2 { start = "p2" end = "p3" }\n'
      + '    line #l3 { start = "p3" end = "p4" }\n'
      + '    line #l4 { start = "p4" end = "p1" }\n'
      + '    fixed #c1 { point = "p1" }\n'
      + '    horizontal #c2 { line = "l1" }\n'
      + '    vertical #c3 { line = "l2" }\n'
      + '    horizontal #c4 { line = "l3" }\n'
      + '    vertical #c5 { line = "l4" }\n'
      + '  }\n'
      + '}\n';
    final part = openPart(source, owner);
    defer part.close();

    check(part.beginSketch(), "Opens .part.hxon constrained sketch");
    final scene = editorScene(part);
    // 1. All unlocked CadKit tools and G1/G2 continuity constraints are available in .part.hxon sketches.
    for (tool in ["slot", "polygon", "point", "ellipse", "spline", "conic", "blend", "project-edge", "project-face"])
      check(SceneCadAdapter.of(scene).sketchSupportsTool(tool), '.part.hxon sketch enables tool "$tool"');
    for (kind in materia.cad.sketch.edit.SketchConstrainer.kinds()) {
      check(SceneCadAdapter.of(scene).sketchSupportsCommand("constrain", kind),
        '.part.hxon sketch enables constraint "$kind"');
    }
    check(!SceneCadAdapter.of(scene).sketchSupportsCommand("constrain", "unknown"),
      ".part.hxon sketch rejects unknown constraint");

    // 2. Multi-body projection exposes edges from BOTH upstream bodies (b1 box = 12 edges, b2 cylinder = 3 edges).
    check(SceneCadAdapter.of(scene).sketchSetTool("tool:project-edge"), "Switches to project-edge tool");
    final projTool = SceneCadAdapter.of(scene).sketchController.projectionTool() ?? throw "Missing ProjectGeometryTool";
    check(projTool.edges.length >= 15,
      'Multi-body projection collects edges from both bodies, got ${projTool.edges.length}');

    // 3. Direct point drag in Select mode moves unconstrained corner p3 from (20, 10) -> (35, 18) and commits cleanly!
    check(SceneCadAdapter.of(scene).sketchSetTool("tool:select"), "Switches back to select tool");
    final editor = SceneCadAdapter.of(scene).sketchEditor() ?? throw "Missing SketchEditor";
    check(editor.dragOnSelect, "dragOnSelect is enabled for .part.hxon sketches");
    SceneCadAdapter.of(scene).sketchController.pointer(0, 20.0, 10.0, 0.5);
    SceneCadAdapter.of(scene).sketchController.pointer(1, 35.0, 18.0, 0.5);
    SceneCadAdapter.of(scene).sketchController.pointer(2, 35.0, 18.0, 0.5);
    switch part.applySketch() {
      case Ok(true):
      case other: throw 'Expected dragged sketch commit, got $other';
    }
    final doc = part.current.partDocument ?? throw "Missing part doc after drag";
    final feat = doc.featureByBlockId("s1") as? materia.cad.parametric.features.ConstrainedSketchFeature
      ?? throw "Missing s1 feature";
    final solved = feat.solvedSketch() ?? throw "Missing solved sketch";
    near(solved.x("p3"), 35.0, "Select-mode point drag updated p3.x to 35mm", 0.5);
    near(solved.y("p3"), 18.0, "Select-mode point drag updated p3.y to 18mm", 0.5);
    near(solved.x("p1"), 0.0, "Fixed anchor p1 stayed at origin", 0.01);
  }

  static function manifoldLiveDragTrack():Void {
    final owner = EditorDocument("test");
    final source = rectSketchSource('  extrude "Pad 1" #b1 { source = "s1" amount = 10mm }\n');
    final part = openPart(source, owner);
    defer part.close();
    final handles = PartHandles(part, part.scene);
    defer handles.dispose();

    final camera = PerspectiveCamera();
    camera.setAngle(-Math.PI / 4, 0.6);
    camera.setTarget(0.0, 0.0, 0.0, 0.25);
    final w = 900.0;
    final h = 650.0;

    final padIdx = part.timeline.map(s -> s.id).indexOf("b1");
    check(padIdx >= 0 && part.beginFeature(padIdx), "Opens Pad draft for Manifold live-drag");
    final specs = handles.activeHandles();
    check(specs.length == 1, "Pad draft exposes 3D depth handle");

    // 1. Live drag ticks route through 60 fps Manifold fast preview (zero OCCT fallback).
    final proj = PartHandles.projectHandle(specs[0], camera, w, h);
    check(proj != null, "Pad handle projects onto viewport");
    if (proj != null) {
      check(handles.begin(camera, w, h, proj.tx, proj.ty), "Starts drag at handle tip");
      // Move along handle axis (positive direction) and force fast preview tick.
      handles.move(proj.dx * 30.0, proj.dy * 30.0);
      check(part.fastPreviewActive, "Live drag activates Manifold fast preview");
      check(part.fastPreviewCount >= 1 && part.exactFallbackCount == 0,
        'Manifold fast preview served drag with zero OCCT fallback (fast=${part.fastPreviewCount}, fallback=${part.exactFallbackCount})');
      final draggedMm = handles.drag?.value ?? 0.0;
      check(draggedMm > 10.5, 'Handle drag increased depth beyond 10mm (got $draggedMm)');

      // 2. Releasing handle reconciles to exact OCCT preview and clears fastPreviewActive.
      handles.finish(true);
      check(!part.fastPreviewActive, "Releasing handle reconciles to exact OCCT preview");
      switch part.applyFeature() {
        case Ok(true):
        case other: throw 'Expected committed fast-dragged feature, got $other';
      }
      final doc = part.current.partDocument ?? throw "Missing part doc after Manifold drag commit";
      near(doc.result().bounds().get_max().get_z(), draggedMm,
        "Exact OCCT solid height matches dragged Manifold preview",
        0.2);
    }

    // 3. B-Rep-only fillet feature gracefully falls back to exact OCCT preview without error.
    final filletSource = rectSketchSource('  extrude "Pad 1" #b1 { source = "s1" amount = 10mm }\n'
      + '  fillet "Top Fillet" #b2 { source = "b1" radius = 1mm edge_position = "max" edge_axis = [0, 0, 1] expected_count = 4 }\n');
    final filletPart = openPart(filletSource, EditorDocument("test-fillet"));
    defer filletPart.close();
    final filletIdx = filletPart.timeline.map(s -> s.id).indexOf("b2");
    check(filletIdx >= 0 && filletPart.beginFeature(filletIdx), "Opens Fillet draft");
    check(filletPart.previewLength("1.5 mm", false, true), "Fillet fast-preview request succeeds via OCCT fallback");
    check(!filletPart.fastPreviewActive && filletPart.exactFallbackCount >= 1,
      "B-Rep-only fillet cleanly falls back to exact OCCT");
    filletPart.cancelFeature();
  }

  static function viewportFoundationsTrack():Void {
    // 1. Shared ViewportHandleGizmo parity, projection, hit-testing, and numeric key parsing.
    check(PartHandles.FAST_PREVIEW_BADGE == ViewportHandleGizmo.FAST_PREVIEW_BADGE,
      "PartHandles shares FAST_PREVIEW_BADGE with ViewportHandleGizmo");
    check(BlueprintViewportHandles.FAST_PREVIEW_BADGE == ViewportHandleGizmo.FAST_PREVIEW_BADGE,
      "BlueprintViewportHandles shares FAST_PREVIEW_BADGE with ViewportHandleGizmo");
    near(ViewportHandleGizmo.pointToSegmentDistance(5.0, 3.0, 0.0, 0.0, 10.0, 0.0), 3.0,
      "pointToSegmentDistance perpendicular", 1e-4);
    check(ViewportHandleGizmo.hitShaft(60.0, 2.0, 0.0, 0.0, 100.0, 0.0), "hitShaft hits outer shaft");
    check(!ViewportHandleGizmo.hitShaft(10.0, 2.0, 0.0, 0.0, 100.0, 0.0), "hitShaft ignores near-origin t < 0.25");
    check(ViewportHandleGizmo.parseNumericKey(UiKey.Value7) == "7", "parseNumericKey parses digits");
    check(ViewportHandleGizmo.parseNumericKey(UiKey.Period) == ".", "parseNumericKey parses decimal");
    check(ViewportHandleGizmo.parseNumericKey(UiKey.Minus) == "-", "parseNumericKey parses minus");
    check(ViewportHandleGizmo.parseNumericKey(UiKey.A) == null, "parseNumericKey ignores letters");

    final cam = PerspectiveCamera();
    cam.setAngle(-Math.PI / 4, 0.6);
    cam.setTarget(0.0, 0.0, 0.0, 0.25);
    final arrow = ViewportHandleGizmo.projectScreenArrow([0.0, 0.0, 0.0], [0.0, 0.0, 1.0], 58.0, cam, 900.0, 650.0);
    check(arrow != null, "projectScreenArrow projects +Z world axis");
    final mmPerPx = ViewportHandleGizmo.computeMmPerPixel([0.0, 0.0, 0.0], [0.0, 0.0, 1.0], cam, 900.0, 650.0);
    check(Math.isFinite(mmPerPx) && mmPerPx > 0.0, "computeMmPerPixel returns positive finite scale");

    // 2. Generalized ViewportClipPlane & SectionClipState.
    final kept = ViewportClipPlane.keepingBehindCamera({x: 0.0, y: 0.0, z: 0.0}, {x: 0.0, y: 0.0, z: 1.0},
      {x: 0.0, y: 0.0, z: 1.0}, 0.0);
    check(kept != null && kept.nz < -0.99, "keepingBehindCamera faces away from +Z camera");
    final sec = SectionClipState();
    check(!sec.active && sec.clipPlane(0.0, 0.0, 0.0) == null, "SectionClipState starts inactive");
    sec.enable(2, 0.05, false);
    final rev1 = sec.revision;
    final p1 = sec.clipPlane(0.0, 0.0, 0.0) ?? throw "Active section clip produces plane";
    near(p1.nz, -1.0, "unflipped Z section plane keeps -Z side", 1e-4);
    near(p1.distance, 0.05 + 1e-4, "section plane offset matches +0.05m", 1e-4);
    sec.flip();
    check(sec.revision > rev1, "flip increments revision");
    final p2 = sec.clipPlane(0.0, 0.0, 0.0) ?? throw "Flipped section clip produces plane";
    near(p2.nz, 1.0, "flipped Z section plane keeps +Z side", 1e-4);
    sec.disable();
    check(!sec.active && sec.clipPlane(0.0, 0.0, 0.0) == null, "disable clears active section plane");

    // 3. Composable ViewportOverlayStack key aggregation and lifecycle.
    final stack = ViewportOverlayStack();
    final stub = StubOverlayLayer();
    check(stack.count() == 0 && stack.key() == "0", "Empty overlay stack key is 0");
    stack.add(stub);
    stack.add(stub); // deduplicated
    check(stack.count() == 1 && stack.key() == "1|stub:0", "Overlay stack deduplicates and composes keys");
    stub.rev = 3;
    check(stack.key() == "1|stub:3", "Overlay stack reflects layer key updates");
    check(stack.remove(stub) && stack.count() == 0, "Overlay stack removes layer cleanly");

    // 4. Unified CadFeatureEditing sheet-metal routing on `.part.hxon` (retiring legacy cad-part path).
    final part = openPart(rectSketchSource(), EditorDocument("test-unified-sheet"));
    defer part.close();
    final sheetScene = editorScene(part);
    check(CadFeatureEditing.canCreateSheetBase(SceneCadAdapter.of(sheetScene)),
      "CadFeatureEditing.canCreateSheetBase works on .part.hxon");
    final stock = SheetMaterial("steel.mild", 2.0);
    check(CadFeatureEditing.createSheetBase(SceneCadAdapter.of(sheetScene), stock),
      "CadFeatureEditing.createSheetBase creates .part.hxon sheetBase");
    check(part.isSheetPart, "Part becomes sheet-metal via unified CadFeatureEditing");
    CadFeatureEditing.setSelectedSheetFlatView(SceneCadAdapter.of(sheetScene), true);
    check(part.sheetFlatView, "CadFeatureEditing.setSelectedSheetFlatView toggles .part.hxon flat view");
    CadFeatureEditing.setSelectedSheetFlatView(SceneCadAdapter.of(sheetScene), false);
    check(!part.sheetFlatView, "CadFeatureEditing.setSelectedSheetFlatView restores folded view");

    final doc = part.current.partDocument ?? throw "Missing sheet doc";
    final shape = doc.result();
    var sideFaceIdx = -1;
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final f = shape.subshape(CadKit.ShapeKind.Face, i);
      defer f.close();
      if (f.surfaceKind() == CadKit.SurfaceKind.Plane && f.faceNormal().get_x() > 0.99) {
        sideFaceIdx = i;
        break;
      }
    }
    sheetScene.select(part.objectId);
    sheetScene.selection.pickedFace = PickedFace(sideFaceIdx, [0.0, 0.0, 0.0]);
    check(CadFeatureEditing.canCreateSheetFlange(SceneCadAdapter.of(sheetScene)),
      "CadFeatureEditing.canCreateSheetFlange works on .part.hxon");
    check(CadFeatureEditing.createSheetFlange(SceneCadAdapter.of(sheetScene), Millimetres.of(20.0),
      Radians.of(Math.PI * 0.5),
      Millimetres.of(2.0)), "CadFeatureEditing.createSheetFlange creates .part.hxon sheetFlange");
    check(part.sheetBends().length == 1, "Unified CadFeatureEditing flange creates 1 bend");
  }

  static function asyncAndPrefixPreviewTrack():Void {
    // 1. Material color preservation across repeated fast drag ticks.
    final padPart = openPart(rectSketchSource('  extrude "Pad 1" #b1 { source = "s1" amount = 10mm }\n'),
      EditorDocument("test-template"));
    defer padPart.close();
    final initialObj = padPart.scene.sceneObject(padPart.objectId) ?? throw "Missing initial part object";
    final origR = initialObj.red;
    final origG = initialObj.green;
    final origB = initialObj.blue;

    final padIdx = padPart.timeline.map(s -> s.id).indexOf("b1");
    check(padIdx >= 0 && padPart.beginFeature(padIdx), "Opens pad draft for repeated fast ticks");
    for (depth in ["12 mm", "16 mm", "22 mm"])
      check(padPart.previewLength(depth, false, true), 'Fast tick at $depth previews on Manifold');
    // The pad is the part's only op, so there is nothing before it to reuse.
    check(padPart.fastPreviewCount == 3 && padPart.exactFallbackCount == 0,
      'Expected 3 Manifold ticks without a fallback, got ${padPart.fastPreviewCount}');
    final previewObj = padPart.scene.sceneObject(padPart.objectId) ?? throw "Missing fast preview object";
    near(previewObj.red, origR, "Fast preview preserves part red tint", 1e-4);
    near(previewObj.green, origG, "Fast preview preserves part green tint", 1e-4);
    near(previewObj.blue, origB, "Fast preview preserves part blue tint", 1e-4);
    switch padPart.applyFeature() {
      case Ok(true):
      case other: throw 'Expected committed templated pad, got $other';
    }
    final padDoc = padPart.current.partDocument ?? throw "Missing pad doc";
    near(padDoc.result().bounds().get_max().get_z(), 22.0, "Committed pad height matches last template tick (22mm)",
      0.1);

    // 2. OP_MESH_INPUT prefix caching: live-drag a pocket DOWNSTREAM of an OCCT-only B-Rep fillet!
    final filletedPocketSource = 'part "Filleted Pocket" #fp1 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Base" #b1 { x = 60mm y = 40mm z = 12mm }\n'
      + '  fillet "Top Fillet" #f1 { source = #b1 radius = 2mm edge_position = "max" edge_axis = [0, 0, 1] expected_count = 4 }\n'
      + '  constrained "Top Sketch" #s2 {\n'
      + '    support = #f1\n'
      + '    face_axis = [0, 0, 1]\n'
      + '    face_position = "max"\n'
      + '    point #p1 { x = -6mm y = -6mm }\n'
      + '    point #p2 { x = 6mm y = -6mm }\n'
      + '    point #p3 { x = 6mm y = 6mm }\n'
      + '    point #p4 { x = -6mm y = 6mm }\n'
      + '    line #l1 { start = "p1" end = "p2" }\n'
      + '    line #l2 { start = "p2" end = "p3" }\n'
      + '    line #l3 { start = "p3" end = "p4" }\n'
      + '    line #l4 { start = "p4" end = "p1" }\n'
      + '  }\n'
      + '  extrude "Pocket" #e2 { source = #s2 operation = "pocket" amount = 4mm }\n'
      + '}\n';
    final prefixPart = openPart(filletedPocketSource, EditorDocument("test-prefix-fillet"));
    defer prefixPart.close();
    final pocketIdx = prefixPart.timeline.map(s -> s.id).indexOf("e2");
    check(pocketIdx >= 0 && prefixPart.beginFeature(pocketIdx), "Opens pocket draft downstream of fillet");
    check(prefixPart.previewLength("5 mm", false, true), "First tick activates OP_MESH_INPUT prefix cache");
    check(prefixPart.previewLength("7 mm", false, true), "Second tick mutates prefix cache in-place");
    check(prefixPart.fastPreviewActive, "Pocket downstream of OCCT fillet runs on Manifold fast preview");
    check(prefixPart.prefixCacheHits >= 1, 'Expected prefixCacheHits >= 1, got ${prefixPart.prefixCacheHits}');
    check(prefixPart.fastTemplateHits >= 1,
      'Expected fastTemplateHits >= 1 on prefix cache, got ${prefixPart.fastTemplateHits}');
    check(prefixPart.exactFallbackCount == 0, "Zero OCCT fallbacks dragging pocket downstream of fillet");
    switch prefixPart.applyFeature() {
      case Ok(true):
      case other: throw 'Expected committed prefix-cached pocket, got $other';
    }

    // 3. LatestWinsAsyncWorker off-thread coalescing + async Manifold & serialized OCCT reconciliation.
    final scheduler = TestAsyncScheduler();
    final worker = LatestWinsAsyncWorker<Int>();
    final delivered:Array<Int> = [];
    for (i in 1...6) {
      final val = i;
      worker.submit(scheduler, () -> {
        Clock.sleep(0.015);
        return val;
      }, v -> delivered.push(v), null, "test-coalesce");
    }
    check(scheduler.waitUntil(() -> !worker.inFlight && delivered.length > 0 && delivered[delivered.length - 1] == 5,
      3.0), "Async worker delivered latest value 5");
    check(worker.coalescedCount >= 1,
      'Latest-wins worker coalesced intermediate ticks (coalesced=${worker.coalescedCount})');
    check(delivered[delivered.length - 1] == 5, "Final delivered value is latest (5)");

    // Wire real off-thread scheduler onto HxonPartProject for async fast preview -> async exact OCCT settle.
    final asyncPart = openPart(rectSketchSource('  extrude "Pad 1" #b1 { source = "s1" amount = 10mm }\n'),
      EditorDocument("test-async-part"));
    defer asyncPart.close();
    asyncPart.previewScheduler = scheduler;
    final asyncIdx = asyncPart.timeline.map(s -> s.id).indexOf("b1");
    check(asyncIdx >= 0 && asyncPart.beginFeature(asyncIdx), "Opens draft for async preview test");
    _ = asyncPart.previewLength("15 mm", false, true);
    check(scheduler.waitUntil(() -> asyncPart.fastPreviewActive && asyncPart.fastPreviewCount >= 1, 3.0),
      "Off-thread Manifold fast preview completed on UI scheduler");
    var occtDone = false;
    asyncPart.previewLengthAsync("18 mm", false, ok -> occtDone = ok);
    check(asyncPart.exactReconciling || occtDone, "Background OCCT reconciliation started");
    check(scheduler.waitUntil(() -> occtDone && !asyncPart.fastPreviewActive && !asyncPart.exactReconciling, 5.0),
      "Serialized off-thread OCCT reconciliation swapped exact geometry cleanly");
    asyncPart.cancelFeature();
  }

  static function mechanicalDrawingWorkspaceTrack():Void {
    // 1. Workspace panel & menu registration.
    final ws = EditorSessionManager.createWorkspaceModel();
    check(EditorWorkspaceLayout.generalPanels(EditorWorkspaceLayout.placementsOf(ws))
      .exists(e -> e.name == "drawing" && e.panel == "drawing"), "The CAD workbench exposes workspace.show.drawing");
    check(ws.get("drawing") != null, "DockWorkspaceModel registers 2D Drawing panel");

    // 2. Compose associative multi-view engineering drawing (Front/Top/Right/Iso + Section A-A + BOM) from .part.hxon.
    final source = 'part "Mounting Flange" #mf1 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Flange" #b1 { x = 80mm y = 50mm z = 12mm }\n'
      + '  hole "Center Bore" #h1 { target = #b1 style = "plain" mode = "through-all" x = 0mm y = 0mm diameter = 16mm }\n'
      + '}\n';
    final part = openPart(source, EditorDocument("test-2d-drawing"));
    defer part.close();

    final drawing = MechanicalDrawingSession();
    drawing.setFormat("A3");
    drawing.toggleView("section");
    drawing.toggleOption("balloons");
    final sheet = drawing.compose(part.scene).unwrap();
    // 4 standard views + Section A-A + BOM table = 6 viewports
    check(sheet.views.length == 6, 'Expected 6 sheet viewports (4 ortho + Section + BOM), got ${sheet.views.length}');
    check(sheet.views.exists(v -> v.id == "bom"), "Drawing sheet includes PARTS LIST BOM viewport");
    check(sheet.views.exists(v -> v.id == "Section A-A"), "Drawing sheet includes Section A-A cut view");

    // 3. Shared SheetRenderer dash pattern parsing (space- and comma-separated SVG dash arrays).
    final hiddenDash = materia.drawing.ui.SheetRenderer.parseDashPattern("1.5 1.0", 2.0);
    final centreDash = materia.drawing.ui.SheetRenderer.parseDashPattern("4.0 1.0 0.8 1.0", 2.0);
    check(hiddenDash.length == 2 && centreDash.length == 4,
      'SheetRenderer parses space-separated hidden/centre dash patterns (${hiddenDash.length}, ${centreDash.length})');

    // 4. Interactive viewport drag, BOM callout balloon, GD&T frame, and point-to-point linear dimension.
    final beforeSec = sheet.views.find(v -> v.id == "Section A-A") ?? throw "Missing Section A-A viewport";
    final origX = beforeSec.x;
    drawing.moveViewport("Section A-A", 12.0, 5.0);
    _ = drawing.addBalloon("1", 120.0, 45.0, 100.0, 60.0);
    _ = drawing.addGdtFrame(140.0, 80.0, 110.0, 95.0, {
      symbol: "⌖",
      tolerance: "∅0.1",
      datumA: "A",
      datumB: "B"
    });
    _ = drawing.addLinearDimension(30.0, 40.0, 70.0, 40.0, 8.0);
    drawing.setTool(DrawingTool.Gdt);
    check(drawing.balloons.length == 1 && drawing.gdtFrames.length == 1 && drawing.dimensions.length == 1,
      "Interactive balloons, GD&T frames, and dimensions recorded");

    final annotatedSheet = drawing.compose(part.scene).unwrap();
    final movedSec = annotatedSheet.views.find(v -> v.id == "Section A-A")
      ?? throw "Missing moved Section A-A viewport";
    near(movedSec.x, origX + 12.0, "Dragged Section A-A viewport persisted paper X offset", 0.1);
    check(annotatedSheet.problem() == "",
      'Annotated sheet remains valid without overlap (${annotatedSheet.problem()})');
    check(annotatedSheet.marks.length > sheet.marks.length, "Sheet marks include GD&T frames, balloons, and dims");
    // Two-level caching: dragging & annotating must reuse both tessellated source and projected views!
    check(drawing.sourceExtractCount == 1 && drawing.sourceCacheHits >= 1,
      'Source tessellation reused across layout/annotation edits (extracts=${drawing.sourceExtractCount}, hits=${drawing.sourceCacheHits})');
    check(drawing.projectionRunCount == 5 && drawing.projectionCacheHits >= 5,
      'Projected views reused across layout/annotation edits (runs=${drawing.projectionRunCount}, hits=${drawing.projectionCacheHits})');

    // 5. Undo / Redo and declarative `.drawing.hxon` persistence round-trip.
    check(drawing.canUndo && drawing.undo(), "Undo removes last annotation edit");
    check(drawing.dimensions.length == 0 && drawing.canRedo, "Undo reverted linear dimension and enabled redo");
    check(drawing.redo() && drawing.dimensions.length == 1, "Redo restored linear dimension cleanly");

    // 4b. Track 3: Auto A—A section cut line on parent view, geometry-snapped associative linear & Ø dims, Detail View, GD&T cycling.
    check(drawing.sectionCutParentViewId == "Top",
      'Section A-A (Y axis) drew cutting-plane arrows on parent Top view (got ${drawing.sectionCutParentViewId})');
    final snaps = drawing.snapTargets();
    final circleSnap = snaps.find(s -> s.kind == "circle" && s.viewId == "Top");
    check(circleSnap != null && Math.abs(circleSnap.radiusModel - 8.0) < 0.25,
      'Detected Ø16 center bore circle snap target on Top view (r=${circleSnap?.radiusModel})');
    final topVerts = [for (s in snaps) if (s.kind == "vertex" && s.viewId == "Top") s];
    check(topVerts.length >= 4, 'Extracted projected vertex snaps on Top view (${topVerts.length})');
    if (topVerts.length >= 2) {
      final v0 = topVerts[0];
      final v1 = topVerts[1];
      _ = drawing.addSnappedLinearDimension(v0.paperX + 0.5, v0.paperY - 0.5, v1.paperX - 0.5, v1.paperY + 0.5, 6.0);
    }
    check(drawing.assocDimensions.length == 1,
      "Snapped linear dimension created associative model-space DrawingAssocDim");
    if (circleSnap != null) {
      final diaId = drawing.addDiameterCalloutAt(circleSnap.paperX + 1.0, circleSnap.paperY - 1.0, true);
      check(diaId != null && drawing.diameterDims.length == 1, "Snapped Ø diameter callout onto Ø16 bore");
      final detId = drawing.addDetailViewAt(circleSnap.paperX, circleSnap.paperY, 12.0, 2.5);
      check(detId == "Detail B" && drawing.detailViews.length == 1, "Created circular magnified Detail B view");
    }
    final symBefore = drawing.gdtSymbol;
    drawing.cycleGdtSymbol();
    drawing.cycleGdtTolerance();
    drawing.cycleGdtDatum();
    check(drawing.gdtSymbol != symBefore && drawing.gdtDatumA == "B", "GD&T symbol/tolerance/datum presets cycle");

    // 4c. Track 2 (Phase 3): Live hover snap reticle, editable title block, and multi-sheet PDF pack.
    drawing.setTool(DrawingTool.Diameter);
    final circleReticle = circleSnap == null ? null : drawing.resolveSnapReticle(circleSnap.paperX + 0.5,
      circleSnap.paperY);
    check(circleReticle != null && circleReticle.kind == "circle" && circleReticle.label.contains("16"),
      'Live hover snap reticle highlights Ø16 bore before clicking (${circleReticle?.label})');
    drawing.setTool(DrawingTool.LinearDimension);
    final vertReticle = topVerts.length == 0 ? null : drawing.resolveSnapReticle(topVerts[0].paperX,
      topVerts[0].paperY);
    check(vertReticle != null && vertReticle.kind == "vertex", "Live hover snap reticle highlights vertex");
    drawing.setTitleBlock("M205", "J. Matos", "QA", "B");
    check(drawing.sheetNumber == "M205" && drawing.drawnBy == "J. Matos" && drawing.revisionCode == "B",
      "Editable title block metadata updated cleanly");
    check(drawing.undo() && drawing.sheetNumber == "M101", "Title block edit is undoable");
    check(drawing.redo() && drawing.sheetNumber == "M205", "Title block edit is redoable");

    final phase2Sheet = drawing.compose(part.scene).unwrap();
    check(phase2Sheet.views.exists(v -> v.id == "Detail B") && phase2Sheet.problem() == "",
      'Sheet includes circular Detail B viewport with zero overlap (${phase2Sheet.problem()})');

    final tmp = TempDir.create().unwrap();
    defer tmp.dispose();
    final packPdfPath = '${tmp.path}/flange-pack.pdf';
    drawing.exportPackPdf(part.scene, null, packPdfPath).unwrap();
    final packBytes = Files.read(packPdfPath).unwrap();
    check(packBytes.length > 500 && packBytes.getString(0, 5) == "%PDF-",
      'Multi-sheet drawing pack PDF exported cleanly (${packBytes.length} bytes)');

    final hxonDrawingPath = '${tmp.path}/flange.drawing.hxon';
    drawing.saveHxonFile(hxonDrawingPath).unwrap();
    final savedHxon = Files.readText(hxonDrawingPath).unwrap();
    check(savedHxon.startsWith('drawing "M205"') && savedHxon.contains('offset "Section A-A"')
      && savedHxon.contains('balloon "1"') && savedHxon.contains("∅0.1")
      && savedHxon.contains('drawn_by = "J. Matos"')
      && savedHxon.contains('assoc_dim "Top"') && savedHxon.contains('diameter_dim "Top"')
      && savedHxon.contains('detail "B"'),
      "Saved .drawing.hxon captures title block, offsets, balloons, GD&T, assoc dims, Ø dims, and Detail B");
    final reloaded = MechanicalDrawingSession();
    reloaded.loadHxonFile(hxonDrawingPath).unwrap();
    check(reloaded.includeSection && reloaded.balloons.length == 1 && reloaded.gdtFrames.length == 1
      && reloaded.dimensions.length == 1 && reloaded.assocDimensions.length == 1
      && reloaded.diameterDims.length == 1 && reloaded.detailViews.length == 1
      && reloaded.viewportOffsets.exists("Section A-A"),
      "Reloaded .drawing.hxon restored views, offsets, balloons, GD&T, assoc dims, Ø dims, and Detail B");

    // 6. Async off-thread projection via composeOrSchedule on TestAsyncScheduler.
    final asyncSched = TestAsyncScheduler();
    var asyncReady = false;
    final initialAsync = reloaded.composeOrSchedule(part.scene, null, asyncSched, () -> asyncReady = true);
    check(initialAsync.isErr() && reloaded.projecting, "Initial async projection scheduled off-thread");
    check(asyncSched.waitUntil(() -> asyncReady && !reloaded.projecting, 5.0),
      "Off-thread drawing projection completed on UI scheduler");
    final asyncSheet = reloaded.composeOrSchedule(part.scene, null, asyncSched).unwrap();
    check(asyncSheet.views.length == 7 && asyncSheet.problem() == "",
      'Async composed drawing sheet matches 7-viewport output including Detail B (${asyncSheet.views.length})');

    // 7. Export valid SVG, DXF R12 (with engineering layers/linetypes), and PDF/A-2b files on disk.
    final svgPath = '${tmp.path}/flange.svg';
    final dxfPath = '${tmp.path}/flange.dxf';
    final pdfPath = '${tmp.path}/flange.pdf';
    drawing.exportFile(part.scene, null, svgPath).unwrap();
    drawing.exportFile(part.scene, null, dxfPath).unwrap();
    drawing.exportFile(part.scene, null, pdfPath).unwrap();

    final svgText = Files.readText(svgPath).unwrap();
    check(svgText.contains("<svg") && svgText.contains("PARTS LIST") && svgText.contains("∅0.1")
      && svgText.contains("∅16 mm") && svgText.contains("Detail B"),
      "Exported SVG contains sheet frame, BOM table, GD&T, associative Ø16 mm, and Detail B");
    final dxfText = Files.readText(dxfPath).unwrap();
    check(dxfText.contains("AC1009") && dxfText.contains("DASHED") && dxfText.contains("ENTITIES")
      && dxfText.contains("PARTS LIST") && dxfText.contains("%%C0.1") && dxfText.contains("%%C16 mm"),
      "Exported DXF R12 contains linetypes, entities, BOM text, GD&T %%C0.1, and bore %%C16 mm");
    final pdfBytes = Files.read(pdfPath).unwrap();
    check(pdfBytes.length > 500 && pdfBytes.getString(0, 5) == "%PDF-",
      'Exported PDF/A-2b header valid (${pdfBytes.length} bytes)');

    drawing.clearAnnotations();
    check(drawing.balloons.length == 0 && drawing.gdtFrames.length == 0 && drawing.dimensions.length == 0
      && drawing.assocDimensions.length == 0 && drawing.diameterDims.length == 0 && drawing.detailViews.length == 0,
      "clearAnnotations clears all user annotations and detail views");

    // 8. Multi-part `.assembly.hxon` explode factor, BlueprintContextBar, and multi-sheet drawing pack!
    final asmDir = TempDir.create().unwrap();
    defer asmDir.dispose();
    Files.writeText('${asmDir.path}/base.part.hxon',
      'part "Base Plate" #bp0 {\n  length_unit = "mm"\n  block "Base" #b1 { x = 60mm y = 40mm z = 10mm }\n}\n')
      .unwrap();
    Files.writeText('${asmDir.path}/cap.part.hxon',
      'part "Top Cap" #cp0 {\n  length_unit = "mm"\n  block "Cap" #b1 { x = 40mm y = 30mm z = 8mm }\n}\n').unwrap();
    final reg = BlueprintAssemblySession.discoverRegistry(null, asmDir.path.toString()).unwrap();
    final bp = BlueprintAssemblySession();
    defer bp.dispose();
    _ = bp.open('assembly "Two-Part Stack" {\n  length_unit = "mm"\n}\n', reg).unwrap();
    final baseDesc = bp.availableComponents().find(d -> d.id.contains("base"))
      ?? throw "Missing discovered base.part.hxon";
    final capDesc = bp.availableComponents().find(d -> d.id.contains("cap"))
      ?? throw "Missing discovered cap.part.hxon";
    _ = bp.insertComponent(baseDesc.id, "Base",
      InsertComponentOptions("o1", "base", null, null, null, 0.0, 0.0, 0.0)).unwrap();
    final capOccId = bp.insertComponent(capDesc.id, "Cap",
      InsertComponentOptions("o2", "cap", null, null, null, 0.0, 0.0, 20.0)).unwrap();
    final evalAsm = bp.evaluated() ?? throw "Missing evaluated 2-part assembly";
    check(evalAsm.resolved.length == 2, 'Opened 2-part blueprint assembly (${evalAsm.resolved.length})');

    final ctxRest = BlueprintContextBar.describe(bp);
    check(ctxRest != null && ctxRest.explodePercent == 0 && !ctxRest.snapActive,
      "BlueprintContextBar reports rest state (0% explode, snap inactive)");
    final occCap = evalAsm.occurrence(capOccId) ?? throw "Missing Cap occurrence";
    final restZ = bp.displayPose(occCap).oz;
    bp.setExplodeFactor(0.5);
    final explodedZ = bp.displayPose(occCap).oz;
    check(explodedZ > restZ + 5.0, 'Explode factor 0.5 shifts Cap outward along Z ($restZ -> $explodedZ)');
    final ctxExp = BlueprintContextBar.describe(bp);
    check(ctxExp != null && ctxExp.explodePercent == 50, "BlueprintContextBar reflects 50% explode");

    // Multi-sheet assembly pack produces 1 assembly sheet + 2 individual component detail sheets = 3 sheets!
    final asmDrawing = MechanicalDrawingSession();
    final emptyScene = app.scene.EditorScene();
    defer emptyScene.dispose();
    final packSheets = asmDrawing.composePack(SceneCadAdapter.of(emptyScene), bp).unwrap();
    check(packSheets.length == 3,
      'Multi-sheet assembly pack generated 3 sheets (1 asm + 2 parts), got ${packSheets.length}');
    check(packSheets[0].views.exists(v -> v.id == "bom"), "Assembly sheet 1 includes PARTS LIST BOM");
  }

  static function directModelingAndSketchUxTrack():Void {
    // 1. Contextual 3D face & edge popover descriptors and execution.
    final part = openPart(rectSketchSource('  extrude "Pad 1" #b1 { source = "s1" amount = 12mm }\n'),
      EditorDocument("test-direct-ux"));
    defer part.close();
    final scene = editorScene(part);

    // Pick a planar top face -> contextual popover offers Sketch on face, Hole, + Offset plane, Shell, Draft.
    final shape = part.current.partDocument?.result() ?? throw "Expected evaluated part shape";
    var topFaceIdx = -1;
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final f = shape.subshape(CadKit.ShapeKind.Face, i);
      defer f.close();
      if (f.surfaceKind() == CadKit.SurfaceKind.Plane && f.faceNormal().get_z() > 0.99) {
        topFaceIdx = i;
        break;
      }
    }
    check(topFaceIdx >= 0, "Found planar top face for context popover test");
    scene.select(part.objectId);
    scene.selection.pickedFace = PickedFace(topFaceIdx, [0.0, 0.0, 12.0], "b1.top");
    final faceCtx = PartContextPopover.describe(SceneCadAdapter.of(scene));
    check(faceCtx != null && faceCtx.actions.exists(a -> a.id == "sketch-on-face")
      && faceCtx.actions.exists(a -> a.id == "hole") && faceCtx.actions.exists(a -> a.id == "offset-plane"),
      "Planar face pick exposes Sketch on face, Hole, and Offset plane contextual actions");

    // Pick a CAD edge -> contextual popover switches to Fillet / Chamfer and executes cleanly.
    scene.selection.selectedCadEdgeIndex = 0;
    final edgeCtx = PartContextPopover.describe(SceneCadAdapter.of(scene));
    check(edgeCtx != null && edgeCtx.actions.exists(a -> a.id == "fillet")
      && edgeCtx.actions.exists(a -> a.id == "chamfer"),
      "CAD edge pick exposes Fillet and Chamfer contextual actions");
    check(PartContextPopover.execute(SceneCadAdapter.of(scene), "fillet") && part.editingFeature,
      "Contextual Fillet action opens interactive fillet draft");
    part.cancelFeature();

    // 2. Click-to-type inline dimension pill editing on 3D PartHandles (no mouse drag required!).
    final padIdx = part.timeline.map(s -> s.id).indexOf("b1");
    check(padIdx >= 0 && part.beginFeature(padIdx), "Opens Pad 1 feature draft for inline handle test");
    final handles = PartHandles(part, SceneCadAdapter.of(scene));
    defer handles.dispose();
    check(handles.beginInlineEdit() && handles.isEditingInline(), "Clicking handle pill activates inline edit mode");
    // Clear initial "12", type "24", commit with Enter -> updates Pad 1 depth to 24 mm!
    _ = handles.typeInlineKey(UiKey.Backspace);
    _ = handles.typeInlineKey(UiKey.Backspace);
    _ = handles.typeInlineKey(UiKey.Value2);
    _ = handles.typeInlineKey(UiKey.Value4);
    check(handles.inlineEditText() == "24", 'Inline handle text updated to "24" (got "${handles.inlineEditText()}")');
    check(handles.commitInline() && !handles.isEditingInline(), "Commit inline dimension applies 24 mm cleanly");
    check(handles.beginInlineEdit() && handles.typeInlineKey(UiKey.Value9), "Opens second inline edit");
    handles.cancelInline();
    check(!handles.isEditingInline(), "Escape cancels inline handle edit cleanly");
    switch part.applyFeature() {
      case Ok(true):
      case other: throw 'Expected committed inline handle edit, got $other';
    }
    final docAfter = part.current.partDocument ?? throw "Missing part doc";
    near(docAfter.result().bounds().get_max().get_z(), 24.0,
      "Inline handle commit resized extruded solid height to 24 mm", 0.05);

    // 3. Sketcher constraint display glyphs & DOF status HUD summary.
    check(SketchAnnotationPainter.displayGlyph("//") == "∥"
      && SketchAnnotationPainter.displayGlyph("L") == "⊥"
      && SketchAnnotationPainter.displayGlyph("T") == "⌒"
      && SketchAnnotationPainter.displayGlyph("O") == "◎"
      && SketchAnnotationPainter.displayGlyph("S") == "⇄",
      "SketchAnnotationPainter maps CAD constraint tokens to crisp engineering symbols");

    final sk = ConstrainedSketch();
    sk.addPoint(SketchPoint("p0", 0.0, 0.0));
    sk.addPoint(SketchPoint("p1", 30.0, 0.0));
    sk.addEntity(SketchEntity.line("l0", "p0", "p1"));
    final freeSol = sk.solve();
    final freeDof = ViewportSketchOverlay.computeDofSummary(sk, freeSol, false);
    check(freeDof.status == "under" && freeDof.freeCount > 0,
      'Unconstrained line reports under-constrained DOF (${freeDof.label})');
    sk.addConstraint(SketchConstraint.fixed("c0", "p0"));
    sk.addConstraint(SketchConstraint.horizontal("c1", "l0"));
    sk.addConstraint(SketchConstraint.distance("c2", "p0", "p1", 30.0));
    final fullSol = sk.solve();
    final fullDof = ViewportSketchOverlay.computeDofSummary(sk, fullSol, false);
    check(fullDof.status == "constrained" && fullDof.freeCount == 0 && fullDof.label.contains("0 DOF"),
      'Fully constrained line reports 0 DOF (${fullDof.label})');
    final conflictDof = ViewportSketchOverlay.computeDofSummary(sk, fullSol, true);
    check(conflictDof.status == "conflict", 'Conflict flag reports over-constrained status (${conflictDof.label})');
  }

  public static function run():Void {
    viewCubeTrack();
    partHandlesTrack();
    datumGeometryTrack();
    sheetMetalTrack();
    sketcherUnlocksTrack();
    manifoldLiveDragTrack();
    viewportFoundationsTrack();
    asyncAndPrefixPreviewTrack();
    directModelingAndSketchUxTrack();
    mechanicalDrawingWorkspaceTrack();
    println("Part CAD parity tests passed");
  }
}

private class TestAsyncScheduler implements Scheduler {
  final mutex = Mutex();
  final queue:Array<() -> Void> = [];

  public function new() {}

  public function schedule(escaping task:() -> Void):Void {
    mutex.acquire();
    queue.push(task);
    mutex.release();
  }

  public function drain():Int {
    var ran = 0;
    while (true) {
      mutex.acquire();
      final next = queue.length > 0 ? queue.shift() : null;
      mutex.release();
      if (next == null) break;
      next();
      ran++;
    }
    return ran;
  }

  public function waitUntil(predicate:() -> Bool, timeoutSeconds:Float):Bool {
    final deadline = haxeon.platform.app.PlatformClock.now() + timeoutSeconds;
    while (haxeon.platform.app.PlatformClock.now() < deadline) {
      drain();
      if (predicate()) return true;
      Clock.sleep(0.005);
    }
    drain();
    return predicate();
  }
}

private class StubOverlayLayer implements ViewportOverlayLayer {
  public var rev:Int = 0;
  public function new() {}
  public function key():String return "stub:" + rev;
  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final _ = [canvas != null, fonts != null, camera != null, width > 0, height > 0];
  }
}
