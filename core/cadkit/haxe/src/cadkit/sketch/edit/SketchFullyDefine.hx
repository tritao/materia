package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchNumbers;
import cadkit.sketch.SketchSolveError;
import cadkit.sketch.SolvedSketch;

/**
  Fully Define: adds constraints until nothing in the sketch can move, without moving anything. It is
  deterministic: the same sketch and options give the same constraints. Each step tries candidates in a fixed order, keeps the first that
  removes freedom without conflict or redundancy, and stops when the sketch has no freedom left or nothing more can be added. Relations that
  already hold come first, then radii and lengths, then the distances that place each free point.
 */
class SketchFullyDefine {
  /** Safety bound on how many constraints one run adds beyond the sketch's own variable count. */
  static inline final MAX_STEPS:Int = 100000;

  /** Runs Fully Define as one undoable edit; the result's message says how it ended. */
  public static function run(editor:SketchEditor, ?options:FullyDefineOptions):SketchActionResult {
    var settings = options ?? new FullyDefineOptions();
    var seed = editor.solution();
    if (seed == null)
      return SketchActionResult.failure("the sketch has no solution to complete");
    var work = editor.peek().copy();
    var added:Array<SketchConstraint> = [];
    var current:SolvedSketch;
    try {
      current = work.solve(seed);
    } catch (_:SketchSolveError) {
      return SketchActionResult.failure("the sketch does not solve");
    }
    var steps = 0;
    var datumSet = hasFixed(work);
    while (current.diagnostic.degreesOfFreedom > 0 && steps++ < MAX_STEPS) {
      var dof = current.diagnostic.degreesOfFreedom;
      var step:Null<Step> = null;
      if (!datumSet && current.freePoints.length > 0) {
        var datum = (settings.datum != null
          && current.freePoints.contains(settings.datum)) ? settings.datum : current.freePoints[0];
        if (datum != null)
          step = tryOne(work, current, SketchConstraint.fixed(name(work, added, "fixed"), datum), dof);
        datumSet = true;
      }
      if (step == null)
        step = firstThatWorks(work, current, added, settings, dof);
      if (step == null)
        break;
      work = step.sketch;
      current = step.solved;
      added.push(step.constraint);
    }
    var remaining = current.diagnostic.degreesOfFreedom;
    if (added.length == 0) {
      return SketchActionResult.failure(remaining == 0 ? "the sketch is already fully defined"
        : "no constraint could be added (" + remaining + " degrees of freedom remain)");
    }
    var result = editor.apply("Fully define", function(draft:ConstrainedSketch):Void {
      for (constraint in added)
        draft.addConstraint(constraint);
    });
    if (result.ok && remaining > 0)
      return SketchActionResult.success(remaining + " degrees of freedom remain: no more constraints could be added");
    return result;
  }

  private static function hasFixed(sketch:ConstrainedSketch):Bool {
    for (constraint in sketch.viewConstraints()) {
      if (constraint.kind == "fixed" && !constraint.inactive)
        return true;
    }
    return false;
  }

  private static function name(work:ConstrainedSketch, _added:Array<SketchConstraint>, kind:String):String {
    var taken = new Map<String, Bool>();
    for (point in work.viewPoints()) taken.set(point.id, true);
    for (entity in work.viewEntities()) taken.set(entity.id, true);
    for (constraint in work.viewConstraints()) taken.set(constraint.id, true);
    var number = 0;
    while (taken.exists("fd." + kind + number))
      number++;
    return "fd." + kind + number;
  }

  /** Tries the candidates in order and returns the first that works. */
  private static function firstThatWorks(work:ConstrainedSketch, solved:SolvedSketch, added:Array<SketchConstraint>,
      settings:FullyDefineOptions, dof:Int):Null<Step> {
    var candidates = new Candidates(work, solved, added, settings);
    while (true) {
      var next = candidates.next();
      if (next == null)
        return null;
      var step = tryOne(work, solved, next, dof);
      if (step != null)
        return step;
    }
  }

