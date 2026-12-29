package materia.arch;

import std.document.Field;
import std.expression.Value;
import std.json.Json;

private typedef EdgeOverrideSpec = {
  final name:String;
  final kind:String;
  final label:String;
  final existing:Null<String>;
  final unit:String;
}

/** A change of form and pitch is one edit, including transitions to and from flat. */
class RoofEdit {
  public static function save(plan:Plan, level:String, form:String, ridge:String, pitch:Int,
      thickness:Int, overhang:Int):Result<Plan, String> {
    final current = plan.building.roofs.find(r -> r.spec.level == level);
    if (current == null) {
      final id = Authoring.allocator(plan)();
      final text =
        'roof "Roof" #$id {\n  level = ${Json.print(Text(level))}\n  form = ${Json.print(Text(form))}\n  ridge = ${Json.print(Text(ridge))}\n  pitch = $pitch\n  thickness = ${thickness}mm\n  overhang = ${overhang}mm\n}';
      return plan.resolveBinding(try plan.binding.restructure([Insert(plan.binding.document.roots[0], text)]));
    }
    final s = current.spec;
    final block = plan.binding.document.byId(s.id);
    if (block == null) return Err("Missing roof");
    final changes:Array<{field:Field, value:Value}> = [];
    function set(name:String, value:Value):Result<Void, String> {
      final field = block?.field(name);
      if (field == null) return Err('Missing roof field $name');
      changes.push({field: field, value: value});
      return Ok();
    }
    if (s.form != form) try set("form", Text(form));
    if (s.ridge != ridge) try set("ridge", Text(ridge));
    if (s.pitch != pitch) try set("pitch", Number(pitch, ""));
    if (s.thickness != thickness) try set("thickness", Number(thickness, "length"));
    if (s.overhang != overhang) try set("overhang", Number(overhang, "length"));
    if (changes.length == 0) return Ok(plan);
    return plan.resolveBinding(try plan.binding.edit(changes));
  }

  /** The pitch that `form` accepts, as close to `pitch` as it allows: flat has none, and only mono may fall either way. */
  public static function pitchFor(form:String, pitch:Int):Int
    return if (form == "flat") 0 else if (pitch == 0) 30 else if (form == "mono") pitch else (Math.abs(pitch)).toInt();

  /** Changes the form alone, with the pitch that the new form needs. */
  public static function setForm(plan:Plan, id:String, form:String):Result<Plan, String> {
    final roof = plan.building.roofs.find(r -> r.spec.id == id);
    if (roof == null) return Err("Select a roof");
    final s = roof.spec;
    return save(plan, s.level, form, s.ridge, pitchFor(form, s.pitch), s.thickness, s.overhang);
  }

  /** Toggle just the selected eave. Never overwrite the parent pitch or its expression. */
  public static function toggleEnd(plan:Plan, id:String, end:materia.bim.core.RoofEnd):Result<Plan, String> {
    final roof = plan.building.roofs.find(r -> r.spec.id == id);
    final block = plan.binding.document.byId(id);
    if (roof == null || roof.spec.form != "hip" || block == null || !roof.ends.exists(e -> e.owner == end.owner
      && e.face == end.face && e.gableId == end.gableId)) {
      return Err("Select a current hip roof end");
    }
    final existing = end.gableId;
    if (existing != null) {
      final child = plan.binding.document.byId(existing);
      if (child == null || child.kind != "gable") return Err("Missing gable override");
      return plan.resolveBinding(try plan.binding.restructure([Delete(child)]));
    }
    final key = Authoring.allocator(plan)();
    final owner = Json.print(Text(end.owner));
    final text = 'gable "Gable" #$key { owner = $owner face = "${end.face}" }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(block, text)]));
  }

  /** A direct manipulation must never shadow a formula with a new literal. */
  static function literal(plan:Plan, id:String, name:String):Bool {
    final field = plan.binding.document.byId(id)?.field(name);
    if (field == null) return false;
    return switch field.expression {
      case Decimal(_, _): true;
      default: false;
    };
  }

  public static function pitchEditable(plan:Plan, id:String, end:materia.bim.core.RoofEnd):Bool
    return end.gableId == null && plan.building.roofs.exists(r -> r.spec.id == id && r.spec.form == "hip")
      && literal(plan, end.slope?.id ?? id, "pitch");

  public static function overhangEditable(plan:Plan, id:String, end:materia.bim.core.RoofEnd):Bool
    return literal(plan, end.eave?.id ?? id, "overhang");

