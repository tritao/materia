package app.core.workbench;

import app.core.editor.ObjectKindProvider;
import app.core.editor.ObjectKindProvider.ObjectKindContributor;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.ui.ViewportParameters;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.Workbench.ViewportShortcutContext;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.RegisteredPanelPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchContributions;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack.StackChild;
import std.Observable;
import std.collections.ReadonlyArray;

/** Optional object kinds, domain capabilities, dock panels, viewport chrome, inspector hooks, and lifecycle callbacks. */
typedef DeclaredWorkbenchContributions = {
  /** What extensions add to this workbench. */
  ?contributed:WorkbenchContributions,
  ?kinds:Array<ObjectKindProvider>,
  ?capabilities:Array<WorkbenchCapability>,
  /** Capabilities that must follow the contributed ones, such as a guard over every machining process. */
  ?closingCapabilities:Array<WorkbenchCapability>,
  ?panels:Array<DockPanelDescriptor>,
  /** Where `panels` go in the editor's layouts, by panel id. */
  ?placements:Map<String, PanelDockPlacement>,
  ?registerPanels:(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void,
  ?viewportOverlays:(WorkbenchContext) -> Array<ViewportOverlayLayer>,
  ?viewportHeader:(WorkbenchHost, Float) -> Null<View>,
  ?viewportFooter:(WorkbenchHost) -> Null<View>,
  ?viewportHudLayers:(WorkbenchHost, Float) -> Array<StackChild>,
  ?viewportShortcuts:(WorkbenchHost) -> Null<ViewportShortcutContext>,
  ?inspectorView:(WorkbenchHost, BuildContext) -> Null<View>,
  ?hierarchyView:(WorkbenchHost, BuildContext, (Float) -> View) -> Null<View>,
  ?inspectorFooterSections:(WorkbenchHost) -> Array<{key:String, view:View}>,
  ?inspectorSelectedObjectRows:(WorkbenchHost, SceneItemView) -> Array<Keyed>,
  ?viewportHandles:(WorkbenchContext) -> Null<ViewportParameters>,
  ?onWorkspaceChanged:(DockWorkspaceModel, WorkbenchHost) -> Void,
  ?onDocumentChanged:(WorkbenchHost) -> Void,
  ?onFrameUpdate:(WorkbenchHost) -> Void,
  ?onPresentationTick:(WorkbenchHost, Float) -> Void,
  ?onDispose:(WorkbenchHost) -> Void
}

/**
 * Reusable `Workbench` implementation for descriptor-driven workbenches: pairs a
 * `WorkbenchDescriptor`, command registration, dock panels, viewport chrome/overlays/handles,
 * inspector sections, frame/dispose lifecycle hooks, object kinds, and pluggable capabilities, and
 * applies what extensions contribute to it.
 */
class DeclaredWorkbench implements Workbench implements ObjectKindContributor implements Observable {
  final description:WorkbenchDescriptor;
  final contributed:ReadonlyArray<WorkbenchContribution>;
  final register:(CommandRegistry, WorkbenchHost) -> Void;
  final kinds:Array<ObjectKindProvider>;
  final capabilityList:Array<WorkbenchCapability>;
  final panels:Array<DockPanelDescriptor>;
  final placements:Array<RegisteredPanelPlacement>;
  final registerPanelsFn:Null<(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void>;
  final viewportOverlaysFn:Null<(WorkbenchContext) -> Array<ViewportOverlayLayer>>;
  final viewportHeaderFn:Null<(WorkbenchHost, Float) -> Null<View>>;
  final viewportFooterFn:Null<(WorkbenchHost) -> Null<View>>;
  final viewportHudLayersFn:Null<(WorkbenchHost, Float) -> Array<StackChild>>;
  final viewportShortcutsFn:Null<(WorkbenchHost) -> Null<ViewportShortcutContext>>;
  final inspectorViewFn:Null<(WorkbenchHost, BuildContext) -> Null<View>>;
  final hierarchyViewFn:Null<(WorkbenchHost, BuildContext, (Float) -> View) -> Null<View>>;
  final inspectorFooterSectionsFn:Null<(WorkbenchHost) -> Array<{key:String, view:View}>>;
  final inspectorSelectedObjectRowsFn:Null<(WorkbenchHost, SceneItemView) -> Array<Keyed>>;
  final viewportHandlesFn:Null<(WorkbenchContext) -> Null<ViewportParameters>>;
  final onWorkspaceChangedFn:Null<(DockWorkspaceModel, WorkbenchHost) -> Void>;
  final onDocumentChangedFn:Null<(WorkbenchHost) -> Void>;
  final onFrameUpdateFn:Null<(WorkbenchHost) -> Void>;
  final onPresentationTickFn:Null<(WorkbenchHost, Float) -> Void>;
  final onDisposeFn:Null<(WorkbenchHost) -> Void>;
  var enabled:Bool;

  /** Throws when `contributions` places a panel it does not declare. */
  public function new(own:WorkbenchDescriptor, escaping register:(CommandRegistry, WorkbenchHost) -> Void,
      ?contributions:DeclaredWorkbenchContributions) {
    final added = contributions?.contributed?.all ?? [];
    contributed = added;
    description = own.with(commandIds: own.commandIds.concat([for (c in added) for (id in c.commandIds) id]));
    this.register = register;
    kinds = (contributions?.kinds ?? []).concat([for (c in added) for (kind in c.kinds) kind]);
    capabilityList = (contributions?.capabilities ?? []).concat([for (c in added) for (cap in c.capabilities) cap])
      .concat(contributions?.closingCapabilities ?? []);
    final ownPanels = contributions?.panels ?? [];
    panels = ownPanels.concat([for (c in added) for (panel in c.panels) panel.descriptor]);
    placements = placed(own.id, ownPanels, contributions?.placements ?? []);
    for (c in added) {
      for (panel in c.panels) {
        final placement = panel.placement;
        if (placement != null) placements.push(RegisteredPanelPlacement(panel.descriptor.id, placement));
      }
    }
    this.registerPanelsFn = contributions?.registerPanels;
    this.viewportOverlaysFn = contributions?.viewportOverlays;
    this.viewportHeaderFn = contributions?.viewportHeader;
    this.viewportFooterFn = contributions?.viewportFooter;
    this.viewportHudLayersFn = contributions?.viewportHudLayers;
    this.viewportShortcutsFn = contributions?.viewportShortcuts;
    this.inspectorViewFn = contributions?.inspectorView;
    this.hierarchyViewFn = contributions?.hierarchyView;
    this.inspectorFooterSectionsFn = contributions?.inspectorFooterSections;
    this.inspectorSelectedObjectRowsFn = contributions?.inspectorSelectedObjectRows;
    this.viewportHandlesFn = contributions?.viewportHandles;
    this.onWorkspaceChangedFn = contributions?.onWorkspaceChanged;
    this.onDocumentChangedFn = contributions?.onDocumentChanged;
    this.onFrameUpdateFn = contributions?.onFrameUpdate;
    this.onPresentationTickFn = contributions?.onPresentationTick;
    this.onDisposeFn = contributions?.onDispose;
    enabled = description.defaultEnabled;
  }

  /** `placements` in the order of `panels`. */
  static function placed(workbench:String, panels:Array<DockPanelDescriptor>,
      placements:Map<String, PanelDockPlacement>):Array<RegisteredPanelPlacement> {
    for (id in placements.keys()) {
      if (!panels.exists(panel -> panel.id == id))
        throw Exception('Workbench "$workbench" places a panel it does not declare: "$id"');
    }
    final out:Array<RegisteredPanelPlacement> = [];
    for (panel in panels) {
      final placement = placements.get(panel.id);
      if (placement != null) out.push(RegisteredPanelPlacement(panel.id, placement));
    }
    return out;
  }

  public function descriptor():WorkbenchDescriptor return description;

  public function active():Bool return enabled;

  public function setActive(enabled:Bool):Void this.enabled = enabled;

  public function capabilities():ReadonlyArray<WorkbenchCapability> return capabilityList;

  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void {
    for (c in contributed) {
      final fn = c.registerCommands;
      if (fn != null) fn(commands, host);
    }
    register(commands, host);
  }

  public function panelDescriptors():Array<DockPanelDescriptor> return panels.copy();

  public function panelPlacements():ReadonlyArray<RegisteredPanelPlacement> return placements;

  public function registerPanels(workspace:DockWorkspaceModel, contents:Array<DockPanelContent>,
      host:WorkbenchHost):Void {
    for (descriptor in panels) {
      if (workspace.get(descriptor.id) == null) workspace.register(descriptor);
    }
    for (c in contributed) {
      final sources = c.catalogSources;
      final catalog = sources == null ? null : host.extensions.get(HostServices.CATALOG);
      if (sources != null && catalog != null) {
        for (source in sources(host)) catalog.register(source);
      }
    }
    final fn = registerPanelsFn;
    if (fn != null) fn(workspace, contents, host);
    for (c in contributed) {
      for (panel in c.panels) {
        final content = panel.content(host);
        if (content != null) contents.push(content);
      }
    }
  }

  public function inspectorView(host:WorkbenchHost, context:BuildContext):Null<View> {
    final fn = inspectorViewFn;
    return fn == null ? null : fn(host, context);
  }

  public function hierarchyView(host:WorkbenchHost, context:BuildContext,
      buildTree:(Float) -> View):Null<View> {
    final fn = hierarchyViewFn;
    return fn == null ? null : fn(host, context, buildTree);
  }

  public function inspectorSelectedObjectRows(host:WorkbenchHost, selected:SceneItemView):Array<Keyed> {
    final fn = inspectorSelectedObjectRowsFn;
    return fn == null ? [] : fn(host, selected);
  }

  public function inspectorFooterSections(host:WorkbenchHost):Array<{key:String, view:View}> {
    final fn = inspectorFooterSectionsFn;
    var sections = fn == null ? [] : fn(host);
    for (c in contributed) {
      final more = c.inspectorFooterSections;
      if (more != null) sections = sections.concat(more(host));
    }
    return sections;
  }

  public function onWorkspaceChanged(workspace:DockWorkspaceModel, host:WorkbenchHost):Void {
    final fn = onWorkspaceChangedFn;
    if (fn != null) fn(workspace, host);
  }

  public function onDocumentChanged(host:WorkbenchHost):Void {
    final fn = onDocumentChangedFn;
    if (fn != null) fn(host);
    for (c in contributed) {
      final more = c.onDocumentChanged;
      if (more != null) more(host);
    }
  }

  public function onFrameUpdate(host:WorkbenchHost):Void {
    final fn = onFrameUpdateFn;
    if (fn != null) fn(host);
    for (c in contributed) {
      final more = c.onFrameUpdate;
      if (more != null) more(host);
    }
  }

  public function onPresentationTick(host:WorkbenchHost, deltaSeconds:Float):Void {
    final fn = onPresentationTickFn;
    if (fn != null) fn(host, deltaSeconds);
    for (c in contributed) {
      final more = c.onPresentationTick;
      if (more != null) more(host, deltaSeconds);
    }
  }

  public function onDispose(host:WorkbenchHost):Void {
    final fn = onDisposeFn;
    if (fn != null) fn(host);
    for (c in contributed) {
      final more = c.onDispose;
      if (more != null) more(host);
    }
  }

  public function viewportHeader(host:WorkbenchHost, availableWidth:Float):Null<View> {
    final fn = viewportHeaderFn;
    final own = fn == null ? null : fn(host, availableWidth);
    final headers:Array<View> = own == null ? [] : [own];
    for (c in contributed) {
      final more = c.viewportHeader;
      final view = more == null ? null : more(host, availableWidth);
      if (view != null) headers.push(view);
    }
    return switch headers.length {
      case 0: null;
      case 1: headers[0];
      default: Column([for (index => view in headers) Keyed("header-" + index, view)],
        LayoutStyle {width = LayoutAxis.grow()});
    };
  }

  public function viewportFooter(host:WorkbenchHost):Null<View> {
    final fn = viewportFooterFn;
    return fn == null ? null : fn(host);
  }

  public function viewportHudLayers(host:WorkbenchHost, availableWidth:Float):Array<StackChild> {
    final fn = viewportHudLayersFn;
    var layers = fn == null ? [] : fn(host, availableWidth);
    for (c in contributed) {
      final more = c.viewportHudLayers;
      if (more != null) layers = layers.concat(more(host, availableWidth));
    }
    return layers;
  }

  public function viewportShortcuts(host:WorkbenchHost):Null<ViewportShortcutContext> {
    final fn = viewportShortcutsFn;
    return fn == null ? null : fn(host);
  }

  public function viewportOverlays(context:WorkbenchContext):Array<ViewportOverlayLayer> {
    final fn = viewportOverlaysFn;
    var layers = fn == null ? [] : fn(context);
    for (c in contributed) {
      final more = c.viewportOverlays;
      if (more != null) layers = layers.concat(more(context));
    }
    return layers;
  }

  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters> {
    final fn = viewportHandlesFn;
    return fn == null ? null : fn(context);
  }

  public function objectKindProviders():Array<ObjectKindProvider> return kinds.copy();
}
