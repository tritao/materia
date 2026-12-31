package tests;

import materia.cad.authoring.CadPartFormatProvider;
import app.EditorApp;
import materia.cad.ui.SceneCadAdapter;
import app.scene.EditorScene;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.PartContextPopover;
import materia.cad.ui.PartHandles;
import materia.cad.ui.PartInspector;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import haxeon.ui.editing.EditorDocument;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintContextBar;
import materia.sim.blueprint.ui.BlueprintPatternDraft;
import materia.sim.blueprint.ui.BlueprintPatternDraft.PatternKindOption;
import materia.sim.blueprint.ui.BlueprintViewportHandles;
import std.expression.Value;
import std.fs.Files;
import app.scene.GeneratedMeshes;

/** The scene box of the shown part, in mm. */
private typedef ShownBox = {
  final center:Array<Float>;
  final size:Array<Float>;
}

/** An open `.part.hxon` with the scene and handles a test drives it through. */
private class PartBench implements std.Disposable {
  public final owner:EditorDocument;
  public final part:HxonPartProject;
  public final scene:EditorScene;
  public final handles:PartHandles;

  public function new(source:String) {
    owner = EditorDocument("wave8-direct-ui");
    var createdScene:Null<EditorScene> = null;
    final opened = HxonPartProject.openWith(source, owner, (item, doc, meshes) -> {
      final editorScene = EditorScene([item], doc, null, GeneratedMeshes(meshes));
      createdScene = editorScene;
      return SceneCadAdapter.of(editorScene);
    });
    part = opened.part;
    scene = createdScene ?? throw Exception("Expected EditorScene");
    handles = PartHandles(part, SceneCadAdapter.of(scene));
  }

  @:borrowed public function shape():materia.cad.Shape
    return (part.current.partDocument ?? throw Exception("Missing part document")).result();

  public function volume():Float return shape().volume();

  public function handle(prefix:String):PartHandleSpec
    return handles.activeHandles().find(spec -> spec.id.startsWith(prefix))
      ?? throw Exception('Missing handle $prefix in ${handles.activeHandles().map(spec -> spec.id).join(", ")}');

  /** Pick the face a ray (mm) meets first, exactly as a viewport click does. */
  public function pick(x:Float, y:Float, z:Float, dx:Float, dy:Float, dz:Float):Void {
    SceneCadAdapter.of(scene).setSelectedCadEdgeIndexValue(-1);
    final hit = scene.selectAtRay(x * 0.001, y * 0.001, z * 0.001, dx, dy, dz);
    if (hit != part.objectId) throw 'Ray missed the part (hit "$hit")';
  }

  public function pickEdge(index:Int):Void {
    scene.select(part.objectId);
    SceneCadAdapter.of(scene).clearPickedFaceState();
    SceneCadAdapter.of(scene).setSelectedCadEdgeIndexValue(index);
  }

  /** The straight edge whose midpoint (mm) is nearest the given point. */
  public function edgeNear(x:Float, y:Float, z:Float):Int {
    final solid = shape();
    var best = -1;
    var distance = 2.0;
    for (i in 0...solid.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = solid.subshape(CadKit.ShapeKind.Edge, i);
      defer edge.close();
      if (edge.curveKind() != CadKit.CurveKind.Line) continue;
      final low = edge.bounds().get_min();
      final high = edge.bounds().get_max();
      final ex = (low.get_x() + high.get_x()) * 0.5 - x;
      final ey = (low.get_y() + high.get_y()) * 0.5 - y;
      final ez = (low.get_z() + high.get_z()) * 0.5 - z;
      final d = Math.sqrt(ex * ex + ey * ey + ez * ez);
      if (d < distance) {
        distance = d;
        best = i;
      }
    }
    if (best < 0) throw 'No straight edge near ($x, $y, $z)';
    return best;
  }

  public function shown():ShownBox {
    final item = scene.object(part.objectId) ?? throw Exception("Missing part object");
    return {
      center: [item.x * 1000.0, item.y * 1000.0, item.z * 1000.0],
      size: [item.width * 1000.0, item.height * 1000.0, item.depth * 1000.0]
    };
  }

  public function dispose():Void {
    handles.dispose();
    part.close();
    scene.dispose();
  }
}

