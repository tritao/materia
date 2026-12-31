package materia.component;

/** Host-selected, scoped registry of neutral ComponentDescriptors.
    Never global; each project/session owns or forks its own instance. */
class ComponentRegistry {
  final byKey:Map<String, ComponentDescriptor>;
  final latestById:Map<String, ComponentDescriptor>;

  /** Reads this registry's part documents; a registry without one holds only the components registered in it. */
  public final partFormat:Null<PartFormatProvider>;

  public function new(?partFormat:PartFormatProvider) {
    this.partFormat = partFormat;
    byKey = Map();
    latestById = Map();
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

  /**
   * Resolve a component reference. `"<component>#<body>"` is one body of a multi-body part, which `partFormat` reads;
   * any other reference resolves as `resolve` does.
   */
  public function resolveReference(reference:String, ?version:String):Result<ComponentDescriptor, String> {
    if (!reference.contains("#") || has(reference, version)) return resolve(reference, version);
    final format = partFormat;
    if (format == null) return Err('Component "$reference": this registry has no part format provider');
    return format.resolveReference(this, reference, version);
  }

  /** The component a part document declares, without registering it. */
  public function describePart(documentId:String, source:String, version:String = "1.0.0",
      ?sourcePath:String):Result<ComponentDescriptor, String> {
    final format = partFormat;
    if (format == null) return Err('Part "$documentId": this registry has no part format provider');
    return format.describe(documentId, source, version, sourcePath);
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
    final copy = ComponentRegistry(partFormat);
    for (key => d in byKey) copy.byKey.set(key, d);
    for (id => d in latestById) copy.latestById.set(id, d);
    return copy;
  }

  static function versionKey(id:String, version:String):String return id + "@" + version;
}
