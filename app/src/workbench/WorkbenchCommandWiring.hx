package app.workbench;

import app.Main.ReferenceEditorApp;
import app.core.ui.AppSettings;
import app.core.workbench.Workbench.WorkbenchHost;
import app.recipe.RecipeAssemblyCommands;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import app.workbench.WorkbenchCapabilities.SimulationWorkbenchHost;
import cadkit.ui.CadCommands;
import haxeon.ui.core.CommandRegistry;
import humankit.ui.HumanWorkerCommands;
import machinekit.ui.ExtrusionCommands;
import machinekit.ui.ExtrusionLibraryPanel.ExtrusionPanelHost;
import machinekit.ui.MachiningCommands;
import machinekit.ui.SheetWorkflowPanel;
import machinekit.ui.SimulationCommands;
import simkit.blueprint.ui.BlueprintAssemblyCommands;
import simkit.blueprint.ui.BlueprintAssemblyCommands.BlueprintExportSource;
import simkit.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;

/** Thin composition-root wiring connecting UI-kit command modules to editor host capabilities. */
class WorkbenchCommandWiring {
  public static function blueprintExportSource(host:EditorWorkbenchHost):BlueprintExportSource {
    return {
      session: () -> host.session.blueprintAssembly,
      reusableSimModel: () -> host.session.blueprintSimModel
    };
  }

  public static function exportBlueprint(host:EditorWorkbenchHost, kind:BlueprintExportKind):Void {
    BlueprintAssemblyCommands.exportBlueprint(host, kind, blueprintExportSource(host));
  }

  public static function registerCad(commands:CommandRegistry, host:WorkbenchHost):Void {
    if (!(host is EditorWorkbenchHost)) return;
    final editor:EditorWorkbenchHost = host;
    CadCommands.register(commands, host, {canExportExternalStep: () -> {
      final bp = editor.session.blueprintAssembly;
      return bp != null && !bp.closed && bp.assembly != null;
    },
      exportExternalStep: () -> exportBlueprint(editor, Step),
      createCuttingPlan: () -> SheetWorkflowPanel.createPlan(host),
      customMaterials: () -> editor.session.customMaterials,
      isBlocked: () -> editor.documents.blocked(),
      canEditObjects: () -> editor.canEditObjects(),
      runSceneEdit: (label, action) -> editor.runSceneEdit(label, action)});
  }

  public static function registerAssembly(commands:CommandRegistry, host:WorkbenchHost):Void {
    if (!(host is EditorWorkbenchHost)) return;
    final editor:EditorWorkbenchHost = host;
    final extrusionHost:Null<ExtrusionPanelHost> = host is ExtrusionPanelHost ? host : null;
    ExtrusionCommands.register(commands, host, {
      catalogBrowser: () -> editor.catalogBrowser,
      extrusionBrowser: () -> extrusionHost?.extrusionBrowser,
      extrusionScene: () -> extrusionHost == null ? null : editor.scene,
      frameSettings: () -> editor.session.extrusionFrameSettings(),
      detachExtrusion: id -> editor.scene.detachExtrusion(id),
      canEditObjects: () -> editor.canEditObjects(),
      runSceneEdit: (label, action) -> editor.runSceneEdit(label, action)
    });
    RecipeAssemblyCommands.register(commands, host);
    BlueprintAssemblyCommands.register(commands, host, {
      session: () -> editor.session.blueprintAssembly,
      reusableSimModel: () -> editor.session.blueprintSimModel,
      isBlocked: () -> editor.documents.blocked(),
      variantModel: () -> editor.designVariantModel,
      hasVariants: () -> editor.session.availableVariants.length > 0
    });
  }

  public static function registerMachining(commands:CommandRegistry, host:WorkbenchHost):Void {
    final editor:Null<EditorWorkbenchHost> = host is EditorWorkbenchHost ? host : null;
    final app:Null<ReferenceEditorApp> = host is ReferenceEditorApp ? host : null;
    MachiningCommands.register(commands, host, {canEditObjects: editor == null ? null : () -> editor.canEditObjects(),
      canCreateStock: editor == null ? null : () -> editor.scene.canCreate(),
      createStockSimulation: editor == null ? null : () -> editor.scene.createStockSimulation(),
      isBlocked: app == null ? null : () -> app.documents.blocked(),
      session: app == null ? null : () -> app.session,
      printer: app == null ? null : () -> BuiltinWorkbenches.printerOf(app),
      printFileName: editor == null ? null
      : () -> (editor.session.projectAssemblyDefinition?.id ?? "materia") + ".gcode",
      printerEndpoint: app == null ? null : () -> app.preferences.store.getString(AppSettings.PRINTER_ENDPOINT),
      printerConfigPath: app == null ? null : () -> app.preferences.store.getString(AppSettings.PRINTER_CONFIG),
      openPrinterSettings: app == null ? null : () -> {
        app.openSettings();
        app.settingsPanel?.select("machine/printer");
      },
        runSceneEdit: editor == null ? null : (label, action) -> editor.runSceneEdit(label, action)});
  }

  public static function registerSimulation(commands:CommandRegistry, host:WorkbenchHost):Void {
    if (host is EditorWorkbenchHost) {
      final editor:EditorWorkbenchHost = host;
      HumanWorkerCommands.register(commands, host, {
        canEditObjects: () -> editor.canEditObjects(),
        canCreate: () -> editor.scene.canCreate(),
        createWorker: () -> editor.scene.createWorker(),
        runSceneEdit: (label, action) -> editor.runSceneEdit(label, action)
      });
    }
    if (!(host is SimulationWorkbenchHost)) return;
    final simHost:SimulationWorkbenchHost = host;
    final simulation = simHost.simulation;
    SimulationCommands.register(commands, host, {canSimulate: () -> simHost.canSimulate(),
      isActive: () -> simulation.isActive(),
      isRunning: () -> simulation.isRunning(),
      isPending: () -> simulation.pending(simHost.session.sensors, simHost.scene),
      appliedFidelity: () -> simulation.appliedFidelity,
      setFidelity: value -> simulation.setFidelity(value),
      previewFidelity: () -> simHost.previewFidelity,
      previewBlock: level -> simulation.previewBlock(level, simHost.session),
      hasKinematicPreview: () -> simHost.kinematicPreview != null,
      isPreviewPlaying: () -> simHost.kinematicPreview?.cursor?.playing == true,
      previewTransport: () -> simHost.previewTransport,
      prepareSimulation: after -> {
        if (after == null) simHost.prepareSimulation();
        else simHost.prepareSimulation(after);
      },
        start: () -> simulation.start(),
        stop: () -> simulation.stop(),
        step: () -> simulation.step(),
        reset: () -> simulation.reset(),
        emergencyStop: () -> simulation.emergencyStop(),
        retryFailedStep: () -> simulation.retryFailedStep(),
        canRetryFailedStep: () -> simulation.canRetryFailedStep(),
        enterSimulationMode: () -> simHost.enterSimulationMode(),
        stopSimulation: () -> simHost.stopSimulation(),
        openGeometryPreview: () -> simHost.openGeometryPreview(),
        closeGeometryPreview: reason -> {
      if (reason == null) simHost.closeGeometryPreview();
      else simHost.closeGeometryPreview(reason);
    }
    });
  }
}
