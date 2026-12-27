import CadKit;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.RecomputeError;
import cadkit.parametric.recording.DocumentBuilder;
using cadkit.sheetmetal.SheetDocumentBuilder;
import cadkit.sheetmetal.HemSpec;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetEdgeReference;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetGraphEvaluator;
import cadkit.sheetmetal.SheetIdentityLedger;
import cadkit.sheetmetal.SheetRipFeature;
import cadkit.sheetmetal.SheetSolid;
import cadkit.sheetmetal.WallEdge;
import cadkit.sheetmetal.WallOutline;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;
import materialkit.sheetmetal.SheetDiagnosis;

/** Zero-gap graph seams open a closure and retain its allowance strip. */
class SheetRipSmoke {
  static var assertions:Int = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function codec():Void {
    final builder = DocumentBuilder();
    final sketch = ConstrainedSketch();
    final points = [[0.0, 0.0], [12.0, 0.0], [12.0, 8.0], [0.0, 8.0]];
    for (i in 0...4) {
      sketch.addPoint(SketchPoint("p" + i, points[i][0], points[i][1]));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
      sketch.addEntity(SketchEntity.line("edge" + i, "p" + i, "p" + ((i + 1) % 4)));
    }
    final source = builder.constrainedSketch(sketch, Map());
    final base = builder.sheetBase(source, SheetDemoParts.materialA());
    SheetMetalSmoke.docOf(base).recompute();
    final shape = SheetMetalSmoke.shapeOf(base);
    var selected:Null<cadkit.Shape> = null;
    for (i in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      var matches = false;
      try {
        final edge = SheetEdgeReference.fromFace(base.sheet(), face);
        matches = edge.identity == "sketch:edge1";
      } catch (error:Exception) {
        if (!(error is SheetDiagnosis)) {
          face.close();
          throw error;
        }
      }
      if (matches) {
        selected = face;
        break;
      }
      face.close();
    }
    if (selected == null) throw "missing saved rip source edge";
    final length = builder.length("rip.return", 3);
    final edge = SheetEdgeReference.fromFace(base.sheet(), selected);
    selected.close();
    final hem = builder.sheetHem(base, [edge], HemSpec.Closed, length);
    final inactive = builder.sheetRip(hem, hem.bendIds()[0]);
    inactive.restoreActive(false);
    builder.output(hem);
    final document = builder.finish();
    final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
    final rip = loaded.featureById(inactive.id.toInt()) as? SheetRipFeature;
    if (rip == null) throw "unexpected saved rip type";
    check(rip.bend == hem.bendIds()[0] && rip.source.id.toInt() == hem.id.toInt(),
      "typed rip record preserves graph identities and source");
    check(!rip.active, "inactive rip record round trips without executing a disconnected cut");
    loaded.close();
    document.close();
  }
  public static function run():Int {
    assertions = 0;
    final document = Document();
    final source = document.add(SheetRipRingSource());
    final rip = document.add(SheetRipFeature(source, 4));
    document.setOutput(rip);
    document.recompute();
    check(rip.sheet().isRipped(4), "document rip records the authored bend seam");
    check(!source.sheet().isRipped(4), "rip leaves its source graph intact");
    final graph = rip.sheet();
    final flat = graph.evaluate(graph.flat());
    for (wall in graph.walls()) {
      check(Math.abs(flat.wall(wall.id).plane.origin.z) < 1e-9,
        "ripped closure unfolds into one plane");
    }
    check(flat.bend(4).allowance == graph.bendAllowance(graph.bend(4)), "rip retains the closing bend strip");
    final solid = SheetSolid.build(graph, graph.flat());
    check(CadKit.shapeValidChecked(solid.borrowHandle()) != 0, "ripped flat material is valid");
    solid.close();
    final second = document.add(SheetRipFeature(rip, 2));
    document.setOutput(second);
    var refused = false;
    try {
      document.recompute();
    } catch (error:Exception) {
      final failure = error as? RecomputeError;
      if (failure != null) {
        final diagnosis = failure.cause as? SheetDiagnosis;
        if (diagnosis != null) refused = diagnosis.code == "sheet.disconnected";
      }
    }
    check(refused, "a rip that disconnects a wall is diagnosed");
    check(rip.sheet().isRipped(4) && !rip.sheet().isRipped(2), "failed rip preserves the published graph");
    document.close();
    codec();
    return assertions;
  }
  static function main():Void {
    trace("Sheet rip smoke passed (" + run() + " assertions)");
  }
}

private class SheetRipRingSource extends SheetFeature implements SheetGraphEvaluator {
  final wallIds:Array<Int>;
  final bendIds:Array<Int>;
  public function new() {
    final ledger = SheetIdentityLedger();
    super(ledger);
    wallIds = ledger.reserveWalls("test-ring", 4);
    bendIds = ledger.reserveBends("test-ring", 4);
    setEvaluator(this);
  }
  public function buildSheet(context:EvaluationContext):Sheet {
    final graph = Sheet(SheetDemoParts.materialA());
    final walls = [for (i in 0...4) graph.addWall(wallIds[i], WallOutline.rectangle(10, 3))];
    for (i in 0...4) {
      graph.addBend(bendIds[i], walls[i].id, WallEdge(1), walls[(i + 1) % 4].id, WallEdge(3),
        Math.PI / 2, 1);
    }
    return graph;
  }
}
