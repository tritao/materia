package materia.cad.parametric.features;

import CadKit;
import materia.cad.Operation;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Subtracts an attached planar profile from a target solid, against the normal of the plane it is drawn on. */
class PocketFeature extends Feature {
  public final depth:Parameter;

  public function new(public final target:Feature, public final profile:Feature, public final mode:String,
      depthValue:Float = 1) {
    super();
    if (mode != "blind" && mode != "through-all") throw ParametricError("pocket mode must be blind or through-all");
    depth = Parameter(this, "pocket.depth", depthValue, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
  }

  public static function blind(target:Feature, profile:Feature, depth:Float):PocketFeature {
    return PocketFeature(target, profile, "blind", depth);
  }

  public static function throughAll(target:Feature, profile:Feature):PocketFeature {
    return PocketFeature(target, profile, "through-all", 1);
  }

  override public function serializationType():String {
    return "pocket";
  }

  override public function dependencies():Array<FeatureId> {
    return [target.id, profile.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [target, profile];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final targetShape = context.shape(target);
    final profileShape = context.shape(profile);
    final normal = profileNormal(context, profileShape);
    final span = projectedSpan(targetShape, normal);
    final margin = Math.max(1e-7 * Math.max(1, span), 1e-7);
    final length = mode == "blind" ? depth.value + margin : span + 2 * margin;
    final start = profileShape.translate(normal.scale(margin).native());
    var tool:Null<Shape> = null;
    try {
      tool = start.extrude(normal.scale(-length).native());
      start.close();
      final operation:Operation = targetShape.cutOperation(tool);
      tool.close();
      return EvaluationResult.fromOperation(operation);
    } catch (error:Exception) {
      start.close();
      tool?.close();
      throw error;
    }
  }

  /** A sketch's own face turns over when it is drawn clockwise, but its workplane does not. */
  private function profileNormal(context:EvaluationContext, shape:Shape):Vector {
    if (profile is ConstrainedSketchFeature) return profile.workplaneForEvaluation(context).normal;
    if (shape.kind() == CadKit.ShapeKind.Face) return Vector.fromNative(shape.faceNormal()).normalized();
    final faces = shape.faces();
    if (faces.count() == 0) throw ParametricError("pocket profile must contain at least one planar face");
    final first = faces.at(0);
    defer first.close();
    final normal = Vector.fromNative(first.normal()).normalized();
    return normal;
  }

  private static function projectedSpan(shape:Shape, direction:Vector):Float {
    final bounds = shape.bounds();
    final minimum = bounds.get_min();
    final maximum = bounds.get_max();
    return Math.abs(direction.x) * (maximum.get_x() - minimum.get_x()) + Math.abs(direction.y)
      * (maximum.get_y() - minimum.get_y()) + Math.abs(direction.z) * (maximum.get_z() - minimum.get_z());
  }
}
