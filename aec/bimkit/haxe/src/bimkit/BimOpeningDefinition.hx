package bimkit;

import cadkit.parametric.Definition;
import cadkit.parametric.DefinitionInput;
import cadkit.parametric.DefinitionOutput;
import cadkit.parametric.Document;
import cadkit.parametric.Feature;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.QuantityKind;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.PlaceFeature;

/** Minimal CadKit subgraph factories for basic rectangular window and door types. */
internal class BimOpeningDefinition {
  public static function window(document:Document, name:String, width:Float, height:Float,
      frameThickness:Float, depth:Float):Definition {
    return build(document, name, width, height, depth, frameThickness, BimSchema.WindowType, BimSchema.Window);
  }

  public static function door(document:Document, name:String, width:Float, height:Float, depth:Float):Definition {
    return build(document, name, width, height, depth, null, BimSchema.DoorType, BimSchema.Door);
  }

  static function build(document:Document, name:String, width:Float, height:Float, depth:Float,
      frameThickness:Null<Float>, definitionClass:String, elementClass:String):Definition {
    var transaction = document.hasActiveTransaction() ? null : document.beginTransaction();
    var graph = new Document(null, false);
    try {
      var outer = graph.add(BlockFeature.corner(width, depth, height));
      var bindings = new Map<String, String>();
      var inputs:Array<DefinitionInput> = [
        new DefinitionInput("width", ParameterKind.Length, "mm", width),
        new DefinitionInput("height", ParameterKind.Length, "mm", height)
      ];
      bindInput(graph, bindings, "width", width, outer.x);
      bindInput(graph, bindings, "height", height, outer.z);

      var body:Feature = outer;
      if (frameThickness != null) {
        var cavity = graph.add(BlockFeature.corner(width - 2 * frameThickness, depth + 2, height - 2 * frameThickness));
        var positionedCavity = graph.add(PlaceFeature.offset(cavity, frameThickness, -1, frameThickness));
        body = graph.add(new BooleanFeature(outer, positionedCavity, BooleanOperation.Cut));
        bindInput(graph, bindings, "frameThickness", frameThickness, positionedCavity.x);
        graph.parameter("frameThickness").bind(positionedCavity.z);
        inputs.push(new DefinitionInput("frameThickness", ParameterKind.Length, "mm", frameThickness));
        bindInput(graph, bindings, "depth", depth, outer.y);
        inputs.push(new DefinitionInput("depth", ParameterKind.Length, "mm", depth));
        graph.defineTypedParameter("cut.overlap", 1, QuantityKind.Length, "mm");
        bindExpression(graph, "cavity.width", "width - 2 * frameThickness", cavity.x);
        bindExpression(graph, "cavity.height", "height - 2 * frameThickness", cavity.z);
        bindExpression(graph, "cavity.depth", "depth + 2 * cut.overlap", cavity.y);
        bindExpression(graph, "cavity.y", "-cut.overlap", positionedCavity.y);
      } else {
        bindInput(graph, bindings, "depth", depth, outer.y);
        inputs.push(new DefinitionInput("depth", ParameterKind.Length, "mm", depth));
        graph.defineTypedParameter("cut.overlap", 1, QuantityKind.Length, "mm");
      }

      var openingBox = graph.add(BlockFeature.corner(width, depth + 2, height));
      var opening = graph.add(PlaceFeature.offset(openingBox, 0, -1, 0));
      graph.parameter("width").bind(openingBox.x);
      graph.parameter("height").bind(openingBox.z);
      bindExpression(graph, "opening.depth", "depth + 2 * cut.overlap", openingBox.y);
      bindExpression(graph, "opening.y", "-cut.overlap", opening.y);

      var outputFeatures = new Map<String, Int>();
      outputFeatures.set("body", body.id.toInt());
      outputFeatures.set("opening", opening.id.toInt());
      var definition = document.createSubgraphDefinition(name,
        graph,
        inputs,
        [
          new DefinitionOutput("body", DefinitionOutput.Geometry),
          new DefinitionOutput("opening", DefinitionOutput.Tool)
        ],
        bindings,
        outputFeatures);
      definition.setProperty(TypedProperty.token("bim.class", definitionClass, BimSchema.DefinitionClass));
      definition.setProperty(TypedProperty.token("bim.element-class", elementClass, BimSchema.ElementClass));
      graph.close();
      if (transaction != null) transaction.commit();
      return definition;
    } catch (error:Exception) {
      graph.close();
      if (transaction != null) transaction.cancel();
      throw error;
    }
  }

  static function bindInput(graph:Document, bindings:Map<String, String>, name:String, value:Float,
      parameter:Parameter):Void {
    var named = graph.defineTypedParameter(name, value, QuantityKind.Length, "mm");
    named.bind(parameter);
    bindings.set(name, name);
  }

  static function bindExpression(graph:Document, name:String, expression:String, parameter:Parameter):Void {
    graph.defineExpression(name, QuantityKind.Length, "mm", expression).bind(parameter);
  }
}
