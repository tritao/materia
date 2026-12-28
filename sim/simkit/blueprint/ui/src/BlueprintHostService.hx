package simkit.blueprint.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import simkit.assembly.AssemblySimModel;

/** What the host offers the assembly workbench beyond the document's `BlueprintAssemblySession`. */
interface BlueprintHostService {
  /** The simulation model already compiled for the open assembly, which an export can reuse. */
  public function reusableSimModel():Null<AssemblySimModel>;

  /** Loads the component registry again after it failed, and evaluates the open assembly with it. */
  public function retryBlueprintRegistry():Void;

  /** Makes the host's variant view-model, wired to its document and simulation. Called once per host. */
  public function createVariantModel():ProjectVariantModel;
}

/** Slot of `WorkbenchHost.extensions` holding the host's `BlueprintHostService`. */
class BlueprintHostServices {
  public static final HOST = ExtensionKey<BlueprintHostService>("assembly.host-service",
    raw -> raw as? BlueprintHostService);
}
