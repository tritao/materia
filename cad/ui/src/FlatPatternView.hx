package materia.cad.ui;

import materia.cad.sheetmetal.FlatBend;
import materia.cad.sheetmetal.FlatPattern;
import materia.drawing.dxf.Segment;
import materia.project.drawing.DrawingProjection.DrawingArc;
import materia.project.drawing.DrawingProjection.DrawingBounds;
import materia.project.drawing.DrawingProjection.DrawingCallout;
import materia.project.drawing.DrawingProjection.DrawingLine;
import materia.project.drawing.DrawingProjection.ProjectedDrawingView;

/**
 * A developed sheet-metal flat pattern as a drawing view: outline, dash-dot bend lines and one bend note
 * (`2× UP 90° R2.0`) per distinct direction, angle and inner radius.
 */
class FlatPatternView {
  public static function of(partId:String, flat:FlatPattern, metresPerUnit:Float):ProjectedDrawingView {
    final mm = metresPerUnit * 1000.0;
    final lines:Array<DrawingLine> = [];
    final arcs:Array<DrawingArc> = [];
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    function add(segment:Segment, style:String):Void {
      for (corner in segment.extrema()) {
        minX = Math.min(minX, corner.x * mm);
        minY = Math.min(minY, corner.y * mm);
        maxX = Math.max(maxX, corner.x * mm);
        maxY = Math.max(maxY, corner.y * mm);
      }
      if (segment.isLine()) {
        lines.push({
          x1: segment.start.x * mm,
          y1: segment.start.y * mm,
          x2: segment.end.x * mm,
          y2: segment.end.y * mm,
          style: style
        });
      } else {
        final center = segment.arcCenter();
        arcs.push({
          cx: center.x * mm,
          cy: center.y * mm,
          radius: segment.radius * mm,
          startDeg: segment.startAngle * 180.0 / Math.PI,
          sweepDeg: segment.sweep * 180.0 / Math.PI,
          style: style
        });
      }
    }
    for (region in flat.regions()) {
      for (loop in region.loops()) {
        for (segment in loop) add(segment, "visible");
      }
    }
    final notes:Array<BendNote> = [];
    for (bend in flat.bends()) {
      final segments = bend.lines();
      for (segment in segments) add(segment, "centre");
      if (segments.length == 0) continue;
      final text = note(bend, mm);
      final existing = notes.find(entry -> entry.text == text);
      if (existing == null) notes.push(BendNote(text, bend, 1));
      else existing.count++;
    }
    final callouts = [for (entry in notes) {
      final at = entry.bend.lines()[0].point(0.5);
      DrawingCallout(maxX + 7.0, at.y * mm, at.x * mm, at.y * mm,
        entry.count > 1 ? '${entry.count}× ${entry.text}' : entry.text, 'bend:${entry.bend.id}');
    }];
    return {
      partId: partId,
      viewId: "Flat Pattern",
      lengthUnit: "mm",
      lines: lines,
      arcs: arcs,
      callouts: callouts,
      bounds: DrawingBounds(minX:, minY:, maxX:, maxY:)
    };
  }

  /** `UP 90° R2.0`: bend direction, angle and inside radius. */
  public static function note(bend:FlatBend, unitScale:Float):String {
    final angle = (Math.abs(bend.angle) * 180.0 / Math.PI).roundTo(1);
    final degrees = '$angle'.removeSuffix(".0");
    final radius = '${(bend.innerRadius * unitScale).roundTo(2)}';
    return '${bend.up() ? "UP" : "DOWN"} $degrees° R${radius.contains(".") ? radius : '$radius.0'}';
  }
}

private class BendNote {
  public function new(public final text:String, public final bend:FlatBend, public var count:Int) {}
}
