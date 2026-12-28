package tests;

import app.project.ProjectDocumentSession;
import cadkit.parametric.CompiledBlueprintCache;
import cadkit.ui.HxonDocumentSession;
import componentkit.ComponentRegistry;
import machinekit.document.RecipeBlueprintAdapter;
import machinekit.standard.FlatWasher;
import machinekit.standard.HexBolt;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.InsertComponentOptions;
import simkit.blueprint.ui.BlueprintAssemblySession;
import std.expression.Value;
import std.fs.Files;

/**
 * Verifies that the legacy structural and recipe `.assembly.hxon` formats are retired, and that MachineKit recipes
 * wrapped as ADR-006 blueprints open in `BlueprintAssemblySession` as solids.
 */
class AssemblyContractTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function fails(action:() -> Void, expected:String):Void {
    var message = "";
    try action() catch (error:Exception) message = error.message;
    check(message.contains(expected), 'Expected "$expected", got "$message"');
  }

  static function retiredStructuralRejected():Void {
    final legacyStructural = 'assembly "Legacy" #a1 {\n  contract = "projectkit.structure"\n  version = 13\n'
      + '  occurrence "Base" #o1 { component = "base" }\n}\n';
    switch HxonDocumentSession.openSource(legacyStructural, "legacy.assembly.hxon") {
      case Ok(_): throw Exception("HxonDocumentSession must reject .assembly.hxon");
      case Err(reason): check(reason.contains("BlueprintAssemblySession"), reason);
    }
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    scoped var temp = std.fs.TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final legacyPath = dir + "/legacy.assembly.hxon";
    Files.writeText(dir + "/motor.assembly.hxon", Embed.text("../../../templates/motor.assembly.hxon")).unwrap();
    session.open(dir + "/motor.assembly.hxon");
    final accepted = session.blueprintAssembly ?? throw Exception("Missing assembly");
    final legacyRecipe = 'assembly "Legacy" #a1 { version = 1 linkedPart "Lug" #c1 { document = "b1" } }';
    final legacyComponents = 'components "machinekit.assembly.motor-plate" { version = 1 }';
    for (source in [legacyStructural, legacyRecipe, legacyComponents]) {
      Files.writeText(legacyPath, source).unwrap();
      fails(() -> session.open(legacyPath), "retired");
      check(session.blueprintAssembly == accepted && !accepted.closed && session.path == dir + "/motor.assembly.hxon"
        && !session.isDirty(), "A rejected document replaced the open one");
      check(Files.readText(legacyPath).unwrap() == source, "A rejected open rewrote the source");
    }
  }

  static function wrappedRecipesAreSolids():Void {
    final registry = ComponentRegistry();
    for (descriptor in RecipeBlueprintAdapter.wrapAll([FlatWasher.recipeType(), HexBolt.recipeType()]))
      registry.register(descriptor).unwrap();
    var source = 'assembly "Bolt And Washer" {\n  length_unit = "mm"\n}\n';
    function insert(component:String, id:String, inputs:Map<String, Value>):Void {
      source = ComponentAssembly.insertComponent(source, registry, component, id,
        InsertComponentOptions(id, null, null, null, null, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, inputs)).unwrap().source;
    }
    insert("machinekit.standard.flat-washer", "washer", ["size" => Text("M8")]);
    insert("machinekit.standard.hex-bolt", "bolt", ["size" => Text("M8"), "length" => Number(30.0, "length")]);

    final cache = CompiledBlueprintCache();
    defer cache.close();
    final session = BlueprintAssemblySession(null, null, null, cache, RecipeBlueprintAdapter.externalSolidProvider());
    defer session.close();
    session.open(source, registry).unwrap();
    for (id in ["washer", "bolt"]) {
      final compiled = session.compiled(id) ?? throw Exception("Missing solid of " + id);
      check(compiled.part.volume() > 0.0, "Empty solid of " + id);
    }
    // An edited input rebuilds the solid through the same provider.
    final before = session.compiled("bolt")?.part?.volume() ?? 0.0;
    check(session.setParameterFromText("bolt", "length", "50mm").unwrap(), "Recipe input edit refused");
    check((session.compiled("bolt")?.part?.volume() ?? 0.0) > before, "The edited bolt kept its old solid");
  }

  public static function run():Void {
    retiredStructuralRejected();
    wrappedRecipesAreSolids();
  }
}
