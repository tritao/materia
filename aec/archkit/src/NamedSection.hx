package archkit;

import std.json.Json;

/** Authored cutting planes belong to the drawing document, independently of physical BIM objects. */
struct NamedSection {
  public final id:String;
  public final name:String;
  public final alongX:Bool;
  public final offset:Int;

  internal static function validate(plan:Plan):Result<Plan, String> {
    final names = new Map<String, Bool>();
    for (s in plan.binding.value.section) {
      final id = try Plan.identity(s.header);
      final name = s.header.labels[0].trim();
      if (names.exists(name)) return Err('Duplicate section name "$name"');
      names.set(name, true);
      if (s.plane != "xz" && s.plane != "yz") return Err('Section #$id needs plane "xz" or "yz"');
      _ = try Plan.mm(s.offset, 'Section #$id offset');
    }
    return Ok(plan);
  }

  public static function list(plan:Plan):Array<NamedSection> {
    return [for (s in plan.binding.value.section)
      new NamedSection(s.header.id ?? "", s.header.labels[0], s.plane == "xz", Math.round(s.offset.amount))];
  }

  public static function find(plan:Plan, id:String):Null<NamedSection>
    return list(plan).find(s -> s.id == id);

  public static function save(plan:Plan, id:Null<String>, label:String, alongX:Bool, offset:Int):Result<Plan, String> {
    final name = label.trim();
    if (name == "") return Err("Enter a section name");
    final plane = alongX ? "xz" : "yz";
    if (id == null) {
      final key = Authoring.allocator(plan)();
      final text = 'section ${Json.print(Text(name))} #$key { plane = "$plane" offset = ${offset}mm }';
      return Plan.resolve(try plan.binding.restructure([Insert(plan.binding.document.roots[0], text)]));
    }
    final current = find(plan, id);
    final block = plan.binding.document.byId(id);
    if (current == null || block == null) return Err("Missing section #" + id);
    final changes:Array<{field:std.document.Field, value:std.expression.Value}> = [];
    if (current.alongX != alongX) {
      final field = block.field("plane");
      if (field == null) return Err("Missing section plane");
      changes.push({field: field, value: Text(plane)});
    }
    if (current.offset != offset) {
      final field = block.field("offset");
      if (field == null) return Err("Missing section offset");
      switch field.expression {
        case Decimal(_, _), Negative(Decimal(_, _)):
        default: return Err("Formula-driven offset. Edit the driver or save a new section");
      }
      changes.push({field: field, value: Number(offset, "length")});
    }
    if (changes.length == 0 && current.name == name) return Ok(plan);
    var binding = try plan.binding.edit(changes);
    if (current.name != name) {
      final target = binding.document.byId(id);
      if (target == null) return Err("Missing section #" + id);
      binding = try binding.restructure([Rename(target, 0, name)]);
    }
    return Plan.resolve(binding);
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "section") return Err("Missing section #" + id);
    return Plan.resolve(try plan.binding.restructure([Delete(block)]));
  }
}
