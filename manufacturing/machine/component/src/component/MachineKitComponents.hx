package materia.machine.component;

import std.thread.Once;

/**
 * MachineKit's built-in component recipes, registered lazily by higher-layer packages
 * (such as `materia-machine-standard`, `materia-machine-fluid`, `materia-machine-power`,
 * `materia-machine-transmission`, and `machinekit`) via `registerBuiltinProvider`.
 */
class MachineKitComponents {
  // No `= null` initializers: Haxeon runs `__init__` before static field initializers,
  // so explicit `= null` would wipe providers registered by package `__init__` hooks.
  @:processWide("guards builtin provider registration; made on first __init__ or call")
  static var providerLock:Null<std.thread.Mutex>;
  @:processWide("registered builtin provider ids, under providerLock")
  static var providerIds:Null<Map<String, Bool>>;
  @:processWide("registered builtin providers, under providerLock")
  static var providers:Null<Array<(ComponentRegistry) -> Void>>;

  @:processWide("the default registry, which applications add their recipes to, guarded")
  static final shared = Once<ComponentRegistry>();

  static function __init__():Void sharedLock();

  static function sharedLock():std.thread.Mutex {
    var known = providerLock;
    if (known == null) {
      known = std.thread.Mutex();
      providerLock = known;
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
    final held = sharedLock();
    held.acquire();
    defer held.release();
    var ids = providerIds;
    if (ids == null) {
      ids = Map();
      providerIds = ids;
    }
    if (ids.exists(id)) return;
    ids.set(id, true);
    var list = providers;
    if (list == null) {
      list = [];
      providers = list;
    }
    list.push(provider);
  }

  /** A new registry holding only the built-in recipes contributed by linked packages. */
  public static function standard():ComponentRegistry {
    final registry = ComponentRegistry();
    var snapshot:Array<(ComponentRegistry) -> Void>;
    final held = sharedLock();
    held.acquire();
    snapshot = providers?.copy() ?? [];
    held.release();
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
