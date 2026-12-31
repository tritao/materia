package materia.sim.blueprint.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.SceneInstallSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHosts;
import materia.sim.blueprint.ui.EditorBlueprintOpenHost.BlueprintSessionBindings;
import materia.sim.blueprint.ui.ProjectFamilyDrafts.FamilyProjectSession;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions;

/** The blueprint and variant surfaces of one session, built together and registered in its slots. */
class BlueprintSessionKit {
  public static final FAMILY_KEY = ExtensionKey<FamilyProjectSession>("blueprint.family-project-session",
    raw -> raw as? FamilyProjectSession);

  public final blueprint:EditorBlueprintOpenHost;
  public final variants:EditorVariantSurface;

  public function new(document:AssemblyDocumentSurface, final target:SceneInstallSurface,
      bindings:BlueprintSessionBindings, contributors:SessionContributors) {
    blueprint = EditorBlueprintOpenHost(document, target, bindings, contributors);
    variants = EditorVariantSurface(document, bindings.designProject, contributors);
  }

  public function register():Void {
    target.extensions.set<BlueprintOpenHost>(BlueprintOpenHosts.KEY, blueprint);
    target.extensions.set<FamilyProjectSession>(FAMILY_KEY, blueprint);
    target.extensions.set<ProjectVariantSessionSurface>(ProjectVariantSessions.KEY, variants);
  }
}
