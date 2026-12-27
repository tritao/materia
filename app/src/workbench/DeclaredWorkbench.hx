package app.workbench;

import app.editor.ObjectKindProvider;
import app.editor.viewport.ViewportOverlayLayer;
import app.workbench.Workbench.WorkbenchContext;
import app.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.widgets.layout.Stack.StackChild;
import processkit.session.SessionProvider;
import std.Observable;
import std.collections.ReadonlyArray;

/**
 * Reusable `Workbench` implementation for descriptor-driven workbenches: pairs a
 * `WorkbenchDescriptor`, command registration, dock panels, viewport chrome/overlays,
 * inspector sections, object kinds, and simulation `SessionProvider`s.
 */
class DeclaredWorkbench implements Workbench implements Observable {
  final description:WorkbenchDescriptor;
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
  var enabled:Bool;

  public function new(description:WorkbenchDescriptor, @:escaping register:(CommandRegistry, WorkbenchHost) -> Void,
      ?kinds:Array<ObjectKindProvider>, ?providers:Array<SessionProvider>, ?panels:Array<DockPanelDescriptor>,
      ?registerPanelsFn:(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void,
      ?viewportOverlaysFn:(WorkbenchContext) -> Array<ViewportOverlayLayer>,
      ?viewportHeaderFn:(WorkbenchHost, Float) -> Null<View>,
      ?viewportFooterFn:(WorkbenchHost) -> Null<View>,
      ?viewportHudLayersFn:(WorkbenchHost, Float) -> Array<StackChild>,
      ?inspectorViewFn:(WorkbenchHost, BuildContext) -> Null<View>,
      ?inspectorFooterSectionsFn:(WorkbenchHost) -> Array<{key:String, view:View}>) {
    this.description = description;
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
    enabled = description.defaultEnabled;
  }

  public function descriptor():WorkbenchDescriptor return description;

  public function active():Bool return enabled;

  public function setActive(enabled:Bool):Void this.enabled = enabled;

  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void register(commands, host);

  public function panelDescriptors():Array<DockPanelDescriptor> return panels.copy();

  public function registerPanels(workspace:DockWorkspaceModel, contents:Array<DockPanelContent>,
      host:WorkbenchHost):Void {
    for (descriptor in panels) workspace.register(descriptor);
    final fn = registerPanelsFn;
    if (fn != null) fn(workspace, contents, host);
  }

  public function inspectorView(host:WorkbenchHost, context:BuildContext):Null<View> {
    final fn = inspectorViewFn;
    return fn == null ? null : fn(host, context);
  }

  public function inspectorFooterSections(host:WorkbenchHost):Array<{key:String, view:View}> {
    final fn = inspectorFooterSectionsFn;
    return fn == null ? [] : fn(host);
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

  public function sessionProviders():ReadonlyArray<SessionProvider> return providers;

  public function objectKindProviders():Array<ObjectKindProvider> return kinds.copy();
}
