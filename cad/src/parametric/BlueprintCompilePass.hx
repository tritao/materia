package materia.cad.parametric;

import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.ExternalFeatureProvider;
import materia.component.ComponentRegistry;

/** What one compile call shares between the parts it compiles. `prototypes` borrows solids their users own. */
internal class BlueprintCompilePass {
  internal final prototypes:Map<String, CompiledBlueprint> = Map();
  final masters:Map<String, CompiledBlueprint> = Map();

  internal function new(public final registry:Null<ComponentRegistry>, public final assetStore:Null<AssetStore>,
      internal final cache:Null<CompiledBlueprintCache>,
      internal final externalFeature:Null<ExternalFeatureProvider>) {}

  /** The multi-body part kept under `key`, or else what `compile` makes. The cache or this pass owns it. */
  internal function master(key:String,
      compile:() -> Result<CompiledBlueprint, String>):Result<CompiledBlueprint, String> {
    final own = masters.get(key);
    if (own != null) return Ok(own);
    final cached = cache?.get(key);
    if (cached != null && !cached.isClosed()) {
      cache?.recordHits(1);
      return Ok(cached.borrowCompiled());
    }
    final compiled = try compile();
    final store = cache;
    if (store == null) {
      masters.set(key, compiled);
    } else {
      _ = store.absorb(key, compiled, true);
      // A cache full of pinned entries drops the newest one.
      if (compiled.part.shape.isClosed()) return Err("CompiledBlueprintCache has no room for a multi-body part");
    }
    return Ok(compiled);
  }

  internal function close():Void {
    for (compiled in masters) compiled.close();
  }
}
