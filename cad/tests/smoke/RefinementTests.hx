import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.cad.threads.Threads;

class RefinementTests {
  static function check(value:Bool, label:String):Void {
    if (!value) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void {
    check(Math.abs(a - b) < 0.000001, label);
  }
  static function invariant(a:Part, b:Part):Void {
    check(b.valid() && b.solidCount() == a.solidCount(), "Validity and solid count");
    near(a.volume(), b.volume(), "Volume");
    near(a.shape.area(), b.shape.area(), "Area");
    final ab = a.shape.bounds();
    final bb = b.shape.bounds();
    var x = ab.get_min();
    var y = bb.get_min();
    near(x.get_x(), y.get_x(), "Min X");
    near(x.get_y(), y.get_y(), "Min Y");
    near(x.get_z(), y.get_z(), "Min Z");
    x = ab.get_max();
    y = bb.get_max();
    near(x.get_x(), y.get_x(), "Max X");
    near(x.get_y(), y.get_y(), "Max Y");
    near(x.get_z(), y.get_z(), "Max Z");
  }
  public static function main():Void {
    final a = Part.box(10, 10, 10);
    final raw = Part.box(10, 10, 10);
    final b = raw.translated(Vector(5, 0, 0));
    raw.close();
    final joined = Part.fuseAll([a, b]);
    final labels = [for (i in 0...joined.shape.subshapeCount(Face)) 'mount-face-$i'];
    final named = Part(joined.shape.withElementNames(Face, labels));
    final refined = named.refined();
    invariant(named, refined);
    check(refined.shape.subshapeCount(Face) == 6, "Coplanar faces merged to six box faces");
    check(named.shape.subshapeCount(Face) > 6, "Source remains unrefined");
    final names = refined.shape.elementNames(Face);
    final aliases = refined.shape.elementAliases(Face);
    for (name in named.shape.elementNames(Face)) {
      var found = names.contains(name);
      for (list in aliases) {
        if (list.contains(name)) found = true;
      }
      check(found, 'Merged face reference lost: $name');
    }
    final again = refined.refined();
    invariant(refined, again);
    check(again.shape.subshapeCount(Edge) == refined.shape.subshapeCount(Edge), "Idempotent edge count");
    check(std.json.Json.print(std.json.JsonValue.List([for (name in again.shape.elementNames(Face))
      std.json.JsonValue.Text(name)])) == std.json.Json.print(std.json.JsonValue.List([for (name in names)
      std.json.JsonValue.Text(name)])),
      "Stable repeated face names");
    final path = "/tmp/cadkit-refinement-roundtrip.step";
    refined.exportStep(path);
    final imported = Part(Shape.importStep(path));
    invariant(refined, imported);
    std.fs.Files.delete(path).unwrap();
    // Refine a primitive threaded cylinder through the operation's metadata path.
    final cylinder = Part.cylinder(3, 10);
    final faceNames = cylinder.shape.elementNames(Face);
    var wall = "";
    for (i in 0...faceNames.length) {
      final face = cylinder.shape.subshape(Face, i);
      if (face.surfaceKind() == Cylinder) wall = faceNames[i];
      face.close();
    }
    final thread = Threads.attach(cylinder.shape, wall, ThreadSpec("M6", 6, 1), AxisMinimum, 8);
    final finished = thread.refined();
    check(finished.threadedFaces().length == 1, "Thread interval survives refinement");
    final threadLength = finished.threadedFaces()[0].length;
    if (threadLength == null) throw "Thread interval lost its length";
    near(threadLength, 8, "Thread length");
    // Separate bodies stay separate, even when their planes share a domain.
    final distant = a.translated(Vector(30, 0, 0));
    final compound = Part(Shape.compound([a.shape, distant.shape]));
    final separated = compound.refined();
    invariant(compound, separated);
    check(separated.solidCount() == 2, "No cross-solid joining");
    separated.close();
    compound.close();
    distant.close();
    finished.close();
    thread.close();
    cylinder.close();
    imported.close();
    again.close();
    refined.close();
    named.close();
    joined.close();
    b.close();
    a.close();
    println("Refinement passed: geometry, naming aliases, idempotence, source ownership, STEP roundtrip, threads, separate solids");
  }
}
