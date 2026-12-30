package materia.cabinetry;

import materia.cabinetry.PanelCnc.RouterProfile;
import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;

internal struct LoopEmitContext {
  public final cfg:RouterProfile;
  public final highZ:Float;
  public final clearZ:Float;
}

internal struct LoopPassSpec {
  public final edges:Array<ProfileEdge>;
  public final passDepths:Array<Float>;
  public final startZMm:Float;
  public final tabs:Array<Array<TabInterval>>;
  public final applyTabsOnFinalPass:Bool;
  public final tabZMm:Float;
  public final featureRef:String;
}

internal typedef TabInterval = {
  final startMm:Float;
  final endMm:Float;
}

internal typedef ProfileEdge = {
  final x0:Float;
  final y0:Float;
  final x1:Float;
  final y1:Float;
  final length:Float;
}

/** Depths, feeds and provenance shared by every edge of one profile pass. */
internal typedef EdgeCut = {
  final zMm:Float;
  final tabZMm:Float;
  final feedMmMin:Float;
  final plungeMmMin:Float;
  final featureRef:String;
}

/** Stateful SI toolpath motion accumulator tracking current tool position, distances, and cycle time. */
internal class MotionBuilder {
  public final ops:Array<ToolpathOp> = [];
  public var cutLengthMm:Float = 0.0;
  public var rapidLengthMm:Float = 0.0;
  public var estimatedMinutes:Float = 0.0;
  public var curX:Float;
  public var curY:Float;
  public var curZ:Float;
  var opIndex:Int = 1;

  public function new(startX:Float, startY:Float, startZ:Float, final rapidRateMmMin:Float) {
    curX = startX;
    curY = startY;
    curZ = startZ;
  }

  public function nextProv(?featureRef:String):Provenance {
    final p = Provenance.cam(opIndex, featureRef);
    opIndex++;
    return p;
  }

  public function pushOp(op:ToolpathOp):Void ops.push(op);

  public function rapidTo(xMm:Float, yMm:Float, zMm:Float, kind:MoveKind = Rapid, ?featureRef:String):Void {
    final dx = xMm - curX;
    final dy = yMm - curY;
    final dz = zMm - curZ;
    final dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (dist <= 1e-6) return;
    ops.push(ToolpathOp.Move(kind,
      PathGeometry.Line(Vec3(curX / 1000.0, curY / 1000.0, curZ / 1000.0),
      Vec3(xMm / 1000.0, yMm / 1000.0, zMm / 1000.0)),
      0.0, 0.0, nextProv(featureRef)));
    rapidLengthMm += dist;
    estimatedMinutes += dist / rapidRateMmMin;
    curX = xMm;
    curY = yMm;
    curZ = zMm;
  }

  public function linearTo(xMm:Float, yMm:Float, zMm:Float, feedMmMin:Float, kind:MoveKind = Cut,
      ?featureRef:String):Void {
    final dx = xMm - curX;
    final dy = yMm - curY;
    final dz = zMm - curZ;
    final dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (dist <= 1e-6) return;
    ops.push(ToolpathOp.Move(kind,
      PathGeometry.Line(Vec3(curX / 1000.0, curY / 1000.0, curZ / 1000.0),
      Vec3(xMm / 1000.0, yMm / 1000.0, zMm / 1000.0)),
      feedMmMin / 60000.0, 0.0, nextProv(featureRef)));
    cutLengthMm += dist;
    estimatedMinutes += dist / feedMmMin;
    curX = xMm;
    curY = yMm;
    curZ = zMm;
  }
}

/** Low-level CNC router toolpath kinematics: pass depth scheduling, holding-tab planning, and ramped loop emission. */
internal class PanelCncMotion {
  static inline final EPS = 1e-6;

  public static function round3(v:Float):Float return v.roundTo(3);

  public static function computePassDepths(totalDepthMm:Float, passCount:Int):Array<Float> {
    final out:Array<Float> = [];
    for (i in 1...(passCount + 1)) {
      final depth = i == passCount ? totalDepthMm : round3(totalDepthMm * i / passCount);
      out.push(-depth);
    }
    return out;
  }

  public static function clampTabZ(thicknessMm:Float, tabHeightMm:Float, finalZMm:Float):Float {
    final raw = -(thicknessMm - tabHeightMm);
    if (raw > 0.0) return 0.0;
    if (raw < finalZMm) return finalZMm;
    return round3(raw);
  }

