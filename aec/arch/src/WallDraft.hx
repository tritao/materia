package materia.arch;

import materia.bim.core.Storey;
import materia.bim.core.Wall;

typedef WallDraftInput = {
  along:Float,
  x:Float,
  y:Float,
  tolerance:Float,
  distance:Int
}

/** Centreline geometry for a two-click wall edit on one storey. */
class WallDraft {
  var merge = "";
  final edits:Array<{id:String, finish:Bool, target:Int}> = [];

  static function low(w:Wall):Int return w.vertical ? w.y : w.x;
  static function high(w:Wall):Int return low(w) + w.length;
  static function axis(w:Wall):Int return w.vertical ? w.x : w.y;

  function resize(w:Wall, finish:Bool, target:Int):Void {
    final nodes = level.wallNetwork().along(w.id);
    // Endpoint handles move attached walls too. A trim must leave its boundary fixed.
    if (nodes[finish ? nodes.length - 1 : 0].contacts.length > 1) {
      problem = "Choose a free wall end";
      return;
    }
    final start = finish ? low(w) : target;
    final end = finish ? target : high(w);
    edits.push({id: w.id, finish: finish, target: target});
    lines.push({
      x: w.vertical ? w.x : start,
      y: w.vertical ? start : w.y,
      ex: w.vertical ? w.x : end,
      ey: w.vertical ? end : w.y
    });
  }
  public final lines:Array<{x:Int, y:Int, ex:Int, ey:Int}> = [];
  public private(set) var problem = "";
  public private(set) var caption = "";

  function corner(w:Wall, target:Int, pick:Float):Void {
    if (target == low(w) || target == high(w)) return;
    if (target < low(w) || target > high(w)) resize(w, target > high(w), target);
    else if (pick == target) problem = "Pick the portion to keep";
    else resize(w, pick < target, target);
  }

  public function new(public final level:Storey, public final source:Wall, mode:String, input:WallDraftInput) {
    final along = input.along;
    final x = input.x;
    final y = input.y;
    final tolerance = input.tolerance;
    final distance = input.distance;
    if (mode == "Offset") {
      if (distance <= 0) {
        problem = "Enter a positive distance in mm or metres";
        return;
      }
      final side = source.vertical ? x - source.x : y - source.y;
      if (side == 0) {
        problem = "Pick a side of the wall";
        return;
      }
      final delta = side < 0 ? -distance : distance;
      final dx = source.vertical ? delta : 0;
      final dy = source.vertical ? 0 : delta;
      lines.push({x: source.x + dx, y: source.y + dy, ex: source.endX() + dx, ey: source.endY() + dy});
      caption = "Offset " + distance + " mm · Click to place";
      return;
    }
    if (!source.independent()) {
      problem = "Choose a standalone wall";
      return;
    }
    final other = hit(level, x, y, tolerance);
    if (mode == "Join") {
      if (other == null || !other.independent() || source.id == other.id) {
        problem = "Pick another standalone wall";
        return;
      }
      if (source.vertical == other.vertical) {
        if (axis(source) != axis(other) || (high(source) != low(other) && high(other) != low(source))) {
          problem = "Parallel walls must share a collinear endpoint";
          return;
        }
        merge = other.id;
        lines.push({x: other.x, y: other.y, ex: other.endX(), ey: other.endY()});
        caption = "Join at seam · Click to apply";
      } else {
        corner(source, axis(other), along);
        corner(other, axis(source), other.vertical ? y : x);
        if (problem != "") lines.splice(0, lines.length);
        else if (edits.length == 0) problem = "These walls already meet at a corner";
        caption = "Join corner · Click to apply";
      }
      return;
    }
    if (other == null || other.vertical == source.vertical) {
      problem = "Pick a perpendicular boundary wall";
      return;
    }
    final target = axis(other);
    final cross = axis(source);
    if (cross < low(other) || cross > high(other)) {
      problem = "Boundary does not reach the wall line";
      return;
    }
    if (mode == "Trim") {
      if (target <= low(source) || target >= high(source)) {
        problem = "Boundary must cross the wall";
        return;
      }
      if (along == target) {
        problem = "Pick the portion to trim first";
        return;
      }
      resize(source, along > target, target);
      caption = "Trim to boundary · Click to apply";
      return;
    }
    if (mode == "Extend") {
      if (target >= low(source) && target <= high(source)) {
        problem = "Pick a boundary beyond the wall end";
        return;
      }
      resize(source, target > high(source), target);
      caption = "Extend to boundary · Click to apply";
      return;
    }
    problem = "Unknown wall edit";
  }

  public static function hit(level:Storey, x:Float, y:Float, tolerance:Float):Null<Wall> {
    final id = PlanDrawing.element(level, x, y, tolerance);
    return level.walls.find(w -> w.id == id || w.openings.exists(o -> o.id == id));
  }

  public function apply(plan:Plan):Result<Plan, String> {
    if (!plan.levels.exists(l -> l.id == level.id && l.walls.exists(w -> w.id == source.id)))
      return Err("Select the wall again");
    if (problem != "") return Err(problem);
    if (merge != "") return WallEdit.join(plan, source.id, merge);
    if (edits.length > 0) {
      var next = plan;
      for (edit in edits) next = try WallEdit.resize(next, edit.id, edit.finish, edit.target);
      return Ok(next);
    }
    return Authoring.wall(plan, level.id, lines[0], source.assembly.id);
  }
}
