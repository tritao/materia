package materia.cad.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.material.MaterialDef;

/** A session's shared `CompiledBlueprintCache`, disposed with `DocumentSessionSurface.resources`. */
final class SharedBlueprintCacheRef implements std.Disposable {
  public final cache:CompiledBlueprintCache = CompiledBlueprintCache(128);

  public function new() {}

  public function dispose():Void cache.dispose();
}

/** CAD resources that a document session shares between its documents and kits. */
class CadSessionSlots {
  public static final BLUEPRINT_CACHE = ExtensionKey<SharedBlueprintCacheRef>("cad.shared-blueprint-cache",
    raw -> raw as? SharedBlueprintCacheRef);

  /** The session's compile cache, created on first use. */
  @:borrowed public static function blueprintCache(session:DocumentSessionSurface):CompiledBlueprintCache
    return session.resources.getOrCreate(BLUEPRINT_CACHE, () -> SharedBlueprintCacheRef()).cache;

  /** Materials the document defines besides the standard ones; null for a document that defines none. */
  public static function materials(session:DocumentSessionSurface):Null<Array<MaterialDef>>
    return (session as? AssemblyDocumentSurface)?.customMaterials;
}
