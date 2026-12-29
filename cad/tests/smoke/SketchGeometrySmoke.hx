import materia.cad.sketch.ArcAngles;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.NearestSketchEntity;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SketchIntersection;
import materia.cad.sketch.SketchPoint;
import std.collections.ReadonlyArray;

/**
  the native sketch geometry as Haxe sees it. The geometry
  itself is tested from C (`tests/sketch_smoke.cpp`); this checks the upload from a solved sketch (ids,
  solved positions, arc direction) and the reading of the answers.
 */
class SketchGeometrySmoke {
  public static function run():Void {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 10, 10)).addPoint(SketchPoint("c", 0,
      10))
      .addPoint(SketchPoint("d", 10, 0)).addPoint(SketchPoint("e", 5.2, 4.9)).addPoint(SketchPoint("f", 20,
      0));
    sketch.addEntity(SketchEntity.line("ab", "a", "b")).addEntity(SketchEntity.line("cd", "c", "d", true))
      .addEntity(SketchEntity.circle("ring", "e", 3.5));
    ArcAngles.addWithJoins(sketch, "bowl", {
      center: "f",
      radius: 4.5,
      startAngle: 0,
      endAngle: Math.PI,
      clockwise: true
    });
    for (id in ["a", "b", "c", "d", "f"])
      sketch.addConstraint(SketchConstraint.fixed("fix-" + id, id));
    // The centre starts off the crossing and the radii off their values: the upload must use the solved ones.
    sketch.addConstraint(SketchConstraint.coincident("on-crossing", "e", "e"));
    sketch.removeConstraint("on-crossing");
    sketch.addConstraint(SketchConstraint.fixed("fix-e", "e")).addConstraint(SketchConstraint.radius("ring-radius",
      "ring", 3))
      .addConstraint(SketchConstraint.radius("bowl-radius", "bowl", 4));
    final solved = sketch.solve();
    final geometry = SketchGeometry.build(sketch, solved);
    defer geometry.close();
    check(geometry);
  }

  static function check(geometry:SketchGeometry):Void {
    expect(geometry.entityIds.join(",") == "ab,cd,ring,bowl", "entity order: " + geometry.entityIds.join(","));

    // The centre is fixed at (5.2, 4.9), so the lines cross at (5, 5) and the ring (radius 3, solved) around (5.2, 4.9) meets each twice.
    final hits = geometry.intersections();
    final byPair = [for (hit in hits) hit.first + "/" + hit.second];
    expect(byPair.count(pair -> pair == "ab/cd") == 1, "ab/cd meet once: " + byPair.join(" "));
    expect(byPair.count(pair -> pair == "ab/ring") == 2, "ab/ring meet twice: " + byPair.join(" "));
    expect(byPair.count(pair -> pair == "cd/ring") == 2, "cd/ring meet twice: " + byPair.join(" "));
    expect(hits.length == 5, "five meetings, got " + hits.length);
    final crossing = find(hits, "ab", "cd");
    near(crossing.x, 5, "crossing x");
    near(crossing.y, 5, "crossing y");
    near(crossing.firstT, 0.5, "crossing t on ab");
    expect(!crossing.overlap, "a crossing is not an overlap");
    for (hit in hits) {
      if (hit.second == "ring") {
        near(Math.sqrt((hit.x - 5.2) * (hit.x - 5.2) + (hit.y - 4.9) * (hit.y - 4.9)), 3,
          "ring hit is on the solved ring");
      }
    }
    expect(geometry.intersections().length == 5, "asking again gives the same answer");

    // Nearest: the ring's top (its radius solved to 3, not the authored 3.5), the arc's bottom, nothing far away.
    final top = need(geometry.nearest(5.2, 8.5, 1), "a nearest entity to (5.2, 8.5)");
    expect(top.entity == "ring", "nearest to (5.2, 8.5) is the ring");
    near(top.y, 7.9, "ring top");
    near(top.distance, 0.6, "distance to the ring");
    near(top.t, 0.25, "t at the ring's top");
    // The arc runs clockwise from angle 0 to pi, through the bottom: t = 0.5 is straight below the centre.
    final bottom = need(geometry.nearest(20, -6, 3), "a nearest entity to (20, -6)");
    expect(bottom.entity == "bowl", "nearest to (20, -6) is the arc");
    near(bottom.y, -4, "arc bottom");
    near(bottom.t, 0.5, "t at the arc's bottom");
    // Straight above the centre is off the clockwise arc: its nearest point is an end, 4 from the centre.
    final above = need(geometry.nearest(20, 6, 100), "a nearest entity to (20, 6)");
    expect(above.entity == "bowl", "nearest to (20, 6) is the arc");
    near(above.y, 0, "arc end");
    expect(geometry.nearest(100, 100, 5) == null, "nothing within reach");

    final polylines = geometry.polylines(0.01);
    expect(polylines.length == 4, "a polyline per entity");
    expect(polylines[0].length == 4, "a line is two points");
    final ring = polylines[2];
    near(ring[0], ring[ring.length - 2], "ring polyline closes (x)");
    near(ring[1], ring[ring.length - 1], "ring polyline closes (y)");
    final bowl = polylines[3];
    near(bowl[0], 24, "arc starts at angle 0, on the solved radius");
    near(bowl[1], 0, "arc start y");
    near(bowl[bowl.length - 2], 16, "arc ends at angle pi");
    final middle = (bowl.length / 4).toInt() * 2;
    expect(bowl[middle + 1] < -3, "the clockwise arc passes below its centre");
  }

  static function need(value:Null<NearestSketchEntity>, what:String):NearestSketchEntity {
    if (value == null)
      throw "SketchGeometrySmoke: no result for " + what;
    return value;
  }

  static function find(hits:ReadonlyArray<SketchIntersection>, first:String, second:String):SketchIntersection {
    for (hit in hits) {
      if (hit.first == first && hit.second == second)
        return hit;
    }
    throw 'no meeting of $first and $second';
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchGeometrySmoke: " + message;
  }
}
