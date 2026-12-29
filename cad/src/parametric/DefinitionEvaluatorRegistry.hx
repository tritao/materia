package materia.cad.parametric;

import materia.cad.Shape;
import std.thread.Guarded;

private class DefinitionEvaluatorStore {
  public final evaluators:Map<String, DefinitionEvaluator> = Map();
  public final connectorEvaluators:Map<String, DefinitionConnectorEvaluator> = Map();

  public function new() {}
}

/** Registry boundary that lets higher-level packages provide definition recipes. */
class DefinitionEvaluatorRegistry {
  /** Guards both maps. Held only to look up or add: an evaluator runs, and may look up others, without it. */
  @:processWide("the recipes the program links, guarded")
  static final registry = Guarded(DefinitionEvaluatorStore());

  public static function register(recipe:String,
      evaluator:DefinitionEvaluator,
      ?connectors:DefinitionConnectorEvaluator):Void {
    if (recipe == null
      || recipe.trim() == "") {
      throw ParametricError("definition recipe name must not be empty");
    }
    if (evaluator == null) throw ParametricError("definition evaluator must not be null");
    registry.withVoid(store -> {
      final existing = store.evaluators.get(recipe);
      if (existing == evaluator) {
        if (connectors != null) {
          final previous = store.connectorEvaluators.get(recipe);
          if (previous == null) store.connectorEvaluators.set(recipe, connectors);
          else if (previous != connectors)
            throw ParametricError("definition connector evaluator is already registered: " + recipe);
        }
        return;
      }
      if (existing != null) throw ParametricError("definition evaluator is already registered: " + recipe);
      store.evaluators.set(recipe, evaluator);
      if (connectors != null) store.connectorEvaluators.set(recipe, connectors);
    });
  }

  public static function isRegistered(recipe:String):Bool return evaluatorOf(recipe) != null;

  static function evaluatorOf(recipe:String):Null<DefinitionEvaluator>
    return registry.with(store -> store.evaluators.get(recipe));

  static function connectorEvaluatorOf(recipe:String):Null<DefinitionConnectorEvaluator>
    return registry.with(store -> store.connectorEvaluators.get(recipe));

  /** A document's own binding replaces the whole registered pair, including an absent connector evaluator. */
  static function connectorsFor(definition:Definition):Null<DefinitionConnectorEvaluator> {
    final bound = definition.document.localEvaluators.get(definition.recipe);
    return bound?.connectors ?? connectorEvaluatorOf(definition.recipe);
  }

  public static function connector(definition:Definition, instance:InstanceElement, output:String):Placement {
    final evaluator = connectorsFor(definition);
    if (evaluator
      == null) {
      throw ParametricError("definition recipe has no connector evaluator: " + definition.recipe);
    }
    if (!evaluator.connectorNames(definition,
      instance).contains(output)) {
      throw ParametricError("unknown instance connector: " + output);
    }
    return evaluator.connector(definition, instance, output);
  }

  public static function connectorNames(definition:Definition, instance:InstanceElement):Array<String> {
    final evaluator = connectorsFor(definition);
    return evaluator?.connectorNames(definition, instance) ?? [];
  }

  public static function evaluate(definition:Definition, instance:InstanceElement, output:String):Shape {
    if (definition.subgraph != null) return FeatureSubgraphEvaluator().evaluate(definition, instance, output);
    var evaluator = definition.document.boundEvaluator(definition.recipe);
    if (evaluator == null) evaluator = evaluatorOf(definition.recipe);
    if (evaluator == null) throw ParametricError("unsupported definition recipe: " + definition.recipe);
    return evaluator.evaluate(definition, instance, output);
  }
}
