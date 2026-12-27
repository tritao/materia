package cadkit.parametric.features;
import cadkit.modeling.Plane;
import cadkit.modeling.Sketch;
import cadkit.modeling.Vector;
import cadkit.parametric.ElementReference;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.ParametricError;
import cadkit.parametric.ReferencePlaneElement;

class DatumSketchFeature extends Feature {
  public final profile:String;
  public final datum:ElementReference;
  public var offset:Parameter {
    get return parameter("datum-sketch.offset");
  }
  public var width:Parameter {
    get return parameter("datum-sketch.width");
  }
  public var height:Parameter {
    get return parameter("datum-sketch.height");
  }
  public function new(profile:String, width:Float, height:Float, datum:ElementReference, offset:Float = 0) {
    super();
    this.profile = profile;
    this.datum = datum;
    new Parameter(this, "datum-sketch.offset", offset, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    new Parameter(this, "datum-sketch.width", width, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    new Parameter(this, "datum-sketch.height", height, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
  }
  override public function serializationType():String return "datum-sketch";
  override public function datumDependencies():Array<String> return [datum.elementId.value];
  override public function elementReferences():Array<ElementReference> return [datum];
  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var element = context.owner().resolveElement(datum);
    var plane:Plane;
    if (element.kind == "level") {
      plane = new Plane(new Vector(0, 0,
        context.owner().levelElevation(datum) + offset.value),
        Vector.X(),
        Vector.Z());
    }
    else if (element is ReferencePlaneElement) {
      plane = new Plane(element.plane.origin.add(element.plane.normal.scale(offset.value)),
        element.plane.xDirection,
        element.plane.normal);
    } else {
      throw new ParametricError("datum sketch requires a level or reference-plane");
    }
    var sketch = profile == "rectangle" ? Sketch.rectangle(width.value,
      height.value, plane) : profile == "circle" ? Sketch.circle(width.value,
      plane) : Sketch.slot(width.value,
      height.value,
      plane);
    defer sketch.close();
    return EvaluationResult.fromShape(sketch.shape.cloneShape());
  }
}
