package app.core.workbench;

import app.core.editor.chrome.RibbonBar.RibbonTab;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.ui.ViewportParameters;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.Workbench.ViewportShortcutContext;
import app.core.workbench.WorkbenchContribution.RegisteredPanelPlacement;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Stack.StackChild;
import std.collections.ReadonlyArray;

/** The workbenches of one document. Every query and collection follows registration order. */
class WorkbenchRegistry {
  final workbenches:Array<Workbench> = [];

  public function new() {}

  /** Throws for an empty id or one already registered, leaving the registry unchanged. */
  public function register(workbench:Workbench):Void {
    final id = workbench.descriptor().id;
    if (id == "") throw Exception("A workbench needs an id");
    if (byId(id) != null) throw Exception('Workbench "$id" is already registered');
    workbenches.push(workbench);
  }

  /** Returns whether there was a workbench `id`. */
  public function unregister(id:String):Bool {
    final workbench = byId(id);
    return workbench != null && workbenches.remove(workbench);
  }

  public function all():ReadonlyArray<Workbench> return workbenches;

  public function byId(id:String):Null<Workbench> return workbenches.find(w -> w.descriptor().id == id);

  public function descriptors():Array<WorkbenchDescriptor> return [for (w in workbenches) w.descriptor()];

  public function forDomain(domain:WorkbenchDomain):Array<Workbench>
    return workbenches.filter(w -> w.matchesDocument(domain));

  public function activeForDomain(domain:WorkbenchDomain):Array<Workbench>
    return workbenches.filter(w -> w.active() && w.matchesDocument(domain));

  /** Registers the commands of every workbench, and returns the ids of the new ones for the caller to take back. */
  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Array<String> {
    final before = [for (id in commands.ids()) id => true];
    for (w in workbenches) w.registerCommands(commands, host);
    return commands.ids().filter(id -> !before.exists(id));
  }

  public function collectRibbonTabs(context:WorkbenchContext):Array<RibbonTab>
    return [for (w in forDomain(context.documentDomain)) for (tab in w.ribbonTabs(context)) tab];

  public function collectInspectorProperties(context:WorkbenchContext, selectedId:String,
      rows:Array<PropertyDescriptor>):Void {
    for (w in forDomain(context.documentDomain)) w.inspectorProperties(context, selectedId, rows);
  }

  /** Returns the first workbench-owned full-panel inspector view, or null to use the generic inspector. */
  public function findInspectorView(host:WorkbenchHost, context:BuildContext):Null<View> {
    for (w in workbenches) {
      if (!w.active()) continue;
      final view = w.inspectorView(host, context);
      if (view != null) return view;
    }
    return null;
  }

  /** Returns the first workbench-owned full-panel hierarchy view, or null to use the generic scene tree. */
  public function findHierarchyView(host:WorkbenchHost, context:BuildContext,
      buildTree:(Float) -> View):Null<View> {
    for (w in workbenches) {
      if (!w.active()) continue;
      final view = w.hierarchyView(host, context, buildTree);
      if (view != null) return view;
    }
    return null;
  }

  /** Collects optional domain rows inserted above the generic property inspector for `selected`. */
  public function collectInspectorSelectedObjectRows(host:WorkbenchHost,
      selected:SceneItemView):Array<Keyed>
    return [
      for (w in workbenches)
        if (w.active())
        for (row in w.inspectorSelectedObjectRows(host, selected)) row
    ];

  /** Collects optional domain sections appended below the generic selected-object properties. */
  public function collectInspectorFooterSections(host:WorkbenchHost):Array<{key:String, view:View}>
    return [for (w in workbenches) if (w.active()) for (section in w.inspectorFooterSections(host)) section];

  /** Notifies all registered workbenches that dock workspace layout/panel state changed. */
  public function notifyWorkspaceChanged(workspace:DockWorkspaceModel, host:WorkbenchHost):Void {
    for (w in workbenches) w.onWorkspaceChanged(workspace, host);
  }