  public static function setPitch(plan:Plan, id:String, end:materia.bim.core.RoofEnd,
      pitch:Null<Int>):Result<Plan, String> {
    if (pitch != null && pitch <= 0) return Err("Edge pitch must be positive");
    if (!pitchEditable(plan, id, end)) return Err("Edit the pitch expression in HXON");
    return setEdge(plan, id, end, pitch, {
      name: "pitch",
      kind: "slope",
      label: "Slope",
      existing: end.slope?.id,
      unit: ""
    });
  }

  public static function setOverhang(plan:Plan, id:String, end:materia.bim.core.RoofEnd,
      mm:Null<Int>):Result<Plan, String> {
    if (mm != null && mm < 0) return Err("Edge overhang must be non-negative");
    if (!overhangEditable(plan, id, end)) return Err("Edit the overhang expression in HXON");
    return setEdge(plan, id, end, mm, {
      name: "overhang",
      kind: "eave",
      label: "Eave",
      existing: end.eave?.id,
      unit: "mm"
    });
  }

  /** Null restores inheritance without changing the parent or sibling overrides. */
  static function setEdge(plan:Plan, id:String, end:materia.bim.core.RoofEnd, value:Null<Int>,
      spec:EdgeOverrideSpec):Result<Plan, String> {
    final roof = plan.building.roofs.find(r -> r.spec.id == id);
    final block = plan.binding.document.byId(id);
    if (roof == null || block == null || !roof.ends.exists(e -> e.owner == end.owner && e.face == end.face
      && e.gableId == end.gableId && e.slope?.id == end.slope?.id && e.slope?.pitch == end.slope?.pitch
      && e.eave?.id == end.eave?.id && e.eave?.overhang == end.eave?.overhang)) {
      return Err("Select a current roof end");
    }
    if (spec.existing != null) {
      final child = plan.binding.document.byId(spec.existing);
      if (child == null || child.kind != spec.kind) return Err('Missing ${spec.kind} override');
      final field = child.field(spec.name);
      if (field == null) return Err('Missing ${spec.name}');
      if (value == null) return plan.resolveBinding(try plan.binding.restructure([Delete(child)]));
      return plan.resolveBinding(try plan.binding.edit([{
        field: field,
        value: Number(value, spec.unit == "mm" ? "length" : "")
      }]));
    }
    if (value == null) return Ok(plan);
    final key = Authoring.allocator(plan)();
    final owner = Json.print(Text(end.owner));
    final text =
      '${spec.kind} "${spec.label}" #$key { owner = $owner face = "${end.face}" ${spec.name} = $value${spec.unit} }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(block, text)]));
  }

  public static function addPenetration(plan:Plan, id:String, x:Int, y:Int, kind:String):Result<Plan, String> {
    final roof = plan.binding.document.byId(id);
    if (roof == null || roof.kind != "roof") return Err("Select a roof");
    final fields = switch kind {
      case "chimney": 'profile = "rectangular" width = 600mm depth = 450mm height = 1200mm thickness = 100mm';
      case "vent": 'profile = "circular" width = 250mm depth = 250mm height = 500mm thickness = 5mm';
      case "pipe": 'profile = "circular" width = 110mm depth = 110mm height = 600mm thickness = 3mm';
      default: return Err("Choose chimney, vent or pipe");
    };
    final key = Authoring.allocator(plan)();
    final afterFirst = kind.indexAfter(kind.startIndex());
    final label = kind.slice(kind.startIndex(), afterFirst).toUpperCase() + kind.slice(afterFirst);
    final text = 'penetration "$label" #$key { kind = "$kind" x = ${x}mm y = ${y}mm $fields }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(roof, text)]));
  }

  public static function removePenetration(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "penetration") return Err("Select a roof penetration");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }

  public static function addDormer(plan:Plan, id:String, x:Int, y:Int):Result<Plan, String> {
    final roof = plan.binding.document.byId(id);
    if (roof == null || roof.kind != "roof") return Err("Select a roof");
    final key = Authoring.allocator(plan)();
    final text =
      'dormer "Dormer" #$key { x = ${x}mm y = ${y}mm width = 1800mm depth = 1600mm height = 1250mm form = "gable" pitch = 25 junction = "auto" overhang = 150mm }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(roof, text)]));
  }

  public static function removeDormer(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "dormer") return Err("Select a dormer");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }

  public static function addSkylight(plan:Plan, id:String, x:Int, y:Int):Result<Plan, String> {
    final roof = plan.binding.document.byId(id);
    if (roof == null || roof.kind != "roof") return Err("Select a roof");
    final key = Authoring.allocator(plan)();
    final text = 'skylight "Skylight" #$key { x = ${x}mm y = ${y}mm width = 900mm depth = 1200mm }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(roof, text)]));
  }

  public static function removeSkylight(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "skylight") return Err("Select a skylight");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "roof") return Err("Missing roof");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }
}
