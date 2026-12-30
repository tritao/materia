package materia.project.drawing;

import materia.project.ThreadRenderData;
import materia.project.ThreadSpecData.ThreadProfile;
import materia.project.drawing.DrawingHiddenLines.ProjectionContext;
import materia.project.drawing.DrawingProjection.DrawingArc;
import materia.project.drawing.DrawingProjection.DrawingCallout;
import materia.project.drawing.DrawingProjection.DrawingLine;
import materia.project.drawing.DrawingVectors.Point3;
import materia.project.drawing.DrawingVectors.Segment3;
import materia.project.drawing.DrawingVectors.add;
import materia.project.drawing.DrawingVectors.cross;
import materia.project.drawing.DrawingVectors.dot;
import materia.project.drawing.DrawingVectors.point;
import materia.project.drawing.DrawingVectors.scale;
import materia.project.drawing.DrawingVectors.unit;
import materia.project.drawing.DrawingVectors.unitPoint;

private typedef ThreadCircleSpec = {
  centre:Point3,
  axisX:Point3,
  axisY:Point3,
  radius:Float,
  full:Bool,
  style:String,
  faceName:String
}

/** Draws the conventional symbols and callouts of named threads. */
internal class DrawingThreadSymbols {
  static inline final THREAD_CIRCLE_SEGMENTS:Int = 64;

  static function appendThreadLine(output:Array<DrawingLine>,
      segment:Segment3,
      ctx:ProjectionContext,
      style:String,
      faceName:String):Void {
    final section = ctx.section;
    final clipped = section == null ? segment : DrawingSectionProjection.clipEdge(segment.a, segment.b, section);
    if (clipped != null) {
      DrawingHiddenLines.appendClassifiedEdge(output, clipped, ctx, style, faceName);
    }
  }

  public static function appendThread(lines:Array<DrawingLine>,
      arcs:Array<DrawingArc>,
      callouts:Array<DrawingCallout>,
      thread:ThreadRenderData,
      direction:Point3,
      ctx:ProjectionContext):Void {
    // Ball-race packets are semantic intervals, not screw-thread profiles.
    if (thread.spec.profile == ThreadProfile.Ball) return;
    final unitScale = ctx.unitScale;
    final project = ctx.project;
    final start = point(thread.origin, 'Thread "${thread.faceName}" origin');
    final axis = unit(thread.direction, 'Thread "${thread.faceName}" axis');
    final end = add(start, scale(axis, thread.length));
    final radial = unit(thread.xDirection, 'Thread "${thread.faceName}" radial axis');
    final transverse = unitPoint(cross(axis, radial), 'Thread "${thread.faceName}" transverse axis');
    final major = thread.spec.majorDiameter / 2.0 / unitScale;
    final minorDiameter = minorDiameterMm(thread);
    final minor = minorDiameter / 2.0 / unitScale;
    final axisView = Math.abs(dot(axis, direction));
    final majorStyle = thread.spec.internal ? "thread-minor" : "thread-major";
    final minorStyle = thread.spec.internal ? "thread-major" : "thread-minor";
    final face = thread.faceName;
    if (axisView >= 0.92) {
      final visibleEnd = dot(axis, direction) >= 0 ? end : start;
      final projectedCentre = project(visibleEnd);
      final visibleRing = dot(axis, direction) >= 0 ? thread.ringAtEnd : thread.ringAtStart;
      if (visibleRing) {
        // ISO conventional end views use a full major-diameter circle outside
        // the part, but a 3/4 circle for internal threads; the minor diameter
        // uses the complementary convention.
        appendThreadCircle(lines, arcs, {
          centre: visibleEnd,
          axisX: radial,
          axisY: transverse,
          radius: major,
          full: !thread.spec.internal,
          style: majorStyle,
          faceName: face
        }, ctx);
        appendThreadCircle(lines, arcs, {
          centre: visibleEnd,
          axisX: radial,
          axisY: transverse,
          radius: minor,
          full: thread.spec.internal,
          style: minorStyle,
          faceName: face
        }, ctx);
      }
      final callout:DrawingCallout = DrawingCallout(x: 0,
        y: 0,
        leaderX: projectedCentre.x,
        leaderY: projectedCentre.y,
        text: threadCallout(thread, unitScale),
        faceName: face);
      callouts.push(callout);
      return;
    }
    final side = unitPoint(cross(direction, axis), 'Thread "${thread.faceName}" projected radial axis');
    for (entry in [{radius: major, style: majorStyle}, {radius: minor, style: minorStyle}]) {
      for (sign in [-1.0, 1.0]) {
        final offset = scale(side, entry.radius * sign);
        appendThreadLine(lines, {a: add(start, offset), b: add(end, offset)}, ctx, entry.style, face);
      }
    }
    if (thread.ringAtStart) {
      appendThreadLine(lines, {a: add(start, scale(side, -major)), b: add(start, scale(side, major))}, ctx,
        majorStyle, face);
    }
    if (thread.ringAtEnd) {
      appendThreadLine(lines, {a: add(end, scale(side, -major)), b: add(end, scale(side, major))}, ctx,
        majorStyle, face);
    }
    final midpoint = project(scale(add(start, end), 0.5));
    callouts.push(DrawingCallout(x: 0,
      y: 0,
      leaderX: midpoint.x,
      leaderY: midpoint.y,
      text: threadCallout(thread, unitScale),
      faceName: face));
  }

