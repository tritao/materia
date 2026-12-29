import materia.cad.Shape;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.ReferencePlaneElement;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.recording.DocumentBuilder;

/** A solid placed in a frame, driven by named dimensions and by a datum frame. */
class PlaceFeatureSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "PlaceFeatureSmoke: " + message;
  }

  /** The box's eight corners taken through `frames` (innermost first), as min/max bounds. */
  static function expectedBounds(w:Float, d:Float, h:Float, frames:Array<Plane>):{min:Vector, max:Vector} {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (cx in [0.0, w]) {
      for (cy in [0.0, d]) {
        for (cz in [0.0, h]) {
          var p = Vector(cx, cy, cz);
          for (frame in frames) p = frame.toWorld(p);
          minX = Math.min(minX, p.x);
          minY = Math.min(minY, p.y);
          minZ = Math.min(minZ, p.z);
          maxX = Math.max(maxX, p.x);
          maxY = Math.max(maxY, p.y);
          maxZ = Math.max(maxZ, p.z);
        }
      }
    }
    return {min: Vector(minX, minY, minZ), max: Vector(maxX, maxY, maxZ)};
  }

  static function checkBounds(shape:Shape, expected:{min:Vector, max:Vector}, what:String):Void {
    final b = shape.bounds(), lo = b.get_min(), hi = b.get_max();
    final got = [lo.get_x(), lo.get_y(), lo.get_z(), hi.get_x(), hi.get_y(), hi.get_z()];
    final want = [expected.min.x, expected.min.y, expected.min.z, expected.max.x, expected.max.y, expected.max.z];
    for (i in 0...6) check(Math.abs(got[i] - want[i]) < 1e-6, '$what bound $i: ${got[i]} vs ${want[i]}');
  }

  static function output(document:Document):Shape {
    final shape = document.outputFeature().currentShape();
    if (shape == null) throw "PlaceFeatureSmoke: expected output shape";
    return shape;
  }

  public static function run():Void {
    // An axis permutation, as machine placements usually are: part x along world y, part z along world x.
    final turn = Plane(Vector(100, -20, 50), Vector(0, 1, 0), Vector(1, 0, 0));
    var box:Null<BlockFeature> = null;
    var placed:Null<PlaceFeature> = null;
    final document = DocumentBuilder.build(builder -> {
      final mountX = builder.length("mount.x", 100);
      final builtBox = builder.box(10, 20, 30);
      final builtPlaced = builder.place(builtBox, mountX, -20.0, 50.0, turn.xDirection, turn.normal);
      box = builtBox;
      placed = builtPlaced;
      builder.output(builtPlaced);
    });
    final capturedBox = box;
    if (capturedBox == null || placed == null) throw "PlaceFeatureSmoke: builder did not record";
    // BlockFeature's box spans [0, w] x [0, d] x [0, h] in its own frame.
    checkBounds(output(document), expectedBounds(10, 20, 30, [turn]), "placed box");
    check(Math.abs(output(document).volume() - 6000) < 1e-6, "volume kept");

    // Same result as placing the shape directly with Location, which PosedParts.moved uses today.
    final boxShape = capturedBox.currentShape();
    if (boxShape == null) throw "PlaceFeatureSmoke: expected box shape";
    final direct = Location(turn).applyOperation(boxShape);
    final directShape = direct.resultShape();
    checkBounds(directShape, expectedBounds(10, 20, 30, [turn]), "direct placement");
    directShape.close();
    direct.close();

    // A named dimension drives the origin.
    document.parameter("mount.x").set(140);
    document.recompute();
    final moved = Plane(Vector(140, -20, 50), turn.xDirection, turn.normal);
    checkBounds(output(document), expectedBounds(10, 20, 30, [moved]), "after mount.x = 140");

    // Round trip: same file again, same geometry, binding intact.
    final text = DocumentCodec.encode(document);
    document.close();
    final restored = DocumentCodec.decode(text);
    check(DocumentCodec.encode(restored) == text, "save after restore is identical");
    checkBounds(output(restored), expectedBounds(10, 20, 30, [moved]), "restored");
    restored.parameter("mount.x").set(0);
    restored.recompute();
    checkBounds(output(restored),
      expectedBounds(10, 20, 30, [Plane(Vector(0, -20, 50), turn.xDirection, turn.normal)]),
      "restored binding drives the origin");
    restored.close();

    // Relative to a datum frame: the solid follows when the datum moves, and the datum survives the round trip.
    final seat = Plane(Vector(0, 0, 637), Vector(0, -1, 0), Vector(0, 0, 1));
    final local = Plane(Vector(5, 0, 0), Vector(1, 0, 0), Vector(0, 0, 1));
    var datum:Null<ReferencePlaneElement> = null;
    final relative = DocumentBuilder.build(builder -> {
      final builtDatum = builder.datum("x-carriage seat", seat);
      datum = builtDatum;
      final body = builder.box(10.0, 20.0, 30.0);
      builder.output(builder.placeIn(body, local, builtDatum));
    });
    final capturedDatum = datum;
    if (capturedDatum == null) throw "PlaceFeatureSmoke: no datum";
    checkBounds(output(relative), expectedBounds(10, 20, 30, [local, seat]), "relative to the datum");
    final raised = Plane(Vector(0, 0, 700), seat.xDirection, seat.normal);
    relative.setReferencePlane(capturedDatum, raised);
    relative.recompute();
    checkBounds(output(relative), expectedBounds(10, 20, 30, [local, raised]), "follows the moved datum");
    final relativeText = DocumentCodec.encode(relative);
    relative.close();
    final relativeRestored = DocumentCodec.decode(relativeText);
    check(DocumentCodec.encode(relativeRestored) == relativeText, "datum document saves identically after restore");
    checkBounds(output(relativeRestored), expectedBounds(10, 20, 30, [local, raised]), "restored relative placement");
    relativeRestored.close();

    println("PlaceFeatureSmoke: placement, named origin and datum frames pass");
  }

  public static function main():Void run();
}
