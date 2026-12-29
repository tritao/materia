package materia.cad.parametric.features;

import CadKit;
import materia.cad.Shape;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** A compound of individually identified Boolean tools. */
class ToolCollectionFeature extends Feature {
  public final tools:Array<Feature>;
  public final labels:Array<String>;

  public function new(tools:Array<Feature>, labels:Array<String>) {
    super();
    if (tools.length == 0 || tools.length
      != labels.length) {
      throw ParametricError("tool collection requires matching nonempty tools and labels");
    }
    this.tools = tools.copy();
    this.labels = labels.copy();
    final seen = Map<String, Bool>();
    for (label in labels) {
      if (label == null || label.trim() == ""
        || seen.exists(label)) {
        throw ParametricError("tool collection labels must be unique and nonempty");
      }
      seen.set(label, true);
    }
  }

  override public function serializationType():String return "tool-collection";

  override public function dependencies():Array<FeatureId> return [for (tool in tools) tool.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return tools;

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final copies:Array<Shape> = [];
    defer {
      for (copy in copies) copy.close();
    }
    for (tool in tools) copies.push(context.shape(tool).cloneShape());
    final result = EvaluationResult.fromShape(Shape.compound(copies));
    return result;
  }
}
