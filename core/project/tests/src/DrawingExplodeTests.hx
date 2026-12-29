import materia.drawing.Sheet;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import materia.drawing.dxf.DxfReader;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.drawing.AssemblyDrawingMerge;
import materia.project.drawing.AssemblyDrawingMerge.MergeAssemblyItem;
import materia.project.drawing.AssemblyExplodePlanner;
import materia.project.drawing.AssemblyExplodePlanner.AssemblyExplodeOptions;
import materia.project.drawing.AssemblyExplodePlanner.ExplodeMode;
import materia.project.drawing.AssemblyExplodePlanner.ExplodeStep;
import materia.project.drawing.AssemblyExplodePlanner.ExplodeSubject;
import materia.project.drawing.AssemblyExplodePlanner.MateExplodeHint;
import materia.project.drawing.DrawingBalloonLayout;
import materia.project.drawing.DrawingBalloonLayout.BalloonLayoutArea;
import materia.project.drawing.DrawingBalloonLayout.BalloonRect;
import materia.project.drawing.DrawingBalloonLayout.BalloonTarget;
import materia.project.drawing.DrawingProjection;
import materia.project.drawing.DrawingProjection.ProjectedDrawingView;
import materia.project.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.project.drawing.MechanicalDrawingDocument;
import std.bytes.Bytes;

/** Exploded assembly drawings: step documents, the explode planner, trail lines, balloons and BOM masses. */
class DrawingExplodeTests {
  static var assertions = 0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function near(value:Float, expected:Float):Bool return Math.abs(value - expected) < 1e-6;

  public static function run():Int {
    assertions = 0;
    documents();
    planner();
    balloons();
    sheets();
    return assertions;
  }

  static function documents():Void {
    final source = 'drawing "M300" {\n'
      + '  explode_step "Lift Lid" { occurrence = "lid" direction = "Z" distance = 45mm }\n'
      + '  explode_step "Pull bolts" { occurrences = ["bolt_1", "bolt_2"] direction = [1, 0, 1] '
      + 'distance = 2cm step = 2 }\n'
      + '  explode_step "Drop" { occurrence = "base" direction = "-Z" distance = 5mm step = 3 }\n'
      + '}\n';
    final parsed = MechanicalDrawingDocument.parseHxon(source).unwrap();
    final steps = parsed.explodeSteps ?? [];
    check(parsed.explodeMode == ExplodeMode.Steps && steps.length == 3, "explode_step blocks select steps mode");
    check(steps[0].label == "Lift Lid" && steps[0].occurrences[0] == "lid" && near(steps[0].directionZ, 1.0)
      && near(steps[0].distanceMm, 45.0) && steps[0].step == 1,
      "explode_step reads its axis, distance and default step");
    check(steps[1].occurrences.length == 2 && near(steps[1].directionX, 1.0) && near(steps[1].distanceMm, 20.0)
      && steps[1].step == 2, "explode_step reads several occurrences, a vector and a length unit");

    final text = MechanicalDrawingDocument.toHxon(parsed);
    final again = MechanicalDrawingDocument.parseHxon(text).unwrap();
    final round = again.explodeSteps ?? [];
    check(MechanicalDrawingDocument.toHxon(again) == text && round.length == 3 && near(round[2].directionZ, -1.0)
      && round[1].occurrences[1] == "bolt_2" && again.explodeMode == ExplodeMode.Steps,
      "explode_step blocks round-trip losslessly");

    final mated = MechanicalDrawingDocument.parseHxon('drawing "M" { explode = 0.5 explode_mode = "mate_axis" }')
      .unwrap();
    final matedText = MechanicalDrawingDocument.toHxon(mated);
    check(mated.explodeMode == ExplodeMode.MateAxis && matedText.contains('explode_mode = "mate_axis"')
      && MechanicalDrawingDocument.parseHxon(matedText).unwrap().explodeMode == ExplodeMode.MateAxis,
      "explode_mode round-trips");
    check(MechanicalDrawingDocument.parseHxon('drawing "M" { explode = 0.5 }').unwrap().explodeMode
      == ExplodeMode.Radial, "explode without steps is radial");
    check(MechanicalDrawingDocument.parseHxon('drawing "M" { explode_mode = "sideways" }').isErr()
      && MechanicalDrawingDocument.parseHxon('drawing "M" { explode_step "x" { direction = "Z" distance = 1mm } }')
      .isErr()
      && MechanicalDrawingDocument.parseHxon('drawing "M" { explode_step "x" { occurrence = "a" direction = "W" distance = 1mm } }')
      .isErr(),
      "bad explode modes, targets and directions are rejected");
  }

