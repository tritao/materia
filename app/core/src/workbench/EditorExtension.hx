package app.core.workbench;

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
}
