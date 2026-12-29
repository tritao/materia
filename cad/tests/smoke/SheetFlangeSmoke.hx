import CadKit;
import materia.cad.Shape;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.RecomputeError;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.recording.DocumentBuilder;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import materia.cad.sheetmetal.FlangePosition;
import materia.cad.sheetmetal.LengthSpec;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetEdgeFlangeFeature;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetFeature;
import materia.cad.sheetmetal.SheetFlange;
import materia.cad.sheetmetal.SheetGraphEvaluator;
import materia.cad.sheetmetal.SheetIdentityLedger;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Production flange chains, saved picks, stock defaults and atomic edits through the document API. */
class SheetFlangeSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) < 1e-6, label + ": " + actual + " != " + expected);
  }
  static function profile(points:Array<Vec2>, rename:Bool = false):ConstrainedSketch {
    final result = ConstrainedSketch();
    for (i in 0...points.length) {
      result.addPoint(SketchPoint("p" + i, points[i].x, points[i].y));
      result.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      result.addEntity(SketchEntity.line(rename && i == 1 ? "renamed" : "e" + i,
        "p" + i,
        "p" + ((i + 1) % points.length)));
    }
    return result;
  }
  static function rectangle(width:Float, height:Float, rename:Bool = false):ConstrainedSketch {
    return profile([Vec2(0, 0), Vec2(width, 0), Vec2(width, height), Vec2(0, height)], rename);
  }
  static function pick(feature:SheetFeature, wall:Int, identity:String):SheetEdgeReference {
    final face = sideFace(feature, wall, identity);
    final edge = SheetEdgeReference.fromFace(feature.sheet(), face);
    face.close();
    return edge;
  }
  static function sideFace(feature:SheetFeature, wall:Int, identity:String):Shape {
    final graph = feature.sheet();
    final shape = SheetMetalSmoke.shapeOf(feature);
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      try {
        final edge = SheetEdgeReference.fromFace(graph, face);
        if (edge.wall == wall && edge.identity == identity) return face;
      } catch (error:Exception) {
        if (!(error is SheetDiagnosis)) {
          face.close();
          throw error;
        }
      }
      face.close();
    }
    throw "missing authored test side " + identity;
  }
  static function flange(document:Document,
      source:SheetFeature,
      edges:Array<SheetEdgeReference>,
      length:Float,
      angle:Float,
      position:FlangePosition = MaterialInside):SheetEdgeFlangeFeature {
    final result = document.add(SheetEdgeFlangeFeature(source,
      edges,
      length,
      angle,
      null,
      {lengthSpec: LengthSpec.OuterSharp, position: position}));
    document.setOutput(result);
    document.recompute();
    return result;
  }
  static function names(feature:SheetFeature):String {
    final result = SheetMetalSmoke.shapeOf(feature).elementNames(CadKit.ShapeKind.Face).copy();
    std.Comparison.sort(result);
    return result.join("\n");
  }
  static function compare(actual:Sheet, reference:Sheet):Void {
    check(actual.walls().length == reference.walls().length && actual.bends().length == reference.bends().length,
      "document graph counts match the reference");
    final a = actual.evaluate(actual.folded()).bounds();
    final b = reference.evaluate(reference.folded()).bounds();
    near(a.maxX - a.minX, b.maxX - b.minX, "document reference width");
    near(a.maxY - a.minY, b.maxY - b.minY, "document reference length");
    near(a.maxZ - a.minZ, b.maxZ - b.minZ, "document reference height");
    for (wall in actual.walls()) {
      near(wall.outline.area(),
        reference.wall(wall.id).outline.area(),
        "document reference wall area");
    }
    for (bend in actual.bends()) {
      near(bend.angle, reference.bend(bend.id).angle, "document bend angle");
      near(bend.radius, reference.bend(bend.id).radius, "document bend radius");
    }
  }
  public static function run():Int {
    final references = [
      SheetDemoParts.p1(),
      SheetDemoParts.p2(),
      SheetDemoParts.p3(),
      SheetDemoParts.p4(),
      SheetDemoParts.p5()
    ];
    for (part in 0...5) {
      final document = Document();
      var sketch:ConstrainedSketch;
      if (part == 4) {
        final loop = references[4].wall(1).outline.loops()[0];
        sketch = profile([for (segment in loop) segment.start]);
      } else {
        sketch = rectangle(60, part == 0 ? 100 : 120);
      }
      final source = document.add(ConstrainedSketchFeature(sketch));
      final base = document.add(SheetBaseFeature(source, SheetDemoParts.materialA()));
      document.recompute();
      var output:SheetEdgeFlangeFeature;
      if (part == 0) output = flange(document, base, [pick(base, 1, "sketch:e1")], 40, Math.PI / 2);
      else if (part == 2) {
        final first = flange(document, base, [pick(base, 1, "sketch:e1")], 40, Math.PI / 2);
        output = flange(document, first, [pick(first, 1, "sketch:e3")], 40, -Math.PI / 2);
      } else if (part == 4) {
        output = flange(document,
          base,
          [for (edge in [0, 3, 6, 9]) pick(base, 1, "sketch:e" + edge)],
          25,
          Math.PI / 2,
          FlangePosition.BendOutside);
      } else {
        final first = flange(document, base, [pick(base, 1, "sketch:e1"), pick(base, 1, "sketch:e3")], 40, Math.PI / 2);
        if (part == 3) {
          output = flange(document,
            first,
            [pick(first, 2, "flange:tip"), pick(first, 3, "flange:tip")],
            20,
            -Math.PI / 2);
        }
        else {
          output = first;
        }
      }
      // Grouped hat construction allocates both sides before the lips; reference construction interleaves them.
      if (part != 3) {
        compare(output.sheet(), references[part]);
      }
      else {
        final a = output.sheet().evaluate(output.sheet().folded()).bounds();
        final b = references[part].evaluate(references[part].folded()).bounds();
        near(a.maxX - a.minX, b.maxX - b.minX, "hat outside width");
        near(a.maxZ - a.minZ, b.maxZ - b.minZ, "hat height");
      }
      check(CadKit.shapeValidChecked(SheetMetalSmoke.shapeOf(output).borrowHandle()) != 0,
        "document P1–P5 solid valid");
      final encoded = DocumentCodec.encode(document);
      if (part == 0) {
        final malformed = encoded.replace('"8:gap1",0', '"8:gap1","not-a-length"');
        check(malformed != encoded, "crafted invalid typed length reaches the flange payload");
        var rejected = false;
        try {
          final invalid = DocumentCodec.decode(malformed);
          invalid.close();
        } catch (_:Exception) {
          rejected = true;
        }
        check(rejected, "typed wire validation refuses a string in a numeric flange field");
        final previous = encoded.replace('"version":' + DocumentCodec.VERSION,
          '"version":' + (DocumentCodec.VERSION - 1));
        var oldRejected = false;
        try {
          final invalid = DocumentCodec.decode(previous);
          invalid.close();
        } catch (_:Exception) {
          oldRejected = true;
        }
        check(oldRejected, "document format has one supported version and no older sheet reader");
      }
      final loaded = DocumentCodec.decode(encoded);
      final decoded =
        loaded.featureById(output.id.toInt()) as? SheetEdgeFlangeFeature;
      if (decoded == null) throw "unexpected loaded feature type";
      check(names(decoded) == names(output), "flange codec preserves all native names");
      compare(decoded.sheet(), output.sheet());
      if (part == 0) {
        final originalNames = names(output);
        output.length.set(45);
        document.recompute();
        near(output.sheet().evaluate(output.sheet().folded()).bounds().maxZ + 1.5, 45, "flange length edit");
        check(names(output) == originalNames, "length edit preserves face names");
        check(document.undo(), "undo flange edit");
        document.recompute();
        compare(output.sheet(), references[0]);
        check(document.redo(), "redo flange edit");
        document.recompute();
        near(output.length.value, 45, "redo flange length");
        // A re-created sketch entity is a different edge: the flange is refused, never moved by geometry.
        final committed = SheetMetalSmoke.shapeOf(output).volume();
        var refused = false;
        source.replaceSketch(rectangle(60, 100, true));
        try {
          document.recompute();
        } catch (error:Exception) {
          refused = (error is RecomputeError);
        }
        check(refused, "a flange whose sketch entity was re-created is refused");
        near(SheetMetalSmoke.shapeOf(output).volume(), committed, "refused flange chain retains the committed solid");
        source.replaceSketch(rectangle(60, 100));
        document.recompute();
        base.thickness.set(3);
        document.recompute();
        near(output.sheet().bend(1).radius, 2, "default radius derives from current material thickness");
        // The same sketch entity moved (e1 is now the hypotenuse): the flange follows its entity.
        source.replaceSketch(profile([Vec2(0, 0), Vec2(60, 0), Vec2(0, 100)]));
        document.recompute();
        final moved = output.sheet().bend(1);
        final at = output.edges()[0].resolve(output.sheet());
        final hypotenuse = output.sheet().wall(1).outline.segment(at.loop, at.segment);
        final slope = 60 / Math.sqrt(60 * 60 + 100 * 100);
        near(Math.abs(hypotenuse.end.x - hypotenuse.start.x) / hypotenuse.length(), slope,
          "the flange's edge identity now names the hypotenuse");
        near(Math.abs(moved.edgeA.span.end.x - moved.edgeA.span.start.x) / moved.edgeA.span.length(), slope,
          "a moved sketch entity carries its flange");
        near(moved.radius, 2, "the moved flange keeps the stock's default radius");
      }
      loaded.close();
      document.close();
    }
    final plainPart = SheetBuilder(SheetDemoParts.materialA());
    final plain = plainPart.sheet;
    plainPart.wall(WallOutline.rectangle(60, 100));
    final flangeWall = plainPart.nextWall();
    final flangeBend = plainPart.nextBend();
    for (ends in [[0.0, 0.0, 0.0, 0.0], [3.0, 4.0, 0.0, 0.0], [3.0, 4.0, 2.0, 5.0], [0.0, 0.0, 2.0, 5.0]]) {
      final graph = SheetFlange.add(plain,
        {
          wall: 1,
          edge: WallEdge(1),
          wallId: flangeWall,
          bendId: flangeBend
        },
        40,
        Math.PI / 2,
        1,
        {
          lengthSpec: LengthSpec.Leg,
          position: FlangePosition.BendOutside,
          offset: 0,
          gap1: ends[0],
          gap2: ends[1],
          extend1: ends[2],
          extend2: ends[3]
        });
      near(graph.wall(2).outline.area(),
        40 * (100 - ends[0] - ends[1] + ends[2] + ends[3]),
        "gap and extension wall area");
      final bend = graph.bend(1);
      near(bend.edgeA.span.length(), 100 - ends[0] - ends[1], "end gaps own bend width");
      final shape = SheetSolid.build(graph, graph.folded());
      check(CadKit.shapeValidChecked(shape.borrowHandle()) != 0, "gap and extension folded solid valid");
      shape.close();
      final flat = SheetSolid.build(graph, graph.flat());
      check(CadKit.shapeValidChecked(flat.borrowHandle()) != 0, "gap and extension flat solid valid");
      flat.close();
    }
    final builder = DocumentBuilder();
    final length = builder.length("flange.length", 40);
    final angle = builder.angle("flange.angle", Math.PI / 2);
    final radius = builder.length("flange.radius", 1);
    final sketch = builder.constrainedSketch(rectangle(60, 100), Map());
    final base = builder.sheetBase(sketch, SheetDemoParts.materialA());
    SheetMetalSmoke.docOf(base).recompute();
    final output = builder.sheetEdgeFlange(base,
      [pick(base, 1, "sketch:e1")],
      length,
      angle,
      radius,
      {lengthSpec: LengthSpec.OuterSharp, position: FlangePosition.MaterialInside});
    builder.output(output);
    final built = builder.finish();
    final saved = DocumentCodec.decode(DocumentCodec.encode(built));
    saved.parameter("flange.radius").set(1.3);
    saved.recompute();
    final restored =
      saved.featureById(output.id.toInt()) as? SheetEdgeFlangeFeature;
    if (restored == null) throw "unexpected loaded feature type";
    near(restored.sheet().bend(1).radius, 1.3, "explicit named radius binding round trip");
    saved.close();
    built.close();
    final changingDocument = Document();
    final changingSource = changingDocument.add(SheetVariableTopologySource());
    changingDocument.recompute();
    final changingOutput = flange(changingDocument, changingSource, [pick(changingSource, 1, "0:1")], 40, Math.PI / 2);
    final originalWall = changingOutput.wallIds()[0];
    final originalBend = changingOutput.bendIds()[0];
    final originalTip = sideFace(changingOutput, originalWall, "flange:tip");
    final originalTipName = originalTip.elementName(CadKit.ShapeKind.Face, 0);
    originalTip.close();
    changingSource.enableExtraWall();
    changingDocument.recompute();
    check(changingOutput.wallIds()[0] == originalWall && changingOutput.bendIds()[0] == originalBend,
      "upstream topology growth cannot renumber a feature's authored output identities");
    check(changingOutput.sheet().walls().length == 3 && changingOutput.sheet().wall(originalWall).id == originalWall,
      "upstream and downstream authored identities remain distinct");
    final currentTip = sideFace(changingOutput, originalWall, "flange:tip");
    check(currentTip.elementName(CadKit.ShapeKind.Face, 0) == originalTipName,
      "downstream face name survives upstream output-count changes");
    currentTip.close();
    changingDocument.close();
    return checks;
  }
}

