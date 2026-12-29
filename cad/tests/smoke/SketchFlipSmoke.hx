import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SketchSolveError;
import materia.cad.sketch.SolvedSketch;

private typedef FlipFixture = {
  var name:String;
  /** The dimension's value at the authored pose, and the value both runs end at. No value in between is degenerate. */
  var start:Float;
  var end:Float;
  var build:(Float) -> ConstrainedSketch;
  /** Which branch the solved pose is on: positive or negative, never zero away from a degenerate value. */
  var branch:(SolvedSketch) -> Float;
}

/**
  A dimension edit must keep the sketch on the branch it
  was on. Each fixture changes one dimension from `start` to `end` three ways: in small steps (a drag), in one
  step (a typed value), and in one step from the authored pose (a document recompute). Neither may change the sign of `branch` while the dimension stays clear
  of a degenerate value. `KNOWN` lists the runs that flip today; the smoke fails when the list is
  wrong in either direction, so the flip guard has to remove its entries.
 */
class SketchFlipSmoke {
  /** Nothing flips today. (A jump of the four-bar crank from 60 to 240 degrees used to stall; `SketchContinuation` now walks there.) */
  static final KNOWN:Array<String> = [];
  static final STEPS = 24;

  public static function run():Void {
    final failures:Array<String> = [];
    for (fixture in fixtures()) {
      check(fixture, "sweep", failures);
      check(fixture, "jump", failures);
      check(fixture, "recompute", failures);
    }
    final failedKeys = [for (failure in failures) failure.splitOnce(":")?.before ?? failure];
    final unexpected =
      [for (failure in failures) if (!KNOWN.contains(failure.splitOnce(":")?.before ?? failure)) failure];
    final fixed = [for (known in KNOWN) if (!failedKeys.contains(known)) known];
    if (unexpected.length > 0 || fixed.length > 0) {
      throw "Sketch branch behaviour changed.\nNew flips:\n  " + unexpected.join("\n  ")
        + "\nNow passing (remove from KNOWN):\n  " + fixed.join("\n  ");
    }
  }

  /**
    A failure reads "fixture/run: detail". The runs are "sweep" (small steps, each solved from the
    last solution), "jump" (one step from the last solution) and "recompute" (one step solved from
    the authored pose, as a document recompute does).
   */
  static function check(fixture:FlipFixture, run:String, failures:Array<String>):Void {
    final sweep = run == "sweep";
    final key = fixture.name + "/" + run;
    var solution:SolvedSketch;
    try {
      solution = fixture.build(fixture.start).solve();
    } catch (error:SketchSolveError) {
      failures.push('$key: the authored pose does not solve: ${error.diagnostic.message}');
      return;
    }
    final reference = fixture.branch(solution);
    if (Math.abs(reference) < 1e-3) {
      failures.push('$key: the authored pose is not clear of the branch point ($reference)');
      return;
    }
    final steps = sweep ? STEPS : 1;
    for (step in 1...steps + 1) {
      final value = fixture.start + (fixture.end - fixture.start) * step / steps;
      try {
        solution = run == "recompute" ? fixture.build(value).solve() : fixture.build(value).solve(solution);
      } catch (error:SketchSolveError) {
        failures.push('$key: no solution at $value: ${error.diagnostic.message}');
        return;
      }
      final now = fixture.branch(solution);
      if (now * reference <= 0) {
        failures.push('$key: branch flipped at $value ($reference -> $now)');
        return;
      }
    }
  }

  static function fixtures():Array<FlipFixture> {
    return [
      {name: "triangle-apex", start: 8, end: 4.0004, build: triangleApex, branch: s -> s.y("c")},
      {
        name: "four-bar",
        start: 60 * Math.PI / 180,
        end: 240 * Math.PI / 180,
        build: fourBar,
        branch: s -> cross(s, "b", "c", "c", "d")
      },
      {name: "tangent-circles", start: 2, end: 40, build: tangentCircles, branch: s -> s.x("c")},
      {name: "tangent-line-side", start: 1, end: 9.95, build: tangentLine, branch: s -> cross(s, "p", "q", "p", "o")},
    ];
  }

