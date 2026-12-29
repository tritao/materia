package materia.cad.parametric.features;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.ReferencePlaneElement;

class DatumSketchFeature extends Feature {
  public var offset:Parameter {
    get return parameter("datum-sketch.offset");
  }
  public var width:Parameter {
    get return parameter("datum-sketch.width");
  }
  public var height:Parameter {
    get return parameter("datum-sketch.height");
  }
  public function new(public final profile:String, width:Float, height:Float, public final datum:ElementReference,
      offset:Float = 0) {
    super();
    Parameter(this, "datum-sketch.offset", offset, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this, "datum-sketch.width", width, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "datum-sketch.height", height, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
  }
  override public function serializationType():String return "datum-sketch";
  override public function datumDependencies():Array<String> return [datum.elementId.value];
  override public function elementReferences():Array<ElementReference> return [datum];
  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final element = context.owner().resolveElement(datum);
    var plane:Plane;
    if (element.kind == "level") {
      plane = Plane(Vector(0, 0,
        context.owner().levelElevation(datum) + offset.value),
        Vector.X(),
        Vector.Z());
    }
    else if (element is ReferencePlaneElement) {
      plane = Plane(element.plane.origin.add(element.plane.normal.scale(offset.value)),
        element.plane.xDirection,
        element.plane.normal);
    } else {
      throw ParametricError("datum sketch requires a level or reference-plane");
    }
    final sketch = if (profile == "rectangle") Sketch.rectangle(width.value,
      height.value, plane) else if (profile == "circle") Sketch.circle(width.value,
      plane) else Sketch.slot(width.value,
      height.value,
      plane);
    defer sketch.close();
    return EvaluationResult.fromShape(sketch.shape.cloneShape());
  }
}
