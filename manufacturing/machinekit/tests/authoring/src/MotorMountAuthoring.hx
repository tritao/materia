import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import machinekit.assembly.MotorPlate;
import machinekit.authoring.RecipeContract;
import machinekit.authoring.RecipeDocument;
import machinekit.component.MachineComponent;
import machinekit.document.MachineKitDocuments;
import machinekit.document.MachineKitRecipes;
import machinekit.motion.NemaStepper;
import machinekit.standard.SocketHeadCapScrew;

class MotorMountAuthoring {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw new Exception(message);
  }

  static function binding():RecipeContract return RecipeContract.compileAssembly([
    "plate" => MotorPlate.recipeType(), "motor" => NemaStepper.namedRecipeType(),
    "screw" => SocketHeadCapScrew.recipeType()
  ]).unwrap();

  static function verify(cad:Document, model:String, thickness:Float):Void {
    final motor = NemaStepper.model(model);
    final plate = new MotorPlate(motor, thickness);
    final screw = plate.mountScrew();
    final parts = new Map<String, InstanceElement>();
    for (element in cad.allElements()) {
      if (element.kind == "instance") {
        final tag = element.property(RecipeDocument.occurrenceProperty) ?? throw new Exception("Missing identity");
        final id = cast(tag.value, String);
        check(!parts.exists(id), "Duplicate member " + id);
        parts.set(id, cast(element, InstanceElement));
      }
    }
    function part(id:String):InstanceElement return parts.get(id) ?? throw new Exception("Missing member " + id);
    function equivalent(id:String, expected:MachineComponent):Void {
      final instance = part(id);
      final actual = MachineKitRecipes.component(instance);
      final recipe = expected.componentType() ?? throw new Exception("Expected a recipe");
      check(actual.componentType() == recipe && actual.materialId == expected.materialId
        && actual.bom.partNumber == expected.bom.partNumber
        && recipe.bomKey(actual.values()) == recipe.bomKey(expected.values()), "Recipe mismatch on " + id);
      final volume = expected.geometry().volume();
      check(volume > 0 && Math.abs(instance.shape().volume() - volume) < volume * 1e-6, "Geometry mismatch on " + id);
    }
    check([for (id in parts.keys()) id].length == 6 && cad.allRelationships().length == 5, "Mixed assembly topology");
    equivalent("c1", motor);
    equivalent("c2", plate);
    for (i in 1...5) {
      final id = "c" + (i + 2);
      equivalent(id, screw);
      final head = part(id).connector("head").location.plane.origin;
      final tip = part(id).connector("tip").location.plane.origin;
      final hole = part("c1").connector("bolt" + i).location.plane.origin;
      check(Math.abs(head.x - hole.x) < 1e-6 && Math.abs(head.y - hole.y) < 1e-6
        && Math.abs(head.z - hole.z - thickness) < 1e-6 && Math.abs(tip.z - hole.z + 4) < 1e-6,
        "Misaligned screw " + id);
    }
    final bom = MachineKitDocuments.bom(cad);
    check(bom.lines().length == 3 && bom.quantity(motor.bom.partNumber) == 1
      && bom.quantity(plate.bom.partNumber) == 1 && bom.quantity(screw.bom.partNumber) == 4, "Mixed BOM grouping");
  }

  @:access(machinekit.authoring.RecipeDocument)
  static function projectionLifetime(contract:RecipeContract, source:String):Void {
    final original = RecipeDocument.load(contract, source).unwrap();
    final edited = original.edit("a2", ["thickness" => Number(8, "length")]).unwrap();
    check(original.pendingAssembly != null && edited.pendingAssembly != null
      && original.pendingAssembly != edited.pendingAssembly, "Candidates must own separate validated graphs");

    // Substitute a graph with a broken part. A retry must rebuild from the still-valid source.
    final broken = std.document.Document
      .parse('assembly "Broken" { version = 1 linkedPart "Broken" #c9 { document = "b9" } }').unwrap();
    edited.pendingAssembly = RecipeDocument.loadRegistered(broken, ["b9" => "part {"]).unwrap().pendingAssembly;
    final issues:Array<componentkit.ComponentDiagnostic> = [];
    check(edited.project(issues).isErr() && issues.length == 1 && issues[0].code == "assembly.part",
      "First projection bypassed the prepared assembly");
    check(edited.pendingAssembly == null && original.pendingAssembly != null,
      "Failed export leaked or consumed another graph");
    final retry = edited.project().unwrap();
    defer retry.close();
    verify(retry, "17HS19-1684S1", 8);

    final first = original.project().unwrap();
    defer first.close();
    check(original.pendingAssembly == null, "Export retained the assembly in history");
    final second = original.project().unwrap();
    defer second.close();
    first.close();
    verify(second, "17HS19-1684S1", 6);
    check(original.pendingAssembly == null && edited.pendingAssembly == null, "Replay retained a rebuilt graph");
  }

  public static function run():Void {
    final source = Embed.text("../motor-mount.hxon");
    final contract = binding();
    MotorMountValidation.run(contract, source);
    projectionLifetime(contract, source);
    final start = std.time.Clock.unixTime();
    final initial = RecipeDocument.load(contract, source).unwrap();
    final loaded = std.time.Clock.unixTime();
    final cad = initial.project().unwrap();
    defer cad.close();
    final projected = std.time.Clock.unixTime();
    final thicker = initial.edit("a2", ["thickness" => Number(8, "length")]).unwrap();
    final edited = std.time.Clock.unixTime();
    final next = thicker.project().unwrap();
    defer next.close();
    final regenerated = std.time.Clock.unixTime();
    println('Motor mount ms load=${(loaded-start)*1000} project=${(projected-loaded)*1000} edit=${(edited-projected)*1000} regenerate=${(regenerated-edited)*1000}');
    verify(cad, "17HS19-1684S1", 6);
    verify(next, "17HS19-1684S1", 8);
    cad.close();
    next.close();

    final replaced = thicker.edit("a1", ["model" => Text("17HS08-1004S")]).unwrap();
    final fresh = RecipeDocument.load(binding(), replaced.document.source).unwrap();
    final restored = fresh.project().unwrap();
    defer restored.close();
    verify(restored, "17HS08-1004S", 8);
    check(fresh.inspect("c3", "length").unwrap().formula
      && fresh.values("c2").unwrap().token("motor") == "17HS08-1004S",
      "Cross-recipe expressions lost");
    check(initial.inspect("c1", "model").unwrap().spec.hints.choices.contains("17HS08-1004S")
      && initial.inspect("c3", "size").unwrap().spec.hints.choices.contains("M3"), "Wrong catalog metadata");
    check(initial.edit("a3", ["length" => Number(7, "length")]).isErr(), "Formula overwritten");
    check(initial.edit("a3", ["model" => Text("17HS08-1004S")]).isErr(), "Foreign field accepted");
    check(initial.edit("a1", ["model" => Text("invalid")]).isErr(), "Invalid motor accepted");
    check(initial.edit("a2", ["thickness" => Number(0, "length")]).isErr(), "Invalid plate accepted");
    final fork = initial.makeUnique("c3", "aa", "Independent").unwrap();
    check(fork.inspect("c3", "length").unwrap().source.match(Inherited("aa"))
      && fork.inspect("c4", "length").unwrap().source.match(Inherited("a3")), "Mixed type fork lost identity");
    function reject(before:String, after:String):Void {
      check(source.contains(before) && RecipeDocument.load(contract, source.replace(before, after)).isErr(),
        "Expected rejection for " + before);
    }
    reject('type = "a3"', 'type = "a1"');
    reject('recipe "motor" "machinekit.motion.nema-stepper" #b1 { version = 1 }', "");
    reject('recipe "plate"', 'recipe "plate" "machinekit.assembly.motor-plate" #ff { version = 1 } recipe "plate"');
    reject('recipe "plate"', 'recipe "unknown"');
    reject("machinekit.motion.nema-stepper", "machinekit.assembly.motor-plate");
    reject("#b2 { version = 1", "#b2 { version = 2");
    reject('childConnector = "head"', 'childConnector = "mountFace"');
    check(RecipeContract.compileAssembly(["fixedMate" => MotorPlate.recipeType()]).isErr(), "Reserved alias accepted");
    check(RecipeContract.compileAssembly(["x" => MotorPlate.recipeType(),
      "xType" => NemaStepper.namedRecipeType()]).isErr(),
      "Overlapping recipe aliases accepted");
    println("Mixed HXON motor mount and direct MachineKit parity passed");
  }
}
