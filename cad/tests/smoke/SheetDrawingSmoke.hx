import app.core.editor.viewport.ViewportSectionState;
import materia.cad.commands.CadExportHelpers;
import materia.cad.parametric.DocumentHxon;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetDrawing;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.ui.FlatPatternView;
import materia.cad.ui.MechanicalDrawingSession;
import materia.cad.ui.MechanicalDrawingSession.DrawingPartInput;
import materia.cad.ui.MechanicalDrawingSession.DrawingSceneSource;
import materia.cad.ui.SectionPlaneTool;
import materia.cad.blueprint.commands.BlueprintAssemblyExport;
import materia.drawing.Sheet;
import materia.drawing.SheetAnnotations.SectionCutSpec;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.DrawingLayer;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.DxfReader;
import materia.drawing.dxf.Segment;
import materia.drawing.dxf.Svg;
import materia.project.drawing.DrawingProjection;
import materia.project.drawing.DrawingProjection.ProjectedDrawingView;
import materia.project.drawing.DrawingSvgExporter;
import materia.project.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.project.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import materia.project.drawing.HoleCalloutExtractor;
import materia.project.drawing.MechanicalDrawingDocument;
import materia.project.drawing.MechanicalDrawingDocument.DrawingModelSource;
import materia.spatial.Vec2;
import std.text.StringBuilder;

/** A part scene holding one evaluated `.part.hxon`, as the drawing panel reads it. */
private class PartDrawingScene implements DrawingSceneSource {
  public function new(final part:DrawingPartInput) {}

  public function drawingPartKey():Null<String> return part.key;
  public function drawingPartExtract():Result<Null<DrawingPartInput>, String> return Ok(part);
  public function drawingSelectedCadKey():Null<String> return null;
  public function drawingSelectedCadExtract():Null<DrawingPartInput> return null;
}

