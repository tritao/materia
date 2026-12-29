package materia.project.drawing;

import materia.project.drawing.DrawingProjection.DrawingArc;
import materia.project.drawing.DrawingProjection.DrawingBounds;
import materia.project.drawing.DrawingProjection.DrawingCallout;
import materia.project.drawing.DrawingProjection.DrawingLine;
import materia.project.drawing.DrawingProjection.ProjectedDrawingView;
import materia.project.drawing.HoleCalloutExtractor.DrawingFeatureMetadata;
import materia.project.drawing.HoleCalloutExtractor.DrawingHoleFeature;
import materia.project.drawing.HoleCalloutExtractor.DrawingThreadFeature;

/** Model-space linear pitch dimension emitted between aligned hole centers. */
typedef DrawingLinearDimension = {
  final x1:Float;
  final y1:Float;
  final x2:Float;
  final y2:Float;
  final horizontal:Bool;
  final valueMm:Float;
  final label:String;
}

/** Orthonormal 3D projection frame and unit scale for `DrawingAnnotationGenerator.generate`. */
typedef DrawingProjectionBasis = {
  dirX:Float,
  dirY:Float,
  dirZ:Float,
  rightX:Float,
  rightY:Float,
  rightZ:Float,
  upX:Float,
  upY:Float,
  upZ:Float,
  unitScale:Float
}

/** Structured 2D engineering annotations generated for an orthographic view. */
typedef DrawingViewAnnotations = {
  final centermarks:Array<DrawingLine>;
  final pitchCircles:Array<DrawingArc>;
  final holeCallouts:Array<DrawingCallout>;
  final pitchDimensions:Array<DrawingLinearDimension>;
}

private class ConcentricCircleGroup {
  public var hasRecess:Bool;
  public var isOuterContour:Bool;
  public var coveredByThread:Bool;
  public var coveredByBcd:Bool = false;
  public var meta:Null<DrawingHoleFeature> = null;

  public function new(public var cx:Float, public var cy:Float, public final radii:Array<Float>,
      public var innerR:Float, public var outerR:Float,
      flags:{hasRecess:Bool, isOuterContour:Bool, coveredByThread:Bool}) {
    hasRecess = flags.hasRecess;
    isOuterContour = flags.isOuterContour;
    coveredByThread = flags.coveredByThread;
  }
}

private class RawCircleGroup {
  public var count:Int = 1;
  public final entries:Array<{r:Float, visible:Bool, isThread:Bool}>;

  public function new(public var cx:Float, public var cy:Float, first:{r:Float, visible:Bool, isThread:Bool}) {
    entries = [first];
  }
}

private typedef BoltCirclePattern = {
  final cx:Float;
  final cy:Float;
  final radius:Float;
  final members:Array<ConcentricCircleGroup>;
}

/**
 * Pure 2D engineering annotation generator for orthographic mechanical drawing views.
 *
 * Automatically derives:
 * 1. Concentric circle grouping (merging bore + counterbore/countersink circles and separating outer flange ODs).
 * 2. ISO centermarks (`+` crosshair extending cleanly past each hole/circle outer radius).
 * 3. Bolt-circle pitch circles (`>= 3` equal-signature holes on a common circle within `0.05 mm`) with radial ticks.
 * 4. Deduplicated ISO/ASME engineering hole and thread callouts (`Ø6.6 THRU`, `⌴`, `⌵`, `↧`, `ON ØBCD`, `M8×1.25`).
 * 5. Center-to-center pitch dimensions for `>= 2` aligned non-BCD hole centers along X or Y.
 */
class DrawingAnnotationGenerator {
  static inline final END_THREAD_NOTE:String = "thread:";
  static inline final SIDE_THREAD_NOTE:String = "thread-side:";
  static inline final CENTER_TOL_MM:Float = 0.05;
  static inline final RADIUS_TOL_MM:Float = 0.05;
  static inline final BCD_FIT_TOL_MM:Float = 0.05;
  static inline final BCD_ANGLE_TOL_DEG:Float = 1.8;
  static inline final META_MATCH_CENTER_TOL_MM:Float = 0.25;
  static inline final META_MATCH_DIA_TOL_MM:Float = 0.25;
  static inline final MAX_AUTO_CALLOUTS_PER_VIEW:Int = 8;
  static inline final MAX_PITCH_DIMS_PER_AXIS:Int = 4;

  /** Empty annotation bundle (used for isometric views or views with no circular features). */
  public static function empty():DrawingViewAnnotations {
    return {
      centermarks: [],
      pitchCircles: [],
      holeCallouts: [],
      pitchDimensions: []
    };
  }

  /**
   * A sheet calls each thread out once: on a view looking down its axis when there is one, otherwise on the first
   * view showing it side-on. The given views are not changed.
   */
  public static function onceEachThreadNote(views:Array<ProjectedDrawingView>):Array<ProjectedDrawingView> {
    final owner = Map<String, String>();
    for (prefix in [END_THREAD_NOTE, SIDE_THREAD_NOTE]) {
      for (view in views) {
        for (note in view.annotations?.holeCallouts ?? []) {
          if (note.faceName.startsWith(prefix) && !owner.exists(note.faceName.removePrefix(prefix))) {
            owner.set(note.faceName.removePrefix(prefix), view.viewId);
          }
        }
      }
    }
    return [for (view in views) withoutRepeatedNotes(view, owner)];
  }