/**
 * Headless tests of Wave 8 direct modeling: contextual actions, live drafts, viewport handles, fast previews and
 * lossless commits for `mirror`, `rib`, `sheetJog`, `sheetHem` and `sheetCorner`; the flat pattern view and bend table;
 * and interactive assembly patterns.
 */
class Wave8DirectModelingUiTests {
  static var failures:Array<String> = [];

  static final BLOCK:String =
    'part "Wave 8 Block" #w8b {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 30mm z = 20mm align = ["min", "min", "min"] }
}
';
  static final DATUM_BLOCK:String =
    'part "Wave 8 Datum" #w8d {
  length_unit = "mm"
  output = "b1"
  datumPlane "Mid" #dp1 { mode = "offset" base = "YZ" offset = 50mm }
  block "Base" #b1 { x = 40mm y = 30mm z = 20mm align = ["min", "min", "min"] }
}
';

  static function sheetSource(output:String, extra:String):String
    return 'part "Wave 8 Sheet" #w8s {
  length_unit = "mm"
  output = "$output"
  constrained "Base" #s1 {
    plane = "XY"
    point #p1 { x = 0mm y = 0mm }
    point #p2 { x = 80mm y = 0mm }
    point #p3 { x = 80mm y = 50mm }
    point #p4 { x = 0mm y = 50mm }
    line #l1 { start = "p1" end = "p2" }
    line #l2 { start = "p2" end = "p3" }
    line #l3 { start = "p3" end = "p4" }
    line #l4 { start = "p4" end = "p1" }
    fixed #c1 { point = "p1" }
    horizontal #c2 { line = "l1" }
    vertical #c3 { line = "l2" }
    horizontal #c4 { line = "l3" }
    vertical #c5 { line = "l4" }
    distance "Width" #c6 { start = "p1" end = "p2" length = 80mm }
    distance "Height" #c7 { start = "p2" end = "p3" length = 50mm }
  }
  sheetBase "Sheet" #sh1 { source = "s1" material = "steel.mild" thickness = 2mm k_factor = 0.4 }
