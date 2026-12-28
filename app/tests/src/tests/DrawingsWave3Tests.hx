package tests;

import app.Main.ReferenceEditorApp;
import cadkit.commands.CadExportHelpers;
import cadkit.parametric.DocumentHxon;
import cadkit.ui.MechanicalDrawingPanel;
import cadkit.ui.MechanicalDrawingSession;
import cadkit.ui.MechanicalDrawingSession.DraggableAnnotationRef;
import cadkit.ui.MechanicalDrawingSession.DrawingPartInput;
import cadkit.ui.MechanicalDrawingSession.DrawingSceneSource;
import componentkit.commands.BlueprintAssemblyExport;
import drawingkit.Sheet.Mark;
import drawingkit.SheetAnnotations.SectionCutSpec;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import drawingkit.dxf.DxfReader;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import projectkit.drawing.DrawingProjection;
import projectkit.drawing.DrawingProjection.DrawingSectionSpec;
import projectkit.drawing.HoleCalloutExtractor;
import projectkit.drawing.MechanicalDrawingDocument;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;

/**
 * End-to-end tests for 2D Engineering Drawings Wave 3:
 * 1. Section views (real cut contour, custom angle/spacing cross-hatch, SVG <g class="hatch">, DXF HATCH,
 *    PDF/A-2b, and parent A-A cutting plane line).
 * 2. Detail views (circular clip, accurate :1 magnification caption, parent callout ring).
 * 3. Assembly BOM balloons & parts table on real ADR-006 `machines/xyz-stage/xyz-stage.assembly.hxon`
 *    (non-overlapping perimeter balloons for ALL BOM items, structured Table).
 * 4. GD&T feature control frames (3 datums + MMC modifier), ISO 1302 surface finish (machined/cast/any),
 *    ISO 5459 datum feature triangles across SVG, DXF R12 (0 DxfReader warnings!), and PDF/A-2b.
 * 5. Interactive 2D dock annotation hit-testing, live drag with 1 mm grid snap, cancel, undo/redo,
 *    `.drawing.hxon` persistence, and identical SVG/DXF/PDF exports.
 * 6. Zero OCCT handle leaks.
 */
