package app.workbench;

import app.Main.ReferenceEditorApp;
import app.core.editor.ObjectKindProvider;
import app.core.editor.ObjectKindProvider.ObjectKindContributor;
import app.core.editor.ObjectKindProvider.WorkbenchObjectKinds;
import app.core.editor.ObjectKindRegistry;
import app.core.ui.EditorMode;
import app.core.ui.EditorStyles;
import app.core.workbench.DocumentDomain.DocumentDomainCapability;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchFactories;
import app.core.workbench.WorkbenchRegistry;
import app.editor.HierarchyPanel;
import app.editor.chrome.ProjectBrowserPanel;
import app.recipe.RecipeDocumentDomain;
import app.simulation.SimulationSessionController;
import app.ui.EditorScene;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import app.workbench.WorkbenchCapabilities.SessionProviderCapability;
import bimkit.ui.ArchitectureSession;
import bimkit.ui.BimWorkbench;
import cadkit.ui.CadObjectKinds;
import cadkit.ui.CadWorkbench;
import cadkit.ui.HxonPartProject;
import cadkit.ui.SketchWorkbench;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import hobber.session.HobbingSessionProvider;
import hobber.ui.HobberCupControls;
import hobber.ui.HobberScenePanel;
import hobber.ui.HobbingProcessReport;
import humankit.sim.WorkforceSessionProvider;
import humankit.ui.HumanWorkerKind;
import machinekit.process.foam.WireCutSessionProvider;
import machinekit.process.guard.EnclosureGuardSessionProvider;
import machinekit.process.perception.LaserProfileSessionProvider;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.pressbrake.SheetStockSessionProvider;
import machinekit.process.program.MachineDigitalProgramSessionProvider;
import machinekit.process.program.MachineProgramSessionProvider;
import machinekit.ui.CadExtrusionModel;
import machinekit.ui.CncPanel;
import machinekit.ui.CncWorkbench;
import machinekit.ui.CncWorkbench.PrinterHostState;
import machinekit.ui.EnclosureGuardPanel.EnclosureGuardSection;
import machinekit.ui.ExtrusionBrowser;
import machinekit.ui.ExtrusionLibraryPanel.ExtrusionCatalogSource;
import machinekit.ui.ExtrusionObjectKind;
import machinekit.ui.MotedisCatalogPanel.MotedisCatalogSource;
import machinekit.ui.SheetWorkflowPanel;
import processkit.moonraker.PrinterLink;
import processkit.session.MissionSessionProvider;
import processkit.session.RobotMotionSessionProvider;
import processkit.session.SimulatedToolsSessionProvider;
import simkit.blueprint.ui.AssemblyWorkbench;
import simkit.blueprint.ui.BlueprintCatalogSource;
import simkit.blueprint.ui.BlueprintDocumentDomain;
import simkit.blueprint.ui.FamilyPublishPanel;
import simkit.blueprint.ui.ProjectVariantModel;
import simkit.ui.MachineControlPanel;
import simkit.ui.SimulationWorkbench;
import toolpathkit.motion.CncSessionProvider;
import toolpathkit.motion.PrintSessionProvider;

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

  /** Returns the per-host `PrinterHostState`, creating and wiring its Moonraker link callbacks on first access. */
  public static function printerOf(host:ReferenceEditorApp):PrinterHostState {
    return CncWorkbench.printerOf(host,
      () -> PrinterHostState(PrinterLink(host.hostContext?.events), {activeDocument: () -> host.session,
      isSimulationActive: () -> host.simulation.isActive(),
      isKinematicPreview: () -> host.kinematicPreview != null,
      isDocumentOpen: project -> {
        for (tab in host.tabs.openTabs) {
          if (tab.session == project) return true;
        }
        return false;
      },
        setMirrorNote: note -> {
      cncPanelFor(host).mirrorNote = note;
    },
      log: host.log,
      reportFailure: host.reportFailure,
      invalidateView: host.invalidateView}));
  }

  /** Returns the per-host `CncPanel`, creating and wiring its hobbing report and printer controls on first access. */
  public static function cncPanelFor(host:ReferenceEditorApp):CncPanel {
    return CncWorkbench.panelFor(host, panel -> {
      panel.attachReport(HobbingProcessReport());
      panel.printerControls = CncPanel.PrinterControls(printerOf(host).link, host.commands);
    });
  }

  /** Returns the per-host `MachineControlPanel`, creating and attaching its machine extensions on first access. */
  public static function machineControlPanel(host:WorkbenchHost):MachineControlPanel {
    return SimulationWorkbench.machineControlPanel(host, panel -> {
      panel.attachExtension(HobberCupControls());
      panel.attachGuard(EnclosureGuardSection());
    });
  }

  /** Returns the per-host declarative `ProjectVariantModel`, creating and attaching it on first access. */
  public static function designVariantModel(host:WorkbenchHost):ProjectVariantModel {
    return AssemblyWorkbench.designVariantModel(host, target -> {
      if (!(target is ReferenceEditorApp)) {
        throw "ProjectVariantModel requires a ReferenceEditorApp host";
      }
      final app:ReferenceEditorApp = target;
      return ProjectVariantModel(() -> app.session,
        {isBlocked: () -> app.documents.blocked() || app.simState.kinematicPreview != null,
        isSimulationActive: () -> app.simulation.isActive(),
        isSimulationRunning: () -> app.simulation.isRunning(),
        stopSimulation: () -> {
          SimulationSessionController.clear(app);
          app.leaveSimulationMode();
        },
          rebuildSimulation: () -> {
        if (app.simulation.rebuild(app.sensors, app.scene, app.session)) return Ok();
        return Err(app.simulation.error ?? "Simulation rebuild failed");
      },
        runPlayMode: () -> app.commands.execute(app.simulation.isRunning() ? "sim.stop" : "sim.play"),
        onStateChanged: () -> {
        app.documentChanged();
        app.invalidateView();
      }
      });
    });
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
    registry.register(createBimWorkbench());
    for (factory in pluginFactories) registry.register(factory());
  }

  static function createCadWorkbench():Workbench {
    return CadWorkbench.create({registerCommands: WorkbenchCommandWiring.registerCad,
      extraPanels: [DockPanelDescriptor("cutting-plan", "Cutting Plan", true, true, IconName.Grid)],
      registerExtraPanels: (_workspace, contents, host) -> {
        contents.push(DockPanelContent.observing("cutting-plan", _ -> SheetWorkflowPanel.panel(host)));
      },
        drawingAssembly: host -> host is ReferenceEditorApp ? host.session.blueprintAssembly : null,
        inspectorFooterSections: host -> {
      final sheetWorkflow = SheetWorkflowPanel.inspectorSection(host);
      return sheetWorkflow == null ? [] : [{key: "sheet-workflow", view: sheetWorkflow}];
    },
      customMaterials: host -> host is EditorWorkbenchHost ? host.session.customMaterials : null,
      partInspectorController: (host, key) -> {
      if (host is ReferenceEditorApp) return host.inspectorState(key);
      return haxeon.ui.properties.PropertyInspector.PropertyInspectorController();
    },
      onPartInspectorBuilt: (host, inspector) -> {
      if (host is ReferenceEditorApp) host.sceneInspector = inspector;
    },
      partInspectorExtras: (host, _part, enabled, context) -> {
      if (!(host is ReferenceEditorApp)) return [];
      final family = host.session.familyDraft();
      return family == null ? [] : [Keyed("family", FamilyPublishPanel.build(family, enabled, context))];
    }
    });
  }

  static function createAssemblyWorkbench():Workbench {
    return AssemblyWorkbench.create({registerCommands: WorkbenchCommandWiring.registerAssembly,
      extraKinds: [extrusionKind],
      capabilities: [DocumentDomainCapability([recipeDomain])],
      registerCatalogSources: host -> {
        if (!(host is ReferenceEditorApp)) return;
        host.catalogBrowser.register(ExtrusionCatalogSource(host));
        host.catalogBrowser.register(MotedisCatalogSource(host));
        host.catalogBrowser.register(BlueprintCatalogSource(host, () -> host.session.blueprintAssembly));
      },
        catalogPanelView: (host, context) -> host is ReferenceEditorApp
        ? host.catalogBrowser.build(context, host.invalidateView) : Text("Catalog browser is unavailable."),
        inspectorView: (host, context) -> BlueprintDocumentDomain.inspectorView(host, context,
        {selectedTarget: target -> target is EditorWorkbenchHost ? target.session.selectedBlueprintTarget() : null,
        retryRegistry: target -> {
          if (target is EditorWorkbenchHost) _ = target.session.retryBlueprintRegistry();
        },
          onExport: (target, kind) -> {
      if (target is EditorWorkbenchHost) WorkbenchCommandWiring.exportBlueprint(target, kind);
    }
    }) ?? RecipeDocumentDomain.inspectorView(host, context),
      blueprintSession: host -> host is ReferenceEditorApp ? host.session.blueprintAssembly : null,
      hasOpenPart: host -> host is ReferenceEditorApp && host.scene.part != null,
      variantHostFactory: designVariantModel,
      onWorkspaceChanged: (workspace, host) -> {
      if (!workspace.isOpen("extrusions") && host is EditorWorkbenchHost) {
        host.perspectiveViewport?.cancelPointPick();
      }
    },
      onDocumentChanged: host -> host.extensions.get(ExtrusionBrowser.HOST_KEY)?.clearDocumentContext()});
  }

  static function createCncWorkbench():Workbench {
    final providers:Array<processkit.session.SessionProvider> = [
      SheetStockSessionProvider(),
      CncSessionProvider(),
      PressBrakeSessionProvider(),
      PrintSessionProvider(),
      WireCutSessionProvider(),
      MachineProgramSessionProvider(),
      MachineDigitalProgramSessionProvider(),
      HobbingSessionProvider(),
      EnclosureGuardSessionProvider()
    ];
    return CncWorkbench.create({
      registerCommands: WorkbenchCommandWiring.registerMachining,
      capabilities: [SessionProviderCapability(providers)],
      processReports: [() -> HobbingProcessReport()],
      printerHost: host -> host is ReferenceEditorApp ? printerOf(host) : failNoPrinterHost(),
      simulation: host -> host is ReferenceEditorApp ? host.simulation : null,
      document: host -> host is ReferenceEditorApp ? host.session : null,
      viewportHeader: (host, availableWidth) -> host is ReferenceEditorApp
        ? HobberScenePanel.build(host, host.simulation, host.session, availableWidth) : null,
      panelOpen: (host, id) -> host is ReferenceEditorApp && host.workspace.isOpen(id)
    });
  }

  @:noReturn static function failNoPrinterHost():PrinterHostState
    throw "PrinterHostState requires a ReferenceEditorApp host";

  static function createSimulationWorkbench():Workbench {
    final providers:Array<processkit.session.SessionProvider> = [
      RobotMotionSessionProvider(),
      SimulatedToolsSessionProvider(),
      MissionSessionProvider(),
      LaserProfileSessionProvider(),
      WorkforceSessionProvider()
    ];
    return SimulationWorkbench.create({registerCommands: WorkbenchCommandWiring.registerSimulation,
      extraKinds: [workerKind],
      capabilities: [SessionProviderCapability(providers)],
      machineExtensions: [() -> HobberCupControls()],
      machineGuard: () -> EnclosureGuardSection(),
      extraPanels: [DockPanelDescriptor("inspection-camera", "Inspection camera", true, true, IconName.Inspect)],
      registerExtraPanels: (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("inspection-camera", _ -> host.inspectionCamera.build(host)));
        }
      },
        viewportHudLayers: inspectionCameraHud,
        isKinematicPreview: host -> host is ReferenceEditorApp && host.kinematicPreview != null,
        machinePreviewLock: (host, context) -> host is ReferenceEditorApp
        ? machinePreviewLock(host, context) : Text("Axis controls are locked during a geometry preview."),
        isScenePart: host -> host is ReferenceEditorApp && host.scene.part != null,
        simulation: host -> host is ReferenceEditorApp ? host.simulation : null,
        missionController: host -> host is ReferenceEditorApp ? host.missionController : null,
        demoContent: host -> host is ReferenceEditorApp && host.session.demoContent,
        framePresentation: host -> host is ReferenceEditorApp ? host.currentFramePresentation() : null,
        onFrameUpdate: host -> {
      if (host is ReferenceEditorApp
        && (host.workspace.isOpen("inspection-camera") || host.inspectionCamera.overlay)) {
        host.inspectionCamera.update(host);
      }
    },
      onPresentationTick: (host, deltaSeconds) -> {
      if (host is ReferenceEditorApp
        && (host.workspace.isOpen("inspection-camera") || host.inspectionCamera.overlay)) {
        if (host.inspectionCamera.advancePresentation(deltaSeconds)) host.invalidateView();
        host.inspectionCamera.preparePresentationFrame();
        if (!host.inspectionCamera.requestPaintPatch()) host.invalidateView();
      }
    },
      onDispose: host -> {
      if (host is ReferenceEditorApp) host.inspectionCamera.dispose();
    }
    });
  }

  static function inspectionCameraHud(host:WorkbenchHost, availableWidth:Float):Array<StackChild> {
    if (!(host is ReferenceEditorApp) || host.mode != EditorMode.Simulate || !host.inspectionCamera.overlay) return [];
    final cameraWidth = Math.min(480.0, Math.max(260.0, availableWidth > 0 ? availableWidth * 0.4 : 360));
    final layer = EditorStyles.fillStyle();
    layer.padding = Insets(0, 54, 0, 10);
    final passThrough = RootModifier();
    passThrough.hitTestSelf = false;
    final view = passThrough.modify(Column([
      Keyed("camera", SizedBox(host.inspectionCamera.build(host, true), LayoutAxis.grow(), LayoutAxis.grow(0, 320)))
    ], layer));
    return [StackChild("inspection-camera-overlay", view,
      Math.max(10, (availableWidth > 0 ? availableWidth : 400) - cameraWidth - 10), 0, 3,
      LayoutAxis.fixed(cameraWidth), LayoutAxis.grow())];
  }

  static function machinePreviewLock(app:ReferenceEditorApp, context:BuildContext):View {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 8.0,
      padding = Insets(12.0, 12.0, 12.0, 12.0)
    };
    return Column([
      Keyed("heading", EditorStyles.sectionHeading("MACHINE CONTROL", app.appearance.theme.tokens)),
      Keyed("reason", Text("Axis controls are locked during a geometry preview.")),
      Keyed("lock", HierarchyPanel.simulationLockHint(app, context))
    ], style);
  }

  static function createBimWorkbench():Workbench {
    return BimWorkbench.create({isViewportDragging: host -> host is EditorWorkbenchHost
      && host.perspectiveViewport?.dragging() == true,
      openPanel: (host, id) -> {
        if (host is ReferenceEditorApp) host.showDrawingPanel(id);
      },
        buildProjectBrowser: (host, context) -> {
      if (!(host is ReferenceEditorApp)) return null;
      final sections = host.activeDomain()?.projectSections(host.session, host.showDrawingPanel);
      return sections == null ? null : ProjectBrowserPanel.build(host.session.label(), sections,
        context.theme.tokens);
    },
      canLeavePlanTool: host -> host is ReferenceEditorApp && host.canLeavePlanTool(),
      leavePlanTool: host -> {
      if (host is ReferenceEditorApp) host.leavePlanTool();
    }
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
