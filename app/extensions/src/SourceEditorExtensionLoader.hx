package app.extensions;

import app.core.workbench.EditorPluginBundle;
import haxeon.plugins.PluginBatchLoader;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.PluginOrder;
import std.Exception;
import std.collections.ReadonlyArray;
import std.fs.Files;
import std.fs.Path;
import std.process.Environment;

/** Result of fault-isolated discovery and loading of the user's desktop extensions directory. */
struct UserExtensionsLoadResult {
  /** Extensions that compiled and initialized cleanly. */
  public final extensions:Array<SourceEditorExtension>;

  /** Non-fatal startup diagnostics for manifests that failed validation or compilation. */
  public final diagnostics:Array<String>;
}

/**
 * Discovers, target-filters (`"editor"`), validates (`apiVersion` + topological `dependsOn`), and loads
 * desktop `.hx` `SourceEditorExtension` packages (`plugin.toml`, `haxeon.toml [plugin]`, or standalone `.hx`)
 * into an `EditorPluginBundle`.
 */
class SourceEditorExtensionLoader {
  /** Target identifier matched against manifest `targets` for desktop editor extensions. */
  public static inline final TARGET = "editor";

  /** Compiles and loads one declarative `PluginManifest` after checking API version compatibility. */
  public static function loadManifest(manifest:PluginManifest,
      ?stdlibPath:String):Result<SourceEditorExtension, String> {
    if (PluginOrder.checkApiVersion(manifest, SourceEditorExtensionHost.API_VERSION) is Err(err)) return Err(err);
    try {
      return Ok(SourceEditorExtension(manifest, stdlibPath));
    } catch (error:Exception) {
      return Err('Failed to load editor extension "${manifest.id}": ${error.message}');
    }
  }

  /** Compiles and loads a single `.hx` editor extension file. */
  public static function loadFile(path:Path, ?stdlibPath:String):Result<SourceEditorExtension, String> {
    return loadManifest(PluginManifest.fromSourceFile(path.toString(), SourceEditorExtensionHost.API_VERSION),
      stdlibPath);
  }

  /**
   * Discovers manifests at `path` compatible with `"editor"` (skipping headless-only manifests), validates API
   * versions, topologically orders dependencies BEFORE compiling, and loads them with atomic rollback.
   */
  public static function loadPath(path:Path, ?stdlibPath:String,
      ?existingBundle:EditorPluginBundle):Result<Array<SourceEditorExtension>, String> {
    return loadPaths([path], stdlibPath, existingBundle);
  }

  /**
   * Discovers manifests across all `paths` compatible with `"editor"`, validates API versions and global
   * cross-directory `dependsOn` order BEFORE compiling, and loads them with atomic rollback.
   */
  public static function loadPaths(paths:ReadonlyArray<Path>, ?stdlibPath:String,
      ?existingBundle:EditorPluginBundle):Result<Array<SourceEditorExtension>, String> {
    return PluginBatchLoader.loadPaths([for (p in paths) p.toString()], SourceEditorExtensionHost.API_VERSION,
      id -> existingBundle != null && existingBundle.extensions().any(ext -> ext.id == id),
      manifest -> loadManifest(manifest, stdlibPath), ext -> ext.dispose(), TARGET);
  }

  /** Compiles and loads an already-ordered batch of manifests, disposing earlier ones if a later load fails. */
  public static function loadManifests(manifests:ReadonlyArray<PluginManifest>,
      ?stdlibPath:String):Result<Array<SourceEditorExtension>, String> {
    return PluginBatchLoader.loadManifests(manifests, SourceEditorExtensionHost.API_VERSION,
      manifest -> loadManifest(manifest, stdlibPath), ext -> ext.dispose());
  }

  /** Returns `bundle` with every loaded `SourceEditorExtension` composed in dependency order. */
  public static function applyTo(bundle:EditorPluginBundle,
      extensions:Array<SourceEditorExtension>):EditorPluginBundle {
    return bundle.withExtensions([for (ext in extensions) ext]);
  }

  /**
   * Default desktop user extensions directory: `MATERIA_EXTENSIONS_DIR` if set, otherwise
   * `<configurationDirectory>/Materia/extensions` (beside `Materia/workspace.json`).
   */
  public static function defaultUserDirectory():Null<Path> {
    final overridePath = Environment.variable("MATERIA_EXTENSIONS_DIR");
    if (overridePath != null && !overridePath.trim().isEmpty()) return Path.of(overridePath.trim());
    final configDir = Environment.configurationDirectory();
    return configDir?.join("Materia/extensions");
  }

  /**
   * Discovers and loads `"editor"` extensions from `directory` (or `defaultUserDirectory()`), isolating
   * per-extension failures into `diagnostics` so one broken user extension never blocks editor startup.
   */
  public static function loadUserDirectory(?directory:Path, ?stdlibPath:String, ?existingBundle:EditorPluginBundle,
      ?alreadyLoadedIds:ReadonlyArray<String>):UserExtensionsLoadResult {
    final targetDir = directory ?? defaultUserDirectory();
    if (targetDir == null) return UserExtensionsLoadResult([], []);
    final isDir = switch Files.metadata(targetDir) {
      case Ok(meta): meta.isDirectory();
      case Err(_): false;
    };
    if (!isDir) return UserExtensionsLoadResult([], []);

    final discovered = switch PluginManifest.discoverPathForTarget(targetDir.toString(), TARGET,
      SourceEditorExtensionHost.API_VERSION) {
        case Ok(list): list;
        case Err(err): return UserExtensionsLoadResult([], ['User extensions directory "$targetDir": $err']);
      };
    final diagnostics:Array<String> = [];
    final eligible:Array<PluginManifest> = [];
    for (manifest in discovered) {
      if (isKnownId(manifest.id, existingBundle, alreadyLoadedIds)) continue;
      switch PluginOrder.checkApiVersion(manifest, SourceEditorExtensionHost.API_VERSION) {
        case Ok(_): eligible.push(manifest);
        case Err(err): diagnostics.push(err);
      }
    }
    final ordered = switch PluginOrder.resolveManifests(eligible,
      id -> isKnownId(id, existingBundle, alreadyLoadedIds)) {
        case Ok(list): list;
        case Err(err):
          diagnostics.push('User extensions dependency error: ${err.describe()}');
          return UserExtensionsLoadResult([], diagnostics);
      };
    final loaded:Array<SourceEditorExtension> = [];
    final failedIds:Array<String> = [];
    for (manifest in ordered) {
      var missingDep:Null<String> = null;
      for (dep in manifest.dependsOn) {
        if (failedIds.contains(dep)) {
          missingDep = dep;
          break;
        }
      }
      if (missingDep != null) {
        failedIds.push(manifest.id);
        diagnostics.push('Skipped "${manifest.id}": dependency "$missingDep" failed to load');
        continue;
      }
      switch loadManifest(manifest, stdlibPath) {
        case Ok(ext):
          loaded.push(ext);
        case Err(err):
          failedIds.push(manifest.id);
          diagnostics.push(err);
      }
    }
    return UserExtensionsLoadResult(loaded, diagnostics);
  }

  static function isKnownId(id:String, existingBundle:Null<EditorPluginBundle>,
      alreadyLoadedIds:Null<ReadonlyArray<String>>):Bool {
    if (existingBundle != null && existingBundle.extensions().any(ext -> ext.id == id)) return true;
    return alreadyLoadedIds != null && alreadyLoadedIds.contains(id);
  }
}
