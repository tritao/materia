package materia.cad.parametric.features;

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.ReferencePlaneElement;
import std.collections.ReadonlyArray;

/**
 * A solid moved rigidly from its own frame into a frame: the frame's origin is three length parameters (bindable to named
 * parameters, so dimensions can drive where a body sits), its orientation exact x-direction and normal vectors.
 *
 * With a datum (a reference-plane element), the frame is relative to the datum, and moving the datum moves the solid.
 * Orientation is stored as vectors, not angles: machine placements are mostly exact axis permutations, and an angle round
 * trip would put floating-point error into geometry that must match its source exactly.
 */
class PlaceFeature extends Feature {
  public var x:Parameter {
    get return parameter("place.x");
  }
  public var y:Parameter {
    get return parameter("place.y");
  }
  public var z:Parameter {
    get return parameter("place.z");
  }
  public final xDirection:Vector;
  public final normal:Vector;
  public final datum:Null<ElementReference>;

  public function new(public final source:Feature, frame:Plane, ?datum:ElementReference) {
    super();
    // Plane has normalised the axes and checked they are perpendicular.
    xDirection = frame.xDirection;
    normal = frame.normal;
    this.datum = datum;
    Parameter(this, "place.x", frame.origin.x, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this, "place.y", frame.origin.y, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this, "place.z", frame.origin.z, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
  }

  /** `source` moved by (`x`, `y`, `z`) without turning. */
  public static function offset(source:Feature, x:Float, y:Float, z:Float):PlaceFeature
    return PlaceFeature(source, Plane(Vector(x, y, z), Vector.X(), Vector.Z()));

  override public function serializationType():String return "place";

  override public function dependencies():Array<FeatureId> return [source.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];

  override public function datumDependencies():Array<String> return datum == null ? [] : [datum.elementId.value];

  override public function elementReferences():Array<ElementReference> return datum == null ? [] : [datum];

  /** The frame relative to the datum (or the document when there is none). */
  public function frame():Plane return Plane(Vector(x.value, y.value, z.value), xDirection, normal);

  /** The frame in document coordinates. */
  public function worldFrame(context:EvaluationContext):Plane {
    final local = Location(frame());
    if (datum == null) return local.plane;
    final element = context.owner().resolveElement(datum, "reference-plane");
    final reference = element as? ReferencePlaneElement;
    if (reference == null) throw ParametricError("place datum must be a reference plane");
    return Location(reference.plane).compose(local).plane;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult
    return EvaluationResult.fromOperation(Location(worldFrame(context)).applyOperation(context.shape(source)));
}
