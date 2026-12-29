package materia.cad.ir;

import materia.cad.ir.FeatureGraphCurveOps.RigidTransform3;
import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphGeometry2D.Pt2;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphBounds;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphProgramData;

/** Internal tight local-space AABB estimator for `FeatureGraphProgramData`. */
class FeatureGraphBoundsEstimator {
  public static function estimate(program:FeatureGraphProgramData):Null<FeatureGraphBounds> {
    final opCount = program.ops.length;
    if (opCount == 0) return null;

    // Precompute starting vertex offset in `profileXy` for each loop.
    final loopOffsets:Array<Int> = [];
    var cursor = 0;
    for (count in program.profileLoopCounts) {
      loopOffsets.push(cursor);
      cursor += count;
    }

    final opBounds:Array<Null<FeatureGraphBounds>> = [];
    for (i in 0...opCount) {
      final op = program.ops[i];
      var b:Null<FeatureGraphBounds> = null;

      switch op.opcode {
        case FeatureGraphOpCode.BOX:
          if (op.bx > 0.0 && op.by > 0.0 && op.bz > 0.0) {
            b = makeFiniteBounds(op.ax, op.ay, op.az, op.ax + op.bx, op.ay + op.by, op.az + op.bz);
          }

        case FeatureGraphOpCode.CYLINDER:
          final r = op.p2;
          if (Math.isFinite(r) && r > 0.0 && Math.isFinite(op.p0) && Math.isFinite(op.p1)
            && Math.abs(op.p1 - op.p0) > 1e-9) {
            final axis = FeatureGraphCurveOps.norm3({x: op.bx, y: op.by, z: op.bz});
            final p0x = op.ax + axis.x * op.p0;
            final p0y = op.ay + axis.y * op.p0;
            final p0z = op.az + axis.z * op.p0;
            final p1x = op.ax + axis.x * op.p1;
            final p1y = op.ay + axis.y * op.p1;
            final p1z = op.az + axis.z * op.p1;
            final rx = r * Math.sqrt(Math.max(0.0, 1.0 - axis.x * axis.x));
            final ry = r * Math.sqrt(Math.max(0.0, 1.0 - axis.y * axis.y));
            final rz = r * Math.sqrt(Math.max(0.0, 1.0 - axis.z * axis.z));
            b = makeFiniteBounds(Math.min(p0x, p1x) - rx, Math.min(p0y, p1y) - ry, Math.min(p0z, p1z) - rz,
              Math.max(p0x, p1x) + rx, Math.max(p0y, p1y) + ry, Math.max(p0z, p1z) + rz);
          }

        case FeatureGraphOpCode.SPHERE:
          final r = op.p0;
          if (Math.isFinite(r) && r > 0.0) {
            b = makeFiniteBounds(op.ax - r, op.ay - r, op.az - r, op.ax + r, op.ay + r, op.az + r);
          }

        case FeatureGraphOpCode.HOLE, FeatureGraphOpCode.CUT, FeatureGraphOpCode.FILLET,
          FeatureGraphOpCode.CHAMFER, FeatureGraphOpCode.DELETE_FACE:
          if (op.target >= 0 && op.target < i) b = opBounds[op.target];

        case FeatureGraphOpCode.FUSE:
          final tb = (op.target >= 0 && op.target < i) ? opBounds[op.target] : null;
          final sb = (op.tool >= 0 && op.tool < i) ? opBounds[op.tool] : null;
          b = unionBounds(tb, sb);

        case FeatureGraphOpCode.COMMON:
          final tb = (op.target >= 0 && op.target < i) ? opBounds[op.target] : null;
          final sb = (op.tool >= 0 && op.tool < i) ? opBounds[op.tool] : null;
          if (tb != null && sb != null) {
            final ix0 = Math.max(tb.minX, sb.minX);
            final iy0 = Math.max(tb.minY, sb.minY);
            final iz0 = Math.max(tb.minZ, sb.minZ);
            final ix1 = Math.min(tb.maxX, sb.maxX);
            final iy1 = Math.min(tb.maxY, sb.maxY);
            final iz1 = Math.min(tb.maxZ, sb.maxZ);
            b = (ix1 > ix0 && iy1 > iy0 && iz1 > iz0)
              ? FeatureGraphBounds(ix0, iy0, iz0, ix1, iy1, iz1)
              : tb;
          } else {
            b = tb ?? sb;
          }

        case FeatureGraphOpCode.TRANSLATE:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              b = makeFiniteBounds(tb.minX + op.ax, tb.minY + op.ay, tb.minZ + op.az,
                tb.maxX + op.ax, tb.maxY + op.ay, tb.maxZ + op.az);
            }
          }

        case FeatureGraphOpCode.TRANSFORM:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              final frame = FeatureGraphCurveOps.buildFrame({x: op.cx, y: op.cy, z: op.cz},
                {x: op.bx, y: op.by, z: op.bz});
              final xf:RigidTransform3 = {
                rx: frame.dx,
                ry: frame.dy,
                rz: frame.dz,
                t: {x: op.ax, y: op.ay, z: op.az}
              };
              b = transformBounds(tb, xf);
            }
          }

        case FeatureGraphOpCode.EXTRUDE:
          if (op.profileLoopCount > 0 && op.profileLoopOffset >= 0
            && op.profileLoopOffset < program.profileLoopCounts.length) {
            final vertCount = program.profileLoopCounts[op.profileLoopOffset];
            final baseVert = loopOffsets[op.profileLoopOffset];
            if (vertCount >= 3 && (baseVert + vertCount) * 2 <= program.profileXy.length) {
              final frame = FeatureGraphCurveOps.buildFrame({x: op.cx, y: op.cy, z: op.cz},
                {x: op.bx, y: op.by, z: op.bz});
              final h = op.p0;
              final baseLoop:Array<Pt2> = [];
              for (v in 0...vertCount) {
                baseLoop.push({
                  x: program.profileXy[(baseVert + v) * 2],
                  y: program.profileXy[(baseVert + v) * 2 + 1]
                });
              }
              final topLoop:Array<Pt2> = if (Math.isFinite(op.p1) && Math.abs(op.p1) > 1e-12
                && Math.abs(op.p1) < 85.0) {
                  final signedOff = -Math.abs(h) * Math.tan(op.p1 * (Math.PI / 180.0));
                  FeatureGraphGeometry2D.offsetPolygonLoop2D(baseLoop, signedOff) ?? baseLoop;
                } else {
                baseLoop;
              };
              var acc:Null<FeatureGraphBounds> = null;
              for (v in 0...vertCount) {
                final bu = baseLoop[v].x;
                final bw = baseLoop[v].y;
                acc = expandPoint(acc, op.ax + frame.dx.x * bu + frame.dy.x * bw,
                  op.ay + frame.dx.y * bu + frame.dy.y * bw, op.az + frame.dx.z * bu + frame.dy.z * bw);
                final tu = topLoop[v].x;
                final tw = topLoop[v].y;
                acc = expandPoint(acc, op.ax + frame.dx.x * tu + frame.dy.x * tw + frame.dz.x * h,
                  op.ay + frame.dx.y * tu + frame.dy.y * tw + frame.dz.y * h,
                  op.az + frame.dx.z * tu + frame.dy.z * tw + frame.dz.z * h);
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.REVOLVE:
          if (op.profileLoopCount > 0 && op.profileLoopOffset >= 0
            && op.profileLoopOffset < program.profileLoopCounts.length) {
            final vertCount = program.profileLoopCounts[op.profileLoopOffset];
            final baseVert = loopOffsets[op.profileLoopOffset];
            if (vertCount >= 3 && (baseVert + vertCount) * 2 <= program.profileXy.length) {
              final optX:Null<Vec3> = (op.cx * op.cx + op.cy * op.cy + op.cz * op.cz > 1e-24)
                ? {x: op.cx, y: op.cy, z: op.cz}
                : null;
              final frame = FeatureGraphCurveOps.buildFrame({x: op.bx, y: op.by, z: op.bz}, optX);
              final angleDeg = op.p0;
              final fullCircle = angleDeg >= 360.0 - 1e-6;
              final angleRad = angleDeg * (Math.PI / 180.0);
              final rxFactor = Math.sqrt(Math.max(0.0, 1.0 - frame.dz.x * frame.dz.x));
              final ryFactor = Math.sqrt(Math.max(0.0, 1.0 - frame.dz.y * frame.dz.y));
              final rzFactor = Math.sqrt(Math.max(0.0, 1.0 - frame.dz.z * frame.dz.z));
              var acc:Null<FeatureGraphBounds> = null;
              for (v in 0...vertCount) {
                final r = program.profileXy[(baseVert + v) * 2];
                final z = program.profileXy[(baseVert + v) * 2 + 1];
                final cx = op.ax + frame.dz.x * z;
                final cy = op.ay + frame.dz.y * z;
                final cz = op.az + frame.dz.z * z;
                if (r <= 1e-12) {
                  acc = expandPoint(acc, cx, cy, cz);
                } else if (fullCircle) {
                  acc = unionBounds(acc, makeFiniteBounds(cx - r * rxFactor, cy - r * ryFactor, cz - r * rzFactor,
                    cx + r * rxFactor, cy + r * ryFactor, cz + r * rzFactor));
                } else {
                  acc = expandArcBounds(acc, {x: cx, y: cy, z: cz}, frame.dx, frame.dy, r, angleRad);
                }
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.LINEAR_PATTERN:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              final r1 = Math.round(op.p0);
              final r2 = Math.round(op.p1);
              final c1 = r1 > 1 ? r1 : 1;
              final c2 = r2 > 1 ? r2 : 1;
              final corners = [
                {i: 0, j: 0},
                {i: c1 - 1, j: 0},
                {i: 0, j: c2 - 1},
                {i: c1 - 1, j: c2 - 1}
              ];
              var acc:Null<FeatureGraphBounds> = null;
              for (c in corners) {
                final dx = op.cx + op.ax * c.i + op.bx * c.j;
                final dy = op.cy + op.ay * c.i + op.by * c.j;
                final dz = op.cz + op.az * c.i + op.bz * c.j;
                acc = unionBounds(acc, makeFiniteBounds(tb.minX + dx, tb.minY + dy, tb.minZ + dz,
                  tb.maxX + dx, tb.maxY + dy, tb.maxZ + dz));
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.CIRCULAR_PATTERN:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              final rc = Math.round(op.p0);
              final count = rc > 1 ? rc : 1;
              final unitAxis = FeatureGraphCurveOps.norm3({x: op.bx, y: op.by, z: op.bz});
              final unitRadial = FeatureGraphCurveOps.resolveCircularPatternRadial(unitAxis,
                {x: op.cx, y: op.cy, z: op.cz});
              final stepDeg = FeatureGraphCurveOps.computeCircularPatternStepDeg(count, op.p1);
              final startDeg = op.p2;
              final radius = op.p3;
              final orient = (op.flags & FeatureGraphOpCode.FLAG_CIRCULAR_NO_ORIENT) == 0;
              final origin:Vec3 = {x: op.ax, y: op.ay, z: op.az};
              var acc:Null<FeatureGraphBounds> = null;
              for (k in 0...count) {
                final angRad = (startDeg + stepDeg * k) * (Math.PI / 180.0);
                final xf = FeatureGraphCurveOps.computeCircularPatternInstanceTransform(origin, unitAxis, unitRadial,
                  angRad, radius, orient);
                acc = unionBounds(acc, transformBounds(tb, xf));
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.LOFT:
          if (op.profileLoopCount >= 2 && op.profileLoopOffset >= 0
            && op.profileLoopOffset + op.profileLoopCount <= program.profileLoopCounts.length
            && op.profileLoopOffset + op.profileLoopCount <= program.profileLoopZ.length) {
            final frame = FeatureGraphCurveOps.buildFrame({x: op.cx, y: op.cy, z: op.cz},
              {x: op.bx, y: op.by, z: op.bz});
            var acc:Null<FeatureGraphBounds> = null;
            // Along a spine the end sections go wherever it does.
            final ends:Array<{x:Float, y:Float, z:Float, last:Bool}> = [];
            for (l in 0...op.profileLoopCount) {
              final loopIdx = op.profileLoopOffset + l;
              final vertCount = program.profileLoopCounts[loopIdx];
              final baseVert = loopOffsets[loopIdx];
              final z = program.profileLoopZ[loopIdx];
              if (vertCount < 3 || (baseVert + vertCount) * 2 > program.profileXy.length || !Math.isFinite(z)) continue;
              for (v in 0...vertCount) {
                final u = program.profileXy[(baseVert + v) * 2];
                final w = program.profileXy[(baseVert + v) * 2 + 1];
                final px = op.ax + frame.dx.x * u + frame.dy.x * w + frame.dz.x * z;
                final py = op.ay + frame.dx.y * u + frame.dy.y * w + frame.dz.y * z;
                final pz = op.az + frame.dx.z * u + frame.dy.z * w + frame.dz.z * z;
                acc = expandPoint(acc, px, py, pz);
                if (l == 0 || l == op.profileLoopCount - 1) ends.push({x: px, y: py, z: pz, last: l > 0});
              }
            }
            if ((op.flags & FeatureGraphOpCode.FLAG_LOFT_SPINE) != 0) {
              final first = Math.round(op.p0);
              final last = first + Math.round(op.p1) - 1;
              for (k in first...(last + 1)) {
                for (corner in ends) {
                  final from = corner.last ? last : first;
                  acc = expandPoint(acc, corner.x + program.pathXyz[3 * k] - program.pathXyz[3 * from],
                    corner.y + program.pathXyz[3 * k + 1] - program.pathXyz[3 * from + 1],
                    corner.z + program.pathXyz[3 * k + 2] - program.pathXyz[3 * from + 2]);
                }
              }
            }
            b = acc;
          }

        case FeatureGraphOpCode.SWEEP:
          if (op.profileLoopCount > 0 && op.profileLoopOffset >= 0
            && op.profileLoopOffset < program.profileLoopCounts.length) {
            final vertCount = program.profileLoopCounts[op.profileLoopOffset];
            final baseVert = loopOffsets[op.profileLoopOffset];
            final pathOff = Math.round(op.p0);
            final pathCnt = Math.round(op.p1);
            final closed = (op.flags & FeatureGraphOpCode.FLAG_SWEEP_CLOSED) != 0;
            if (vertCount >= 3 && (baseVert + vertCount) * 2 <= program.profileXy.length && pathOff >= 0
              && pathCnt >= (closed ? 3 : 2) && (pathOff + pathCnt) * 3 <= program.pathXyz.length) {
              final pts:Array<Vec3> = [];
              for (k in 0...pathCnt) {
                final idx = (pathOff + k) * 3;
                pts.push({
                  x: program.pathXyz[idx],
                  y: program.pathXyz[idx + 1],
                  z: program.pathXyz[idx + 2]
                });
              }
              final lockAxis = (op.flags & FeatureGraphOpCode.FLAG_SWEEP_LOCK_AXIS) != 0;
              final frames = if (lockAxis) {
                FeatureGraphCurveOps.computeSweepFramesAxisLocked(pts, {x: op.cx, y: op.cy, z: op.cz},
                  {x: op.bx, y: op.by, z: op.bz}, closed);
              } else {
                final optX:Null<Vec3> = (op.ax * op.ax + op.ay * op.ay + op.az * op.az > 1e-24)
                  ? {x: op.ax, y: op.ay, z: op.az}
                  : null;
                FeatureGraphCurveOps.computeSweepFrames(pts, optX, closed);
              };
              var acc:Null<FeatureGraphBounds> = null;
              for (fr in frames) {
                for (v in 0...vertCount) {
                  final u = program.profileXy[(baseVert + v) * 2];
                  final w = program.profileXy[(baseVert + v) * 2 + 1];
                  acc = expandPoint(acc, fr.origin.x + fr.xAxis.x * u + fr.yAxis.x * w,
                    fr.origin.y + fr.xAxis.y * u + fr.yAxis.y * w, fr.origin.z + fr.xAxis.z * u + fr.yAxis.z * w);
                }
              }
              b = acc;
            }
          }

        case FeatureGraphOpCode.SHELL:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              if ((op.flags & FeatureGraphOpCode.FLAG_SHELL_OUTWARD) != 0 && Math.isFinite(op.p0) && op.p0 > 0.0) {
                b = makeFiniteBounds(tb.minX - op.p0, tb.minY - op.p0, tb.minZ - op.p0, tb.maxX + op.p0,
                  tb.maxY + op.p0, tb.maxZ + op.p0);
              } else {
                b = tb;
              }
            }
          }

        case FeatureGraphOpCode.OFFSET_FACE:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            final pad = Math.max(0.0, op.p0);
            if (tb != null) {
              b = makeFiniteBounds(tb.minX - pad, tb.minY - pad, tb.minZ - pad, tb.maxX + pad, tb.maxY + pad,
                tb.maxZ + pad);
            }
          }

        case FeatureGraphOpCode.MIRROR:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              final unitN = FeatureGraphCurveOps.norm3({x: op.bx, y: op.by, z: op.bz});
              final reflected = mirrorBounds(tb, {x: op.ax, y: op.ay, z: op.az}, unitN);
              b = (op.flags & FeatureGraphOpCode.FLAG_MIRROR_KEEP_ORIGINAL) != 0
                ? unionBounds(tb, reflected)
                : reflected;
            }
          }

        case FeatureGraphOpCode.DRAFT:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              if (Math.isFinite(op.p0) && Math.abs(op.p0) < 85.0) {
                final unitPull = FeatureGraphCurveOps.norm3({x: op.bx, y: op.by, z: op.bz});
                final tAng = Math.tan(op.p0 * (Math.PI / 180.0));
                final xs = [tb.minX, tb.maxX];
                final ys = [tb.minY, tb.maxY];
                final zs = [tb.minZ, tb.maxZ];
                var dMin = 0.0;
                var dMax = 0.0;
                var init = false;
                for (x in xs) {
                  for (y in ys) {
                    for (z in zs) {
                      final d = (x - op.ax) * unitPull.x + (y - op.ay) * unitPull.y + (z - op.az) * unitPull.z;
                      if (!init) {
                        dMin = d;
                        dMax = d;
                        init = true;
                      } else {
                        if (d < dMin) dMin = d;
                        if (d > dMax) dMax = d;
                      }
                    }
                  }
                }
                final grow = Math.max(0.0, Math.max(-dMin * tAng, -dMax * tAng));
                if (grow > 1e-12) {
                  final gx = grow * Math.sqrt(Math.max(0.0, 1.0 - unitPull.x * unitPull.x));
                  final gy = grow * Math.sqrt(Math.max(0.0, 1.0 - unitPull.y * unitPull.y));
                  final gz = grow * Math.sqrt(Math.max(0.0, 1.0 - unitPull.z * unitPull.z));
                  b = makeFiniteBounds(tb.minX - gx, tb.minY - gy, tb.minZ - gz,
                    tb.maxX + gx, tb.maxY + gy, tb.maxZ + gz);
                } else {
                  b = tb;
                }
              } else {
                b = tb;
              }
            }
          }

        case FeatureGraphOpCode.RIB:
          var ribBounds:Null<FeatureGraphBounds> = null;
          if (op.profileLoopCount > 0 && op.profileLoopOffset >= 0
            && op.profileLoopOffset < program.profileLoopCounts.length) {
            final vertCount = program.profileLoopCounts[op.profileLoopOffset];
            final baseVert = loopOffsets[op.profileLoopOffset];
            final openWeb = (op.flags & FeatureGraphOpCode.RIB_FLAG_OPEN_WEB) != 0;
            final sidePos = (op.flags & FeatureGraphOpCode.RIB_FLAG_SIDE_POSITIVE) != 0;
            final sideNeg = (op.flags & FeatureGraphOpCode.RIB_FLAG_SIDE_NEGATIVE) != 0;
            if (vertCount >= (openWeb ? 2 : 3) && (baseVert + vertCount) * 2 <= program.profileXy.length) {
              final rawPts:Array<Pt2> = [];
              for (v in 0...vertCount) {
                rawPts.push({
                  x: program.profileXy[(baseVert + v) * 2],
                  y: program.profileXy[(baseVert + v) * 2 + 1]
                });
              }
              final baseLoop:Null<Array<Pt2>> = if (openWeb) {
                final leftOff = if (sidePos) op.p0 else if (sideNeg) 0.0 else op.p0 * 0.5;
                final rightOff = if (sideNeg) op.p0 else if (sidePos) 0.0 else op.p0 * 0.5;
                FeatureGraphGeometry2D.thickenOpenPolyline2D(rawPts, leftOff, rightOff);
              } else {
                rawPts;
              };
              if (baseLoop != null && baseLoop.length >= 3) {
                final frame = FeatureGraphCurveOps.buildFrame({x: op.cx, y: op.cy, z: op.cz},
                  {x: op.bx, y: op.by, z: op.bz});
                final h = if (openWeb) {
                  op.p1;
                } else if (sidePos) {
                  op.p0;
                } else if (sideNeg) {
                  -op.p0;
                } else {
                  op.p0;
                };
                final zShift = (!openWeb && !sidePos && !sideNeg) ? -op.p0 * 0.5 : 0.0;
                final ox = op.ax + frame.dz.x * zShift;
                final oy = op.ay + frame.dz.y * zShift;
                final oz = op.az + frame.dz.z * zShift;
                final topLoop:Array<Pt2> = if (Math.isFinite(op.p2) && Math.abs(op.p2) > 1e-12
                  && Math.abs(op.p2) < 85.0) {
                    final signedOff = -Math.abs(h) * Math.tan(op.p2 * (Math.PI / 180.0));
                    FeatureGraphGeometry2D.offsetPolygonLoop2D(baseLoop, signedOff) ?? baseLoop;
                  } else {
                  baseLoop;
                };
                var acc:Null<FeatureGraphBounds> = null;
                for (v in 0...baseLoop.length) {
                  final bu = baseLoop[v].x;
                  final bw = baseLoop[v].y;
                  acc = expandPoint(acc, ox + frame.dx.x * bu + frame.dy.x * bw,
                    oy + frame.dx.y * bu + frame.dy.y * bw, oz + frame.dx.z * bu + frame.dy.z * bw);
                  final tu = topLoop[v].x;
                  final tw = topLoop[v].y;
                  acc = expandPoint(acc, ox + frame.dx.x * tu + frame.dy.x * tw + frame.dz.x * h,
                    oy + frame.dx.y * tu + frame.dy.y * tw + frame.dz.y * h,
                    oz + frame.dx.z * tu + frame.dy.z * tw + frame.dz.z * h);
                }
                ribBounds = acc;
              }
            }
          }
          final targetBounds = (op.target >= 0 && op.target < i) ? opBounds[op.target] : null;
          b = unionBounds(targetBounds, ribBounds);

        case FeatureGraphOpCode.SPLIT:
          if (op.target >= 0 && op.target < i) {
            final tb = opBounds[op.target];
            if (tb != null) {
              final unitN = FeatureGraphCurveOps.norm3({x: op.bx, y: op.by, z: op.bz});
              final keepNeg = (op.flags & FeatureGraphOpCode.SPLIT_FLAG_KEEP_NEGATIVE) != 0;
              final keepN:Vec3 = keepNeg
                ? {x: -unitN.x, y: -unitN.y, z: -unitN.z}
                : unitN;
              b = clipBoundsByPlane(tb, {x: op.ax, y: op.ay, z: op.az}, keepN);
            }
          }

        case FeatureGraphOpCode.IMPORT_MESH:
          final meshIdx = Math.round(op.p0);
          final scale = op.p1;
          if (meshIdx >= 0 && meshIdx < program.importedMeshes.length && Math.isFinite(scale) && scale > 1e-12) {
            final mesh = program.importedMeshes[meshIdx];
            final vertCount = Math.floor(mesh.xyz.length / 3);
            if (vertCount >= 4) {
              final hasX = op.bx * op.bx + op.by * op.by + op.bz * op.bz > 1e-24;
              final hasZ = op.cx * op.cx + op.cy * op.cy + op.cz * op.cz > 1e-24;
              final frame = (hasX || hasZ)
                ? FeatureGraphCurveOps.buildFrame(hasZ ? {x: op.cx, y: op.cy, z: op.cz} : {x: 0.0, y: 0.0, z: 1.0},
                hasX ? {x: op.bx, y: op.by, z: op.bz} : null)
                : {
                  dx: {x: 1.0, y: 0.0, z: 0.0},
                  dy: {x: 0.0, y: 1.0, z: 0.0},
                  dz: {x: 0.0, y: 0.0, z: 1.0}
                };
              var acc:Null<FeatureGraphBounds> = null;
              for (v in 0...vertCount) {
                final sx = mesh.xyz[v * 3] * scale;
                final sy = mesh.xyz[v * 3 + 1] * scale;
                final sz = mesh.xyz[v * 3 + 2] * scale;
                final wx = op.ax + frame.dx.x * sx + frame.dy.x * sy + frame.dz.x * sz;
                final wy = op.ay + frame.dx.y * sx + frame.dy.y * sy + frame.dz.y * sz;
                final wz = op.az + frame.dx.z * sx + frame.dy.z * sy + frame.dz.z * sz;
                acc = expandPoint(acc, wx, wy, wz);
              }
              b = acc;
            }
          }

        default:
      }

      opBounds.push(b);
    }

    if (program.outputOpIndex >= 0 && program.outputOpIndex < opCount) {
      return opBounds[program.outputOpIndex];
    }

    var total:Null<FeatureGraphBounds> = null;
    for (i in 0...opCount) {
      if (!program.consumed.exists(i)) {
        total = unionBounds(total, opBounds[i]);
      }
    }
    return total;
  }

  /** Clip an axis-aligned bounding box by the half-space `(P - origin) · keepNormal >= 0`. */
  static function clipBoundsByPlane(b:FeatureGraphBounds, origin:Vec3,
      keepNormal:Vec3):Null<FeatureGraphBounds> {
    final corners:Array<Vec3> = [
      {x: b.minX, y: b.minY, z: b.minZ},
      {x: b.maxX, y: b.minY, z: b.minZ},
      {x: b.minX, y: b.maxY, z: b.minZ},
      {x: b.maxX, y: b.maxY, z: b.minZ},
      {x: b.minX, y: b.minY, z: b.maxZ},
      {x: b.maxX, y: b.minY, z: b.maxZ},
      {x: b.minX, y: b.maxY, z: b.maxZ},
      {x: b.maxX, y: b.maxY, z: b.maxZ}
    ];
    final dists:Array<Float> = [
      for (c in corners)(c.x - origin.x) * keepNormal.x + (c.y - origin.y) * keepNormal.y
        + (c.z - origin.z) * keepNormal.z
    ];
    var acc:Null<FeatureGraphBounds> = null;
    for (k in 0...8) {
      if (dists[k] >= -1e-9) {
        acc = expandPoint(acc, corners[k].x, corners[k].y, corners[k].z);
      }
    }
    final edges = [
      [0, 1], [2, 3], [4, 5], [6, 7],
      [0, 2], [1, 3], [4, 6], [5, 7],
      [0, 4], [1, 5], [2, 6], [3, 7]
    ];
    for (e in edges) {
      final d0 = dists[e[0]];
      final d1 = dists[e[1]];
      if ((d0 > 1e-12 && d1 < -1e-12) || (d0 < -1e-12 && d1 > 1e-12)) {
        final t = d0 / (d0 - d1);
        final u = corners[e[0]];
        final v = corners[e[1]];
        acc = expandPoint(acc, u.x + (v.x - u.x) * t, u.y + (v.y - u.y) * t, u.z + (v.z - u.z) * t);
      }
    }
    return acc;
  }

  static function makeFiniteBounds(x0:Float, y0:Float, z0:Float, x1:Float, y1:Float,
      z1:Float):Null<FeatureGraphBounds> {
    if (!Math.isFinite(x0) || !Math.isFinite(y0) || !Math.isFinite(z0)
      || !Math.isFinite(x1) || !Math.isFinite(y1) || !Math.isFinite(z1)) {
      return null;
    }
    return FeatureGraphBounds(Math.min(x0, x1), Math.min(y0, y1), Math.min(z0, z1),
      Math.max(x0, x1), Math.max(y0, y1), Math.max(z0, z1));
  }

  static function unionBounds(a:Null<FeatureGraphBounds>, b:Null<FeatureGraphBounds>):Null<FeatureGraphBounds> {
    if (a == null) return b;
    if (b == null) return a;
    return FeatureGraphBounds(Math.min(a.minX, b.minX), Math.min(a.minY, b.minY), Math.min(a.minZ, b.minZ),
      Math.max(a.maxX, b.maxX), Math.max(a.maxY, b.maxY), Math.max(a.maxZ, b.maxZ));
  }

  static function expandPoint(acc:Null<FeatureGraphBounds>, x:Float, y:Float, z:Float):Null<FeatureGraphBounds> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return acc;
    if (acc == null) return FeatureGraphBounds(x, y, z, x, y, z);
    return FeatureGraphBounds(Math.min(acc.minX, x), Math.min(acc.minY, y), Math.min(acc.minZ, z),
      Math.max(acc.maxX, x), Math.max(acc.maxY, y), Math.max(acc.maxZ, z));
  }

  static function transformBounds(b:FeatureGraphBounds, xf:RigidTransform3):Null<FeatureGraphBounds> {
    final xs = [b.minX, b.maxX];
    final ys = [b.minY, b.maxY];
    final zs = [b.minZ, b.maxZ];
    var acc:Null<FeatureGraphBounds> = null;
    for (x in xs) {
      for (y in ys) {
        for (z in zs) {
          final px = xf.t.x + xf.rx.x * x + xf.ry.x * y + xf.rz.x * z;
          final py = xf.t.y + xf.rx.y * x + xf.ry.y * y + xf.rz.y * z;
          final pz = xf.t.z + xf.rx.z * x + xf.ry.z * y + xf.rz.z * z;
          acc = expandPoint(acc, px, py, pz);
        }
      }
    }
    return acc;
  }

  static function mirrorBounds(b:FeatureGraphBounds, origin:Vec3, unitNormal:Vec3):Null<FeatureGraphBounds> {
    final xs = [b.minX, b.maxX];
    final ys = [b.minY, b.maxY];
    final zs = [b.minZ, b.maxZ];
    var acc:Null<FeatureGraphBounds> = null;
    for (x in xs) {
      for (y in ys) {
        for (z in zs) {
          final d = (x - origin.x) * unitNormal.x + (y - origin.y) * unitNormal.y + (z - origin.z) * unitNormal.z;
          acc = expandPoint(acc, x - 2.0 * d * unitNormal.x, y - 2.0 * d * unitNormal.y, z - 2.0 * d * unitNormal.z);
        }
      }
    }
    return acc;
  }

  static function expandArcBounds(acc:Null<FeatureGraphBounds>, center:Vec3, u:Vec3, v:Vec3,
      r:Float, angleRad:Float):Null<FeatureGraphBounds> {
    var out = acc;
    final twoPi = 2.0 * Math.PI;
    function addAngle(theta:Float):Void {
      final ct = Math.cos(theta);
      final st = Math.sin(theta);
      out = expandPoint(out, center.x + r * (u.x * ct + v.x * st), center.y + r * (u.y * ct + v.y * st),
        center.z + r * (u.z * ct + v.z * st));
    }
    addAngle(0.0);
    addAngle(angleRad);
    final pairs = [
      {uk: u.x, vk: v.x},
      {uk: u.y, vk: v.y},
      {uk: u.z, vk: v.z}
    ];
    for (p in pairs) {
      if (p.uk * p.uk + p.vk * p.vk <= 1e-24) continue;
      var t0 = Math.atan2(p.vk, p.uk);
      if (t0 < 0.0) t0 += twoPi;
      if (t0 > 0.0 && t0 < angleRad) addAngle(t0);
      var t1 = t0 + Math.PI;
      if (t1 >= twoPi) t1 -= twoPi;
      if (t1 > 0.0 && t1 < angleRad) addAngle(t1);
    }
    return out;
  }
}
