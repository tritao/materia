package materia.cad.parametric;

import materia.assembly.AssemblyRecord.AssemblyConnector;
import materia.cad.Shape;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Evaluates nested assembly instances from their scoped child instances. */
class AssemblyMemberEvaluator implements DefinitionEvaluator implements DefinitionConnectorEvaluator {
  public static inline final RECIPE:String = "cadkit.assembly-member";
  public static inline final NESTED_RECIPE:String = "cadkit.assembly-nested";
  static final shared = AssemblyMemberEvaluator();

  /** Safe to call again, from any thread: it registers the same evaluator each time. */
  public static function register():Void {
    DefinitionEvaluatorRegistry.register(RECIPE, shared, shared);
    DefinitionEvaluatorRegistry.register(NESTED_RECIPE, shared, shared);
  }

  public function new() {}

  public function evaluate(definition:Definition, instance:InstanceElement, output:String):Shape {
    if (definition.recipe != NESTED_RECIPE) return Shape.box(0.001, 0.001, 0.001);
    final scopeProperty = definition.property("cadkit.assembly.subdefinition");
    final ownerProperty = instance.property("cadkit.assembly.owner");
    if (scopeProperty == null || ownerProperty == null) return Shape.box(0.001, 0.001, 0.001);
    final scope = scopeProperty.value.asString();
    final owner = ownerProperty.value.asReference();
    var result:Null<Shape> = null;
    try {
      for (element in instance.document.allElements()) {
        if (element is InstanceElement) {
          final childScope = element.property("cadkit.assembly.scope");
          final childOwner = element.property("cadkit.assembly.owner");
          if (childScope == null || childOwner == null || childScope.value != scope) continue;
          final reference = childOwner.value.asReference();
          if (reference.documentId != owner.documentId || reference.targetId != owner.targetId) continue;
          final childDefinition = instance.document.definition(element.definitionId);
          final geometry = instance.document.definitionOutput(element, childDefinition.primaryGeometryOutput().name);
          final placed = element.localPlacement.location.apply(geometry);
          if (result == null) {
            result = placed;
          }
          else {
            var combined:Shape;
            try combined = result.fuse(placed) catch (error:Exception) {
              placed.close();
              throw error;
            }
            result.close();
            placed.close();
            result = combined;
          }
        }
      }
      if (result == null) throw ParametricError('nested assembly "$scope" has no child instances');
      return result;
    } catch (error:Exception) {
      result?.close();
      throw error;
    }
  }

  public function connectorNames(definition:Definition,
      instance:InstanceElement):Array<String> return [for (connector in connectors(definition)) connector.name];

  public function connector(definition:Definition, instance:InstanceElement, output:String):Placement {
    for (candidate in connectors(definition)) {
      if (candidate.name
        == output) {
        return PlacementFrames.fromAssemblyFrame(candidate.frame);
      }
    }
    throw 'Unknown assembly connector "$output"';
  }

  static function connectors(definition:Definition):Array<AssemblyConnector> {
    final property = definition.property("cadkit.assembly.connectors");
    if (property == null) return [];
    final encoded = property.value.asString();
    return switch JsonWire.decode<Array<AssemblyConnector>>(encoded) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
  }
}