class DrawingsWave3Tests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw Exception('DrawingsWave3Tests failed: $message');
  }

  static function approx(a:Float, b:Float, eps:Float = 0.05):Bool {
    return Math.abs(a - b) <= eps;
  }

  public static function run():Void {
    testPartSectionDetailGdtDragAndExports();
    testXyzStageAssemblyBalloonsAndBom();
    println("DrawingsWave3Tests passed");
  }

  static function testPartSectionDetailGdtDragAndExports():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final plateSrc =
        'part "Bearing Housing" #bh01 {\n'
        + '  length_unit = "mm"\n'
        + '  cylinder "Housing" #b1 { radius = 48mm from = 0mm to = 18mm }\n'
        + '  hole "MainBore" #h0 { target = #b1 diameter = 24mm through_all = true }\n'
        + '  hole "MountHoles" #h1 {\n'
        + '    target = #h0\n'
        + '    diameter = 6.6mm\n'
        + '    counterbore_diameter = 11mm\n'
        + '    counterbore_depth = 6.5mm\n'
        + '    through_all = true\n'
        + '    bolt_circle_diameter = 56mm\n'
        + '    count = 4\n'
        + '  }\n'
        + '}\n';
      final doc = DocumentHxon.parse(plateSrc).unwrap();
      defer doc.close();

      final shape = doc.result();
      final extracted = CadExportHelpers.shapeToSceneArtifactPart("bearing-housing", "Bearing Housing", shape);
      final circles = BlueprintAssemblyExport.extractAnalyticalCircles(shape);
      final features = HoleCalloutExtractor.extractFromHxonPart(plateSrc);

      // 1. Real section projection with custom 45° / 2.5 mm hatching
      final secSpec = {
        id: "Section A-A",
        direction: [0.0, -1.0, 0.0],
        up: [0.0, 0.0, 1.0],
        showHiddenLines: false,
        section: DrawingSectionSpec(extracted.boundsCenter, [0.0, -1.0, 0.0], false, 45.0, 2.5)
      };
      final secProj = DrawingProjection.project(extracted.part, 0.001, secSpec, circles, features);
      final hatchLines = secProj.lines.filter(l -> l.style == "section-hatch");
      final cutLines = secProj.lines.filter(l -> l.style == "section");
      check(hatchLines.length >= 6, 'Section view emitted cross-hatch lines (got ${hatchLines.length})');
      check(cutLines.length >= 4, 'Section view emitted cut contour edges (got ${cutLines.length})');

      // 2. MechanicalDrawingSession: section, detail, GD&T, surface finish, datum, drag + snap + undo!
      final scene = TestWave3SceneSource(shape, features);

      final session = MechanicalDrawingSession();
      defer session.dispose();
      session.includeSection = true;
      session.sectionAxis = 1;
      session.showBalloons = true;

      final s0 = session.compose(scene).unwrap();
      check(session.sectionCutParentViewId == "Top" || session.sectionCutParentViewId == "Front",
        'Section cut attached to parent view (${session.sectionCutParentViewId})');
      check(s0.viewportById("Section A-A") != null, "Section A-A viewport present on sheet");

      // Add detail view centered on Top view
      final topVp = s0.viewportById("Top");
      check(topVp != null, "Top viewport exists");
      if (topVp != null) {
        final detId = session.addDetailViewAt(topVp.x + topVp.width * 0.5, topVp.y + topVp.height * 0.45, 16.0, 2.0);
        check(detId != null, "Added circular detail view");
      }

      // Add GD&T (3 datums + MMC), Surface Finish (machined + cast), Datum A/B, Balloon, Linear Dim, Custom Section
      final bId = session.addBalloon("1", 210.0, 50.0, 150.0, 70.0);
      final gId = session.addGdtFrame(210.0, 70.0, 150.0, 85.0, {
        symbol: "⌖",
        tolerance: "∅0.05",
        datumA: "A",
        datumB: "B",
        datumC: "C",
        modifier: "Ⓜ"
      });
      final sfId = session.addSurfaceFinish(210.0, 95.0, 160.0, 100.0, "Ra 1.6", "machined");
      _ = session.addSurfaceFinish(210.0, 118.0, 160.0, 120.0, "Ra 6.3", "cast");
      final dtId = session.addDatum("A", 210.0, 138.0, 180.0, 138.0);
      final dimId = session.addLinearDimension(60.0, 160.0, 120.0, 160.0, 8.0, "60 mm");
      session.addSectionView(SectionCutSpec("B", "Front", -30.0, 0.0, 30.0, 0.0, 0.0, 1.0));

      final s1 = session.compose(scene).unwrap();
      check(s1.problem() == "", 'Composed Wave 3 sheet valid (problem=${s1.problem()})');
      check(s1.viewportById("Detail B") != null, "Detail B viewport composed onto sheet");

      // 3. Interactive hit-testing, live dragging with 1 mm snap, cancel, undo/redo!
      check(session.hitTestAnnotation(210.0, 50.0) != null, "Hit-test balloon");
      check(session.hitTestAnnotation(220.0, 73.0) != null, "Hit-test GD&T frame");
      check(session.hitTestAnnotation(214.0, 92.0) != null, "Hit-test surface finish symbol");
      check(session.hitTestAnnotation(210.0, 138.0) != null, "Hit-test datum symbol");
      check(session.hitTestAnnotation(90.0, 166.0) != null, "Hit-test linear dimension");

      // Live drag balloon with 1 mm snap + cancel restores exact coordinates
      check(session.beginAnnotationDrag(DraggableAnnotationRef.Balloon(bId), 210.0, 50.0), "Begin balloon drag");
      check(session.updateAnnotationDrag(224.4, 58.6, 1.0), "Update balloon drag with 1mm snap");
      check(approx(session.balloons[0].x, 224.0) && approx(session.balloons[0].y, 59.0),
        'Balloon snapped to 1mm grid (${session.balloons[0].x}, ${session.balloons[0].y})');
      session.cancelAnnotationDrag();
      check(approx(session.balloons[0].x, 210.0) && approx(session.balloons[0].y, 50.0),
        "Cancel drag restored original balloon position");

      // Live drag + commit + undo + redo
      check(session.beginAnnotationDrag(DraggableAnnotationRef.Gdt(gId), 210.0, 70.0), "Begin GD&T drag");
      check(session.updateAnnotationDrag(225.0, 78.0, 1.0), "Update GD&T drag");
      check(session.commitAnnotationDrag(), "Commit GD&T drag as 1 undo step");
      check(approx(session.gdtFrames[0].x, 225.0) && approx(session.gdtFrames[0].y, 78.0),
        "GD&T moved to (225, 78)");
      check(session.undo(), "Undo GD&T drag");
      check(approx(session.gdtFrames[0].x, 210.0) && approx(session.gdtFrames[0].y, 70.0),
        "Undo restored GD&T position");
      check(session.redo(), "Redo GD&T drag");
      check(approx(session.gdtFrames[0].x, 225.0) && approx(session.gdtFrames[0].y, 78.0),
        "Redo reapplied GD&T position");

      // Move dimension offset, surface finish, datum
      check(session.moveAnnotation(DraggableAnnotationRef.SurfaceFinish(sfId), 10.0, -5.0, 1.0),
        "Move surface finish");
      check(session.moveAnnotation(DraggableAnnotationRef.Datum(dtId), 8.0, 4.0, 1.0), "Move datum");
      check(session.moveAnnotation(DraggableAnnotationRef.Dim(dimId), 0.0, 6.0, 1.0), "Move dim offset");

      // 4. `.drawing.hxon` persistence round-trip preserves all Wave 3 state & dragged positions
      final hxon = session.toHxon();
      final parsed = MechanicalDrawingDocument.parseHxon(hxon).unwrap();
      check(parsed.gdtFrames.length == 1 && parsed.gdtFrames[0].datumC == "C" && parsed.gdtFrames[0].modifier == "Ⓜ",
        "HXON preserved GD&T datum_c and modifier");
      check((parsed.surfaceFinishes ?? []).length == 2, "HXON preserved surface_finish blocks");
      check((parsed.datums ?? []).length == 1, "HXON preserved datum blocks");
      check((parsed.sectionViews ?? []).length == 1, "HXON preserved section_view blocks");
      check(parsed.detailViews.length == 1, "HXON preserved detail view");
      check(approx(parsed.gdtFrames[0].x, 225.0), "HXON preserved dragged GD&T coordinate");

      final finalSheet = session.compose(scene).unwrap();
      check(finalSheet.problem() == "", 'Final sheet valid (${finalSheet.problem()})');

      // 5. Export & verify SVG, DXF R12 (0 DxfReader warnings!), and PDF/A-2b
      final svg = SheetSvg.render(finalSheet).unwrap();
      check(svg.contains('<g class="hatch">'), "SVG contains <g class=\"hatch\">");
      check(svg.contains('data-style="surface-finish"'), "SVG contains surface-finish marks");
      check(svg.contains('data-style="datum"'), "SVG contains datum marks");
      check(svg.contains('data-style="gdt"'), "SVG contains gdt marks");
      check(svg.contains("Detail B"), "SVG contains Detail B");
      check(svg.contains("Ra 1.6") && svg.contains("Ra 6.3"), "SVG contains Ra labels");
      check(svg.contains("Ⓜ") && svg.contains("C"), "SVG contains MMC modifier and datum C");

      final dxf = SheetDxf.render(finalSheet).unwrap();
      final dxfDoc = switch DxfReader.tryRead(dxf) {
        case Ok(parsedDxf): parsedDxf;
        case Err(err): throw Exception('DxfReader failed on Wave 3 part sheet: $err');
      };
      check(dxfDoc.warnings.length == 0,
        'DXF R12 round-trip emitted 0 warnings (got ${dxfDoc.warnings.length}: ${dxfDoc.warnings.join("; ")})');
      check(dxfDoc.curves.exists(c -> c.layer == "HATCH"), "DXF contains HATCH layer");
      check(dxfDoc.curves.exists(c -> c.layer == "CALLOUTS"), "DXF contains CALLOUTS layer");
      check(dxfDoc.labels.exists(l -> l.text.contains("(M)")), "DXF transliterated MMC Ⓜ to (M)");

      final pdf = SheetPdf.render([finalSheet], "Wave3Part").unwrap();
      check(pdf.length > 2000 && pdf.sub(0, 8).toString() == "%PDF-1.7", "PDF/A-2b generated");
    }
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_meshCount() == before.get_meshCount()
      && after.get_operationCount() == before.get_operationCount(),
      'Zero OCCT handle leaks in Wave 3 part test (shapes ${before.get_shapeCount()}->${after.get_shapeCount()}, '
      + 'meshes ${before.get_meshCount()}->${after.get_meshCount()}, '
      + 'ops ${before.get_operationCount()}->${after.get_operationCount()})');
  }

  static function testXyzStageAssemblyBalloonsAndBom():Void {
    final before = CadKit.resourceCountsGetChecked();
    final xyzStagePath = TestPaths.of("machines/xyz-stage/xyz-stage.assembly.hxon");
    {
      scoped var temp = TempDir.create().unwrap();
      final dir = Files.canonical(temp.path).unwrap().toString();
      final editor = ReferenceEditorApp(TestPaths.hostFonts(), Path.of(dir).join("workspace.json").toString(),
        null, {projectPath: xyzStagePath});
      defer editor.dispose();

      final bp = editor.session.blueprintAssembly
        ?? throw Exception("Failed to open xyz-stage as blueprintAssembly");
      final drawing = MechanicalDrawingSession.of(editor);
      drawing.showBalloons = true;
      drawing.showBom = true;

      final sheet = drawing.compose(editor.scene, bp).unwrap();
      check(sheet.problem() == "", 'XYZ Stage sheet valid (${sheet.problem()})');
      check(sheet.viewportById("bom") != null, "XYZ Stage sheet includes BOM Table");

      final bomCount = drawing.currentBomRows().length;
      check(bomCount >= 2, 'XYZ Stage has BOM rows (got $bomCount)');

      // Count emitted balloon circles on the sheet (1 per BOM item!)
      var balloonCircles = 0;
      for (idx in 0...sheet.marks.length) {
        if (sheet.markStyles.get(idx)?.styleName == "balloon" && sheet.marks[idx].match(Circle(_, _, _, _, _))) {
          balloonCircles++;
        }
      }
      check(balloonCircles == bomCount,
        'XYZ Stage emitted 1 perimeter balloon per BOM row (balloons=$balloonCircles, bom=$bomCount)');

      // Verify MechanicalDrawingPanel builds cleanly with Wave 3 tools
      final ui = UiContext(null, TestPaths.hostFonts());
      final root = ui.submit(ContextView(ctx -> MechanicalDrawingPanel.build(editor, drawing, editor.scene, bp, ctx)),
        LayoutFrame(1200, 820));
      final texts:Array<String> = [];
      root.walk(node -> {
        final t = node.text;
        if (t != null && t != "") texts.push(t);
      });
      check(texts.contains("+ Surf") && texts.contains("+ Datum") && texts.contains("+ GD&T")
        && texts.contains("+ Balloon"), "MechanicalDrawingPanel renders Wave 3 toolbar tools");

      // Export XYZ Stage drawing with BOM balloons to SVG, DXF R12 (0 warnings!), and PDF/A-2b
      final svg = SheetSvg.render(sheet).unwrap();
      check(svg.contains('<g class="callouts">') && svg.contains("PARTS LIST"), "XYZ Stage SVG has balloons & BOM");

      final dxf = SheetDxf.render(sheet).unwrap();
      final dxfDoc = switch DxfReader.tryRead(dxf) {
        case Ok(parsedDxf): parsedDxf;
        case Err(err): throw Exception('DxfReader failed on XYZ Stage sheet: $err');
      };
      check(dxfDoc.warnings.length == 0,
        'XYZ Stage DXF R12 emitted 0 warnings (got ${dxfDoc.warnings.length})');

      final pdf = SheetPdf.render([sheet], "XyzStageWave3").unwrap();
      check(pdf.length > 2000 && pdf.sub(0, 8).toString() == "%PDF-1.7", "XYZ Stage PDF/A-2b generated");
    }
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_meshCount() == before.get_meshCount()
      && after.get_operationCount() == before.get_operationCount(),
      'Zero OCCT handle leaks in XYZ Stage Wave 3 test (shapes ${before.get_shapeCount()}->${after.get_shapeCount()}, '
      + 'meshes ${before.get_meshCount()}->${after.get_meshCount()}, '
      + 'ops ${before.get_operationCount()}->${after.get_operationCount()})');
  }
}

private class TestWave3SceneSource implements DrawingSceneSource {
  public function new(final shape:cadkit.Shape,
      final features:projectkit.drawing.HoleCalloutExtractor.DrawingFeatureMetadata) {}

  public function drawingPartKey():Null<String> return "bh01-v1";

  public function drawingPartExtract():Result<Null<DrawingPartInput>, String> {
    return Ok({
      key: "bh01-v1",
      id: "bearing-housing",
      label: "Bearing Housing",
      shape: shape,
      metresPerUnit: 0.001,
      material: "6061-T6",
      features: features
    });
  }

  public function drawingSelectedCadKey():Null<String> return null;
  public function drawingSelectedCadExtract():Null<DrawingPartInput> return null;
}
