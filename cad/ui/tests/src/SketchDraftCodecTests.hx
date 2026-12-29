package materia.cad.ui.tests;

import materia.cad.scene.SketchDraftCodec;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;

/** Sketch draft persistence: current format round-trips lines, endpoint arcs, ellipses, splines, conics and inactive constraints. */
class SketchDraftCodecTests {
  static function check(condition:Bool, message:String):Void if (!condition) throw message;

  public static function main():Int {
    try {
      run();
      println("Sketch draft codec tests passed");
      return 0;
    } catch (error:Exception) {
      println('Sketch draft codec tests failed: $error');
      return 1;
    }
  }

  public static function run():Void {
    final seed = ConstrainedSketch();
    seed.addPoint(SketchPoint("center", 0, 0)).addEntity(SketchEntity.circle("hole", "center", 1));
    final editor = materia.cad.sketch.edit.SketchEditor(seed);
    editor.selection.addEntity("hole");
    check(materia.cad.sketch.edit.SketchArrays.linear(editor, 4, 0, 3).ok, "create draft pattern");
    final patternDraft = SketchDraftCodec.decode(SketchDraftCodec.encode(editor.sketch(), 1)).sketch;
    check(patternDraft.patterns().length == 1 && patternDraft.patterns()[0].count == 3, "draft pattern membership");
    final sketch = ConstrainedSketch();
    for (point in [
      SketchPoint("o", 0, 0),
      SketchPoint("a", 5, 0),
      SketchPoint("b", 0, 5),
      SketchPoint("m", 10, 0),
      SketchPoint("s0", 0, 10),
      SketchPoint("s1", 3, 14),
      SketchPoint("s2", 7, 14),
      SketchPoint("s3", 10, 10),
      SketchPoint("k0", 20, 0),
      SketchPoint("k1", 25, 6),
      SketchPoint("k2", 30, 0)
    ]) {
      sketch.addPoint(point);
    }
    sketch.addEntity(SketchEntity.line("side", "o", "a"));
    sketch.addEntity(SketchEntity.arc("quarter", "o", "a", "b"));
    sketch.addEntity(SketchEntity.ellipse("oval", "o", "m", 4.0, true));
    sketch.addEntity(SketchEntity.spline("curve", ["s0", "s1", "s2", "s3"], 3));
    sketch.addEntity(SketchEntity.conic("nose", "k0", "k1", "k2", 0.55));
    sketch.addConstraint(SketchConstraint.fixed("fix-o", "o"));
    sketch.addConstraint(SketchConstraint.distance("len", "o", "a", 5.0).asInactive());
    sketch.addConstraint(SketchConstraint.radius("rad", "quarter", 5.0).asReference());

    final encoded = SketchDraftCodec.encode(sketch, 2);
    final decoded = SketchDraftCodec.decode(encoded);
    check(decoded.featureIndex == 2, "feature index preserved");
    final restored = decoded.sketch;
    check(restored.entities().length == 5, "all five entity kinds round-trip");
    final arc = [for (e in restored.entities()) if (e.id == "quarter") e][0];
    check(arc != null && arc.kind == "arc" && arc.second == "a" && arc.third == "b", "arc keeps start and end points");
    final spline = [for (e in restored.entities()) if (e.id == "curve") e][0];
    check(spline != null && spline.kind == "spline" && spline.controls.length == 4 && spline.degree == 3,
      "spline keeps control points and degree");
    final conic = [for (e in restored.entities()) if (e.id == "nose") e][0];
    check(conic != null && conic.kind == "conic" && Math.abs(conic.radius - 0.55) < 1e-9, "conic keeps rho");
    final inactive = [for (c in restored.constraints()) if (c.id == "len") c][0];
    check(inactive != null && inactive.inactive, "inactive flag preserved");
    final refDim = [for (c in restored.constraints()) if (c.id == "rad") c][0];
    check(refDim != null && refDim.reference, "reference flag preserved");
    check(SketchDraftCodec.encode(restored, 2) == encoded, "re-encoding is identical");
  }
}

@:test function sketchDraftCodec():Void SketchDraftCodecTests.run();
