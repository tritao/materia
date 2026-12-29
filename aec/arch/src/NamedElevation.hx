package materia.arch;

import materia.bim.core.Boundary.Face;
import std.json.Json;

/** The direction names the side of the building where the observer stands. */
struct NamedElevation {
  public final id:String;
  public final name:String;
  public final side:Face;
  public final marker:Null<{x:Float, y:Float}>;

  public static function title(side:Face):String return switch side {
    case South: "South";
    case North: "North";
    case East: "East";
    case West: "West";
  }

  static function parse(value:String):Result<Face, String> return switch value {
    case "south": Ok(South);
    case "north": Ok(North);
    case "east": Ok(East);
    case "west": Ok(West);
    default: Err('Invalid elevation side "$value". Use north, south, east or west');
  }

  internal static function validate(plan:Plan):Result<Plan, String> {
    final names = Map<String, Bool>();
    for (view in plan.binding.value.elevation) {
      final id = try Plan.identity(view.header);
      final block = plan.binding.document.byId(id);
      if (block == null || (block.field("markerX") == null) != (block.field("markerY") == null))
        return Err('Set both markerX and markerY for elevation #$id');
      _ = try Plan.mm(view.markerX, '#$id.markerX');
      _ = try Plan.mm(view.markerY, '#$id.markerY');
      final name = view.header.labels[0].trim();
      if (names.exists(name)) return Err('Duplicate elevation name "$name"');
      names.set(name, true);
      _ = try parse(view.from);
    }
    return Ok(plan);
  }

  public static function list(plan:Plan):Array<NamedElevation>
    return [for (v in plan.binding.value.elevation) {
      final side = switch parse(v.from) {
        case Ok(face): face;
        case Err(error): throw Exception('Elevation #${v.header.id}: $error');
      };
      NamedElevation(v.header.id ?? "", v.header.labels[0], side,
        plan.binding.document.byId(v.header.id ?? "")?.field("markerX") == null ? null : {
          x: v.markerX.amount,
          y: v.markerY.amount
        });
    }];

  public static function find(plan:Plan, id:String):Null<NamedElevation>
    return list(plan).find(v -> v.id == id);

  /** A null position restores automatic placement. Rebind the pair as one edit. */
  public static function position(plan:Plan, id:String, point:Null<{x:Int, y:Int}>):Result<Plan, String> {
    var doc = plan.binding.document;
    for (name in ["markerX", "markerY"]) {
      final block = doc.byId(id);
      if (block == null || block.kind != "elevation") return Err("Select a saved elevation");
      final field = block.field(name);
      if (field != null) {
        switch field.expression {
          case Decimal(_, _), Negative(Decimal(_, _)):
          default: return Err("Edit the elevation marker formula in Code");
        }
      }
      if (point == null && field == null) continue;
      final change = if (point == null && field != null) doc.removeField(field) else doc.setField(block, name,
        (if (point == null) 0 else if (name == "markerX") point.x else point.y) + "mm");
      doc = switch change {
        case Err(problem): return Err(problem.message);
        case Ok(next): next;
      }
    }
    return doc == plan.binding.document ? Ok(plan) : plan.resolveBinding(try plan.binding.rebind(doc),
      plan.idHighWater);
  }

  public static function save(plan:Plan, id:Null<String>, label:String, side:Face):Result<Plan, String> {
    final name = label.trim();
    if (name == "") return Err("Enter an elevation name");
    final value = title(side).toLowerCase();
    if (id == null) {
      final key = Authoring.allocator(plan)();
      final text = 'elevation ${Json.print(Text(name))} #$key { from = "$value" }';
      return plan.resolveBinding(try plan.binding.restructure([Insert(plan.binding.document.roots[0], text)]));
    }
    final current = find(plan, id);
    final block = plan.binding.document.byId(id);
    if (current == null || block == null) return Err("Missing elevation #" + id);
    var binding = plan.binding;
    if (current.side != side) {
      final field = block.field("from");
      if (field == null) return Err("Missing elevation side");
      binding = try binding.edit([{field: field, value: Text(value)}]);
    }
    if (current.name != name) {
      final target = binding.document.byId(id);
      if (target == null) return Err("Missing elevation #" + id);
      binding = try binding.restructure([Rename(target, 0, name)]);
    }
    return binding == plan.binding ? Ok(plan) : plan.resolveBinding(binding);
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "elevation") return Err("Missing elevation #" + id);
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }
}