  /** The sketch with `constraint` added if it solves, is not redundant and has fewer degrees of freedom than `dof`. */
  private static function tryOne(work:ConstrainedSketch, solved:SolvedSketch, constraint:SketchConstraint,
      dof:Int):Null<Step> {
    var trial = work.copy();
    trial.addConstraint(constraint);
    try {
      var result = trial.solve(solved);
      // Existing dependencies elsewhere must not disqualify an independent
      // addition. Every row of this candidate must remove one free direction.
      final rows = constraint.kind == "fixed" || constraint.kind == "coincident" ? 2 : 1;
      if (dof - result.diagnostic.degreesOfFreedom != rows) return null;
      return new Step(trial, result, constraint);
    } catch (_:SketchSolveError) {
      return null;
    }
  }
}

private class Step {
  public final sketch:ConstrainedSketch;
  public final solved:SolvedSketch;
  public final constraint:SketchConstraint;

  public function new(sketch:ConstrainedSketch, solved:SolvedSketch, constraint:SketchConstraint) {
    this.sketch = sketch;
    this.solved = solved;
    this.constraint = constraint;
  }
}

/** The constraints Fully Define would try, in order, made one at a time from the current solved sketch. */
private class Candidates {
  final work:ConstrainedSketch;
  final solved:SolvedSketch;
  final added:Array<SketchConstraint>;
  final settings:FullyDefineOptions;
  final queue:Array<SketchConstraint> = [];
  var stage = 0;
  final scale:Float;