  static function withoutRepeatedNotes(view:ProjectedDrawingView, owner:Map<String, String>):ProjectedDrawingView {
    final annotations = view.annotations;
    if (annotations == null) return view;
    final kept = [for (note in annotations.holeCallouts) {
      final key = note.faceName.removePrefix(END_THREAD_NOTE).removePrefix(SIDE_THREAD_NOTE);
      if (!owner.exists(key) || owner.get(key) == view.viewId) note;
    }];
    if (kept.length == annotations.holeCallouts.length) return view;
    return {
      partId: view.partId,
      viewId: view.viewId,
      lengthUnit: view.lengthUnit,
      lines: view.lines,
      arcs: view.arcs,
      callouts: view.callouts,
      bounds: view.bounds,
      annotations: {
        centermarks: annotations.centermarks,
        pitchCircles: annotations.pitchCircles,
        holeCallouts: kept,
        pitchDimensions: annotations.pitchDimensions
      },
      componentAnchors: view.componentAnchors,
      explosionTrails: view.explosionTrails
    };
  }

  /**
   * Generate structured centermarks, pitch circles, hole/thread callouts, and center-to-center
   * pitch dimensions for a projected orthographic view.
   */
  public static function generate(viewId:String, arcs:Array<DrawingArc>, existingCallouts:Array<DrawingCallout>,
      geomBounds:DrawingBounds, basis:DrawingProjectionBasis,
      ?features:DrawingFeatureMetadata):DrawingViewAnnotations {
    if (viewId == "Isometric" || viewId.toLowerCase().contains("iso")) return empty();

    final spanX = Math.max(1e-6, geomBounds.maxX - geomBounds.minX);
    final spanY = Math.max(1e-6, geomBounds.maxY - geomBounds.minY);
    final minSpan = Math.min(spanX, spanY);

    final centermarks:Array<DrawingLine> = [];
    final pitchCircles:Array<DrawingArc> = [];
    final holeCallouts:Array<DrawingCallout> = [];
    final pitchDimensions:Array<DrawingLinearDimension> = [];

    // 1. Collect all full circular arcs and group concentric circles sharing a center within 0.05 mm.
    final groups = groupConcentricCircles(arcs, geomBounds, minSpan);

    // 2. Match optional `.part.hxon` hole metadata onto end-on projected hole groups.
    if (features != null && features.holes.length > 0) {
      matchHoleMetadata(groups, features.holes, basis);
    }

    // 3. Emit parametric `.part.hxon` thread callouts (avoiding duplicates with existing ThreadRenderData callouts).
    if (features != null && features.threads.length > 0) {
      appendMetadataThreadCallouts(holeCallouts, groups, existingCallouts, features.threads, basis, geomBounds);
    }

    // 4. Emit one merged centermark per concentric circle center at the largest outer radius.
    final centermarkCenters:Array<{x:Float, y:Float, maxR:Float}> = [];
    for (g in groups) {
      var foundIndex = -1;
      for (i in 0...centermarkCenters.length) {
        final c = centermarkCenters[i];
        final dx = c.x - g.cx;
        final dy = c.y - g.cy;
        if (Math.sqrt(dx * dx + dy * dy) <= CENTER_TOL_MM * 2.0) {
          foundIndex = i;
          break;
        }
      }
      if (foundIndex < 0) {
        centermarkCenters.push({x: g.cx, y: g.cy, maxR: g.outerR});
      } else {
        final existing = centermarkCenters[foundIndex];
        if (g.outerR > existing.maxR) {
          centermarkCenters[foundIndex] = {x: existing.x, y: existing.y, maxR: g.outerR};
        }
      }
    }
    for (c in centermarkCenters) {
      emitCentermark(centermarks, c.x, c.y, c.maxR);
    }

    // 5. Detect bolt-circle patterns (>= 3 equal-signature holes on a common circle within 0.05 mm).
    final holeGroups = [
      for (g in groups)
        if (!g.isOuterContour && !g.coveredByThread) g
    ];
    final bcds = detectBoltCircles(holeGroups, groups, spanX, spanY);

    final calloutEntries:Array<{priority:Int, callout:DrawingCallout}> = [];
    for (bcd in bcds) {
      pitchCircles.push({
        cx: bcd.cx,
        cy: bcd.cy,
        radius: bcd.radius,
        startDeg: 0.0,
        sweepDeg: 360.0,
        style: "pitch-circle"
      });
      // Add centermark at BCD center if not already marked by a concentric bore/flange.
      if (!hasNearbyCenter(centermarkCenters, bcd.cx, bcd.cy, CENTER_TOL_MM * 2.0)) {
        final bcdCrossR = Math.min(bcd.radius * 0.25, 6.0);
        emitCentermark(centermarks, bcd.cx, bcd.cy, bcdCrossR);
        centermarkCenters.push({x: bcd.cx, y: bcd.cy, maxR: bcdCrossR});
      }
      // Radial tick marks on each member hole along the pitch circle.
      for (member in bcd.members) {
        emitRadialTick(centermarks, bcd.cx, bcd.cy, member.cx, member.cy, member.outerR);
      }
      final anchor = pickBestCalloutAnchor(bcd.members, geomBounds);
      final text = formatHoleCallout(anchor, bcd.members.length, bcd.radius * 2.0);
      final rim = circleRimAnchor(anchor.cx, anchor.cy, anchor.outerR, geomBounds);
      calloutEntries.push({
        priority: 300 + bcd.members.length,
        callout: DrawingCallout(geomBounds.maxX + 7.0, rim.y, rim.x, rim.y, text,
          'bcd:${fmtCompact(bcd.radius * 2.0)}')
      });
    }

    // 6. Deduplicate remaining non-BCD hole callouts by formatted engineering string.
    final remainingHoles = [for (g in holeGroups) if (!g.coveredByBcd) g];
    final bySignature = Map<String, Array<ConcentricCircleGroup>>();
    final sigOrder:Array<String> = [];
    for (g in remainingHoles) {
      final sig = formatHoleCallout(g, 1, 0.0);
      final list = bySignature.get(sig);
      if (list == null) {
        bySignature.set(sig, [g]);
        sigOrder.push(sig);
      } else {
        list.push(g);
      }
    }
    for (sig in sigOrder) {
      final members = bySignature.get(sig);
      if (members == null || members.length == 0) continue;
      final anchor = pickBestCalloutAnchor(members, geomBounds);
      final text = formatHoleCallout(anchor, members.length, 0.0);
      final rim = circleRimAnchor(anchor.cx, anchor.cy, anchor.outerR, geomBounds);
      final priority = (anchor.hasRecess ? 200 : 100) + members.length * 5
        + (anchor.meta != null ? 25 : 0);
      calloutEntries.push({
        priority: priority,
        callout: DrawingCallout(geomBounds.maxX + 7.0, rim.y, rim.x, rim.y, text,
          'hole:${fmtCompact(anchor.innerR * 2.0)}')
      });
    }

    // Sort deterministically: highest engineering priority first, cap to MAX_AUTO_CALLOUTS_PER_VIEW.
    calloutEntries.sort((a, b) -> {
      final p = std.Comparison.compare(b.priority, a.priority);
      if (p != 0) return p;
      return std.Comparison.compare(a.callout.text, b.callout.text);
    });
    final budget = Math.max(0, MAX_AUTO_CALLOUTS_PER_VIEW - holeCallouts.length).toInt();
    final emitCount = calloutEntries.length < budget ? calloutEntries.length : budget;
    for (i in 0...emitCount) {
      holeCallouts.push(calloutEntries[i].callout);
    }

    // 7. Emit center-to-center pitch dimensions for >= 2 aligned non-BCD holes along X or Y.
    if (remainingHoles.length >= 2) {
      appendPitchDimensions(pitchDimensions, remainingHoles, spanX, spanY);
    }

    return {
      centermarks: centermarks,
      pitchCircles: pitchCircles,
      holeCallouts: holeCallouts,
      pitchDimensions: pitchDimensions
    };
  }

