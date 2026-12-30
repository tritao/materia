package materia.sim.blueprint.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneInstallSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHosts;
import materia.sim.blueprint.ui.EditorBlueprintOpenHost.BlueprintSessionBindings;
import materia.sim.blueprint.ui.ProjectFamilyDrafts.FamilyProjectSession;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions;

/** Non-disposable holder for a session's `BlueprintSessionBindings` across `ExtensionMap.clear()`. */
final class BlueprintSessionBindingsRef {
  public function new(public final bindings:BlueprintSessionBindings) {}
}

/** The blueprint and variant surfaces of one session, built together and registered in its slots. */
class BlueprintSessionKit {
  public static final FAMILY_KEY = ExtensionKey<FamilyProjectSession>("blueprint.family-project-session",
    raw -> raw as? FamilyProjectSession);
  public static final BINDINGS_KEY = ExtensionKey<BlueprintSessionBindingsRef>("blueprint.session-bindings",
    raw -> raw as? BlueprintSessionBindingsRef);

  public final blueprint:EditorBlueprintOpenHost;
  public final variants:EditorVariantSurface;

  public function new(document:AssemblyDocumentSurface, final target:SceneInstallSurface,
      bindings:BlueprintSessionBindings, contributors:SessionContributors) {
    blueprint = EditorBlueprintOpenHost(document, target, bindings, contributors);
    variants = EditorVariantSurface(document, bindings.designProject, contributors);
  }

  public static function bindHostBindings(session:DocumentSessionSurface, bindings:BlueprintSessionBindings):Void
    session.extensions.set(BINDINGS_KEY, BlueprintSessionBindingsRef(bindings));

  public static function bindingsOf(session:DocumentSessionSurface):Null<BlueprintSessionBindings>
    return session.extensions.get(BINDINGS_KEY)?.bindings;

  public function register():Void {
    target.extensions.set<BlueprintOpenHost>(BlueprintOpenHosts.KEY, blueprint);
    target.extensions.set<FamilyProjectSession>(FAMILY_KEY, blueprint);
    target.extensions.set<ProjectVariantSessionSurface>(ProjectVariantSessions.KEY, variants);
  }
}
