package archkit;

import archkit.BuildingInput.LockInput;
import std.schema.Binding;

/** Resolve positions against the proposed baseline before checking trims and
    collisions. Only literal offsets are writable. Loading HXON never solves. */
internal class OpeningConstraints {
  final base:Plan;
  final binding:Binding<BuildingInput>;
  final locks = new Map<String, Array<LockInput>>();
  final arrays = new Map<String, Array<String>>();
  final offsets = new Map<String, Int>();
  final changes:Array<{field:std.document.Field, value:std.expression.Value}> = [];

  public function new(base:Plan, binding:Binding<BuildingInput>) {
    this.base = base;
    this.binding = binding;
    for (level in binding.value.level) {
      for (group in level.openingArray) {
        if (group.members.length > 0) arrays.set(group.members[0], group.members);
      }
    }
    for (level in binding.value.level) {
      for (lock in level.lock) {
        if (!positional(lock.header.labels[0])) continue;
        var list = locks.get(lock.target);
        if (list == null) {
          list = [];
          locks.set(lock.target, list);
        }
        list.push(lock);
      }
    }
  }

  public static function positional(name:String):Bool
    return name == "offset" || name == "end" || name == "centreOffset" || name == "centreEnd" || name == "centred";

  public static function active(plan:Plan):Bool {
    if (OpeningAlignment.active(plan.binding.value)) return true;
    for (level in plan.binding.value.level) {
      if (level.openingArray.length > 0) return true;
    }
    for (level in plan.binding.value.level) {
      for (lock in level.lock) {
        if (positional(lock.header.labels[0])) return true;
      }
    }
    return false;
  }

  public static function held(plan:Plan, id:String):Bool
    return plan.constraints().positionConflict(id) != null;

  public function prepare(length:Int, doors:Array<archkit.BuildingInput.DoorInput>,
      windows:Array<archkit.BuildingInput.WindowInput>):Result<Void, String> {
    if (!arrays.keys().hasNext()) return Ok();
    final widths = new Map<String, Int>();
    for (door in doors) {
      final id = try Plan.identity(door.header);
      widths.set(id, try Plan.mm(door.width, id, true));
    }
    for (window in windows) {
      final id = try Plan.identity(window.header);
      widths.set(id, try Plan.mm(window.width, id, true));
    }
    for (id in widths.keys()) {
      final members = arrays.get(id);
      if (members == null) continue;
      final positions = try OpeningArray.layout(length, [for (member in members) widths.get(member) ?? 0]);
      for (i in 0...members.length) offsets.set(members[i], positions[i]);
    }
    return Ok();
  }

  public function along(id:String, length:Int, width:Int, original:Int):Result<Int, String> {
    final rules = locks.get(id);
    if (rules == null && !offsets.exists(id)) return Ok(original);
    final position = new OpeningPosition(length, width, original);
    var desired = offsets.get(id) ?? -1;
    if (rules != null) {
      for (rule in rules) {
        final name = rule.header.labels[0];
        final mm = name == "centred" ? length / 2 : rule.length.amount;
        final at = try position.offset(mm, name == "end" || name == "centreEnd", name != "offset" && name != "end");
        if (desired >= 0 && desired != at) return Err('Conflicting position locks on #$id');
        desired = at;
      }
    }
    return correct(id, width, original, desired);
  }

  public function correct(id:String, width:Int, original:Int, desired:Int):Result<Int, String> {
    if (desired == original) return Ok(original);
    // A generic inspector edit may bypass Plan.setLength. Never silently undo
    // an explicit move. A jamb resize can intentionally change both fields.
    for (level in base.levels) {
      for (wall in level.walls) {
        for (cut in wall.openings) {
          if (cut.id == id && cut.along != original && cut.width == width)
            return Err(base.constraints().positionConflict(id) ?? 'Check the proposed position of #$id');
        }
      }
    }
    final field = binding.document.byId(id)?.field("along");
    if (field == null) return Err('Missing offset on #$id');
    switch field.expression {
      case Decimal(_, _):
      default: return Err('Formula controls the position of #$id');
    }
    changes.push({field: field, value: Number(desired, "length")});
    return Ok(desired);
  }

  public function apply():Result<Binding<BuildingInput>, String>
    return changes.length == 0 ? Ok(binding) : binding.edit(changes);
}
