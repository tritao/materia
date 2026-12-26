package componentkit;

/** Host-selected, scoped registry of neutral ComponentDescriptors.
    Never global; each project/session owns or forks its own instance. */
class ComponentRegistry {
  final byKey:Map<String, ComponentDescriptor>;
  final latestById:Map<String, ComponentDescriptor>;

  public function new() {
    byKey = new Map();
    latestById = new Map();
  }

  public function register(descriptor:ComponentDescriptor):Result<Void, String> {
    if (descriptor.id.trim() == "") return Err("Component ID must not be empty");
    if (descriptor.version.trim() == "") return Err('Component "${descriptor.id}" version must not be empty');
    final key = versionKey(descriptor.id, descriptor.version);
    if (byKey.exists(key)) return Err('Duplicate component registration for $key');
    byKey.set(key, descriptor);
    latestById.set(descriptor.id, descriptor);
    return Ok();
  }

  /** Resolve a component by exact ID and optional exact version pin. */
  public function resolve(id:String, ?version:String):Result<ComponentDescriptor, String> {
    if (version != null && version != "") {
      final found = byKey.get(versionKey(id, version));
      return found != null ? Ok(found) : Err('Missing component "$id" version "$version"');
    }
    final latest = latestById.get(id);
    return latest != null ? Ok(latest) : Err('Missing component "$id"');
  }

  public function has(id:String, ?version:String):Bool return resolve(id, version).isOk();

  public function list():Array<ComponentDescriptor> {
    final items = [for (d in byKey) d];
    items.sort((a, b) -> {
      final cmp = std.Comparison.compare(a.id, b.id);
      return cmp != 0 ? cmp : std.Comparison.compare(a.version, b.version);
    });
    return items;
  }

  /** Create an isolated copy so one project's registrations never leak into another. */
  public function fork():ComponentRegistry {
    final copy = new ComponentRegistry();
    for (key => d in byKey) copy.byKey.set(key, d);
    for (id => d in latestById) copy.latestById.set(id, d);
    return copy;
  }

  static function versionKey(id:String, version:String):String return id + "@" + version;
}
