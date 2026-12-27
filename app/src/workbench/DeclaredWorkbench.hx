package app.workbench;

import app.core.editor.ObjectKindProvider;
import app.core.editor.ObjectKindProvider.ObjectKindContributor;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.ui.ViewportParameters;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchDescriptor;
import app.workbench.WorkbenchCapabilities.SessionProviderContributor;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Stack.StackChild;
import processkit.session.SessionProvider;
import std.Observable;
import std.collections.ReadonlyArray;

/**
 * Reusable `Workbench` implementation for descriptor-driven workbenches: pairs a
 * `WorkbenchDescriptor`, command registration, dock panels, viewport chrome/overlays/handles,
 * inspector sections, frame/dispose lifecycle hooks, object kinds, and simulation `SessionProvider`s.
 */
class DeclaredWorkbench implements Workbench implements ObjectKindContributor implements SessionProviderContributor implements Observable {
  final register:(CommandRegistry, WorkbenchHost) -> Void;
  final kinds:Array<ObjectKindProvider>;
  final providers:Array<SessionProvider>;
  final panels:Array<DockPanelDescriptor>;
  final registerPanelsFn:Null<(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void>;
  final viewportOverlaysFn:Null<(WorkbenchContext) -> Array<ViewportOverlayLayer>>;
  final viewportHeaderFn:Null<(WorkbenchHost, Float) -> Null<View>>;
  final viewportFooterFn:Null<(WorkbenchHost) -> Null<View>>;
  final viewportHudLayersFn:Null<(WorkbenchHost, Float) -> Array<StackChild>>;
  final inspectorViewFn:Null<(WorkbenchHost, BuildContext) -> Null<View>>;
  final inspectorFooterSectionsFn:Null<(WorkbenchHost) -> Array<{key:String, view:View}>>;
  final inspectorSelectedObjectRowsFn:Null<(WorkbenchHost, SceneItemView) -> Array<Keyed>>;
  final viewportHandlesFn:Null<(WorkbenchContext) -> Null<ViewportParameters>>;
  final onWorkspaceChangedFn:Null<(DockWorkspaceModel, WorkbenchHost) -> Void>;
  final onFrameUpdateFn:Null<(WorkbenchHost) -> Void>;
  final onPresentationTickFn:Null<(WorkbenchHost, Float) -> Void>;
  final onDisposeFn:Null<(WorkbenchHost) -> Void>;
  var enabled:Bool;

  public function new(final description:WorkbenchDescriptor, escaping register:(CommandRegistry, WorkbenchHost) -> Void,
      ?kinds:Array<ObjectKindProvider>, ?providers:Array<SessionProvider>, ?panels:Array<DockPanelDescriptor>,
      ?registerPanelsFn:(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void,
      ?viewportOverlaysFn:(WorkbenchContext) -> Array<ViewportOverlayLayer>,
      ?viewportHeaderFn:(WorkbenchHost, Float) -> Null<View>,
      ?viewportFooterFn:(WorkbenchHost) -> Null<View>,
      ?viewportHudLayersFn:(WorkbenchHost, Float) -> Array<StackChild>,
      ?inspectorViewFn:(WorkbenchHost, BuildContext) -> Null<View>,
      ?inspectorFooterSectionsFn:(WorkbenchHost) -> Array<{key:String, view:View}>,
      ?inspectorSelectedObjectRowsFn:(WorkbenchHost, SceneItemView) -> Array<Keyed>,
      ?viewportHandlesFn:(WorkbenchContext) -> Null<ViewportParameters>,
      ?onWorkspaceChangedFn:(DockWorkspaceModel, WorkbenchHost) -> Void,
      ?onFrameUpdateFn:(WorkbenchHost) -> Void,
      ?onPresentationTickFn:(WorkbenchHost, Float) -> Void,
      ?onDisposeFn:(WorkbenchHost) -> Void) {
    this.register = register;
    this.kinds = kinds ?? [];
    this.providers = providers ?? [];
    this.panels = panels ?? [];
    this.registerPanelsFn = registerPanelsFn;
    this.viewportOverlaysFn = viewportOverlaysFn;
    this.viewportHeaderFn = viewportHeaderFn;
    this.viewportFooterFn = viewportFooterFn;
    this.viewportHudLayersFn = viewportHudLayersFn;
    this.inspectorViewFn = inspectorViewFn;
    this.inspectorFooterSectionsFn = inspectorFooterSectionsFn;
    this.inspectorSelectedObjectRowsFn = inspectorSelectedObjectRowsFn;
    this.viewportHandlesFn = viewportHandlesFn;
    this.onWorkspaceChangedFn = onWorkspaceChangedFn;
    this.onFrameUpdateFn = onFrameUpdateFn;
    this.onPresentationTickFn = onPresentationTickFn;
    this.onDisposeFn = onDisposeFn;
    enabled = description.defaultEnabled;
  }

  public function descriptor():WorkbenchDescriptor return description;

  public function active():Bool return enabled;

  public function setActive(enabled:Bool):Void this.enabled = enabled;

  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void register(commands, host);

  public function panelDescriptors():Array<DockPanelDescriptor> return panels.copy();

  public function registerPanels(workspace:DockWorkspaceModel, contents:Array<DockPanelContent>,
      host:WorkbenchHost):Void {
    for (descriptor in panels) {
      if (workspace.get(descriptor.id) == null) workspace.register(descriptor);
    }
    final fn = registerPanelsFn;
    if (fn != null) fn(workspace, contents, host);
  }

  public function inspectorView(host:WorkbenchHost, context:BuildContext):Null<View> {
    final fn = inspectorViewFn;
    return fn == null ? null : fn(host, context);
  }

  public function inspectorSelectedObjectRows(host:WorkbenchHost, selected:SceneItemView):Array<Keyed> {
    final fn = inspectorSelectedObjectRowsFn;
    return fn == null ? [] : fn(host, selected);
  }

  public function inspectorFooterSections(host:WorkbenchHost):Array<{key:String, view:View}> {
    final fn = inspectorFooterSectionsFn;
    return fn == null ? [] : fn(host);
  }

  public function onWorkspaceChanged(workspace:DockWorkspaceModel, host:WorkbenchHost):Void {
    final fn = onWorkspaceChangedFn;
    if (fn != null) fn(workspace, host);
  }

  public function onFrameUpdate(host:WorkbenchHost):Void {
    final fn = onFrameUpdateFn;
    if (fn != null) fn(host);
  }

  public function onPresentationTick(host:WorkbenchHost, deltaSeconds:Float):Void {
    final fn = onPresentationTickFn;
    if (fn != null) fn(host, deltaSeconds);
  }

  public function onDispose(host:WorkbenchHost):Void {
    final fn = onDisposeFn;
    if (fn != null) fn(host);
  }

  public function viewportHeader(host:WorkbenchHost, availableWidth:Float):Null<View> {
    final fn = viewportHeaderFn;
    return fn == null ? null : fn(host, availableWidth);
  }

  public function viewportFooter(host:WorkbenchHost):Null<View> {
    final fn = viewportFooterFn;
    return fn == null ? null : fn(host);
  }

  public function viewportHudLayers(host:WorkbenchHost, availableWidth:Float):Array<StackChild> {
    final fn = viewportHudLayersFn;
    return fn == null ? [] : fn(host, availableWidth);
  }

  public function viewportOverlays(context:WorkbenchContext):Array<ViewportOverlayLayer> {
    final fn = viewportOverlaysFn;
    return fn == null ? [] : fn(context);
  }

  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters> {
    final fn = viewportHandlesFn;
    return fn == null ? null : fn(context);
  }

  public function sessionProviders():ReadonlyArray<SessionProvider> return providers;

  public function objectKindProviders():Array<ObjectKindProvider> return kinds.copy();
}
