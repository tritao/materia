package materia.cad.parametric;

import materia.cad.Shape;

/** Evaluates a reusable definition from its authored feature graph and named ports. */
class FeatureSubgraphEvaluator implements DefinitionEvaluator {
  public function new() {}

  public function evaluate(definition:Definition, instance:InstanceElement, output:String):Shape {
    final subgraph = definition.subgraph;
    if (subgraph == null) throw ParametricError("feature subgraph definition has no graph: " + definition.name);
    definition.output(output);
    final graph = DocumentCodec.decode(subgraph.graph, true, false);
    var result:Null<Shape> = null;
    try {
      for (input in definition.inputs()) {
        final parameter = graph.parameter(subgraph.parameterName(input.name));
        if (parameter.kind != input.kind)
          throw ParametricError("definition input type no longer matches subgraph parameter: " + input.name);
        final value = UnitConversion.fromCanonical(instance.resolved(input.name), parameter.kind, parameter.unit);
        parameter.set(value, parameter.unit);
      }
      graph.recompute();
      final feature = graph.featureById(subgraph.featureId(output));
      if (feature == null
        || !feature.active) {
        throw ParametricError("definition output feature is missing or inactive: " + output);
      }
      final shape = feature.currentShape();
      if (shape == null) throw ParametricError("definition output has not produced geometry: " + output);
      final cloned = shape.cloneShape();
      result = cloned;
      graph.close();
      return cloned;
    } catch (error:Exception) {
      graph.close();
      result?.close();
      throw error;
    }
  }
}
