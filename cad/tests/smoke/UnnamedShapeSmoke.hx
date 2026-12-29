import CadKit;
import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.modeling.GeometryNamingMode;
import materia.cad.modeling.GeometryNamingMode.GeometryNamingPolicy;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;

/**
  Shapes without names: booleans, multi-tool cuts, placements and clones of unnamed shapes stay unnamed (their faces answer
  only weak index names), a boolean with one named input still names its result, and shape bytes keep the state.
 */
class UnnamedShapeSmoke {
  public static function run():Void {
    final before = CadKit.resourceCountsGetChecked();
    namingPolicy();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(), "the naming policy leaks no OCCT handles");
    final a = Shape.box(10, 10, 10);
    final b = moved(Shape.box(10, 10, 10), 5);
    final named = a.fuse(b);
    check(strongCount(named) > 0, "a fuse of named boxes names its faces");

    final bareA = a.withoutNames();
    final bareB = b.withoutNames();
    check(bareA.key != null && bareA.key != a.key, "dropping names is its own keyed construction");
    check(strongCount(bareA) == 0, "a shape without names answers only weak names");
    final bare = bareA.fuse(bareB);
    check(strongCount(bare) == 0, "a fuse of unnamed shapes is unnamed");
    check(Math.abs(bare.volume() - named.volume()) < 1e-6, "dropping names keeps the geometry");

    final mixed = bareA.fuse(b);
    check(strongCount(mixed) > 0, "a fuse with a named input names its result");

    // A general fuse of several unnamed shapes is unnamed and the same solid as fusing them in pairs.
    final c = moved(Shape.box(10, 10, 10), 15);
    final bareC = c.withoutNames();
    final many = bareA.fuseMany([bareB, bareC]);
    final pairs = bareA.fuse(bareB);
    final pairwise = pairs.fuse(bareC);
    check(many.isUnnamed() && strongCount(many) == 0, "a general fuse of unnamed shapes is unnamed");
    check(Math.abs(many.volume() - pairwise.volume()) < 1e-6 && many.subshapeCount(CadKit.ShapeKind.Solid) == 1,
      "a general fuse is the pairwise fuse");
    check(!named.isUnnamed() && bare.isUnnamed(), "shapes report whether they carry names");
    final namedParts = [
      materia.cad.modeling.Part(a.cloneShape()),
      materia.cad.modeling.Part(b.cloneShape()),
      materia.cad.modeling.Part(c.cloneShape())
    ];
    final namedFuse = materia.cad.modeling.Part.fuseAll(namedParts);
    check(!namedFuse.shape.isUnnamed() && strongCount(namedFuse.shape) > 0, "fusing named parts keeps their names");
    for (part in namedParts) part.close();
    namedFuse.close();
    for (shape in [c, bareC, many, pairs, pairwise]) shape.close();

    final tool = moved(Shape.cylinder(2, 30), 0);
    final bareTool = tool.withoutNames();
    final cut = bare.cutMany([bareTool]);
    check(strongCount(cut) == 0, "a cut of unnamed shapes by unnamed tools is unnamed");

    final placed = moved(bare.cloneShape(), 20);
    check(strongCount(placed) == 0, "a placed unnamed shape is unnamed");
    final placedNamed = moved(named.cloneShape(), 20);
    check(strongCount(placedNamed) > 0, "a placed named shape keeps its names");

