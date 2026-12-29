import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sketch.ArcAngles;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SolverSettings;

/**
  The document codec is the only sketch codec, so a sketch survives a
  save and a load exactly when nothing is lost there: every point, entity and constraint field, the
  plane, the units and the solver settings. Later stages add fields to the sketch; this test keeps
  them honest by comparing a full dump, not a solve result. It runs without evaluating the document, so
  it also holds for sketches that do not solve.
 */
class SketchCodecSmoke {
  public static function run():Void {
    final failures:Array<String> = [];
    for (fixture in fixtures())
      check(fixture.name, fixture.build(), failures);
    if (failures.length > 0)
      throw "Sketch codec round trip:\n" + failures.join("\n");
  }

  static function check(name:String, original:ConstrainedSketch, failures:Array<String>):Void {
    final before = dump(original);
    final document = Document();
    document.add(ConstrainedSketchFeature(original));
    final text = DocumentCodec.encode(document);
    final reloaded = DocumentCodec.decode(text, false, false);
    final feature = cast(reloaded.featureAt(0), ConstrainedSketchFeature);
    final after = dump(feature.sketch());
    if (before != after)
      failures.push('$name: changed in the round trip\n  before: $before\n  after:  $after');
    if (DocumentCodec.encode(reloaded) != text)
      failures.push('$name: encoding the loaded document differs from the first encoding');
    reloaded.close();
    document.close();
  }

  static function fixtures():Array<{name:String, build:() -> ConstrainedSketch}> {
    return [{name: "every-kind", build: () -> everyKind(false)},
      {name: "inches-on-offset-plane", build: () -> everyKind(true)},
      {name: "pattern", build: () -> {
        final seed = ConstrainedSketch();
        seed.addPoint(SketchPoint("o", 0, 0)).addEntity(SketchEntity.circle("hole", "o", 1));
        final editor = materia.cad.sketch.edit.SketchEditor(seed);
        editor.selection.addEntity("hole");
        if (!materia.cad.sketch.edit.SketchArrays.linear(editor, 4, 0, 3).ok) throw "create pattern";
        return editor.sketch();
      }
    },
      {name: "empty", build: () -> ConstrainedSketch()},
      {name: "unsolvable", build: unsolvable},
      ];
  }

  /** One of each entity kind (with and without construction) and one constraint of every kind. */
  static function everyKind(inches:Bool):ConstrainedSketch {
    final sketch = inches ? ConstrainedSketch(Plane.XZ().offset(2.5), "in",
      SolverSettings(1e-9, 1e-7, 55, 5e-3)) : ConstrainedSketch();
    final scale = inches ? 0.1 : 1.0;
    for (id => xy in [
      "a" => [0.0, 0.0],
      "b" => [10.0, 0.5],
      "c" => [10.2, 6.0],
      "d" => [-0.3, 6.1],
      "o" => [4.0, 3.0],
      "p" => [7.5, 3.5],
      "q" => [2.0, 1.0]
    ]) {
      sketch.addPoint(SketchPoint(id, xy[0] * scale, xy[1] * scale));
    }
    sketch.addEntity(SketchEntity.line("ab", "a", "b")).addEntity(SketchEntity.line("bc", "b",
      "c")).addEntity(SketchEntity.line("cd", "c", "d"))
      .addEntity(SketchEntity.line("da", "d", "a", true)).addEntity(SketchEntity.circle("ring", "o", 1.25 * scale))
      .addEntity(SketchEntity.circle("guide", "p", 0.75 * scale, true));
    ArcAngles.addWithJoins(sketch, "sweep", {
      center: "q",
      radius: 2 * scale,
      startAngle: 0.25,
      endAngle: 2.5,
      clockwise: true
    });
    ArcAngles.addWithJoins(sketch, "sweep-ccw", {
      center: "q",
      radius: 1 * scale,
      startAngle: -1.0,
      endAngle: 1.0,
      clockwise: false,
      construction: true
    });
    sketch.addConstraint(SketchConstraint.fixed("k-fixed",
      "a")).addConstraint(SketchConstraint.coincident("k-coincident", "b", "p"))
      .addConstraint(SketchConstraint.horizontal("k-horizontal",
      "ab")).addConstraint(SketchConstraint.vertical("k-vertical", "bc"))
      .addConstraint(SketchConstraint.distance("k-distance", "a", "b",
      10 * scale)).addConstraint(SketchConstraint.radius("k-radius", "ring", 1.25 * scale))
      .addConstraint(SketchConstraint.equal("k-equal", "ab",
      "cd")).addConstraint(SketchConstraint.parallel("k-parallel", "ab", "cd"))
      .addConstraint(SketchConstraint.perpendicular("k-perpendicular", "ab",
      "bc")).addConstraint(SketchConstraint.angle("k-angle", "ab", "da", 1.2))
      .addConstraint(SketchConstraint.concentric("k-concentric", "ring",
      "guide")).addConstraint(SketchConstraint.pointOn("k-point-on", "q", "ring"))
      .addConstraint(SketchConstraint.tangent("k-tangent", "ab",
      "ring")).addConstraint(SketchConstraint.symmetric("k-symmetric", "c", "d", "ab"));
    return sketch;
  }

  /** Contradicting dimensions: saved and loaded as written, never repaired. */
  static function unsolvable():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 10, 0));
    sketch.addConstraint(SketchConstraint.fixed("fa", "a")).addConstraint(SketchConstraint.fixed("fb", "b"))
      .addConstraint(SketchConstraint.distance("short", "a", "b", 3));
    return sketch;
  }

  /** Every authored field, in a fixed order. */
  static function dump(sketch:ConstrainedSketch):String {
    final lines:Array<String> = [];
    final plane = sketch.plane;
    lines.push('plane ${v(plane.origin)} x=${v(plane.xDirection)} n=${v(plane.normal)} units=${sketch.units}');
    final s = sketch.settings;
    lines.push('settings ${s.tolerance} ${s.rankTolerance} ${s.maxIterations} ${s.initialDamping}');
    for (p in sketch.points())
      lines.push('point ${p.id} ${p.x} ${p.y}');
    for (e in sketch.entities())
      lines.push('entity ${e.id} ${e.kind} ${e.first} ${e.second} third=${e.third} r=${e.radius} cw=${e.clockwise} construction=${e.construction}');
    for (p in sketch.patterns()) lines.push('pattern ${p.id} ${p.count} ${p.members} ${p.links}');
    for (c in sketch.constraints())
      lines.push('constraint ${c.id} ${c.kind} ${c.first} ${c.second} ${c.third} ${c.value}');
    return lines.join("\n    ");
  }

  static function v(vector:Vector):String
    return '(${vector.x}, ${vector.y}, ${vector.z})';
}