  /** Cross product of the vectors a->b and c->d. */
  static function cross(s:SolvedSketch, a:String, b:String, c:String, d:String):Float {
    final abx = s.x(b) - s.x(a);
    final aby = s.y(b) - s.y(a);
    final cdx = s.x(d) - s.x(c);
    final cdy = s.y(d) - s.y(c);
    return abx * cdy - aby * cdx;
  }

  /** A and B fixed 10 apart; C is 6 from B and `ac` from A. Above or below the line AB. */
  static function triangleApex(ac:Float):ConstrainedSketch {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 10, 0)).addPoint(SketchPoint("c", 5.6,
      5.2));
    sketch.addConstraint(SketchConstraint.fixed("fix-a", "a")).addConstraint(SketchConstraint.fixed("fix-b", "b"))
      .addConstraint(SketchConstraint.distance("ac", "a", "c", ac))
      .addConstraint(SketchConstraint.distance("bc", "b", "c", 6));
    return sketch;
  }

  /**
    A and D fixed 8 apart. The crank AB is 3 long at `angle` to AD, the coupler BC is 7, the rocker
    DC is 5. The two assembly modes put C on either side of the line BD.
   */
  static function fourBar(angle:Float):ConstrainedSketch {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("d", 8, 0))
      .addPoint(SketchPoint("b", 1.5, 2.6)).addPoint(SketchPoint("c", 5, 5.5));
    sketch.addEntity(SketchEntity.line("ad", "a", "d")).addEntity(SketchEntity.line("ab", "a", "b"));
    sketch.addConstraint(SketchConstraint.fixed("fix-a", "a")).addConstraint(SketchConstraint.fixed("fix-d", "d"))
      .addConstraint(SketchConstraint.distance("crank", "a", "b", 3))
      .addConstraint(SketchConstraint.angle("crank-angle", "ad", "ab", angle))
      .addConstraint(SketchConstraint.distance("coupler", "b", "c", 7))
      .addConstraint(SketchConstraint.distance("rocker", "d", "c", 5));
    return sketch;
  }

  /** Circle O is fixed at the origin with radius 5. Circle C touches it from outside and its centre stays on the x axis: left or right. */
  static function tangentCircles(radius:Float):ConstrainedSketch {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("o", 0, 0)).addPoint(SketchPoint("c", 7.4,
      0.3)).addPoint(SketchPoint("axis-end", 20, 0));
    sketch.addEntity(SketchEntity.circle("big", "o", 5)).addEntity(SketchEntity.circle("small", "c", radius))
      .addEntity(SketchEntity.line("axis", "o", "axis-end"));
    sketch.addConstraint(SketchConstraint.fixed("fix-o", "o")).addConstraint(SketchConstraint.fixed("fix-end",
      "axis-end"))
      .addConstraint(SketchConstraint.radius("big-radius", "big", 5))
      .addConstraint(SketchConstraint.radius("small-radius", "small", radius))
      .addConstraint(SketchConstraint.tangent("touch", "big", "small"))
      .addConstraint(SketchConstraint.pointOn("c-on-axis", "c", "axis"));
    return sketch;
  }

  /** A line from fixed P, 8 long, touching the circle at the origin of radius `radius`: it can pass on either side of the circle. */
  static function tangentLine(radius:Float):ConstrainedSketch {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("o", 0, 0)).addPoint(SketchPoint("p", 10, 0)).addPoint(SketchPoint("q", 2.5,
      1.8));
    sketch.addEntity(SketchEntity.circle("disc", "o", radius)).addEntity(SketchEntity.line("pq", "p", "q"));
    sketch.addConstraint(SketchConstraint.fixed("fix-o", "o")).addConstraint(SketchConstraint.fixed("fix-p", "p"))
      .addConstraint(SketchConstraint.radius("disc-radius", "disc", radius))
      .addConstraint(SketchConstraint.tangent("touch", "pq", "disc"))
      .addConstraint(SketchConstraint.distance("length", "p", "q", 8));
    return sketch;
  }
}
