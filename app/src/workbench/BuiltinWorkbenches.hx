package app.workbench;

import app.core.editor.ObjectKindProvider;
import app.core.editor.ObjectKindProvider.ObjectKindContributor;
import app.core.editor.ObjectKindProvider.WorkbenchObjectKinds;
import app.core.editor.ObjectKindRegistry;
import app.core.workbench.DocumentDomain.DocumentDomainCapability;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchFactories;
import app.core.workbench.WorkbenchRegistry;
import app.ui.EditorScene;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import bimkit.ui.ArchitectureSession;
import bimkit.ui.BimDocumentOpeners;
import bimkit.ui.BimWorkbench;
import cadkit.ui.CadObjectKinds;
import cadkit.ui.CadRenderContributor;
import cadkit.ui.CadWorkbench;
import cadkit.ui.HxonPartProject;
import cadkit.ui.ModelessFaceSketchController.ModelessFaceSketchInput;
import cadkit.ui.PartMaterialDropper.PartMaterialDropperInput;
import cadkit.ui.PartTapeMeasureTool.PartTapeMeasureInput;
import cadkit.ui.SketchLaunchContributor;
import cadkit.ui.SketchViewportInputHandler;
import cadkit.ui.SketchWorkbench;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import hobber.ui.HobberCupControls;
import hobber.ui.HobberScenePanel;
import hobber.ui.HobberWorkbenchExtensions;
import hobber.ui.HobbingProcessReport;
import humankit.ui.HumanLaunchContributor;
import humankit.ui.HumanWorkerCommands;
import humankit.ui.HumanWorkerKind;
import humankit.ui.HumanWorkerRenderContributor;
import machinekit.recipe.ui.RecipeDocumentDomain;
import machinekit.recipe.ui.RecipeDocumentOpeners;
import machinekit.recipe.ui.RecipeMateViewportHandler;
import machinekit.ui.CadExtrusionModel;
import machinekit.ui.CncWorkbench;
import machinekit.ui.EnclosureGuardPanel.EnclosureGuardSection;
import machinekit.ui.ExtrusionBrowser;
import machinekit.ui.ExtrusionCommands;
import machinekit.ui.ExtrusionLibraryPanel.ExtrusionCatalogSource;
import machinekit.ui.ExtrusionLibraryPanel.ExtrusionPanelHost;
import machinekit.ui.ExtrusionObjectKind;
import machinekit.ui.ExtrusionRenderContributor;
import machinekit.ui.MotedisCatalogPanel.MotedisCatalogSource;
import machinekit.ui.SheetWorkflowPanel;
import machinekit.ui.StockSimulationRenderContributor;
import simkit.blueprint.ui.AssemblyWorkbench;
import simkit.blueprint.ui.BlueprintDocumentOpeners;
import simkit.blueprint.ui.BlueprintViewportInputHandler;
import simkit.blueprint.ui.FamilyPublishPanel;
import simkit.ui.RobotLaunchContributor;
import simkit.ui.SimulationHostService.SimulationHostServices;
import simkit.ui.SimulationWorkbench;

/**
 * Composes the workbenches each document ships with (same on desktop and browser), plus any
 * plugin workbench factories registered at startup.
 */
class BuiltinWorkbenches {
  @:processWide("registered workbench plugin factories, configured at startup or in tests")
  static final pluginFactories:Array<() -> Workbench> = [];
  @:processWide("registered architecture workbench plugin factories, configured at startup or in tests")
  static final architecturePluginFactories:Array<(ArchitectureSession) -> Workbench> = [];
  @:processWide("idempotent startup guard for wiring app-core WorkbenchFactories")
  static var factoriesInstalled:Bool = false;

  static final recipeDomain = RecipeDocumentDomain();
  static final extrusionKind = ExtrusionObjectKind();
  static final workerKind = HumanWorkerKind();

