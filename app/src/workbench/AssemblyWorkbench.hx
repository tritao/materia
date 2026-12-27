package app.workbench;

import app.Main.ReferenceEditorApp;
import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchDescriptor;
import app.editor.commands.AssemblyCommands;
import app.recipe.RecipeDocumentDomain;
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
import simkit.blueprint.ui.ProjectVariantPanel;

/** Built-in Assembly workbench: mates, interference checks, exports, extrusion framing, blueprint & recipe domains. */
class AssemblyWorkbench {
  static final extrusionKind = ExtrusionObjectKind();
  static final blueprintDomain = BlueprintDocumentDomain();
  static final recipeDomain = RecipeDocumentDomain();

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
      documentDomains: [blueprintDomain, recipeDomain],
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
            context -> ProjectVariantPanel.build(host.designVariantModel, context.theme.tokens)));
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
      if (!workspace.isOpen("extrusions") && host is app.workbench.WorkbenchCapabilities.EditorWorkbenchHost) {
        host.perspectiveViewport?.cancelPointPick();
      }
    },
      onDocumentChanged: host -> {
      host.extensions.get(ExtrusionBrowser.HOST_KEY)?.clearDocumentContext();
    }
    });
  }
}
