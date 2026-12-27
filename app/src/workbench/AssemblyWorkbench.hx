package app.workbench;

import app.Main.ReferenceEditorApp;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import app.editor.commands.AssemblyCommands;
import app.recipe.RecipeDocumentDomain;
import app.simulation.SimulationSessionController;
import app.workbench.DocumentDomain.DocumentDomainCapability;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import haxeon.ui.LayoutAxis;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.layout.Stack.StackChild;
import machinekit.ui.ExtrusionBrowser;
import machinekit.ui.ExtrusionLibraryPanel.ExtrusionCatalogSource;
import machinekit.ui.ExtrusionObjectKind;
import machinekit.ui.MotedisCatalogPanel.MotedisCatalogSource;
import simkit.blueprint.ui.BlueprintCatalogSource;
import simkit.blueprint.ui.BlueprintContextBar;
import simkit.blueprint.ui.ProjectVariantModel;
import simkit.blueprint.ui.ProjectVariantPanel;

/** Built-in Assembly workbench: mates, interference checks, exports, extrusion framing, blueprint & recipe domains. */
class AssemblyWorkbench {
  public static final DESIGN_VARIANT_KEY = ExtensionKey<ProjectVariantModel>("assembly.design-variant-model",
    raw -> raw as? ProjectVariantModel);

  static final extrusionKind = ExtrusionObjectKind();
  static final blueprintDomain = BlueprintDocumentDomain();
  static final recipeDomain = RecipeDocumentDomain();

  /** Returns the per-host declarative `ProjectVariantModel`, creating and attaching it on first access. */
  public static function designVariantModel(host:WorkbenchHost):ProjectVariantModel {
    return host.extensions.getOrCreate(DESIGN_VARIANT_KEY, () -> {
      if (!(host is ReferenceEditorApp)) {
        throw "ProjectVariantModel requires a ReferenceEditorApp host";
      }
      final app:ReferenceEditorApp = host;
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

  public static function create():Workbench {
    return DeclaredWorkbench(WorkbenchDescriptor("assembly", "Assembly", Assembly,
      "Join parts and mount extrusion accessories", true, [
        "assembly.mate-planar",
        "assembly.mate-coaxial",
        "assembly.mate-parallel",
        "assembly.mate-perpendicular",
        "assembly.check-interference",
        "assembly.convert-to-joint",
        "assembly.export-step",
        "assembly.export-stl",
        "assembly.export-bom-json",
        "assembly.export-bom-csv",
        "assembly.export-mjcf",
        "assembly.export-drawing-pdf",
        "assembly.export-drawing-svg",
        "assembly.export-drawing-dxf",
        "assembly.export-bundle",
        "extrusion.browse",
        "extrusion.frame-edit",
        "extrusion.mount-selected",
        "extrusion.detach",
        "motedis.browse",
        "project.switchVariant",
        "view.toggleProjectVariants"
      ]), AssemblyCommands.register, {kinds: [extrusionKind],
      capabilities: [DocumentDomainCapability([blueprintDomain, recipeDomain])],
      panels: [
        DockPanelDescriptor("extrusions", "Extrusions", true, true, IconName.Cube),
        DockPanelDescriptor("project-variants", "Variants & Jobs", true, true, IconName.Sliders)
      ],
      registerPanels: (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          host.catalogBrowser.register(ExtrusionCatalogSource(host));
          host.catalogBrowser.register(MotedisCatalogSource(host));
          host.catalogBrowser.register(BlueprintCatalogSource(host, () -> host.session.blueprintAssembly));
          contents.push(DockPanelContent.observing("extrusions",
            context -> host.catalogBrowser.build(context, host.invalidateView)));
          contents.push(DockPanelContent.observing("project-variants",
            context -> ProjectVariantPanel.build(designVariantModel(host), context.theme.tokens)));
        }
      },
        inspectorView: (host, context) -> BlueprintDocumentDomain.inspectorView(host, context)
        ?? RecipeDocumentDomain.inspectorView(host, context),
        viewportHudLayers: (host, _width) -> {
      if (host is ReferenceEditorApp && host.scene.part == null) {
        final bpContext = BlueprintContextBar.buildLayer(host, host.session.blueprintAssembly);
        if (bpContext != null) {
          return [
            StackChild("blueprint-context-bar", bpContext, 0.0, 0.0, 3,
              LayoutAxis.grow(), LayoutAxis.grow(), false)
          ];
        }
      }
      return [];
    },
      onWorkspaceChanged: (workspace, host) -> {
      if (!workspace.isOpen("extrusions") && host is EditorWorkbenchHost) {
        host.perspectiveViewport?.cancelPointPick();
      }
    },
      onDocumentChanged: host -> {
      host.extensions.get(ExtrusionBrowser.HOST_KEY)?.clearDocumentContext();
    }
    });
  }
}