  public static function planTabsForEdges(edges:Array<ProfileEdge>, tabCount:Int,
      tabWidthMm:Float):Array<Array<TabInterval>> {
    final result:Array<Array<TabInterval>> = [[], [], [], []];
    if (tabCount <= 0 || tabWidthMm <= EPS) return result;

    // Prioritize the two longest opposite edges so 2 tabs always balance symmetrically across the panel.
    final horizontalLonger = edges[0].length >= edges[1].length;
    final priorityOrder = horizontalLonger ? [0, 2, 1, 3] : [1, 3, 0, 2];

    final counts = [0, 0, 0, 0];
    var eligibleAny = false;
    for (idx in priorityOrder) {
      if (maxTabsOnEdge(edges[idx].length, tabWidthMm) > 0) {
        eligibleAny = true;
        break;
      }
    }
    if (!eligibleAny) return result;

    var remaining = tabCount;
    var safety = 0;
    while (remaining > 0 && safety < tabCount * 4 + 4) {
      safety++;
      var placedThisRound = false;
      for (idx in priorityOrder) {
        if (remaining <= 0) break;
        final cap = maxTabsOnEdge(edges[idx].length, tabWidthMm);
        if (counts[idx] < cap) {
          counts[idx]++;
          remaining--;
          placedThisRound = true;
        }
      }
      if (!placedThisRound) break;
    }

    for (eIdx in 0...4) {
      final k = counts[eIdx];
      if (k <= 0) continue;
      final len = edges[eIdx].length;
      final halfW = tabWidthMm * 0.5;
      for (j in 0...k) {
        final center = len * (j + 1) / (k + 1);
        final start = round3(Math.max(1.0, center - halfW));
        final end = round3(Math.min(len - 1.0, center + halfW));
        if (end - start > EPS) {
          result[eIdx].push({startMm: start, endMm: end});
        }
      }
    }
    return result;
  }

  public static function maxTabsOnEdge(edgeLengthMm:Float, tabWidthMm:Float):Int {
    final cornerMargin = Math.min(10.0, edgeLengthMm * 0.15);
    final usable = edgeLengthMm - 2.0 * cornerMargin;
    if (usable < tabWidthMm + 2.0) return 0;
    return Math.max(1, Math.floor(usable / (tabWidthMm + 10.0))).toInt();
  }

  public static function rectEdges(x0:Float, y0:Float, x1:Float, y1:Float):Array<ProfileEdge> return [
    {x0: x0, y0: y0, x1: x1, y1: y0, length: x1 - x0},
    {x0: x1, y0: y0, x1: x1, y1: y1, length: y1 - y0},
    {x0: x1, y0: y1, x1: x0, y1: y1, length: x1 - x0},
    {x0: x0, y0: y1, x1: x0, y1: y0, length: y1 - y0}
  ];

