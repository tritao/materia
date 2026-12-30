package app.core.workbench;

import app.core.project.DocumentSessionSurface;
import app.core.ui.SceneSurface;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.component.extensions.ExtensionManifest;

/** `ExtensionManifest` for UI kits and the app shell, which then need not depend on `materia.component.extensions`. */
typedef EditorExtensionManifest = ExtensionManifest;

/**
 * Everything one kit adds to the editor: its own workbenches, openers, and handlers, and its contributions to
 * workbenches of other kits. Compose extensions with `EditorPluginBundle.withExtensions`.
 */
interface EditorExtension {
  /** The id, and the extensions whose workbenches or services this one builds on. */
  function manifest():ExtensionManifest;

  /** `bundle` with this extension's contributions. Called once, after every extension in `dependsOn`. */
  function contribute(bundle:EditorPluginBundle):EditorPluginBundle;

  /** Optional hook called once after an editor host finishes initializing its services and workspace. */
  function onHostInit(_host:WorkbenchHost):Void {}

  /**
   * Optional hook called when a `DocumentSessionSurface` is created and again after `session.extensions` is cleared
   * for a replaced document. Implementations must be idempotent and register per-document session surfaces into
   * `session.extensions`.
   */
  function onSessionInit(_session:DocumentSessionSurface):Void {}

  /** Optional hook called whenever a fresh `SceneSurface` is installed on a session. */
  function onSceneInit(_scene:SceneSurface):Void {}

  /** Optional thumbnail mesh providers for unopened documents owned by this kit. */
  function thumbnailMeshProviders():Array<ThumbnailMeshProvider> return [];
}