  /** Format an ISO/ASME-style engineering hole callout string. */
  public static function formatHoleCallout(group:ConcentricCircleGroup, count:Int, bcdMm:Float):String {
    final prefix = count > 1 ? '${count}× ' : "";
    final meta = group.meta;
    final boreDia = meta != null && meta.diameter > 1e-4 ? meta.diameter : group.innerR * 2.0;

    var main = 'Ø${fmtMm(boreDia)}';
    if (meta != null) {
      if (meta.throughAll) {
        main += " THRU";
      } else if (meta.depth > 1e-4) {
        main += ' ↧${fmtMm(meta.depth)}';
      }
      if (meta.style == "counterbore" && meta.recessDiameter > boreDia + 0.05) {
        main += ' ⌴ Ø${fmtMm(meta.recessDiameter)}';
        if (meta.recessDepth > 1e-4) main += ' ↧${fmtMm(meta.recessDepth)}';
      } else if (meta.style == "countersink" && meta.recessDiameter > boreDia + 0.05) {
        main += ' ⌵ Ø${fmtMm(meta.recessDiameter)} × ${fmtDeg(meta.countersinkAngleDeg)}°';
      }
    } else if (group.hasRecess && group.outerR > group.innerR + 0.05) {
      main += ' ⌴ Ø${fmtMm(group.outerR * 2.0)}';
    }

    if (bcdMm > 1e-4) {
      main += ' ON Ø${fmtMm(bcdMm)} BCD';
    }
    return prefix + main;
  }

  /** Format an ISO metric thread callout: `M6×1.0 ↧12.0` for a tapped depth, `M8×1.25 × 16.0` for a stud. */
  public static function formatThreadCallout(thread:DrawingThreadFeature):String {
    final pitch = fmtCompact(thread.pitch);
    var text = 'M${fmtCompact(thread.majorDiameter).removeSuffix(".0")}×${pitch.contains(".") ? pitch : '$pitch.0'}';
    if (thread.leftHanded) text += " LH";
    if (thread.length > 1e-4) text += (thread.internal ? " ↧" : " × ") + fmtMm(thread.length);
    return text;
  }