  public static function layoutCallouts(callouts:Array<DrawingCallout>, right:Float, bottom:Float, top:Float):Void {
    if (callouts.length == 0) return;
    callouts.sort((a, b) -> std.Comparison.compare(a.faceName, b.faceName));
    final centre = (bottom + top) / 2;
    final spacing = Math.max(4.0, (top - bottom) / (callouts.length + 1));
    for (index in 0...callouts.length) {
      final callout = callouts[index];
      callouts[index] = DrawingCallout(x: right + 7.0,
        y: centre + (index - (callouts.length - 1) / 2) * spacing,
        leaderX: callout.leaderX,
        leaderY: callout.leaderY,
        text: callout.text,
        faceName: callout.faceName);
    }
  }

  static function appendThreadCircle(lines:Array<DrawingLine>,
      arcs:Array<DrawingArc>,
      circle:ThreadCircleSpec,
      ctx:ProjectionContext):Void {
    final centre = circle.centre;
    final axisX = circle.axisX;
    final axisY = circle.axisY;
    final radius = circle.radius;
    final full = circle.full;
    final style = circle.style;
    final faceName = circle.faceName;
    final project = ctx.project;
    final section = ctx.section;
    final occlusion = ctx.occlusion;
    final showHidden = ctx.showHidden;
    final epsilon = ctx.epsilon;
    final unitScale = ctx.unitScale;
    final start = full ? 0.0 : Math.PI / 4.0;
    final finish = full ? 2.0 * Math.PI : start + 1.5 * Math.PI;
    // Emit a single exact analytical DrawingArc when the thread plane is parallel to the view plane,
    // unclipped by any section cut, and uniformly visible or hidden.
    final p0 = project(centre);
    final pX = project(add(centre, axisX));
    final pY = project(add(centre, axisY));
    final uxX = (pX.x - p0.x) / unitScale;
    final uxY = (pX.y - p0.y) / unitScale;
    final uyX = (pY.x - p0.x) / unitScale;
    final uyY = (pY.y - p0.y) / unitScale;
    final lenX = Math.sqrt(uxX * uxX + uxY * uxY);
    final lenY = Math.sqrt(uyX * uyX + uyY * uyY);
    final dotXY = uxX * uyX + uxY * uyY;
    final isCoplanarCircle = Math.abs(lenX - 1.0) < 1e-4 && Math.abs(lenY - 1.0) < 1e-4
      && Math.abs(dotXY) < 1e-4 && section == null;
    if (isCoplanarCircle) {
      final sampleCount = full ? 36 : 28;
      var occludedCount = 0;
      for (i in 0...sampleCount) {
        final angle = start + (finish - start) * (i + 0.5) / sampleCount;
        final pt3 = add(centre, add(scale(axisX, radius * Math.cos(angle)), scale(axisY, radius * Math.sin(angle))));
        if (DrawingHiddenLines.isPointOccluded(project(pt3), occlusion, epsilon)) occludedCount++;
      }
      if (occludedCount == 0 || occludedCount == sampleCount) {
        if (occludedCount == 0 || showHidden) {
          final radiusMm = radius * unitScale;
          final cross2d = uxX * uyY - uxY * uyX;
          final sx = uxX * Math.cos(start) + uyX * Math.sin(start);
          final sy = uxY * Math.cos(start) + uyY * Math.sin(start);
          final startDeg = Math.atan2(sy, sx) * 180.0 / Math.PI;
          final sweepDeg = if (full) 360.0 else if (cross2d >= 0.0) 270.0 else -270.0;
          arcs.push({
            cx: p0.x,
            cy: p0.y,
            radius: radiusMm,
            startDeg: startDeg,
            sweepDeg: sweepDeg,
            style: occludedCount == 0 ? style : "hidden",
            faceName: faceName
          });
        }
        return;
      }
    }
    var previous:Null<Point3> = null;
    final segments = full ? THREAD_CIRCLE_SEGMENTS : (THREAD_CIRCLE_SEGMENTS * 0.75).toInt();
    for (step in 0...segments + 1) {
      final angle = start + (finish - start) * step / segments;
      final current = add(centre, add(scale(axisX, radius * Math.cos(angle)), scale(axisY, radius * Math.sin(angle))));
      final prev = previous;
      if (prev != null) {
        appendThreadLine(lines, {a: prev, b: current}, ctx, style, faceName);
      }
      previous = current;
    }
  }