$extra}
';

  static final RIGHT_FLANGE:String =
    '  sheetFlange "Right" #fl1 { source = "sh1" wall = 1 edge_id = "sketch:l2" length = 25mm angle = 90deg radius = 2mm }\n';
  static final TOP_FLANGE:String =
    '  sheetFlange "Top" #fl2 { source = "fl1" wall = 1 edge_id = "sketch:l3" length = 25mm angle = 90deg radius = 2mm }\n';

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "Wave8DirectModelingUiTests failed: " + message;
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.05):Void
    check(Math.isFinite(actual) && Math.abs(actual - expected) <= tolerance,
      '$message: expected $expected, got $actual');

  static function ok<T>(result:Result<T, String>, message:String):T return switch result {
    case Ok(value): value;
    case Err(reason): throw 'Wave8DirectModelingUiTests failed: $message: $reason';
  };

  static function offers(bench:PartBench, id:String, label:String):Bool
    return PartContextPopover.describe(SceneCadAdapter.of(bench.scene))?.actions?.exists(a -> a.id == id
      && a.label == label) ?? false;

  static function start(bench:PartBench, action:String):Void
    check(PartContextPopover.execute(SceneCadAdapter.of(bench.scene),
      action) && bench.part.featureDraft?.validSource != null,
      '"$action" opens a draft with a valid preview (${bench.part.sketchMessage})');

  /** Two fast ticks of one handle: the first may build the template, the second must reuse it. */
  static function fastTicks(bench:PartBench, prefix:String, first:Float, second:Float):Void {
    final part = bench.part;
    final spec = bench.handle(prefix);
    final before = part.fastTemplateHits;
    check(spec.apply(first, spec.flipped, true) && spec.apply(second, spec.flipped, true),
      '$prefix accepts fast ticks (${part.sketchMessage})');
    check(part.fastPreviewActive && part.exactFallbackCount == 0 && part.fastTemplateHits > before,
      '$prefix runs on a cached Manifold template (fast=${part.fastPreviewCount}, hits=${part.fastTemplateHits}, '
      + 'fallback=${part.exactFallbackCount})');
  }

  /** The fast preview on screen must have the extents of the exact solid that replaces it. */
  static function reconcile(bench:PartBench, name:String, tolerance:Float = 0.15):Void {
    final fast = bench.shown();
    check(bench.part.previewFeature() && !bench.part.fastPreviewActive,
      '$name reconciles to the exact solid (${bench.part.sketchMessage})');
    final exact = bench.shown();
    for (axis in 0...3) {
      near(fast.center[axis], exact.center[axis], '$name fast preview centre, axis $axis', tolerance);
      near(fast.size[axis], exact.size[axis], '$name fast preview size, axis $axis', tolerance);
    }
  }

  /** Commit the open draft as one edit that only adds text, and walk it through undo and redo. */
  static function commit(bench:PartBench, name:String, fields:Array<String>):Void {
    final before = bench.part.current.source;
    check(ok(bench.part.applyFeature(), 'commit $name'), '$name writes an edit');
    final after = bench.part.current.source;
    for (field in fields) check(after.contains(field), 'committed $name contains `$field`:\n$after');
    final volume = bench.volume();
    check(bench.owner.undo() && bench.part.current.source == before, 'undo $name restores the source exactly');
    check(bench.owner.redo() && bench.part.current.source == after, 'redo $name restores the edit exactly');
    near(bench.volume(), volume, 'redo $name restores the solid');
  }

  /** Every line of `source` that has no `field` must survive a re-edit byte for byte. */
  static function reopen(bench:PartBench, kind:String):Void {
    final index = bench.part.timeline.findIndex(step -> step.kind == kind);
    check(index >= 0 && bench.part.beginFeature(index),
      'the timeline reopens $kind (${bench.part.sketchMessage})');
    final source = bench.part.current.source;
    check(!ok(bench.part.applyFeature(), 'apply unchanged $kind') && bench.part.current.source == source,
      'applying an unchanged $kind writes nothing');
    check(bench.part.beginFeature(index), 'the timeline reopens $kind again');
  }

  static function mirrorTrack():Void {
    final bench = PartBench(BLOCK);
    defer bench.dispose();
    final part = bench.part;
    bench.pick(200.0, 15.0, 10.0, -1.0, 0.0, 0.0);
    check(offers(bench, "mirror", "Mirror body") && offers(bench, "rib", "Add Rib"),
      "a planar face offers Mirror body and Add Rib");
    start(bench, "mirror");
    final draft = part.mirrorDraft ?? throw Exception("Missing mirror draft");
    check(draft.plane == "YZ", "a face normal to X mirrors across YZ");
    near(draft.offsetMm(), 40.0, "the mirror plane starts on the picked face");
    check(bench.handle("mirror:offset:").canFlip, "the mirror handle toggles merge");
    fastTicks(bench, "mirror:offset:", 45.0, 50.0);
    reconcile(bench, "mirror");
    commit(bench, "mirror", ['mirror "', 'plane = "YZ"', "offset = 50mm", "merge = true"]);
    near(bench.volume(), 48000.0, "a merged mirror keeps the original");
    near(bench.shape().bounds().get_max().get_x(), 100.0, "the copy lies beyond the plane");

    reopen(bench, "mirror");
    final again = bench.handle("mirror:offset:");
    check(again.apply(again.value, true, true) && part.mirrorDraft?.merge == false,
      "the flip toggle drops the original");
    reconcile(bench, "mirror without merge");
    commit(bench, "mirror re-edit", ["merge = false", "offset = 50mm"]);
    near(bench.volume(), 24000.0, "an unmerged mirror is the copy alone");
    near(bench.shape().bounds().get_min().get_x(), 60.0, "the original is gone");

    // A cancelled draft leaves the document as it was.
    final source = part.current.source;
    check(part.beginPlaneMirror("XZ", -5.0) && part.mirrorDraft?.setPlane("XY") == true, "mirror across a named plane");
    check(!(part.mirrorDraft?.setPlane("AB") ?? true), "an unknown plane is refused");
    part.cancelFeature();
    check(part.current.source == source && part.mirrorDraft == null, "cancel discards the mirror");
  }

  static function datumMirrorTrack():Void {
    final bench = PartBench(DATUM_BLOCK);
    defer bench.dispose();
    check(bench.part.selectDatumPlane("dp1") && offers(bench, "mirror", "Mirror body"),
      "a datum plane offers Mirror body");
    start(bench, "mirror");
    final draft = bench.part.mirrorDraft ?? throw Exception("Missing datum mirror");
    check(draft.datumId == "dp1" && !draft.offsetEditable, "the datum fixes the mirror plane");
    commit(bench, "datum mirror", ["datum_plane = #dp1", "merge = true"]);
    near(bench.volume(), 48000.0, "the datum mirror keeps both bodies");
    near(bench.shape().bounds().get_max().get_x(), 100.0, "the copy is reflected across the datum");
  }

  static function ribTrack():Void {
    final bench = PartBench(BLOCK);
    defer bench.dispose();
    final part = bench.part;
    bench.pick(20.0, 15.0, 200.0, 0.0, 0.0, -1.0);
    start(bench, "rib");
    check(bench.handle("rib:thickness:").canFlip && !bench.handle("rib:depth:").canFlip,
      "a rib exposes thickness with a side toggle, and height");
    fastTicks(bench, "rib:thickness:", 3.0, 4.0);
    fastTicks(bench, "rib:depth:", 7.0, 9.0);
    reconcile(bench, "rib");
    near(bench.shown().size[2], 29.0, "the rib stands 9 mm above the face");
    commit(bench, "rib", ['rib "', "thickness = 4mm", "depth = 9mm", 'side = "both"', "open_path = true"]);
    check(bench.volume() > 24000.0 + 500.0, "the rib adds material");
    final centred = bench.volume();

    reopen(bench, "rib");
    final draft = part.ribDraft ?? throw Exception("Missing rib draft");
    draft.setInput("4mm", null, "3deg", "positive");
    fastTicks(bench, "rib:thickness:", 5.0, 4.0);
    reconcile(bench, "drafted one-sided rib");
    commit(bench, "rib re-edit", ["draft = 3deg", 'side = "positive"', "thickness = 4mm"]);
    check(Math.abs(bench.volume() - centred) > 1.0, "the draft angle changes the rib");
  }

  static function jogTrack():Void {
    final bench = PartBench(sheetSource("sh1", ""));
    defer bench.dispose();
    final part = bench.part;
    bench.pickEdge(bench.edgeNear(80.0, 25.0, 0.0));
    check(offers(bench, "sheet-hem", "+ Sheet Hem") && offers(bench, "sheet-jog", "+ Sheet Jog"),
      "a sheet edge offers hem and jog");
    check(!offers(bench, "sheet-corner", "Corner Relief"), "a sheet without flange corners offers no relief");
    start(bench, "sheet-jog");
    check(bench.handle("sheetJog:offset:").canFlip, "the jog offset can change direction");
    fastTicks(bench, "sheetJog:offset:", 12.0, 14.0);
    fastTicks(bench, "sheetJog:height:", 18.0, 20.0);
    reconcile(bench, "jog");
    final draft = part.sheetJogDraft ?? throw Exception("Missing jog draft");
    draft.bendDeductionText = "3.5mm";
    check(part.previewFeature(), "preview jog bend deduction");
    commit(bench, "jog", ['sheetJog "', "offset = 14mm", "height = 20mm", "angle = 90deg", "bend_deduction = 3.5mm"]);
    check(part.sheetBends().length == 2, "a jog has two bends");
    check(part.bendTable().length == 2 && part.bendTable().all(row -> row.deductionOverridden
      && Math.abs((row.bendDeductionMm ?? 0.0) - 3.5) < 1e-6), "the bend table honours the authored deduction");

    reopen(bench, "sheetJog");
    final spec = bench.handle("sheetJog:offset:");
    check(spec.apply(spec.value, true, true), "flip the jog");
    reconcile(bench, "flipped jog");
    commit(bench, "jog re-edit", ['side = "B"', "offset = 14mm"]);
    check(bench.shape().bounds().get_min().get_z() < -10.0, "a flipped jog steps down");
  }

  static function hemTrack():Void {
    final bench = PartBench(sheetSource("sh1", ""));
    defer bench.dispose();
    final part = bench.part;
    bench.pickEdge(bench.edgeNear(80.0, 25.0, 0.0));
    start(bench, "sheet-hem");
    check(bench.handle("sheetHem:length:").canFlip, "the hem can fold to either side");
    fastTicks(bench, "sheetHem:length:", 10.0, 12.0);
    reconcile(bench, "closed hem");
    final draft = part.sheetHemDraft ?? throw Exception("Missing hem draft");
    check(!draft.setStyle("rolled"), "an unknown hem style is refused");
    for (style in ["teardrop", "open"]) {
      check(draft.setStyle(style), 'the hem becomes $style');
      fastTicks(bench, "sheetHem:length:", 11.0, 12.0);
      reconcile(bench, '$style hem');
    }
    commit(bench, "hem", ['sheetHem "', 'style = "open"', "length = 12mm", "gap = 2mm"]);
    check(part.sheetBends().length == 1 && bench.shape().bounds().get_max().get_z() > 4.0, "the hem folds up");

    reopen(bench, "sheetHem");
    final spec = bench.handle("sheetHem:length:");
    check(spec.apply(spec.value, true, true), "flip the hem");
    reconcile(bench, "flipped hem");
    commit(bench, "hem re-edit", ["flip = true", "length = 12mm"]);
    check(bench.shape().bounds().get_min().get_z() < -2.0, "a flipped hem folds down");
  }

  static function cornerTrack():Void {
    final bench = PartBench(sheetSource("fl2", RIGHT_FLANGE + TOP_FLANGE));
    defer bench.dispose();
    final part = bench.part;
    final edges = bench.shape().subshapeCount(CadKit.ShapeKind.Edge);
    final corner = [for (i in 0...edges) if (part.canBeginSheetCorner(i)) i];
    check(corner.length > 0 && corner.length < edges,
      'only edges near the seam offer a relief (${corner.length}/$edges)');
    bench.pickEdge(corner[0]);
    check(offers(bench, "sheet-corner", "Corner Relief"), "an edge at a flange corner offers Corner Relief");
    // The outside of the right-hand bend, close to the corner.
    bench.pick(180.0, 45.0, -100.0, -1.0, 0.0, 1.0);
    check(offers(bench, "sheet-corner", "Corner Relief"), "a bend face offers Corner Relief");
    final plain = bench.volume();
    start(bench, "sheet-corner");
    fastTicks(bench, "sheetCorner:radius:", 2.5, 3.0);
    reconcile(bench, "corner relief");
    commit(bench, "corner relief", ['sheetCorner "', "relief_size = 6mm", 'relief = "circular"']);
    final round = bench.volume();
    // `sheetCorner` also closes the two flanges to a 1 mm gap (extending them past the unclosed corner), so verify
    // the relief itself removes material below via the re-edit with identical closure.
    check(round != plain, 'the corner closure and relief change the volume (plain=$plain, round=$round)');

    reopen(bench, "sheetCorner");
    final draft = part.sheetCornerDraft ?? throw Exception("Missing corner draft");
    near(draft.radiusMm(), 3.0, "the radius reads back");
    draft.setInput("4mm", "rectangular");
    fastTicks(bench, "sheetCorner:radius:", 3.5, 4.0);
    reconcile(bench, "square relief");
    commit(bench, "corner re-edit", ["relief_size = 8mm", 'relief = "square"']);
    check(bench.volume() < round, "a larger square relief removes more");
  }

  static function flatPatternTrack():Void {
    final directory = "build/wave8-direct-ui-tests";
    check(Files.createDirectory(directory).isOk(), "create the test directory");
    final path = directory + "/bracket.part.hxon";
    final source = sheetSource("fl2", RIGHT_FLANGE + TOP_FLANGE);
    check(Files.writeText(path, source).isOk(), "write the bracket");
    final editor = EditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();
    editor.session.open(path);
    editor.documentChanged();
    final part = SceneCadAdapter.of(editor.scene).part ?? throw Exception("Missing bracket");
    final toggle = editor.commands.get("cad.toggle-flat-pattern") ?? throw Exception("Missing flat pattern command");

    final rows = part.bendTable();
    check(rows.length == 2, 'two flanges give two bend rows, got ${rows.length}');
    for (row in rows) {
      near(row.angleDeg, 90.0, "bend angle");
      near(row.radiusMm, 2.0, "bend radius");
      near(row.kFactor, 0.4, "K-factor", 1e-6);
      // BA = θ(R + K·T); BD = 2(R + T)·tan(θ/2) − BA.
      final allowance = Math.PI * 0.5 * (2.0 + 0.4 * 2.0);
      near(row.bendAllowanceMm, allowance, "bend allowance", 1e-3);
      near(row.bendDeductionMm ?? Math.NaN, 8.0 - allowance, "bend deduction", 1e-3);
      check(row.flatLengthMm > 40.0 && !row.deductionOverridden, "the bend line has its flat length");
    }
    final lines = PartInspector.bendTableLines(part);
    check(lines.length == 3 && lines[0].contains("K-Factor") && lines[1].contains("90°") && lines[1].contains("0.4"),
      "the inspector lists a header and each bend: " + lines.join(" / "));

    function height():Float return (editor.scene.object(part.objectId)?.depth ?? 0.0) * 1000.0;
    final bent = height();
    check(bent > 20.0 && !toggle.isChecked(), "the part opens bent");
    check(editor.commands.execute("cad.toggle-flat-pattern") && part.sheetFlatView, "the command unfolds the sheet");
    near(height(), 2.0, "the flat pattern is one sheet thick");
    check(toggle.isChecked(), "the command shows as active");
    check(part.current.source == source && !editor.session.document.canUndo, "unfolding is not an edit");
    final dxf = SheetHxon.exportFlat(part.current.partDocument ?? throw Exception("Missing bracket document"), false);
    check(editor.commands.get("cad.export-flat-dxf") != null && dxf.contains("ENTITIES"),
      "the flat pattern exports as DXF");
    check(editor.commands.execute("cad.toggle-flat-pattern") && !part.sheetFlatView, "the command folds it back");
    near(height(), bent, "the bent view returns");
    check(part.current.source == source, "the source never changed");
  }

  static function box():ComponentDescriptor
    return ComponentDescriptor({id: "w8.post", label: "Post", version: "1.0.0", sourceKind: Code}, [], [],
      (_, _) -> Ok(Blueprint("w8.post", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", [
          "x" => Value.Number(20.0, "length"),
          "y" => Value.Number(20.0, "length"),
          "z" => Value.Number(40.0, "length")
        ])
      ]), [], [], [])));

  static function patternTrack():Void {
    final registry = ComponentRegistry(CadPartFormatProvider());
    _ = ok(registry.register(box()), "register the post");
    final session = BlueprintAssemblySession();
    defer session.dispose();
    _ =
      ok(session.open('assembly "Wave 8 Cell" #w8_cell {
  length_unit = "mm"
  use "post" { component = "w8.post" version = "1.0.0" }
  component "Post" #p1 { of = "post" grounded = true x = 100mm y = 10mm z = 0mm yaw = 30deg }
}',
      registry), "open the assembly");
    final scene = EditorScene();
    defer scene.dispose();
    final handles = BlueprintViewportHandles(session, scene, () -> true);
    defer handles.dispose();
    final source = session.source;

    check(BlueprintPatternDraft.begin(scene, session).isErr(), "a pattern needs a selected component");
    SceneCadAdapter.of(scene).setSelectedIdValue("blueprint:p1");
    final draft = ok(BlueprintPatternDraft.begin(scene, session), "begin a pattern");
    check(draft.sourceId == "p1" && draft.kind == PatternKindOption.Linear, "a pattern starts linear");

    /** Confirm the open draft and compare what the assembly evaluates with what the ghosts showed. */
    function confirm(kind:String, copies:Int, fields:Array<String>):Void {
      final info = BlueprintContextBar.describe(session, scene);
      check(info?.patternKind == kind && info?.patternGhostCount == copies,
        '$kind pill shows $copies ghosts, got ${info?.patternKind}/${info?.patternGhostCount}');
      final shapes = CadKit.resourceCountsGetChecked().get_operationCount();
      final ghosts = handles.patternGhosts();
      check(ghosts.length == copies && CadKit.resourceCountsGetChecked().get_operationCount() == shapes,
        '$kind ghosts are poses only');
      check(session.source == source, '$kind preview leaves the document alone');
      final id = ok(BlueprintPatternDraft.confirm(scene, session), 'confirm $kind');
      check(BlueprintPatternDraft.active(scene, session) == null && handles.patternGhosts().length == 0,
        '$kind closes its draft');
      check(session.source.contains('#$id') && session.source.contains('kind = "$kind"'),
        '$kind writes a pattern block');
      for (field in fields) check(session.source.contains(field), '$kind contains `$field`:\n${session.source}');
      final evaluated = session.evaluated() ?? throw Exception("Missing evaluation");
      check(evaluated.resolved.length == copies + 1,
        '$kind adds $copies occurrences, got ${evaluated.resolved.length}');
      for (ghost in ghosts) {
        final pose = evaluated.occurrence(ghost.id)?.pose ?? throw Exception('No occurrence ${ghost.id}');
        final expected = [
          pose.ox,
          pose.oy,
          pose.oz,
          pose.xx,
          pose.xy,
          pose.xz,
          pose.yx,
          pose.yy,
          pose.yz,
          pose.zx,
          pose.zy,
          pose.zz
        ];
        final shown = ghost.pose;
        final actual = [
          shown.ox,
          shown.oy,
          shown.oz,
          shown.xx,
          shown.xy,
          shown.xz,
          shown.yx,
          shown.yy,
          shown.yz,
          shown.zx,
          shown.zy,
          shown.zz
        ];
        for (i in 0...expected.length) near(actual[i], expected[i], '${ghost.id} pose component $i', 1e-6);
      }
      final after = session.source;
      check(ok(session.undo(), "undo") && session.source == source, '$kind is one undo step');
      check(ok(session.redo(), "redo") && session.source == after, '$kind redoes');
      check(ok(session.undo(), "undo") && session.source == source, '$kind undoes again');
    }

    check(!draft.setCount(1) && draft.message != "" && !draft.setSpacing(0.0), "invalid input is refused");
    check(draft.setCount(3) && draft.setSpacing(50.0) && draft.setSecondCount(2) && draft.setSecondSpacing(60.0),
      "a 3 × 2 grid");
    confirm("linear", 5, ["count = 3", "spacing = 50mm", "count2 = 2", "spacing2 = 60mm"]);

    for (rotate in [true, false]) {
      final circular = ok(BlueprintPatternDraft.begin(scene, session), "begin a circular pattern");
      circular.setKind(PatternKindOption.Circular);
      circular.setRotateInstances(rotate);
      check(circular.setCount(rotate ? 6 : 4) && circular.setTotalAngle(rotate ? 360.0 : 180.0)
        && circular.setCenterText("0, 0, 0"), "circular input");
      confirm("circular", rotate ? 5 : 3, ['count = ${rotate ? 6 : 4}']);
    }

    final mirror = ok(BlueprintPatternDraft.begin(scene, session), "begin a mirror pattern");
    mirror.setKind(PatternKindOption.Mirror);
    check(mirror.setAxis("Y") && mirror.setPlaneOffset(-20.0), "mirror input");
    confirm("mirror", 1, ["plane_normal"]);

    _ = ok(BlueprintPatternDraft.begin(scene, session), "begin a pattern to cancel");
    check(handles.patternGhosts().length > 0 && BlueprintPatternDraft.cancel(scene)
      && handles.patternGhosts().length == 0 && session.source == source,
      "cancel removes the ghosts and writes nothing");
  }

  static function isolated(name:String, body:() -> Void):Void {
    final before = CadKit.resourceCountsGetChecked();
    try {
      body();
    } catch (failure:Exception) {
      failures.push('$name: ${failure.message}');
      println('  $name FAILED: ${failure.message}');
      return;
    }
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount() && after.get_meshCount() == before.get_meshCount()
      && after.get_operationCount() == before.get_operationCount(),
      '$name leaks OCCT handles (shapes ${before.get_shapeCount()} -> ${after.get_shapeCount()}, '
      + 'meshes ${before.get_meshCount()} -> ${after.get_meshCount()}, '
      + 'operations ${before.get_operationCount()} -> ${after.get_operationCount()})');
    println('  $name passed');
  }

  public static function run():Void {
    failures = [];
    isolated("mirror", mirrorTrack);
    isolated("datum mirror", datumMirrorTrack);
    isolated("rib", ribTrack);
    isolated("sheet jog", jogTrack);
    isolated("sheet hem", hemTrack);
    isolated("corner relief", cornerTrack);
    isolated("flat pattern", flatPatternTrack);
    isolated("assembly pattern", patternTrack);
    if (failures.length > 0) {
      throw 'Wave8DirectModelingUiTests failed (${failures.length} tracks): ' + failures.join("; ");
    }
    println("Wave 8 direct modeling UI tests passed (0 OCCT handle leaks)");
  }
}
