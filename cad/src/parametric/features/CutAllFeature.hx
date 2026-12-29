package materia.cad.parametric.features;

import materia.cad.modeling.Part;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/**
 * `target` less several tools in one step. The tools may overlap each other (a bore and the slit that opens it): they go to
 * one native multi-tool cut, which intersects every tool with the target and with each other, unlike one boolean against a
 * compound of tools. In the history the tools are this step's sub-steps.
 */
class CutAllFeature extends Feature {
  public final tools:Array<Feature>;

  public function new(public final target:Feature, tools:Array<Feature>) {
    super();
    if (tools.length == 0) throw ParametricError("a cut needs at least one tool");
    this.tools = tools.copy();
  }

  override public function serializationType():String return "cut-all";

  override public function dependencies():Array<FeatureId> return [target.id].concat([for (tool in tools) tool.id]);

  override public function dependencyFeatures():ReadonlyArray<Feature> return [target].concat(tools);

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final body = Part(context.shape(target).cloneShape());
    final cutters:Array<Part> = [];
    defer {
      body.close();
      for (c in cutters) c.close();
    }
    for (tool in tools) cutters.push(Part(context.shape(tool).cloneShape()));
    final cut = body.subtractAll(cutters);
    defer cut.close();
    return EvaluationResult.fromShape(cut.shape.cloneShape());
  }
}
