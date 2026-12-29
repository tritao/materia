package materia.cad.ir;

import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import std.expression.Value;

/** Internal 3D vector record shared across FeatureGraph curve, frame, and bounds helpers. */
typedef Vec3 = {
  x:Float,
  y:Float,
  z:Float
}

/** Internal orthonormal 3D coordinate frame. */
typedef Frame3 = {
  dx:Vec3,
  dy:Vec3,
  dz:Vec3
}

/** Internal 3D rigid transform (rotation columns `rx`/`ry`/`rz` + translation `t`). */
typedef RigidTransform3 = {
  rx:Vec3,
  ry:Vec3,
  rz:Vec3,
  t:Vec3
}

/** Internal swept section frame anchored at `origin` with section axes `xAxis`/`yAxis`. */
typedef SweepFrame = {
  origin:Vec3,
  xAxis:Vec3,
  yAxis:Vec3
}

/** Parameters for generating a 3D helical polyline spine. */
typedef HelixPathSpec = {
  origin:Vec3,
  axis:Vec3,
  radius:Float,
  endRadius:Float,
  height:Float,
  turns:Float,
  ?startAngleDeg:Float,
  ?leftHanded:Bool,
  ?segmentsPerTurn:Int,
  ?xAxis:Vec3
}

/**
 * Internal 3D vector/frame math, helical & 3D bent sweep-path generation, parallel-transport
 * sweep frames, and circular pattern transform helpers for `FeatureGraphProgram`.
 */
class FeatureGraphCurveOps {
  public static function sub3(a:Vec3, b:Vec3):Vec3 return {x: a.x - b.x, y: a.y - b.y, z: a.z - b.z};
  public static function scale3(a:Vec3, s:Float):Vec3 return {x: a.x * s, y: a.y * s, z: a.z * s};
  public static function dot3(a:Vec3, b:Vec3):Float return a.x * b.x + a.y * b.y + a.z * b.z;

  public static function cross3(a:Vec3, b:Vec3):Vec3 {
    return {
      x: a.y * b.z - a.z * b.y,
      y: a.z * b.x - a.x * b.z,
      z: a.x * b.y - a.y * b.x
    };
  }

  public static function norm3(v:Vec3):Vec3 {
    final len = Math.sqrt(dot3(v, v));
    return (Math.isFinite(len) && len > 1e-12)
      ? {x: v.x / len, y: v.y / len, z: v.z / len}
      : {x: 0.0, y: 0.0, z: 1.0};
  }

  public static function canonicalPerpendicularX(zDir:Vec3):Vec3 {
    final helper:Vec3 = Math.abs(zDir.z) < 0.9 ? {x: 0.0, y: 0.0, z: 1.0} : {x: 1.0, y: 0.0, z: 0.0};
    return norm3(sub3(helper, scale3(zDir, dot3(helper, zDir))));
  }

  public static function buildFrame(zAxis:Vec3, optionalX:Null<Vec3>):Frame3 {
    final dz = norm3(zAxis);
    if (optionalX != null && dot3(optionalX, optionalX) > 1e-24) {
      final rawDx = norm3(optionalX);
      final dy = norm3(cross3(dz, rawDx));
      final dx = norm3(cross3(dy, dz));
      return {dx: dx, dy: dy, dz: dz};
    }
    final dx = canonicalPerpendicularX(dz);
    final dy = norm3(cross3(dz, dx));
    return {dx: dx, dy: dy, dz: dz};
  }