  static function minorDiameterMm(thread:ThreadRenderData):Float {
    final spec = thread.spec;
    final reduction = switch spec.profile {
      case ThreadProfile.Metric:
        spec.internal ? 1.082532 * spec.pitch : 1.226869 * spec.pitch;
      case ThreadProfile.Trapezoidal:
        spec.pitch;
      case ThreadProfile.Acme:
        0.5 * spec.pitch;
      case ThreadProfile.Ball:
        throw 'Ball-race face "${thread.faceName}" has no screw-thread minor diameter';
    };
    final value = spec.majorDiameter - reduction;
    if (!Math.isFinite(value)
      || value <= 0) {
      throw 'Thread "${thread.faceName}" has no positive symbolic minor diameter';
    }
    return value;
  }

  static function threadCallout(thread:ThreadRenderData, unitScale:Float):String {
    final spec = thread.spec;
    final pitch = fmt(spec.pitch);
    final lengthMm = thread.length * unitScale;
    final starts = spec.starts > 1 ? ' · ${spec.starts}-start' : "";
    final hand = switch spec.hand {
      case materia.project.ThreadSpecData.ThreadHand.LeftHand:
        " LH";
      case _:
        "";
    };
    final extent = spec.internal ? " deep" : " long";
    return '${spec.designation} × ${pitch}${starts}${hand} · ${spec.toleranceClass} · ${fmt(lengthMm)} mm$extent';
  }

  /** Identical thread notes become one `4× …` note, led from the rightmost feature. */
  internal static function groupCallouts(callouts:Array<DrawingCallout>):Array<DrawingCallout> {
    final groups:Array<{anchor:DrawingCallout, count:Int}> = [];
    for (callout in callouts) {
      var index = -1;
      for (i in 0...groups.length) {
        if (groups[i].anchor.text == callout.text) {
          index = i;
          break;
        }
      }
      if (index < 0) {
        groups.push({anchor: callout, count: 1});
      } else {
        final group = groups[index];
        final anchor = callout.leaderX > group.anchor.leaderX ? callout : group.anchor;
        groups[index] = {anchor: anchor, count: group.count + 1};
      }
    }
    return [
      for (group in groups)
        group.count == 1 ? group.anchor : DrawingCallout(group.anchor.x, group.anchor.y, group.anchor.leaderX,
        group.anchor.leaderY, '${group.count}× ${group.anchor.text}', group.anchor.faceName)
    ];
  }

  static function fmt(value:Float):String return '${value.roundTo(3)}';
}
