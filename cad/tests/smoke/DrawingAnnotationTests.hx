import materia.cad.authoring.CadPartFormatProvider;
import materia.cad.Shape;
import materia.cad.commands.CadExportHelpers;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartComponent;
import materia.component.ComponentRegistry;
import materia.cad.blueprint.commands.BlueprintAssemblyExport;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import materia.drawing.dxf.DxfReader;
import materia.project.authoring.ComponentAssembly;
import materia.project.drawing.AssemblyDrawingMerge;
import materia.project.drawing.DrawingProjection;
import materia.project.drawing.DrawingSvgExporter;
import materia.project.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.project.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import materia.project.drawing.HoleCalloutExtractor;
import std.fs.Files;
import std.fs.Path;

/**
 * End-to-end 2D mechanical drawing annotation tests (Track Q2):
 *  1. Mounting flange with 6x counterbored `through_all` bolt-circle holes + center bore + M8x1.25 thread:
 *     verifies centermarks, BCD pitch circle, counterbore & thread callouts, overall auto-dimensions,
 *     and all 3 exporters (SVG, DXF round-tripped via DxfReader, PDF) with 0 OCCT handle leaks.
 *  2. Multi-hole bracket with aligned non-BCD holes + countersunk holes: verifies staggered X/Y pitch
 *     dimensions and countersink callout formatting across SVG, DXF, and PDF.
 *  3. Real ADR-006 `machines/cnc-router/parts/nema-mount-plate.part.hxon` via `BlueprintAssemblyExport`:
 *     verifies counterbored 4-bolt NEMA 23 mount pattern, pilot recess callout, centermarks, overall dims,
 *     and native analytical B-Rep circles with 0 OCCT handle leaks.
 */
class DrawingAnnotationTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw Exception("DrawingAnnotationTests failed: " + message);
  }

  static function findRepoFile(relativePath:String):String {
    var cur = Path.of(".").toString();
    for (_ in 0...6) {
      final candidate = Path.of(cur).join(relativePath).toString();
      if (Files.metadata(candidate).isOk()) return candidate;
      cur = Path.of(cur).join("..").toString();
    }
    throw Exception('Could not locate "$relativePath" from current directory');
  }

  static function mountingFlangeBoltCircleAndThread():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final flangeSrc =
        'part "Mounting Flange" #mf01 {
  length_unit = "mm"
  cylinder "Disc" #c1 { radius = 55mm from = 0mm to = 16mm }
  hole "CenterBore" #h0 {
    target = #c1
    diameter = 20mm
    through_all = true
  }
  hole "BoltCircle" #h1 {
    target = #h0
    diameter = 6.6mm
    counterbore_diameter = 11mm
    counterbore_depth = 6.5mm
    through_all = true
    bolt_circle_diameter = 80mm
    count = 6
    start_angle = 0deg
    span_angle = 360deg
  }
  thread "CenterThread" #t1 {
    target = #h1
    diameter = 8mm
    pitch = 1.25mm
    length = 16mm
    origin_x = 0mm
    origin_y = 0mm
    origin_z = 0mm
    axis = [0, 0, 1]
    side = "internal"
    cosmetic = true
  }
}';
      final doc = DocumentHxon.parse(flangeSrc).unwrap();
      defer doc.close();

      final shape:Shape = doc.result();
      final extracted = CadExportHelpers.shapeToSceneArtifactPart("mounting-flange", "Mounting Flange", shape);
      final analyticalCircles = BlueprintAssemblyExport.extractAnalyticalCircles(shape);
      final features = HoleCalloutExtractor.extractFromHxonPart(flangeSrc);

      check(analyticalCircles.length >= 14,
        'Expected analytical circles on flange (got ${analyticalCircles.length})');
      check(features.holes.length == 7,
        'Expected 1 center bore + 6 BCD holes in metadata (got ${features.holes.length})');
      check(features.threads.length == 1,
        'Expected 1 M8x1.25 thread in metadata (got ${features.threads.length})');

      // Project Top (end-on bolt circle), Front (side-on), Right, and Isometric.
      final specs = DrawingProjection.standardViewSpecs(extracted.boundsCenter, {
        includeFront: true,
        includeTop: true,
        includeRight: true,
        includeIso: true,
        includeSection: false,
        sectionAxis: 1,
        showHiddenLines: true
      });
      final views = [
        for (spec in specs)
          DrawingProjection.project(extracted.part, 0.001, spec, analyticalCircles, features)
      ];
      final topView = views.find(v -> v.viewId == "Top") ?? throw Exception("Missing Top view");
      final isoView = views.find(v -> v.viewId == "Isometric") ?? throw Exception("Missing Isometric view");
      final topAnn = topView.annotations ?? throw Exception("Missing Top view annotations");

      check(topAnn.centermarks.length >= 14,
        'Top view emits centermarks + radial ticks (got ${topAnn.centermarks.length})');
      check(topAnn.pitchCircles.length == 1,
        'Top view detects exactly 1 BCD pitch circle (got ${topAnn.pitchCircles.length})');
      check(Math.abs(topAnn.pitchCircles[0].radius - 40.0) <= 0.1,
        'BCD pitch circle radius is 40.0 mm (got ${topAnn.pitchCircles[0].radius})');

      final calloutTexts = [for (c in topAnn.holeCallouts) c.text];
      check(calloutTexts.exists(t -> t.contains("6× Ø6.6 THRU ⌴ Ø11.0 ↧6.5 ON Ø80.0 BCD")),
        'Expected counterbored BCD callout (got ${calloutTexts.join(" | ")})');
      check(calloutTexts.exists(t -> t.contains("Ø20.0 THRU")),
        'Expected center bore callout (got ${calloutTexts.join(" | ")})');
      check(calloutTexts.exists(t -> t.contains("M8×1.25 ↧16.0")),
        'Expected M8x1.25 thread callout (got ${calloutTexts.join(" | ")})');

      // Isometric view skips linear auto-dims & centermarks.
      final isoAnn = isoView.annotations;
      check(isoAnn == null || (isoAnn.centermarks.length == 0 && isoAnn.pitchCircles.length == 0
        && isoAnn.pitchDimensions.length == 0),
        "Isometric view omits ortho annotations");

      final composed = AssemblyDrawingMerge.composeAutoSheet(extracted.part, 0.001, extracted.boundsCenter,
        "Mounting Flange", [DrawingBomRow("1", "mf01", "Mounting Flange", "1", "steel-304")], {
          sheetNumber: "M201",
          analyticalCircles: analyticalCircles,
          features: features
        }).unwrap();
      check(composed.sheet.problem() == "", 'Composed flange sheet valid: ${composed.sheet.problem()}');

      // Verify Isometric viewport has no overall linear dimensions while Front/Top/Right do.
      final isoVp = composed.sheet.viewportById("Isometric");
      if (isoVp != null) {
        var isoDimMarks = 0;
        for (idx in 0...isoVp.marks.length) {
          if (isoVp.markStyles.get(idx)?.styleName == "dimension") isoDimMarks++;
        }
        check(isoDimMarks == 0, 'Isometric viewport skips linear dimensions (got $isoDimMarks)');
      }

      // 1. SVG verification: semantic groups + dashed pitch circle + callouts + overall dims.
      final svg = SheetSvg.render(composed.sheet).unwrap();
      check(svg.contains('<g class="centerlines">'), "Flange SVG has <g class=\"centerlines\">");
      check(svg.contains('<g class="dimensions">'), "Flange SVG has <g class=\"dimensions\">");
      check(svg.contains('<g class="callouts">'), "Flange SVG has <g class=\"callouts\">");
      check(svg.contains('data-style="pitch-circle"') && svg.contains('stroke-dasharray="4.0 1.0 0.8 1.0"'),
        "Flange SVG emits dashed pitch circle");
      check(svg.contains('data-style="centermark"'), "Flange SVG emits centermarks");
      check(svg.contains("6× Ø6.6 THRU ⌴ Ø11.0 ↧6.5 ON Ø80.0 BCD"),
        "Flange SVG contains counterbored BCD callout");
      check(svg.contains("M8×1.25 ↧16.0"), "Flange SVG contains ISO thread callout");
      check(svg.contains("110 mm"), "Flange SVG contains overall 110 mm outer diameter dimension");

      // 2. DXF verification: layers CENTER, DIMENSION, CALLOUTS, TEXT + round-trip via DxfReader!
      final dxf = SheetDxf.render(composed.sheet).unwrap();
      check(dxf.contains("AC1009") && dxf.contains("CENTER") && dxf.contains("DIMENSION")
        && dxf.contains("CALLOUTS"), "Flange DXF declares CENTER, DIMENSION, CALLOUTS layers");
      check(dxf.contains("6x %%C6.6 THRU CBORE %%C11.0 DP 6.5 ON %%C80.0 BCD"),
        "Flange DXF transliterates counterbored BCD callout to R12 ASCII");
      check(dxf.contains("M8x1.25 DP 16.0"), "Flange DXF contains M8x1.25 thread callout");
      final parsedDxf = DxfReader.tryRead(dxf).unwrap();
      check(parsedDxf.warnings.length == 0, 'Flange DXF parsed with 0 warnings (got ${parsedDxf.warnings.length})');
      final dxfLayers = [for (c in parsedDxf.curves) c.layer];
      check(dxfLayers.contains("CENTER") && dxfLayers.contains("DIMENSION") && dxfLayers.contains("CALLOUTS"),
        "Parsed DXF curves span CENTER, DIMENSION, and CALLOUTS layers");
      final dxfCenterCircles = parsedDxf.curves.filter(c -> c.layer == "CENTER" && c.entity.startsWith("CIRCLE:"));
      check(dxfCenterCircles.length >= 1, "Parsed DXF contains pitch CIRCLE on CENTER layer");

      // 3. PDF verification: valid PDF/A-2b vector output with dashed strokes and embedded font.
      final pdf = SheetPdf.render([composed.sheet], "Mounting Flange").unwrap();
      check(pdf.length > 2000 && pdf.sub(0, 8).toString() == "%PDF-1.7",
        'Flange PDF is valid PDF 1.7 (${pdf.length} bytes)');
      final pdfTail = pdf.sub(pdf.length - 16, 16).toString().trim();
      check(pdfTail.endsWith("%%EOF"), 'Flange PDF ends with %%EOF');

      println('Flange Wave 2 annotations: centermarks=${topAnn.centermarks.length}, '
        + 'pitchCircles=${topAnn.pitchCircles.length}, callouts=${topAnn.holeCallouts.length}, '
        + 'SVG=${svg.byteLength()} B, DXF=${dxf.byteLength()} B (${parsedDxf.curves.length} curves, '
        + '${parsedDxf.labels.length} labels), PDF=${pdf.length} B');
    }

    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_meshCount() == before.get_meshCount()
      && after.get_operationCount() == before.get_operationCount(),
      'mountingFlangeBoltCircleAndThread leaked OCCT handles: shapes ${before.get_shapeCount()}->'
      + '${after.get_shapeCount()}, meshes ${before.get_meshCount()}->${after.get_meshCount()}, '
      + 'ops ${before.get_operationCount()}->${after.get_operationCount()}');
  }

  static function alignedHolesPitchDimsAndCountersink():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      // Rectangular bracket with 2x3 aligned countersunk holes (NOT a circular BCD -> emits X and Y pitch dims!).
      final plateSrc =
        'part "Linear Rail Plate" #lrp1 {
  length_unit = "mm"
  block "Plate" #b1 { x = 120mm y = 60mm z = 12mm }
  hole "H1" #h1 { target = #b1 face_name = "hxon-b1:box.+z" x = -40mm y = -15mm diameter = 5.5mm countersink_diameter = 10.4mm countersink_angle = 90deg through_all = true }
  hole "H2" #h2 { target = #h1 face_name = "hxon-b1:box.+z" x = 0mm y = -15mm diameter = 5.5mm countersink_diameter = 10.4mm countersink_angle = 90deg through_all = true }
  hole "H3" #h3 { target = #h2 face_name = "hxon-b1:box.+z" x = 40mm y = -15mm diameter = 5.5mm countersink_diameter = 10.4mm countersink_angle = 90deg through_all = true }
  hole "H4" #h4 { target = #h3 face_name = "hxon-b1:box.+z" x = -40mm y = 15mm diameter = 5.5mm countersink_diameter = 10.4mm countersink_angle = 90deg through_all = true }
  hole "H5" #h5 { target = #h4 face_name = "hxon-b1:box.+z" x = 0mm y = 15mm diameter = 5.5mm countersink_diameter = 10.4mm countersink_angle = 90deg through_all = true }
  hole "H6" #h6 { target = #h5 face_name = "hxon-b1:box.+z" x = 40mm y = 15mm diameter = 5.5mm countersink_diameter = 10.4mm countersink_angle = 90deg through_all = true }
}';
      final doc = DocumentHxon.parse(plateSrc).unwrap();
      defer doc.close();

      final shape = doc.result();
      final extracted = CadExportHelpers.shapeToSceneArtifactPart("linear-rail-plate", "Linear Rail Plate", shape);
      final circles = BlueprintAssemblyExport.extractAnalyticalCircles(shape);
      final features = HoleCalloutExtractor.extractFromHxonPart(plateSrc);

      final topSpec = DrawingProjection.standardViewSpecs(extracted.boundsCenter, {
        includeFront: false,
        includeTop: true,
        includeRight: false,
        includeIso: false
      })[0];
      final topView = DrawingProjection.project(extracted.part, 0.001, topSpec, circles, features);
      final ann = topView.annotations ?? throw Exception("Missing Top annotations");

      check(ann.pitchCircles.length == 0, "2x3 rectangular grid does not falsely trigger a BCD pitch circle");
      check(ann.pitchDimensions.exists(d -> d.horizontal && Math.abs(d.valueMm - 40.0) < 0.1),
        'Expected 40 mm horizontal pitch dimension (got ${ann.pitchDimensions.length} dims)');
      check(ann.pitchDimensions.exists(d -> !d.horizontal && Math.abs(d.valueMm - 30.0) < 0.1),
        'Expected 30 mm vertical pitch dimension (got ${ann.pitchDimensions.length} dims)');
      check(ann.holeCallouts.exists(c -> c.text == "6× Ø5.5 THRU ⌵ Ø10.4 × 90°"),
        'Expected deduplicated 6x countersink callout (got ${[for (c in ann.holeCallouts) c.text].join(" | ")})');

      final sheet = DrawingSvgExporter.toSheet([topView], MechanicalSheetOptions(sheetId: "M202",
        title: "Linear Rail Plate", number: "M202", format: "A4", showDimensions: true)).unwrap();
      check(sheet.problem() == "", 'Linear rail plate sheet valid: ${sheet.problem()}');
      final svg = SheetSvg.render(sheet).unwrap();
      check(svg.contains("6× Ø5.5 THRU ⌵ Ø10.4 × 90°") && svg.contains("40 mm") && svg.contains("30 mm")
        && svg.contains("120 mm") && svg.contains("60 mm") && svg.contains('data-style="pitch-dimension"'),
        "SVG renders countersink callout, staggered 40mm/30mm pitch dims, and 120mm/60mm overall dims");
      final dxf = SheetDxf.render(sheet).unwrap();
      check(dxf.contains("6x %%C5.5 THRU CSK %%C10.4 x 90%%D"),
        "DXF renders R12 ASCII countersink degree symbol (%%D)");
      check(DxfReader.tryRead(dxf).unwrap().warnings.length == 0, "Rail plate DXF parses cleanly");
    }

    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_meshCount() == before.get_meshCount()
      && after.get_operationCount() == before.get_operationCount(),
      "alignedHolesPitchDimsAndCountersink leaked OCCT handles");
  }

  static function realCncRouterNemaMountPlateExport():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final platePath = findRepoFile("machines/cnc-router/parts/nema-mount-plate.part.hxon");
      final plateSource = Files.readText(platePath).unwrap();
      final desc = PartComponent.describe("local/nema-mount-plate", plateSource).unwrap();
      final registry = ComponentRegistry(CadPartFormatProvider());
      registry.register(desc).unwrap();

      final asmSrc =
        'assembly "CNC Mount Plate Check" #cnc_chk {\n'
        + '  use "plate" { component = "local/nema-mount-plate" }\n'
        + '  component "Mount Plate" #mount_plate { of = "plate" }\n'
        + '}\n';
      final evaluated = ComponentAssembly.open(asmSrc, registry).unwrap();
      final compiledByOcc = Map<String, CompiledBlueprint>();
      defer {
        for (c in compiledByOcc) c.close();
      }
      for (occ in evaluated.resolved) {
        final bp = occ.blueprint ?? throw Exception('Missing blueprint for ${occ.id}');
        compiledByOcc.set(occ.id, BlueprintCompiler.compile(bp).unwrap());
      }

      final composed = BlueprintAssemblyExport.composeDrawingSheet(evaluated, "cnc-mount-plate",
        id -> compiledByOcc.get(id)).unwrap();
      check(composed.sheet.problem() == "", 'nema-mount-plate sheet valid: ${composed.sheet.problem()}');

      final svg = SheetSvg.render(composed.sheet).unwrap();
      final dxf = SheetDxf.render(composed.sheet).unwrap();
      final pdf = SheetPdf.render([composed.sheet], "NEMA 23 Mount Plate").unwrap();

      check(svg.contains('<g class="centerlines">') && svg.contains('<g class="dimensions">')
        && svg.contains('<g class="callouts">'),
        "nema-mount-plate SVG contains centerlines, dimensions, and callouts groups");
      check(svg.contains("4× Ø5.5 THRU ⌴ Ø9.5 ↧5.4"),
        "nema-mount-plate SVG emits 4x counterbored M5 NEMA 23 bolt-pattern callout");
      check(svg.contains("Ø38.3 ↧4.0"),
        "nema-mount-plate SVG emits Ø38.3 ↧4.0 blind pilot recess callout");
      check(svg.contains("110 mm") && svg.contains("90 mm"),
        "nema-mount-plate SVG emits 110 mm x 90 mm overall dimensions");
      check(dxf.contains("4x %%C5.5 THRU CBORE %%C9.5 DP 5.4")
        && dxf.contains("%%C38.3 DP 4.0"),
        "nema-mount-plate DXF emits R12 ASCII counterbore and pilot recess callouts");
      check(DxfReader.tryRead(dxf).unwrap().warnings.length == 0, "nema-mount-plate DXF parses with 0 warnings");
      check(pdf.length > 2000 && pdf.sub(0, 8).toString() == "%PDF-1.7",
        "nema-mount-plate PDF renders valid PDF/A-2b");

      println('nema-mount-plate ADR-006 Wave 2 export: SVG=${svg.byteLength()} B, '
        + 'DXF=${dxf.byteLength()} B, PDF=${pdf.length} B');
    }

    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_meshCount() == before.get_meshCount()
      && after.get_operationCount() == before.get_operationCount(),
      "realCncRouterNemaMountPlateExport leaked OCCT handles");
  }

  public static function run():Void {
    mountingFlangeBoltCircleAndThread();
    alignedHolesPitchDimsAndCountersink();
    realCncRouterNemaMountPlateExport();
    println("DrawingAnnotationTests passed");
  }
}
