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
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/**
 * Parametric physical 3D (or cosmetic pass-through) helical thread feature evaluated natively in
 * OCCT through the shared FeatureGraph axis-locked `SWEEP` groove cutter (zero duplicated thread
 * geometry math between OCCT and Manifold).
 */
class ThreadFeature extends Feature {
  public final axis:Vector;
  public final xAxis:Null<Vector>;

  public function new(public final spec:ResolvedThreadSpec, public final origin:Vector, axis:Vector, xAxis:Null<Vector>,
      public final target:Null<Feature> = null) {
    super();
    if (spec.cosmetic && target == null) {
      throw ParametricError("cosmetic thread feature requires a target solid");
    }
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
      final t = target ?? throw ParametricError("cosmetic thread missing target solid");
      return EvaluationResult.fromOperation(Location(Plane.XY()).applyOperation(context.shape(t)));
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