  /**
   * Generate a deterministic parametric 3D helical polyline spine (constant or tapered conical
   * radius, right-handed or left-handed, arbitrary 3D axis & start angle) for `CAD_FEATURE_OP_SWEEP`.
   */
  public static function generateHelixPath(spec:HelixPathSpec):Result<{
    points:Array<{x:Float, y:Float, z:Float}>,
    initialXAxis:{x:Float, y:Float, z:Float}
  }, String> {
    final originX = spec.origin.x;
    final originY = spec.origin.y;
    final originZ = spec.origin.z;
    final axisX = spec.axis.x;
    final axisY = spec.axis.y;
    final axisZ = spec.axis.z;
    final radius = spec.radius;
    final endRadius = spec.endRadius;
    final height = spec.height;
    final turns = spec.turns;
    final startAngleDeg = spec.startAngleDeg ?? 0.0;
    final leftHanded = spec.leftHanded ?? false;
    final segmentsPerTurn = spec.segmentsPerTurn ?? FeatureGraphOpCode.DEFAULT_HELIX_SEGMENTS_PER_TURN;
    final xAxis = spec.xAxis;
    if (!Math.isFinite(originX) || !Math.isFinite(originY) || !Math.isFinite(originZ)) {
      return Err("helix origin must be finite");
    }
    if (!Math.isFinite(axisX) || !Math.isFinite(axisY) || !Math.isFinite(axisZ)
      || (axisX * axisX + axisY * axisY + axisZ * axisZ) <= 1e-24) {
      return Err("helix axis must be finite and nonzero");
    }
    if (!Math.isFinite(radius) || radius <= 1e-6 || !Math.isFinite(endRadius) || endRadius <= 1e-6) {
      return Err("helix radius and endRadius must be finite and positive");
    }
    if (!Math.isFinite(height) || height <= 1e-6 || !Math.isFinite(turns) || turns <= 1e-6) {
      return Err("helix height and turns must be finite and positive");
    }
    if (!Math.isFinite(startAngleDeg)) {
      return Err("helix startAngleDeg must be finite");
    }
    var segs = segmentsPerTurn;
    if (segs < FeatureGraphOpCode.MIN_HELIX_SEGMENTS_PER_TURN)
      segs = FeatureGraphOpCode.MIN_HELIX_SEGMENTS_PER_TURN;
    if (segs > FeatureGraphOpCode.MAX_HELIX_SEGMENTS_PER_TURN)
      segs = FeatureGraphOpCode.MAX_HELIX_SEGMENTS_PER_TURN;

    var totalSteps = Math.ceil(turns * segs);
    if (totalSteps < 2) totalSteps = 2;
    final pointCount = totalSteps + 1;
    if (pointCount > FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS) {
      return Err('helix path requires $pointCount points, exceeding maximum ${FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS} (reduce turns or segmentsPerTurn)');
    }

    final optX:Null<Vec3> = if (xAxis != null) {
      if (!Math.isFinite(xAxis.x) || !Math.isFinite(xAxis.y) || !Math.isFinite(xAxis.z)
        || (xAxis.x * xAxis.x + xAxis.y * xAxis.y + xAxis.z * xAxis.z) <= 1e-24) {
        return Err("helix xAxis must be finite and nonzero");
      }
      {x: xAxis.x, y: xAxis.y, z: xAxis.z};
    } else {
      null;
    };
    final frame = buildFrame({x: axisX, y: axisY, z: axisZ}, optX);
    final startRad = startAngleDeg * (Math.PI / 180.0);
    final handedSign = leftHanded ? -1.0 : 1.0;
    final totalAngle = handedSign * 2.0 * Math.PI * turns;

    final pts:Array<{x:Float, y:Float, z:Float}> = [];
    for (k in 0...pointCount) {
      final u = k / totalSteps;
      final theta = startRad + totalAngle * u;
      final r = radius + (endRadius - radius) * u;
      final z = height * u;
      final ct = Math.cos(theta);
      final st = Math.sin(theta);
      final lx = r * ct;
      final ly = r * st;
      pts.push({
        x: originX + frame.dx.x * lx + frame.dy.x * ly + frame.dz.x * z,
        y: originY + frame.dx.y * lx + frame.dy.y * ly + frame.dz.y * z,
        z: originZ + frame.dx.z * lx + frame.dy.z * ly + frame.dz.z * z
      });
    }

    final c0 = Math.cos(startRad);
    final s0 = Math.sin(startRad);
    final rad0 = norm3({
      x: frame.dx.x * c0 + frame.dy.x * s0,
      y: frame.dx.y * c0 + frame.dy.y * s0,
      z: frame.dx.z * c0 + frame.dy.z * s0
    });
    return Ok({points: pts, initialXAxis: {x: rad0.x, y: rad0.y, z: rad0.z}});
  }

