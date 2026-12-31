package materia.sim.blueprint.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import materia.sim.blueprint.ui.FamilyPublishPanel.FamilyPublishDraft;
import materia.sim.blueprint.ui.ProjectFamilyDrafts.FamilyProjectSession;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantModelHooks;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;

/** What the host offers the assembly workbench beyond the document's `BlueprintAssemblySession`. */
class BlueprintHostService {
  public function new(final opener:() -> BlueprintOpenHost, final drafts:() -> FamilyProjectSession,
      final variants:() -> ProjectVariantSessionSurface, final jobs:() -> Array<VariantJobContributor>,
      final hooks:ProjectVariantModelHooks) {}

  /** Loads the component registry again after it failed, and evaluates the open assembly with it. */
  public function retryBlueprintRegistry():Void _ = BlueprintAssemblyController.retryBlueprintRegistry(opener());

  /** Makes the host's variant view-model, wired to its document and simulation. Called once per host. */
  public function createVariantModel():ProjectVariantModel return ProjectVariantModel(variants, jobs, hooks);

  /** The draft that publishes the open part as a family; null unless the open project links the part. */
  public function familyDraft():Null<FamilyPublishDraft> return ProjectFamilyDrafts.of(drafts());
}

/** Slot of `WorkbenchHost.extensions` holding the host's `BlueprintHostService`. */
class BlueprintHostServices {
  public static final HOST = ExtensionKey<BlueprintHostService>("assembly.host-service",
    raw -> raw as? BlueprintHostService);
}
