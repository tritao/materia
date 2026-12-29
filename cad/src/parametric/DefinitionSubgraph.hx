package materia.cad.parametric;

/** Serialized authored feature graph and the input/output ports exposed by a reusable definition. */
class DefinitionSubgraph {
  private final inputBindings:Map<String, String>;
  private final outputFeatureIds:Map<String, Int>;

  public function new(public final graph:String, inputBindings:Map<String, String>, outputFeatureIds:Map<String, Int>) {
    if (graph == null || graph.trim()
      == "") {
      throw ParametricError("definition subgraph must contain an encoded document");
    }
    this.inputBindings = Map();
    this.outputFeatureIds = Map();
    for (name => value in inputBindings) this.inputBindings.set(name, value);
    for (name => value in outputFeatureIds) this.outputFeatureIds.set(name, value);
  }

  public function parameterName(input:String):String {
    final result = inputBindings.get(input);
    if (result == null) throw ParametricError("definition subgraph has no binding for input: " + input);
    return result;
  }

  public function featureId(output:String):Int {
    final result = outputFeatureIds.get(output);
    if (result == null) throw ParametricError("definition subgraph has no feature for output: " + output);
    return result;
  }

  public function inputNames():Array<String> {
    final result = [for (name in inputBindings.keys()) name];
    std.Comparison.sort(result);
    return result;
  }

  public function outputNames():Array<String> {
    final result = [for (name in outputFeatureIds.keys()) name];
    std.Comparison.sort(result);
    return result;
  }
}