  static function subject(id:String, x:Float, z:Float):ExplodeSubject {
    return ExplodeSubject(id, id, "1", AssemblyFrames.withTranslation(AssemblyFrames.identity(), x, 0.0, z), x, 0.0,
      z + 5.0, x, 0.0, z, x, 0.0, z + 10.0);
  }

  static function planner():Void {
    final stack = [subject("base", 0.0, 0.0), subject("lid", 0.0, 10.0), subject("bolt", 0.0, 20.0)];

    final stepped = AssemblyExplodePlanner.plan(stack, AssemblyExplodeOptions(ExplodeMode.Steps, 0.0, [
      ExplodeStep("side", ["bolt"], 2.0, 0.0, 0.0, 7.0, 2),
      ExplodeStep("lift", ["lid", "bolt"], 0.0, 0.0, 1.0, 30.0, 1),
      ExplodeStep("lost", ["nothing"], 0.0, 0.0, 1.0, 1.0, 3)
    ]));
    check(near(stepped.frames[0].z, 0.0) && near(stepped.frames[1].z, 40.0) && near(stepped.frames[2].z, 50.0)
      && near(stepped.frames[2].x, 7.0), "steps accumulate displacements");
    final bolt = stepped.trails.filter(t -> t.occurrenceId == "bolt");
    check(stepped.trails.length == 3 && bolt.length == 2 && near(bolt[0].fromZ, 25.0) && near(bolt[0].toZ, 55.0)
      && near(bolt[1].fromZ, 55.0) && near(bolt[1].fromX, 0.0) && near(bolt[1].toX, 7.0),
      "a part moved twice leaves a two-segment trail in step order");
    check(stepped.unmatched.length == 1 && stepped.unmatched[0] == "nothing", "unknown step targets are reported");

    final loose = stack.copy();
    loose.push(subject("loose", 30.0, 0.0));
    final mated = AssemblyExplodePlanner.plan(loose, AssemblyExplodeOptions(ExplodeMode.MateAxis, 0.5, [], [
      MateExplodeHint("lid", "base", 0.0, 0.0, -1.0, 1),
      MateExplodeHint("bolt", "lid", 0.0, 0.0, 1.0, 2)
    ]));
    final gap = 0.5 * Math.sqrt(30.0 * 30.0 + 30.0 * 30.0);
    check(near(mated.offsets[0][2], 0.0) && near(mated.offsets[1][2], gap) && near(mated.offsets[2][2], 2.0 * gap)
      && near(mated.offsets[2][0], 0.0), "mated parts slide off their parents along the axis, away from them");
    check(Math.abs(mated.offsets[3][0]) > 1.0 && mated.trails.length == 3
      && near(mated.trails[0].fromZ, 15.0) && near(mated.trails[0].toZ, 15.0 + gap),
      "unmated parts separate radially and every moved part has a trail");

    final pair = [subject("a", 0.0, 0.0), subject("b", 100.0, 0.0)];
    final radial = AssemblyExplodePlanner.plan(pair, AssemblyExplodeOptions(factor: 0.5));
    check(near(radial.frames[0].x, -23.75) && near(radial.frames[1].x, 123.75) && radial.trails.length == 2
      && near(radial.trails[1].fromX, 100.0) && near(radial.trails[1].toX, 123.75),
      "radial explode keeps its displacements and records trails");
    final assembled = AssemblyExplodePlanner.plan(pair, AssemblyExplodeOptions());
    check(assembled.trails.length == 0 && near(assembled.frames[1].x, 100.0), "no explode leaves parts in place");
  }

