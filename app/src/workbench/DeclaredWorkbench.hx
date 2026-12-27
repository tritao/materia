package app.workbench;

import app.editor.ObjectKindProvider;
import app.editor.ObjectKindRegistry;
import app.editor.viewport.ViewportOverlayLayer;
import app.workbench.Workbench.WorkbenchContext;
import app.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import processkit.session.SessionProvider;
import std.Observable;
import std.collections.ReadonlyArray;

/**
 * Reusable `Workbench` implementation for descriptor-driven workbenches: pairs a
 * `WorkbenchDescriptor`, command registration, dock panels, viewport overlays, object kinds,
 * and simulation `SessionProvider`s.
 */
class DeclaredWorkbench implements Workbench implements Observable {
  final description:WorkbenchDescriptor;
  final register:(CommandRegistry, WorkbenchHost) -> Void;
  final kinds:Array<String>;
  final providers:Array<SessionProvider>;
  final panels:Array<DockPanelDescriptor>;
  final registerPanelsFn:Null<(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void>;
  final viewportOverlaysFn:Null<(WorkbenchContext) -> Array<ViewportOverlayLayer>>;
  var enabled:Bool;

  public function new(description:WorkbenchDescriptor, @:escaping register:(CommandRegistry, WorkbenchHost) -> Void,
      ?kinds:Array<String>, ?providers:Array<SessionProvider>, ?panels:Array<DockPanelDescriptor>,
      ?registerPanelsFn:(DockWorkspaceModel, Array<DockPanelContent>, WorkbenchHost) -> Void,
      ?viewportOverlaysFn:(WorkbenchContext) -> Array<ViewportOverlayLayer>) {
    this.description = description;
    this.register = register;
    this.kinds = kinds ?? [];
    this.providers = providers ?? [];
    this.panels = panels ?? [];
    this.registerPanelsFn = registerPanelsFn;
    this.viewportOverlaysFn = viewportOverlaysFn;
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

  public function viewportOverlays(context:WorkbenchContext):Array<ViewportOverlayLayer> {
    final fn = viewportOverlaysFn;
    return fn == null ? [] : fn(context);
  }

  public function sessionProviders():ReadonlyArray<SessionProvider> return providers;

  public function objectKindProviders():Array<ObjectKindProvider> return kinds.map(ObjectKindRegistry.require);
}
