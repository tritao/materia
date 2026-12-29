import materia.cad.modeling.Location;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.BendSeam;
import materia.cad.sheetmetal.OutlineBoolean;
import materia.cad.sheetmetal.OutlineGeometry;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.SheetState;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.drawing.dxf.Segment;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Native-free graph, exact curves and folding invariants for SM1. */
class SheetCoreSmoke {
  static var checks:Int = 0;
  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-9):Void {
    checks++;
    if (!Math.isFinite(actual)
      || Math.abs(actual - expected) > tolerance) {
      throw message + ": expected " + expected + ", got " + actual;
    }
  }
  static function vector(actual:Vector, expected:Vector, message:String):Void {
    near(actual.x, expected.x, message + " x");
    near(actual.y, expected.y, message + " y");
    near(actual.z, expected.z, message + " z");
  }
  static function frame(actual:Location, expected:Location, message:String):Void {
    vector(actual.plane.origin, expected.plane.origin, message + " origin");
    vector(actual.plane.xDirection, expected.plane.xDirection, message + " x direction");
    vector(actual.plane.normal, expected.plane.normal, message + " normal");
  }
  static function failure(code:String, action:() -> Void):Void {
    checks++;
    try {
      action();
    } catch (error:Exception) {
      if ((error is SheetDiagnosis)) {
        final diagnosis = error as? SheetDiagnosis;
        if (diagnosis == null) throw "unexpected error type";
        if (diagnosis.code == code) return;
      }
      throw "Expected " + code + ", got " + '$error';
    }
    throw "Expected " + code;
  }
  public static function run():Int {
    outlines();
    final parts = [
      SheetDemoParts.p1(),
      SheetDemoParts.p2(),
      SheetDemoParts.p3(),
      SheetDemoParts.p4(),
      SheetDemoParts.p5()
    ];
    final widths = [60.0, 60.0, 60.0, 97.0, 150.0];
    final lengths = [100.0, 120.0, 120.0, 120.0, 100.0];
    final heights = [40.0, 40.0, 78.5, 40.0, 25.0];
    for (i in 0...parts.length) {
      final sheet = parts[i];
      final folded = sheet.evaluate(sheet.folded());
      final bounds = folded.bounds();
      near(bounds.maxX - bounds.minX, widths[i], "P" + (i + 1) + " width");
      near(bounds.maxY - bounds.minY, lengths[i], "P" + (i + 1) + " length");
      near(bounds.maxZ - bounds.minZ, heights[i], "P" + (i + 1) + " height");
      invariants(sheet);
    }
    materialSeams();
    closure();
    diagnoses();
    return checks;
  }
  static function outlines():Void {
    final circle = Segment.arc(Vec2(4, 5), 3, 0, 2 * Math.PI);
    final region = WallOutline([circle]);
    near(region.area(), 9 * Math.PI, "full-circle exact area");
    near(circle.length(), 6 * Math.PI, "full-circle exact length");
    near(circle.point(0.25).y, 8, "arc point");
    final hole = [Segment.arc(Vec2(4, 5), 1, 0, -2 * Math.PI)];
    final cut = region.withHole(hole);
    near(cut.area(), 8 * Math.PI, "hole exact area");
    near(OutlineGeometry.contains(hole, Vec2(4, 5)) ? 1 : 0, 1, "clockwise full-circle winding at seam height");
    failure("sheet.invalid-outline", () -> {
      region.withHole([Segment.arc(Vec2(20, 5), 1, 0, -2 * Math.PI)]);
    });
    failure("sheet.invalid-outline", () -> {
      region.withHole([Segment.arc(Vec2(6.5, 5), 1, 0, -2 * Math.PI)]);
    });
    failure("sheet.invalid-outline", () -> {
      cut.withHole([Segment.arc(Vec2(4.5, 5), 1, 0, -2 * Math.PI)]);
    });
    failure("sheet.invalid-outline", () -> {
      cut.withHole([Segment.arc(Vec2(4, 5), 0.5, 0, -2 * Math.PI)]);
    });
    final tangent = Segment.line(Vec2(-1, 49.7), Vec2(3, 49.7));
    final smallCircle = Segment.arc(Vec2(1, 50), 0.3, 0, 2 * Math.PI);
    final contacts = OutlineGeometry.intersections(tangent, smallCircle);
    near(contacts.length, 1, "translated small circle has one tangent contact");
    near(contacts[0].x, 1, "tangent projection retains exact centre coordinate");
    final straight = WallOutline.rectangle(10, 10);
    final straightCut = straight.withHole([Segment.arc(Vec2(5, 5), 2, 0, -2 * Math.PI)]);
    near(straightCut.area(), 100 - 4 * Math.PI, "line/arc region");
    failure("sheet.invalid-outline", () -> {
      straight.withHole([Segment.arc(Vec2(9, 5), 2, 0, -2 * Math.PI)]);
    });
    // Positive area alone does not prove a simple boundary.
    failure("sheet.invalid-outline", () -> {
      WallOutline.polygon([
        Vec2(0, 0),
        Vec2(10, 0),
        Vec2(0, 8),
        Vec2(10, 10),
        Vec2(0, 10)
      ]);
    });
    final loops = cut.loops();
    loops[0].pop();
    near(cut.loops()[0].length, 1, "outline owns loop arrays");
    final curvedPart = SheetBuilder(SheetDemoParts.materialA());
    final curved = curvedPart.sheet;
    final w = curvedPart.wall(cut);
    final bb = curved.evaluate(curved.flat()).bounds();
    near(bb.minX, 1, "arc bounds min x");
    near(bb.maxY, 8, "arc bounds max y");
    near(bb.minZ, -1.5, "side B is negative Z");
    final snapshot = curved.evaluate(curved.flat());
    curved.updateWall(w.id, WallOutline.rectangle(1, 1));
    near(snapshot.bounds().maxY, 8, "evaluation keeps an immutable geometry snapshot");
    failure("sheet.invalid-outline", () -> {
      WallOutline.polygon([Vec2(0, 0), Vec2(0, 1), Vec2(1, 0)]);
    });
    failure("sheet.invalid-outline", () -> {
      WallOutline([Segment.line(Vec2(0, 0), Vec2(1, 0))]);
    });
  }
  static function invariants(sheet:Sheet):Void {
    final flat = sheet.evaluate(sheet.flat());
    for (w in sheet.walls()) {
      near(flat.wall(w.id).plane.origin.z, 0, "flat walls share side-A plane");
      vector(flat.wall(w.id).plane.normal, Vector.Z(), "flat wall normal");
    }
    for (fraction in [0.0, 1e-10, 0.25, 0.5, 1.0]) {
      final state = SheetState();
      for (b in sheet.bends()) state.set(b.id, b.angle * fraction);
      final evaluated = sheet.evaluate(state);
      for (b in sheet.bends()) {
        final zone = evaluated.bend(b.id);
        near(zone.allowance, sheet.bendAllowance(b), "fixed neutral length");
        if (fraction > 0) {
          final q = zone.curvedNeutralRadius();
          near(q * Math.abs(zone.angle), sheet.bendAllowance(b), "neutral arc length");
          if (fraction == 1) {
            final r = zone.curvedInnerRadius();
            near(r, b.radius, "target inner radius");
          }
          if (fraction >= 0.25) {
            final offset = sheet.bendAllowance(b) / Math.abs(b.angle) - b.radius;
            final depth = b.angle > 0 ? offset : sheet.thickness() - offset;
            final axis = zone.axis();
            final start = zone.point(0, 0, depth).subtract(axis);
            final end = zone.point(1, 0, depth).subtract(axis);
            final measuredAngle = Math.abs(Math.atan2(start.cross(end).dot(zone.frame.plane.yDirection),
              start.dot(end)));
            near(measuredAngle * start.length(), sheet.bendAllowance(b), "neutral length measured from strip geometry");
            near(end.length(), start.length(), "neutral radius is constant along strip");
          }
        }
        // Far strip surface meets the child's attachment at both endpoints, with no hidden gap.
        final childEdge = b.edgeB.span;
        final child = evaluated.wall(b.wallB);
        vector(zone.point(1),
          child.plane.toWorld(Vector(childEdge.end.x, childEdge.end.y, 0)),
          "child far edge end");
        vector(zone.point(1, zone.width),
          child.plane.toWorld(Vector(childEdge.start.x, childEdge.start.y, 0)),
          "child far edge start");
        vector(zone.point(1, 0, sheet.thickness()),
          child.plane.toWorld(Vector(childEdge.end.x, childEdge.end.y, -sheet.thickness())),
          "child side B tangent");
      }
      // Re-rooting traverses inverse bend transforms. Only the world placement changes.
      final last = sheet.walls()[sheet.walls().length - 1].id;
      final reversed = sheet.evaluate(state, last);
      final rebase = evaluated.wall(last).inverse();
      for (w in sheet.walls()) frame(reversed.wall(w.id), rebase.compose(evaluated.wall(w.id)), "reverse-root frame");
    }
    final folded = sheet.evaluate(sheet.folded());
    final unfolded = sheet.evaluate(sheet.flat());
    for (w in sheet.walls()) frame(unfolded.wall(w.id), flat.wall(w.id), "fold-unfold return");
    final b = sheet.bends()[0];
    final oldId = b.id;
    final edit = sheet.updateBend(b.id, b.angle * 0.75, b.radius * 1.2);
    near(edit.id, oldId, "bend id survives angle and radius edits");
    sheet.evaluate(sheet.folded());
    sheet.updateBend(b.id, b.angle, b.radius);
    final again = sheet.evaluate(sheet.folded());
    for (w in sheet.walls()) frame(again.wall(w.id), folded.wall(w.id), "restored edit frame");
  }
  static function materialSeams():Void {
    final sheet = SheetDemoParts.p1();
    final bend = sheet.bends()[0];
    final allowance = sheet.bendAllowance(bend);
    final hole = WallOutline([Segment.arc(Vec2(allowance / 2, 50), allowance / 4, 0, 2 * Math.PI)]);
    final cut = sheet.cutBend(bend.id, hole, "interior-hole");
    near(cut.materialRegions(allowance)[0].area(),
      allowance * 100 - Math.PI * allowance * allowance / 16,
      "developed circular bend hole area");
    final evaluated = sheet.evaluate(sheet.folded());
    near(evaluated.bend(bend.id).allowance, allowance, "cut keeps neutral length");
    near(cut.cutTools().length, 1, "bend keeps its cut");
    final split = SheetDemoParts.p1();
    final original = split.bends()[0];
    final slot = WallOutline.polygon([
      Vec2(-1, 40),
      Vec2(allowance + 1, 40),
      Vec2(allowance + 1, 60),
      Vec2(-1, 60)
    ]);
    final trimmed = split.cutBend(original.id, slot, "cross-slot");
    final regions = trimmed.materialRegions(allowance);
    near(regions.length, 2, "bend material may have connected patches joined by walls");
    near(regions[0].area() + regions[1].area(), allowance * 80, "split strip exact area");
    failure("sheet.cut-seam-mismatch", () -> {
      split.evaluate(split.flat());
    });
    for (wallId in [original.wallA, original.wallB]) {
      final wall = split.wall(wallId);
      final span = wallId == original.wallA ? original.edgeA.span : original.edgeB.span;
      final x = span.start.x;
      final tool = WallOutline.polygon([
        Vec2(x - 1, 40),
        Vec2(x + 1, 40),
        Vec2(x + 1, 60),
        Vec2(x - 1, 60)
      ]);
      final outline = OutlineBoolean.subtract(wall.outline, tool, "cross-slot");
      split.updateWallMaterial(wallId, outline);
      near(BendSeam.intervals(outline, span, true).length, 2, "interrupted nominal seam intervals");
    }
    final flat = split.evaluate(split.flat());
    near(split.bend(original.id).edgeA.span.length(), 100, "material cut retains bend datum");
    frame(flat.wall(original.wallB),
      SheetDemoParts.p1().evaluate(SheetDemoParts.p1().flat()).wall(original.wallB),
      "material cuts keep child transform");
    final copy = split.copy();
    copy.cutBend(original.id, WallOutline.rectangle(allowance, 100), "remove-strip");
    failure("sheet.cut-seam-disconnected", () -> {
      copy.evaluate(copy.flat());
    });
    near(split.bend(original.id).cutTools().length, 1, "copy isolates bend edits");
  }
  static function closure():Void {
    final sheetPart = SheetBuilder(SheetDemoParts.materialA());
    final sheet = sheetPart.sheet;
    final walls = [for (_ in 0...4) sheetPart.wall(WallOutline.rectangle(10, 3))];
    final bends = [for (i in 0...4) sheetPart.bend(walls[i].id,
      WallEdge(1),
      walls[(i + 1) % 4].id,
      WallEdge(3),
      Math.PI / 2,
      1)];
    sheet.evaluate(sheet.folded());
    final changed = sheet.updateWall(walls[1].id, WallOutline.rectangle(11, 3));
    near(changed.id, walls[1].id, "wall identity survives outline edit");
    failure("sheet.closure-gap", () -> {
      sheet.evaluate(sheet.folded());
    });
    sheet.updateWall(walls[1].id, walls[1].outline);
    sheet.rip(bends[3].id);
    final flat = sheet.evaluate(sheet.flat());
    near(flat.bend(bends[3].id).allowance, sheet.bendAllowance(bends[3]), "rip retains the bend strip's material");
    for (w in sheet.walls()) near(flat.wall(w.id).plane.origin.z, 0, "ripped ring unfolds");
    failure("sheet.already-ripped", () -> {
      sheet.rip(bends[3].id);
    });
    sheet.rip(bends[1].id);
    failure("sheet.disconnected", () -> {
      sheet.evaluate(sheet.flat());
    });
  }
  static function diagnoses():Void {
    final sheet = SheetDemoParts.p1();
    sheet.addWall(3, WallOutline.rectangle(5, 5));
    failure("sheet.duplicate-wall-identity", () -> {
      sheet.addWall(3, WallOutline.rectangle(5, 5));
    });
    failure("sheet.disconnected", () -> {
      sheet.evaluate(sheet.flat());
    });
    failure("sheet.duplicate-bend-identity", () -> {
      sheet.addBend(1, 1, WallEdge(0), 3, WallEdge(3), 1, 1);
    });
    failure("sheet.bend-edge-mismatch", () -> {
      sheet.addBend(2, 1, WallEdge(0), 3, WallEdge(3), 1, 1);
    });
    final part = SheetDemoParts.p1();
    failure("sheet.bend-edge-in-use", () -> {
      part.addBend(2, 1, WallEdge(1), 2, WallEdge(3), 1, 1);
    });
    failure("sheet.invalid-state", () -> {
      part.evaluate(SheetState());
    });
    failure("sheet.angle-full-turn", () -> {
      part.evaluate(part.flat().set(1, -2 * Math.PI));
    });
    failure("sheet.missing-bend", () -> {
      part.evaluate(part.flat().set(999, 0));
    });
    final previous = part.wall(2);
    failure("sheet.bend-edge-mismatch", () -> {
      part.updateWall(2, WallOutline.rectangle(10, 99));
    });
    near(part.wall(2).outline.area(), previous.outline.area(), "failed edit keeps graph");
    final hole = [Segment.arc(Vec2(10, 10), 2, 0, -2 * Math.PI)];
    final cut = part.cutHole(1, hole);
    near(cut.outline.area(), 5750 - 4 * Math.PI, "wall cut is graph data");
    near(cut.id, 1, "hole cut preserves wall identity");
    final absentPart = SheetBuilder(SheetMaterial("unknown", 1));
    final absent = absentPart.sheet;
    absentPart.wall(WallOutline.rectangle(2, 2));
    failure("sheet.no-k-table", () -> {
      absent.evaluate(absent.flat());
    });
    final circularPart = SheetBuilder(SheetDemoParts.materialA());
    final round = circularPart.wall(WallOutline([Segment.arc(Vec2(0, 0), 3, 0, 2 * Math.PI)]));
    final other = circularPart.wall(WallOutline.rectangle(4, 3));
    failure("sheet.bend-edge-mismatch", () -> {
      circularPart.bend(round.id, WallEdge(0), other.id, WallEdge(3), 1, 1);
    });
  }
}
