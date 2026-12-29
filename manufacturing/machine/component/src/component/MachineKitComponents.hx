package materia.machine.component;

import std.thread.Once;

/**
 * MachineKit's built-in component recipes, registered lazily by higher-layer packages
 * (such as `materia-machine-standard`, `materia-machine-fluid`, `materia-machine-control`,
 * `materia-machine-drive`, and `machinekit`) via `registerBuiltinProvider`.
 */
class MachineKitComponents {
  // No `= null` initializer: Haxeon runs `__init__` before static field initializers,
  // so an explicit `= null` would wipe providers registered by package `__init__` hooks.
  @:processWide("builtin providers under their own lock; made on first __init__ or call")
  static var builtins:Null<BuiltinProviders>;

  @:processWide("the default registry, which applications add their recipes to, guarded")
  static final shared = Once<ComponentRegistry>();

  static function __init__():Void sharedBuiltins();

  static function sharedBuiltins():BuiltinProviders {
    var known = builtins;
    if (known == null) {
      known = BuiltinProviders();
      builtins = known;
    }
    return known;
  }

  /**
   * Registers an idempotent built-in recipe provider (safe to call from `__init__`).
   * Does not eagerly instantiate `shared`, preserving lazy default-registry loading.
   */
  public static function registerBuiltinProvider(id:String, provider:(ComponentRegistry) -> Void):Void {
    if (id == null || id.trim() == "") throw "Builtin component provider id must not be empty";
    if (provider == null) throw "Builtin component provider must not be null";
    final registered = sharedBuiltins();
    registered.lock.acquire();
    defer registered.lock.release();
    if (registered.ids.exists(id)) return;
    registered.ids.set(id, true);
    registered.providers.push(provider);
  }

  /** A new registry holding only the built-in recipes contributed by linked packages. */
  public static function standard():ComponentRegistry {
    final registry = ComponentRegistry();
    final registered = sharedBuiltins();
    registered.lock.acquire();
    final snapshot = registered.providers.copy();
    registered.lock.release();
    for (provider in snapshot) provider(registry);
    ComponentClassification.apply(registry);
    return registry;
  }

  /**
   * The registry saved assemblies load through unless the caller passes one: the built-ins plus
   * whatever an application registers into it before loading.
   */
  public static function defaultRegistry():ComponentRegistry {
    return shared.get(standard);
  }
}

/** The builtin recipe providers linked packages registered. */
private class BuiltinProviders {
  public final lock = std.thread.Mutex();
  public final ids:Map<String, Bool> = Map();
  public final providers:Array<(ComponentRegistry) -> Void> = [];

  public function new() {}
}