  public static function readSweepPath3D(fields:Map<String, Value>, closed:Bool, defaultSegs:Int,
      owner:String):Result<Array<Vec3>, String> {
    final pathVal = fields.get("path");
    final items = switch pathVal {
      case List(arr): arr;
      default: return Err('$owner requires a path list of 3D [x, y, z] waypoints');
    };
    final defaultBendRadius = FeatureGraphFieldReader.readOptionalLength(fields, ["bendRadius", "bend_radius"]) ?? 0.0;
    if (!Math.isFinite(defaultBendRadius) || defaultBendRadius < 0.0) {
      return Err('$owner bendRadius must be finite and >= 0');
    }
    final rawPts:Array<{pt:Vec3, radius:Float, segs:Int}> = [];
    for (idx in 0...items.length) {
      switch items[idx] {
        case List(coords) if (coords.length == 3):
          final pt = try FeatureGraphFieldReader.decodeVec3Items(coords, '$owner path[$idx]');
          rawPts.push({pt: pt, radius: defaultBendRadius, segs: defaultSegs});
        case Record(rec):
          final pt = if (rec.exists("point")) {
            try FeatureGraphFieldReader.readRawVec3(rec, ["point"], {x: 0.0, y: 0.0, z: 0.0},
              '$owner path[$idx].point');
          } else {
            final px = try FeatureGraphFieldReader.requireLength(rec, ["x"], '$owner path[$idx]');
            final py = try FeatureGraphFieldReader.requireLength(rec, ["y"], '$owner path[$idx]');
            final pz = FeatureGraphFieldReader.readLength(rec, ["z"], 0.0);
            {x: px, y: py, z: pz};
          };
          final r = FeatureGraphFieldReader.readOptionalLength(rec, ["radius", "bendRadius", "bend_radius"])
            ?? defaultBendRadius;
          if (!Math.isFinite(r) || r < 0.0) return Err('$owner path[$idx] bend radius must be >= 0');
          final s = try FeatureGraphGeometry2D.resolveCurveSegments(rec, defaultSegs, '$owner path[$idx]');
          rawPts.push({pt: pt, radius: r, segs: s});
        default:
          return Err('$owner path[$idx] must be a 3-element [x, y, z] point or waypoint record');
      }
    }
    if (closed && rawPts.length >= 2) {
      final first = rawPts[0].pt;
      final last = rawPts[rawPts.length - 1].pt;
      final d = sub3(last, first);
      if (dot3(d, d) <= 1e-18) rawPts.pop();
    }
    final minPts = closed ? 3 : 2;
    if (rawPts.length < minPts) {
      return Err('$owner requires at least $minPts path waypoints');
    }

    var anyBend = false;
    for (k in 0...rawPts.length) {
      if ((closed || (k > 0 && k + 1 < rawPts.length)) && rawPts[k].radius > 1e-9) {
        anyBend = true;
        break;
      }
    }

    final expanded:Array<Vec3> = if (!anyBend) {
      [for (wp in rawPts) wp.pt];
    } else {
      final out:Array<Vec3> = [];
      final n = rawPts.length;
      for (k in 0...n) {
        final wp = rawPts[k];
        if ((!closed && (k == 0 || k + 1 == n)) || wp.radius <= 1e-9) {
          out.push(wp.pt);
          continue;
        }
        final prev = rawPts[(k + n - 1) % n].pt;
        final next = rawPts[(k + 1) % n].pt;
        final vIn = sub3(wp.pt, prev);
        final vOut = sub3(next, wp.pt);
        final lenIn = Math.sqrt(dot3(vIn, vIn));
        final lenOut = Math.sqrt(dot3(vOut, vOut));
        if (lenIn <= 1e-9 || lenOut <= 1e-9) {
          return Err('$owner path has zero-length segment adjacent to bend $k');
        }
        final tIn = scale3(vIn, 1.0 / lenIn);
        final tOut = scale3(vOut, 1.0 / lenOut);
        final cosTurn = Math.max(-1.0, Math.min(1.0, dot3(tIn, tOut)));
        if (cosTurn >= 1.0 - 1e-9) {
          out.push(wp.pt);
          continue;
        }
        if (cosTurn <= -0.999) {
          return Err('$owner path folds back 180 degrees at corner $k');
        }
        final turnAngle = Math.acos(cosTurn);
        final trimDist = wp.radius * Math.tan(turnAngle * 0.5);
        if (trimDist >= Math.min(lenIn, lenOut) * 0.499) {
          return Err('$owner path[$k] bend radius ${wp.radius} is too large for adjacent segments');
        }
        final pStart = sub3(wp.pt, scale3(tIn, trimDist));
        final inPlane = norm3(sub3(tOut, scale3(tIn, cosTurn)));
        final center = {
          x: pStart.x + inPlane.x * wp.radius,
          y: pStart.y + inPlane.y * wp.radius,
          z: pStart.z + inPlane.z * wp.radius
        };
        final e0 = scale3(inPlane, -1.0);
        final e1 = tIn;
        var arcSteps = Math.ceil((turnAngle / (2.0 * Math.PI)) * Math.max(8, wp.segs));
        if (arcSteps < 2) arcSteps = 2;
        if (arcSteps > 128) arcSteps = 128;
        for (s in 0...(arcSteps + 1)) {
          final a = turnAngle * (s / arcSteps);
          final ca = Math.cos(a);
          final sa = Math.sin(a);
          final q:Vec3 = {
            x: center.x + wp.radius * (e0.x * ca + e1.x * sa),
            y: center.y + wp.radius * (e0.y * ca + e1.y * sa),
            z: center.z + wp.radius * (e0.z * ca + e1.z * sa)
          };
          if (out.length > 0) {
            final last = out[out.length - 1];
            final diff = sub3(q, last);
            if (dot3(diff, diff) <= 1e-18) continue;
          }
          out.push(q);
        }
      }
      out;
    };

    if (expanded.length < minPts || expanded.length > FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS) {
      return Err('$owner path waypoint count (${expanded.length}) must be in [$minPts, ${FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS}]');
    }
    return Ok(expanded);
  }

