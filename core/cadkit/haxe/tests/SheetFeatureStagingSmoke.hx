import cadkit.parametric.Document;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetGraphEvaluator;
import cadkit.sheetmetal.SheetIdentityLedger;
import cadkit.sheetmetal.WallOutline;
import materialkit.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Graph publication must share the document's atomic shape and undo semantics. */
class SheetFeatureStagingSmoke {
  static var checks:Int = 0;
  static function check(condition:Bool, message:String):Void {
    checks++;
    if (!condition) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void {
    check(Math.abs(actual - expected) < 1e-8, message + ": " + actual + " != " + expected);
  }
  public static function run():Int {
    var document = new Document();
    var source = document.add(new SheetStagingSource());
    var consumer = document.add(new SheetStagingConsumer(source));
    document.recompute();
    near(source.sheet().wall(2).outline.area(), 3750, "initial source graph");
    near(consumer.sheet().wall(2).outline.area(), 3750, "initial downstream graph");
    var external = source.sheet();
    external.updateWall(2, WallOutline.rectangle(99, 100));
    near(source.sheet().wall(2).outline.area(), 3750, "committed graph cannot be mutated by a caller");
    external.addWall(3, WallOutline.rectangle(1, 1));
    near(source.sheet().walls().length, 2, "a wall added to a copy does not alter the source graph");
    var transaction = document.beginTransaction();
    source.length.set(42);
    document.recompute();
    document.commitTransaction(transaction);
    near(consumer.sheet().wall(2).outline.area(), 4200, "consumer sees source staged graph");
    check(document.undo(), "undo graph parameter edit");
    document.recompute();
    near(consumer.sheet().wall(2).outline.area(), 3750, "undo graph recompute");
    check(document.redo(), "redo graph parameter edit");
    document.recompute();
    near(consumer.sheet().wall(2).outline.area(), 4200, "redo graph recompute");
    var sourceVolume = SheetMetalSmoke.shapeOf(source).volume();
    var consumerVolume = SheetMetalSmoke.shapeOf(consumer).volume();
    source.length.set(55);
    consumer.limit.set(5000);
    var failed = false;
    try {
      document.recompute();
    } catch (_:Exception) {
      failed = true;
    }
    check(failed, "downstream failure rejects the staged recompute");
    near(source.sheet().wall(2).outline.area(), 4200, "failed recompute keeps source graph");
    near(consumer.sheet().wall(2).outline.area(), 4200, "failed recompute keeps downstream graph");
    near(SheetMetalSmoke.shapeOf(source).volume(), sourceVolume, "failed recompute keeps source solid");
    near(SheetMetalSmoke.shapeOf(consumer).volume(), consumerVolume, "failed recompute keeps downstream solid");
    consumer.limit.set(10000);
    document.recompute();
    near(consumer.sheet().wall(2).outline.area(), 5500, "recovery builds fresh staged graph");
    document.close();
    return checks;
  }
}

/** Test-only graph builder exercises publication without introducing a saved feature type.
 * Its ledger starts past P1's walls 1–2 and bend 1, which the source graph reuses. */
private class SheetStagingSource extends SheetFeature implements SheetGraphEvaluator {
  public final length:Parameter;
  public function new() {
    super(new SheetIdentityLedger(3, 2));
    length = new Parameter(this, "test.length", 37.5, 0);
    setEvaluator(this);
  }
  public function buildSheet(context:EvaluationContext):Sheet {
    var graph = SheetDemoParts.p1();
    graph.updateWall(2, WallOutline.rectangle(length.value, 100));
    return graph;
  }
}

private class SheetStagingConsumer extends SheetFeature implements SheetGraphEvaluator {
  final source:SheetFeature;
  public final limit:Parameter;
  public function new(source:SheetFeature) {
    super(source.identityLedger());
    this.source = source;
    limit = new Parameter(this, "test.limit", 10000, 0);
    setEvaluator(this);
  }
  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }
  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }
  public function buildSheet(context:EvaluationContext):Sheet {
    var graph = source.sheetForEvaluation(context);
    if (graph.wall(2).outline.area() > limit.value) {
      throw new SheetDiagnosis("sheet.test-limit",
        "Injected downstream failure");
    }
    return graph;
  }
}
