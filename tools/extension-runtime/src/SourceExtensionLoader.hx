package materia.extensions.runtime;

import haxeon.plugins.PluginBatchLoader;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.PluginOrder;
import materia.cad.blueprint.commands.ExtensionCatalog;
import std.Exception;
import std.collections.ReadonlyArray;
import std.fs.Path;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Result of fault-isolated discovery and loading of the user's headless extensions directory. */
struct HeadlessUserExtensionsResult {
  /** Extensions that compiled and initialized cleanly. */
  public final extensions:Array<SourceMateriaExtension>;

  /** Non-fatal startup diagnostics for manifests that failed validation or compilation. */
  public final diagnostics:Array<String>;
}

/**
 * Discovers, target-filters (`"headless"`), validates (`apiVersion` + topological `dependsOn`), and loads
 * user-authored `.hx` Materia extensions (`plugin.toml`, `haxeon.toml [plugin]`, or standalone `*.hx`)
 * into an `ExtensionCatalog`.
 */
class SourceExtensionLoader {
  /** Target identifier matched against manifest `targets` for headless / MCP runtime extensions. */
  public static inline final TARGET = "headless";

  /** Compiles and loads one declarative `PluginManifest` after checking API version compatibility. */
  public static function loadManifest(manifest:PluginManifest, ?stdlibPath:String,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>):Result<SourceMateriaExtension, String> {
    if (PluginOrder.checkApiVersion(manifest, SourceExtensionHost.API_VERSION) is Err(err)) return Err(err);
    try {
      return Ok(SourceMateriaExtension(manifest, stdlibPath, domainServices));
    } catch (error:Exception) {
      return Err('Failed to load extension "${manifest.id}": ${error.message}');
    }
  }

  /** Compiles and loads a single `.hx` extension file. */
  public static function loadFile(path:Path, ?stdlibPath:String,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>):Result<SourceMateriaExtension, String> {
    return loadManifest(PluginManifest.fromSourceFile(path.toString(), SourceExtensionHost.API_VERSION), stdlibPath,
      domainServices);
  }

  /**
   * Discovers manifests at `path` compatible with `"headless"` (skipping editor-only manifests), validates API
   * versions, topologically orders dependencies BEFORE compiling, and loads them with atomic rollback.
   */
  public static function loadPath(path:Path, ?stdlibPath:String, ?existingCatalog:ExtensionCatalog,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>):Result<Array<SourceMateriaExtension>, String> {
    return loadPaths([path], stdlibPath, existingCatalog, domainServices);
  }

  /**
   * Discovers manifests across all `paths` compatible with `"headless"`, validates API versions and global
   * cross-directory `dependsOn` order BEFORE compiling, and loads them with atomic rollback.
   */
  public static function loadPaths(paths:ReadonlyArray<Path>, ?stdlibPath:String,
      ?existingCatalog:ExtensionCatalog,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>):Result<Array<SourceMateriaExtension>, String> {
    return PluginBatchLoader.loadPaths([for (p in paths) p.toString()], SourceExtensionHost.API_VERSION,
      id -> existingCatalog != null && existingCatalog.has(id),
      manifest -> loadManifest(manifest, stdlibPath, domainServices), ext -> ext.dispose(), TARGET);
  }

  /** Compiles and loads an already-ordered batch of manifests, disposing earlier ones if a later load fails. */
  public static function loadManifests(manifests:ReadonlyArray<PluginManifest>, ?stdlibPath:String,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>):Result<Array<SourceMateriaExtension>, String> {
    return PluginBatchLoader.loadManifests(manifests, SourceExtensionHost.API_VERSION,
      manifest -> loadManifest(manifest, stdlibPath, domainServices), ext -> ext.dispose());
  }

  /** Returns `catalog` with every loaded `SourceMateriaExtension` registered in dependency order. */
  public static function registerInto(catalog:ExtensionCatalog,
      extensions:Array<SourceMateriaExtension>):ExtensionCatalog {
    return catalog.withAll([for (ext in extensions) ext]);
  }

  /**
   * Default user extensions directory: `MATERIA_EXTENSIONS_DIR` if set, otherwise
   * `<configurationDirectory>/Materia/extensions` (shared with the desktop editor).
   */
  public static function defaultUserDirectory():Null<Path> {
    final directory = PluginBatchLoader.userPluginsDirectory("Materia", "MATERIA_EXTENSIONS_DIR", "extensions");
    return directory == null ? null : Path.of(directory);
  }

  /**
   * Discovers and loads `"headless"` extensions from `directory` (or `defaultUserDirectory()`), isolating
   * per-extension failures into `diagnostics` so one broken user extension never blocks headless startup.
   */
  public static function loadUserDirectory(?directory:Path, ?stdlibPath:String, ?existingCatalog:ExtensionCatalog,
      ?alreadyLoadedIds:ReadonlyArray<String>,
      ?domainServices:ReadonlyArray<ServiceMethodInfo>):HeadlessUserExtensionsResult {
    final targetDir = directory ?? defaultUserDirectory();
    final result = PluginBatchLoader.loadDirectoryFaultIsolated(targetDir?.toString(), SourceExtensionHost.API_VERSION,
      id -> isKnownId(id, existingCatalog, alreadyLoadedIds),
      manifest -> loadManifest(manifest, stdlibPath, domainServices), TARGET);
    return HeadlessUserExtensionsResult(result.loaded, result.diagnostics);
  }

  static function isKnownId(id:String, existingCatalog:Null<ExtensionCatalog>,
      alreadyLoadedIds:Null<ReadonlyArray<String>>):Bool {
    if (existingCatalog != null && existingCatalog.has(id)) return true;
    return alreadyLoadedIds != null && alreadyLoadedIds.contains(id);
  }
}
