package materia.arch;

import materia.drawing.Sheet;
import materia.drawing.Sheet.MarkStyle;
import materia.drawing.Sheet.Viewport;

/** Positions are model millimetres. Arrow direction is in display axes with Y down. */
struct ElevationMarker {
  public final view:NamedElevation;
  public final code:String;
  public final x:Float;
  public final y:Float;
  public final dx:Int;
  public final dy:Int;

  public static function layout(plan:Plan, west:Float, south:Float, east:Float, north:Float,
      gap:Float):Array<ElevationMarker> {
    final views = NamedElevation.list(plan);
    final result:Array<ElevationMarker> = [];
    for (v in views) {
      final count = views.count(other -> other.side == v.side);
      final index = 1 + result.count(m -> m.view.side == v.side);
      final title = NamedElevation.title(v.side);
      final code = (title == "" ? "" : title.slice(title.startIndex(), title.indexAfter(title.startIndex())))
        + (count > 1 ? '$index' : "");
      final dx = switch v.side {
        case West: 1;
        case East: -1;
        default: 0;
      };
      final dy = switch v.side {
        case North: 1;
        case South: -1;
        default: 0;
      };
      // Leave the centre of each side clear for the overall dimension.
      final fraction = count == 1 ? 0.63 : index / (count + 1);
      final x = if (dx == 0) west + (east - west) * fraction else if (dx > 0) west - gap else east + gap;
      final y = if (dy == 0) south + (north - south) * fraction else if (dy > 0) north + gap else south - gap;
      final manual = v.marker;
      result.push(ElevationMarker(v, code, manual?.x ?? x, manual?.y ?? y, dx, dy));
    }
    return result;
  }

  public function pointer(cx:Float, cy:Float, r:Float):Array<{x:Float, y:Float}> {
    final x = cx + dx * r, y = cy + dy * r;
    return [
      {x: x + dx * r * 0.8, y: y + dy * r * 0.8},
      {x: x + dy * r * 0.7, y: y - dx * r * 0.7},
      {x: x - dy * r * 0.7, y: y + dx * r * 0.7}
    ];
  }

  public function draw(port:Viewport):Void {
    final cx = port.px(x);
    final cy = port.py(y);
    final r = 1.95;
    port.marks.push(Polygon(pointer(cx, cy, r), Sheet.accent, 0));
    port.addMark(Circle(cx, cy, r, Sheet.dark, 0.22),
      MarkStyle(styleName: "elevation-marker", fill: "#ffffff"));
    port.label(cx, cy, code, 2.2, 3.6, Sheet.accent);
  }
}
