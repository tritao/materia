package materia.component.extensions;

import haxeon.plugins.PluginOrder;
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
    final entries = [for (extension in extensions) {extension: extension, manifest: manifestOf(extension)}];
    return switch PluginOrder.resolve(entries, entry -> entry.manifest.id, entry -> entry.manifest.dependsOn,
      isComposed) {
        case Ok(ordered): Ok([for (entry in ordered) entry.extension]);
        case Err(MissingId): Err(MissingId);
        case Err(MissingDependency(extensionId, dependencyId)): Err(MissingDependency(extensionId, dependencyId));
        case Err(DependencyCycle(path)): Err(DependencyCycle(path));
      };
  }
}
