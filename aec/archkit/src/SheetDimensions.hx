package archkit;

import bimkit.core.Storey;
import drawingkit.Sheet;
import drawingkit.Sheet.Viewport;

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

  public static function draw(view:Viewport, level:Storey, left:Float, bottom:Float, right:Float, top:Float,
      east:Float, south:Float, eastRow:Float, southRow:Float):Void {
    axis(view, level, false, left, right, view.py(south), southRow);
    axis(view, level, true, bottom, top, view.px(east), eastRow);
  }

  static function axis(view:Viewport, level:Storey, vertical:Bool, low:Float, high:Float, edge:Float,
      first:Float):Void {
    if (high <= low) return;
    final jambs = [low, high], axes = [low, high];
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
    if (level.walls.length == 0) for (boundary in level.boundaries)
      if (vertical ? boundary.y1 == boundary.y2 : boundary.x1 == boundary.x2)
      insert(axes, vertical ? boundary.y1 : boundary.x1);

    function paper(mm:Float):Float return vertical ? view.py(mm) : view.px(mm);
    function line(a:Float, b:Float, c:Float, d:Float, pen:Float):Void {
      view.marks.push(vertical ? Line(b, a, d, c, Sheet.dark, pen) : Line(a, b, c, d, Sheet.dark, pen));
    }
    var row = edge + first;
    function chain(points:Array<Float>, overall:Bool):Void {
      var upperEnd = Math.NEGATIVE_INFINITY, lowerEnd = Math.NEGATIVE_INFINITY;
      points.sort((a, b) -> a < b ? -1 : a > b ? 1 : 0);
      line(paper(low), row, paper(high), row, overall ? 0.22 : 0.13);
      for (i in 0...points.length) {
        final at = paper(points[i]);
        final end = i == 0 || i == points.length - 1;
        if (!end || overall) line(at, end || row == edge + first ? edge + 1 : row - 5, at, row + 1.3, 0.12);
        line(at - 0.85, row + 0.85, at + 0.85, row - 0.85, 0.28);
        if (i == 0) continue;
        final distance = points[i] - points[i - 1];
        final text = '${distance}';
        final mid = (at + paper(points[i - 1])) / 2;
        final size = Math.min(overall ? 2.9 : 2.5, (distance / view.scale - 0.6) / (0.6 * text.length));
        // A short span can share paper space with its neighbours. Keep its
        // witness marks fixed and stagger text only where the labels touch.
        final font = Math.max(1.8, size);
        final centre = vertical ? -mid : mid;
        final half = text.length * font * 0.3 + 0.25;
        final below = centre - half < upperEnd && centre - half >= lowerEnd;
        final offset = below ? 2.2 : -2.2;
        if (below) lowerEnd = centre + half;
        else upperEnd = centre + half;
        view.marks.push(vertical ? VerticalLabel(row + offset, mid, text, font, Sheet.dark)
          : Label(mid, row + offset, text, font, Sheet.dark));
      }
      row += 8;
    }
    if (jambs.length > 2) chain(jambs, false);
    if (axes.length > 2) chain(axes, false);
    chain([low, high], true);
  }
}