  public function new(work:ConstrainedSketch, solved:SolvedSketch, added:Array<SketchConstraint>,
      settings:FullyDefineOptions) {
    this.work = work;
    this.solved = solved;
    this.added = added;
    this.settings = settings;
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY], high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (point in work.viewPoints()) {
      var at = solved.viewPoint(point.id);
      low = [Math.min(low[0], at[0]), Math.min(low[1], at[1])];
      high = [Math.max(high[0], at[0]), Math.max(high[1], at[1])];
    }
    scale = work.viewPoints().length == 0 ? 1.0
      : Math.max(Math.sqrt((high[0] - low[0]) * (high[0] - low[0]) + (high[1] - low[1]) * (high[1] - low[1])), 1e-9);
  }

  public function next():Null<SketchConstraint> {
    while (queue.length == 0) {
      if (stage > 2)
        return null;
      fill(stage++);
    }
    return queue.shift();
  }

  function id(kind:String):String {
    var taken = new Map<String, Bool>();
    for (point in work.viewPoints()) taken.set(point.id, true);
    for (entity in work.viewEntities()) taken.set(entity.id, true);
    for (constraint in work.viewConstraints()) taken.set(constraint.id, true);
    for (constraint in queue) taken.set(constraint.id, true);
    var number = 0;
    while (taken.exists("fd." + kind + number))
      number++;
    return "fd." + kind + number;
  }

  function fill(which:Int):Void {
    switch which {
      case 0: if (settings.relations) relations();
      case 1: radiiAndLengths();
      default: pointDistances();
    }
  }

  function freeEntities():Array<SketchEntity>
    return [for (entity in work.viewEntities()) if (solved.freeEntities.contains(entity.id)) entity];

  function vector(line:SketchEntity):Array<Float> {
    var a = solved.viewPoint(line.first), b = solved.viewPoint(line.second ?? throw "line missing end point");
    return [b[0] - a[0], b[1] - a[1]];
  }

  function relations():Void {
    var lines = [for (entity in work.viewEntities()) if (entity.kind == "line") entity];
    for (line in freeEntities()) {
      if (line.kind != "line")
        continue;
      var d = vector(line), length = Math.sqrt(d[0] * d[0] + d[1] * d[1]);
      if (length < 1e-12)
        continue;
      if (Math.abs(d[1]) < HOLDS_TOLERANCE * length)
        queue.push(SketchConstraint.horizontal(id("horizontal"), line.id));
      else if (Math.abs(d[0]) < HOLDS_TOLERANCE * length)
        queue.push(SketchConstraint.vertical(id("vertical"), line.id));
    }
    for (line in freeEntities()) {
      if (line.kind != "line")
        continue;
      var d = vector(line), length = Math.sqrt(d[0] * d[0] + d[1] * d[1]);
      for (other in lines) {
        if (other.id == line.id)
          continue;
        var e = vector(other), otherLength = Math.sqrt(e[0] * e[0] + e[1] * e[1]);
        if (length < 1e-12 || otherLength < 1e-12)
          continue;
        var cross = (d[0] * e[1] - d[1] * e[0]) / (length * otherLength),
          dot = (d[0] * e[0] + d[1] * e[1]) / (length * otherLength);
        if (Math.abs(cross) < HOLDS_TOLERANCE)
          queue.push(SketchConstraint.parallel(id("parallel"), line.id, other.id));
        else if (Math.abs(dot) < HOLDS_TOLERANCE)
          queue.push(SketchConstraint.perpendicular(id("perpendicular"), line.id, other.id));
        if (Math.abs(length - otherLength) < HOLDS_TOLERANCE * length)
          queue.push(SketchConstraint.equal(id("equal"), line.id, other.id));
      }
    }
    var round = [for (entity in work.viewEntities()) if (entity.kind != "line") entity];
    for (entity in freeEntities()) {
      if (entity.kind == "line")
        continue;
      for (other in round) {
        if (other.id != entity.id
          && Math.abs(solved.radius(entity.id) - solved.radius(other.id)) < HOLDS_TOLERANCE * solved.radius(entity.id))
          {
          queue.push(SketchConstraint.equal(id("equal"), entity.id, other.id));
        }
      }
    }
    for (pointId in solved.freePoints) {
      var at = solved.viewPoint(pointId);
      for (other in work.viewPoints()) {
        if (other.id == pointId)
          continue;
        var there = solved.viewPoint(other.id);
        if (Math.abs(there[0] - at[0]) < HOLDS_TOLERANCE * scale
          && Math.abs(there[1] - at[1]) < HOLDS_TOLERANCE * scale) {
          queue.push(SketchConstraint.coincident(id("coincident"), pointId, other.id));
          break;
        }
      }
    }
  }

  function radiiAndLengths():Void {
    for (entity in freeEntities()) {
      if (entity.kind == "line") {
        final second = entity.second;
        var d = vector(entity), length = Math.sqrt(d[0] * d[0] + d[1] * d[1]);
        if (second != null && length > 1e-9)
          queue.push(SketchConstraint.distance(id("length"), entity.first, second, round(length)));
      } else {
        queue.push(SketchConstraint.radius(id("radius"), entity.id, round(solved.radius(entity.id))));
      }
    }
  }

  function pointDistances():Void {
    for (pointId in solved.freePoints) {
      final ref = reference(pointId);
      if (ref == null)
        continue;
      var a = solved.viewPoint(ref), b = solved.viewPoint(pointId);
      var dx = b[0] - a[0], dy = b[1] - a[1];
      if (Math.abs(dx) > 1e-9)
        queue.push(SketchConstraint.horizontalDistance(id("dx"), ref, pointId, round(dx)));
      if (Math.abs(dy) > 1e-9)
        queue.push(SketchConstraint.verticalDistance(id("dy"), ref, pointId, round(dy)));
      var d = Math.sqrt(dx * dx + dy * dy);
      if (d > 1e-9)
        queue.push(SketchConstraint.distance(id("distance"), ref, pointId, round(d)));
    }
  }

  /** The point a free point is dimensioned from: the datum (baseline), or the nearest point that is already defined (chain). */
  function reference(pointId:String):Null<String> {
    var fixed:Null<String> = null;
    for (constraint in work.viewConstraints()) {
      if (fixed == null && constraint.kind == "fixed" && !constraint.inactive)
        fixed = constraint.first;
    }
    for (constraint in added) {
      if (fixed == null && constraint.kind == "fixed")
        fixed = constraint.first;
    }
    if (settings.scheme == "baseline")
      return fixed == pointId ? null : fixed;
    var at = solved.viewPoint(pointId);
    var best:Null<String> = null;
    var bestDistance = Math.POSITIVE_INFINITY;
    for (point in work.viewPoints()) {
      if (point.id == pointId || solved.freePoints.contains(point.id))
        continue;
      var there = solved.viewPoint(point.id);
      var distance = Math.sqrt((there[0] - at[0]) * (there[0] - at[0]) + (there[1] - at[1]) * (there[1] - at[1]));
      if (distance < bestDistance) {
        bestDistance = distance;
        best = point.id;
      }
    }
    return best ?? (fixed == pointId ? null : fixed);
  }

  static inline final HOLDS_TOLERANCE:Float = 1e-6;

  /** The value to nine decimals. */
  static function round(value:Float):Float
    return SketchNumbers.toPlaces(value, 9);
}
