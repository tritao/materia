package materia.arch;

import materia.bim.core.CabinetRun;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.document.StructureEdit;
import std.expression.Value;

private typedef HostedRun = {
  final level:Storey;
  final wall:Wall;
  final run:CabinetRun;
}

/** A stretch of a wall without doors and low windows, in millimetres from the start of its baseline. */
private typedef ClearSpan = {
  final low:Int;
  final high:Int;
}

/** Edits the run of base cabinets that a standalone wall carries. */
class CabinetEdit {
  /** Height of a standard base cabinet, as `materia.cabinetry.BaseCabinets` builds it. A higher sill clears the run. */
  static inline final CABINET_HEIGHT = 720;

  /**
   * Puts a run of `count` standard base cabinets on the `side` ("positive" or "negative") of the wall `wallId`, at the
   * first place clear of doors and low windows. A wall holds one run, so an existing one takes the new count and side
   * and keeps its ID, name and, where it still fits, its place.
   */
  public static function place(plan:Plan, wallId:String, count:Int, side:String):Result<Plan, String> {
    final host = try hostFor(plan, wallId, count, side);
    return put(plan, host.wall, try position(host.level, host.wall, count), count, side);
  }

  /**
   * Like `place`, with the start of the run as near to `alongMm` as the wall allows. The run moves to the nearest place
   * between the ends of the wall that is clear of doors and low windows.
   */
  public static function placeAt(plan:Plan, wallId:String, alongMm:Int, count:Int, side:String):Result<Plan, String> {
    final host = try hostFor(plan, wallId, count, side);
    return put(plan, host.wall, try nearest(host.level, host.wall, count, alongMm), count, side);
  }

  /** Slides the run `runId` along its wall, to the clear place nearest to `alongMm`. */
  public static function move(plan:Plan, runId:String, alongMm:Int):Result<Plan, String> {
    final hosted = try find(plan, runId);
    final along = try nearest(hosted.level, hosted.wall, hosted.run.count, alongMm);
    return along == hosted.run.along ? Ok(plan) : Authoring.setProperty(plan, runId, "along", Number(along, "length"));
  }

  /** Changes the number of cabinets, up to the next door, low window or end of the wall. The start of the run stays. */
  public static function resize(plan:Plan, runId:String, count:Int):Result<Plan, String> {
    if (count < 1) return Err("Enter one cabinet or more");
    final hosted = try find(plan, runId);
    final run = hosted.run;
    final span = clearSpans(hosted.wall).find(s -> run.along >= s.low && run.along < s.high);
    final most = span == null ? 0 : Math.floor((span.high - run.along) / PlanDrawing.CABINET_WIDTH);
    if (most < 1) return Err("Move these cabinets to a clear stretch of the wall first");
    final next = count.min(most);
    return next == run.count ? Ok(plan) : Authoring.setProperty(plan, runId, "count", Number(next, ""));
  }

  /** Puts the run on the other side of its wall. */
  public static function flipSide(plan:Plan, runId:String):Result<Plan, String> {
    final run = (try find(plan, runId)).run;
    return Authoring.setProperty(plan, runId, "side", Text(run.positiveSide ? "negative" : "positive"));
  }

  /** Removes the run and leaves its wall. */
  public static function remove(plan:Plan, runId:String):Result<Plan, String> {
    final block = plan.binding.document.byId(runId);
    if (block == null || block.kind != "baseRun") return Err("Select a cabinet run");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]), plan.idHighWater);
  }

  /** Where `count` cabinets start when asked for at `alongMm`: the nearest place that `placeAt` and `move` accept. */
  public static function nearest(level:Storey, wall:Wall, count:Int, alongMm:Int):Result<Int, String> {
    try checkRoom(level, wall, count);
    final length = count * PlanDrawing.CABINET_WIDTH;
    var best:Null<Int> = null;
    var distance = Math.POSITIVE_INFINITY;
    for (span in clearSpans(wall)) {
      if (span.high - span.low < length) continue;
      final at = alongMm.clamp(span.low, span.high - length);
      final away = Math.abs(at * 1.0 - alongMm);
      if (away < distance) {
        best = at;
        distance = away;
      }
    }
    return best == null ? Err(noClearStretch(count)) : Ok(best);
  }

  static function clearSpans(wall:Wall):Array<ClearSpan> {
    final low = wall.openings.filter(o -> o.sill < CABINET_HEIGHT);
    low.sort((a, b) -> std.Comparison.compare(a.along, b.along));
    final spans:Array<ClearSpan> = [];
    var start = Math.ceil(wall.startTrim);
    for (o in low) {
      if (o.along > start) spans.push({low: start, high: o.along});
      start = start.max(o.along + o.width);
    }
    final end = Math.floor(wall.length - wall.endTrim);
    if (end > start) spans.push({low: start, high: end});
    return spans;
  }

  static function find(plan:Plan, runId:String):Result<HostedRun, String> {
    for (level in plan.levels) {
      for (wall in level.walls) {
        final run = wall.cabinetRun;
        if (run != null && run.id == runId) return Ok({level: level, wall: wall, run: run});
      }
    }
    return Err("Select a cabinet run");
  }

  static function hostFor(plan:Plan, wallId:String, count:Int, side:String):Result<{
    level:Storey,
    wall:Wall
  }, String> {
    if (count < 1) return Err("Enter one cabinet or more");
    if (side != "positive" && side != "negative") return Err("Choose the positive or negative side");
    for (level in plan.levels) {
      for (wall in level.walls) {
        if (wall.id == wallId) {
          return Ok({level: level, wall: wall});
        }
      }
    }
    return Err("Select a wall");
  }

  static function put(plan:Plan, wall:Wall, along:Int, count:Int, side:String):Result<Plan, String>
    return wall.cabinetRun == null ? insert(plan, wall, along, count, side) : update(plan, wall, along, count, side);

  static function noClearStretch(count:Int):String
    return 'No clear stretch of this wall fits $count ${count == 1 ? "cabinet" : "cabinets"}';

  /**
   * Whether the wall can carry a run and is high and long enough, leaving its openings aside. Only a `partition` block
   * holds a `baseRun`. The walls of a `space` come from its outline, also where two rooms share one.
   */
  static function checkRoom(level:Storey, wall:Wall, count:Int):Result<Void, String> {
    if (!wall.independent()) return Err("Cabinets need a standalone wall. This one belongs to a room.");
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
    return Ok();
  }

  static function position(level:Storey, wall:Wall, count:Int):Result<Int, String> {
    try checkRoom(level, wall, count);
    final span = count * 1.0 * PlanDrawing.CABINET_WIDTH;
    final first = Math.ceil(wall.startTrim);
    final end = wall.length - wall.endTrim;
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
    return Err(noClearStretch(count));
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