  static function groupConcentricCircles(arcs:Array<DrawingArc>, geomBounds:DrawingBounds,
      minSpan:Float):Array<ConcentricCircleGroup> {
    final rawCircles:Array<{cx:Float, cy:Float, r:Float, visible:Bool, isThread:Bool}> = [];
    for (arc in arcs) {
      if (Math.abs(arc.sweepDeg) < 359.999) continue;
      if (!Math.isFinite(arc.cx) || !Math.isFinite(arc.cy) || !Math.isFinite(arc.radius) || arc.radius < 0.25) {
        continue;
      }
      if (arc.style == "centre" || arc.style == "center" || arc.style == "pitch-circle"
        || arc.style == "centermark") {
        continue;
      }
      final isThread = arc.style == "thread-major" || arc.style == "thread-minor";
      final isVisible = arc.style == "visible" || isThread;
      if (!isVisible && arc.style != "hidden") continue;
      rawCircles.push({cx: arc.cx, cy: arc.cy, r: arc.radius, visible: isVisible, isThread: isThread});
    }

    final rawGroups:Array<RawCircleGroup> = [];

    for (c in rawCircles) {
      var matched:Null<RawCircleGroup> = null;
      for (g in rawGroups) {
        final dx = c.cx - g.cx;
        final dy = c.cy - g.cy;
        if (Math.sqrt(dx * dx + dy * dy) <= CENTER_TOL_MM) {
          matched = g;
          break;
        }
      }
      if (matched == null) {
        rawGroups.push(RawCircleGroup(c.cx, c.cy, {r: c.r, visible: c.visible, isThread: c.isThread}));
      } else {
        final n = matched.count + 1;
        matched.cx = (matched.cx * matched.count + c.cx) / n;
        matched.cy = (matched.cy * matched.count + c.cy) / n;
        matched.count = n;
        var dup = false;
        for (idx in 0...matched.entries.length) {
          final e = matched.entries[idx];
          if (Math.abs(e.r - c.r) <= RADIUS_TOL_MM) {
            matched.entries[idx] = {
              r: (e.r + c.r) * 0.5,
              visible: e.visible || c.visible,
              isThread: e.isThread || c.isThread
            };
            dup = true;
            break;
          }
        }
        if (!dup) matched.entries.push({r: c.r, visible: c.visible, isThread: c.isThread});
      }
    }

    final groups:Array<ConcentricCircleGroup> = [];
    for (rg in rawGroups) {
      if (rg.entries.length == 0) continue;
      rg.entries.sort((a, b) -> std.Comparison.compare(a.r, b.r));

      final radii = [for (e in rg.entries) e.r];
      final hasThread = rg.entries.exists(e -> e.isThread);
      final largestR = radii[radii.length - 1];
      final touchesBoundary = isOuterFlangeCircle(rg.cx, rg.cy, largestR, geomBounds, minSpan);

      if (touchesBoundary && radii.length >= 2) {
        // Keep the inner bore/stepped hole separate from the outer flange OD contour.
        final innerRadii = radii.slice(0, radii.length - 1);
        final innerR = innerRadii[0];
        var outerHoleR = innerR;
        var hasRecess = false;
        if (innerRadii.length >= 2) {
          final cand = innerRadii[1];
          final ratio = cand / Math.max(1e-6, innerR);
          if (ratio >= 1.12 && ratio <= 2.8) {
            outerHoleR = cand;
            hasRecess = true;
          }
        }
        // Emit outer contour marker (for full centermark span) plus inner bore feature.
        groups.push(ConcentricCircleGroup(rg.cx, rg.cy, innerRadii, innerR, outerHoleR, {
          hasRecess: hasRecess,
          isOuterContour: false,
          coveredByThread: hasThread
        }));
        // Also ensure outer flange receives its full-diameter centermark via a contour entry
        // only if the outer OD is significantly larger than the inner bore.
        if (largestR > outerHoleR * 1.4) {
          groups.push(ConcentricCircleGroup(rg.cx, rg.cy, [largestR], largestR, largestR, {
            hasRecess: false,
            isOuterContour: true,
            coveredByThread: false
          }));
        }
        continue;
      }

      if (touchesBoundary) {
        groups.push(ConcentricCircleGroup(rg.cx, rg.cy, radii, largestR, largestR, {
          hasRecess: false,
          isOuterContour: true,
          coveredByThread: hasThread
        }));
        continue;
      }

      final innerR = radii[0];
      var outerR = innerR;
      var hasRecess = false;
      if (radii.length >= 2) {
        final cand = radii[1];
        final ratio = cand / Math.max(1e-6, innerR);
        if (ratio >= 1.12 && ratio <= 2.8) {
          outerR = cand;
          hasRecess = true;
        }
      }
      groups.push(ConcentricCircleGroup(rg.cx, rg.cy, radii, innerR, outerR, {
        hasRecess: hasRecess,
        isOuterContour: false,
        coveredByThread: hasThread
      }));
    }

    // Keep deterministic ordering by (cx, cy, innerR).
    groups.sort((a, b) -> {
      final dx = std.Comparison.compare(a.cx, b.cx);
      if (dx != 0) return dx;
      final dy = std.Comparison.compare(a.cy, b.cy);
      if (dy != 0) return dy;
      return std.Comparison.compare(a.innerR, b.innerR);
    });
    return groups;
  }

  static function isOuterFlangeCircle(cx:Float, cy:Float, r:Float, bounds:DrawingBounds, minSpan:Float):Bool {
    final tol = Math.max(0.25, minSpan * 0.005);
    var touches = 0;
    if (Math.abs((cx - r) - bounds.minX) <= tol) touches++;
    if (Math.abs((cx + r) - bounds.maxX) <= tol) touches++;
    if (Math.abs((cy - r) - bounds.minY) <= tol) touches++;
    if (Math.abs((cy + r) - bounds.maxY) <= tol) touches++;
    return touches >= 3 || r * 2.0 >= minSpan * 0.92;
  }

  static function matchHoleMetadata(groups:Array<ConcentricCircleGroup>, holes:Array<DrawingHoleFeature>,
      basis:DrawingProjectionBasis):Void {
    final unmatchedHoles:Array<{h:DrawingHoleFeature, px:Float, py:Float}> = [];
    for (h in holes) {
      final dotDir = Math.abs(h.nx * basis.dirX + h.ny * basis.dirY + h.nz * basis.dirZ);
      if (dotDir < 0.995) continue;
      final px = (h.cx * basis.rightX + h.cy * basis.rightY + h.cz * basis.rightZ) * basis.unitScale;
      final py = (h.cx * basis.upX + h.cy * basis.upY + h.cz * basis.upZ) * basis.unitScale;

      var best:Null<ConcentricCircleGroup> = null;
      var bestDist = META_MATCH_CENTER_TOL_MM;
      for (g in groups) {
        if (g.isOuterContour || g.coveredByThread || g.meta != null) continue;
        final dx = g.cx - px;
        final dy = g.cy - py;
        final d = Math.sqrt(dx * dx + dy * dy);
        if (d > bestDist) continue;
        final diaDiff = Math.abs(g.innerR * 2.0 - h.diameter);
        if (diaDiff <= META_MATCH_DIA_TOL_MM) {
          bestDist = d;
          best = g;
        }
      }
      if (best != null) {
        applyHoleMeta(best, h);
      } else {
        unmatchedHoles.push({h: h, px: px, py: py});
      }
    }

    // Second pass: accommodate slight sequential face-centroid drift (< 2.0 mm) when bore & recess diameters match tightly.
    for (entry in unmatchedHoles) {
      final h = entry.h;
      var best:Null<ConcentricCircleGroup> = null;
      var bestDist = 2.0;
      for (g in groups) {
        if (g.isOuterContour || g.coveredByThread || g.meta != null) continue;
        if (Math.abs(g.innerR * 2.0 - h.diameter) > 0.1) continue;
        if (h.style != "plain" && h.recessDiameter > h.diameter + 0.05) {
          if (!g.hasRecess || Math.abs(g.outerR * 2.0 - h.recessDiameter) > 0.15) continue;
        }
        final dx = g.cx - entry.px;
        final dy = g.cy - entry.py;
        final d = Math.sqrt(dx * dx + dy * dy);
        if (d <= bestDist) {
          bestDist = d;
          best = g;
        }
      }
      if (best != null) applyHoleMeta(best, h);
    }
  }

