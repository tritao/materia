import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.RecomputeError;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sheetmetal.BendRadialCuts;
import materia.cad.sheetmetal.HemSpec;
import materia.cad.sheetmetal.HemType;
import materia.drawing.dxf.Segment;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetCutFeature;
import materia.cad.sheetmetal.SheetCutGeometry;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeFlangeFeature;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetHem;
import materia.cad.sheetmetal.SheetHemFeature;
import materia.cad.sheetmetal.SheetSide;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sheetmetal.SheetState;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Developed cuts cross walls and bends with exact curves, conserved axes and named native faces. */
class SheetBendCutSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) <= 1e-5,
      label + ": expected " + expected + ", got " + actual);
  }
  static function names(shape:Shape):String {
    final names = shape.elementNames(CadKit.ShapeKind.Face).copy();
    std.Comparison.sort(names);
    for (i in 0...names.length) {
      check(names[i] != "" && (i == 0 || names[i] != names[i - 1]),
        "trimmed faces have unique identities");
    }
    return names.join("|");
  }
  static function partitionAndConnectivity():Void {
    final source = SheetDemoParts.p1();
    final bend = source.bends()[0];
    final allowance = source.bendAllowance(bend);
    final center = Vec2(allowance / 2, 50);
    final ring = WallOutline([Segment.arc(center, 0.6, 0, 2 * Math.PI)],
      [[Segment.arc(center, 0.2, 0, -2 * Math.PI)]],
      [["outer"], ["inner"]]);
    final cut = source.cutBend(bend.id, ring, "ring");
    var area = 0.0;
    for (region in BendRadialCuts.regions(cut, allowance)) {
      check(region.loops().length == 1, "radial partition removes sector holes");
      area += region.area();
    }
    near(area, Math.PI * (0.36 - 0.04), "radial partition preserves exact annular area");
    var refused = false;
    try {
      source.evaluate(source.flat());
    } catch (error:Exception) {
      final diagnosis = error as? SheetDiagnosis;
      if (diagnosis != null) refused = diagnosis.code == "sheet.cut-isolated-bend-patch";
    }
    check(refused, "material islands cannot masquerade as attached bend patches");
    final divided = SheetDemoParts.p1();
    final divider = WallOutline.polygon([
      Vec2(allowance / 2 - 0.1, -1),
      Vec2(allowance / 2 + 0.1, -1),
      Vec2(allowance / 2 + 0.1, 101),
      Vec2(allowance / 2 - 0.1, 101)
    ]);
    divided.cutBend(bend.id, divider, "divide");
    var detached = false;
    try {
      divided.evaluate(divided.flat());
    } catch (error:Exception) {
      final diagnosis = error as? SheetDiagnosis;
      if (diagnosis != null) detached = diagnosis.code == "sheet.cut-bend-disconnected";
    }
    check(detached, "an active bend requires a surviving material bridge");
  }

  static function closedHems():Void {
    for (side in [SheetSide.A, SheetSide.B]) {
      final sourcePart = SheetBuilder(SheetDemoParts.materialA());
      final source = sourcePart.sheet;
      final base = sourcePart.wall(WallOutline.rectangle(30, 100));
      final hem = SheetHem.add(source,
        {wall: base.id, edge: WallEdge(1), wallId: sourcePart.nextWall(), bendId: sourcePart.nextBend()},
        HemType.Closed, 10, 0, side);
      final bend = hem.bends()[0];
      final allowance = hem.bendAllowance(bend);
      for (radius in [0.3, 2.0]) {
        final tool = WallOutline([Segment.arc(Vec2(30 + allowance / 2, 50), radius, 0, 2 * Math.PI)],
          [],
          [["closed-hole"]]);
        final cut = SheetCutGeometry.apply(hem, base.id, tool, "closed-hole");
        for (fraction in [0.0, 0.5, 1.0]) {
          final state = SheetState().set(bend.id, bend.angle * fraction);
          final evaluated = cut.evaluate(state);
          final solid = SheetSolid.build(cut, state);
          check(CadKit.shapeValidChecked(solid.borrowHandle()) != 0,
            "cut closed hem is valid without an artificial gap");
          near(solid.subshapeCount(CadKit.ShapeKind.Solid), 1, "cut closed hem remains one solid");
          var area = 0.0;
          for (region in cut.bend(bend.id).materialRegions(allowance)) area += region.area();
          var walls = 0.0;
          for (wall in cut.walls()) walls += wall.outline.area();
          final zone = evaluated.bend(bend.id);
          final factor = fraction
            == 0 ? 1 : Math.abs(zone.angle) * (zone.curvedInnerRadius() + cut.thickness() / 2) / allowance;
          near(solid.volume(1e-10), walls * cut.thickness() + area * cut.thickness() * factor, "closed hem cut volume");
          names(solid);
          solid.close();
        }
      }
    }
  }

  static function otherHems():Void {
    for (type in [HemType.Open, HemType.Teardrop]) {
      for (side in [SheetSide.A, SheetSide.B]) {
        final sourcePart = SheetBuilder(SheetDemoParts.materialA());
        final source = sourcePart.sheet;
        final base = sourcePart.wall(WallOutline.rectangle(30, 100));
        final radius:Null<Float> = type == HemType.Open ? null : 1.0;
        final hem = SheetHem.add(source,
          {wall: base.id, edge: WallEdge(1), wallId: sourcePart.nextWall(), bendId: sourcePart.nextBend()}, type, 10,
          type == HemType.Open ? 1 : 0.4, side, radius);
        final bend = hem.bends()[0];
        final allowance = hem.bendAllowance(bend);
        final tool = WallOutline([Segment.arc(Vec2(30 + allowance / 2,
          50), 0.3, 0, 2 * Math.PI)], [], [["hole"]]);
        final cut = SheetCutGeometry.apply(hem, base.id, tool, "return-hole");
        var identity = "";
        for (fraction in [0.0, 0.5, 1.0]) {
          final state = SheetState().set(bend.id, bend.angle * fraction);
          final zone = cut.evaluate(state).bend(bend.id);
          final solid = SheetSolid.build(cut, state);
          check(CadKit.shapeValidChecked(solid.borrowHandle()) != 0, "cut open/teardrop return is valid");
          final factor = fraction
            == 0 ? 1 : Math.abs(zone.angle) * (zone.curvedInnerRadius() + cut.thickness() / 2) / allowance;
          near(solid.volume(1e-10),
            (4000 + (allowance * 100 - Math.PI * 0.09) * factor) * cut.thickness(),
            "cut open/teardrop volume");
          final current = names(solid);
          if (fraction == 0) identity = current;
          else check(current == identity, "cut open/teardrop identities survive folding");
          solid.close();
        }
      }
    }
  }

  static function baseFeature(document:Document):SheetBaseFeature {
    final sketch = ConstrainedSketch();
    final points = [[0.0, 0.0], [20.0, 0.0], [20.0, 100.0], [0.0, 100.0]];
    for (i in 0...4) {
      sketch.addPoint(SketchPoint("p" + i, points[i][0], points[i][1]));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      sketch.addEntity(SketchEntity.line("edge" + i, "p" + i, "p" + ((i + 1) % 4)));
    }
    final profile = document.add(ConstrainedSketchFeature(sketch));
    final base = document.add(SheetBaseFeature(profile, SheetDemoParts.materialA()));
    document.recompute();
    return base;
  }
  static function attachment(base:SheetBaseFeature):SheetEdgeReference {
    var selected:Null<Shape> = null;
    final baseShape = SheetMetalSmoke.shapeOf(base);
    for (i in 0...baseShape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = baseShape.subshape(CadKit.ShapeKind.Face, i);
      if (face.surfaceKind() == CadKit.SurfaceKind.Plane
        && Vector.fromNative(face.faceNormal()).x > 0.999) {
        selected = face;
      }
      else {
        face.close();
      }
    }
    if (selected == null) throw "missing flange attachment";
    final edge = SheetEdgeReference.fromFace(base.sheet(), selected);
    selected.close();
    return edge;
  }

  static function documentHemCuts():Void {
    final document = Document();
    final base = baseFeature(document);
    final selected = attachment(base);
    final hem = document.add(SheetHemFeature(base, [selected], HemSpec.Closed, 10));
    document.recompute();
    final graph = hem.sheet();
    final bend = graph.bends()[0];
    final allowance = graph.bendAllowance(bend);
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("center", 20 + allowance / 2, 50));
    sketch.addConstraint(SketchConstraint.fixed("fixed", "center"));
    sketch.addEntity(SketchEntity.circle("hole", "center", 0.3));
    sketch.addConstraint(SketchConstraint.radius("radius", "hole", 0.3));
    final profile = document.add(ConstrainedSketchFeature(sketch));
    final cut = document.add(SheetCutFeature(hem, profile, 1));
    document.setOutput(cut);
    document.recompute();
    final originalNames = names(SheetMetalSmoke.shapeOf(cut));
    final originalVolume = SheetMetalSmoke.shapeOf(cut).volume(1e-10);
    final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
    final restored = loaded.featureById(cut.id.toInt()) as? SheetCutFeature;
    if (restored == null) throw "unexpected saved hem cut";
    check(names(SheetMetalSmoke.shapeOf(restored)) == originalNames, "closed-hem cut codec identities");
    near(SheetMetalSmoke.shapeOf(restored).volume(1e-10), originalVolume, "closed-hem cut codec volume");
    base.thickness.set(1.8);
    document.recompute();
    check(names(SheetMetalSmoke.shapeOf(cut)) == originalNames, "closed-hem cut names survive thickness edit");
    check(cut.sheet().bend(bend.id).cutTools().length == 1, "closed-hem cuts are derived once on thickness rebuild");
    hem.length.set(12);
    document.recompute();
    check(names(SheetMetalSmoke.shapeOf(cut)) == originalNames, "closed-hem cut names survive return-length edit");
    profile.dimension("radius").set(0.35);
    document.recompute();
    check(names(SheetMetalSmoke.shapeOf(cut)) == originalNames, "closed-hem cut names survive hole-radius edit");
    check(document.undo(), "undo closed-hem cut radius");
    document.recompute();
    check(CadKit.shapeValidChecked(SheetMetalSmoke.shapeOf(cut).borrowHandle()) != 0,
      "closed-hem cut rebuild stays valid after undo");
    loaded.close();
    document.close();
  }
  static function documentCuts():Void {
    final document = Document();
    final base = baseFeature(document);
    final selected = attachment(base);
    final flange = document.add(SheetEdgeFlangeFeature(base, [selected], 30, Math.PI / 2, 1));
    document.recompute();
    final graph = flange.sheet();
    final bend = graph.bends()[0];
    final allowance = graph.bendAllowance(bend);
    final holeSketch = ConstrainedSketch();
    holeSketch.addPoint(SketchPoint("center", 20 + allowance / 2, 50));
    holeSketch.addConstraint(SketchConstraint.fixed("fixed-center", "center"));
    holeSketch.addEntity(SketchEntity.circle("hole", "center", 2));
    holeSketch.addConstraint(SketchConstraint.radius("radius", "hole", 2));
    final hole = document.add(ConstrainedSketchFeature(holeSketch));
    final cut = document.add(SheetCutFeature(flange, hole, 1));
    document.setOutput(cut);
    document.recompute();
    check(cut.sheet().bend(bend.id).hasCuts(), "production cut owns derived bend tools");
    final originalNames = names(SheetMetalSmoke.shapeOf(cut));
    final originalVolume = SheetMetalSmoke.shapeOf(cut).volume(1e-10);
    final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
    final restored = loaded.featureById(cut.id.toInt()) as? SheetCutFeature;
    if (restored == null) throw "unexpected saved cross-bend cut";
    near(SheetMetalSmoke.shapeOf(restored).volume(1e-10), originalVolume, "cross-bend codec volume");
    check(names(SheetMetalSmoke.shapeOf(restored)) == originalNames, "cross-bend codec identities");
    flange.radius.set(1.1);
    document.recompute();
    check(cut.sheet().bend(bend.id).cutTools().length == 1, "rebuild derives cuts once from current stock geometry");
    near(cut.sheet().bend(bend.id).radius, 1.1, "cross-bend cut consumes staged bend radius");
    check(names(SheetMetalSmoke.shapeOf(cut)) == originalNames, "cross-bend names survive radius edit");
    check(document.undo(), "undo upstream bend radius");
    document.recompute();
    near(SheetMetalSmoke.shapeOf(cut).volume(1e-10), originalVolume, "undo cross-bend material geometry");
    check(document.redo(), "redo upstream bend radius");
    document.recompute();
    base.thickness.set(1.8);
    document.recompute();
    check(cut.sheet().bend(bend.id).cutTools().length == 1, "thickness rebuild does not accumulate cut tools");
    final committedVolume = SheetMetalSmoke.shapeOf(cut).volume(1e-10);
    hole.dimension("radius").set(100);
    var refused = false;
    try {
      document.recompute();
    } catch (error:Exception) {
      final failure = error as? RecomputeError;
      if (failure != null) {
        final diagnosis = failure.cause as? SheetDiagnosis;
        if (diagnosis != null) refused = diagnosis.code == "sheet.cut-empty";
      }
    }
    check(refused, "invalid cross-bend cut names the consumed wall");
    near(SheetMetalSmoke.shapeOf(cut).volume(1e-10), committedVolume,
      "invalid cross-bend edit retains committed solid");
    check(cut.sheet().bend(bend.id).cutTools().length == 1, "invalid cross-bend edit retains committed graph");
    loaded.close();
    document.close();
  }

  static function main():Void {
    trace("Bend cut smoke passed (" + run() + " assertions)");
  }
  public static function run():Int {
    checks = 0;
    for (sign in [1.0, -1.0]) {
      final source = SheetDemoParts.p1();
      final bend = source.bends()[0];
      final changed = source.updateBend(bend.id, sign * bend.angle, bend.radius);
      final allowance = source.bendAllowance(changed);
      final edge = changed.edgeA.span;
      final radius = 2.0;
      final center = Vec2(edge.start.x + allowance / 2, 50);
      final tool = WallOutline([Segment.arc(center, radius, 0, 2 * Math.PI)], [], [["circle"]]);
      final cut = SheetCutGeometry.apply(source, 1, tool, "cross-circle");
      near(source.wall(1).outline.area(), 5750, "source graph remains isolated");
      check(cut.bend(changed.id).hasCuts(), "circle cuts bend material");
      near(cut.bend(changed.id).edgeA.span.length(), 100, "cut preserves nominal seam width");
      final half = allowance / 2;
      final stripCutArea = 2
        * (half * Math.sqrt(radius * radius - half * half) + radius * radius * Math.asin(half / radius));
      var materialArea = 0.0;
      for (region in cut.bend(changed.id).materialRegions(allowance)) materialArea += region.area();
      near(materialArea, allowance * 100 - stripCutArea, "independent circular band integral");
      var removedWallArea = 0.0;
      var originalWallArea = 0.0;
      for (wall in source.walls()) {
        originalWallArea += wall.outline.area();
        removedWallArea += wall.outline.area() - cut.wall(wall.id).outline.area();
      }
      near(removedWallArea,
        Math.PI * radius * radius - stripCutArea,
        "one circle is shared exactly by all developed domains");
      var identity = "";
      for (fraction in [0.0, 0.5, 1.0]) {
        final state = SheetState().set(changed.id, changed.angle * fraction);
        final solid = SheetSolid.build(cut, state);
        check(CadKit.shapeValidChecked(solid.borrowHandle()) != 0, "trimmed bend builds a valid native solid");
        near(solid.subshapeCount(CadKit.ShapeKind.Solid), 1, "cross-bend cut remains one solid");
        final zone = cut.evaluate(state).bend(changed.id);
        final factor = fraction
          == 0 ? 1 : Math.abs(zone.angle) * (zone.curvedInnerRadius() + cut.thickness() / 2) / allowance;
        final expected = (originalWallArea
          - removedWallArea) * cut.thickness() + (allowance * 100 - stripCutArea) * cut.thickness() * factor;
        near(solid.volume(1e-10), expected, "independent mapped cut volume");
        final bounds = cut.evaluate(state).bounds();
        final native = solid.bounds();
        near(bounds.minX, native.get_min().get_x(), "mapped lower X bound");
        near(bounds.maxX, native.get_max().get_x(), "mapped upper X bound");
        near(bounds.minY, native.get_min().get_y(), "mapped lower Y bound");
        near(bounds.maxY, native.get_max().get_y(), "mapped upper Y bound");
        near(bounds.minZ, native.get_min().get_z(), "mapped lower Z bound");
        near(bounds.maxZ, native.get_max().get_z(), "mapped upper Z bound");
        final current = names(solid);
        if (fraction == 0) identity = current;
        else check(current == identity, "cut face identities survive folding");
        solid.close();
      }
    }
    final source = SheetDemoParts.p1();
    final endTool = WallOutline.polygon([
      Vec2(-10, 90),
      Vec2(200, 90),
      Vec2(200, 110),
      Vec2(-10, 110)
    ]);
    final shortened = SheetCutGeometry.apply(source, 1, endTool, "trim-end");
    for (state in [shortened.flat(), shortened.folded()]) {
      final evaluated = shortened.evaluate(state);
      near(evaluated.bounds().maxY, 90, "bounds use surviving material rather than nominal bend width");
      final solid = SheetSolid.build(shortened, state);
      near(solid.bounds().get_max().get_y(), 90, "trimmed native end bound");
      solid.close();
    }
    partitionAndConnectivity();
    closedHems();
    otherHems();
    documentHemCuts();
    documentCuts();
    return checks;
  }
}
