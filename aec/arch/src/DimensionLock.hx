package materia.arch;

import materia.arch.BuildingRoomInput.LockInput;
import std.document.StructureEdit;
import std.json.Json;

/** Persistent clear distances on room identities, validated at every public plan boundary. */
class DimensionLock {
  static function axis(horizontal:Bool):String return horizontal ? "width" : "depth";

  static function find(plan:Plan, id:String, horizontal:Bool):Null<LockInput> {
    for (level in plan.binding.value.level) {
      for (lock in level.lock) {
        if (lock.room == id && lock.header.labels[0] == axis(horizontal)) return lock;
      }
    }
    return null;
  }

  public static function has(plan:Plan, id:String, horizontal:Bool):Bool return find(plan, id, horizontal) != null;

  internal static function text(key:String, room:String, name:String, length:Float):String
    return 'lock "$name" #$key { room = ${Json.print(Text(room))} length = ${length}mm }';

  /** Capture the current clear span, or remove just that axis's lock. */
  public static function set(dimension:ClearDimension, enabled:Bool):Result<Plan, String> {
    final plan = dimension.base;
    final id = dimension.roomId;
    if (id == null) return Err("Promote the enclosure before locking a dimension");
    final existing = find(plan, id, dimension.horizontal);
    if ((existing != null) == enabled) return Ok(plan);
    var edit:StructureEdit;
    if (existing != null) {
      final block = plan.binding.document.byId(try Plan.identity(existing.header));
      if (block == null) return Err("Missing dimension lock");
      edit = Delete(block);
    } else {
      final parent = plan.binding.document.byId(plan.levels[dimension.index].id);
      if (parent == null) return Err("Missing storey");
      edit = Insert(parent, text(Authoring.allocator(plan)(), id, axis(dimension.horizontal), dimension.length));
    }
    return plan.resolveBinding(try plan.binding.restructure([edit]));
  }

  public static function pinned(plan:Plan, target:String, name:String):Bool {
    for (level in plan.binding.value.level) {
      for (lock in level.lock) {
        if (lock.target == target && lock.header.labels[0] == name) return true;
      }
    }
    return false;
  }

  internal static function featureText(key:String, target:String, name:String, mm:Float):String
    return 'lock "$name" #$key { target = ${Json.print(Text(target))} length = ${mm}mm }';

  static function value(level:materia.bim.core.Storey, target:String, name:String):Result<Float, String> {
    for (wall in level.walls) {
      if (wall.id == target && name == "length") return Ok(wall.length);
      for (cut in wall.openings) {
        if (cut.id == target) {
          return switch name {
            case "offset": Ok(cut.along);
            case "end": Ok(wall.length - cut.along - cut.width);
            case "opening": Ok(cut.width);
            case "centreOffset": Ok(cut.along + cut.width / 2);
            case "centreEnd": Ok(wall.length - cut.along - cut.width / 2);
            case "centred": Ok(Math.abs(cut.along + cut.width / 2 - wall.length / 2));
            default: Err("Unknown opening dimension");
          };
        }
      }
    }
    return Err('Unlock $name of #$target before removing or replacing it');
  }

  public static function pin(plan:Plan, index:Int, target:String, name:String, enabled:Bool):Result<Plan, String> {
    if (index < 0 || index >= plan.levels.length || target == "") return Err("Missing dimension target");
    final level = plan.levels[index];
    final mm = try value(level, target, name);
    if (enabled && name == "centred" && mm != 0) return Err("Centre the opening first");
    for (l in plan.binding.value.level) {
      if (l.header.id == level.id) {
        for (lock in l.lock) {
          if (lock.target == target && lock.header.labels[0] == name) {
            if (enabled) return Ok(plan);
            final block = plan.binding.document.byId(try Plan.identity(lock.header));
            if (block == null) return Err("Missing dimension lock");
            return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
          }
        }
      }
    }
    if (!enabled) return Ok(plan);
    final parent = plan.binding.document.byId(level.id);
    if (parent == null) return Err("Missing storey");
    final source = featureText(Authoring.allocator(plan)(), target, name, mm);
    return plan.resolveBinding(try plan.binding.restructure([Insert(parent, source)]));
  }

  internal static function measure(plan:Plan, levelId:String, lock:LockInput):Result<ClearDimension, String> {
    final name = lock.header.labels[0];
    if (name != "width" && name != "depth") return Err('Unknown dimension "$name"');
    for (i in 0...plan.levels.length) {
      if (plan.levels[i].id == levelId) {
        return switch ClearDimension.bind(plan, i, lock.room, name == "width") {
          case Ok(value): Ok(value);
          case Err(_): Err('Missing clear $name of room #${lock.room}. Unlock before removing the room');
        };
      }
    }
    return Err('Missing level #$levelId');
  }

  internal static function message(lock:LockInput):String
    return 'Room #${lock.room} ${lock.header.labels[0]} locked at ${lock.length.amount} mm';

  internal static function validate(plan:Plan):Result<Plan, String> {
    for (level in plan.binding.value.level) {
      final seen = Map<String, Bool>();
      for (lock in level.lock) {
        final key = try Plan.identity(lock.header);
        final name = lock.header.labels[0];
        if ((lock.room == null) == (lock.target == "")) return Err("Specify either room or target for a lock");
        final pair = (lock.room ?? "") + ":" + lock.target + ":" + name;
        if (seen.exists(pair)) return Err('Duplicate $name lock for #${lock.room ?? lock.target}');
        seen.set(pair, true);
        final block = plan.binding.document.byId(key);
        final length = block?.field("length");
        if (length == null || lock.length.amount < 0
          || (lock.room != null && lock.length.amount == 0)) {
          return Err('Invalid lock #$key');
        }
        switch length.expression {
          case Decimal(_, _):
          default: return Err('Lock #$key needs a literal length');
        }
        if (lock.target != "") {
          final storey = plan.levels.find(l -> l.id == level.header.id);
          if (storey == null) return Err("Missing locked storey");
          final actual = try value(storey, lock.target, name);
          if (name == "centred" && lock.length.amount != 0) return Err("Centred openings need zero deviation");
          if (actual != lock.length.amount) return Err('#${lock.target} $name locked at ${lock.length.amount} mm');
          continue;
        }
        final dim = try measure(plan, try Plan.identity(level.header), lock);
        if (dim.length != lock.length.amount) return Err(message(lock));
      }
    }
    return Ok(plan);
  }
}
