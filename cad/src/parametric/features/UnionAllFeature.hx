package materia.cad.parametric.features;

import materia.cad.Shape;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/**
 * Several solids fused into one in a single step. Fused as a balanced tree, so each boolean joins two halves of similar size
 * (as `Part.fuseAll` does), instead of growing one result through every step.
 */
class UnionAllFeature extends Feature {
  public final parts:Array<Feature>;

  /** Merge coplanar faces at construction seams after the final union. */
  public final refine:Bool;

  public function new(parts:Array<Feature>, refine:Bool = false) {
    super();
    if (parts.length < 2) throw ParametricError("union needs at least two solids");
    this.parts = parts.copy();
    this.refine = refine;
  }

  override public function serializationType():String return "union-all";

  override public function dependencies():Array<FeatureId> return [for (part in parts) part.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return parts;

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final fused = fuseRange(context, 0, parts.length);
    if (!refine) return EvaluationResult.fromShape(fused);
    defer fused.close();
    return EvaluationResult.fromShape(fused.refined());
  }

  function fuseRange(context:EvaluationContext, from:Int, to:Int):Shape {
    if (to - from == 1) return context.shape(parts[from]).cloneShape();
    final middle = from + ((to - from) >> 1);
    final left = fuseRange(context, from, middle);
    var right:Null<Shape> = null;
    try {
      right = fuseRange(context, middle, to);
      final result = left.fuse(right);
      left.close();
      right.close();
      return result;
    } catch (error:Exception) {
      left.close();
      right?.close();
      throw error;
    }
  }
}
