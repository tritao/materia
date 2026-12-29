package materia.sim.blueprint.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.SceneInstallSurface;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHosts;
import materia.sim.blueprint.ui.EditorBlueprintOpenHost.BlueprintSessionBindings;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions;

/** The blueprint and variant surfaces of one session, built together and registered in its slots. */
class BlueprintSessionKit {
  public final blueprint:EditorBlueprintOpenHost;
  public final variants:EditorVariantSurface;
  final target:SceneInstallSurface;

  public function new(document:AssemblyDocumentSurface, target:SceneInstallSurface,
      bindings:BlueprintSessionBindings, contributors:SessionContributors) {
    this.target = target;
    blueprint = EditorBlueprintOpenHost(target, bindings, contributors);
    variants = EditorVariantSurface(document, bindings.designProject, contributors);
  }

  public function register():Void {
    target.extensions.set<BlueprintOpenHost>(BlueprintOpenHosts.KEY, blueprint);
    target.extensions.set<ProjectVariantSessionSurface>(ProjectVariantSessions.KEY, variants);
  }
}
