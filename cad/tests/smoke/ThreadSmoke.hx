import CadKit;
import materia.cad.Geometry;
import materia.cad.Shape;
import materia.cad.modeling.Axis;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.cad.threads.Threads;

class ThreadSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function near(value:Float, expected:Float):Void check(Math.abs(value - expected) < 1e-5,
    'thread: expected $expected, got $value');

  public static function main():Void run();
  public static function run():Void {
    final spec = ThreadSpec("M6", 6, 1, {internal: true});
    near(spec.mating().externalMinorDiameter(), 4.773131);
    var internalRootRejected = false;
    try spec.externalMinorDiameter() catch (_:Exception) internalRootRejected = true;
    check(internalRootRejected, "only an external ISO metric thread has this basic minor-diameter envelope");
    final top = SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1);
    final d = Document();
    final plate = d.add(BlockFeature.corner(60, 40, 30));
    final a = d.add(HoleFeature.tapped(plate, {selection: top, xDirection: Vector.X(), x: -15, y: 0}, "blind",
      5, 25, spec, 20));
    final b = d.add(HoleFeature.tapped(plate, {selection: top, xDirection: Vector.X(), x: 0, y: 0}, "blind",
      5, 25, spec, 12));
    final plain = d.add(HoleFeature.plain(plate, {selection: top, xDirection: Vector.X(), x: 15, y: 0}, "blind",
      5, 25));
    final cutA = d.add(BooleanFeature(plate, a, BooleanOperation.Cut));
    final cutB = d.add(BooleanFeature(cutA, b, BooleanOperation.Cut));
    final cut = d.add(BooleanFeature(cutB, plain, BooleanOperation.Cut));
    d.setOutput(cut);
    d.recompute();
    final initial = Threads.ofShape(d.result());
    check(initial.length == 2, "only two equal-diameter holes have threads");
    near(initial[0].length, 20);
    near(initial[1].length, 12);
    near(initial[0].frame.origin.z, 30);
    near(initial[0].frame.normal.z, -1);
    final originalName = initial[0].attribute.faceName;
    a.x.set(-12);
    d.recompute();
    final moved = Threads.ofShape(d.result());
    check(moved[0].attribute.faceName == originalName, "position edit preserves named thread");
    near(moved[0].frame.origin.x, initial[0].frame.origin.x + 3);
    final restored = DocumentCodec.decode(DocumentCodec.encode(d));
    final saved = Threads.ofShape(restored.result());
    near(saved[0].length, 20);
    near(saved[1].length, 12);
    check(saved[0].attribute.spec.matches(spec), "thread specification survives saved feature");
    restored.close();
    d.close();

    final patterned = Document();
    final target = patterned.add(BlockFeature.corner(40, 40, 8));
    final tool = patterned.add(HoleFeature.tapped(target, {selection: top, xDirection: Vector.X(), x: 0, y: 0},
      "through-all", 5, 1, spec, 20));
    final pattern = patterned.add(LinearPatternFeature(tool, 2, 12, Vector.X(), 2, 12, Vector.Y()));
    final finalCut = patterned.add(BooleanFeature(target, pattern, BooleanOperation.Cut));
    patterned.setOutput(finalCut);
    patterned.recompute();
    final threads = Threads.ofShape(patterned.result());
    check(threads.length == 4, "four patterned threads retain separate names");
    for (thread in threads) near(thread.length, 8);
    check(threads[0].attribute.faceName != threads[1].attribute.faceName, "pattern names distinguish instances");
    final transformed = Location.translation(Vector(10,
      20, 30)).compose(Location.rotation(Axis.Y(), Math.PI / 2)).apply(patterned.result());
    final placed = Threads.ofShape(transformed);
    near(placed[0].length, 8);
    near(placed[0].frame.normal.x, -1);
    transformed.close();
    patterned.close();

    final shank = Part.cylinderSpan(3, -40, 0);
    final external = Threads.attach(shank.shape, "cyl.side", spec.mating(), AxisMaximum, 18, 22);
    final externalThreads = Threads.ofShape(external);
    near(externalThreads[0].frame.origin.z, -22);
    near(externalThreads[0].length, 18);
    check(externalThreads[0].partial, "partial shank retains plain upper length");
    final cutterBase = Part.box(20, 20, 30);
    final cutter = cutterBase.translated(Vector(0, 0, -10));
    cutterBase.close();
    final shortened = external.cut(cutter.shape);
    near(Threads.ofShape(shortened)[0].frame.origin.z, -22);
    final splitBase = Part.box(20, 20, 4);
    final splitTool = splitBase.translated(Vector(0, 0, -32));
    splitBase.close();
    final split = external.cut(splitTool.shape);
    final splitThreads = Threads.ofShape(split);
    check(splitThreads.length == 2, "split named face carries clipped thread intervals");
    near(splitThreads[0].length + splitThreads[1].length, 14);
    final mirrored = external.mirror(Geometry.vec3(0, 0, 0), Vector.Z().native());
    final mirrorThread = Threads.ofShape(mirrored)[0];
    near(mirrorThread.frame.origin.z, 22);
    near(mirrorThread.frame.normal.z, 1);
    check(mirrorThread.attribute.spec.hand == RightHand, "manufacturing mirror retains specified hand");
    mirrored.close();
    split.close();
    splitTool.close();
    shortened.close();
    cutter.close();
    external.close();
    shank.close();

    final cone = Part.revolve([{r: 0.0, z: 0.0}, {r: 3.0, z: 0.0}, {r: 4.0, z: 10.0}, {r: 0.0, z: 10.0}]);
    final coneNames:Array<String> = [];
    for (index in 0...cone.shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = cone.shape.subshape(CadKit.ShapeKind.Face, index);
      coneNames.push(face.surfaceKind() == CadKit.SurfaceKind.Cone ? "thread-wall" : "");
      face.close();
    }
    final namedCone = cone.shape.withElementNames(CadKit.ShapeKind.Face, coneNames);
    final threadedCone = Threads.attach(namedCone, "thread-wall", spec.mating(), AxisMinimum, 7);
    near(Threads.ofShape(threadedCone)[0].length, 7);
    threadedCone.close();
    namedCone.close();
    cone.close();
    var missing = false;
    final simple = Shape.cylinder(3, 10);
    try Threads.attach(simple, "missing-wall", spec, AxisMinimum) catch (_:Exception) missing = true;
    check(missing, "missing name reports instead of matching radius");
    simple.close();

    final stock = Part.box(20, 20, 10);
    final boreBase = Threads.tappedBore(spec, 5, 10);
    final bore = boreBase.translated(Vector(0, 0, 10));
    boreBase.close();
    final tapped = stock.subtract(bore);
    final larger = Part.cylinderSpan(4, -1, 11);
    final removed = tapped.subtract(larger);
    check(Threads.of(removed).length == 0, "proven deleted thread is removed, never reassigned");
    removed.close();
    larger.close();
    tapped.close();
    bore.close();
    stock.close();
    var rejected = false;
    try HoleFeature(plate,
      {selection: top, xDirection: Vector.X(), x: 0, y: 0, offset: 0, flipped: false},
      "counterbore",
      "blind",
      5,
      {
        depth: 10,
        recessDiameter: 9,
        recessDepth: 2,
        includedAngle: Math.PI / 2,
        thread: spec,
        threadDepth: 5
      }) catch (_:Exception) rejected = true;
    check(rejected, "counterbored tapped hole rejected");
    println("Named thread tests passed");
  }
}
