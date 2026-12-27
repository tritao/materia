package simkit.blueprint.ui;

import app.core.editor.ObjectKindProvider;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.DocumentDomain.DocumentDomainCapability;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import haxeon.ui.LayoutAxis;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;

/** Optional host-side extensions wired into `AssemblyWorkbench` (commands, kinds, domains, catalog, variants). */
typedef AssemblyWorkbenchOptions = {
  ?registerCommands:(CommandRegistry, WorkbenchHost) -> Void,
  ?extraKinds:Array<ObjectKindProvider>,
  ?capabilities:Array<WorkbenchCapability>,
  ?registerCatalogSources:(WorkbenchHost) -> Void,
  ?catalogPanelView:(WorkbenchHost, BuildContext) -> View,
  ?inspectorView:(WorkbenchHost, BuildContext) -> Null<View>,
  ?blueprintSession:(WorkbenchHost) -> Null<BlueprintAssemblySession>,
  ?hasOpenPart:(WorkbenchHost) -> Bool,
  ?variantHostFactory:(WorkbenchHost) -> ProjectVariantModel,
  ?onWorkspaceChanged:(DockWorkspaceModel, WorkbenchHost) -> Void,
  ?onDocumentChanged:(WorkbenchHost) -> Void
}

/** Assembly workbench: mates, interference checks, exports, catalog browsing, blueprint context bar, and variants. */
class AssemblyWorkbench {
  public static final DESIGN_VARIANT_KEY = ExtensionKey<ProjectVariantModel>("assembly.design-variant-model",
    raw -> raw as? ProjectVariantModel);

  /** Returns the per-host declarative `ProjectVariantModel`, creating it via `factory` on first access. */
  public static function designVariantModel(host:WorkbenchHost,
      escaping ?factory:(WorkbenchHost) -> ProjectVariantModel):ProjectVariantModel {
    return host.extensions.getOrCreate(DESIGN_VARIANT_KEY, () -> {
      if (factory == null) throw "ProjectVariantModel requires a variant host factory";
      return factory(host);
    });
  }

  /** Returns the per-host `ProjectVariantModel` if it has already been created, without allocating one. */
  public static function existingDesignVariantModel(host:WorkbenchHost):Null<ProjectVariantModel>
    return host.extensions.get(DESIGN_VARIANT_KEY);

  public static function create(?options:AssemblyWorkbenchOptions):Workbench {
    final registerCommands = options?.registerCommands;
    final registerCatalogSources = options?.registerCatalogSources;
    final catalogPanelView = options?.catalogPanelView;
    final inspectorViewFn = options?.inspectorView;
    final blueprintSessionFn = options?.blueprintSession;
    final hasOpenPartFn = options?.hasOpenPart;
    final variantHostFactory = options?.variantHostFactory;
    final onWorkspaceChangedFn = options?.onWorkspaceChanged;
    final onDocumentChangedFn = options?.onDocumentChanged;
    final capabilities:Array<WorkbenchCapability> = [DocumentDomainCapability([BlueprintDocumentDomain()])];
    final extraCapabilities = options?.capabilities;
    if (extraCapabilities != null) {
      for (capability in extraCapabilities) capabilities.push(capability);
    }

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
      ]), (commands, host) -> {
        if (registerCommands != null) registerCommands(commands, host);
      }, {kinds: options?.extraKinds ?? [],
        capabilities: capabilities,
        panels: [
          DockPanelDescriptor("extrusions", "Extrusions", true, true, IconName.Cube),
          DockPanelDescriptor("project-variants", "Variants & Jobs", true, true, IconName.Sliders)
        ],
        registerPanels: (_workspace, contents, host) -> {
          if (registerCatalogSources != null) registerCatalogSources(host);
          contents.push(DockPanelContent.observing("extrusions",
            context -> catalogPanelView != null ? catalogPanelView(host, context)
            : Text("Catalog browser is unavailable for this host.")));
          contents.push(DockPanelContent.observing("project-variants", context -> {
            var model = existingDesignVariantModel(host);
            if (model == null && variantHostFactory != null) {
              model = designVariantModel(host, variantHostFactory);
            }
            return model != null ? ProjectVariantPanel.build(model, context.theme.tokens)
              : Text("Project variants are unavailable for this host.");
          }));
        },
          inspectorView: (host, context) -> inspectorViewFn != null ? inspectorViewFn(host, context)
          : BlueprintDocumentDomain.inspectorView(host, context),
          viewportHudLayers: (host, _width) -> {
      if (blueprintSessionFn != null && (hasOpenPartFn == null || !hasOpenPartFn(host))) {
        final bpContext = BlueprintContextBar.buildLayer(host, blueprintSessionFn(host));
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
      if (onWorkspaceChangedFn != null) onWorkspaceChangedFn(workspace, host);
    },
      onDocumentChanged: host -> {
      if (onDocumentChangedFn != null) onDocumentChangedFn(host);
    }
    });
  }
}