  public static function parallelTransportX(tPrev:Vec3, xPrev:Vec3, tCurr:Vec3):Vec3 {
    final c = Math.max(-1.0, Math.min(1.0, dot3(tPrev, tCurr)));
    final axis = cross3(tPrev, tCurr);
    final sSq = dot3(axis, axis);
    var xRot = xPrev;
    if (sSq > 1e-24) {
      final s = Math.sqrt(sSq);
      final u = scale3(axis, 1.0 / s);
      final ux = cross3(u, xPrev);
      final uDotX = dot3(u, xPrev);
      final omc = 1.0 - c;
      xRot = {
        x: xPrev.x * c + ux.x * s + u.x * (uDotX * omc),
        y: xPrev.y * c + ux.y * s + u.y * (uDotX * omc),
        z: xPrev.z * c + ux.z * s + u.z * (uDotX * omc)
      };
    }
    return norm3(sub3(xRot, scale3(tCurr, dot3(xRot, tCurr))));
  }

  public static function projectMiterFrame(origin:Vec3, tRef:Vec3, tOther:Vec3, orthoX:Vec3,
      orthoY:Vec3):SweepFrame {
    final bis:Vec3 = {x: tRef.x + tOther.x, y: tRef.y + tOther.y, z: tRef.z + tOther.z};
    final bLenSq = dot3(bis, bis);
    if (!Math.isFinite(bLenSq) || bLenSq <= 1e-24) {
      return {origin: origin, xAxis: orthoX, yAxis: orthoY};
    }
    final m = scale3(bis, 1.0 / Math.sqrt(bLenSq));
    final denom = Math.max(dot3(tRef, m), 0.25);
    final kx = dot3(orthoX, m) / denom;
    final ky = dot3(orthoY, m) / denom;
    return {
      origin: origin,
      xAxis: sub3(orthoX, scale3(tRef, kx)),
      yAxis: sub3(orthoY, scale3(tRef, ky))
    };
  }

