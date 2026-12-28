import CadKit;
import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.Feature;
import cadkit.parametric.ParametricError;
import cadkit.parametric.RecomputeError;
import cadkit.parametric.ReferenceState;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.GridFeature;
import cadkit.parametric.features.LoftFeature;
import cadkit.parametric.features.OffsetFeature;
import cadkit.parametric.features.PlaceFeature;
import cadkit.parametric.features.PocketFeature;
import cadkit.parametric.features.PolylineFeature;
import cadkit.parametric.features.ProjectFeature;
import cadkit.parametric.features.ShellFeature;
import cadkit.parametric.features.SketchFeature;
import cadkit.parametric.features.SweepFeature;
import cadkit.parametric.features.WireFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;

class DocumentModelingSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function near(actual:Float, expected:Float):Void {
    check(Math.abs(actual - expected) < 0.00001, "document measurement mismatch " + actual + " / " + expected);
  }

  static function valid(shape:Shape):Void {
    check(CadKit.shapeValidChecked(shape.borrowHandle()) != 0, "invalid feature result");
  }

  static function shapeOf(feature:Feature):Shape {
    final shape = feature.currentShape();
    if (shape == null) throw "expected feature shape";
    return shape;
  }

  static function plateVolume(width:Float, depth:Float):Float {
    return (width * depth - (4 - Math.PI) * 4 - 36 * Math.PI) * 6;
  }

  /** An L-shaped profile of area 36 whose lines run counter-clockwise, or clockwise. */
  static function profile(clockwise:Bool):ConstrainedSketch {
    final corners = [[-4.0, -3.0], [4.0, -3.0], [4.0, 0.0], [0.0, 0.0], [0.0, 3.0], [-4.0, 3.0]];
    if (clockwise) corners.reverse();
    final sketch = ConstrainedSketch();
    for (i in 0...corners.length) {
      sketch.addPoint(SketchPoint("p" + i, corners[i][0], corners[i][1]));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
    }
    for (i in 0...corners.length)
      sketch.addEntity(SketchEntity.line("edge" + i, "p" + i, "p" + (i + 1) % corners.length));
    return sketch;
  }

  /** The volume a pocket removes from a 20 x 30 x 10 block, drawn on its `direction` face. */
  static function pocketed(clockwise:Bool, through:Bool, direction:Vector):Float {
    final document = Document();
    defer document.close();
    final block = document.add(BlockFeature.corner(20, 30, 10));
    final drawn = document.add(ConstrainedSketchFeature(profile(clockwise), {
      support: block,
      selection: SelectionRecipe("face", "plane", direction, "max", direction),
      xDirection: Vector.X()
    }));
    document.setOutput(document.add(through ? PocketFeature.throughAll(block, drawn)
      : PocketFeature.blind(block, drawn, 3)));
    document.recompute();
    valid(document.result());
    return 20 * 30 * 10 - document.result().volume();
  }

  /** A pocket goes into the solid whichever way round its outline was drawn. */
  static function pocketWinding():Void {
    for (direction in [Vector.Z(), Vector(0, 0, -1)]) {
      for (clockwise in [false, true]) {
        near(pocketed(clockwise, false, direction), 36 * 3);
        near(pocketed(clockwise, true, direction), 36 * 10);
      }
    }
  }

  public static function run():Void {
    pocketWinding();
    final document = Document();
    final disc = document.add(SketchFeature("circle", 2));
    final wire = document.add(WireFeature(disc));
    final top = document.add(PlaceFeature.offset(wire, 0, 0, 5));
    final loft = document.add(LoftFeature([wire, top]));
    final path = document.add(PolylineFeature([Vector(), Vector(0, 0, 5)]));
    final sweep = document.add(SweepFeature(disc, path));
    final offset = document.add(OffsetFeature(wire, 1));
    final target = document.add(SketchFeature("rectangle", 20, 20));
    final projected = document.add(ProjectFeature(top, target, Vector(0, 0, -1)));
    final box = document.add(BlockFeature.corner(10, 10, 10));
    final shell = document.add(ShellFeature(box,
      -1,
      SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1)));
    document.add(ChamferFeature(box,
      0.5,
      null,
      null,
      SelectionRecipe("edge", "line", Vector.Z(), "all", Vector.Z(), 4)));
    document.recompute();
    near(shapeOf(loft).volume(), 20 * Math.PI);
    near(shapeOf(sweep).volume(), 20 * Math.PI);
    near(shapeOf(shell).volume(), 424);
    check(loft.provenance != null && sweep.provenance != null && offset.provenance != null && shell.provenance != null,
      "operation provenance");
    check(projected.provenance == null, "projection must not invent history");
    for (i in 0...document.featureCount()) valid(shapeOf(document.featureAt(i)));
    final offsetEdge = shapeOf(offset).subshape(CadKit.ShapeKind.Edge, 0);
    near(offsetEdge.edgeLength(), 6 * Math.PI);
    offsetEdge.close();
    final projectionEdge = shapeOf(projected).subshape(CadKit.ShapeKind.Edge, 0);
    near(projectionEdge.edgeLength(), 4 * Math.PI);
    projectionEdge.close();
    var transaction = document.beginTransaction();
    disc.width.set(3);
    path.coordinate(1, 2).set(7);
    top.z.set(6);
    shell.thickness.set(-2);
    transaction.commit();
    document.recompute();
    near(shapeOf(loft).volume(), 54 * Math.PI);
    near(shapeOf(sweep).volume(), 63 * Math.PI);
    near(shapeOf(shell).volume(), 712);
    check(document.undo(), "advanced undo");
    document.recompute();
    near(shapeOf(loft).volume(), 20 * Math.PI);
    check(document.redo(), "advanced redo");
    document.recompute();
    near(shapeOf(sweep).volume(), 63 * Math.PI);
    final serialized = DocumentCodec.encode(document);
    final loaded = DocumentCodec.decode(serialized);
    check(loaded.featureCount() == document.featureCount(), "feature graph roundtrip");
    for (i in 0...document.featureCount()) {
      final original = shapeOf(document.featureAt(i));
      final restored = shapeOf(loaded.featureAt(i));
      valid(restored);
      near(restored.area(), original.area());
      near(restored.volume(), original.volume());
    }
    loaded.close();
    final committed = shapeOf(loft);
    final committedDisc = shapeOf(disc);
    var failed = false;
    transaction = document.beginTransaction();
    disc.width.set(4);
    offset.distance.set(0);
    transaction.commit();
    try {
      document.recompute();
    } catch (error:Exception) {
      final failure = cast(error, RecomputeError);
      failed = failure.feature.toInt() == offset.id.toInt();
    }
    check(failed && committed == loft.currentShape() && committedDisc == disc.currentShape() && !committed.isClosed(),
      "failed recompute preserves committed shapes");
    near(committed.volume(), 54 * Math.PI);
    near(committedDisc.area(), 9 * Math.PI);
    check(document.undo(), "failed parameter undo");
    document.recompute();
    valid(shapeOf(offset));
    final ambiguous = SelectionRecipe("face", "plane", Vector.Z(), "all", Vector.Z(), 1);
    var reported = false;
    try {
      final values = ambiguous.resolve(shapeOf(box));
      for (value in values) value.close();
    } catch (error:Exception) {
      final failure = cast(error, ParametricError);
      reported = failure.referenceState == ReferenceState.Ambiguous;
    }
    check(reported, "ambiguous selector must fail explicitly");
    final missing = SelectionRecipe("edge", "circle", null, "all", Vector.Z(), 1);
    reported = false;
    try {
      final values = missing.resolve(shapeOf(box));
      for (value in values) value.close();
    } catch (error:Exception) {
      final failure = cast(error, ParametricError);
      reported = failure.referenceState == ReferenceState.Unresolved;
    }
    check(reported, "missing selector must fail explicitly");
    document.close();

    final splitDocument = Document();
    final splitBase = splitDocument.add(BlockFeature.corner(10, 10, 10));
    final splitTool = splitDocument.add(BlockFeature.corner(2, 20, 20));
    final splitPlacement = splitDocument.add(PlaceFeature.offset(splitTool, 20, -5, -5));
    final splitCut = splitDocument.add(BooleanFeature(splitBase, splitPlacement, BooleanOperation.Cut));
    final splitFinish = splitDocument.add(FilletFeature(splitCut,
      0.5,
      null,
      null,
      SelectionRecipe("edge", "line", Vector.Z(), "all", Vector.Z(), 4)));
    final booleanShell = splitDocument.add(ShellFeature(splitCut,
      -1,
      SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1)));
    splitDocument.recompute();
    near(shapeOf(booleanShell).volume(), 424);
    final oldFinish = splitFinish.currentShape();
    splitPlacement.x.set(4);
    reported = false;
    try {
      splitDocument.recompute();
    } catch (error:Exception) {
      final failure = cast(error, RecomputeError);
      reported = failure.referenceState == ReferenceState.Ambiguous;
    }
    check(reported && oldFinish == splitFinish.currentShape(),
      "split topology must reject changed selection cardinality");
    check(splitDocument.undo(), "split undo");
    splitDocument.recompute();
    transaction = splitDocument.beginTransaction();
    splitTool.x.set(20);
    splitPlacement.x.set(-5);
    transaction.commit();
    reported = false;
    try {
      splitDocument.recompute();
    } catch (error:Exception) {
      final failure = cast(error, RecomputeError);
      reported = failure.referenceState == ReferenceState.Unresolved;
    }
    check(reported, "removed geometry must reject missing selections");
    check(splitDocument.undo(), "removed geometry undo");
    splitDocument.recompute();
    valid(shapeOf(splitFinish));
    splitDocument.close();

    final plate = EditableMountingPlate();
    near(shapeOf(plate.finish).volume(), plateVolume(80, 50));
    plate.resize(100, 60, 70, 40);
    near(shapeOf(plate.finish).volume(), plateVolume(100, 60));
    final holeFaces = shapeOf(plate.holes).faces();
    check(holeFaces.count() == 4, "grid face count");
    for (i in 0...holeFaces.count()) {
      final face = holeFaces.at(i);
      final center = face.center();
      near(Math.abs(center.get_x()), 35);
      near(Math.abs(center.get_y()), 20);
      face.close();
    }
    check(plate.document.undo(), "plate grouped undo");
    plate.document.recompute();
    near(plate.outline.width.value, 80);
    near(plate.holes.spacingX.value, 60);
    near(shapeOf(plate.finish).volume(), plateVolume(80, 50));
    check(plate.document.redo(), "plate grouped redo");
    plate.document.recompute();
    near(shapeOf(plate.finish).volume(), plateVolume(100, 60));
    final oldShape = plate.finish.currentShape();
    failed = false;
    try {
      plate.resize(-1, 60, 70, 40);
    } catch (_:Exception) {
      failed = true;
    }
    check(failed && plate.outline.width.value == 100 && oldShape == plate.finish.currentShape(),
      "failed edit rolls back parameters");
    final restored = DocumentCodec.decode(DocumentCodec.encode(plate.document));
    final restoredOutline = cast(restored.featureAt(0), SketchFeature);
    final restoredGrid = cast(restored.featureAt(2), GridFeature);
    final restoredFinish = cast(restored.featureAt(5), FilletFeature);
    check(restoredFinish.selection != null && restoredFinish.selection.expectedCount == 4,
      "selection recipe persistence");
    transaction = restored.beginTransaction();
    restoredOutline.width.set(120);
    restoredGrid.spacingX.set(90);
    transaction.commit();
    restored.recompute();
    near(shapeOf(restoredFinish).volume(), plateVolume(120, 60));
    check(restored.undo(), "loaded edit undo");
    restored.recompute();
    near(shapeOf(restoredFinish).volume(), plateVolume(100, 60));
    check(restored.redo(), "loaded edit redo");
    restored.recompute();
    near(shapeOf(restoredFinish).volume(), plateVolume(120, 60));
    restored.close();
    plate.close();
    // Serialized rules and dependencies must reject malformed input.
    failed = false;
    try {
      final bad = DocumentCodec.decode(serialized.replace('"position":"max"', '"position":"unknown"'));
      bad.close();
    } catch (_:Exception) {
      failed = true;
    }
    check(failed, "invalid serialized selector");
    failed = false;
    try {
      final bad = DocumentCodec.decode(serialized.replace('"sections":[2,3]', '"sections":[2,999]'));
      bad.close();
    } catch (_:Exception) {
      failed = true;
    }
    check(failed, "missing loft dependency");
  }
}
