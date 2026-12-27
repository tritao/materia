package cadkit.parametric;

/**
 * Feature types that packages above CadKit add to documents: sheet metal, castings, joint holes,
 * and external plugin features.
 *
 * Supports both a process-default registry (used by static methods for convenience) and isolated,
 * session-scoped `FeatureTypeRegistry` instances (`new FeatureTypeRegistry()` / `.fork()`) so
 * external or project-specific feature codecs do not leak across documents or sessions.
 */
class FeatureTypeRegistry {
  // No `= null` initializers: Haxeon runs `__init__` before static field initializers, so explicit `= null`
  // would wipe providers registered by feature classes' `__init__` hooks.
  @:processWide("guards the default registry; made before the program has a second thread")
  static var lock:Null<std.thread.Mutex>;
  @:processWide("the feature types the program links, under lock")
  static var codecs:Null<Map<String, FeatureCodec>>;
  @:processWide("the providers the program links, under lock")
  static var providerIds:Null<Map<String, Bool>>;
  @:processWide("the providers not run yet, under lock")
  static var pendingProviders:Null<Array<() -> Array<FeatureCodec>>>;

  static function __init__():Void sharedLock();

  final instanceLock = new std.thread.Mutex();
  final instanceCodecs = new Map<String, FeatureCodec>();
  final instanceProviderIds = new Map<String, Bool>();
  final instancePendingProviders:Array<() -> Array<FeatureCodec>> = [];

  /**
   * Creates an isolated, session-scoped feature type registry.
   * When `includeBuiltin` is true (default), seeds it with a snapshot of all currently registered
   * built-in/linked feature codecs; later registrations on this instance stay strictly local to it.
   */
  public function new(includeBuiltin:Bool = true) {
    if (includeBuiltin) {
      var held = sharedLock();
      held.acquire();
      defer held.release();
      registerOwnTypes();
      for (type => codec in ensureMaps()) instanceCodecs.set(type, codec);
    }
  }

  /** Creates an independent child registry inheriting all codecs currently in this registry. */
  public function fork():FeatureTypeRegistry {
    var copy = new FeatureTypeRegistry(false);
    instanceLock.acquire();
    defer instanceLock.release();
    drainInstanceProviders();
    for (type => codec in instanceCodecs) copy.instanceCodecs.set(type, codec);
    return copy;
  }

  /** Registers a lazy codec provider on this scoped registry instance. */
  public function registerCodecProvider(id:String, provider:() -> Array<FeatureCodec>):Void {
    if (id == null || id.trim() == "") throw new ParametricError("feature provider id must not be empty");
    if (provider == null) throw new ParametricError("feature provider must not be null");
    instanceLock.acquire();
    defer instanceLock.release();
    if (instanceProviderIds.exists(id)) return;
    instanceProviderIds.set(id, true);
    instancePendingProviders.push(provider);
  }

  /** Registers `codec` on this scoped registry instance without affecting other sessions. */
  public function registerCodec(codec:FeatureCodec):Void {
    instanceLock.acquire();
    defer instanceLock.release();
    drainInstanceProviders();
    addTo(instanceCodecs, codec);
  }

  /** Whether `type` is registered in this scoped registry instance. */
  public function has(type:String):Bool {
    instanceLock.acquire();
    defer instanceLock.release();
    drainInstanceProviders();
    return instanceCodecs.exists(type);
  }

  /** Looks up the codec for `type` in this scoped registry instance. */
  public function resolve(type:String):Null<FeatureCodec> {
    instanceLock.acquire();
    defer instanceLock.release();
    drainInstanceProviders();
    return instanceCodecs.get(type);
  }

  function drainInstanceProviders():Void {
    if (instancePendingProviders.length == 0) return;
    var pending = instancePendingProviders.copy();
    instancePendingProviders.truncate(0);
    for (provider in pending) {
      for (codec in provider()) addTo(instanceCodecs, codec);
    }
  }

  /**
   * Guards the default registry. Made by whichever `__init__` comes first, this class's or a provider's.
   */
  static function sharedLock():std.thread.Mutex {
    var known = lock;
    if (known == null) {
      known = new std.thread.Mutex();
      lock = known;
    }
    return known;
  }

  static function ensureMaps():Map<String, FeatureCodec> {
    var map = codecs;
    if (map == null) {
      map = new Map();
      codecs = map;
    }
    return map;
  }

  /**
   * Registers a lazy codec provider (safe to call from `__init__`). Providers run before any lookup or explicit
   * registration, keeping `cadkit.parametric` independent of concrete feature catalogs and `cadkit.sheetmetal`.
   */
  public static function registerProvider(id:String, provider:() -> Array<FeatureCodec>):Void {
    if (id == null || id.trim() == "") throw new ParametricError("feature provider id must not be empty");
    if (provider == null) throw new ParametricError("feature provider must not be null");
    var held = sharedLock();
    held.acquire();
    defer held.release();
    var ids = providerIds;
    if (ids == null) {
      ids = new Map();
      providerIds = ids;
    }
    if (ids.exists(id)) return;
    ids.set(id, true);
    var pending = pendingProviders;
    if (pending == null) {
      pending = [];
      pendingProviders = pending;
    }
    pending.push(provider);
  }

  static function registerOwnTypes():Void {
    var pending = pendingProviders;
    if (pending == null || pending.length == 0) return;
    pendingProviders = [];
    for (provider in pending) {
      for (codec in provider()) addTo(ensureMaps(), codec);
    }
  }

  /** Register `codec` on the default process registry. */
  public static function register(codec:FeatureCodec):Void {
    var held = sharedLock();
    held.acquire();
    defer held.release();
    registerOwnTypes();
    addTo(ensureMaps(), codec);
  }

  static function addTo(map:Map<String, FeatureCodec>, codec:FeatureCodec):Void {
    if (codec == null) throw new ParametricError("feature codec must not be null");
    var type = codec.type();
    if (type == null || type.trim() == "" || type != type.trim())
      throw new ParametricError("feature type name must be non-empty without surrounding spaces");
    var existing = map.get(type);
    if (existing == codec) return;
    if (existing != null) throw new ParametricError("feature type is already registered: " + type);
    map.set(type, codec);
  }

  public static function isRegistered(type:String):Bool {
    var held = sharedLock();
    held.acquire();
    defer held.release();
    registerOwnTypes();
    return ensureMaps().exists(type);
  }

  public static function codec(type:String):Null<FeatureCodec> {
    var held = sharedLock();
    held.acquire();
    defer held.release();
    registerOwnTypes();
    return ensureMaps().get(type);
  }

  /** Looks up `type` in `registry` when supplied, otherwise falls back to the default registry. */
  public static function resolveOrDefault(type:String, ?registry:FeatureTypeRegistry):Null<FeatureCodec>
    return registry != null ? registry.resolve(type) : codec(type);

  /** Checks whether `type` is registered in `registry` when supplied, otherwise the default registry. */
  public static function isRegisteredOrDefault(type:String, ?registry:FeatureTypeRegistry):Bool
    return registry != null ? registry.has(type) : isRegistered(type);
}
