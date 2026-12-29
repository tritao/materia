package materia.component.extensions;

import std.collections.ReadonlyArray;

/** Why extensions cannot be composed. */
enum ExtensionOrderError {
  MissingId;
  MissingDependency(extensionId:String, dependencyId:String);
  /** The ids along the cycle, which starts and ends with the same one. */
  DependencyCycle(path:ReadonlyArray<String>);

  public function describe():String return switch this {
    case MissingId: "An extension needs a non-empty id";
    case MissingDependency(extensionId, dependencyId):
      'Extension "$extensionId" depends on "$dependencyId", which is neither composed already nor added with it';
    case DependencyCycle(path): 'Extensions depend on each other: ${path.join(" -> ")}';
  }
}

/** Dependency ordering shared by the headless `ExtensionCatalog` and the editor's `EditorPluginBundle`. */
class ExtensionOrder {
  /**
   * The new ones of `extensions`, each after those it depends on and otherwise in the order given, so a list already
   * in a valid order keeps it. Leaves out an extension whose id is composed already or came earlier in the list.
   */
  public static function resolve<T>(extensions:ReadonlyArray<T>, manifestOf:(T) -> ExtensionManifest,
      isComposed:(String) -> Bool):Result<Array<T>, ExtensionOrderError> {
    final pending = Map<String, {extension:T, manifest:ExtensionManifest}>();
    for (extension in extensions) {
      final manifest = manifestOf(extension);
      if (manifest.id == "") return Err(MissingId);
      if (!isComposed(manifest.id) && !pending.exists(manifest.id))
        pending.set(manifest.id, {extension: extension, manifest: manifest});
    }

    final ordered:Array<T> = [];
    final placed = Map<String, Bool>();
    final path:Array<String> = [];
    function place(entry:{extension:T, manifest:ExtensionManifest}):Result<Void, ExtensionOrderError> {
      final id = entry.manifest.id;
      if (placed.exists(id)) return Ok();
      final start = path.indexOf(id);
      if (start >= 0) return Err(DependencyCycle(path.slice(start).concat([id])));
      path.push(id);
      for (dependency in entry.manifest.dependsOn) {
        if (isComposed(dependency)) continue;
        final needed = pending.get(dependency);
        if (needed == null) return Err(MissingDependency(id, dependency));
        _ = try place(needed);
      }
      _ = path.pop();
      placed.set(id, true);
      ordered.push(entry.extension);
      return Ok();
    }
    for (entry in pending) _ = try place(entry);
    return Ok(ordered);
  }
}
