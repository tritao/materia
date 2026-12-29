package materia.cad.parametric.features;

import CadKit;
import materia.cad.Geometry;
import materia.cad.Operation;
import materia.cad.Shape;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Optional extrusion distance, direction/symmetry flags, wall draft angle (radians), and through-all target. */
typedef ExtrudeOptions = {
  ?amount:Float,
  ?reversed:Bool,
  ?symmetric:Bool,
  ?draftAngle:Float,
  ?throughAllTarget:Feature
}

/** Sweeps a face or wire feature by a translation vector, with optional wall draft angle (radians). */
class ExtrudeFeature extends Feature {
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
  public final reversed:Bool;
  public final symmetric:Bool;
  public final throughAllTarget:Null<Feature>;
  public var draft:Parameter {
    get return parameter("extrude.draft");
  }

  public function new(public final source:Feature,
      xValue:Float,
      yValue:Float,
      zValue:Float,
      ?options:ExtrudeOptions) {
    super();
    final amountValue = options?.amount;
    this.reversed = options?.reversed ?? false;
    this.symmetric = options?.symmetric ?? false;
    this.throughAllTarget = options?.throughAllTarget;
    final draftAngle = options?.draftAngle ?? 0.0;
    // Components may be zero; the native operation rejects only a zero vector.
    Parameter(this, "extrude.x", xValue, -1.0e300);
    Parameter(this, "extrude.y", yValue, -1.0e300);
    Parameter(this, "extrude.z", zValue, -1.0e300);
    amount = amountValue == null ? null : Parameter(this,
      "extrude.amount",
      amountValue,
      0,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this,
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
    final unit = direction.normalized();
    return ExtrudeFeature(source, unit.x, unit.y, unit.z, {
      amount: amount,
      reversed: reversed,
      symmetric: symmetric,
      draftAngle: draftAngle
    });
  }

  public static function throughAll(source:Feature,
      target:Feature,
      direction:Vector,
      reversed:Bool = false,
      symmetric:Bool = false,
      draftAngle:Float = 0.0):ExtrudeFeature {
    final unit = direction.normalized();
    return ExtrudeFeature(source, unit.x, unit.y, unit.z, {
      reversed: reversed,
      symmetric: symmetric,
      draftAngle: draftAngle,
      throughAllTarget: target
    });
  }

  override public function serializationType():String {
    return "extrude";
  }

  override public function dependencies():Array<FeatureId> {
    final t = throughAllTarget;
    return t == null ? [source.id] : [source.id, t.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    final t = throughAllTarget;
    return t == null ? [source] : [source, t];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final srcShape = context.shape(source);
    final baseOp:Operation = if (throughAllTarget != null) {
      extrudeThroughAll(srcShape, context.shape(throughAllTarget));
    } else if (amount == null) {
      srcShape.extrudeOperation(Geometry.vec3(x.value, y.value, z.value));
    } else {
      final direction = Vector(x.value, y.value, z.value).normalized();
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

    final pull = (amount == null && throughAllTarget == null)
      ? Vector(x.value, y.value, z.value).normalized()
      : Vector(x.value, y.value, z.value).normalized().scale(reversed ? -1.0 : 1.0);
    final srcBounds = srcShape.bounds();
    final lo = srcBounds.get_min();
    final hi = srcBounds.get_max();
    final cx = (lo.get_x() + hi.get_x()) * 0.5;
    final cy = (lo.get_y() + hi.get_y()) * 0.5;
    final cz = (lo.get_z() + hi.get_z()) * 0.5;
    final neutralOffset = cx * pull.x + cy * pull.y + cz * pull.z;

    var currentOp = baseOp;
    var currentShape = currentOp.resultShape();
    var step = 0;
    while (step < 64) {
      step++;
      final solid = if (currentShape.kind() == CadKit.ShapeKind.Solid) null
        else if (currentShape.subshapeCount(CadKit.ShapeKind.Solid) == 1) currentShape.subshape(CadKit.ShapeKind.Solid,
        0) else null;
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
        final nextOp = Operation(CadKit.draftOperationChecked(target.borrowHandle(), wallFace.borrowHandle(),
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

  function extrudeThroughAll(srcShape:Shape, targetShape:Shape):Operation {
    final tb = targetShape.bounds();
    final tMin = tb.get_min();
    final tMax = tb.get_max();
    final sb = srcShape.bounds();
    final sMin = sb.get_min();
    final sMax = sb.get_max();
    final ox = 0.5 * (sMin.get_x() + sMax.get_x());
    final oy = 0.5 * (sMin.get_y() + sMax.get_y());
    final oz = 0.5 * (sMin.get_z() + sMax.get_z());
    final dir = Vector(x.value, y.value, z.value).normalized().scale(reversed ? -1.0 : 1.0);
    final backMargin = Math.abs(draft.value) > 1e-9 ? 0.01 : 0.25;
    final span = switch PartFeatureSemantics.computeThroughAllSpan({
      minX: tMin.get_x(),
      minY: tMin.get_y(),
      minZ: tMin.get_z(),
      maxX: tMax.get_x(),
      maxY: tMax.get_y(),
      maxZ: tMax.get_z()
    }, {
      ox: ox,
      oy: oy,
      oz: oz,
      dx: dir.x,
      dy: dir.y,
      dz: dir.z
    }, symmetric,
      {backMargin: backMargin, exitMargin: 0.5}) {
        case Ok(s): s;
        case Err(reason): throw ParametricError('extrude through_all: $reason');
      };
    final shifted = srcShape.translate(dir.scale(span.startOffset).native());
    defer shifted.close();
    return shifted.extrudeOperation(dir.scale(span.endOffset - span.startOffset).native());
  }

  static function extrudeSymmetric(srcShape:Shape, delta:Vector):Operation {
    final centered = srcShape.translate(delta.scale(-0.5).native());
    defer centered.close();
    return centered.extrudeOperation(delta.native());
  }
}
