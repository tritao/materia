package materia.machine.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cam.commands.CamJobSceneRender;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.sim.blueprint.ui.VariantJobContributor.VariantJobContributors;
import std.fs.Files;

/** Making parts: the `cnc` workbench, its stock simulation and the machining job commands. */
class MachineEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.ui", displayName: "Machining",
      dependsOn: ["materia.cad.ui", "materia.sim.blueprint.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("cnc",
    contributed -> CncWorkbench.create(contributed))
    .withRenderContributor(() -> StockSimulationRenderContributor())
    .withObjectValidator(StockSimulationKind.validator());

  public function onHostInit(host:WorkbenchHost):Void
    VariantJobContributors.add(host, DeclarativeVariantJobs());

  public function thumbnailMeshProviders():Array<ThumbnailMeshProvider> return [jobThumbnailItems];

  static function jobThumbnailItems(path:String):Null<Array<ShadedMeshItem>> {
    if (!path.toLowerCase().endsWith(".job.hxon")) return null;
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(_): return null;
    };
    return switch CamJobSceneRender.buildItems(path, source) {
      case Ok(result) if (result.items.length > 0): result.items;
      default: null;
    };
  }
}
