package cadkit.parametric;

/**
 * Feature types that packages above CadKit add to documents: castings, joint holes and other domain features.
 *
 * A registered type is saved and restored through its `FeatureCodec`; everything else about it (evaluation, parameters,
 * dependencies, topology references, history rows) works as for a built-in feature. A document that names a type nobody
 * registered fails to decode, naming the type; it is never skipped.
 */
class FeatureTypeRegistry {
  // No `= null` initializers: Haxeon runs `__init__` before static field initializers, so explicit `= null`
  // would wipe providers registered by feature classes' `__init__` hooks.
  static var codecs:Null<Map<String, FeatureCodec>>;
  static var providerIds:Null<Map<String, Bool>>;
  static var pendingProviders:Null<Array<() -> Array<FeatureCodec>>>;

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

  /** Runs any registered lazy codec providers that have not been drained yet. */
  static function registerOwnTypes():Void {
    var pending = pendingProviders;
    if (pending == null || pending.length == 0) return;
    pendingProviders = [];
    for (provider in pending) for (codec in provider()) add(codec);
  }

  /** Register `codec` for its type. Registering the same codec again is a no-op; another codec for a taken type throws. */
  public static function register(codec:FeatureCodec):Void {
    registerOwnTypes();
    add(codec);
  }

  static function add(codec:FeatureCodec):Void {
    if (codec == null) throw new ParametricError("feature codec must not be null");
    var type = codec.type();
    if (type == null || type.trim() == "" || type != type.trim())
      throw new ParametricError("feature type name must be non-empty without surrounding spaces");
    var map = ensureMaps();
    var existing = map.get(type);
    if (existing == codec) return;
    if (existing != null) throw new ParametricError("feature type is already registered: " + type);
    map.set(type, codec);
  }

  public static function isRegistered(type:String):Bool {
    registerOwnTypes();
    return ensureMaps().exists(type);
  }

  public static function codec(type:String):Null<FeatureCodec> {
    registerOwnTypes();
    return ensureMaps().get(type);
  }

  /** Registered type names, sorted. */
  public static function types():Array<String> {
    registerOwnTypes();
    var result = [for (type in ensureMaps().keys()) type];
    std.Comparison.sort(result);
    return result;
  }
}
