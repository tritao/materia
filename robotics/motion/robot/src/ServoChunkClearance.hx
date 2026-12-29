package materia.motion.robot;

import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.manipulation.ClearanceWorld;
import std.Int64;
import std.collections.ReadonlyArray;

private typedef ServoClearanceContext = {
  var world:ClearanceWorld;
  var coefficients:Array<Array<Float>>;
  var reserve:Array<Float>;
  var contact:Bool;
  var contactAt:Null<(Array<Float>, Float) -> Bool>;
}

/** Certifies each quadratic servo chunk with joint interval bounds and
 * per-body displacement inflation and a synchronized abort braking reserve;
 * uncertain intervals are subdivided. */
class ServoChunkClearance {
  public static function check(world:ClearanceWorld, submission:ExecutionPlanSubmission, indices:ReadonlyArray<Int>,
      periodSeconds:Float, contact:Bool = false, ?brakingAcceleration:Array<Float>,
      ?contactAt:(Array<Float>, Float) -> Bool):Void {
    if (!(periodSeconds > 0.0) || !Math.isFinite(periodSeconds))
      throw "Servo clearance needs a positive control period";
    if (brakingAcceleration != null && brakingAcceleration.length != indices.length)
      throw "Servo braking caps must match the clearance group";
    final expected = world.group().jointIndices();
    if (expected.length != indices.length) throw "Servo clearance group differs from the motion owner";
    for (i in 0...indices.length) {
      if (expected[i] != indices[i])
        throw "Servo clearance joint order differs from the motion owner";
    }
    for (segment in submission.segments) {
      if (segment.degree > 2) throw "Servo clearance requires quadratic motion chunks";
      final coefficients = [for (index in indices) segment.coefficients[index]];
      final duration = Int64.toFloat(segment.durationNs) * 1e-9;
      final speeds = [for (c in coefficients) Math.max(Math.abs(c.length > 1 ? c[1] : 0.0),
        Math.abs((c.length > 1 ? c[1] : 0.0) + (c.length > 2 ? 2 * c[2] * duration : 0.0)))];
      // The runtime uses a common stop ramp, at least two control periods.
      var stopDuration = 2 * periodSeconds;
      for (i in 0...speeds.length) {
        final acceleration = brakingAcceleration == null
          ? world.group().group.limitsOf(i).maxAcceleration : brakingAcceleration[i];
        if (acceleration == null || !(acceleration > 0.0) || !Math.isFinite(acceleration))
          throw "Servo clearance needs positive braking acceleration limits";
        stopDuration = Math.max(stopDuration, speeds[i] / acceleration);
      }
      final reserve = [for (speed in speeds) speed * (periodSeconds + 0.5 * stopDuration)];
      certify({world: world, coefficients: coefficients, reserve: reserve, contact: contact, contactAt: contactAt},
        0,
        duration,
        0);
    }
  }

  static function value(coefficients:Array<Float>, time:Float):Float {
    var result = 0.0;
    var index = coefficients.length;
    while (index > 0) {
      index--;
      result = result * time + coefficients[index];
    }
    return result;
  }

  static function certify(context:ServoClearanceContext, from:Float, to:Float, depth:Int):Void {
    final middle = (from + to) * 0.5;
    final q = [for (c in context.coefficients) value(c, middle)];
    final errors:Array<Float> = [];
    for (i in 0...context.coefficients.length) {
      final c = context.coefficients[i];
      var error = Math.max(Math.abs(value(c, from) - q[i]), Math.abs(value(c, to) - q[i]));
      if (c.length > 2 && c[2] != 0) {
        final extremum = -c[1] / (2 * c[2]);
        if (extremum > from && extremum < to) error = Math.max(error, Math.abs(value(c, extremum) - q[i]));
      }
      errors.push(error + context.reserve[i]);
    }
    final allowed = context.contactAt == null ? context.contact
      : context.contactAt(q, context.world.tcpDisplacementBound(q, errors));
    final found = context.world.violation(q, allowed, null, context.world.displacementBounds(q, errors));
    if (found == null) return;
    if (depth >= 12) {
      final failure = found;
      throw 'Servo clearance cannot certify ${failure.a} against ${failure.b}: ${failure.distance} m, needs ${failure.required} m';
    }
    certify(context, from, middle, depth + 1);
    certify(context, middle, to, depth + 1);
  }
}
