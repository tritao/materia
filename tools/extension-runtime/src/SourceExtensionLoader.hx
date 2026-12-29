package materia.extensions.runtime;

import haxeon.plugins.PluginManifest;
import haxeon.plugins.PluginOrder;
import materia.component.commands.ExtensionCatalog;
import std.Exception;
import std.collections.ReadonlyArray;
import std.fs.Path;

/**
 * Discovers, validates (`apiVersion` + topological `dependsOn`), and loads user-authored `.hx` Materia extensions
 * (both `<dir>/plugin.json` packages and standalone `*.hx` files) into an `ExtensionCatalog`.
 */
class SourceExtensionLoader {
  /** Compiles and loads one declarative `PluginManifest` after checking API version compatibility. */
  public static function loadManifest(manifest:PluginManifest,
      ?stdlibPath:String):Result<SourceMateriaExtension, String> {
    if (PluginOrder.checkApiVersion(manifest, SourceExtensionHost.API_VERSION) is Err(err)) return Err(err);
    try {
      return Ok(SourceMateriaExtension(manifest, stdlibPath));
    } catch (error:Exception) {
      return Err('Failed to load extension "${manifest.id}": ${error.message}');
    }
  }

  /** Compiles and loads a single `.hx` extension file. */
  public static function loadFile(path:Path, ?stdlibPath:String):Result<SourceMateriaExtension, String> {
    return loadManifest(PluginManifest.fromSourceFile(path.toString(), SourceExtensionHost.API_VERSION), stdlibPath);
  }

  /**
   * Discovers all manifests at `path` (a single `.hx`, a `plugin.json`, a plugin folder, or a directory of plugins),
   * validates API versions, topologically orders dependencies BEFORE compiling, and loads them in order.
   */
  public static function loadPath(path:Path,
      ?stdlibPath:String,
      ?existingCatalog:ExtensionCatalog):Result<Array<SourceMateriaExtension>, String> {
    final manifests = PluginManifest.discoverPath(path.toString(), SourceExtensionHost.API_VERSION)?;
    for (manifest in manifests) {
      if (PluginOrder.checkApiVersion(manifest, SourceExtensionHost.API_VERSION) is Err(err)) return Err(err);
    }
    final ordered = switch PluginOrder.resolveManifests(manifests,
      id -> existingCatalog != null && existingCatalog.has(id)) {
        case Ok(list): list;
        case Err(err): return Err(err.describe());
      };
    return loadManifests(ordered, stdlibPath);
  }

  /** Compiles and loads an already-ordered batch of manifests, disposing earlier ones if a later load fails. */
  public static function loadManifests(manifests:ReadonlyArray<PluginManifest>,
      ?stdlibPath:String):Result<Array<SourceMateriaExtension>, String> {
    final loaded:Array<SourceMateriaExtension> = [];
    for (manifest in manifests) {
      switch loadManifest(manifest, stdlibPath) {
        case Ok(ext):
          loaded.push(ext);
        case Err(message):
          for (existing in loaded) existing.dispose();
          return Err(message);
      }
    }
    return Ok(loaded);
  }

  /** Returns `catalog` with every loaded `SourceMateriaExtension` registered in dependency order. */
  public static function registerInto(catalog:ExtensionCatalog,
      extensions:Array<SourceMateriaExtension>):ExtensionCatalog {
    return catalog.withAll([for (ext in extensions) ext]);
  }
}