    // Every transform keeps the state, the history-keeping ones (what Part.translated uses) included.
    final transforms = [
      bare.translate(Vector(1, 2, 3).native()),
      bare.mirror(Vector().native(), Vector.X().native()),
      shapeOf(bare.translateOperation(Vector(1, 2, 3).native())),
      shapeOf(bare.rotateOperation(Vector.Z().native(), 0.5)),
      shapeOf(bare.mirrorOperation(Vector().native(), Vector.X().native()))
    ];
    for (shape in transforms) check(strongCount(shape) == 0, "a transformed unnamed shape is unnamed");
    final translatedNamed = named.translate(Vector(1, 2, 3).native());
    check(strongCount(translatedNamed) > 0, "a transformed named shape keeps its names");
    // Naming an unnamed shape explicitly names it: its faces carry the tag (over weak index names) and its bytes hold them.
    final unstamped = materia.cad.modeling.Part(bare.cloneShape());
    final stamped = unstamped.named("body");
    unstamped.close();
    for (name in stamped.shape.elementNames(CadKit.ShapeKind.Face))
      check(name.startsWith("body:"), 'a stamped face is named under its tag: $name');
    check(stamped.shape.toBytes().length > bare.toBytes().length, "a stamped shape's bytes hold its names");

    final bytes = bare.toBytes();
    final restored = Shape.fromBytes(bytes);
    // Written again, a restored unnamed shape has the same bytes: no names were attached on the way.
    check(restored.toBytes().compare(bytes) == 0, "shape bytes keep a shape unnamed");
    check(bytes.length < named.toBytes().length, "an unnamed shape's bytes hold no names");

    for (shape in [
      a,
      b,
      named,
      bareA,
      bareB,
      bare,
      mixed,
      tool,
      bareTool,
      cut,
      placed,
      placedNamed,
      restored,
      translatedNamed
    ]) {
      shape.close();
    }
    for (shape in transforms) shape.close();
    stamped.close();
  }

  /** `GeometryNamingPolicy`: each mode's names, ownership of the input, and which bodies get which. */
  static function namingPolicy():Void {
    check(GeometryNamingPolicy.forBody(true) == Authorable, "an exported body is authorable");
    check(GeometryNamingPolicy.forBody(false, true) == Authorable, "a referred-to body is authorable");
    check(GeometryNamingPolicy.forBody(true, true) == Authorable, "an exported, referred-to body is authorable");
    check(GeometryNamingPolicy.forBody(false) == DisplayOnly, "an unreferenced construction body is display-only");

    final box = Shape.box(10, 10, 10);
    final names = box.elementNames(CadKit.ShapeKind.Face).join(",");
    final kept = GeometryNamingPolicy.applyToShape(box, Authorable);
    check(kept == box && !box.isClosed() && kept.elementNames(CadKit.ShapeKind.Face).join(",") == names,
      "authorable hands the shape back with its names");
    final bare = GeometryNamingPolicy.applyToShape(kept, DisplayOnly);
    check(box.isClosed(), "display-only closes the named input");
    check(bare.isUnnamed() && strongCount(bare) == 0, "a display-only shape carries no names");
    final tool = GeometryNamingPolicy.applyToShape(moved(Shape.box(10, 10, 10), 5), DisplayOnly);
    final fused = bare.fuse(tool);
    check(fused.isUnnamed(), "booleans of display-only shapes take the unnamed path");
    for (shape in [bare, tool, fused]) shape.close();

    final part = materia.cad.modeling.Part.box(10, 10, 10);
    final keptPart = GeometryNamingPolicy.applyToPart(part, Authorable);
    check(keptPart == part && strongCount(keptPart.shape) > 0, "authorable hands the part back with its names");
    final barePart = GeometryNamingPolicy.applyToPart(keptPart, DisplayOnly);
    check(part.shape.isClosed() && barePart.shape.isUnnamed(), "display-only replaces the part with a bare one");
    barePart.close();
  }

  static function shapeOf(operation:materia.cad.Operation):Shape {
    final result = operation.resultShape();
    operation.close();
    return result;
  }

  static function moved(shape:Shape, x:Float):Shape {
    final result = Location(Plane(Vector(x, 0, 0), Vector.X(), Vector.Z())).apply(shape);
    shape.close();
    return result;
  }

  static function strongCount(shape:Shape):Int {
    var count = 0;
    for (name in shape.elementNames(CadKit.ShapeKind.Face)) {
      if (ElementNames.isStrong(name)) count++;
    }
    return count;
  }

  static function check(ok:Bool, message:String):Void if (!ok) throw message;
}
