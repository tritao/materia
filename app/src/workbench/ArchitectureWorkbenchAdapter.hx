package app.workbench;

import app.bim.ArchitectureSession;
import app.bim.ArchitectureWorkbench;
import app.editor.ObjectKindProvider;
import app.editor.chrome.RibbonBar.RibbonTab;
import app.ui.ViewportParameters;
import app.workbench.Workbench.WorkbenchContext;
import app.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.widgets.Keyed;
import processkit.session.SessionProvider;
import std.collections.ReadonlyArray;

/** An architecture workbench as a general one. It contributes only to the session it belongs to. */
class ArchitectureWorkbenchAdapter implements Workbench {
  public final workbench:ArchitectureWorkbench;
  final state:ArchitectureSession;
  final description:WorkbenchDescriptor;

  public function new(workbench:ArchitectureWorkbench, state:ArchitectureSession) {
    this.workbench = workbench;
    this.state = state;
    description = new WorkbenchDescriptor(workbench.id(), workbench.title(), Architecture,
      workbench.title() + " tools for building documents", workbench.active(),
      [for (command in workbench.commands(state)) command.id]);
  }

  public function descriptor():WorkbenchDescriptor return description;
  public function active():Bool return workbench.active();

  public function setActive(enabled:Bool):Void {
    if (enabled != workbench.active()) workbench.toggle(state, state.currentScene());
  }

  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void
    commands.registerAll(workbench.commands(state));
  public function sessionProviders():ReadonlyArray<SessionProvider> return workbench.sessionProviders();
  public function objectKindProviders():Array<ObjectKindProvider> return workbench.objectKindProviders();

  public function ribbonTabs(context:WorkbenchContext):Array<RibbonTab> {
    final scene = context.scene;
    return scene == null || context.architectureSession != state ? [] : [workbench.tab(state, scene)];
  }

  public function ribbonControls(context:WorkbenchContext):Array<Array<Keyed>> {
    final scene = context.scene;
    return scene == null || context.architectureSession != state ? []
      : workbench.controls(state, scene, context.files);
  }

  public function inspectorProperties(context:WorkbenchContext, selectedId:String,
      rows:Array<PropertyDescriptor>):Void {
    if (context.architectureSession == state) workbench.properties(state, selectedId, rows);
  }

  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters> {
    final scene = context.scene;
    return scene == null || context.architectureSession != state ? null : workbench.handles(state, scene);
  }
}
