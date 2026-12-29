package materia.cad.ir;

import materia.cad.ir.PartFeatureSemantics.HoleRecess;
import materia.cad.ir.PartFeatureSemantics.HoleRecessInput;
import materia.cad.ir.PartFeatureSemantics.ResolvedBoltCircle;

/**
 * Hole depth, recess and bolt-circle semantics. `PartFeatureSemantics` is the public entry point and documents each
 * function.
 */
internal class PartHoleSemantics {
  public static function resolveHoleThroughAll(rawMode:String, hasExplicitMode:Bool, throughAll:Bool,
      hasExplicitThroughAll:Bool, hasExplicitDepth:Bool,
      depthOpt:Null<Float>):Result<{
        throughAll:Bool,
        depth:Float
      }, String> {
    final normMode = rawMode.trim().toLowerCase();
    if (normMode != "blind" && normMode != "through-all") {
      return Err('Unknown hole mode "$normMode" (expected blind or through-all)');
    }
    final isThrough = if (hasExplicitThroughAll) {
      if (throughAll) {
        if (hasExplicitMode && normMode == "blind") {
          return Err('hole cannot specify both through_all = true and mode = "blind"');
        }
        true;
      } else {
        if (hasExplicitMode && normMode == "through-all") {
          return Err('hole cannot specify both through_all = false and mode = "through-all"');
        }
        false;
      }
    } else {
      normMode == "through-all";
    };
    if (isThrough) {
      return Ok({throughAll: true, depth: depthOpt ?? 1.0});
    }
    if (!hasExplicitDepth && hasExplicitThroughAll) {
      return Err("hole with through_all = false requires an explicit positive depth");
    }
    if (depthOpt == null || !Math.isFinite(depthOpt) || depthOpt <= 0.0) {
      return Err("blind hole requires a finite positive depth");
    }
    return Ok({throughAll: false, depth: depthOpt});
  }

  public static function resolveBoltCircle(bcdOpt:Null<Float>, bcrOpt:Null<Float>, countOpt:Null<Float>,
      startAngleDeg:Float, spanAngleDeg:Float):Result<Null<ResolvedBoltCircle>, String> {
    if (bcdOpt == null && bcrOpt == null) {
      if (countOpt != null) {
        return Err("hole count requires bolt_circle_diameter or bolt_circle_radius");
      }
      return Ok(null);
    }
    if (bcdOpt != null && bcrOpt != null) {
      return Err("hole cannot specify both bolt_circle_diameter and bolt_circle_radius");
    }
    final radius = bcrOpt ?? ((bcdOpt ?? 0.0) * 0.5);
    if (!Math.isFinite(radius) || radius <= 1e-6) {
      return Err("hole bolt-circle radius must be finite and positive");
    }
    final count = try PartPlacementSemantics.validatePatternCount(countOpt, 1);
    if (!Math.isFinite(startAngleDeg)) {
      return Err("hole start_angle must be finite");
    }
    if (!Math.isFinite(spanAngleDeg) || spanAngleDeg <= 1e-6 || spanAngleDeg > 360.0 + 1e-6) {
      return Err("hole span_angle must be finite and in (0, 360] degrees");
    }
    final clampedSpan = spanAngleDeg > 360.0 ? 360.0 : spanAngleDeg;
    return Ok(ResolvedBoltCircle(radius, count, startAngleDeg, clampedSpan));
  }

  public static function boltCircleHoleCenters(centerX:Float, centerY:Float,
      bc:ResolvedBoltCircle):Array<{
        x:Float,
        y:Float
      }> {
    final fullCircle = Math.abs(bc.spanAngleDeg - 360.0) <= 1e-9 || bc.spanAngleDeg >= 360.0;
    final stepDeg = if (bc.count <= 1) 0.0 else if (fullCircle) 360.0 / bc.count else bc.spanAngleDeg / (bc.count - 1);
    final out:Array<{x:Float, y:Float}> = [];
    for (k in 0...bc.count) {
      final rad = (bc.startAngleDeg + stepDeg * k) * (Math.PI / 180.0);
      out.push({
        x: centerX + bc.radius * Math.cos(rad),
        y: centerY + bc.radius * Math.sin(rad)
      });
    }
    return out;
  }