  static function applyHoleMeta(group:ConcentricCircleGroup, h:DrawingHoleFeature):Void {
    group.meta = h;
    if (h.style != "plain" && h.recessDiameter > h.diameter + 0.05) {
      group.hasRecess = true;
      if (h.recessDiameter * 0.5 > group.outerR) group.outerR = h.recessDiameter * 0.5;
    }
  }

  static function appendMetadataThreadCallouts(out:Array<DrawingCallout>, groups:Array<ConcentricCircleGroup>,
      existingCallouts:Array<DrawingCallout>,
      threads:Array<DrawingThreadFeature>,
      basis:DrawingProjectionBasis, geomBounds:DrawingBounds):Void {
    final grouped = Map<String, {anchorX:Float, anchorY:Float, count:Int, endOn:Bool}>();
    final order:Array<String> = [];

    for (t in threads) {
      final dotDir = Math.abs(t.nx * basis.dirX + t.ny * basis.dirY + t.nz * basis.dirZ);
      final isEndOn = dotDir >= 0.92;
      final isSideOn = dotDir <= 0.1;
      if (!isEndOn && !isSideOn) continue;

      final px = (t.cx * basis.rightX + t.cy * basis.rightY + t.cz * basis.rightZ) * basis.unitScale;
      final py = (t.cx * basis.upX + t.cy * basis.upY + t.cz * basis.upZ) * basis.unitScale;

      // Skip if an OCCT ThreadRenderData callout already covers this thread location.
      var alreadyCovered = false;
      for (existing in existingCallouts) {
        final dx = existing.leaderX - px;
        final dy = existing.leaderY - py;
        if (Math.sqrt(dx * dx + dy * dy) <= Math.max(t.majorDiameter, 2.0)) {
          alreadyCovered = true;
          break;
        }
      }
      if (alreadyCovered) continue;

      // Suppress plain-hole callout on matching end-on circle so the thread callout owns it.
      if (isEndOn) {
        for (g in groups) {
          if (g.isOuterContour) continue;
          final dx = g.cx - px;
          final dy = g.cy - py;
          if (Math.sqrt(dx * dx + dy * dy) <= META_MATCH_CENTER_TOL_MM
            && Math.abs(g.innerR * 2.0 - t.majorDiameter) <= Math.max(1.5, t.pitch * 1.5)) {
            g.coveredByThread = true;
          }
        }
      }

      final baseText = formatThreadCallout(t);
      final rim = isEndOn
        ? circleRimAnchor(px, py, t.majorDiameter * 0.5, geomBounds)
        : {x: px, y: py};
      final existing = grouped.get(baseText);
      if (existing == null) {
        grouped.set(baseText, {anchorX: rim.x, anchorY: rim.y, count: 1, endOn: isEndOn});
        order.push(baseText);
      } else {
        final useRim = rim.x > existing.anchorX;
        grouped.set(baseText, {
          anchorX: useRim ? rim.x : existing.anchorX,
          anchorY: useRim ? rim.y : existing.anchorY,
          count: existing.count + 1,
          endOn: existing.endOn || isEndOn
        });
      }
    }

    for (baseText in order) {
      final entry = grouped.get(baseText);
      if (entry == null) continue;
      final text = entry.count > 1 ? '${entry.count}× $baseText' : baseText;
      out.push(DrawingCallout(geomBounds.maxX + 7.0, entry.anchorY, entry.anchorX, entry.anchorY,
        text,
        (entry.endOn ? END_THREAD_NOTE : SIDE_THREAD_NOTE) + baseText));
    }
  }

  static function detectBoltCircles(holeGroups:Array<ConcentricCircleGroup>,
      allGroups:Array<ConcentricCircleGroup>, spanX:Float, spanY:Float):Array<BoltCirclePattern> {
    if (holeGroups.length < 3) return [];

    // Bucket holes by identical geometric + metadata signature.
    final buckets = Map<String, Array<ConcentricCircleGroup>>();
    final bucketOrder:Array<String> = [];
    for (g in holeGroups) {
      final sig = holeBucketKey(g);
      final list = buckets.get(sig);
      if (list == null) {
        buckets.set(sig, [g]);
        bucketOrder.push(sig);
      } else {
        list.push(g);
      }
    }

    final maxBcdR = Math.max(spanX, spanY) * 1.5;
    final patterns:Array<BoltCirclePattern> = [];

    for (sig in bucketOrder) {
      final bucket = buckets.get(sig);
      if (bucket == null || bucket.length < 3) continue;

      final available = [for (g in bucket) if (!g.coveredByBcd) g];
      while (available.length >= 3) {
        final found = findBestBoltCircle(available, allGroups, maxBcdR);
        if (found == null) break;
        for (m in found.members) m.coveredByBcd = true;
        patterns.push(found);
        var writeIdx = 0;
        for (g in available) {
          if (!g.coveredByBcd) {
            available[writeIdx] = g;
            writeIdx++;
          }
        }
        available.truncate(writeIdx);
      }
    }
    return patterns;
  }

  static function holeBucketKey(g:ConcentricCircleGroup):String {
    final innerKey = Math.fround(g.innerR * 10.0);
    final outerKey = g.hasRecess ? Math.fround(g.outerR * 10.0) : innerKey;
    final meta = g.meta;
    final metaKey = meta == null
      ? ""
      : '|${meta.style}|${meta.throughAll}|${Math.fround(meta.depth * 10.0)}|${Math.fround(meta.recessDepth * 10.0)}';
    return '$innerKey:$outerKey$metaKey';
  }

