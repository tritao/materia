package materia.cad.parametric.features;

import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureGraph;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import materia.component.Blueprint.BlueprintFeature;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** Parameters for constructing a `HelixFeature`. */
typedef HelixFeatureSpec = {
  radius:Float,
  endRadius:Float,
  ?pitch:Float,
  ?height:Float,
  ?turns:Float,
  ?wireRadius:Float,
  ?profile:Feature,
  origin:Vector,
  axis:Vector,
  ?xAxis:Vector,
  ?startAngleDeg:Float,
  ?leftHanded:Bool,
  ?segmentsPerTurn:Int
}

/**
 * Parametric helical sweep solid feature (cylindrical or tapered conical coil, wire radius or
 * arbitrary sketch/profile cross-section, right- or left-handed, arbitrary axis) evaluated
 * natively in OCCT through the shared FeatureGraph `SWEEP` executor.
 */
class HelixFeature extends Feature {
  public final radius:Float;
  public final endRadius:Float;
  public final pitch:Null<Float>;
  public final height:Null<Float>;
  public final turns:Null<Float>;
  public final wireRadius:Null<Float>;
  public final profile:Null<Feature>;
  public final origin:Vector;
  public final axis:Vector;
  public final xAxis:Null<Vector>;
  public final startAngleDeg:Float;
  public final leftHanded:Bool;
  public final segmentsPerTurn:Int;

  public function new(spec:HelixFeatureSpec) {
    super();
    final startAngleDeg = spec.startAngleDeg ?? 0.0;
    final leftHanded = spec.leftHanded ?? false;
    final segmentsPerTurn = spec.segmentsPerTurn ?? 24;
    final dims = switch PartFeatureSemantics.resolveHelixDims(spec.radius, spec.endRadius, spec.pitch, spec.height,
      spec.turns) {
        case Ok(d): d;
        case Err(reason): throw ParametricError(reason);
      };
    final section = switch PartFeatureSemantics.resolveHelixCrossSection(spec.profile != null, spec.wireRadius, null) {
      case Ok(s): s;
      case Err(reason): throw ParametricError(reason);
    };
    final segs = switch PartFeatureSemantics.resolveHelixSegmentsPerTurn(segmentsPerTurn) {
      case Ok(s): s;
      case Err(reason): throw ParametricError(reason);
    };
    if (!Math.isFinite(startAngleDeg)) throw ParametricError("helix start_angle must be finite");
    this.radius = dims.radius;
    this.endRadius = dims.endRadius;
    this.pitch = dims.pitch;
    this.height = dims.height;
    this.turns = dims.turns;
    this.wireRadius = switch section {
      case ProfileSection: null;
      case WireSection(r): r;
    };
    this.profile = spec.profile;
    this.origin = spec.origin;
    this.axis = spec.axis.normalized();
    this.xAxis = spec.xAxis?.normalized();
    this.startAngleDeg = startAngleDeg;
    this.leftHanded = leftHanded;
    this.segmentsPerTurn = segs;
  }

  override public function serializationType():String return "helix";

  override public function dependencies():Array<FeatureId> {
    final p = profile;
    return p == null ? [] : [p.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    final p = profile;
    return p == null ? [] : [p];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    final fields:Map<String, Value> = [
      "radius" => Number(radius, "length"),
      "endRadius" => Number(endRadius, "length"),
      "origin" => List([
        Number(origin.x, "length"),
        Number(origin.y, "length"),
        Number(origin.z, "length")
      ]),
      "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")]),
      "startAngle" => Number(startAngleDeg, ""),
      "leftHanded" => Boolean(leftHanded),
      "segmentsPerTurn" => Number(segmentsPerTurn, "")
    ];
    if (pitch != null) fields.set("pitch", Number(pitch, "length"));
    if (height != null) fields.set("height", Number(height, "length"));
    if (turns != null) fields.set("turns", Number(turns, ""));
    final xa = xAxis;
    if (xa != null) fields.set("xAxis", List([Number(xa.x, ""), Number(xa.y, ""), Number(xa.z, "")]));

    final profFeat = profile;
    if (profFeat != null) {
      final extracted = RibFeature.extractClosedProfile2D(profFeat, context);
      fields.set("points", RibFeature.encodePoint2DList(extracted.outer));
      if (extracted.holes.length > 0) {
        fields.set("holes", List([for (h in extracted.holes) RibFeature.encodePoint2DList(h)]));
      }
    } else if (wireRadius != null) {
      fields.set("wireRadius", Number(wireRadius, "length"));
    }

    final program = switch FeatureGraphProgram.fromFeatures([BlueprintFeature("helix", "helix", fields)], 0, "",
      "helix", "HelixFeature") {
        case Ok(p): p;
        case Err(e): throw ParametricError(e);
      };
    return EvaluationResult.fromShape(FeatureGraph.executeShape(program));
  }
}
