package archkit;

import bimkit.core.Storey;
import bimkit.core.Wall;
import std.document.StructureEdit;
import std.expression.Value;

/** Edits the run of base cabinets that a standalone wall carries. */
class CabinetEdit {
  /** Height of a standard base cabinet, as `cabinetrykit.BaseCabinets` builds it. A higher sill clears the run. */
  static inline final CABINET_HEIGHT = 720;

  /**
   * Puts a run of `count` standard base cabinets on the `side` ("positive" or "negative") of the wall `wallId`, at the
   * first place clear of doors and low windows. A wall holds one run, so an existing one takes the new count and side
   * and keeps its ID, name and, where it still fits, its place.
   */
  public static function place(plan:Plan, wallId:String, count:Int, side:String):Result<Plan, String> {
    if (count < 1) return Err("Enter one cabinet or more");
    if (side != "positive" && side != "negative") return Err("Choose the positive or negative side");
    for (level in plan.levels) {
      for (wall in level.walls) {
        if (wall.id == wallId) {
          if (!wall.independent()) return Err("Cabinets need a standalone wall. This one belongs to a room.");
          final along = try position(level, wall, count);
          return wall.cabinetRun == null
            ? insert(plan, wall, along, count, side) : update(plan, wall, along, count, side);
        }
      }
    }
    return Err("Select a wall");
  }

  static function position(level:Storey, wall:Wall, count:Int):Result<Int, String> {
    if (level.clearHeight < CABINET_HEIGHT) return Err("This level is too low for base cabinets");
    final span = count * 1.0 * PlanDrawing.CABINET_WIDTH;
    final first = Math.ceil(wall.startTrim);
    final end = wall.length - wall.endTrim;
    if (first + span > end) {
      final most = Math.floor((end - first) / PlanDrawing.CABINET_WIDTH);
      final noun = most == 1 ? "cabinet" : "cabinets";
      return Err(if (most < 1) "This wall is too short for a cabinet"
        else 'This wall has room for $most $noun, not $count');
    }
    final low = wall.openings.filter(o -> o.sill < CABINET_HEIGHT);
    final starts = [first].concat([for (o in low) o.along + o.width]);
    starts.sort((a, b) -> std.Comparison.compare(a, b));
    final run = wall.cabinetRun;
    if (run != null) starts.unshift(run.along);
    for (at in starts) {
      if (at >= wall.startTrim && at + span <= end
        && !low.exists(o -> o.along < at + span && o.along + o.width > at)) {
        return Ok(at);
      }
    }
    return Err('No clear stretch of this wall fits $count ${count == 1 ? "cabinet" : "cabinets"}');
  }

  static function insert(plan:Plan, wall:Wall, along:Int, count:Int, side:String):Result<Plan, String> {
    final host = plan.binding.document.byId(wall.id);
    if (host == null) return Err("Missing wall");
    final id = Authoring.allocator(plan)();
    final text = 'baseRun "Base cabinets" #$id { along = ${along}mm count = $count side = "$side" }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(host, text)]));
  }

  static function update(plan:Plan, wall:Wall, along:Int, count:Int, side:String):Result<Plan, String> {
    final run = wall.cabinetRun;
    if (run == null) return Err("Missing cabinet run");
    // Only what differs is written, so a formula that already gives the right value stays.
    var next = plan;
    if (run.along != along) next = try Authoring.setProperty(next, run.id, "along", Number(along, "length"));
    if (run.count != count) next = try Authoring.setProperty(next, run.id, "count", Number(count, ""));
    if (run.positiveSide != (side == "positive")) next = try Authoring.setProperty(next, run.id, "side", Text(side));
    if (next == plan) return Err("This wall already has these cabinets");
    return Ok(next);
  }
}
