package materia.cad.parametric.features;

import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.ir.PartFeatureSemantics.ResolvedThreadSpec;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureGraph;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.HxonThreadAttributes;
import materia.cad.parametric.ParametricError;
import materia.cad.threads.ThreadSpec;
import std.collections.ReadonlyArray;

/**
 * Parametric physical 3D (or cosmetic pass-through) helical thread feature evaluated natively in
 * OCCT through the shared FeatureGraph axis-locked `SWEEP` groove cutter (zero duplicated thread
 * geometry math between OCCT and Manifold).
 */
class ThreadFeature extends Feature {
  public final axis:Vector;
  public final xAxis:Null<Vector>;

  /**
   * A cosmetic thread with `mark` puts it on the faces of `target` it runs on (`HxonThreadAttributes.markCylinders`).
   */
  public function new(public final spec:ResolvedThreadSpec, public final origin:Vector, axis:Vector, xAxis:Null<Vector>,
      public final target:Null<Feature> = null, public final mark:Null<ThreadSpec> = null) {
    super();
    if (spec.cosmetic && target == null) {
      throw ParametricError("cosmetic thread feature requires a target solid");
    }
    if (mark != null && !spec.cosmetic) throw ParametricError("only a cosmetic thread marks its faces");
    this.axis = axis.normalized();
    this.xAxis = xAxis?.normalized();
  }

  override public function serializationType():String return "thread";

  override public function dependencies():Array<FeatureId> {
    final t = target;
    return t == null ? [] : [t.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    final t = target;
    return t == null ? [] : [t];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    if (spec.cosmetic) {
      final shape = context.shape(target ?? throw ParametricError("cosmetic thread missing target solid"));
      final attribute = mark;
      if (attribute == null) return EvaluationResult.fromOperation(Location(Plane.XY()).applyOperation(shape));
      return EvaluationResult.fromShape(HxonThreadAttributes.markCylinders(shape, attribute, {
        origin: origin,
        axis: axis,
        length: spec.length,
        majorDiameter: spec.majorDiameter,
        minorDiameter: spec.minorDiameter
      })
        ?? throw ParametricError('cosmetic thread ${attribute.designation} has no coaxial cylindrical face of its size'));
    }
    final xa = xAxis;
    final program = switch FeatureGraphProgram.buildThreadToolProgram(spec, {x: origin.x, y: origin.y, z: origin.z},
      {x: axis.x, y: axis.y, z: axis.z}, xa == null ? null : {x: xa.x, y: xa.y, z: xa.z}) {
        case Ok(p): p;
        case Err(e): throw ParametricError(e);
      };
    return EvaluationResult.fromShape(FeatureGraph.executeShape(program));
  }
}