  public static function emitLoopPasses(motion:MotionBuilder, spec:LoopPassSpec, ctx:LoopEmitContext):Void {
    final cfg = ctx.cfg;
    final edges = spec.edges;
    final e0 = edges[0];
    final x0 = e0.x0;
    final y0 = e0.y0;
    final ref = spec.featureRef;
    final useRamp = cfg.rampLengthMm > EPS && e0.length >= 2.0;

    motion.rapidTo(motion.curX, motion.curY, ctx.highZ, MoveKind.Retract, ref);
    motion.rapidTo(x0, y0, ctx.highZ, MoveKind.Rapid, ref);
    motion.rapidTo(x0, y0, ctx.clearZ, MoveKind.Rapid, ref);

    if (!useRamp) {
      for (pIdx in 0...spec.passDepths.length) {
        final zMm = spec.passDepths[pIdx];
        final isFinalPass = spec.applyTabsOnFinalPass && pIdx == spec.passDepths.length - 1;
        motion.linearTo(x0, y0, zMm, cfg.plungeMmMin, MoveKind.Plunge, ref);
        for (eIdx in 0...edges.length) {
          final tabs = isFinalPass ? spec.tabs[eIdx] : [];
          emitProfileEdge(motion, edges[eIdx], tabs, {
            zMm: zMm,
            tabZMm: spec.tabZMm,
            feedMmMin: cfg.feedMmMin,
            plungeMmMin: cfg.plungeMmMin,
            featureRef: ref
          });
        }
      }
      motion.rapidTo(motion.curX, motion.curY, ctx.highZ, MoveKind.Retract, ref);
      return;
    }

    final ux = (e0.x1 - e0.x0) / e0.length;
    final uy = (e0.y1 - e0.y0) / e0.length;
    // Controlled linear approach to rampStartZ (Z = 0.0 on first pass, or already-milled roughZ on skim pass).
    motion.linearTo(x0, y0, spec.startZMm, cfg.plungeMmMin, MoveKind.Cut, ref);

    for (pIdx in 0...spec.passDepths.length) {
      final zMm = spec.passDepths[pIdx];
      final prevZ = pIdx == 0 ? spec.startZMm : spec.passDepths[pIdx - 1];
      final isFinalPass = spec.applyTabsOnFinalPass && pIdx == spec.passDepths.length - 1;
      final tabs0 = isFinalPass ? spec.tabs[0] : [];

      var rampLen = round3(Math.min(cfg.rampLengthMm, e0.length * 0.5));
      if (tabs0.length > 0 && tabs0[0].startMm < rampLen + 0.5) {
        rampLen = round3(Math.max(0.0, tabs0[0].startMm - 0.5));
      }

      if (pIdx > 0) {
        // Return along the already-cleared kerf from previous ramp cleanup end back to (x0, y0) at prevZ.
        motion.linearTo(x0, y0, prevZ, cfg.feedMmMin, MoveKind.Cut, ref);
      }

      final cut:EdgeCut = {
        zMm: zMm,
        tabZMm: spec.tabZMm,
        feedMmMin: cfg.feedMmMin,
        plungeMmMin: cfg.plungeMmMin,
        featureRef: ref
      };

      if (rampLen < 1.0) {
        motion.linearTo(x0, y0, zMm, cfg.plungeMmMin, MoveKind.Plunge, ref);
        for (eIdx in 0...edges.length) {
          emitProfileEdge(motion, edges[eIdx], isFinalPass ? spec.tabs[eIdx] : [], cut);
        }
        continue;
      }

      final rampEndX = round3(e0.x0 + ux * rampLen);
      final rampEndY = round3(e0.y0 + uy * rampLen);
      // 3D linear ramp along the entry edge from (x0, y0, prevZ) to (rampEndX, rampEndY, zMm).
      motion.linearTo(rampEndX, rampEndY, zMm, cfg.feedMmMin, MoveKind.Ramp, ref);

      // Finish the remainder of edge 0 at constant depth zMm.
      final restEdge0:ProfileEdge = {
        x0: rampEndX,
        y0: rampEndY,
        x1: e0.x1,
        y1: e0.y1,
        length: e0.length - rampLen
      };
      final shiftedTabs0:Array<TabInterval> = [
        for (t in tabs0) {startMm: round3(t.startMm - rampLen), endMm: round3(t.endMm - rampLen)}
      ];
      emitProfileEdge(motion, restEdge0, shiftedTabs0, cut);

      // Cut remaining three perimeter edges at zMm back to (x0, y0, zMm).
      for (eIdx in 1...edges.length) {
        emitProfileEdge(motion, edges[eIdx], isFinalPass ? spec.tabs[eIdx] : [], cut);
      }

      // Flat cleanup pass over the ramped lead-in section so the kerf floor is completely flat at zMm.
      motion.linearTo(rampEndX, rampEndY, zMm, cfg.feedMmMin, MoveKind.Cut, ref);
    }

    motion.rapidTo(motion.curX, motion.curY, ctx.highZ, MoveKind.Retract, ref);
  }

  static function emitProfileEdge(motion:MotionBuilder, edge:ProfileEdge, tabs:Array<TabInterval>,
      cut:EdgeCut):Void {
    final zMm = cut.zMm;
    final tabZMm = cut.tabZMm;
    final feedMmMin = cut.feedMmMin;
    final plungeMmMin = cut.plungeMmMin;
    final featureRef = cut.featureRef;
    if (tabs.length == 0 || tabZMm <= zMm + EPS) {
      motion.linearTo(edge.x1, edge.y1, zMm, feedMmMin, MoveKind.Cut, featureRef);
      return;
    }
    final ux = (edge.x1 - edge.x0) / edge.length;
    final uy = (edge.y1 - edge.y0) / edge.length;

    for (tab in tabs) {
      final sx = round3(edge.x0 + ux * tab.startMm);
      final sy = round3(edge.y0 + uy * tab.startMm);
      final ex = round3(edge.x0 + ux * tab.endMm);
      final ey = round3(edge.y0 + uy * tab.endMm);
      // Cut to tab entry, lift to tabZMm, traverse across tab, plunge back to final depth.
      motion.linearTo(sx, sy, zMm, feedMmMin, MoveKind.Cut, featureRef);
      motion.linearTo(sx, sy, tabZMm, feedMmMin, MoveKind.Cut, featureRef);
      motion.linearTo(ex, ey, tabZMm, feedMmMin, MoveKind.Cut, featureRef);
      motion.linearTo(ex, ey, zMm, plungeMmMin, MoveKind.Plunge, featureRef);
    }
    motion.linearTo(edge.x1, edge.y1, zMm, feedMmMin, MoveKind.Cut, featureRef);
  }
}