  /** Notifies all registered workbenches that the active document generation was replaced. */
  public function notifyDocumentChanged(host:WorkbenchHost):Void {
    for (w in workbenches) w.onDocumentChanged(host);
  }

  /** Refreshes open panel state across all registered workbenches once per host frame. */
  public function updateFrame(host:WorkbenchHost):Void {
    for (w in workbenches) w.onFrameUpdate(host);
  }

  /** Advances live presentation views across all registered workbenches after the main viewport updates. */
  public function tickPresentation(host:WorkbenchHost, deltaSeconds:Float):Void {
    for (w in workbenches) w.onPresentationTick(host, deltaSeconds);
  }

  /** Releases workbench-owned UI/GPU resources during editor shutdown. */
  public function disposeWorkbenches(host:WorkbenchHost):Void {
    for (w in workbenches) w.onDispose(host);
  }

  /** Registers every workbench's declared dock panel descriptors on `workspace`. */
  public function registerPanelDescriptors(workspace:DockWorkspaceModel):Void {
    for (w in workbenches) {
      for (descriptor in w.panelDescriptors()) workspace.register(descriptor);
    }
  }

  /** Where the panels of every workbench go in the editor's layouts, whether the workbench is active or not. */
  public function collectPanelPlacements():Array<RegisteredPanelPlacement>
    return [for (w in workbenches) for (entry in w.panelPlacements()) entry];

  /** Registers every workbench's dock panels and live contents on `workspace`. */
  public function registerPanels(workspace:DockWorkspaceModel, contents:Array<DockPanelContent>,
      host:WorkbenchHost):Void {
    for (w in workbenches) w.registerPanels(workspace, contents, host);
  }

  /** Collects optional header strips placed above the 3D viewport canvas. */
  public function collectViewportHeaders(host:WorkbenchHost, availableWidth:Float):Array<Keyed> {
    final out:Array<Keyed> = [];
    for (w in workbenches) {
      if (!w.active()) continue;
      final view = w.viewportHeader(host, availableWidth);
      if (view != null) out.push(Keyed('wb-header:${w.descriptor().id}', view));
    }
    return out;
  }

  /** Collects optional footer strips placed below the 3D viewport canvas. */
  public function collectViewportFooters(host:WorkbenchHost):Array<Keyed> {
    final out:Array<Keyed> = [];
    for (w in workbenches) {
      if (!w.active()) continue;
      final view = w.viewportFooter(host);
      if (view != null) out.push(Keyed('wb-footer:${w.descriptor().id}', view));
    }
    return out;
  }

  /** Collects optional HUD layers stacked over the 3D viewport canvas. */
  public function collectViewportHudLayers(host:WorkbenchHost, availableWidth:Float):Array<StackChild>
    return [for (w in workbenches) if (w.active()) for (layer in w.viewportHudLayers(host, availableWidth)) layer];

  /** Returns the first viewport shortcut strip contribution from an active workbench, or null. */
  public function findViewportShortcuts(host:WorkbenchHost):Null<ViewportShortcutContext> {
    for (w in workbenches) {
      if (!w.active()) continue;
      final context = w.viewportShortcuts(host);
      if (context != null) return context;
    }
    return null;
  }

  /** Collects pluggable viewport overlays from every workbench matching `context.documentDomain`. */
  public function collectViewportOverlays(context:WorkbenchContext):Array<ViewportOverlayLayer>
    return [for (w in forDomain(context.documentDomain)) for (layer in w.viewportOverlays(context)) layer];

  /** The caller disposes the handles. */
  public function collectViewportHandles(context:WorkbenchContext):Array<ViewportParameters> {
    final result:Array<ViewportParameters> = [];
    for (w in forDomain(context.documentDomain)) {
      final handles = w.viewportHandles(context);
      if (handles != null) result.push(handles);
    }
    return result;
  }
}
