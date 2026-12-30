package materia.extensions.runtime;

import haxeon.plugins.PluginBatchLoader;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.PluginOrder;
import materia.component.commands.ExtensionCatalog;
import std.Exception;
import std.collections.ReadonlyArray;
import std.fs.Path;

/**
 * Discovers, target-filters (`"headless"`), validates (`apiVersion` + topological `dependsOn`), and loads
 * user-authored `.hx` Materia extensions (`plugin.toml`, `haxeon.toml [plugin]`, or standalone `*.hx`)
 * into an `ExtensionCatalog`.
 */
class SourceExtensionLoader {
  /** Target identifier matched against manifest `targets` for headless / MCP runtime extensions. */
  public static inline final TARGET = "headless";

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
   * Discovers manifests at `path` compatible with `"headless"` (skipping editor-only manifests), validates API
   * versions, topologically orders dependencies BEFORE compiling, and loads them with atomic rollback.
   */
  public static function loadPath(path:Path, ?stdlibPath:String,
      ?existingCatalog:ExtensionCatalog):Result<Array<SourceMateriaExtension>, String> {
    return loadPaths([path], stdlibPath, existingCatalog);
  }

  /**
   * Discovers manifests across all `paths` compatible with `"headless"`, validates API versions and global
   * cross-directory `dependsOn` order BEFORE compiling, and loads them with atomic rollback.
   */
  public static function loadPaths(paths:ReadonlyArray<Path>, ?stdlibPath:String,
      ?existingCatalog:ExtensionCatalog):Result<Array<SourceMateriaExtension>, String> {
    return PluginBatchLoader.loadPaths([for (p in paths) p.toString()], SourceExtensionHost.API_VERSION,
      id -> existingCatalog != null && existingCatalog.has(id), manifest -> loadManifest(manifest, stdlibPath),
      ext -> ext.dispose(), TARGET);
  }

  /** Compiles and loads an already-ordered batch of manifests, disposing earlier ones if a later load fails. */
  public static function loadManifests(manifests:ReadonlyArray<PluginManifest>,
      ?stdlibPath:String):Result<Array<SourceMateriaExtension>, String> {
    return PluginBatchLoader.loadManifests(manifests, SourceExtensionHost.API_VERSION,
      manifest -> loadManifest(manifest, stdlibPath), ext -> ext.dispose());
  }

  /** Returns `catalog` with every loaded `SourceMateriaExtension` registered in dependency order. */
  public static function registerInto(catalog:ExtensionCatalog,
      extensions:Array<SourceMateriaExtension>):ExtensionCatalog {
    return catalog.withAll([for (ext in extensions) ext]);
  }
}
