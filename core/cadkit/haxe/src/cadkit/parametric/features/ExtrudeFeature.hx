package cadkit.parametric.features;

import CadKit;
import cadkit.Geometry;
import cadkit.Operation;
import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import std.collections.ReadonlyArray;

/** Sweeps a face or wire feature by a translation vector, with optional wall draft angle (radians). */
class ExtrudeFeature extends Feature {
  public final source:Feature;
  public var x:Parameter {
    get return parameter("extrude.x");
  }
  public var y:Parameter {
    get return parameter("extrude.y");
  }
  public var z:Parameter {
    get return parameter("extrude.z");
  }
  public final amount:Null<Parameter>;
  public var draft:Parameter {
    get return parameter("extrude.draft");
  }
  public final reversed:Bool;
  public final symmetric:Bool;

  public function new(source:Feature,
      xValue:Float,
      yValue:Float,
      zValue:Float,
      amountValue:Null<Float> = null,
      reversed:Bool = false,
      symmetric:Bool = false,
      draftAngle:Float = 0.0) {
    super();
    this.source = source;
    this.reversed = reversed;
    this.symmetric = symmetric;
    // Components may be zero; the native operation rejects only a zero vector.
    new Parameter(this, "extrude.x", xValue, -1.0e300);
    new Parameter(this, "extrude.y", yValue, -1.0e300);
    new Parameter(this, "extrude.z", zValue, -1.0e300);
    amount = amountValue == null ? null : new Parameter(this,
      "extrude.amount",
      amountValue,
      0,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    new Parameter(this,
      "extrude.draft",
      draftAngle,
      -Math.PI * 0.47,
      false,
      Math.PI * 0.47,
      ParameterKind.Angle);
  }

  public static function along(source:Feature,
      amount:Float,
      direction:Vector,
      reversed:Bool = false,
      symmetric:Bool = false,
      draftAngle:Float = 0.0):ExtrudeFeature {
    var unit = direction.normalized();
    return new ExtrudeFeature(source, unit.x, unit.y, unit.z, amount, reversed, symmetric, draftAngle);
  }

  override public function serializationType():String {
    return "extrude";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final srcShape = context.shape(source);
    final baseOp:Operation = if (amount == null) {
      srcShape.extrudeOperation(Geometry.vec3(x.value, y.value, z.value));
    } else {
      final direction = new Vector(x.value, y.value, z.value).normalized();
      final sign = reversed ? -1 : 1;
      final delta = direction.scale(amount.value * sign);
      if (!symmetric) {
        srcShape.extrudeOperation(delta.native());
      } else {
        extrudeSymmetric(srcShape, delta);
      }
    };
    final draftRad = draft.value;
    if (Math.abs(draftRad) <= 1e-9) return EvaluationResult.fromOperation(baseOp);

    final pull = amount == null
      ? new Vector(x.value, y.value, z.value).normalized()
      : new Vector(x.value, y.value, z.value).normalized().scale(reversed ? -1.0 : 1.0);
    final srcBounds = srcShape.bounds();
    final lo = srcBounds.get_min(), hi = srcBounds.get_max();
    final cx = (lo.get_x() + hi.get_x()) * 0.5;
    final cy = (lo.get_y() + hi.get_y()) * 0.5;
    final cz = (lo.get_z() + hi.get_z()) * 0.5;
    final neutralOffset = cx * pull.x + cy * pull.y + cz * pull.z;

    var currentOp = baseOp;
    var currentShape = currentOp.resultShape();
    var step = 0;
    while (step < 64) {
      step++;
      final solid = currentShape.kind() == CadKit.ShapeKind.Solid
        ? null : (currentShape.subshapeCount(CadKit.ShapeKind.Solid) == 1
        ? currentShape.subshape(CadKit.ShapeKind.Solid, 0) : null);
      final target = solid ?? currentShape;
      final faceCount = target.subshapeCount(CadKit.ShapeKind.Face);
      var wallFace:Null<Shape> = null;
      for (i in 0...faceCount) {
        final f = target.subshape(CadKit.ShapeKind.Face, i);
        if (f.surfaceKind() == CadKit.SurfaceKind.Plane) {
          final n = f.faceNormal();
          final dot = n.get_x() * pull.x + n.get_y() * pull.y + n.get_z() * pull.z;
          if (Math.abs(dot) < 1e-6) {
            wallFace = f;
            break;
          }
        }
        f.close();
      }
      if (wallFace == null) {
        solid?.close();
        break;
      }
      try {
        final nextOp = new Operation(CadKit.draftOperationChecked(target.borrowHandle(), wallFace.borrowHandle(),
          pull.native(), neutralOffset, draftRad), [currentShape]);
        wallFace.close();
        solid?.close();
        currentShape.close();
        currentOp.close();
        currentOp = nextOp;
        currentShape = currentOp.resultShape();
      } catch (error:Exception) {
        wallFace.close();
        solid?.close();
        currentShape.close();
        currentOp.close();
        throw error;
      }
    }
    currentShape.close();
    return EvaluationResult.fromOperation(currentOp);
  }

  static function extrudeSymmetric(srcShape:Shape, delta:Vector):Operation {
    final centered = srcShape.translate(delta.scale(-0.5).native());
    defer centered.close();
    return centered.extrudeOperation(delta.native());
  }
}