  public static function resolveHoleRecess(boreRadius:Float, availableDepth:Float,
      input:HoleRecessInput):Result<HoleRecess, String> {
    final rawStyle = input.style;
    final recessDiameter = input.recessDiameter;
    final recessDepth = input.recessDepth;
    final includedAngleDeg = input.includedAngleDeg;
    final cboreRadius = input.cboreRadius;
    final cboreDiameter = input.cboreDiameter;
    final cboreDepth = input.cboreDepth;
    final csinkRadius = input.csinkRadius;
    final csinkDiameter = input.csinkDiameter;
    final csinkAngleDeg = input.csinkAngleDeg;
    if (!Math.isFinite(boreRadius) || boreRadius <= 0.0) {
      return Err("hole bore radius must be finite and positive");
    }
    if (!Math.isFinite(availableDepth) && availableDepth != Math.POSITIVE_INFINITY) {
      return Err("hole depth must be finite and positive");
    }
    if (availableDepth <= 0.0) {
      return Err("hole depth must be positive");
    }
    if (cboreRadius != null && cboreDiameter != null) {
      return Err("hole cannot specify both counterbore_radius and counterbore_diameter");
    }
    if (csinkRadius != null && csinkDiameter != null) {
      return Err("hole cannot specify both countersink_radius and countersink_diameter");
    }
    final hasExplicitCbore = cboreRadius != null || cboreDiameter != null || cboreDepth != null;
    final hasExplicitCsink = csinkRadius != null || csinkDiameter != null || csinkAngleDeg != null;
    if (hasExplicitCbore && hasExplicitCsink) {
      return Err("hole cannot specify both counterbore and countersink");
    }

    final normStyle = (rawStyle ?? "plain").trim().toLowerCase();
    if (normStyle != "plain" && normStyle != "counterbore" && normStyle != "countersink" && normStyle != "tapped") {
      return Err('Unknown hole style "$normStyle" (expected plain, counterbore, countersink, or tapped)');
    }
    if (normStyle == "counterbore" && hasExplicitCsink) {
      return Err("counterbore hole cannot specify countersink fields");
    }
    if (normStyle == "countersink" && hasExplicitCbore) {
      return Err("countersink hole cannot specify counterbore fields");
    }
    if (normStyle == "tapped" && (hasExplicitCbore || hasExplicitCsink)) {
      return Err("tapped hole cannot specify counterbore or countersink fields");
    }

    final isCbore = normStyle == "counterbore" || hasExplicitCbore;
    final isCsink = normStyle == "countersink" || hasExplicitCsink;

    if (isCbore) {
      final rad = if (cboreRadius != null) cboreRadius
        else if (cboreDiameter != null) cboreDiameter * 0.5
        else if (recessDiameter != null) recessDiameter * 0.5
        else {
          return Err("counterbore hole requires counterbore_radius, counterbore_diameter, or recess_diameter");
        };
      final dep = cboreDepth ?? recessDepth;
      if (dep == null) return Err("counterbore hole requires counterbore_depth or recess_depth");
      if (!Math.isFinite(rad) || rad <= boreRadius) {
        return Err("counterbore radius must exceed bore radius");
      }
      if (!Math.isFinite(dep) || dep <= 0.0) {
        return Err("counterbore depth must be finite and positive");
      }
      if (availableDepth != Math.POSITIVE_INFINITY && dep >= availableDepth - 1e-6) {
        return Err("counterbore depth must be shallower than hole depth");
      }
      return Ok(HoleCounterbore(rad, dep));
    }

    if (isCsink) {
      final rad = if (csinkRadius != null) csinkRadius
        else if (csinkDiameter != null) csinkDiameter * 0.5
        else if (recessDiameter != null) recessDiameter * 0.5
        else {
          return Err("countersink hole requires countersink_radius, countersink_diameter, or recess_diameter");
        };
      final angle = csinkAngleDeg ?? includedAngleDeg ?? PartFeatureSemantics.DEFAULT_COUNTERSINK_ANGLE_DEG;
      if (!Math.isFinite(rad) || rad <= boreRadius) {
        return Err("countersink radius must exceed bore radius");
      }
      if (!Math.isFinite(angle) || angle <= 0.0 || angle >= 180.0) {
        return Err("countersink angle must be in (0, 180) degrees");
      }
      final tanHalf = Math.tan((angle * 0.5) * (Math.PI / 180.0));
      if (!Math.isFinite(tanHalf) || tanHalf <= 1e-12) {
        return Err("countersink angle is degenerate");
      }
      final sinkDepth = (rad - boreRadius) / tanHalf;
      if (!Math.isFinite(sinkDepth) || sinkDepth <= 0.0) {
        return Err("countersink depth must be finite and positive");
      }
      if (availableDepth != Math.POSITIVE_INFINITY && sinkDepth >= availableDepth - 1e-6) {
        return Err("countersink depth must be shallower than hole depth");
      }
      return Ok(HoleCountersink(rad, angle, sinkDepth));
    }

    return Ok(HolePlain);
  }
}
