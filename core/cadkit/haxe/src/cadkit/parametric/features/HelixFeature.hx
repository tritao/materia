package cadkit.parametric.features;

import cadkit.modeling.Vector;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.ParametricError;
import componentkit.Blueprint.BlueprintFeature;
import componentkit.FeatureGraphProgram;
import std.collections.ReadonlyArray;
import std.expression.Value;

/**
 * Parametric helical sweep solid feature (cylindrical or tapered conical coil, wire radius or
 * arbitrary sketch/profile cross-section, right- or left-handed, arbitrary axis) evaluated
 * natively in OCCT through the shared FeatureGraph `SWEEP` executor.
 */
class HelixFeature extends Feature {
  public final profile:Null<Feature>;
  public final radius:Float;
  public final endRadius:Float;
  public final pitch:Null<Float>;
  public final height:Null<Float>;
  public final turns:Null<Float>;
  public final wireRadius:Null<Float>;
  public final origin:Vector;
  public final axis:Vector;
  public final xAxis:Null<Vector>;
  public final startAngleDeg:Float;
  public final leftHanded:Bool;
  public final segmentsPerTurn:Int;

  public function new(radius:Float, endRadius:Float, pitch:Null<Float>, height:Null<Float>, turns:Null<Float>,
      wireRadius:Null<Float>, profile:Null<Feature>, origin:Vector, axis:Vector, xAxis:Null<Vector>,
      startAngleDeg:Float = 0.0, leftHanded:Bool = false, segmentsPerTurn:Int = 24) {
    super();
    if (!Math.isFinite(radius) || radius <= 1e-6) throw new ParametricError("helix radius must be positive");
    if (!Math.isFinite(endRadius) || endRadius <= 1e-6) throw new ParametricError("helix end_radius must be positive");
    var givenCount = 0;
    if (pitch != null) givenCount++;
    if (height != null) givenCount++;
    if (turns != null) givenCount++;
    if (givenCount < 2) throw new ParametricError("helix requires at least two of pitch, height, and turns");
    if (profile == null && (wireRadius == null || !Math.isFinite(wireRadius) || wireRadius <= 1e-6)) {
      throw new ParametricError("helix requires a profile or positive wire_radius/wire_diameter");
    }
    if (segmentsPerTurn <= 0) throw new ParametricError("helix segments_per_turn must be positive");
    this.profile = profile;
    this.radius = radius;
    this.endRadius = endRadius;
    this.pitch = pitch;
    this.height = height;
    this.turns = turns;
    this.wireRadius = wireRadius;
    this.origin = origin;
    this.axis = axis.normalized();
    this.xAxis = xAxis?.normalized();
    this.startAngleDeg = startAngleDeg;
    this.leftHanded = leftHanded;
    this.segmentsPerTurn = segmentsPerTurn;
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

    final program = switch FeatureGraphProgram.fromFeatures([new BlueprintFeature("helix", "helix", fields)], 0, "",
      "helix", "HelixFeature") {
        case Ok(p): p;
        case Err(e): throw new ParametricError(e);
      };
    return EvaluationResult.fromShape(BlueprintCompiler.executeSingleProgramShape(program));
  }
}
