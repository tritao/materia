package materia.cad.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.material.MaterialDef;

/** Non-disposable handle to a session's shared `CompiledBlueprintCache` (owned and disposed by the session). */
final class SharedBlueprintCacheRef {
  public function new(public final cache:CompiledBlueprintCache) {}
}

/** Non-disposable provider exposing a document session's custom materials without coupling `cad-ui` to `app`. */
final class CustomMaterialsRef {
  public function new(public final read:() -> Null<Array<MaterialDef>>) {}
}

/**
 * Slots of `DocumentSessionSurface.extensions` holding CAD-shared session resources without
 * transferring disposal ownership into `ExtensionMap.clear()`.
 */
class CadSessionSlots {
  public static final BLUEPRINT_CACHE = ExtensionKey<SharedBlueprintCacheRef>("cad.shared-blueprint-cache",
    raw -> raw as? SharedBlueprintCacheRef);
  public static final CUSTOM_MATERIALS = ExtensionKey<CustomMaterialsRef>("cad.custom-materials",
    raw -> raw as? CustomMaterialsRef);

  public static function bindBlueprintCache(session:DocumentSessionSurface, cache:CompiledBlueprintCache):Void
    session.extensions.set(BLUEPRINT_CACHE, SharedBlueprintCacheRef(cache));

  @:borrowed public static function blueprintCache(session:DocumentSessionSurface):Null<CompiledBlueprintCache>
    return session.extensions.get(BLUEPRINT_CACHE)?.cache;

  public static function bindMaterials(session:DocumentSessionSurface,
      escaping read:() -> Null<Array<MaterialDef>>):Void
    session.extensions.set(CUSTOM_MATERIALS, CustomMaterialsRef(read));

  public static function materials(session:DocumentSessionSurface):Null<Array<MaterialDef>>
    return session.extensions.get(CUSTOM_MATERIALS)?.read();
}
