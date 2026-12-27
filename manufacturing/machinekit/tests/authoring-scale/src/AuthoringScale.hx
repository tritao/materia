import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import machinekit.assembly.MotorPlate;
import machinekit.authoring.RecipeContract;
import machinekit.authoring.RecipeDocument;
import machinekit.document.MachineKitDocuments;
import machinekit.motion.NemaStepper;
import machinekit.standard.SocketHeadCapScrew;

/** One fresh host process per size. Keep the accepted CAD alive while staging its replacement. */
class AuthoringScale {
  static function source(count:Int):String {
    final lines =
      ['assembly "Mount array" {
      version = 1
      recipe "motor" "machinekit.motion.nema-stepper" #b1 { version = 1 }
      recipe "plate" "machinekit.assembly.motor-plate" #b2 { version = 1 }
      recipe "screw" "machinekit.standard.socket-head-cap-screw" #b3 { version = 1 }
      motorType "NEMA 17" #a1 { model = "17HS19-1684S1" }
      plateType "Carrier" #a2 { motor = motorType.id_a1.model thickness = 6mm }
      screwType "M3" #a3 { size = "M3" length = plateType.id_a2.thickness + 4mm }'];
    final mounts = (count / 6).toInt();
    for (i in 0...mounts) {
      final x = (i % 50) * 100;
      final y = (i / 50).toInt() * 100;
      lines.push('motor "Drive $i" #c${i}1 { type = "a1" }');
      lines.push('plate "Plate $i" #c${i}2 { type = "a2" }');
      lines.push('placement #e${i}1 { member = "c${i}1" x = ${x}mm y = ${y}mm }');
      lines.push('fixedMate #d${i}1 { parent = "c${i}1" parentConnector = "mountFace" child = "c${i}2" childConnector = "motor" }');
      for (j in 1...5) {
        lines.push('screw "Screw $i-$j" #c${i}${j+2} { type = "a3" }');
        lines.push('fixedMate #d${i}${j+1} { parent = "c${i}2" parentConnector = "bolt$j" child = "c${i}${j+2}" childConnector = "head" }');
      }
    }
    for (i in 0...(count % 6)) {
      lines.push('screw "Spare $i" #f${i}1 { type = "a3" }');
      lines.push('placement #f${i}2 { member = "f${i}1" x = ${i * 20}mm y = -100mm }');
    }
    lines.push("}");
    return lines.join("\n");
  }

  static function verify(cad:Document, count:Int, thickness:Int, local:Bool):Void {
    final mounts = (count / 6).toInt();
    final ids = new Map<String, Bool>();
    var instances = 0;
    for (element in cad.allElements()) {
      if (element.kind == "instance") {
        final instance = cast(element, InstanceElement);
        final tag = instance.property(RecipeDocument.occurrenceProperty) ?? throw new Exception("Missing occurrence");
        final id = cast(tag.value, String);
        if (ids.exists(id)) throw new Exception("Duplicate occurrence " + id);
        ids.set(id, true);
        instances++;
        if (id.startsWith("c") && id.endsWith("1")) {
          final expected = local && id == "c01" ? "17HS08-1004S" : "17HS19-1684S1";
          if (instance.resolvedToken("model") != expected) throw new Exception("Stale motor " + id);
        }
        if (id.endsWith("2") && instance.resolved("thickness") != thickness) throw new Exception("Stale plate " + id);
        if (!id.startsWith("c") || (!id.endsWith("1") && !id.endsWith("2"))) {
          if (instance.resolved("length") != thickness + 4) throw new Exception("Stale screw " + id);
          if (id.startsWith("c") && Math.abs(instance.connector("tip").location.plane.origin.z + 4) > 1e-6)
            throw new Exception("Screw lost engagement " + id);
        }
      }
    }
    if (instances != count
      || cad.allRelationships().length != mounts * 5) {
      throw new Exception("Incorrect assembly counts");
    }
    final lines = MachineKitDocuments.bom(cad).lines();
    final quantities = [for (line in lines) line.quantity];
    quantities.sort((a, b) -> std.Comparison.compare(a, b));
    final expected = local && mounts > 1 ? [1, mounts - 1, mounts, count - 2 * mounts] : [
      mounts,
      mounts,
      count - 2 * mounts
    ];
    if (quantities.join(",") != expected.join(",")) throw new Exception("Incorrect BOM");
    println('verified members=$instances mates=${mounts*5} definitions=${cad.allDefinitions().length} evaluations=${cad.definitionEvaluationCount} bom=${quantities.join(",")}');
  }

  static function elapsed(label:String, start:Float):Void {
    println(label + "_ms=" + Math.round((std.time.Clock.unixTime() - start) * 1000));
  }

  static function measured<T>(label:String, start:Float, result:Result<T, String>):T {
    elapsed(label, start);
    return switch result {
      case Ok(value): value;
      case Err(reason): throw new Exception(label + " failed: " + reason);
    };
  }

  public static function main():Void {
    final args = std.process.Environment.arguments();
    final count = args.length == 0 ? 100 : Int.parse(args[0]).unwrap();
    if (count < 6) throw new Exception("Provide an occurrence count of at least six");
    final local = args.contains("--local");
    println("occurrences=" + count + " expected_mates=" + (count / 6).toInt() * 5 + " edit="
      + (local ? "local" : "shared"));
    final binding = RecipeContract.compileAssembly([
      "plate" => MotorPlate.recipeType(),
      "motor" => NemaStepper.namedRecipeType(),
      "screw" => SocketHeadCapScrew.recipeType()
    ]).unwrap();
    final input = source(count);
    println("source_bytes=" + input.byteLength());
    final start = std.time.Clock.unixTime();
    final initial = measured("load", start, RecipeDocument.load(binding, input));
    final project = std.time.Clock.unixTime();
    final cad = measured("project", project, initial.project());
    defer cad.close();
    final inspect = std.time.Clock.unixTime();
    verify(cad, count, 6, false);
    elapsed("verify", inspect);
    final edit = std.time.Clock.unixTime();
    final next = measured("edit", edit, local
      ? initial.edit("c01", ["model" => Text("17HS08-1004S")])
      : initial.edit("a2", ["thickness" => Number(8, "length")]));
    final regen = std.time.Clock.unixTime();
    final replacement = measured("regenerate", regen, next.project());
    defer replacement.close();
    final validate = std.time.Clock.unixTime();
    verify(replacement, count, local ? 6 : 8, local);
    elapsed("reverify", validate);
    if (args.contains("--replay")) {
      // Stage the same snapshot again while keeping one accepted CAD document live.
      cad.close();
      final replay = std.time.Clock.unixTime();
      final rebuilt = measured("replay", replay, next.project());
      defer rebuilt.close();
      verify(rebuilt, count, local ? 6 : 8, local);
    }
    println("PASS");
  }
}
