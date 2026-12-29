package materia.cad.parametric;

/**
 * Feature types that packages above CadKit add to documents: sheet metal, castings, joint holes,
 * and external plugin features.
 *
 * Supports both a process-default registry (used by static methods for convenience) and isolated,
 * session-scoped `FeatureTypeRegistry` instances (`new FeatureTypeRegistry()` / `.fork()`) so
 * external or project-specific feature codecs do not leak across documents or sessions.
 */
class FeatureTypeRegistry {
  // No `= null` initializer: Haxeon runs `__init__` before static field initializers, so an explicit `= null`
  // would wipe providers registered by feature classes' `__init__` hooks.
  @:processWide("the default registry, under its own lock; made before the program has a second thread")
  static var defaults:Null<FeatureTypeRegistry>;

  static function __init__():Void sharedDefaults();

  final instanceLock = std.thread.Mutex();
  final instanceCodecs = Map<String, FeatureCodec>();
  final instanceProviderIds = Map<String, Bool>();
  final instancePendingProviders:Array<() -> Array<FeatureCodec>> = [];

  /**
   * Creates an isolated, session-scoped feature type registry.
   * When `includeBuiltin` is true (default), seeds it with a snapshot of all currently registered
   * built-in/linked feature codecs; later registrations on this instance stay strictly local to it.
   */
  public function new(includeBuiltin:Bool = true) {
    if (includeBuiltin) sharedDefaults().copyInto(this);
  }

  /** Creates an independent child registry inheriting all codecs currently in this registry. */
  public function fork():FeatureTypeRegistry {
    final copy = FeatureTypeRegistry(false);
    copyInto(copy);
    return copy;
  }

  function copyInto(copy:FeatureTypeRegistry):Void {
    instanceLock.acquire();
    defer instanceLock.release();
    drainInstanceProviders();
    for (type => codec in instanceCodecs) copy.instanceCodecs.set(type, codec);
  }

  /** Registers a lazy codec provider on this scoped registry instance. */
  public function registerCodecProvider(id:String, provider:() -> Array<FeatureCodec>):Void {
    if (id == null || id.trim() == "") throw ParametricError("feature provider id must not be empty");
    if (provider == null) throw ParametricError("feature provider must not be null");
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
    final pending = instancePendingProviders.copy();
    instancePendingProviders.truncate(0);
    for (provider in pending) {
      for (codec in provider()) addTo(instanceCodecs, codec);
    }
  }

  /** The default registry. Made by whichever `__init__` comes first, this class's or a provider's. */
  static function sharedDefaults():FeatureTypeRegistry {
    var known = defaults;
    if (known == null) {
      known = FeatureTypeRegistry(false);
      defaults = known;
    }
    return known;
  }

  /**
   * Registers a lazy codec provider (safe to call from `__init__`). Providers run before any lookup or explicit
   * registration, keeping `materia.cad.parametric` independent of concrete feature catalogs and `materia.cad.sheetmetal`.
   */
  public static function registerProvider(id:String, provider:() -> Array<FeatureCodec>):Void sharedDefaults()
    .registerCodecProvider(id, provider);

  /** Register `codec` on the default process registry. */
  public static function register(codec:FeatureCodec):Void sharedDefaults().registerCodec(codec);

  static function addTo(map:Map<String, FeatureCodec>, codec:FeatureCodec):Void {
    if (codec == null) throw ParametricError("feature codec must not be null");
    final type = codec.type();
    if (type == null || type.trim() == "" || type != type.trim())
      throw ParametricError("feature type name must be non-empty without surrounding spaces");
    final existing = map.get(type);
    if (existing == codec) return;
    if (existing != null) throw ParametricError("feature type is already registered: " + type);
    map.set(type, codec);
  }

  public static function isRegistered(type:String):Bool return sharedDefaults().has(type);

  public static function codec(type:String):Null<FeatureCodec> return sharedDefaults().resolve(type);

  /** Looks up `type` in `registry` when supplied, otherwise falls back to the default registry. */
  public static function resolveOrDefault(type:String, ?registry:FeatureTypeRegistry):Null<FeatureCodec>
    return registry != null ? registry.resolve(type) : codec(type);

  /** Checks whether `type` is registered in `registry` when supplied, otherwise the default registry. */
  public static function isRegisteredOrDefault(type:String, ?registry:FeatureTypeRegistry):Bool
    return registry != null ? registry.has(type) : isRegistered(type);
}
