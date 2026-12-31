package materia.sim.blueprint.ui;

import materia.sim.blueprint.ui.EditorBlueprintOpenHost.BlueprintSessionBindings;
import app.persistence.ProjectSessionSource;
import app.core.project.AssemblyDocumentSurface;
import app.core.project.AssemblySessionHost;
import app.core.project.AssemblySessionHost.AssemblySessionHosts;
import app.core.project.PresentationSessionHost;
import app.core.project.PresentationSessionHost.PresentationSessionHosts;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneInstallSurface;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import haxeon.ui.widgets.Keyed;
import materia.cad.ui.CadHostService;
import materia.cad.ui.CadHostService.CadHostServices;
import materia.cad.ui.CadWorkbench.PartInspectorCapability;
import materia.cad.ui.MechanicalDrawingSession.DrawingAssemblySource;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.material.MaterialDef;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHosts;
import materia.sim.blueprint.ui.BlueprintHostService.BlueprintHostServices;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions;

/** Blueprint assemblies: the `assembly` workbench, its documents, and publishing a part as a family. */
class AssemblyEditorExtension implements EditorExtension {
  final catalog:() -> ExtensionCatalog;

  /**
   * `catalog` supplies the domain extensions whose blueprints and document kinds assemblies can use. Without it,
   * only the blueprints found in the project are available.
   */
  public function new(?catalog:() -> ExtensionCatalog) this.catalog = catalog ?? ExtensionCatalog.empty;

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.sim.blueprint.ui", displayName: "Assembly", dependsOn: ["materia.cad.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("assembly",
    contributed -> AssemblyWorkbench.create(contributed))
    .withWorkbenchContribution("cad",
    () -> WorkbenchContribution(capabilities: [PartInspectorCapability((host, _part, enabled, context) -> {
      final family = host.extensions.get(BlueprintHostServices.HOST)?.familyDraft();
      return family == null ? [] : [Keyed("family", FamilyPublishPanel.build(family, enabled, context))];
    })]))
      .withExtensionOpenersProvider(() -> BlueprintDocumentOpeners.documentKindOpeners(catalog()))
      .withDefaultHxonOpener(BlueprintDocumentOpeners.assemblyOpener())
      .withDocumentLifecycle(() -> BlueprintDocumentLifecycle())
      .withViewportInputHandler(() -> BlueprintViewportInputHandler())
      .withViewportPresentation(() -> AssemblyPresentationHost());

  public function onSessionInit(session:DocumentSessionSurface):Void {
    BlueprintCatalogSlots.bind(session, catalog);
    final doc = session as? AssemblyDocumentSurface;
    if (doc == null) return;
    // Created once per cleared slot map: these hold the document's assembly and presentation state.
    _ = session.extensions.getOrCreate(AssemblySessionHosts.KEY,
      () -> (AssemblySessionRuntime(doc):AssemblySessionHost));
    _ = session.extensions.getOrCreate(PresentationSessionHosts.KEY,
      () -> (AssemblyPresentationStore(doc):PresentationSessionHost));
    final target = session as? SceneInstallSurface;
    final source = session as? ProjectSessionSource;
    final bindings:Null<BlueprintSessionBindings> = source == null ? null : {designProject: () -> source.designProject};
    if (target == null || bindings == null) return;
    BlueprintSessionKit(doc, target, bindings, SessionContributors(session)).register();
  }

  public function onHostInit(host:WorkbenchHost):Void {
    final previousCad = host.extensions.get(CadHostServices.HOST);
    host.extensions.set<CadHostService>(CadHostServices.HOST, AssemblyCadHostService(host, previousCad));
    final playback = () -> host.extensions.get(HostServices.PLAYBACK);
    host.extensions.set<BlueprintHostService>(BlueprintHostServices.HOST,
      BlueprintHostService(() -> BlueprintOpenHosts.of(host.documentSession)
      ?? throw Exception("Missing BlueprintOpenHost"),
      () -> host.documentSession.extensions.get(BlueprintSessionKit.FAMILY_KEY)
      ?? throw Exception("Missing FamilyProjectSession"),
      () -> ProjectVariantSessions.of(host.documentSession)
      ?? throw Exception("Missing ProjectVariantSessionSurface"),
      {isBlocked: () -> host.isDocumentBlocked() || playback()?.isPreviewOpen() == true,
      isSimulationActive: () -> playback()?.isActive() == true,
      isSimulationRunning: () -> playback()?.isRunning() == true,
      stopSimulation: () -> {
        final pb = playback();
        if (pb != null) {
          pb.clear();
          pb.leaveSimulationMode();
        }
      },
        rebuildSimulation: () -> {
      final pb = playback();
      if (pb == null) return Err("Simulation playback is unavailable");
      return pb.rebuildNow() ? Ok() : Err(pb.errorMessage() ?? "Simulation rebuild failed");
    },
      runPlayMode: () -> host.commands.execute(playback()?.isRunning() == true ? "sim.stop" : "sim.play"),
      onStateChanged: () -> {
      host.documentChanged();
      host.invalidateView();
    }
    }));
  }

  public function thumbnailMeshProviders():Array<ThumbnailMeshProvider>
    return [path -> AssemblyThumbnailProvider.meshItemsForPath(path, catalog())];
}

/** Extends the base `CadHostService` with assembly drawing and STEP export support. */
private class AssemblyCadHostService implements CadHostService {
  public function new(final host:WorkbenchHost, final fallback:Null<CadHostService>) {}

  public function customMaterials():Null<Array<MaterialDef>> return fallback?.customMaterials();

  public function drawingAssembly():Null<DrawingAssemblySource>
    return host.documentSession.extensions.get(BlueprintAssemblySession.DOC_KEY);

  public function canExportAssemblyStep():Bool return BlueprintAssemblyCommands.exportable(host) != null;

  public function exportAssemblyStep():Void BlueprintAssemblyCommands.exportBlueprint(host, Step);
}
