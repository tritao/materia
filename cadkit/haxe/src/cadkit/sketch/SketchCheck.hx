package cadkit.sketch;

/**
	What is wrong with a sketch for a feature that needs closed profiles: ends that join
	nothing, two ends that nearly meet, curves too small to see, curves that lie on top of each other, and a sketch that
	encloses nothing. A gap has a fix: the two ends made one point. Construction curves are not checked.
*/
class SketchCheck {
  /** A gap is two open ends no farther apart than this fraction of the sketch's size. */
  public static inline var GAP_FRACTION:Float = 0.02;
  /** A curve shorter than this fraction of the sketch's size is tiny. */
  public static inline var TINY_FRACTION:Float = 1e-3;

  public static function run(sketch:ConstrainedSketch, solved:SolvedSketch):Array<SketchIssue> {
    var issues:Array<SketchIssue> = [];
    var entities = [for (entity in sketch.entities()) if (!entity.construction) entity];
    if (entities.length == 0)
      return issues;
    // The sketch's size, and where each end of a line or arc is.
    var low = [1e300, 1e300], high = [-1e300, -1e300];
    for (point in sketch.points()) {
      var at = solved.point(point.id);
      low = [Math.min(low[0], at[0]), Math.min(low[1], at[1])];
      high = [Math.max(high[0], at[0]), Math.max(high[1], at[1])];
    }
    var extent = Math.max(Math.sqrt((high[0] - low[0]) * (high[0] - low[0]) + (high[1] - low[1]) * (high[1] - low[1])),
      1e-9);
    var tolerance = extent * 1e-9 + 1e-12;
    var ends:Array<SketchEnd> = [];
    for (entity in entities)
      if (entity.kind == "line" || entity.kind == "arc" || entity.kind == "ellipseArc" || entity.kind == "spline") {
        var first:Null<String> = entity.kind == "line"
          || entity.kind == "spline" ? entity.first : entity.kind == "arc" ? entity.second : entity.third;
        var last:Null<String> = entity.kind == "line"
          || entity.kind == "spline" ? entity.second : entity.kind == "arc" ? entity.third : entity.fourth;
        for (id in [first, last]) {
          if (id == null) continue;
          var at = solved.point(id);
          ends.push(new SketchEnd(entity.id, id, at[0], at[1]));
        }
      }
    // Ends at one place (the same point, or points made equal, or merely on top of each other) belong together.
    var clusters:Array<Array<SketchEnd>> = [];
    for (end in ends) {
      var home:Null<Array<SketchEnd>> = null;
      for (cluster in clusters)
        for (other in cluster)
          if (home == null && (other.pointId == end.pointId || distance(other.x, other.y, end.x, end.y) <= tolerance))
            home = cluster;
      if (home == null)
        clusters.push([end]);
      else
        home.push(end);
    }
    // Joined by a coincident constraint also counts, wherever the solve left them.
    for (constraint in sketch.constraints()) {
      var second = constraint.second;
      if (constraint.kind == "coincident" && !constraint.inactive && second != null)
        merge(clusters, constraint.first, second);
    }
    var open:Array<SketchEnd> = [for (cluster in clusters) if (cluster.length == 1) cluster[0]];
    var reported = new Map<String, Bool>();
    for (index in 0...open.length) {
      var a = open[index];
      for (next in index + 1...open.length) {
        var b = open[next];
        var apart = distance(a.x, a.y, b.x, b.y);
        // Two ends of one entity being close is the entity being small, not a gap.
        if (apart > GAP_FRACTION * extent || a.pointId == b.pointId || a.entityId == b.entityId)
          continue;
        reported.set(a.pointId, true);
        reported.set(b.pointId, true);
        issues.push(new SketchIssue("gap",
          "ends of " + a.entityId + " and " + b.entityId + " are " + format(apart) + " apart", [
            a.entityId,
            b.entityId
          ],
          [a.pointId, b.pointId], (a.x + b.x) / 2, (a.y + b.y) / 2,
          SketchConstraint.coincident(freshId(sketch, "close-gap"), a.pointId, b.pointId)));
      }
    }
    for (end in open)
      if (!reported.exists(end.pointId))
        issues.push(new SketchIssue("open-end", "the end of " + end.entityId + " joins nothing", [end.entityId],
          [end.pointId], end.x, end.y));
    for (entity in entities) {
      var size = entityLength(entity, solved);
      if (size > 0 && size < TINY_FRACTION * extent)
        issues.push(new SketchIssue("tiny", entity.id + " is only " + format(size) + " long", [entity.id], [],
          solved.point(entity.first)[0], solved.point(entity.first)[1]));
    }
    // Curves on top of each other, from the native geometry.
    var geometry = SketchGeometry.build(sketch, solved);
    try {
      var seen = new Map<String, Bool>();
      for (hit in geometry.intersections())
        if (hit.overlap && !isConstruction(sketch, hit.first) && !isConstruction(sketch, hit.second)
          && !seen.exists(hit.first + "/" + hit.second)) {
          seen.set(hit.first + "/" + hit.second, true);
          issues.push(new SketchIssue("overlap", hit.first + " and " + hit.second + " lie on top of each other", [
            hit.first,
            hit.second
          ], [], hit.x, hit.y));
        }
      if (geometry.regions().length == 0)
        issues.push(new SketchIssue("empty", "the sketch encloses nothing", [], [], (low[0] + high[0]) / 2,
          (low[1] + high[1]) / 2));
      geometry.close();
    } catch (error:Dynamic) {
      geometry.close();
      throw error;
    }
    return issues;
  }

