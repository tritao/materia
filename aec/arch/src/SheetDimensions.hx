package materia.arch;

import materia.bim.core.Storey;
import materia.drawing.Sheet;
import materia.drawing.Sheet.MarkStyle;
import materia.drawing.Sheet.Viewport;

typedef SheetDimensionBounds = {
  left:Float,
  bottom:Float,
  right:Float,
  top:Float,
  east:Float,
  south:Float,
  eastRow:Float,
  southRow:Float
}

typedef DimensionLineOptions = {
  edge:Float,
  row:Float,
  overall:Bool,
  ?local:Bool,
  ?direction:Int,
  ?crossings:Array<Float>,
  ?first:Float
}

private typedef AxisSpan = {
  final vertical:Bool;
  final low:Float;
  final high:Float;
  final edge:Float;
  final first:Float;
}

/** Project jambs and wall axes separately. All offsets and pen widths are paper mm. */
class SheetDimensions {
  /** Rows start this far from the drawing unless something is in the way. */
  public static inline final near = 8.0;
  /** From a row to the far side of the figures above it, with a little air. */
  static inline final figures = 4.0;

  /** Dimensions go outside the opening tags. `reaches` are the far sides of the tags, measured from the edge. */
  public static function firstRow(reaches:Array<Float>):Float {
    var row = near;
    for (reach in reaches) row = Math.max(row, reach + figures);
    return row;
  }

  public static function draw(view:Viewport, level:Storey, bounds:SheetDimensionBounds, format:DimensionFormat):Void {
    axis(view, format, level,
      {vertical: false, low: bounds.left, high: bounds.right, edge: view.py(bounds.south), first: bounds.southRow});
    axis(view, format, level,
      {vertical: true, low: bounds.bottom, high: bounds.top, edge: view.px(bounds.east), first: bounds.eastRow});
  }

  static function axis(view:Viewport, format:DimensionFormat, level:Storey, span:AxisSpan):Void {
    final vertical = span.vertical;
    final low = span.low;
    final high = span.high;
    final edge = span.edge;
    final first = span.first;
    if (high <= low) return;
    final jambs = [low, high];
    final axes = [low, high];
    function insert(points:Array<Float>, at:Float):Void {
      if (at > low && at < high && !points.contains(at)) points.push(at);
    }
    for (wall in level.walls) {
      if (wall.vertical == vertical) {
        final start = vertical ? wall.y : wall.x;
        for (cut in wall.openings) {
          insert(jambs, start * 1.0 + cut.along);
          insert(jambs, start * 1.0 + cut.along + cut.width);
        }
      } else {
        final a = vertical ? wall.bottom() : wall.left();
        final b = vertical ? wall.top() : wall.right();
        if (a > low && b < high) insert(axes, vertical ? wall.y : wall.x);
      }
    }
    if (level.walls.length == 0) {
      for (boundary in level.boundaries) {
        if (vertical ? boundary.y1 == boundary.y2 : boundary.x1 == boundary.x2)
          insert(axes, vertical ? boundary.y1 : boundary.x1);
      }
    }

    var row = edge + first;
    function chain(points:Array<Float>, overall:Bool):Void {
      dimension(view, format, vertical, points, {
        edge: edge,
        row: row,
        overall: overall,
        local: false,
        direction: 1,
        first: first
      });
      row += 8;
    }
    if (jambs.length > 2) chain(jambs, false);
    if (axes.length > 2) chain(axes, false);
    chain([low, high], true);
  }

