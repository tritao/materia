package materia.sim.blueprint.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.sim.blueprint.ui.FamilyPublishPanel.FamilyPublishDraft;

/** What the host offers the assembly workbench beyond the document's `BlueprintAssemblySession`. */
interface BlueprintHostService {
  /** Loads the component registry again after it failed, and evaluates the open assembly with it. */
  public function retryBlueprintRegistry():Void;

  /** Makes the host's variant view-model, wired to its document and simulation. Called once per host. */
  public function createVariantModel():ProjectVariantModel;

  /** The draft that publishes the open part as a family; null unless the open project links the part. */
  public function familyDraft():Null<FamilyPublishDraft>;
}

/** Slot of `WorkbenchHost.extensions` holding the host's `BlueprintHostService`. */
class BlueprintHostServices {
  public static final HOST = ExtensionKey<BlueprintHostService>("assembly.host-service",
    raw -> raw as? BlueprintHostService);
}
