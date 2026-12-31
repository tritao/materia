package materia.machine.stock.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;

/**
 * Showing and loading stock simulations in any editor, with or without the machining workbench. The workbenches that
 * create them contribute `StockSimulationKind`.
 */
class StockSimulationEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.stock.ui", displayName: "Stock simulation");

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withRenderContributor(() -> StockSimulationRenderContributor())
    .withObjectValidator(StockSimulationKind.validator());
}
