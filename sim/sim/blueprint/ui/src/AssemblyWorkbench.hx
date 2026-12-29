package materia.sim.blueprint.ui;

import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.DocumentDomain.DocumentDomainCapability;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchContributions;
import app.core.workbench.WorkbenchDescriptor;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import materia.cad.ui.SectionPlaneViewport.SectionPlaneOverlayLayer;
import materia.cad.ui.SectionPlaneViewport.SectionPlaneStrip;
import haxeon.ui.LayoutAxis;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import materia.sim.blueprint.ui.BlueprintHostService.BlueprintHostServices;

/** Assembly workbench: mates, exports, catalog browsing, blueprint context bar, and variants. */
class AssemblyWorkbench {
  public static final DESIGN_VARIANT_KEY = ExtensionKey<ProjectVariantModel>("assembly.design-variant-model",
    raw -> raw as? ProjectVariantModel);

  /** Returns the per-host `ProjectVariantModel`, made by the host's `BlueprintHostService` on first access. */
  public static function designVariantModel(host:WorkbenchHost):ProjectVariantModel {
    return host.extensions.getOrCreate(DESIGN_VARIANT_KEY, () -> {
      final service = host.extensions.get(BlueprintHostServices.HOST);
      if (service == null) throw "ProjectVariantModel requires a BlueprintHostService";
      return service.createVariantModel();
    });
  }

  /** Returns the per-host `ProjectVariantModel` if it has already been created, without allocating one. */
  public static function existingDesignVariantModel(host:WorkbenchHost):Null<ProjectVariantModel>
    return host.extensions.get(DESIGN_VARIANT_KEY);

  public static function create(?contributed:WorkbenchContributions):Workbench {
    return DeclaredWorkbench(WorkbenchDescriptor("assembly", "Assembly", Assembly,
      "Join parts and mount extrusion accessories", true, [
        "assembly.mate-planar",
        "assembly.mate-coaxial",
        "assembly.mate-parallel",
        "assembly.mate-perpendicular",
        BlueprintAssemblyCommands.PAINT_BUCKET,
        BlueprintAssemblyCommands.EDIT_IN_CONTEXT,
        BlueprintAssemblyCommands.EXIT_IN_CONTEXT,
        BlueprintAssemblyCommands.SWEEP_MOTION,
        BlueprintAssemblyCommands.POPULATE_FASTENERS,
        "assembly.export-step",
        "assembly.export-stl",
        "assembly.export-bom-json",
        "assembly.export-bom-csv",
        "assembly.export-mjcf",
        "assembly.export-drawing-pdf",
        "assembly.export-drawing-svg",
        "assembly.export-drawing-dxf",
        "assembly.export-bundle",
        "project.switchVariant",
        "view.toggleProjectVariants"
      ]), BlueprintAssemblyCommands.register, {contributed: contributed,
      capabilities: [DocumentDomainCapability([BlueprintDocumentDomain()])],
      panels: [
        DockPanelDescriptor("extrusions", "Extrusions", true, true, IconName.Cube),
        DockPanelDescriptor("project-variants", "Variants & Jobs", true, true, IconName.Sliders)
      ],
      placements: [
        "project-variants" => PanelDockPlacement(showNeighbours: ["inspector", "machine-control", "design-documents"],
          menuCommandName: "project-variants", menuOrder: 30)
      ],
      registerPanels: (_workspace, contents, host) -> {
        final catalog = host.extensions.get(HostServices.CATALOG);
        catalog?.register(BlueprintCatalogSource(host));
        contents.push(DockPanelContent.observing("extrusions",
          context -> catalog?.build(context, host.invalidateView)
          ?? Text("Catalog browser is unavailable for this host.")));
        contents.push(DockPanelContent.observing("project-variants", context -> {
          if (!host.extensions.has(BlueprintHostServices.HOST))
            return Text("Project variants are unavailable for this host.");
          return ProjectVariantPanel.build(designVariantModel(host), context.theme.tokens);
        }));
      },
        inspectorView: BlueprintDocumentDomain.inspectorView,
        viewportOverlays: context -> {
      final scene = context.scene;
      final layers:Array<ViewportOverlayLayer> = [];
      if (scene != null) layers.push(SectionPlaneOverlayLayer(scene));
      return layers;
    },
      viewportHudLayers: (host, width) -> {
      final section = SectionPlaneStrip.build(host);
      final shown:Array<StackChild> = section == null ? [] : [
        StackChild("section-plane-hud", section, 10.0, 96.0, 2, LayoutAxis.fixed(Math.max(320.0, width * 0.7)))
      ];
      final scene = host.sceneSurface;
      if (scene is CadPartSceneSurface && scene.activePart() != null) return shown;
      final contextBar = BlueprintContextBar.buildLayer(host,
        host.documentSession.extensions.get(BlueprintAssemblySession.DOC_KEY));
      if (contextBar != null) {
        shown.push(StackChild("blueprint-context-bar", contextBar, 0.0, 0.0, 3, LayoutAxis.grow(), LayoutAxis.grow(),
          false));
      }
      return shown;
    },
      onWorkspaceChanged: (workspace, host) -> {
      if (!workspace.isOpen("extrusions")) host.extensions.get(HostServices.VIEWPORT)?.cancelViewportPointPick();
    }
    });
  }
}
