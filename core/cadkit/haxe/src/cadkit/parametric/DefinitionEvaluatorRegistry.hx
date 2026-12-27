package cadkit.parametric;

import cadkit.Shape;

/** Registry boundary that lets higher-level packages provide definition recipes. */
class DefinitionEvaluatorRegistry {
  /** Guards both maps. Held only to look up or add: an evaluator runs, and may look up others, without it. */
  @:processWide("guards both registries")
  static final lock = new std.thread.Mutex();
  @:processWide("the recipes the program links, under lock")
  static final evaluators:Map<String, DefinitionEvaluator> =
    new Map();
  @:processWide("the recipes the program links, under lock")
  static final connectorEvaluators:Map<String, DefinitionConnectorEvaluator> = new Map();

  public static function register(recipe:String,
      evaluator:DefinitionEvaluator,
      ?connectors:DefinitionConnectorEvaluator):Void {
    if (recipe == null
      || recipe.trim() == "") {
      throw new ParametricError("definition recipe name must not be empty");
    }
    if (evaluator == null) throw new ParametricError("definition evaluator must not be null");
    lock.acquire();
    defer lock.release();
    var existing = evaluators.get(recipe);
    if (existing == evaluator) {
      if (connectors != null) {
        var previous = connectorEvaluators.get(recipe);
        if (previous == null) connectorEvaluators.set(recipe, connectors);
        else if (previous != connectors)
          throw new ParametricError("definition connector evaluator is already registered: " + recipe);
      }
      return;
    }
    if (existing != null) throw new ParametricError("definition evaluator is already registered: " + recipe);
    evaluators.set(recipe, evaluator);
    if (connectors != null) connectorEvaluators.set(recipe, connectors);
  }

  public static function isRegistered(recipe:String):Bool return evaluatorOf(recipe) != null;

  static function evaluatorOf(recipe:String):Null<DefinitionEvaluator> {
    lock.acquire();
    defer lock.release();
    return evaluators.get(recipe);
  }

  static function connectorEvaluatorOf(recipe:String):Null<DefinitionConnectorEvaluator> {
    lock.acquire();
    defer lock.release();
    return connectorEvaluators.get(recipe);
  }

  /** A document's own binding replaces the whole registered pair, including an absent connector evaluator. */
  static function connectorsFor(definition:Definition):Null<DefinitionConnectorEvaluator> {
    var bound = definition.document.localEvaluators.get(definition.recipe);
    return bound?.connectors ?? connectorEvaluatorOf(definition.recipe);
  }

  public static function connector(definition:Definition, instance:InstanceElement, output:String):Placement {
    var evaluator = connectorsFor(definition);
    if (evaluator
      == null) {
      throw new ParametricError("definition recipe has no connector evaluator: " + definition.recipe);
    }
    if (!evaluator.connectorNames(definition,
      instance).contains(output)) {
      throw new ParametricError("unknown instance connector: " + output);
    }
    return evaluator.connector(definition, instance, output);
  }

  public static function connectorNames(definition:Definition, instance:InstanceElement):Array<String> {
    var evaluator = connectorsFor(definition);
    return evaluator?.connectorNames(definition, instance) ?? [];
  }

  public static function evaluate(definition:Definition, instance:InstanceElement, output:String):Shape {
    if (definition.subgraph != null) return new FeatureSubgraphEvaluator().evaluate(definition, instance, output);
    var evaluator = definition.document.boundEvaluator(definition.recipe);
    if (evaluator == null) evaluator = evaluatorOf(definition.recipe);
    if (evaluator == null) throw new ParametricError("unsupported definition recipe: " + definition.recipe);
    return evaluator.evaluate(definition, instance, output);
  }
}
