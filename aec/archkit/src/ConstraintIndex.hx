package archkit;

import std.collections.ReadonlyArray;

enum ConstraintRole {
  Locked(name:String, mm:Float);
  Follows(face:String, driver:String, side:String);
  Drives(side:String, target:String, face:String);
  EqualSpacing(count:Int);
}

struct ConstraintEntry {
  public final id:String;
  public final role:ConstraintRole;
  public final offset:Null<Float> = null;
}

/** Direct relationships in one validated snapshot. Keep both ends of a
    directed link under the same source identity, even across storeys. */
class ConstraintIndex {
  final plan:Plan;
  final objects = new Map<String, Array<ConstraintEntry>>();
  final ids = new Map<String, Bool>();

  internal function new(plan:Plan) {
    this.plan = plan;
    for (level in plan.binding.value.level) {
      for (lock in level.lock) {
        add(lock.room ?? lock.target, lock.header.id ?? "",
          Locked(lock.header.labels[0], lock.length.amount));
      }
      for (link in level.align)
        pair(link.header.id ?? "", link.room, link.header.labels[0], link.driver, link.side, link.offset.amount);
      for (link in level.wallDistance) {
        final low = link.header.labels[0] == "low";
        pair(link.header.id ?? "", link.target, low ? "low" : "high", link.driver, low ? "high" : "low",
          link.offset.amount);
      }
      for (link in level.openingAlign) {
        pair(link.header.id ?? "", link.target, link.header.labels[0], link.driver, OpeningAlignment.driverSide(link),
          link.offset.amount);
      }
      for (group in level.openingArray) {
        for (member in group.members)
          add(member, group.header.id ?? "", EqualSpacing(group.members.length));
      }
    }
  }

  function pair(id:String, target:String, face:String, driver:String, side:String, offset:Float):Void {
    add(target, id, Follows(face, driver, side), offset);
    add(driver, id, Drives(side, target, face), offset);
  }

  function add(objectId:String, id:String, role:ConstraintRole, ?offset:Float):Void {
    var list = objects.get(objectId);
    if (list == null) {
      list = [];
      objects.set(objectId, list);
    }
    list.push(new ConstraintEntry(id, role, offset));
    ids.set(id, true);
  }

  public function entries(objectId:String):ReadonlyArray<ConstraintEntry>
    return objects.get(objectId) ?? [];

  public function positionConflict(id:String):Null<String> {
    final items = objects.get(id);
    if (items != null) {
      for (item in items) {
        switch item.role {
          case Follows(_, driver, _): return 'Move driver #$driver or unlink #$id first';
          case EqualSpacing(_): return 'Release equal spacing #${item.id} before moving #$id';
          case Locked(name, mm) if (OpeningConstraints.positional(name)):
            return 'Edit or release the $name lock on #$id ($mm mm)';
          default:
        }
      }
    }
    return null;
  }

  /** Geometry is already materialised in the document. Drop only the rule. */
  public function release(id:String):Result<Plan, String> {
    if (id == "" || !ids.exists(id)) return Err('Unknown constraint #$id');
    final block = plan.binding.document.byId(id);
    if (block == null) return Err('Missing constraint #$id');
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }
}