  internal static function dimension(view:Viewport, format:DimensionFormat, vertical:Bool, points:Array<Float>,
      options:DimensionLineOptions):Void {
    final edge = options.edge;
    final row = options.row;
    final overall = options.overall;
    final local = options.local ?? false;
    final direction = options.direction ?? 1;
    final crossings = options.crossings;
    final first = options.first ?? near;
    function paper(mm:Float):Float return vertical ? view.py(mm) : view.px(mm);
    function line(a:Float, b:Float, c:Float, d:Float, pen:Float):Void {
      view.marks.push(vertical ? Line(b, a, d, c, Sheet.dark, pen) : Line(a, b, c, d, Sheet.dark, pen));
    }
    var upperEnd = Math.NEGATIVE_INFINITY;
    var lowerEnd = Math.NEGATIVE_INFINITY;
    points.sort((a, b) -> std.Comparison.compare(a, b));
    final low = points[0];
    final high = points[points.length - 1];
    line(paper(low), row, paper(high), row, DimensionFormat.linePen);
    function point(along:Float, across:Float):{x:Float, y:Float} return vertical ? {x: across, y: along} : {
      x: along,
      y: across
    };
    function arrow(tip:Float, other:Float):Void {
      final length = DimensionFormat.arrowLength(Math.abs(other - tip));
      final base = tip + (other > tip ? length : -length);
      view.marks.push(Polygon([point(tip, row), point(base, row - length / 5), point(base, row + length / 5)],
        Sheet.dark, 0));
    }
    for (i in 0...points.length) {
      final at = paper(points[i]);
      final end = i == 0 || i == points.length - 1;
      if (local || !end || overall) {
        final from = if (local) row - direction * DimensionFormat.witnessLength else if (end
          || row == edge + first) edge + 1 else row - DimensionFormat.witnessLength;
        line(at, from, at, row + direction * DimensionFormat.witnessOverrun, DimensionFormat.witnessPen);
      }
      switch format.marker {
        case "arrow":
          if (i > 0) {
            final other = paper(points[i - 1]);
            arrow(at, other);
            arrow(other, at);
          }
        case "dot":
          final r = DimensionFormat.dotRadius;
          final center = point(at, row);
          view.addMark(Circle(center.x, center.y, r, Sheet.dark, 0),
            MarkStyle(styleName: "dim-dot", fill: Sheet.dark));
        default:
          final d = DimensionFormat.tickHalf;
          line(at - d, row + d, at + d, row - d, DimensionFormat.tickPen);
      }
      if (i == 0) continue;
      final distance = points[i] - points[i - 1];
      final text = format.label(distance);
      final previous = paper(points[i - 1]);
      var mid = (at + previous) / 2;
      var size = Math.min(format.textHeight, (distance / view.scale - 0.6) / (0.6 * text.codePointCount()));
      // A unit suffix can make a centred label too wide to slide past a crossing.
      if (crossings != null) {
        for (cross in crossings) {
          final space = Math.abs(at - previous) / 2 + Math.abs(mid - cross);
          if (space < Math.abs(at - previous))
            size = Math.min(size, (space - 2.2) / (0.6 * text.codePointCount()));
        }
      }
      // A short span can share paper space with its neighbours. Keep its
      // witness marks fixed and stagger text only where the labels touch.
      final font = Math.max(1.8, size);
      final half = text.codePointCount() * font * 0.3 + 0.25;
      // Slide text only within its measured span, leaving the ticks on the true endpoints.
      if (crossings != null && crossings.length > 0) {
        final clearance = half + 0.8;
        final limit = Math.abs(at - previous) / 2 - clearance;
        var shift = 0.0;
        for (cross in crossings) {
          if (Math.abs(mid + shift - cross) < clearance) {
            for (candidate in [cross - clearance, cross + clearance]) {
              if (Math.abs(candidate - mid) > limit
                || crossings.exists(c -> Math.abs(c - candidate) < half + 0.5)) {
                continue;
              }
              if (shift == 0 || Math.abs(candidate - mid) < Math.abs(shift)) shift = candidate - mid;
            }
          }
        }
        mid += shift;
      }
      final centre = vertical ? -mid : mid;
      final below = centre - half < upperEnd && centre - half >= lowerEnd;
      final lift = 0.95 + font / 2;
      final offset = below ? lift : -lift;
      if (below) lowerEnd = centre + half;
      else upperEnd = centre + half;
      view.marks.push(vertical ? VerticalLabel(row + offset, mid, text, font, Sheet.dark)
        : Label(mid, row + offset, text, font, Sheet.dark));
    }
  }
}