  /** Wire `WorkbenchFactories` in `app-core` to the built-in workbenches and `ObjectKindRegistry`. */
  public static function ensureFactoriesInstalled():Void {
    if (factoriesInstalled) return;
    factoriesInstalled = true;
    WorkbenchFactories.setStandardFactory(standard);
    WorkbenchFactories.registerOwnerFactory(owner -> owner is ArchitectureSession ? architecture(owner) : []);
    WorkbenchFactories.setRegistrationListener(bench -> {
      if (bench is ObjectKindContributor) ObjectKindRegistry.contribute(bench.objectKindProviders());
    });
    HxonPartProject.setSceneFactory((item, owner, meshes) -> EditorScene([item], owner, null, meshes));
    CadObjectKinds.registerStepPropertyContributor((model, prefix,
      result) -> CadExtrusionModel.appendSupplierProperties(model, prefix,
      "User-selected STEP; not independently verified", result));
  }

  /** Build the standard immutable `EditorPluginBundle` for an editor host instance. */
  public static function defaultBundle():EditorPluginBundle {
    ensureFactoriesInstalled();
    var bundle = EditorPluginBundle.empty()
      .withWorkbench(createCadWorkbench)
      .withWorkbench(() -> SketchWorkbench.create())
      .withWorkbench(createAssemblyWorkbench)
      .withWorkbench(createCncWorkbench)
      .withWorkbench(createSimulationWorkbench)
      .withWorkbench(() -> BimWorkbench.create());
    for (factory in pluginFactories) bundle = bundle.withWorkbench(factory);
    return bundle.withOwnerWorkbenches(owner -> owner is ArchitectureSession ? architecture(owner) : [])
      .withWorkbenchRegistrationListener(bench -> {
        if (bench is ObjectKindContributor) ObjectKindRegistry.contribute(bench.objectKindProviders());
      })
        .withRenderContributor(() -> CadRenderContributor())
        .withRenderContributor(() -> HumanWorkerRenderContributor())
        .withRenderContributor(() -> StockSimulationRenderContributor())
        .withRenderContributor(() -> ExtrusionRenderContributor())
        .withExtensionOpenersProvider(() -> BlueprintDocumentOpeners.documentKindOpeners())
        .withDefaultHxonOpener(BimDocumentOpeners.buildingOpener())
        .withDefaultHxonOpener(BimDocumentOpeners.siteOpener())
        .withDefaultHxonOpener(BlueprintDocumentOpeners.assemblyOpener())
        .withDefaultHxonOpener(RecipeDocumentOpeners.mechanicalOpener())
        .withLaunchContributor(SketchLaunchContributor())
        .withLaunchContributor(RobotLaunchContributor())
        .withLaunchContributor(HumanLaunchContributor())
        .withViewportInputHandler(() -> RecipeMateViewportHandler())
        .withViewportInputHandler(() -> SketchViewportInputHandler())
        .withViewportInputHandler(() -> ModelessFaceSketchInput())
        .withViewportInputHandler(() -> PartTapeMeasureInput())
        .withViewportInputHandler(() -> PartMaterialDropperInput())
        .withViewportInputHandler(() -> BlueprintViewportInputHandler());
  }

  /** Register an additional `Workbench` factory included in every `standard()` registry. */
  public static function registerPluginFactory(escaping factory:() -> Workbench):Void
    pluginFactories.push(factory);

  /** Register an additional document-local `Workbench` factory attached to building documents. */
  public static function registerArchitecturePluginFactory(escaping factory:(ArchitectureSession) -> Workbench):Void
    architecturePluginFactories.push(factory);

  /** Clear dynamically registered plugin workbench factories (primarily for tests). */
  public static function resetPluginFactories():Void {
    pluginFactories.truncate(0);
    architecturePluginFactories.truncate(0);
  }

  /**
   * Registers the default workbenches in deterministic session-provider order (sheets before tools,
   * machines before missions), followed by any registered plugin workbenches.
   */
  public static function registerDefaults(registry:WorkbenchRegistry):Void {
    registry.register(createCadWorkbench());
    registry.register(SketchWorkbench.create());
    registry.register(createAssemblyWorkbench());
    registry.register(createCncWorkbench());
    registry.register(createSimulationWorkbench());
    registry.register(BimWorkbench.create());
    for (factory in pluginFactories) registry.register(factory());
  }