  /** The sketch with a gap's fix applied (the two ends made one point); a copy. */
  public static function close(sketch:ConstrainedSketch, issue:SketchIssue):ConstrainedSketch {
    var fix = issue.fix;
    if (fix == null)
      throw "that problem has no fix";
    var result = sketch.copy();
    result.addConstraint(fix);
    return result;
  }

  private static function merge(clusters:Array<Array<SketchEnd>>, pointA:String, pointB:String):Void {
    var a:Null<Array<SketchEnd>> = null, b:Null<Array<SketchEnd>> = null;
    for (cluster in clusters)
      for (end in cluster) {
        if (end.pointId == pointA) a = cluster;
        if (end.pointId == pointB) b = cluster;
      }
    if (a == null || b == null || a == b)
      return;
    for (end in b)
      a.push(end);
    clusters.remove(b);
  }

  private static function isConstruction(sketch:ConstrainedSketch, id:String):Bool {
    for (entity in sketch.entities())
      if (entity.id == id)
        return entity.construction;
    return false;
  }

  private static function entityLength(entity:SketchEntity, solved:SolvedSketch):Float {
    if (entity.kind == "line") {
      var second = entity.second;
      if (second == null) return 0;
      var a = solved.point(entity.first), b = solved.point(second);
      return distance(a[0], a[1], b[0], b[1]);
    }
    if (entity.kind == "arc")
      return solved.radius(entity.id);
    return solved.radius(entity.id);
  }

  private static function distance(ax:Float, ay:Float, bx:Float, by:Float):Float
    return Math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by));

  private static function format(value:Float):String
    return Std.string(SketchNumbers.toPlaces(value, 3));

  private static function freshId(sketch:ConstrainedSketch, prefix:String):String {
    var taken = new Map<String, Bool>();
    for (point in sketch.points()) taken.set(point.id, true);
    for (entity in sketch.entities()) taken.set(entity.id, true);
    for (constraint in sketch.constraints()) taken.set(constraint.id, true);
    var number = 0;
    while (taken.exists(prefix + number))
      number++;
    return prefix + number;
  }
}

private class SketchEnd {
  public final entityId:String;
  public final pointId:String;
  public final x:Float;
  public final y:Float;

  public function new(entityId:String, pointId:String, x:Float, y:Float) {
    this.entityId = entityId;
    this.pointId = pointId;
    this.x = x;
    this.y = y;
  }
}