  static function findBestBoltCircle(candidates:Array<ConcentricCircleGroup>,
      allGroups:Array<ConcentricCircleGroup>, maxBcdR:Float):Null<BoltCirclePattern> {
    final n = candidates.length;
    if (n < 3) return null;

    // Fast path: check if all `n` candidates lie on a single bolt circle.
    final allFit = fitCircleToGroups(candidates);
    if (allFit != null && validateBoltCircle(allFit.cx, allFit.cy, allFit.r, candidates, maxBcdR)) {
      return {cx: allFit.cx, cy: allFit.cy, radius: allFit.r, members: candidates.copy()};
    }

    // General path (for mixed holes): skip subset circle hunting if all candidates already form a pure
    // non-square rectangular grid (e.g. 2x3 or 2x4 rail mounting grid) with no authored BCD metadata.
    final hasAuthoredBcd = candidates.exists(c -> c.meta != null && c.meta.boltCircleDiameter > 1e-4);
    if (!hasAuthoredBcd && isRectangularHoleGrid(candidates)) return null;

    if (n > 24) return null;
    var bestMembers:Null<Array<ConcentricCircleGroup>> = null;
    var bestCx = 0.0;
    var bestCy = 0.0;
    var bestR = 0.0;
    var bestScore = -1.0;

    for (i in 0...n) {
      for (j in i + 1...n) {
        for (k in j + 1...n) {
          final cc = circumcircle(candidates[i].cx, candidates[i].cy,
            candidates[j].cx, candidates[j].cy,
            candidates[k].cx, candidates[k].cy);
          if (cc == null || cc.r > maxBcdR) continue;
          final members:Array<ConcentricCircleGroup> = [];
          for (g in candidates) {
            final d = Math.sqrt((g.cx - cc.cx) * (g.cx - cc.cx) + (g.cy - cc.cy) * (g.cy - cc.cy));
            if (Math.abs(d - cc.r) <= BCD_FIT_TOL_MM) members.push(g);
          }
          if (members.length < 3) continue;
          final refit = fitCircleToGroups(members);
          if (refit == null) continue;
          if (!validateBoltCircle(refit.cx, refit.cy, refit.r, members, maxBcdR)) continue;
          // Prefer larger counts, and give a bonus when BCD shares center with a bore/flange!
          var score = members.length * 100.0;
          for (g in allGroups) {
            final d = Math.sqrt((g.cx - refit.cx) * (g.cx - refit.cx) + (g.cy - refit.cy) * (g.cy - refit.cy));
            if (d <= CENTER_TOL_MM * 2.0) {
              score += 50.0;
              break;
            }
          }
          if (score > bestScore) {
            bestScore = score;
            bestMembers = members;
            bestCx = refit.cx;
            bestCy = refit.cy;
            bestR = refit.r;
          }
        }
      }
    }

    final winners = bestMembers;
    if (winners == null) return null;
    return {cx: bestCx, cy: bestCy, radius: bestR, members: winners};
  }

  static function validateBoltCircle(cx:Float, cy:Float, r:Float, members:Array<ConcentricCircleGroup>,
      maxBcdR:Float):Bool {
    if (members.length < 3 || !Math.isFinite(r) || r > maxBcdR) return false;
    var maxHoleR = 0.0;
    final angles:Array<Float> = [];
    for (m in members) {
      if (m.outerR > maxHoleR) maxHoleR = m.outerR;
      final dx = m.cx - cx;
      final dy = m.cy - cy;
      final d = Math.sqrt(dx * dx + dy * dy);
      if (Math.abs(d - r) > BCD_FIT_TOL_MM) return false;
      var deg = Math.atan2(dy, dx) * 180.0 / Math.PI;
      if (deg < 0.0) deg += 360.0;
      angles.push(deg);
    }
    if (r < maxHoleR * 1.35) return false;

    angles.sort((a, b) -> std.Comparison.compare(a, b));
    final n = angles.length;
    final gaps:Array<Float> = [];
    var maxGap = 0.0;
    var minGap = 360.0;
    for (i in 0...n) {
      final next = i + 1 < n ? angles[i + 1] : angles[0] + 360.0;
      final gap = next - angles[i];
      if (gap < 2.0) return false;
      gaps.push(gap);
      if (gap > maxGap) maxGap = gap;
      if (gap < minGap) minGap = gap;
    }

    // Case 1: Full uniform 360° bolt circle (e.g. 3, 4, 6, 8 equally spaced holes).
    if (maxGap - minGap <= BCD_ANGLE_TOL_DEG) return true;

    // Case 2: Partial equal-spaced bolt-circle arc requires >= 4 holes (3+ equal steps) or explicit BCD metadata,
    // preventing spurious isosceles-triangle matches on rectangular hole grids.
    final hasAuthoredBcd = members.exists(m -> m.meta != null && m.meta.boltCircleDiameter > 1e-4);
    if (n < 4 && !hasAuthoredBcd) return false;
    final spanDeg = 360.0 - maxGap;
    if (spanDeg < 60.0) return false;
    var maxGapSeen = false;
    var refStep = -1.0;
    for (gap in gaps) {
      if (!maxGapSeen && Math.abs(gap - maxGap) <= 1e-6) {
        maxGapSeen = true;
        continue;
      }
      if (refStep < 0.0) {
        refStep = gap;
      } else if (Math.abs(gap - refStep) > BCD_ANGLE_TOL_DEG) {
        return false;
      }
    }
    return refStep > 0.0;
  }

