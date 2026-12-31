package materia.cad.ui;

import app.core.project.SceneInstallSurface;
import app.core.project.PartDocumentOpener.PartDocumentOpeners;
import app.core.project.PartDocumentOpener;
import app.core.project.DocumentSessionSurface;
import app.core.ui.SceneAuthoringSurface;
import app.core.ui.SceneDisplaySettings;
import app.core.ui.SceneSurface;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.commands.CadCommandHandler;
import materia.cad.commands.CadCommandService.cadCommands;
import materia.cad.ui.CadHostService.CadHostServices;
import materia.cad.ui.MechanicalDrawingSession.DrawingAssemblySource;
import materia.material.MaterialDef;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.settings.SettingDefinition.SettingOptions;
import haxeon.ui.settings.SettingsRegistry;
import materia.cad.scene.CadSceneObjectValidators;
import materia.cad.ui.ModelessFaceSketchController.ModelessFaceSketchInput;
import materia.cad.ui.PartMaterialDropper.PartMaterialDropperInput;
import materia.cad.ui.PartProtractorTool.PartProtractorInput;
import materia.cad.ui.PartTapeMeasureTool.PartTapeMeasureInput;
import materia.cad.ui.SectionPlaneViewport.SectionPlaneInput;

/** Part modeling, sketching, and drawings: the `cad` and `sketch` workbenches and the viewport tools of parts. */
class CadEditorExtension implements EditorExtension {
  public static inline final COSMETIC_THREADS:String = SceneDisplaySettings.COSMETIC_THREADS;
  static final CAD_COMMAND_HANDLER = ExtensionKey<CadCommandHandler>("cad.command-handler",
    raw -> raw as? CadCommandHandler);

  public static function defineSettings(registry:SettingsRegistry):Void {
    final threads = SettingOptions {
      label = "Show Cosmetic Threads",
      tooltip = "Draw the nominal threads on named bore and shank faces."
    };
    registry.define(COSMETIC_THREADS, PropertyType.Bool, PropertyValue.Bool(true), threads);
  }

  public function new() {}

  public function manifest():EditorExtensionManifest return EditorExtensionManifest("materia.cad.ui",
    displayName: "CAD");

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle {
    var result = bundle.withExtensibleWorkbench("cad", contributed -> CadWorkbench.create(contributed))
      .withExtensibleWorkbench("sketch", contributed -> SketchWorkbench.create(contributed))
      .withRenderContributor(() -> CadRenderContributor())
      .withDocumentLifecycle(() -> CadDocumentLifecycle())
      .withLaunchContributor(SketchLaunchContributor())
      .withSettingsContributor(defineSettings)
      .withViewportInputHandler(() -> SectionPlaneInput())
      .withViewportInputHandler(() -> SketchViewportInputHandler())
      .withViewportInputHandler(() -> ModelessFaceSketchInput())
      .withViewportInputHandler(() -> PartTapeMeasureInput())
      .withViewportInputHandler(() -> PartProtractorInput())
      .withViewportInputHandler(() -> PartMaterialDropperInput());
    for (validator in CadSceneObjectValidators.all()) result = result.withObjectValidator(validator);
    return result;
  }

  public function onHostInit(host:WorkbenchHost):Void {
    if (!host.extensions.has(CadHostServices.HOST)) {
      host.extensions.set<CadHostService>(CadHostServices.HOST, DefaultCadHostService(host));
    }
    final domainServices = host.extensions.get(HostServices.DOMAIN_SERVICES);
    if (domainServices != null) {
      final handler = host.extensions.get(CAD_COMMAND_HANDLER) ?? {
        final created = CadCommandHandler();
        host.extensions.set<CadCommandHandler>(CAD_COMMAND_HANDLER, created);
        created;
      };
      domainServices.registerDomain("cad", () -> cadCommands(handler));
    }
  }

  public function onSessionInit(session:DocumentSessionSurface):Void {
    session.extensions.set<PartDocumentOpener>(PartDocumentOpeners.KEY, CadPartDocumentOpener());
  }

  public function onSceneInit(scene:SceneSurface):Void {
    final host = scene as? SceneAuthoringSurface;
    if (host != null) SceneCadAdapter.register(host);
  }

  public function thumbnailMeshProviders():Array<ThumbnailMeshProvider> return [CadThumbnailProvider.meshItemsForPath];
}

/** Base `CadHostService` exposing session custom materials; upper kits (e.g. assemblies) wrap it on `onHostInit`. */
private class DefaultCadHostService implements CadHostService {
  public function new(final host:WorkbenchHost) {}

  public function customMaterials():Null<Array<MaterialDef>>
    return CadSessionSlots.materials(host.documentSession);

  public function drawingAssembly():Null<DrawingAssemblySource> return null;
  public function canExportAssemblyStep():Bool return false;
  public function exportAssemblyStep():Void {}
}

/** Opens a `.part.hxon` source as a scene that edits the part. */
private class CadPartDocumentOpener implements PartDocumentOpener {
  public function new() {}

  public function openPart(session:SceneInstallSurface, absolute:Null<String>, source:String):Void {
    final owner = session.createViewDocument();
    var createdScene:Null<SceneAuthoringSurface> = null;
    final opened = HxonPartProject.openWith(source, owner, (item, document, meshes) -> {
      final scene = session.prepareScene([item], meshes, document);
      createdScene = scene;
      return SceneCadAdapter.of(scene);
    });
    final partScene = createdScene ?? throw Exception("Expected a part scene");
    try session.installPreparedScene(partScene, owner, absolute)
    catch (failure:Exception) {
      opened.part.close();
      throw failure;
    }
  }
}
