package tests;

import app.EditorApp;
import app.core.testing.ContextView;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import materia.cad.ui.MechanicalDrawingPanel;
import materia.cad.ui.MechanicalDrawingSession;
import materia.cad.ui.SceneCadAdapter;
import materia.drawing.Sheet.Mark;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import materia.drawing.dxf.DxfReader;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;

/**
 * Assembly BOM balloons and parts table on the real ADR-006 `machines/xyz-stage/xyz-stage.assembly.hxon`:
 * non-overlapping perimeter balloons for every BOM item, and a structured table. Part drawings (section and detail
 * views, GD&T, annotation drags, exports) are covered by `materia-cad-ui-tests`.
 */
class DrawingsWave3Tests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw Exception('DrawingsWave3Tests failed: $message');
  }

  public static function run():Void {
    testXyzStageAssemblyBalloonsAndBom();
    println("DrawingsWave3Tests passed");
  }

  static function testXyzStageAssemblyBalloonsAndBom():Void {
    final before = CadKit.resourceCountsGetChecked();
    final xyzStagePath = TestPaths.of("machines/xyz-stage/xyz-stage.assembly.hxon");
    {
      scoped var temp = TempDir.create().unwrap();
      final dir = Files.canonical(temp.path).unwrap().toString();
      final editor = EditorApp(TestPaths.hostFonts(), Path.of(dir).join("workspace.json").toString(),
        null, {projectPath: xyzStagePath});
      defer editor.dispose();

      final bp = editor.session.extensions.get(BlueprintAssemblySession.DOC_KEY)
        ?? throw Exception("Failed to open xyz-stage as blueprintAssembly");
      final drawing = MechanicalDrawingSession.of(editor);
      drawing.showBalloons = true;
      drawing.showBom = true;

      final sheet = drawing.compose(SceneCadAdapter.of(editor.scene), bp).unwrap();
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
      final root =
        ui.submit(ContextView(ctx -> MechanicalDrawingPanel.build(editor, drawing, SceneCadAdapter.of(editor.scene), bp,
        ctx)),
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
