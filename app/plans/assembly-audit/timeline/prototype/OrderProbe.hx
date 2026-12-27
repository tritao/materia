import cadkit.modeling.AssemblyMateSolver;
import cadkit.modeling.Plane;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.Placement;
import machinekit.authoring.CoaxialMate;
import machinekit.authoring.RecipeDocument;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import std.document.Document;

/** Audit probe: what block order and block IDs mean in a recipe assembly. Reads sources, writes nothing. */
class OrderProbe {
  static final lug = Embed.text("../../../../../core/cadkit/examples/lug.part.hxon");
  static final base =
    'assembly "Order" {
  version = 1
  linkedPart "Base" #c1 { document = "b1" }
  linkedPart "Pinned" #c2 { document = "b1" }
  linkedPart "Stacked" #c3 { document = "b1" }
  linkedPart "Top" #c4 { document = "b1" }
  placement #d1 { member = "c1" x = 25mm yaw = 15deg }
  placement #d2 { member = "c3" x = 90mm y = 70mm }
}';

  static function parse(source:String):Document return switch Document.parse(source) {
    case Ok(value): value;
    case Err(problem): throw new Exception(problem.describe(source));
  };

  static function load(source:String):RecipeDocument
    return RecipeDocument.loadRegistered(parse(source), ["b1" => lug]).unwrap();

  /** Occurrence ID to origin and two axes, from the evaluated CAD document. */
  static function poses(source:RecipeDocument):Map<String, Array<Float>> {
    final cad = source.project().unwrap();
    defer cad.close();
    final result = new Map<String, Array<Float>>();
    for (element in cad.allElements()) {
      if (element.kind == "instance") {
        final key = element.property(RecipeDocument.occurrenceProperty) ?? throw new Exception("Missing occurrence");
        final p = cad.worldPlacement(cast(element, InstanceElement)).location.plane;
        result.set(cast(key.value, String), [
          p.origin.x,
          p.origin.y,
          p.origin.z,
          p.xDirection.x,
          p.xDirection.y,
          p.xDirection.z,
          p.normal.x,
          p.normal.y,
          p.normal.z
        ]);
      }
    }
    return result;
  }

  static function pick(source:RecipeDocument, id:String):CylinderPick {
    final cad = source.project().unwrap();
    defer cad.close();
    for (element in cad.allElements()) {
      if (element.kind == "instance") {
        final instance = cast(element, InstanceElement);
        final key = instance.property(RecipeDocument.occurrenceProperty);
        if (key == null || cast(key.value, String) != id) continue;
        final shape = instance.shape();
        for (face in 0...shape.faces().count()) {
          try return CoaxialMate.capture(id, shape, face) catch (_:Exception) {
            // Skip non-cylindrical faces while scanning for a cylinder on this occurrence.
          }
        }
      }
    }
    throw new Exception("No cylinder on #" + id);
  }

  static function difference(a:Map<String, Array<Float>>, b:Map<String, Array<Float>>):Float {
    var worst = 0.0, seen = 0;
    for (id => pose in a) {
      final other = b.get(id) ?? throw new Exception("Lost occurrence #" + id);
      for (i in 0...pose.length) worst = Math.max(worst, Math.abs(pose[i] - other[i]));
      seen++;
    }
    if (seen != [for (id in b.keys()) id].length) throw new Exception("Occurrence count changed");
    return worst;
  }

  static function order():Void {
    var source = load(base);
    source = source.constrainCylinders(pick(source, "c1"), pick(source, "c2")).unwrap();
    source = source.setOffset(source.coaxialMates()[0], 30, new Placement(Plane.XY())).unwrap();
    source = source.makeRevolute(source.coaxialMates()[0]).unwrap();
    source = source.setJointAngle(source.revoluteJoints()[0], 35).unwrap();
    final text = source.document.source.trim();
    source = load(text.substring(0, text.length - 1)
      + '  // Rides on the base, and its copies ride on it.
  faceMate #f1 { parent = "c1" child = "c3" axis = "z" side = "max" gap = 4mm }
  faceMate #f3 { parent = "c3" child = "c4" axis = "z" side = "max" gap = 2mm }
  linearPattern "Row" #f2 { seed = "c3" count = 4 dy = 60mm suppress = [2] }
}');
    final expected = poses(source);
    final blocks = source.document.roots[0].children;
    final count = blocks.length;
    println('order: $count blocks, ${[for (id in expected.keys()) id].length} occurrences');
    function report(name:String, permutation:Array<Int>):Void {
      final moved = source.document.reorderSiblings([for (i in permutation) blocks[i]]).unwrap();
      final again = load(moved.source);
      println('  $name [${[for (block in again.document.roots[0].children) block.id ?? "?"].join(" ")}]'
        + ' max pose difference ${difference(expected, poses(again))}');
    }
    report("authored", [for (i in 0...count) i]);
    report("reversed", [for (i in 0...count) count - 1 - i]);
    var seed = 7;
    for (sample in 0...10) {
      final left = [for (i in 0...count) i], next:Array<Int> = [];
      while (left.length > 0) {
        seed = (seed * 1103 + 12345) % 65536;
        final at = seed % left.length;
        next.push(left[at]);
        left.splice(at, 1);
      }
      report("shuffle " + (sample + 1), next);
    }
  }

  /** The editor allocates the first free suffix, so a removed ID names something else later. */
  static function reuse():Void {
    final first = load(base).constrainFace("c3", "c1", "z", 1, 4).unwrap();
    final released = first.releaseFace(first.faceMates()[0], 4).unwrap();
    final second = released.constrainFace("c2", "c1", "y", 1, 1).unwrap();
    println('reuse: #${first.faceMates()[0].id} drove #${first.faceMates()[0].child}, after release and insert '
      + '#${second.faceMates()[0].id} drives #${second.faceMates()[0].child}');
  }

  /** Deleting an occurrence stands in for suppressing it: which relation refuses, and how. */
  static function omit():Void {
    final source = load(base).constrainFace("c3", "c1", "z", 1, 4).unwrap();
    for (id in ["c1", "c2", "c3", "c4"]) {
      final block = source.document.byId(id) ?? throw new Exception("Missing block");
      switch source.document.restructure([Delete(block)], componentkit.ComponentContract.path) {
        case Err(problem): println('omit #$id: structure refuses: ${problem.message}');
        case Ok(next): switch RecipeDocument.loadRegistered(next, ["b1" => lug]) {
            case Ok(_): println('omit #$id: accepted');
            case Err(reason): println('omit #$id: contract refuses: $reason');
          }
      }
    }
  }

  /** Structural assemblies: with nothing grounded, the first root holds still. */
  static function ground():Void {
    function solve(ids:Array<String>, grounded:Null<String>):String {
      final definition:AssemblyDefinition = {
        schemaVersion: AssemblyDefinitionCodec.VERSION,
        id: "pair",
        lengthUnit: "mm",
        definitions: [{id: "part", connectors: [{name: "face", frame: AssemblyFrames.identity()}]}],
        occurrences: [for (id in ids) {
          id: id,
          definition: "part",
          initialPose: AssemblyFrames.translation(id == "a" ? 0 : 50, 0, 0),
          grounded: id == grounded
        }],
        joints: [],
        mates: [{
          id: "m",
          kind: AssemblyMateKind.Lock,
          first: "a",
          firstConnector: "face",
          second: "b",
          secondConnector: "face",
          axis: new AssemblyVector(0, 0, 1)
        }]
      };
      final result = AssemblyMateSolver.solve(definition);
      return '${result.status}, moves ${[for (root in result.rootPoses) '${root.occurrence} to x=${Math.round(root.pose.x)}'].join(", ")}';
    }
    println('ground: a,b ${solve(["a", "b"], null)}');
    println('ground: b,a ${solve(["b", "a"], null)}');
    println('ground: b,a with a grounded ${solve(["b", "a"], "a")}');
  }

  public static function main():Int {
    order();
    reuse();
    omit();
    ground();
    return 0;
  }
}
