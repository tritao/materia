package materia.arch;

import materia.bim.core.Boundary.Face;
import std.schema.Binding;

internal enum Motion {
  RoomEdge(id:String, face:Face, target:Int, preserve:Bool);
  WallAxis(id:String, finish:Null<Bool>, target:Int);
}

/** Only a user motion may trigger compensation. Topology changes validate strictly. */
internal class PlanTransaction {
  public static function validate(plan:Plan):Result<Plan, String> {
    if (plan.marks.problem != "") return Err(plan.marks.problem);
    for (ext in plan.extensions) {
      if (ext != plan.framing) _ = try ext.validateBuilding(plan.building);
    }
    _ = try PlanNote.validate(plan);
    _ = try WallDistance.resolve(plan);
    final aligned = try DimensionLock.validate(try Alignment.validate(plan));
    _ = try ServiceLayout.resolve(aligned);
    _ = try CeilingHatch.resolve(aligned);
    _ = try BoardSchedule.resolve(aligned);
    final views = try Sheets.validate(try NamedElevation.validate(try NamedSection.validate(aligned)));
    return OpeningArray.validate(try Schedules.validate(views));
  }

  public static function aligned(base:Plan, proposed:Plan):Result<Plan, String>
    return validate(try WallDistance.resolve(try Alignment.follow(base, proposed), base));

  public static function restructure(base:Plan, level:String, binding:Binding<BuildingInput>):Result<Plan, String>
    return validate(try RoomEdit.propose(base, level, binding));

  public static function move(base:Plan, motion:Motion):Result<Plan, String>
    return follow(base, try propose(base, motion));

  // Lock corrections use this step directly so they share the outer conflict set.
  static function propose(base:Plan, motion:Motion):Result<Plan, String> {
    return switch motion {
      case RoomEdge(id, face, target, preserve): RoomResize.edit(base, id, face, target, preserve);
      case WallAxis(id, finish, target): WallEdit.shift(base, id, finish, target);
    };
  }

  // Signed rectangle corners cancel at internal seams. Compare against the user's
  // proposal, so a lock cannot carry an attached exterior segment along with it.
  static function sameOutline(proposed:Plan, solved:Plan):Bool {
    for (i in 0...proposed.levels.length) {
      final delta = Map<String, Int>();
      function corner(x:Int, y:Int, sign:Int):Void {
        final key = x + "," + y;
        delta.set(key, (delta.get(key) ?? 0) + sign);
      }
      function add(x:Int, y:Int, east:Int, north:Int, sign:Int):Void {
        corner(x, y, sign);
        corner(east, north, sign);
        corner(east, y, -sign);
        corner(x, north, -sign);
      }
      function collect(plan:Plan, sign:Int):Void {
        for (room in plan.levels[i].spaces) {
          for (p in room.parts) add(p.x, p.y, p.east(), p.north(), sign);
        }
        for (face in plan.enclosures(i)) {
          for (p in face.parts) add(p.west, p.south, p.east, p.north, sign);
        }
      }
      if (proposed.levels[i].id != solved.levels[i].id) return false;
      collect(proposed, 1);
      collect(solved, -1);
      for (amount in delta) {
        if (amount != 0) return false;
      }
    }
    return true;
  }

  /** Propagate across shared faces once per lock. Never publish a partial solution. */
  static function follow(base:Plan, proposed:Plan):Result<Plan, String> {
    if (base == proposed) return Ok(base);
    final aligned = try WallDistance.resolve(try Alignment.follow(base, proposed), base);
    var current = aligned;
    final adjusted = Map<String, Bool>();
    var changed = true;
    while (changed) {
      changed = false;
      for (level in base.binding.value.level) {
        for (lock in level.lock) {
          if (lock.target != "") continue;
          final id = try Plan.identity(level.header);
          final key = try Plan.identity(lock.header);
          final dim = try DimensionLock.measure(current, id, lock);
          if (dim.length == lock.length.amount) continue;
          if (adjusted.exists(key)) return Err(DimensionLock.message(lock) + ". Conflicting dimensions");
          final previous = try DimensionLock.measure(base, id, lock);
          current = switch dim.compensate(previous, lock.length.amount, propose) {
            case Ok(next): next;
            case Err(reason): return Err(DimensionLock.message(lock) + ". " + reason);
          };
          adjusted.set(key, true);
          changed = true;
        }
      }
    }
    if (current != aligned && !sameOutline(aligned, current))
      return Err("Following the lock would change the exterior outline");
    return validate(current);
  }
}
