package materia.arch;

import materia.bim.core.CabinetRun;
import materia.bim.core.CabinetRun.CabinetSlot;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.document.StructureEdit;
import std.expression.Value;

private typedef HostedRun = {
  final level:Storey;
  final wall:Wall;
  final run:CabinetRun;
}

private typedef HostedSlot = {
  final level:Storey;
  final wall:Wall;
  final run:CabinetRun;
  final slot:CabinetSlot;
}

/** A stretch of a wall without overlapping openings, in millimetres from the start of its baseline. */
private typedef ClearSpan = {
  final low:Int;
  final high:Int;
}

/** Edits floor and upper wall-mounted cabinet runs that a standalone wall carries. */
class CabinetEdit {
  /** Height of a standard base cabinet, as `materia.cabinetry.BaseCabinets` builds it. A higher sill clears the run. */
  static inline final CABINET_HEIGHT = CabinetRun.BASE_HEIGHT_MM;

  /**
   * Puts a run of `count` standard base cabinets on the `side` ("positive" or "negative") of the wall `wallId`, at the
   * first place clear of doors and low windows. A wall holds one base run, so an existing one takes the new count and
   * side and keeps its ID, name and, where it still fits, its place.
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

  /** Adds an upper wall-mounted cabinet run (`wallRun`) on `wallId` at `elevationMm` above floor level. */
  public static function addWallRun(plan:Plan, wallId:String, alongMm:Int, count:Int, side:String = "positive",
      elevationMm:Int = 1450):Result<Plan, String> {
    if (elevationMm <= 0) return Err("Wall cabinet elevation must be positive");
    final host = try hostFor(plan, wallId, count, side);
    final along = try nearestForSpan(host.level, host.wall, count * PlanDrawing.CABINET_WIDTH, elevationMm,
      CabinetRun.WALL_HEIGHT_MM, alongMm, count);
    final wallBlock = plan.binding.document.byId(host.wall.id);
    if (wallBlock == null) return Err("Missing wall");
    final id = Authoring.allocator(plan)();
    final text = 'wallRun "Wall cabinets" #$id { along = ${along}mm elevation = ${elevationMm}mm count = $count'
      + ' side = "$side" }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(wallBlock, text)]));
  }

  /** Changes the unit `kind` (`"base"`, `"drawer"`, `"sink"`, `"hob"`, `"tall"`, or `"wall"`) of an authored slot. */
  public static function setUnitKind(plan:Plan, unitId:String, kind:String):Result<Plan, String> {
    switch kind {
      case "base" | "drawer" | "sink" | "hob" | "tall" | "wall":
      default: return Err('Unknown cabinet unit kind "$kind"');
    }
    final hosted = try findSlot(plan, unitId);
    if (hosted.run.isWallRun() && kind != "wall") return Err("Wall cabinet runs only hold wall units");
    if (!hosted.run.isWallRun() && kind == "wall") return Err("Base cabinet runs cannot hold wall units");
    if (hosted.slot.kind == kind) return Ok(plan);
    final next = try Authoring.setProperty(plan, unitId, "kind", Text(kind));
    return validateRunPlacement(next, hosted.run.id);
  }

  /** Changes the `width` in millimetres (`[200, 1200]`) of an authored cabinet unit slot. */
  public static function setUnitWidth(plan:Plan, unitId:String, widthMm:Int):Result<Plan, String> {
    if (widthMm < 200 || widthMm > 1200) return Err("Cabinet unit width must be between 200mm and 1200mm");
    final hosted = try findSlot(plan, unitId);
    if (hosted.slot.widthMm == widthMm) return Ok(plan);
    final next = try Authoring.setProperty(plan, unitId, "width", Number(widthMm, "length"));
    return validateRunPlacement(next, hosted.run.id);
  }

  /** Slides the run `runId` along its wall, to the clear place nearest to `alongMm`. */
  public static function move(plan:Plan, runId:String, alongMm:Int):Result<Plan, String> {
    final hosted = try find(plan, runId);
    final run = hosted.run;
    final along = try nearestForSpan(hosted.level, hosted.wall, run.spanMm(), run.elevationMm, run.maxHeightMm(),
      alongMm, run.slots.length == 0 ? run.count : 0);
    return along == run.along ? Ok(plan) : Authoring.setProperty(plan, runId, "along", Number(along, "length"));
  }