  static function balloons():Void {
    final targets = [for (i in 0...40) BalloonTarget('${i + 1}', 150.0 + (i % 5), 100.0 + (i % 3))];
    final geometry = BalloonRect(120.0, 80.0, 180.0, 120.0);
    final obstacle = BalloonRect(200.0, 20.0, 290.0, 90.0);
    final placed = DrawingBalloonLayout.layout(targets,
      BalloonLayoutArea(geometry, BalloonRect(10.0, 10.0, 290.0, 200.0), [obstacle]));
    check(placed.length == targets.length, "every balloon finds a seat on a crowded view");
    final r = DrawingBalloonLayout.DEFAULT_RADIUS_MM;
    for (i in 0...placed.length) {
      final b = placed[i];
      check(b.x + r <= geometry.minX || b.x - r >= geometry.maxX || b.y + r <= geometry.minY
        || b.y - r >= geometry.maxY, "balloons stay off the geometry");
      check(b.x + r <= obstacle.minX || b.x - r >= obstacle.maxX || b.y + r <= obstacle.minY
        || b.y - r >= obstacle.maxY, "balloons stay off obstacles");
      for (j in 0...i) {
        final other = placed[j];
        check(Math.sqrt((b.x - other.x) * (b.x - other.x) + (b.y - other.y) * (b.y - other.y)) >= 2.4 * r - 1e-6,
          "balloons keep their minimum spacing");
      }
    }
  }

  /** A 20 mm cube with its twelve edges. */
  static function block(id:String):SceneArtifactPart {
    final points = [
      for (z in [0.0, 20.0]) for (y in [0.0, 20.0]) for (x in [0.0, 20.0]) [x, y, z]
    ];
    final vertices = Bytes.alloc(points.length * 24);
    for (i in 0...points.length) {
      for (axis in 0...3) vertices.setDouble(i * 24 + axis * 8, points[i][axis]);
    }
    final triangles = [
      0, 2, 1, 1, 2, 3, 4, 5, 6, 5, 7, 6, 0, 1, 4, 1, 5, 4, 2, 6, 3, 3, 6, 7, 0, 4, 2, 2, 4, 6, 1, 3, 5, 3, 7, 5
    ];
    final indices = Bytes.alloc(triangles.length * 4);
    for (i in 0...triangles.length) indices.setInt32(i * 4, triangles[i]);
    final pairs = [0, 1, 1, 3, 3, 2, 2, 0, 4, 5, 5, 7, 7, 6, 6, 4, 0, 4, 1, 5, 2, 6, 3, 7];
    final edges = Bytes.alloc(12 * 48);
    for (end in 0...pairs.length) {
      final point = points[pairs[end]];
      for (axis in 0...3) edges.setDouble(end * 24 + axis * 8, point[axis]);
    }
    return {
      id: id,
      name: id,
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: points.length,
      indexCount: triangles.length,
      vertices: vertices,
      normals: Bytes.alloc(points.length * 24),
      indices: indices,
      edgeSegments: edges,
      edgeIds: Bytes.alloc(12 * 4),
      faceRanges: []
    };
  }

  static function item(id:String, z:Float):MergeAssemblyItem {
    return {
      part: block(id),
      frame: AssemblyFrames.withTranslation(AssemblyFrames.identity(), 0.0, 0.0, z),
      componentId: id,
      label: id
    };
  }

  static function checkBalloons(sheet:Sheet, count:Int, context:String):Void {
    final centres:Array<Array<Float>> = [];
    var radius = 0.0;
    for (index in 0...sheet.marks.length) {
      if (sheet.markStyles.get(index)?.styleName != "balloon") continue;
      if (sheet.marks[index] is Circle(x, y, r, _, _)) {
        centres.push([x, y]);
        radius = r;
      }
    }
    check(centres.length == count, '$context places $count balloons (got ${centres.length})');
    for (i in 0...centres.length) {
      for (j in 0...i) {
        final dx = centres[i][0] - centres[j][0];
        final dy = centres[i][1] - centres[j][1];
        check(Math.sqrt(dx * dx + dy * dy) >= 2.2 * radius, '$context balloons do not overlap');
      }
    }
  }

  static function trailEntities(dxf:String):Int {
    return dxf.split("0\nLINE\n8\nEXPLODE_TRAILS\n").length - 1;
  }

  static function hasDimensions(svg:String):Bool return svg.contains('data-style="dimension"');

