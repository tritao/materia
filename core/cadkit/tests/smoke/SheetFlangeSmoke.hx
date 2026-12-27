import CadKit;
import cadkit.Shape;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.Parameter;
import cadkit.parametric.RecomputeError;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.recording.DocumentBuilder;
using cadkit.sheetmetal.SheetDocumentBuilder;
import cadkit.sheetmetal.FlangePosition;
import cadkit.sheetmetal.LengthSpec;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetBaseFeature;
import cadkit.sheetmetal.SheetBuilder;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetEdgeFlangeFeature;
import cadkit.sheetmetal.SheetEdgeReference;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetFlange;
import cadkit.sheetmetal.SheetGraphEvaluator;
import cadkit.sheetmetal.SheetIdentityLedger;
import cadkit.sheetmetal.SheetSolid;
import cadkit.sheetmetal.WallEdge;
import cadkit.sheetmetal.WallOutline;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;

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
    var result = new ConstrainedSketch();
    for (i in 0...points.length) {
      result.addPoint(new SketchPoint("p" + i, points[i].x, points[i].y));
      result.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      result.addEntity(SketchEntity.line(rename && i == 1 ? "renamed" : "e" + i,
        "p" + i,
        "p" + ((i + 1) % points.length)));
    }
    return result;
  }
  static function rectangle(width:Float, height:Float, rename:Bool = false):ConstrainedSketch {
    return profile([new Vec2(0, 0), new Vec2(width, 0), new Vec2(width, height), new Vec2(0, height)], rename);
  }
  static function pick(feature:SheetFeature, wall:Int, identity:String):SheetEdgeReference {
    var face = sideFace(feature, wall, identity), edge = SheetEdgeReference.fromFace(feature.sheet(), face);
    face.close();
    return edge;
  }
  static function sideFace(feature:SheetFeature, wall:Int, identity:String):Shape {
    var graph = feature.sheet();
    var shape = SheetMetalSmoke.shapeOf(feature);
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      var face = shape.subshape(CadKit.ShapeKind.Face, i);
      try {
        var edge = SheetEdgeReference.fromFace(graph, face);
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
    var result = document.add(new SheetEdgeFlangeFeature(source,
      edges,
      length,
      angle,
      null,
      LengthSpec.OuterSharp,
      position));
    document.setOutput(result);
    document.recompute();
    return result;
  }
  static function names(feature:SheetFeature):String {
    var result = SheetMetalSmoke.shapeOf(feature).elementNames(CadKit.ShapeKind.Face).copy();
    std.Comparison.sort(result);
    return result.join("\n");
  }
  static function compare(actual:Sheet, reference:Sheet):Void {
    check(actual.walls().length == reference.walls().length && actual.bends().length == reference.bends().length,
      "document graph counts match the reference");
    var a = actual.evaluate(actual.folded()).bounds();
    var b = reference.evaluate(reference.folded()).bounds();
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
    var references = [
      SheetDemoParts.p1(),
      SheetDemoParts.p2(),
      SheetDemoParts.p3(),
      SheetDemoParts.p4(),
      SheetDemoParts.p5()
    ];
    for (part in 0...5) {
      var document = new Document();
      var sketch:ConstrainedSketch;
      if (part == 4) {
        var loop = references[4].wall(1).outline.loops()[0];
        sketch = profile([for (segment in loop) segment.start]);
      } else {
        sketch = rectangle(60, part == 0 ? 100 : 120);
      }
      var source = document.add(new ConstrainedSketchFeature(sketch));
      var base = document.add(new SheetBaseFeature(source, SheetDemoParts.materialA()));
      document.recompute();
      var output:SheetEdgeFlangeFeature;
      if (part == 0) output = flange(document, base, [pick(base, 1, "sketch:e1")], 40, Math.PI / 2);
      else if (part == 2) {
        var first = flange(document, base, [pick(base, 1, "sketch:e1")], 40, Math.PI / 2);
        output = flange(document, first, [pick(first, 1, "sketch:e3")], 40, -Math.PI / 2);
      } else if (part == 4) {
        output = flange(document,
          base,
          [for (edge in [0, 3, 6, 9]) pick(base, 1, "sketch:e" + edge)],
          25,
          Math.PI / 2,
          FlangePosition.BendOutside);
      } else {
        var first = flange(document, base, [pick(base, 1, "sketch:e1"), pick(base, 1, "sketch:e3")], 40, Math.PI / 2);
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
        var a = output.sheet().evaluate(output.sheet().folded()).bounds();
        var b = references[part].evaluate(references[part].folded()).bounds();
        near(a.maxX - a.minX, b.maxX - b.minX, "hat outside width");
        near(a.maxZ - a.minZ, b.maxZ - b.minZ, "hat height");
      }
      check(CadKit.shapeValidChecked(SheetMetalSmoke.shapeOf(output).borrowHandle()) != 0,
        "document P1–P5 solid valid");
      var encoded = DocumentCodec.encode(document);
      if (part == 0) {
        var malformed = encoded.replace('"8:gap1",0', '"8:gap1","not-a-length"');
        check(malformed != encoded, "crafted invalid typed length reaches the flange payload");
        var rejected = false;
        try {
          var invalid = DocumentCodec.decode(malformed);
          invalid.close();
        } catch (_:Exception) {
          rejected = true;
        }
        check(rejected, "typed wire validation refuses a string in a numeric flange field");
        var previous = encoded.replace('"version":' + DocumentCodec.VERSION,
          '"version":' + (DocumentCodec.VERSION - 1));
        var oldRejected = false;
        try {
          var invalid = DocumentCodec.decode(previous);
          invalid.close();
        } catch (_:Exception) {
          oldRejected = true;
        }
        check(oldRejected, "document format has one supported version and no older sheet reader");
      }
      var loaded = DocumentCodec.decode(encoded);
      var decoded =
        loaded.featureById(output.id.toInt()) as? SheetEdgeFlangeFeature;
      if (decoded == null) throw "unexpected loaded feature type";
      check(names(decoded) == names(output), "flange codec preserves all native names");
      compare(decoded.sheet(), output.sheet());
      if (part == 0) {
        var originalNames = names(output);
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
        var committed = SheetMetalSmoke.shapeOf(output).volume(), refused = false;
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
        source.replaceSketch(profile([new Vec2(0, 0), new Vec2(60, 0), new Vec2(0, 100)]));
        document.recompute();
        var moved = output.sheet().bend(1), at = output.edges()[0].resolve(output.sheet());
        var hypotenuse = output.sheet().wall(1).outline.segment(at.loop, at.segment);
        var slope = 60 / Math.sqrt(60 * 60 + 100 * 100);
        near(Math.abs(hypotenuse.end.x - hypotenuse.start.x) / hypotenuse.length(), slope,
          "the flange's edge identity now names the hypotenuse");
        near(Math.abs(moved.edgeA.span.end.x - moved.edgeA.span.start.x) / moved.edgeA.span.length(), slope,
          "a moved sketch entity carries its flange");
        near(moved.radius, 2, "the moved flange keeps the stock's default radius");
      }
      loaded.close();
      document.close();
    }
    var plainPart = new SheetBuilder(SheetDemoParts.materialA()), plain = plainPart.sheet;
    plainPart.wall(WallOutline.rectangle(60, 100));
    var flangeWall = plainPart.nextWall(), flangeBend = plainPart.nextBend();
    for (ends in [[0.0, 0.0, 0.0, 0.0], [3.0, 4.0, 0.0, 0.0], [3.0, 4.0, 2.0, 5.0], [0.0, 0.0, 2.0, 5.0]]) {
      var graph = SheetFlange.add(plain,
        1,
        new WallEdge(1),
        flangeWall,
        flangeBend,
        40,
        Math.PI / 2,
        1,
        LengthSpec.Leg,
        FlangePosition.BendOutside,
        0,
        ends[0],
        ends[1],
        ends[2],
        ends[3]);
      near(graph.wall(2).outline.area(),
        40 * (100 - ends[0] - ends[1] + ends[2] + ends[3]),
        "gap and extension wall area");
      var bend = graph.bend(1);
      near(bend.edgeA.span.length(), 100 - ends[0] - ends[1], "end gaps own bend width");
      var shape = SheetSolid.build(graph, graph.folded());
      check(CadKit.shapeValidChecked(shape.borrowHandle()) != 0, "gap and extension folded solid valid");
      shape.close();
      var flat = SheetSolid.build(graph, graph.flat());
      check(CadKit.shapeValidChecked(flat.borrowHandle()) != 0, "gap and extension flat solid valid");
      flat.close();
    }
    var builder = new DocumentBuilder();
    var length = builder.length("flange.length", 40);
    var angle = builder.angle("flange.angle", Math.PI / 2);
    var radius = builder.length("flange.radius", 1);
    var sketch = builder.constrainedSketch(rectangle(60, 100), new Map());
    var base = builder.sheetBase(sketch, SheetDemoParts.materialA());
    SheetMetalSmoke.docOf(base).recompute();
    var output = builder.sheetEdgeFlange(base,
      [pick(base, 1, "sketch:e1")],
      length,
      angle,
      radius,
      LengthSpec.OuterSharp,
      FlangePosition.MaterialInside);
    builder.output(output);
    var built = builder.finish();
    var saved = DocumentCodec.decode(DocumentCodec.encode(built));
    saved.parameter("flange.radius").set(1.3);
    saved.recompute();
    var restored =
      saved.featureById(output.id.toInt()) as? SheetEdgeFlangeFeature;
    if (restored == null) throw "unexpected loaded feature type";
    near(restored.sheet().bend(1).radius, 1.3, "explicit named radius binding round trip");
    saved.close();
    built.close();
    var changingDocument = new Document();
    var changingSource = changingDocument.add(new SheetVariableTopologySource());
    changingDocument.recompute();
    var changingOutput = flange(changingDocument, changingSource, [pick(changingSource, 1, "0:1")], 40, Math.PI / 2);
    var originalWall = changingOutput.wallIds()[0];
    var originalBend = changingOutput.bendIds()[0];
    var originalTip = sideFace(changingOutput, originalWall, "flange:tip");
    var originalTipName = originalTip.elementName(CadKit.ShapeKind.Face, 0);
    originalTip.close();
    changingSource.enableExtraWall();
    changingDocument.recompute();
    check(changingOutput.wallIds()[0] == originalWall && changingOutput.bendIds()[0] == originalBend,
      "upstream topology growth cannot renumber a feature's authored output identities");
    check(changingOutput.sheet().walls().length == 3 && changingOutput.sheet().wall(originalWall).id == originalWall,
      "upstream and downstream authored identities remain distinct");
    var currentTip = sideFace(changingOutput, originalWall, "flange:tip");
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
    var ledger = new SheetIdentityLedger();
    super(ledger);
    rootWall = ledger.reserveWalls("test-root", 1)[0];
    extra = new Parameter(this, "extra", 0, -1, true, 1);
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
    var graph = new Sheet(SheetDemoParts.materialA());
    var root = graph.addWall(rootWall, WallOutline.rectangle(60, 100));
    if (extra.value == 1) {
      graph = SheetFlange.add(graph,
        root.id,
        new WallEdge(3),
        extraWall,
        extraBend,
        40,
        Math.PI / 2,
        1);
    }
    return graph;
  }
}
