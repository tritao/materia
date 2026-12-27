package app.workbench;

import app.bim.ArchitectureSession;
import app.editor.ObjectKindProvider;

/**
 * Composes the workbenches each document ships with (same on desktop and browser), plus any
 * plugin workbench factories registered at startup.
 */
class BuiltinWorkbenches {
  @:processWide("registered workbench plugin factories, configured at startup or in tests")
  static final pluginFactories:Array<() -> Workbench> = [];
  @:processWide("registered architecture workbench plugin factories, configured at startup or in tests")
  static final architecturePluginFactories:Array<(ArchitectureSession) -> Workbench> = [];

  /** Register an additional `Workbench` factory included in every `standard()` registry. */
  public static function registerPluginFactory(escaping factory:() -> Workbench):Void
    pluginFactories.push(factory);

  /** Register an additional document-local `Workbench` factory attached to building documents. */
  public static function registerArchitecturePluginFactory(escaping factory:(ArchitectureSession) -> Workbench):Void
    architecturePluginFactories.push(factory);

  /** Clear dynamically registered plugin workbench factories (primarily for tests). */
  public static function resetPluginFactories():Void {
    pluginFactories.truncate(0);
    architecturePluginFactories.truncate(0);
  }

  /**
   * Registers the default workbenches in deterministic session-provider order (sheets before tools,
   * machines before missions), followed by any registered plugin workbenches.
   */
  public static function registerDefaults(registry:WorkbenchRegistry):Void {
    registry.register(CadWorkbench.create());
    registry.register(SketchWorkbench.create());
    registry.register(AssemblyWorkbench.create());
    registry.register(CncWorkbench.create());
    registry.register(SimulationWorkbench.create());
    registry.register(BimWorkbench.create());
    for (factory in pluginFactories) registry.register(factory());
  }

  public static function standard():WorkbenchRegistry {
    final registry = new WorkbenchRegistry();
    registerDefaults(registry);
    return registry;
  }

  /** Object kinds contributed by the built-in workbenches (used to prime `ObjectKindRegistry`). */
  public static function defaultObjectKindProviders():Array<ObjectKindProvider>
    return standard().collectObjectKindProviders();

  /** New instances of the document-local workbenches each building document has. */
  public static function architecture(state:ArchitectureSession):Array<Workbench> {
    final result:Array<Workbench> = [new app.plugins.LgsWorkbench(state)];
    for (factory in architecturePluginFactories) result.push(factory(state));
    return result;
  }
}