/** Test-only authored topology change: its new identities are reserved after the downstream flange already exists. */
private class SheetVariableTopologySource extends SheetFeature implements SheetGraphEvaluator {
  final extra:Parameter;
  final rootWall:Int;
  var extraWall:Int = 0;
  var extraBend:Int = 0;
  public function new() {
    final ledger = SheetIdentityLedger();
    super(ledger);
    rootWall = ledger.reserveWalls("test-root", 1)[0];
    extra = Parameter(this, "extra", 0, -1, true, 1);
    setEvaluator(this);
  }
  public function enableExtraWall():Void {
    if (extraWall == 0) {
      extraWall = identityLedger().reserveWalls("upstream:" + id.toInt(), 1)[0];
      extraBend = identityLedger().reserveBends("upstream:" + id.toInt(), 1)[0];
    }
    extra.set(1);
  }
  public function buildSheet(context:EvaluationContext):Sheet {
    var graph = Sheet(SheetDemoParts.materialA());
    final root = graph.addWall(rootWall, WallOutline.rectangle(60, 100));
    if (extra.value == 1) {
      graph = SheetFlange.add(graph,
        {
          wall: root.id,
          edge: WallEdge(3),
          wallId: extraWall,
          bendId: extraBend
        },
        40,
        Math.PI / 2,
        1);
    }
    return graph;
  }
}