  static function sheets():Void {
    final state = MechanicalDrawingDocument.parseHxon('drawing "M301" {\n'
      + '  auto_balloons = true\n'
      + '  explode_step "Lift" { occurrences = ["lid", "cap"] direction = "Z" distance = 30mm }\n'
      + '  explode_step "Cap" { occurrence = "cap" direction = "Z" distance = 30mm step = 2 }\n'
      + '}\n').unwrap();
    final items = [item("base", 0.0), item("lid", 20.0), item("cap", 40.0)];
    final merged = AssemblyDrawingMerge.mergeSceneParts("Stack", items, state.explodeFactor,
      MechanicalDrawingDocument.explodeOptions(state), ["base", "lid", "cap"]);
    check(merged.explosionTrails.length == 3, "merging applies explode steps and keeps their trails");

    final specs = MechanicalDrawingDocument.viewSpecs(state, merged.center, 0.001);
    final views:Array<ProjectedDrawingView> = [
      for (spec in specs) DrawingProjection.project(merged.artifact, 0.001, spec)
    ];
    AssemblyDrawingMerge.attachComponentAnchors(views, specs, 0.001, merged.occurrenceAnchors);
    AssemblyDrawingMerge.attachExplosionTrails(views, specs, 0.001, merged.explosionTrails);
    final front = views.find(v -> v.viewId == "Front");
    final top = views.find(v -> v.viewId == "Top");
    final frontTrails = front?.explosionTrails ?? [];
    check(frontTrails.length == 3 && near(frontTrails[0].x1, 10.0) && near(frontTrails[0].y1, 30.0)
      && near(frontTrails[0].y2, 60.0), "trails project through the view camera");
    check((top?.explosionTrails ?? []).length == 0, "trails seen end-on are dropped");

    final rows = [
      DrawingBomRow("1", "base", "Base", "1", "Steel", "0.0628"),
      DrawingBomRow("2", "lid", "Lid", "1", "Steel", "0.0216"),
      DrawingBomRow("3", "cap", "Cap", "1", "Steel", "")
    ];
    final sheet = MechanicalDrawingDocument.composeSheetWithFallback(state, views, merged.center, "Stack", rows)
      .unwrap().sheet;
    checkBalloons(sheet, 3, "the drawing document sheet");

    final svg = SheetSvg.render(sheet).unwrap();
    check(svg.contains('data-style="explode-trail"') && svg.contains('stroke-dasharray="6 1.5 1.5 1.5"')
      && svg.contains("#5a6577"), "SVG draws the trails as phantom lines");
    check(svg.contains("MASS (kg)") && svg.contains("0.0628") && svg.contains('text-anchor="end"'),
      "SVG parts list has a right-aligned mass column");

    final dxf = SheetDxf.render(sheet).unwrap();
    check(trailEntities(dxf) >= 3 && dxf.contains("PHANTOM") && dxf.contains("MASS (kg)"),
      "DXF keeps trails on EXPLODE_TRAILS and writes the mass column");
    final read = DxfReader.tryRead(dxf).unwrap();
    check(read.warnings.length == 0, 'DXF reads back without warnings (${read.warnings.join("; ")})');

    final pdf = SheetPdf.render([sheet], "Stack").unwrap();
    check(pdf.length > 0, "PDF renders the exploded sheet");

    final auto = AssemblyDrawingMerge.composeAutoSheet(merged.artifact, 0.001, merged.center, "Stack",
      merged.bomRows, {explosionTrails: merged.explosionTrails, occurrenceAnchors: merged.occurrenceAnchors})
      .unwrap();
    checkBalloons(auto.sheet, 3, "the auto sheet");
    check(trailEntities(SheetDxf.render(auto.sheet).unwrap()) > 0, "the auto sheet draws trails");
    check(!SheetSvg.render(auto.sheet).unwrap().contains("MASS (kg)"), "no masses means no mass column");

    final assembled = AssemblyDrawingMerge.mergeSceneParts("Stack", items);
    final assembledAuto = AssemblyDrawingMerge.composeAutoSheet(assembled.artifact, 0.001, assembled.center, "Stack",
      assembled.bomRows, {occurrenceAnchors: assembled.occurrenceAnchors}).unwrap();
    check(hasDimensions(SheetSvg.render(assembledAuto.sheet).unwrap()), "an assembled view keeps overall dimensions");
    check(!hasDimensions(SheetSvg.render(auto.sheet).unwrap()) && !hasDimensions(svg),
      "exploded views omit the overall dimensions of the spread-out parts");
  }
}