  public static function computeSweepFrames(pts:Array<Vec3>, optionalX:Null<Vec3>,
      closed:Bool):Array<SweepFrame> {
    final n = pts.length;
    if (n < 2 || (closed && n < 3)) return [];
    final segCount = closed ? n : (n - 1);
    final segT:Array<Vec3> = [];
    final segLen:Array<Float> = [];
    for (k in 0...segCount) {
      final kn = (k + 1) % n;
      final d = sub3(pts[kn], pts[k]);
      segLen.push(Math.sqrt(dot3(d, d)));
      segT.push(norm3(d));
    }
    final init = buildFrame(segT[0], optionalX);
    final segX:Array<Vec3> = [init.dx];
    final segY:Array<Vec3> = [init.dy];
    for (k in 1...segCount) {
      final nx = parallelTransportX(segT[k - 1], segX[k - 1], segT[k]);
      segX.push(nx);
      segY.push(norm3(cross3(segT[k], nx)));
    }
    if (closed) {
      final xWrap = parallelTransportX(segT[segCount - 1], segX[segCount - 1], segT[0]);
      final phi = Math.atan2(dot3(xWrap, segY[0]), dot3(xWrap, segX[0]));
      if (Math.isFinite(phi) && Math.abs(phi) > 1e-9) {
        var totalLen = 0.0;
        for (l in segLen) totalLen += l;
        if (totalLen > 1e-12) {
          var accum = 0.0;
          for (k in 1...segCount) {
            accum += segLen[k - 1];
            final delta = -phi * (accum / totalLen);
            final cd = Math.cos(delta);
            final sd = Math.sin(delta);
            final nx = norm3({
              x: segX[k].x * cd + segY[k].x * sd,
              y: segX[k].y * cd + segY[k].y * sd,
              z: segX[k].z * cd + segY[k].z * sd
            });
            segX[k] = nx;
            segY[k] = norm3(cross3(segT[k], nx));
          }
        }
      }
    }
    final out:Array<SweepFrame> = [];
    if (!closed) {
      out.push({origin: pts[0], xAxis: segX[0], yAxis: segY[0]});
      for (k in 1...(n - 1)) {
        out.push(projectMiterFrame(pts[k], segT[k - 1], segT[k], segX[k - 1], segY[k - 1]));
      }
      out.push({origin: pts[n - 1], xAxis: segX[segCount - 1], yAxis: segY[segCount - 1]});
    } else {
      for (k in 0...n) {
        final prevSeg = (k == 0) ? (segCount - 1) : (k - 1);
        out.push(projectMiterFrame(pts[k], segT[k], segT[prevSeg], segX[k], segY[k]));
      }
    }
    return out;
  }

