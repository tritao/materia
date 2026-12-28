package cadkit.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import cadkit.ui.ModelessFaceSketchController.ModelessFaceSketchInput;
import cadkit.ui.PartMaterialDropper.PartMaterialDropperInput;
import cadkit.ui.PartProtractorTool.PartProtractorInput;
import cadkit.ui.PartTapeMeasureTool.PartTapeMeasureInput;
import cadkit.ui.SectionPlaneViewport.SectionPlaneInput;

/** Part modeling, sketching, and drawings: the `cad` and `sketch` workbenches and the viewport tools of parts. */
class CadEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest return EditorExtensionManifest("cadkit.ui", displayName: "CAD");

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("cad",
    contributed -> CadWorkbench.create(contributed))
    .withExtensibleWorkbench("sketch", contributed -> SketchWorkbench.create(contributed))
    .withRenderContributor(() -> CadRenderContributor())
    .withLaunchContributor(SketchLaunchContributor())
    .withViewportInputHandler(() -> SectionPlaneInput())
    .withViewportInputHandler(() -> SketchViewportInputHandler())
    .withViewportInputHandler(() -> ModelessFaceSketchInput())
    .withViewportInputHandler(() -> PartTapeMeasureInput())
    .withViewportInputHandler(() -> PartProtractorInput())
    .withViewportInputHandler(() -> PartMaterialDropperInput());
}