/** Independent R12 entity decoding checks exact curves, winding, layers and shared export data. */
class SheetDrawingSmoke {
  static var checks:Int = 0;

  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }

  static function near(a:Float, b:Float, label:String):Void {
    check(Math.abs(a - b) < 1e-8, label + ": " + a + " != " + b);
  }

  static function layer(name:String):DrawingLayer {
    return switch (name) {
      case "OUTLINE":
        Outline;
      case "BEND_UP":
        BendUp;
      case "BEND_DOWN":
        BendDown;
      case "ETCH":
        Etch;
      case "TEXT":
        Text;
      case "POCKET":
        Process("POCKET");
      case _:
        throw "Unknown DXF layer " + name;
    };
  }

  static function value(fields:Map<Int, String>, code:Int):String {
    final found = fields.get(code);
    if (found == null) throw "Missing DXF group " + code;
    return found;
  }

  static function number(fields:Map<Int, String>, code:Int):Float {
    final result = Float.parse(value(fields, code).trim()).unwrapOr(Float.NaN);
    if (!Math.isFinite(result)) throw "Invalid DXF number";
    return result;
  }

  static function point(fields:Map<Int, String>, x:Int, y:Int):Vec2 {
    return Vec2(number(fields, x), number(fields, y));
  }

  static function read(source:String):Drawing2D {
    final lines = source.split("\n");
    var cursor = 0;
    var inEntities = false;
    final entities:Array<DrawingEntity> = [];
    while (cursor + 1 < lines.length) {
      final code = (switch Int.parse(lines[cursor].trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      final text = lines[cursor + 1];
      cursor += 2;
      if (code == 9 && text == "$ACADVER") {
        check(lines[cursor] == "1" && lines[cursor + 1] == "AC1009", "R12 header");
      }
      if (code == 2 && text == "ENTITIES") {
        inEntities = true;
        continue;
      }
      if (!inEntities || code != 0) continue;
      if (text == "ENDSEC") {
        inEntities = false;
        continue;
      }
      final fields:Map<Int, String> = [];
      while (cursor + 1 < lines.length && lines[cursor] != "0") {
        final group = (switch Int.parse(lines[cursor].trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (group == null) throw "Invalid DXF group";
        fields.set(group, lines[cursor + 1]);
        cursor += 2;
      }
      final owner = layer(value(fields, 8));
      switch (text) {
        case "LINE":
          entities.push(Curve(owner, Segment.line(point(fields, 10, 20), point(fields, 11, 21))));
        case "ARC", "CIRCLE":
          final negative = fields.get(230) == "-1";
          var center = point(fields, 10, 20);
          if (negative) center = Vec2(-center.x, center.y);
          var start = 0.0;
          var sweep = 2 * Math.PI;
          if (text == "ARC") {
            start = number(fields, 50) * Math.PI / 180;
            final end = number(fields, 51) * Math.PI / 180;
            sweep = end - start;
            if (sweep <= 0) sweep += 2 * Math.PI;
            if (negative) start = Math.PI - start;
          }
          if (negative) sweep = -sweep;
          entities.push(Curve(owner, Segment.arc(center, number(fields, 40), start, sweep)));
        case "TEXT":
          entities.push(Label(owner, point(fields, 10, 20), number(fields, 40), value(fields, 1)));
        case _:
          throw "Unexpected non-R12 entity " + text;
      }
    }
    return Drawing2D(entities);
  }

  static function compare(original:Drawing2D, decoded:Drawing2D):Void {
    final before = original.entities();
    final after = decoded.entities();
    near(after.length, before.length, "entity count");
    for (i in 0...before.length) {
      switch (before[i]) {
        case Curve(owner, expected):
          switch (after[i]) {
            case Curve(actualOwner, actual):
              check(Drawing2D.layerName(actualOwner) == Drawing2D.layerName(owner), "curve layer");
              near(actual.length(), expected.length(), "exact curve length");
              if (!expected.isLine() && Math.abs(expected.sweep) > 2 * Math.PI - 1e-10) {
                near(actual.arcCenter().distanceTo(expected.arcCenter()), 0, "circle center");
                near(actual.sweep, expected.sweep, "circle winding");
              } else {
                near(actual.start.distanceTo(expected.start), 0, "curve start");
                near(actual.end.distanceTo(expected.end), 0, "curve end");
                near(actual.point(0.5).distanceTo(expected.point(0.5)), 0, "arc midpoint");
              }
            case _:
              throw "Curve became label";
          }
        case Label(owner, position, height, text):
          switch (after[i]) {
            case Label(actualOwner, actualPosition, actualHeight, actualText):
              check(owner == actualOwner && text == actualText, "text content and layer");
              near(position.distanceTo(actualPosition), 0, "text placement");
              near(height, actualHeight, "text height");
            case _:
              throw "Label became curve";
          }
      }
    }
  }

  /** Run `body` against an evaluated part, the way the panel and the headless composer each see it. */
  static function withPart(source:String, body:(PartDrawingScene, DrawingModelSource) -> Void):Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final doc = DocumentHxon.parse(source).unwrap();
      defer doc.close();
      final shape = doc.result();
      final features = HoleCalloutExtractor.extractFromHxonPart(source);
      final extracted = CadExportHelpers.shapeToSceneArtifactPart("plate", "Plate", shape);
      body(PartDrawingScene({
        key: source,
        id: "plate",
        label: "Plate",
        shape: shape,
        metresPerUnit: 0.001,
        material: "",
        features: features
      }), DrawingModelSource(extracted.part, 0.001, extracted.boundsCenter, "Plate",
        [DrawingBomRow("1", "plate", "Plate", "1", "")], BlueprintAssemblyExport.extractAnalyticalCircles(shape),
        features));
    }
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount() && after.get_meshCount() == before.get_meshCount()
      && after.get_operationCount() == before.get_operationCount(), "drawing composition leaked OCCT handles");
  }

  /** SVG, warning-free DXF and PDF/A-2b of one sheet. */
  static function exports(sheet:Sheet):{svg:String, dxf:String, pdfLength:Int} {
    final svg = SheetSvg.render(sheet).unwrap();
    final dxf = SheetDxf.render(sheet).unwrap();
    check(DxfReader.tryRead(dxf).unwrap().warnings.length == 0, "drawing DXF has no reader warnings");
    final pdf = SheetPdf.render([sheet], "Smoke").unwrap();
    check(pdf.sub(0, 8).toString() == "%PDF-1.7", "drawing PDF");
    return {svg: svg, dxf: dxf, pdfLength: pdf.length};
  }

  static function sameExports(a:Sheet, b:Sheet, label:String):Void {
    final first = exports(a);
    final second = exports(b);
    check(first.svg == second.svg, label + ": SVG differs");
    check(first.dxf == second.dxf, label + ": DXF differs");
    check(first.pdfLength == second.pdfLength, label + ": PDF differs");
  }

  static function view(saved:String, model:DrawingModelSource, id:String):ProjectedDrawingView {
    final state = MechanicalDrawingDocument.parseHxon(saved).unwrap();
    final spec = MechanicalDrawingDocument.viewSpecs(state, model.boundsCenter, model.metresPerUnit)
      .find(item -> item.id == id) ?? throw "No view " + id;
    return DrawingProjection.project(model.part, model.metresPerUnit, spec);
  }

  /** Hatch strokes crossing the middle of a section view, where the off-centre hole lies. */
  static function hatchOverMiddle(drawing:ProjectedDrawingView):Int {
    return [for (line in drawing.lines)
      if (line.style == "section-hatch" && Math.min(line.x1, line.x2) < 4.0 && Math.max(line.x1, line.x2) > -4.0) line]
      .length;
  }

  static function savedSections():Void {
    final source =
      'part "Plate" #p1 {
  length_unit = "mm"
  block "Plate" #b1 { x = 60mm y = 40mm z = 20mm }
  hole "H" #h1 { target = #b1 face_name = "hxon-b1:box.+z" x = 15mm y = 0mm diameter = 10mm through_all = true }
}';
    withPart(source, (scene, model) -> {
      function saved(offset:String):String return 'drawing "M1" {
  section = true
  section_view "A" { source_view = "Top" x1 = 0mm y1 = -20mm x2 = 0mm y2 = 20mm look_x = -1 look_y = 0
    normal = [1, 0, 0] offset_mm = $offset cut_point_mm = [0, 0, 0] }
}';
      final centred = view(saved("0.0"), model, "Section A-A");
      final shifted = view(saved("15.0"), model, "Section A-A");
      check(hatchOverMiddle(centred) > 0, "the middle cut misses the hole");
      check(hatchOverMiddle(shifted) == 0 && shifted.lines.exists(line -> line.style == "section-hatch"),
        "a 15 mm offset cuts through the hole");

      // The live tool, the panel and a headless compose of the saved file agree byte for byte.
      final state = ViewportSectionState();
      check(state.enableOnPlane([0.0, 0.0, 0.0], [1.0, 0.0, 0.0], "A", [-0.03, -0.02, -0.01, 0.03, 0.02, 0.01]),
        "plane");
      check(state.setOffsetMm(15.0), "offset");
      final input = SectionPlaneTool.toDrawingSectionViewInput(state).unwrap();
      final live = MechanicalDrawingSession();
      defer live.dispose();
      live.addLiveSectionView(input).unwrap();
      final liveSheet = live.compose(scene).unwrap();
      final liveText = live.toHxon();
      final reloaded = MechanicalDrawingDocument.parseHxon(liveText).unwrap();
      check(MechanicalDrawingDocument.toHxon(reloaded) == liveText, "section_view round-trips");
      sameExports(liveSheet, MechanicalDrawingDocument.compose(reloaded, model).unwrap().sheet, "saved section");
      check(hatchOverMiddle(view(liveText, model, "Section A-A")) == 0, "saved file keeps the offset");

      // Editing only the offset in a saved file moves the cut and its mark on the parent view.
      final edited = MechanicalDrawingDocument.parseHxon(saved("15.0")).unwrap();
      final panel = MechanicalDrawingSession();
      defer panel.dispose();
      panel.loadHxon(saved("15.0")).unwrap();
      sameExports(panel.compose(scene).unwrap(), MechanicalDrawingDocument.compose(edited, model).unwrap().sheet,
        "hand-edited section");
      final middle = MechanicalDrawingDocument.parseHxon(saved("0.0")).unwrap();
      check(exports(MechanicalDrawingDocument.compose(middle, model).unwrap().sheet).svg
        != exports(MechanicalDrawingDocument.compose(edited, model).unwrap().sheet).svg, "offset changes the sheet");

      // A 45 degree cut: no axis-aligned restriction, and the line shows on the view that sees it edge-on.
      check(state.enableOnPlane([0.0, 0.0, 0.0], [0.7071, 0.0, 0.7071], "B",
        [-0.03, -0.02, -0.01, 0.03, 0.02, 0.01]), "angled plane");
      final angled = SectionPlaneTool.toDrawingSectionViewInput(state).unwrap();
      check(angled.sourceView == "Front", "angled cut marked on Front");
      final tilted = MechanicalDrawingSession();
      defer tilted.dispose();
      tilted.addLiveSectionView(angled).unwrap();
      final sheet = tilted.compose(scene).unwrap();
      final section = view(tilted.toHxon(), model, "Section B-B");
      check(section.lines.exists(line -> line.style == "section-hatch")
        && section.lines.exists(line -> line.style == "section"), "angled section is hatched");
      check(sheet.viewportById("Section B-B") != null, "angled section is on the sheet");
      sameExports(sheet,
        MechanicalDrawingDocument.compose(MechanicalDrawingDocument.parseHxon(tilted.toHxon()).unwrap(),
        model).unwrap().sheet, "angled section");

      // A line-only section B sits beside the centre cut Section A-A.
      final both = MechanicalDrawingSession();
      defer both.dispose();
      both.toggleView("section");
      both.addSectionView(SectionCutSpec("B", "Front", -30.0, 0.0, 30.0, 0.0, 0.0, 1.0));
      final pair = both.compose(scene).unwrap();
      check(pair.viewportById("Section A-A") != null && pair.viewportById("Section B-B") != null,
        "centre cut and section B are both on the sheet");

      // A plane no standard view sees edge-on still gives a section view, without a cutting line.
      check(state.enableOnPlane([0.0, 0.0, 0.0], [1.0, 1.0, 1.0], "C"), "oblique plane");
      final oblique = SectionPlaneTool.toDrawingSectionViewInput(state).unwrap();
      check(oblique.sourceView == "", "no parent view for an oblique plane");
      final third = MechanicalDrawingSession();
      defer third.dispose();
      third.addLiveSectionView(oblique).unwrap();
      check(third.compose(scene).unwrap().viewportById("Section C-C") != null, "oblique section is on the sheet");
    });
  }

  static function groupedCallouts():Void {
    final holes = StringBuilder();
    var previous = "b1";
    var index = 0;
    for (at in [[-35, -18], [35, -18], [-35, 18], [35, 18]]) {
      index++;
      holes.append('  hole "C$index" #c$index { target = #$previous face_name = "hxon-b1:box.+z" x = ${at[0]}mm '
        + 'y = ${at[1]}mm diameter = 6.6mm counterbore_diameter = 11mm counterbore_depth = 6.5mm through_all = true }\n');
      previous = 'c$index';
    }
    for (at in [-10, 10]) {
      index++;
      holes.append('  hole "T$index" #c$index { target = #$previous face_name = "hxon-b1:box.+z" x = ${at}mm y = 0mm '
        + 'diameter = 5mm through_all = true }\n');
      previous = 'c$index';
      holes.append('  thread "M$index" #m$index { target = #c$index diameter = 6mm pitch = 1mm length = 12mm '
        + 'origin_x = ${at}mm origin_y = 0mm origin_z = 0mm axis = [0, 0, 1] side = "internal" cosmetic = true }\n');
    }
    final source = 'part "Plate" #p1 {\n  length_unit = "mm"\n'
      + '  block "Plate" #b1 { x = 100mm y = 60mm z = 12mm }\n' + holes.toString() + '}';
    withPart(source, (scene, model) -> {
      final session = MechanicalDrawingSession();
      defer session.dispose();
      final printed = exports(session.compose(scene).unwrap());
      for (text in ["4× Ø6.6 THRU ⌴ Ø11.0 ↧6.5", "2× M6×1.0 ↧12.0"]) {
        check(printed.svg.split(text).length == 2, "one grouped callout " + text);
      }
      check(printed.dxf.contains("4x %%C6.6 THRU CBORE %%C11.0 DP 6.5") && printed.dxf.contains("2x M6x1.0 DP 12.0"),
        "grouped callouts in DXF");
    });
  }

  static function flatPatternNotes():Void {
    final flat = FlatPattern.of(SheetDemoParts.p2());
    final drawing = FlatPatternView.of("bracket", flat, 0.001);
    check(drawing.callouts.length > 0, "flat pattern has bend notes");
    var bends = 0;
    for (callout in drawing.callouts) {
      final at = callout.text.find("× ");
      bends += at == null ? 1 : (switch Int.parse(callout.text.slice(callout.text.startIndex(), at)) {
        case Ok(count): count;
        case Err(_): 0;
      });
    }
    check(bends == flat.bends().length, "every bend is noted once");
    final sheet = DrawingSvgExporter.toSheet([drawing], MechanicalSheetOptions(sheetId: "F1", title: "Flat Pattern",
      number: "F1", format: "A3")).unwrap();
    final printed = exports(sheet);
    final first = drawing.callouts[0].text;
    check(printed.svg.contains(first) && first.contains("° R")
      && (first.contains("UP ") || first.contains("DOWN ")), "bend note in SVG: " + first);
    check(printed.dxf.contains(SheetDxf.toR12Ascii(first)), "bend note in DXF");
  }

  public static function run():Int {
    checks = 0;
    for (sheet in [
      SheetDemoParts.p1(),
      SheetDemoParts.p2(),
      SheetDemoParts.p3(),
      SheetDemoParts.p4(),
      SheetDemoParts.p5()
    ]) {
      final flat = FlatPattern.of(sheet);
      final drawing = SheetDrawing.of(flat);
      compare(drawing, read(Dxf.write(drawing)));
      final svg = Svg.write(drawing);
      for (owner in Drawing2D.layers()) {
        check(svg.contains('id="' + Drawing2D.layerName(owner) + '"'),
          "SVG manufacturing layer");
      }
      check(svg.contains("mm\""), "SVG dimensions in millimetres");
    }
    final curves:Array<DrawingEntity> = [];
    for (sweep in [Math.PI / 3,
      -Math.PI / 3, 4 * Math.PI / 3, -4 * Math.PI / 3, 2 * Math.PI, -2 * Math.PI]) {
      curves.push(Curve(Outline,
        Segment.arc(Vec2(17, -23), 4, 5.8, sweep)));
    }
    final curved = Drawing2D(curves);
    compare(curved, read(Dxf.write(curved)));
    final process = Drawing2D([
      Curve(Process("POCKET"), Segment.line(Vec2(0, 0), Vec2(10, 0))),
      Curve(Process("POCKET"), Segment.arc(Vec2(10, 5), 5, -Math.PI / 2, Math.PI))
    ]);
    compare(process, read(Dxf.write(process)));
    check(process.usedLayers().length == 6, "named layers are deduplicated by name");
    check(Svg.write(process).contains('id="POCKET"'), "named process layer in SVG");
    for (name in [
      "OUTLINE",
      "outline",
      "Etch",
      "TEXT",
      "BEND_UP",
      "BEND_DOWN",
      "1bad",
      "bad:colon",
      "abcdefghijklmnopqrstuvwxyzabcdef"
    ]) {
      var rejected = false;
      try Drawing2D.layerName(Process(name)) catch (_:Exception) rejected = true;
      check(rejected, "invalid process layer rejected: " + name);
    }
    final collision = Drawing2D([
      Label(Process("Pocket"), Vec2(0, 0), 3, "one"),
      Label(Process("POCKET"), Vec2(0, 0), 3, "two")
    ]);
    var rejected = false;
    try collision.usedLayers() catch (_:Exception) rejected = true;
    check(rejected, "process names are case-insensitively unique");
    final annotated = Drawing2D([Label(Text, Vec2(0, 0), 3, "A<&\"'>")]);
    check(Svg.write(annotated).contains("A&lt;&amp;&quot;&apos;&gt;"), "SVG escapes authored text");
    compare(annotated, read(Dxf.write(annotated)));
    final stock = SheetDemoParts.materialA();
    final part = SheetBuilder(SheetMaterial(stock.id,
      stock.thickness,
      {
        kFactors: stock.kFactors,
        process: stock.process,
        mechanical: stock.mechanical,
        defaultRadiusRatio: stock.defaultRadiusRatio,
        minRadiusRatio: stock.minRadiusRatio,
        grainAngle: Math.PI / 4
      }));
    final grained = part.sheet;
    part.wall(WallOutline.rectangle(40, 20).withHole([Segment.arc(Vec2(10, 10),
      2,
      0,
      -2 * Math.PI)]));
    final pattern = FlatPattern.of(grained);
    final drawing = SheetDrawing.of(pattern);
    final decoded = read(Dxf.write(drawing));
    compare(drawing, decoded);
    final boundary:Array<Segment> = [];
    var etches = 0;
    for (entity in decoded.entities()) {
      switch (entity) {
        case Curve(owner, segment):
          if (owner == Outline) boundary.push(segment);
          if (owner == Etch) {
            if (etches == 0) {
              check(segment.start.y == segment.end.y && segment.end.x > segment.start.x,
                "grain arrow follows exported X");
            }
            etches++;
          }
        case _:
          {}
      }
    }
    near(etches, 3, "authored grain arrow uses etch layer");
    final outer = boundary.slice(0, 4);
    final holes = [boundary.slice(4)];
    final restored = WallOutline(outer, holes);
    near(restored.area(), pattern.area(), "decoded outer and hole loops preserve exact material area");
    check(Svg.write(drawing).contains("<circle"), "SVG preserves a circular hole");
    var refused = false;
    try {
      Dxf.write(Drawing2D([Label(Text, Vec2(0, 0), 3, "line\nbreak")]));
    } catch (error:Exception) {
      refused = '$error'.contains("ASCII");
    }
    check(refused, "DXF refuses text that would break its group records");
    savedSections();
    groupedCallouts();
    flatPatternNotes();
    return checks;
  }

  static function main():Void {
    trace("Sheet drawing smoke passed (" + run() + " assertions)");
  }
}
