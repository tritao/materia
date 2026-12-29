package materia.cad.sheetmetal;

import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Sheet cut consuming a primitive `SketchFeature` (slot, polygon, ellipse, circle, rect) or `ProfileFeature`. */
class SheetSketchCutFeature extends SheetFeature implements SheetGraphEvaluator {
  public function new(public final source:SheetFeature, public final profile:Feature,
      public final wall:Int, public final side:SheetSide = A) {
    super(source.identityLedger());
    if (wall <= 0) throw SheetDiagnosis("sheet.missing-wall", "A sheet cut requires a positive wall identity");
    if (!(profile is SketchFeature || profile is ProfileFeature)) {
      throw SheetDiagnosis("sheet.cut-plane",
        "SheetSketchCutFeature requires a SketchFeature or ProfileFeature");
    }
    setEvaluator(this);
  }

  override public function dependencies():Array<FeatureId> return [source.id, profile.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [source, profile];

  override public function serializationType():String return "sheet-sketch-cut";

  public function buildSheet(context:EvaluationContext):Sheet {
    final graph = source.sheetForEvaluation(context);
    final placement = graph.evaluate(graph.folded()).wall(wall).plane;
    final outline:WallOutline = if (profile is SketchFeature) {
      final sf:SketchFeature = profile;
      if (Math.abs(sf.plane.normal.dot(placement.normal)) < 1 - 1e-9) {
        throw SheetDiagnosis("sheet.cut-plane", "Cut sketch is not parallel to the selected wall", ["wall:" + wall]);
      }
      SheetProfile.fromPrimitive(sf.resolvedPrimitive(), sf.cutoutSpecs, sf.plane, placement);
    } else if (profile is ProfileFeature) {
      final pf:ProfileFeature = profile;
      if (Math.abs(pf.plane.normal.dot(placement.normal)) < 1 - 1e-9) {
        throw SheetDiagnosis("sheet.cut-plane", "Cut profile is not parallel to the selected wall", ["wall:" + wall]);
      }
      SheetProfile.fromProfileFeature(pf, placement);
    } else {
      throw SheetDiagnosis("sheet.cut-plane", "Unsupported sheet cut profile feature", ["wall:" + wall]);
    };
    return SheetCutGeometry.apply(graph, wall, outline, "feature:" + id.toInt() + ":cut");
  }
}