  /** Changes the number of cabinets, up to the next obstacle or end of the wall. The start of the run stays. */
  public static function resize(plan:Plan, runId:String, count:Int):Result<Plan, String> {
    if (count < 1) return Err("Enter one cabinet or more");
    final hosted = try find(plan, runId);
    final run = hosted.run;
    if (run.slots.length > 0) return Err("Resize individual units on a custom cabinet run");
    final span = clearSpans(hosted.wall, run.elevationMm, run.maxHeightMm())
      .find(s -> run.along >= s.low && run.along < s.high);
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

  /** Removes the run (`baseRun` or `wallRun`) and leaves its wall. */
  public static function remove(plan:Plan, runId:String):Result<Plan, String> {
    final block = plan.binding.document.byId(runId);
    if (block == null || (block.kind != "baseRun" && block.kind != "wallRun")) return Err("Select a cabinet run");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]), plan.idHighWater);
  }

  /** Where `count` cabinets start when asked for at `alongMm`: the nearest place that `placeAt` and `move` accept. */
  public static function nearest(level:Storey, wall:Wall, count:Int, alongMm:Int):Result<Int, String>
    return nearestForSpan(level, wall, count * PlanDrawing.CABINET_WIDTH, 0, CABINET_HEIGHT, alongMm, count);

  /** Elevation-aware nearest clear start position along `wall` for a run of `spanMm` at `[elevationMm, +heightMm]`. */
  public static function nearestForSpan(level:Storey, wall:Wall, spanMm:Int, elevationMm:Int, heightMm:Int,
      alongMm:Int, countForMessage:Int = 0):Result<Int, String> {
    try checkRoomFor(level, wall, spanMm, elevationMm, heightMm, countForMessage);
    var best:Null<Int> = null;
    var distance = Math.POSITIVE_INFINITY;
    for (span in clearSpans(wall, elevationMm, heightMm)) {
      if (span.high - span.low < spanMm) continue;
      final at = alongMm.clamp(span.low, span.high - spanMm);
      final away = Math.abs(at * 1.0 - alongMm);
      if (away < distance) {
        best = at;
        distance = away;
      }
    }
    return best == null
      ? Err(countForMessage > 0 ? noClearStretch(countForMessage)
      : 'No clear stretch of this wall fits a ${spanMm}mm cabinet run')
      : Ok(best);
  }

  static function clearSpans(wall:Wall, elevationMm:Int = 0, heightMm:Int = CABINET_HEIGHT):Array<ClearSpan> {
    final topMm = elevationMm + heightMm;
    final blocking = wall.openings.filter(o -> o.sill < topMm && o.sill + o.height > elevationMm);
    blocking.sort((a, b) -> std.Comparison.compare(a.along, b.along));
    final spans:Array<ClearSpan> = [];
    var start = Math.ceil(wall.startTrim);
    for (o in blocking) {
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
        for (run in wall.allCabinetRuns()) {
          if (run.id == runId) return Ok({level: level, wall: wall, run: run});
        }
      }
    }
    return Err("Select a cabinet run");
  }

  static function findSlot(plan:Plan, unitId:String):Result<HostedSlot, String> {
    for (level in plan.levels) {
      for (wall in level.walls) {
        for (run in wall.allCabinetRuns()) {
          for (slot in run.slots) {
            if (slot.id == unitId) return Ok({level: level, wall: wall, run: run, slot: slot});
          }
        }
      }
    }
    return Err("Select a cabinet unit");
  }

  static function validateRunPlacement(plan:Plan, runId:String):Result<Plan, String> {
    final hosted = try find(plan, runId);
    final level = hosted.level;
    final wall = hosted.wall;
    final run = hosted.run;
    final runTop = run.elevationMm + run.maxHeightMm();
    if (level.clearHeight < runTop) {
      return Err(run.isWallRun() ? "This level is too low for wall cabinets"
        : "This level is too low for this cabinet run");
    }
    final span = run.spanMm();
    if (run.along < wall.startTrim || run.along + span > wall.length - wall.endTrim) {
      return Err('Cabinet run #${run.id} exceeds its host wall');
    }
    var cursor = run.along;
    for (slot in run.resolvedSlots()) {
      final slotEnd = cursor + slot.widthMm;
      final slotBase = run.elevationMm;
      final slotTop = slotBase + CabinetRun.slotHeightMm(slot.kind);
      for (o in wall.openings) {
        if (o.sill < slotTop && o.sill + o.height > slotBase && o.along < slotEnd && o.along + o.width > cursor) {
          return Err('Cabinet unit #${slot.id} intersects opening #${o.id}');
        }
      }
      cursor = slotEnd;
    }
    return Ok(plan);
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
   * holds a `baseRun` or `wallRun`. The walls of a `space` come from its outline, also where two rooms share one.
   */
  static function checkRoomFor(level:Storey, wall:Wall, spanMm:Int, elevationMm:Int, heightMm:Int,
      countForMessage:Int):Result<Void, String> {
    if (!wall.independent()) return Err("Cabinets need a standalone wall. This one belongs to a room.");
    if (level.clearHeight < elevationMm + heightMm) {
      return Err(elevationMm > 0 ? "This level is too low for wall cabinets"
        : "This level is too low for base cabinets");
    }
    final first = Math.ceil(wall.startTrim);
    final end = wall.length - wall.endTrim;
    if (first + spanMm > end) {
      if (countForMessage > 0) {
        final most = Math.floor((end - first) / PlanDrawing.CABINET_WIDTH);
        final noun = most == 1 ? "cabinet" : "cabinets";
        return Err(if (most < 1) "This wall is too short for a cabinet"
          else 'This wall has room for $most $noun, not $countForMessage');
      }
      return Err('This wall is too short for a ${spanMm}mm cabinet run');
    }
    return Ok();
  }

  static function position(level:Storey, wall:Wall, count:Int):Result<Int, String> {
    final span = count * PlanDrawing.CABINET_WIDTH;
    try checkRoomFor(level, wall, span, 0, CABINET_HEIGHT, count);
    final first = Math.ceil(wall.startTrim);
    final end = wall.length - wall.endTrim;
    final low = wall.openings.filter(o -> o.sill < CABINET_HEIGHT && o.sill + o.height > 0);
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
