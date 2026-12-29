import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.TimelineModel;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.parametric.recording.DocumentBuilder;

class RecordingBuilderSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function near(actual:Float, expected:Float):Void {
    check(Math.abs(actual - expected) < 0.00001, "recording measurement mismatch " + actual + " / " + expected);
  }

  public static function run():Void {
    var cube:Null<BlockFeature> = null;
    final document = DocumentBuilder.build(builder -> {
      final size = builder.dimension("cube.size", 5);
      final feature = builder.box(size, size, size);
      cube = feature;
      builder.output(feature);
      // Output selection is explicit and need not be the last recorded feature.
      builder.polyline([Vector(), Vector(1, 0, 0)]);
    });
    final cubeFeature:BlockFeature = cube ?? throw Exception("Missing cube feature");
    check(document.namedParameters().length == 1, "one shared dimension");
    check(document.parameter("cube.size").bindings().length == 3, "shared dimension bindings");
    near(document.result().volume(), 125);
    document.parameter("cube.size").set(7);
    check(cubeFeature.x.value == 7 && cubeFeature.y.value == 7 && cubeFeature.z.value == 7,
      "shared direct edit propagation");
    document.recompute();
    near(document.result().volume(), 343);
    check(document.undo(), "shared dimension undo");
    document.recompute();
    near(document.parameter("cube.size").value, 5);
    near(document.result().volume(), 125);
    check(document.redo(), "shared dimension redo");
    document.recompute();
    near(document.result().volume(), 343);
    cubeFeature.x.set(8);
    check(cubeFeature.y.value == 8 && cubeFeature.z.value == 8, "bound feature edit propagation");
    document.recompute();
    near(document.result().volume(), 512);
    check(document.undo(), "bound feature edit undo");
    document.recompute();
    near(document.result().volume(), 343);
    check(document.redo(), "bound feature edit redo");
    document.recompute();
    near(document.result().volume(), 512);

    final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
    check(loaded.parameter("cube.size").bindings().length == 3, "shared binding persistence");
    check(loaded.outputFeature().id.toInt() == 1, "output persistence");
    loaded.parameter("cube.size").set(9);
    loaded.recompute();
    near(loaded.result().volume(), 729);
    check(loaded.undo(), "loaded named edit undo");
    loaded.recompute();
    near(loaded.result().volume(), 512);
    loaded.close();
    document.close();

    final plate = EditableMountingPlate();
    final encoded = DocumentCodec.encode(plate.document);
    final restored = DocumentCodec.decode(encoded);
    check(restored.namedParameters().length == 7, "plate dimensions persisted");
    final restoredOutline = cast(restored.featureAt(0), SketchFeature);
    final restoredFinish = cast(restored.outputFeature(), FilletFeature);
    restored.parameter("plate.width").set(100);
    restored.parameter("plate.depth").set(60);
    restored.parameter("holes.spacingX").set(70);
    restored.parameter("holes.spacingY").set(40);
    restored.recompute();
    near(restoredOutline.width.value, 100);
    check(restoredFinish.selection != null && restoredFinish.selection.expectedCount == 4,
      "recorded selector persistence");
    near(restored.result().volume(), (100 * 60 - (4 - Math.PI) * 4 - 36 * Math.PI) * 6);
    check(restored.undo(), "last named edit undo");
    restored.recompute();
    near(restored.parameter("holes.spacingY").value, 30);
    restored.close();
    plate.close();

    var rejected = false;
    final builder = DocumentBuilder();
    try {
      builder.unsupported("variable-radius fillet");
    } catch (error:Exception) {
      final failure = cast(error, ParametricError);
      rejected = failure.message.contains("cannot be recorded");
    }
    check(rejected, "unsupported operation rejection");
    builder.close();

    rejected = false;
    try {
      DocumentBuilder.build(value -> {
        value.dimension("unused", 1);
      });
    } catch (_:Exception) {
      rejected = true;
    }
    check(rejected, "unbound dimension rejection");

    final arbitraryDirection = DocumentBuilder.build(value -> {
      final amount = value.dimension("amount", 5);
      final radius = value.dimension("radius", 2);
      final circle = value.circle(radius);
      value.extrude(circle, amount, Vector(1, 0, 1));
    });
    near(arbitraryDirection.result().volume(), Math.PI * 4 * 5 / Math.sqrt(2));
    arbitraryDirection.close();

    var failedBuilder:Null<DocumentBuilder> = null;
    try {
      DocumentBuilder.build(value -> {
        failedBuilder = value;
        value.unsupported("test operation");
      });
    } catch (_:Exception) {
      // Expected failure; the next assertion checks that failedBuilder was closed.
    }
    var closedRejected = false;
    try {
      final closedBuilder:DocumentBuilder = failedBuilder ?? throw Exception("Missing closed builder");
      closedBuilder.dimension("late", 1);
    } catch (_:Exception) {
      closedRejected = true;
    }
    check(closedRejected, "failed builder cleanup");
    timeline();
  }

  /** Labels, groups, plain-number dimensions and face ownership through a cut. */
  static function timeline():Void {
    final document = DocumentBuilder.build(builder -> {
      final size = builder.length("block", 10);
      final body = builder.label(builder.box(size, size, size), "Block");
      var cut:Null<Feature> = null;
      builder.group("Holes", () -> {
        final tool = builder.label(builder.translate(builder.label(builder.cylinder(2.0, 12.0), "Drill"), 5, 5, -1),
          "Drill placed");
        cut = builder.label(builder.subtract(body, tool), "Drill the block");
      });
      final builtCut = cut;
      if (builtCut == null) throw "RecordingBuilderSmoke: expected cut feature";
      builder.output(builtCut);
    });
    check(document.namedParameters().length == 1, "plain numbers add no named parameters");
    final rows = TimelineModel.of(document);
    check(rows.length == 4, "one timeline row per feature");
    check(rows[0].label == "Block" && rows[0].group == "" && rows[0].parent == -1, "base step is top level");
    check(rows[1].group == "Holes" && rows[1].parent == rows[3].id, "tool belongs to the cut that applies it");
    check(rows[2].parent == rows[3].id, "placed tool belongs to the cut");
    check(rows[3].label == "Drill the block" && rows[3].parent == -1, "cut is a top-level step");
    check(rows[3].faces.length == 1, "the cut owns the bore wall");
    check(rows[0].faces.length == 6, "the block keeps its six faces");
    var seen = 0;
    for (row in rows) seen += row.faces.length;
    check(seen == document.result().subshapeCount(CadKit.ShapeKind.Face), "every output face has one owner");
    final reloaded = DocumentCodec.decode(DocumentCodec.encode(document));
    final reloadedRows = TimelineModel.of(reloaded);
    check(reloadedRows[3].label == "Drill the block" && reloadedRows[1].group == "Holes",
      "labels and groups survive a reload");
    reloaded.close();
    rollback(document);
    document.close();
  }

  static function close(actual:Float, expected:Float):Void {
    check(Math.abs(actual - expected) < 1e-3, "rollback volume " + actual + " / " + expected);
  }

  /** The marker leaves later steps out of recompute, shows the earlier shape, and is view state only. */
  static function rollback(document:Document):Void {
    close(document.result().volume(), 1000 - Math.PI * 4 * 10);
    document.rollTo(0);
    check(document.rollbackIndex == 0, "marker set");
    document.recompute();
    close(document.displayedShape().volume(), 1000);
    final shown = document.displayedFeature();
    if (shown == null) throw "a feature is shown";
    check(shown.label == "Block", "the block is shown");
    final rows = TimelineModel.of(document);
    check(!rows[0].rolledBack && rows[1].rolledBack && rows[3].rolledBack, "rows after the marker are rolled back");
    check(rows[0].faces.length == 6 && rows[3].faces.length == 0, "faces follow the shown shape");
    // An edit while rolled back is evaluated once the marker passes it.
    document.parameter("block").set(12);
    document.recompute();
    close(document.displayedShape().volume(), 1728);
    var rejected = false;
    try document.add(BlockFeature.corner(1, 1, 1)) catch (_:ParametricError) rejected =
      true;
    check(rejected, "features cannot be added while rolled back");
    document.rollTo(-1);
    document.recompute();
    close(document.result().volume(), 1728 - Math.PI * 4 * 11);
    check(document.rollbackIndex == -1 && !TimelineModel.of(document)[3].rolledBack, "marker cleared");
    document.rollTo(document.featureCount() - 1);
    check(document.rollbackIndex == -1, "the last index means the whole history");
    var outOfRange = false;
    try document.rollTo(99) catch (_:ParametricError) outOfRange = true;
    check(outOfRange, "marker range is checked");
  }
}
