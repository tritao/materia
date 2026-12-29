package materia.arch;

import materia.arch.BuildingRoomInput.OpeningArrayInput;
import materia.bim.core.Opening;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.json.Json;

/** Member order follows the baseline from west or south. The clear gaps,
    including both ends, share the remainder to whole-millimetre precision. */
class OpeningArray {
  public static function layout(length:Int, widths:Array<Int>):Result<Array<Int>, String> {
    if (widths.length < 2) return Err("An opening array needs at least two members");
    var free = length;
    for (width in widths) {
      if (width <= 0 || width > free) return Err("Openings do not fit this wall");
      free -= width;
    }
    final result:Array<Int> = [];
    var occupied = 0;
    for (i in 0...widths.length) {
      // Round cumulative distances, never a repeated pitch.
      result.push(occupied + Math.round(free * 1.0 * (i + 1) / (widths.length + 1)));
      occupied += widths[i];
    }
    return Ok(result);
  }

  public static function preview(level:Storey, wall:Wall, spec:OpeningSpec, count:Int):Result<Array<Int>, String> {
    if (count < 2 || spec.width <= 0 || count > wall.length / spec.width) return Err("Openings do not fit this wall");
    final offsets = try layout(wall.length, [for (_ in 0...count) spec.width]);
    final nodes = level.wallNetwork().along(wall.id);
    for (at in offsets) {
      final cut = Opening("", "", spec.kind, at, spec.width, spec.height, spec.sill);
      if (!cut.fits(wall, level.clearHeight)) return Err("Check end clearance and opening height");
      if (wall.openings.exists(o -> cut.overlaps(o))) return Err("Array overlaps another opening");
      if (cut.intersectsJunction(wall, nodes)) return Err("Array intersects a wall junction");
    }
    return Ok(offsets);
  }

  public static function find(plan:Plan, id:String):Null<OpeningArrayInput> {
    for (level in plan.binding.value.level) {
      for (group in level.openingArray) {
        if (group.members.contains(id)) return group;
      }
    }
    return null;
  }

  public static function release(plan:Plan, id:String):Result<Plan, String> {
    final group = find(plan, id);
    if (group == null) return Err("Missing opening array");
    return plan.constraints().release(try Plan.identity(group.header));
  }

  internal static function text(id:String, members:Array<String>):String {
    final list = [for (member in members) Json.print(Text(member))].join(", ");
    return 'openingArray "Equal gaps" #$id { members = [$list] }';
  }

  internal static function validate(plan:Plan):Result<Plan, String> {
    final seen = Map<String, Bool>();
    for (level in plan.binding.value.level) {
      for (group in level.openingArray) {
        final key = try Plan.identity(group.header);
        final storey = plan.levels.find(l -> l.id == level.header.id);
        if (storey == null || group.members.length < 2) return Err('Array #$key needs at least two openings');
        final host = storey.walls.find(w -> w.openings.exists(o -> o.id == group.members[0]));
        if (host == null) return Err('Missing host for array #$key');
        final cuts:Array<Opening> = [];
        for (id in group.members) {
          if (seen.exists(id)) return Err('Opening #$id belongs to multiple array slots');
          seen.set(id, true);
          final cut = host.openings.find(o -> o.id == id);
          if (cut == null) return Err('Release array #$key before removing or moving #$id to another wall');
          if (OpeningPosition.lockAt(plan, id, false) != "" || OpeningPosition.lockAt(plan, id, true) != "")
            return Err('Release array #$key before locking #$id');
          cuts.push(cut);
        }
        final offsets = try layout(host.length, [for (cut in cuts) cut.width]);
        for (i in 0...cuts.length) {
          if (offsets[i] != cuts[i].along)
            return Err('Array #$key requires equal spacing for #${cuts[i].id}');
        }
      }
    }
    return Ok(plan);
  }
}