  static function isRectangularHoleGrid(holes:Array<ConcentricCircleGroup>):Bool {
    if (holes.length < 5) return false;
    final xs:Array<Float> = [];
    final ys:Array<Float> = [];
    for (h in holes) {
      if (!xs.exists(x -> Math.abs(x - h.cx) <= 0.15)) xs.push(h.cx);
      if (!ys.exists(y -> Math.abs(y - h.cy) <= 0.15)) ys.push(h.cy);
    }
    return xs.length >= 2 && ys.length >= 2 && xs.length * ys.length == holes.length;
  }

  static function fitCircleToGroups(members:Array<ConcentricCircleGroup>):Null<{cx:Float, cy:Float, r:Float}> {
    final n = members.length;
    if (n < 3) return null;
    if (n == 3) {
      return circumcircle(members[0].cx, members[0].cy, members[1].cx, members[1].cy, members[2].cx, members[2].cy);
    }
    var mx = 0.0;
    var my = 0.0;
    for (m in members) {
      mx += m.cx;
      my += m.cy;
    }
    mx /= n;
    my /= n;
    var suu = 0.0;
    var svv = 0.0;
    var suv = 0.0;
    var suw = 0.0;
    var svw = 0.0;
    for (m in members) {
      final u = m.cx - mx;
      final v = m.cy - my;
      final w = u * u + v * v;
      suu += u * u;
      svv += v * v;
      suv += u * v;
      suw += u * w;
      svw += v * w;
    }
    suw *= 0.5;
    svw *= 0.5;
    final det = suu * svv - suv * suv;
    if (!Math.isFinite(det) || Math.abs(det) < 1e-9) return null;
    final cx = mx + (suw * svv - svw * suv) / det;
    final cy = my + (suu * svw - suv * suw) / det;
    var sumR = 0.0;
    for (m in members) {
      sumR += Math.sqrt((m.cx - cx) * (m.cx - cx) + (m.cy - cy) * (m.cy - cy));
    }
    final r = sumR / n;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(r) || r <= 1e-3) return null;
    return {cx: cx, cy: cy, r: r};
  }

  static function circumcircle(ax:Float, ay:Float, bx:Float, by:Float, cx:Float,
      cy:Float):Null<{
        cx:Float,
        cy:Float,
        r:Float
      }> {
    final d = 2.0 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by));
    if (!Math.isFinite(d) || Math.abs(d) < 1e-6) return null;
    final a2 = ax * ax + ay * ay;
    final b2 = bx * bx + by * by;
    final c2 = cx * cx + cy * cy;
    final ux = (a2 * (by - cy) + b2 * (cy - ay) + c2 * (ay - by)) / d;
    final uy = (a2 * (cx - bx) + b2 * (ax - cx) + c2 * (bx - ax)) / d;
    final r = Math.sqrt((ax - ux) * (ax - ux) + (ay - uy) * (ay - uy));
    if (!Math.isFinite(ux) || !Math.isFinite(uy) || !Math.isFinite(r) || r <= 1e-3) return null;
    return {cx: ux, cy: uy, r: r};
  }

  static function emitCentermark(out:Array<DrawingLine>, cx:Float, cy:Float, radius:Float):Void {
    final ext = Math.max(radius * 0.22, Math.min(radius * 0.35, 2.5));
    final arm = radius + ext;
    if (radius >= 4.0) {
      // ISO 128 crisp 3-segment centermark: central `+` cross + gap + outer arms.
      final crossHalf = Math.max(0.8, Math.min(radius * 0.18, 2.5));
      final gap = Math.max(0.5, Math.min(radius * 0.12, 1.5));
      final innerStart = crossHalf + gap;
      out.push({x1: cx - crossHalf, y1: cy, x2: cx + crossHalf, y2: cy, style: "centermark"});
      out.push({x1: cx, y1: cy - crossHalf, x2: cx, y2: cy + crossHalf, style: "centermark"});
      if (arm > innerStart + 0.3) {
        out.push({x1: cx - arm, y1: cy, x2: cx - innerStart, y2: cy, style: "centermark"});
        out.push({x1: cx + innerStart, y1: cy, x2: cx + arm, y2: cy, style: "centermark"});
        out.push({x1: cx, y1: cy - arm, x2: cx, y2: cy - innerStart, style: "centermark"});
        out.push({x1: cx, y1: cy + innerStart, x2: cx, y2: cy + arm, style: "centermark"});
      }
      return;
    }
    // Compact crosshair for small holes.
    out.push({x1: cx - arm, y1: cy, x2: cx + arm, y2: cy, style: "centermark"});
    out.push({x1: cx, y1: cy - arm, x2: cx, y2: cy + arm, style: "centermark"});
  }

  static function emitRadialTick(out:Array<DrawingLine>, bcx:Float, bcy:Float, hx:Float, hy:Float,
      holeR:Float):Void {
    final dx = hx - bcx;
    final dy = hy - bcy;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-6) return;
    final ux = dx / len;
    final uy = dy / len;
    final reach = holeR + Math.max(holeR * 0.25, 1.5);
    out.push({
      x1: hx - ux * reach,
      y1: hy - uy * reach,
      x2: hx + ux * reach,
      y2: hy + uy * reach,
      style: "centermark"
    });
  }

  static function appendPitchDimensions(out:Array<DrawingLinearDimension>, holes:Array<ConcentricCircleGroup>,
      spanX:Float, spanY:Float):Void {
    final alignTol = 0.15;

    // Group aligned rows (shared Y -> horizontal X pitch dimensions).
    final rows:Array<{y:Float, xs:Array<Float>}> = [];
    for (h in holes) {
      var targetRow:Null<{y:Float, xs:Array<Float>}> = null;
      for (row in rows) {
        if (Math.abs(row.y - h.cy) <= alignTol) {
          targetRow = row;
          break;
        }
      }
      if (targetRow == null) {
        rows.push({y: h.cy, xs: [h.cx]});
      } else if (!targetRow.xs.exists(x -> Math.abs(x - h.cx) <= 1.0)) {
        targetRow.xs.push(h.cx);
      }
    }
    var bestRow:Null<{y:Float, xs:Array<Float>}> = null;
    for (row in rows) {
      if (row.xs.length < 2) continue;
      row.xs.sort((a, b) -> std.Comparison.compare(a, b));
      if (bestRow == null || row.xs.length > bestRow.xs.length
        || (row.xs.length == bestRow.xs.length && row.y > bestRow.y)) {
        bestRow = row;
      }
    }
    if (bestRow != null) {
      final xs = bestRow.xs;
      if (xs.length - 1 <= MAX_PITCH_DIMS_PER_AXIS) {
        for (i in 0...xs.length - 1) {
          final dist = xs[i + 1] - xs[i];
          if (dist > 1.0 && Math.abs(dist - spanX) > 0.25) {
            out.push({
              x1: xs[i],
              y1: bestRow.y,
              x2: xs[i + 1],
              y2: bestRow.y,
              horizontal: true,
              valueMm: dist,
              label: '${fmtCompact(dist)} mm'
            });
          }
        }
      } else {
        final totalDist = xs[xs.length - 1] - xs[0];
        if (totalDist > 1.0 && Math.abs(totalDist - spanX) > 0.25) {
          out.push({
            x1: xs[0],
            y1: bestRow.y,
            x2: xs[xs.length - 1],
            y2: bestRow.y,
            horizontal: true,
            valueMm: totalDist,
            label: '${fmtCompact(totalDist)} mm'
          });
        }
      }
    }

    // Group aligned columns (shared X -> vertical Y pitch dimensions).
    final cols:Array<{x:Float, ys:Array<Float>}> = [];
    for (h in holes) {
      var targetCol:Null<{x:Float, ys:Array<Float>}> = null;
      for (col in cols) {
        if (Math.abs(col.x - h.cx) <= alignTol) {
          targetCol = col;
          break;
        }
      }
      if (targetCol == null) {
        cols.push({x: h.cx, ys: [h.cy]});
      } else if (!targetCol.ys.exists(y -> Math.abs(y - h.cy) <= 1.0)) {
        targetCol.ys.push(h.cy);
      }
    }
    var bestCol:Null<{x:Float, ys:Array<Float>}> = null;
    for (col in cols) {
      if (col.ys.length < 2) continue;
      col.ys.sort((a, b) -> std.Comparison.compare(a, b));
      if (bestCol == null || col.ys.length > bestCol.ys.length
        || (col.ys.length == bestCol.ys.length && col.x < bestCol.x)) {
        bestCol = col;
      }
    }
    if (bestCol != null) {
      final ys = bestCol.ys;
      if (ys.length - 1 <= MAX_PITCH_DIMS_PER_AXIS) {
        for (i in 0...ys.length - 1) {
          final dist = ys[i + 1] - ys[i];
          if (dist > 1.0 && Math.abs(dist - spanY) > 0.25) {
            out.push({
              x1: bestCol.x,
              y1: ys[i],
              x2: bestCol.x,
              y2: ys[i + 1],
              horizontal: false,
              valueMm: dist,
              label: '${fmtCompact(dist)} mm'
            });
          }
        }
      } else {
        final totalDist = ys[ys.length - 1] - ys[0];
        if (totalDist > 1.0 && Math.abs(totalDist - spanY) > 0.25) {
          out.push({
            x1: bestCol.x,
            y1: ys[0],
            x2: bestCol.x,
            y2: ys[ys.length - 1],
            horizontal: false,
            valueMm: totalDist,
            label: '${fmtCompact(totalDist)} mm'
          });
        }
      }
    }
  }

  static function pickBestCalloutAnchor(members:Array<ConcentricCircleGroup>,
      geomBounds:DrawingBounds):ConcentricCircleGroup {
    // Prefer the rightmost (closest to right-hand callout lane), then uppermost member for shortest non-crossing leader.
    var best = members[0];
    final midY = (geomBounds.minY + geomBounds.maxY) * 0.5;
    for (i in 1...members.length) {
      final m = members[i];
      if (m.cx > best.cx + 1e-3 || (Math.abs(m.cx - best.cx) <= 1e-3
        && Math.abs(m.cy - midY) < Math.abs(best.cy - midY))) {
        best = m;
      }
    }
    return best;
  }

  static function circleRimAnchor(cx:Float, cy:Float, r:Float, geomBounds:DrawingBounds):{x:Float, y:Float} {
    final midY = (geomBounds.minY + geomBounds.maxY) * 0.5;
    final ang = cy >= midY ? (Math.PI / 6.0) : (-Math.PI / 6.0);
    return {x: cx + Math.cos(ang) * r, y: cy + Math.sin(ang) * r};
  }

  static function hasNearbyCenter(points:Array<{x:Float, y:Float, maxR:Float}>, x:Float, y:Float,
      tol:Float):Bool {
    final tolSq = tol * tol;
    for (p in points) {
      final dx = p.x - x;
      final dy = p.y - y;
      if (dx * dx + dy * dy <= tolSq) return true;
    }
    return false;
  }

  static function fmtMm(v:Float):String {
    final r = v.roundTo(1);
    final clean = Math.abs(r) < 1e-6 ? 0.0 : r;
    final s = '$clean';
    return s.contains(".") ? s : '$s.0';
  }

  static function fmtCompact(v:Float):String {
    final r = v.roundTo(2);
    final clean = Math.abs(r) < 1e-6 ? 0.0 : r;
    return '$clean';
  }

  static function fmtDeg(v:Float):String {
    final r = v.roundTo(1);
    final clean = Math.abs(r) < 1e-6 ? 0.0 : r;
    final roundedInt = Math.round(clean);
    return Math.abs(clean - roundedInt) < 1e-6 ? '$roundedInt' : '$clean';
  }
}