  static function createCadWorkbench():Workbench {
    return CadWorkbench.create({createCuttingPlan: SheetWorkflowPanel.createPlan,
      extraPanels: [DockPanelDescriptor("cutting-plan", "Cutting Plan", true, true, IconName.Grid)],
      registerExtraPanels: (_workspace, contents, host) -> {
        contents.push(DockPanelContent.observing("cutting-plan", _ -> SheetWorkflowPanel.panel(host)));
      },
        inspectorFooterSections: host -> {
      final sheetWorkflow = SheetWorkflowPanel.inspectorSection(host);
      return sheetWorkflow == null ? [] : [{key: "sheet-workflow", view: sheetWorkflow}];
    },
      partInspectorExtras: (host, _part, enabled, context) -> {
      final family = host is EditorWorkbenchHost ? host.session.familyDraft() : null;
      return family == null ? [] : [Keyed("family", FamilyPublishPanel.build(family, enabled, context))];
    }
    });
  }

  static function createAssemblyWorkbench():Workbench {
    return AssemblyWorkbench.create({registerExtraCommands: (commands, host) -> {
      ExtrusionCommands.register(commands, host);
      RecipeDocumentDomain.registerCommands(commands, host);
    },
      extraKinds: [extrusionKind],
      capabilities: [DocumentDomainCapability([recipeDomain])],
      extraCatalogSources: host -> host is ExtrusionPanelHost
      ? [
        ExtrusionCatalogSource(host),
        MotedisCatalogSource(host)
      ] : [],
      fallbackInspectorView: RecipeDocumentDomain.inspectorView,
      onDocumentChanged: host -> host.extensions.get(ExtrusionBrowser.HOST_KEY)?.clearDocumentContext()});
  }

  static function createCncWorkbench():Workbench {
    return CncWorkbench.create({extraSessionProviders: HobberWorkbenchExtensions.sessionProviders(),
      processReports: [() -> HobbingProcessReport()],
      viewportHeader: (host, availableWidth) -> {
        final machine = host.extensions.get(SimulationHostServices.HOST);
        return machine == null ? null
          : HobberScenePanel.build(host, machine.simulation, machine.machineDocument, availableWidth);
      }
    });
  }

  static function createSimulationWorkbench():Workbench {
    return SimulationWorkbench.create({
      registerExtraCommands: HumanWorkerCommands.register,
      extraKinds: [workerKind],
      extraSessionProviders: HumanWorkerKind.sessionProviders(),
      machineExtensions: [() -> HobberCupControls()],
      machineGuard: () -> EnclosureGuardSection(),
      extraPanels: [InspectionCameraHooks.descriptor()],
      registerExtraPanels: InspectionCameraHooks.registerPanel,
      viewportHudLayers: InspectionCameraHooks.hudLayers,
      onFrameUpdate: InspectionCameraHooks.update,
      onPresentationTick: InspectionCameraHooks.present,
      onDispose: InspectionCameraHooks.dispose
    });
  }

  public static function standard():WorkbenchRegistry {
    ensureFactoriesInstalled();
    final registry = WorkbenchRegistry();
    registerDefaults(registry);
    return registry;
  }

  /** Object kinds contributed by the built-in workbenches (used to prime `ObjectKindRegistry`). */
  public static function defaultObjectKindProviders():Array<ObjectKindProvider>
    return WorkbenchObjectKinds.collect(standard());

  /** New instances of the document-local workbenches each building document has. */
  public static function architecture(state:ArchitectureSession):Array<Workbench> {
    final result:Array<Workbench> = [framingkit.ui.LgsWorkbench(state)];
    for (factory in architecturePluginFactories) result.push(factory(state));
    return result;
  }
}
