package materia.sim.blueprint.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.blueprint.commands.ExtensionCatalog;

/** Non-disposable holder for the `ExtensionCatalog` factory of one session. */
final class BlueprintCatalogRef {
  public function new(public final create:() -> ExtensionCatalog) {}
}

/**
 * The `ExtensionCatalog` a session opens blueprints and overlay documents with. The composition root injects it
 * through `AssemblyEditorExtension`, so this package does not name the domains that fill it.
 */
class BlueprintCatalogSlots {
  public static final KEY = ExtensionKey<BlueprintCatalogRef>("blueprint.extension-catalog",
    raw -> raw as? BlueprintCatalogRef);

  public static function bind(session:DocumentSessionSurface, escaping create:() -> ExtensionCatalog):Void
    session.extensions.set(KEY, BlueprintCatalogRef(create));

  /** The catalog bound to `session`, or an empty one. */
  public static function of(session:DocumentSessionSurface):ExtensionCatalog {
    final bound = session.extensions.get(KEY);
    return bound == null ? ExtensionCatalog.empty() : bound.create();
  }
}
