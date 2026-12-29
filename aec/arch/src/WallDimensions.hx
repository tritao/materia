package materia.arch;

import std.document.StructureEdit;
import std.json.Json;

/** Passive storey annotations. Lengths always come from the resolved wall. */
class WallDimensions {
  /** +1 is east or north, -1 west or south. Shared and open baselines have no exterior preference. */
  public static function exterior(plan:Plan, index:Int, wall:materia.bim.core.Wall):Int {
    final vertical = wall.vertical;
    final cross = vertical ? wall.x : wall.y;
    final start = vertical ? wall.y : wall.x;
    final end = vertical ? wall.endY() : wall.endX();
    var negative = false;
    var positive = false;
    function inspect(west:Int, south:Int, east:Int, north:Int):Void {
      if ((vertical ? north : east) <= start || (vertical ? south : west) >= end) return;
      final low = vertical ? west : south;
      final high = vertical ? east : north;
      if (low < cross && high >= cross) negative = true;
      if (low <= cross && high > cross) positive = true;
    }
    for (space in plan.levels[index].spaces) {
      for (part in space.parts)
        inspect(part.x, part.y, part.east(), part.north());
    }
    for (face in plan.enclosures(index)) {
      for (part in face.parts)
        inspect(part.west, part.south, part.east, part.north);
    }
    return if (negative == positive) 0 else if (negative) 1 else -1;
  }

  public static function targets(plan:Plan, levelId:String):Array<String> {
    final ids:Array<String> = [];
    for (level in plan.binding.value.level) {
      if (level.header.id == levelId) {
        for (item in level.dimension) {
          if (!ids.contains(item.target)) ids.push(item.target);
        }
      }
    }
    return ids;
  }

  public static function find(plan:Plan, levelId:String,
      id:String):Null<materia.arch.BuildingRoomInput.DimensionInput> {
    for (level in plan.binding.value.level) {
      if (level.header.id == levelId)
        return level.dimension.find(item -> item.target == id);
    }
    return null;
  }

  /** Positive offsets point north for horizontal walls and east for vertical walls. Zero restores automatic layout. */
  public static function move(plan:Plan, levelId:String, id:String, mm:Int):Result<Plan, String> {
    final pin = find(plan, levelId, id);
    if (pin == null) return Err("Pin the wall dimensions first");
    if (pin.offset.amount == mm) return Ok(plan);
    return Authoring.option(plan, try Plan.identity(pin.header), "offset", Number(mm, "length"));
  }

  public static function set(plan:Plan, levelId:String, id:String, enabled:Bool):Result<Plan, String> {
    final level = plan.levels.find(l -> l.id == levelId);
    final parent = plan.binding.document.byId(levelId);
    if (level == null || parent == null) return Err("Missing storey");
    if (enabled && !level.walls.exists(w -> w.id == id)) return Err("Missing wall");
    if (targets(plan, levelId).contains(id) == enabled) return Ok(plan);
    final edits:Array<StructureEdit> = [];
    if (enabled) {
      final key = Authoring.allocator(plan)();
      edits.push(Insert(parent, 'dimension "wall" #$key { target = ${Json.print(Text(id))} }'));
    } else {
      for (input in plan.binding.value.level) {
        if (input.header.id == levelId) {
          for (item in input.dimension) {
            if (item.target == id) {
              final block = plan.binding.document.byId(try Plan.identity(item.header));
              if (block == null) return Err("Missing dimension");
              edits.push(Delete(block));
            }
          }
        }
      }
    }
    return plan.resolveBinding(try plan.binding.restructure(edits), plan.idHighWater);
  }
}
