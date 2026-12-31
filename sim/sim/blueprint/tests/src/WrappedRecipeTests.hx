import materia.cad.authoring.CadPartFormatProvider;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.component.ComponentRegistry;
import materia.machine.document.RecipeBlueprintAdapter;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.HexBolt;
import materia.machine.standard.StandardComponents;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import std.expression.Value;

/** MachineKit recipes wrapped as ADR-006 blueprints open in `BlueprintAssemblySession` as solids. */
class WrappedRecipeTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function wrappedRecipesAreSolids():Void {
    final registry = ComponentRegistry(CadPartFormatProvider());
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
    final provider = RecipeBlueprintAdapter.externalSolidProvider(StandardComponents.registry());
    final session = BlueprintAssemblySession(null, null, null, cache, provider);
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
    wrappedRecipesAreSolids();
  }
}
