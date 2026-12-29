package app.extensions;

import app.core.workbench.EditorPluginBundle;
import haxeon.plugins.PluginManifest;
import haxeon.plugins.PluginOrder;
import std.Exception;
import std.collections.ReadonlyArray;
import std.fs.Path;

/**
 * Discovers, validates (`apiVersion` + topological `dependsOn`), and loads desktop `.hx`
 * `SourceEditorExtension` packages (`plugin.toml`, `haxeon.toml [plugin]`, or standalone `.hx`)
 * into an `EditorPluginBundle`.
 */
class SourceEditorExtensionLoader {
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
   * Discovers all manifests at `path` (a single `.hx`, `plugin.toml`, `haxeon.toml` with `[plugin]`, or directory),
   * validates API versions, topologically orders dependencies BEFORE compiling, and loads them in order.
   */
  public static function loadPath(path:Path, ?stdlibPath:String,
      ?existingBundle:EditorPluginBundle):Result<Array<SourceEditorExtension>, String> {
    final manifests = PluginManifest.discoverPath(path.toString(), SourceEditorExtensionHost.API_VERSION)?;
    for (manifest in manifests) {
      if (PluginOrder.checkApiVersion(manifest, SourceEditorExtensionHost.API_VERSION) is Err(err)) return Err(err);
    }
    final ordered = switch PluginOrder.resolveManifests(manifests,
      id -> existingBundle != null && existingBundle.extensions().any(ext -> ext.id == id)) {
        case Ok(list): list;
        case Err(err): return Err(err.describe());
      };
    return loadManifests(ordered, stdlibPath);
  }

  /** Compiles and loads an already-ordered batch of manifests, disposing earlier ones if a later load fails. */
  public static function loadManifests(manifests:ReadonlyArray<PluginManifest>,
      ?stdlibPath:String):Result<Array<SourceEditorExtension>, String> {
    final loaded:Array<SourceEditorExtension> = [];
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

  /** Returns `bundle` with every loaded `SourceEditorExtension` composed in dependency order. */
  public static function applyTo(bundle:EditorPluginBundle,
      extensions:Array<SourceEditorExtension>):EditorPluginBundle {
    return bundle.withExtensions([for (ext in extensions) ext]);
  }
}
