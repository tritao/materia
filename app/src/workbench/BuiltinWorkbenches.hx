package app.workbench;

import app.core.editor.ObjectKindProvider;
import app.core.editor.ObjectKindProvider.ObjectKindContributor;
import app.core.editor.ObjectKindProvider.WorkbenchObjectKinds;
import app.core.editor.ObjectKindRegistry;
import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchFactories;
import app.core.workbench.WorkbenchRegistry;
import app.ui.EditorScene;
import bimkit.ui.ArchitectureSession;
import cadkit.ui.CadObjectKinds;
import cadkit.ui.HxonPartProject;
import machinekit.ui.CadExtrusionModel;

/**
 * Composes the workbenches each document ships with (same on desktop and browser), plus any
 * plugin workbench factories registered at startup.
 */
class BuiltinWorkbenches {
  @:processWide("registered workbench plugin factories, configured at startup or in tests")
  static final pluginFactories:Array<() -> Workbench> = [];
  @:processWide("registered architecture workbench plugin factories, configured at startup or in tests")
  static final architecturePluginFactories:Array<(ArchitectureSession) -> Workbench> = [];
  @:processWide("idempotent startup guard for wiring app-core WorkbenchFactories")
  static var factoriesInstalled:Bool = false;

  /** Wire `WorkbenchFactories` in `app-core` to the built-in workbenches and `ObjectKindRegistry`. */
  public static function ensureFactoriesInstalled():Void {
    if (factoriesInstalled) return;
    factoriesInstalled = true;
    WorkbenchFactories.setStandardFactory(standard);
    WorkbenchFactories.registerOwnerFactory(owner -> owner is ArchitectureSession ? architecture(owner) : []);
    WorkbenchFactories.setRegistrationListener(bench -> {
      if (bench is ObjectKindContributor) ObjectKindRegistry.contribute(bench.objectKindProviders());
    });
    HxonPartProject.setSceneFactory((item, owner, meshes) -> EditorScene([item], owner, null, meshes));
    CadObjectKinds.registerStepPropertyContributor((model, prefix,
      result) -> CadExtrusionModel.appendSupplierProperties(model, prefix,
      "User-selected STEP; not independently verified", result));
  }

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
    ensureFactoriesInstalled();
    final registry = WorkbenchRegistry();
    registerDefaults(registry);
    return registry;
  }

  /** Object kinds contributed by the built-in workbenches (used to prime `ObjectKindRegistry`). */
  public static function defaultObjectKindProviders():Array<ObjectKindProvider>
    return WorkbenchObjectKinds.collect(standard());

  /** New instances of the document-local workbenches each building document has. */
  public static function architecture(state:ArchitectureSession):Array<Workbench> {
    final result:Array<Workbench> = [framingkit.ui.LgsWorkbench(state)];
    for (factory in architecturePluginFactories) result.push(factory(state));
    return result;
  }
}
