package materia.cad.parametric.features;

import materia.cad.ir.PartFeatureSemantics;
import materia.cad.ir.PartFeatureSemantics.ResolvedSketchPrimitive2D;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;

/** Serializable profile primitive. Use BooleanFeature or sketch cutouts for holes and combined regions.
 * Rectangle/slot use width and height; circle uses width as its radius; rounded-rectangle adds a corner radius;
 * polygon and ellipse use resolved single-source `PartFeatureSemantics` specifications.
 */
class SketchFeature extends Feature {
  public final plane:Plane;
  public var width:Parameter {
    get return parameter("sketch.width");
  }
  public var height:Parameter {
    get return parameter("sketch.height");
  }
  /** Only the rounded-rectangle profile has a corner radius. */
  public final radius:Null<Parameter>;
  /** Optional rich primitive specification (rotated/endpoint slot, regular polygon, ellipse, etc.). */
  public final primitiveSpec:Null<ResolvedSketchPrimitive2D>;
  /** Optional inner cutout primitives authored inside this sketch block. */
  public final cutoutSpecs:Array<ResolvedSketchPrimitive2D>;

  public function new(public final profile:String, widthValue:Float, heightValue:Float = 1, ?plane:Plane,
      radiusValue:Float = 0, ?primitiveSpec:ResolvedSketchPrimitive2D,
      ?cutoutSpecs:Array<ResolvedSketchPrimitive2D>) {
    super();
    if (profile != "rectangle" && profile != "circle" && profile != "slot"
      && profile != "rounded-rectangle" && profile != "polygon" && profile != "ellipse") {
      throw ParametricError("unsupported sketch profile: " + profile);
    }
    this.plane = plane ?? Plane.XY();
    this.primitiveSpec = primitiveSpec;
    this.cutoutSpecs = cutoutSpecs != null ? cutoutSpecs.copy() : [];
    Parameter(this, "sketch.width", widthValue, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "sketch.height", heightValue, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    radius = profile == "rounded-rectangle"
      ? Parameter(this, "sketch.radius", radiusValue, 0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length) : null;
  }

  /** Effective single-source outer primitive reflecting current live parameter values. */
  public function resolvedPrimitive():ResolvedSketchPrimitive2D {
    if (primitiveSpec != null) return primitiveSpec;
    return switch profile {
      case "rectangle":
        PrimRect(0.0, 0.0, width.value, height.value, 0.0);
      case "rounded-rectangle":
        final corner = radius?.value ?? 0.0;
        corner <= 1e-9
          ? PrimRect(0.0, 0.0, width.value, height.value, 0.0)
          : PrimRoundedRect(0.0, 0.0, width.value, height.value, corner, 0.0);
      case "circle":
        PrimCircle(0.0, 0.0, width.value);
      case "slot":
        PrimSlot(PartFeatureSemantics.ResolvedSlot2D(0.0, 0.0, width.value, height.value, 0.0,
          width.value <= height.value + 1e-9));
      default:
        throw ParametricError('sketch profile "$profile" requires a resolved primitive specification');
    };
  }

  override public function serializationType():String {
    return "sketch";
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var sketch:Sketch;
    if (primitiveSpec != null || cutoutSpecs.length > 0) {
      sketch = Sketch.fromPrimitive(resolvedPrimitive(), cutoutSpecs, plane);
    } else if (profile == "rectangle") {
      sketch = Sketch.rectangle(width.value, height.value, plane);
    } else if (profile == "rounded-rectangle") {
      final corner = radius;
      if (corner == null) throw ParametricError("rounded rectangle has no radius");
      sketch = Sketch.roundedRectangle(width.value, height.value, corner.value, plane);
    } else if (profile == "circle") {
      sketch = Sketch.circle(width.value, plane);
    } else {
      sketch = Sketch.slot(width.value, height.value, plane);
    }
    defer sketch.close();
    final result = EvaluationResult.fromShape(sketch.shape.cloneShape());
    return result;
  }
}