  public static function computeSweepFramesAxisLocked(pts:Array<Vec3>, axisOrigin:Vec3, axisDir:Vec3,
      closed:Bool):Array<SweepFrame> {
    final n = pts.length;
    if (n < 2 || (closed && n < 3)) return [];
    final unitU = norm3(axisDir);
    final segCount = closed ? n : (n - 1);
    final segT:Array<Vec3> = [];
    for (k in 0...segCount) {
      final kn = (k + 1) % n;
      segT.push(norm3(sub3(pts[kn], pts[k])));
    }
    final out:Array<SweepFrame> = [];
    for (k in 0...n) {
      final rel = sub3(pts[k], axisOrigin);
      final axial = dot3(rel, unitU);
      final radial = norm3(sub3(rel, scale3(unitU, axial)));
      final tang = if (!closed && k == 0) {
        segT[0];
      } else if (!closed && k + 1 == n) {
        segT[segCount - 1];
      } else {
        final prev = (k == 0) ? (segCount - 1) : (k - 1);
        final curr = (k == segCount) ? (segCount - 1) : k;
        norm3({x: segT[prev].x + segT[curr].x, y: segT[prev].y + segT[curr].y, z: segT[prev].z + segT[curr].z});
      };
      final orient = dot3(cross3(radial, unitU), tang);
      final signY = orient >= 0.0 ? 1.0 : -1.0;
      out.push({origin: pts[k], xAxis: radial, yAxis: scale3(unitU, signY)});
    }
    return out;
  }

  public static function resolveCircularPatternRadial(unitAxis:Vec3, optionalRadial:Vec3):Vec3 {
    final raw = if (dot3(optionalRadial, optionalRadial) <= 1e-24) {
      PartFeatureSemantics.defaultPatternRadial(unitAxis.x, unitAxis.y, unitAxis.z);
    } else {
      optionalRadial;
    };
    return norm3(sub3(raw, scale3(unitAxis, dot3(raw, unitAxis))));
  }

  public static function computeCircularPatternStepDeg(count:Int, angleDeg:Float):Float {
    if (count <= 1) return 0.0;
    final fullCircle = Math.abs(angleDeg - 360.0) <= 1e-9 || angleDeg >= 360.0;
    return fullCircle ? 360.0 / count : angleDeg / (count - 1);
  }

  public static function computeCircularPatternInstanceTransform(origin:Vec3, unitAxis:Vec3, unitRadial:Vec3,
      angleRad:Float, radius:Float, orient:Bool):RigidTransform3 {
    final c = Math.cos(angleRad);
    final s = Math.sin(angleRad);
    final t = 1.0 - c;
    final ux = unitAxis.x;
    final uy = unitAxis.y;
    final uz = unitAxis.z;

    final rx:Vec3 = {x: t * ux * ux + c, y: t * uy * ux + s * uz, z: t * uz * ux - s * uy};
    final ry:Vec3 = {x: t * ux * uy - s * uz, y: t * uy * uy + c, z: t * uz * uy + s * ux};
    final rz:Vec3 = {x: t * ux * uz + s * uy, y: t * uy * uz - s * ux, z: t * uz * uz + c};

    final orbital:Vec3 = radius > 0.0
      ? {
        x: (rx.x * unitRadial.x + ry.x * unitRadial.y + rz.x * unitRadial.z) * radius,
        y: (rx.y * unitRadial.x + ry.y * unitRadial.y + rz.y * unitRadial.z) * radius,
        z: (rx.z * unitRadial.x + ry.z * unitRadial.y + rz.z * unitRadial.z) * radius
      }
      : {x: 0.0, y: 0.0, z: 0.0};

    if (!orient) {
      return {
        rx: {x: 1.0, y: 0.0, z: 0.0},
        ry: {x: 0.0, y: 1.0, z: 0.0},
        rz: {x: 0.0, y: 0.0, z: 1.0},
        t: orbital
      };
    }

    final rotOx = rx.x * origin.x + ry.x * origin.y + rz.x * origin.z;
    final rotOy = rx.y * origin.x + ry.y * origin.y + rz.y * origin.z;
    final rotOz = rx.z * origin.x + ry.z * origin.y + rz.z * origin.z;
    return {
      rx: rx,
      ry: ry,
      rz: rz,
      t: {
        x: origin.x - rotOx + orbital.x,
        y: origin.y - rotOy + orbital.y,
        z: origin.z - rotOz + orbital.z
      }
    };
  }
}
