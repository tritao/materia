package materia.arch;

import materia.arch.DrivingDimension.DimensionReference;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.json.Json;

/** Clear span between facing surfaces of independent parallel walls.
    "low" and "high" follow the baseline normal, independent of stroke order. */
class WallDistance {
  static function axis(w:Wall):Int return w.vertical ? w.x : w.y;

  static function face(w:Wall, side:String):Float
    return if (w.vertical)(if (side == "low") w.left() else w.right()) else if (side == "low") w.bottom() else w.top();

  public static function parallel(a:Wall, b:Wall):Bool
    return a.independent() && b.independent() && a.vertical == b.vertical && axis(a) != axis(b);

  internal static function text(id:String, target:String, driver:String, side:String, mm:Float):String
    return 'wallDistance "$side" #$id { target = ${Json.print(Text(target))} driver = ${Json.print(Text(driver))} offset = ${mm}mm }';

  /** Capture the current span without moving either wall. */
  public static function capture(plan:Plan, target:String, driver:String):Result<Plan, String> {
    for (level in plan.levels) {
      final a = level.walls.find(w -> w.id == driver);
      final b = level.walls.find(w -> w.id == target);
      if (a == null || b == null || !parallel(a, b)) continue;
      final positive = axis(a) < axis(b);
      final gap = positive ? face(b, "low") - face(a, "high") : face(a, "low") - face(b, "high");
      final parent = plan.binding.document.byId(level.id);
      if (parent == null) return Err("Missing wall storey");
      final source = text(Authoring.allocator(plan)(), target, driver, positive ? "low" : "high", gap);
      return plan.resolveBinding(try plan.binding.restructure([Insert(parent, source)]));
    }
    return Err("Choose parallel independent walls on one storey");
  }

  // Connected collinear segments translate together in WallEdit.shift.
  static function key(level:Storey, wall:Wall):String {
    final seen = Map<String, Bool>();
    final queue = [wall];
    var result = wall.id;
    var i = 0;
    while (i < queue.length) {
      final w = queue[i++];
      if (seen.exists(w.id)) continue;
      seen.set(w.id, true);
      if (w.id < result) result = w.id;
      for (node in level.wallNetwork().along(w.id)) {
        for (contact in node.contacts) {
          if (contact.wall.vertical == w.vertical && !seen.exists(contact.wall.id)) queue.push(contact.wall);
        }
      }
    }
    return result;
  }

  static function ordered(plan:Plan):Result<Array<DrivingDimension>, String> {
    final items:Array<DrivingDimension> = [];
    for (input in plan.binding.value.level) {
      for (link in input.wallDistance) {
        final level = plan.levels.find(l -> l.id == input.header.id);
        final id = try Plan.identity(link.header);
        if (level == null) return Err("Missing wall storey");
        final a = level.walls.find(w -> w.id == link.driver);
        final b = level.walls.find(w -> w.id == link.target);
        if (a == null || b == null || !parallel(a, b)) return Err('Release dimension #$id before changing its walls');
        final side = link.header.labels[0];
        final gap = link.offset.amount;
        if ((side != "low" && side != "high") || !Math.isFinite(gap) || gap < 0)
          return Err('Dimension #$id needs a facing wall and a non-negative distance');
        final positive = side == "low";
        items.push(DrivingDimension(id, DimensionReference(a.id, positive ? "high" : "low", key(level, a)),
          DimensionReference(b.id, side, key(level, b)), positive ? gap : -gap));
      }
    }
    return DrivingDimension.ordered(items);
  }

  static function wall(plan:Plan, id:String):Result<Wall, String> {
    for (level in plan.levels) {
      for (wall in level.walls) {
        if (wall.id == id) return Ok(wall);
      }
    }
    return Err('Missing wall #$id');
  }

  /** Strict loads never repair geometry. A proposal may only translate the
      follower, reusing the normal junction, opening and room edit path. */
  internal static function resolve(plan:Plan, ?base:Plan):Result<Plan, String> {
    if (!plan.binding.value.level.exists(l -> l.wallDistance.length > 0)) return Ok(plan);
    var current = plan;
    for (rule in try ordered(plan)) {
      final a = try wall(current, rule.driver.objectId);
      final b = try wall(current, rule.target.objectId);
      final delta = rule.desired(face(a, rule.driver.feature)) - face(b, rule.target.feature);
      if (delta == 0) continue;
      if (base == null || axis(try wall(base, b.id)) != axis(b))
        return Err('Move wall #${a.id} or edit dimension #${rule.id} before moving #${b.id}');
      final at = axis(b) + delta;
      if (at < -2147483648.0 || at > 2147483647.0 || at != Math.fround(at))
        return Err('Dimension #${rule.id} must place the wall on a whole millimetre');
      current = try WallEdit.shift(current, b.id, null, (at).toInt());
    }
    return Ok(current);
  }
}
