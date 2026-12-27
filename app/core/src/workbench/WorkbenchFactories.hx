package app.core.workbench;

import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;

/**
 * Process-level hooks populated by the application composition root so domain UI packages
 * (such as `aec/bim-ui`) can create standard workbench registries, attach document-local
 * workbenches, and register contributed object kinds without importing `app`'s composition shell.
 */
class WorkbenchFactories {
  @:processWide("composition-root factory for standard workbench registries")
  static var standardFactory:Null<() -> WorkbenchRegistry> = null;
  @:processWide("registered document-owner workbench factories, configured at startup or in tests")
  static final ownerWorkbenchFactories:Array<(WorkbenchDocumentOwner) -> Array<Workbench>> = [];
  @:processWide("composition-root listener invoked when a document-local workbench is registered")
  static var onWorkbenchRegistered:Null<(Workbench) -> Void> = null;

  /** Install the factory used to create a fresh standard `WorkbenchRegistry` for new documents. */
  public static function setStandardFactory(escaping factory:() -> WorkbenchRegistry):Void
    standardFactory = factory;

  /** Register a factory producing document-local workbenches for a `WorkbenchDocumentOwner`. */
  public static function registerOwnerFactory(escaping factory:(WorkbenchDocumentOwner) -> Array<Workbench>):Void
    ownerWorkbenchFactories.push(factory);

  /** Install a listener invoked whenever a document-local workbench is registered via `notifyRegistered`. */
  public static function setRegistrationListener(escaping listener:(Workbench) -> Void):Void
    onWorkbenchRegistered = listener;

  /** Reset dynamic factories (primarily for tests). */
  public static function resetOwnerFactories():Void ownerWorkbenchFactories.truncate(0);

  /** Whether a standard workbench registry factory has been installed by the composition root. */
  public static function hasStandardFactory():Bool return standardFactory != null;

  /** Create a fresh standard `WorkbenchRegistry` using the configured factory (or an empty one if unset). */
  public static function createStandard():WorkbenchRegistry {
    final factory = standardFactory;
    return factory == null ? WorkbenchRegistry() : factory();
  }

  /** Instantiate all registered document-local workbenches for `owner`. */
  public static function createForOwner(owner:WorkbenchDocumentOwner):Array<Workbench> {
    final result:Array<Workbench> = [];
    for (factory in ownerWorkbenchFactories) {
      for (bench in factory(owner)) result.push(bench);
    }
    return result;
  }

  /** Notify the composition root when a document-local workbench is registered (e.g. to contribute object kinds). */
  public static function notifyRegistered(bench:Workbench):Void {
    final listener = onWorkbenchRegistered;
    if (listener != null) listener(bench);
  }
}
