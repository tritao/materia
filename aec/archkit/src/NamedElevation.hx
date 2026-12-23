package archkit;

import bimkit.core.Boundary.Face;
import std.json.Json;

/** The direction names the side of the building where the observer stands. */
struct NamedElevation {
  public final id:String;
  public final name:String;
  public final side:Face;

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
    final names = new Map<String, Bool>();
    for (view in plan.binding.value.elevation) {
      _ = try Plan.identity(view.header);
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
        case Err(error): throw new Exception('Elevation #${v.header.id}: $error');
      };
      new NamedElevation(v.header.id ?? "", v.header.labels[0], side);
    }];

  public static function find(plan:Plan, id:String):Null<NamedElevation>
    return list(plan).find(v -> v.id == id);

  public static function save(plan:Plan, id:Null<String>, label:String, side:Face):Result<Plan, String> {
    final name = label.trim();
    if (name == "") return Err("Enter an elevation name");
    final value = title(side).toLowerCase();
    if (id == null) {
      final key = Authoring.allocator(plan)();
      final text = 'elevation ${Json.print(Text(name))} #$key { from = "$value" }';
      return Plan.resolve(try plan.binding.restructure([Insert(plan.binding.document.roots[0], text)]));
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
    return binding == plan.binding ? Ok(plan) : Plan.resolve(binding);
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "elevation") return Err("Missing elevation #" + id);
    return Plan.resolve(try plan.binding.restructure([Delete(block)]));
  }
}
