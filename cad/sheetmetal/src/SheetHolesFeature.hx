package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.features.HolesFeature;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;

/**
 * Holes described by `HoleSpec`, cut in the developed blank so the flat pattern carries them. Each hole is found on the walls
 * it passes through when the sheet is evaluated: a wall whose plane its axis crosses square, inside the wall's outline, where
 * one of the hole's cuts spans the wall's whole thickness; that cut's diameter is cut through the wall. A hole that reaches no
 * wall, or that stops inside one (a blind hole or a partial counterbore), cannot be cut in a blank and is an error.
 */
class SheetHolesFeature extends SheetFeature implements SheetGraphEvaluator {
  public final holes:Array<HoleSpec>;

  public function new(public final source:SheetFeature, holes:ReadonlyArray<HoleSpec>) {
    super(source.identityLedger());
    if (holes.length == 0) throw SheetDiagnosis("sheet.no-holes", "A sheet holes feature needs at least one hole");
    for (hole in holes) HolesFeature.validate(hole);
    this.holes = holes.copy();
    setEvaluator(this);
  }

  override public function serializationType():String return "sheet-holes";

  override public function dependencies():Array<FeatureId> return [source.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];

  public function buildSheet(context:EvaluationContext):Sheet {
    final graph = source.sheetForEvaluation(context);
    final folded = graph.evaluate(graph.folded());
    final thickness = graph.thickness();
    final cuts:Array<SheetDevelopedCut> = [];
    for (index in 0...holes.length) {
      final hole = holes[index];
      final name = hole.name ?? 'hole${index + 1}';
      final o = AssemblyFrames.transformPoint(hole.frame, hole.x, hole.y, 0);
      final d = AssemblyFrames.transformVector(hole.frame, 0, 0, 1);
      final centre = Vector(o.x, o.y, o.z);
      final axis = Vector(d.x, d.y, d.z);
      var found = 0;
      for (wall in graph.walls()) {
        final plane = folded.wall(wall.id).plane;
        final along = axis.dot(plane.normal);
        if (Math.abs(Math.abs(along) - 1) > 1e-9) continue;
        // Where the axis crosses the wall's two faces (local z = 0 and z = -thickness), as distances along the hole.
        final z = plane.toLocal(centre).z;
        final s0 = -z / along;
        final s1 = (-thickness - z) / along;
        final low = Math.min(s0, s1);
        final high = Math.max(s0, s1);
        final hit = plane.toLocal(centre.add(axis.scale(s0)));
        if (!wall.outline.contains(Vec2(hit.x, hit.y))) continue;
        var diameter = 0.0;
        var touched = false;
        for (cut in HolesFeature.cuts(hole)) {
          if (cut.to <= low + 1e-9 || cut.from >= high - 1e-9) continue;
          touched = true;
          if (cut.from <= low + 1e-9 && cut.to >= high - 1e-9) diameter = Math.max(diameter, cut.diameter);
        }
        if (!touched) continue;
        if (diameter == 0) {
          throw SheetDiagnosis("sheet.blind-hole",
            "A hole that stops inside a sheet wall cannot be cut in the blank",
            [name, "wall:" + wall.id]);
        }
        final owner = "feature:" + id.toInt() + ":hole:" + name + ":wall:" + wall.id;
        cuts.push(SheetDevelopedCut(wall.id, circle(hit.x, hit.y, diameter / 2, name), owner));
        found++;
      }
      if (found == 0) {
        throw SheetDiagnosis("sheet.hole-misses", "A hole crosses no sheet wall square to it",
          [name]);
      }
    }
    return SheetCutGeometry.applyEdits(graph, [], cuts);
  }

  /** A full circle as two half arcs, named by the hole. */
  static function circle(x:Float, y:Float, radius:Float, name:String):WallOutline {
    final centre = Vec2(x, y);
    return WallOutline([Segment.arc(centre, radius, 0, Math.PI), Segment.arc(centre, radius, Math.PI, Math.PI)],
      null,
      [[name + ":a", name + ":b"]]);
  }
}
