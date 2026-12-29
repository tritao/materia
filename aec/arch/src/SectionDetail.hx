package materia.arch;

import materia.arch.BuildingSheetInput.ViewportInput;
import materia.bim.core.Orthographic;
import materia.bim.core.Section.SectionFace;
import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.Viewport;
import materia.drawing.Sheet;
import std.text.Numbers;

typedef DetailPoint = {x:Float, y:Float};
typedef DetailNote = {text:String, x:Float, y:Float};

/** One window of a cross-section, clipped to its frame, with every visible material named once. */
class SectionDetail {
  static inline final LABEL_WIDTH = 66.0;
  static inline final LABEL_PITCH = 5.0;

  internal static function cropped(v:ViewportInput):Bool
    return v.cropLeft.amount != 0 || v.cropBottom.amount != 0 || v.cropWidth.amount != 0 || v.cropHeight.amount != 0;

  internal static function validate(v:ViewportInput, id:String, section:Bool):Result<Void, String> {
    if (!cropped(v)) return Ok();
    if (!section) return Err('Viewport #$id can only crop a named section');
    _ = try Plan.mm(v.cropLeft, 'Viewport #$id cropLeft');
    _ = try Plan.mm(v.cropBottom, 'Viewport #$id cropBottom');
    if ((try Plan.mm(v.cropWidth, 'Viewport #$id cropWidth')) <= 0
      || (try Plan.mm(v.cropHeight, 'Viewport #$id cropHeight')) <= 0) {
      return Err('Viewport #$id needs a positive cropWidth and cropHeight');
    }
    return Ok();
  }

  public static function compose(drawing:Orthographic, v:ViewportInput):Viewport {
    final west = v.cropLeft.amount;
    final south = v.cropBottom.amount;
    final east = west + v.cropWidth.amount;
    final north = south + v.cropHeight.amount;
    final view = Viewport(v.header.id ?? "", v.header.labels[0], v.x.amount, v.y.amount, v.scale,
      {left: west, bottom: south, right: east, top: north}, {extraRight: LABEL_WIDTH});
    final shown:Array<{face:SectionFace, path:Array<DetailPoint>}> = [];
    for (face in drawing.faces) {
      final path = clip(outline(face), west, south, east, north);
      if (path.length < 3) continue;
      shown.push({face: face, path: path});
      view.marks.push(Polygon([for (p in path) {x: view.px(p.x), y: view.py(p.y)}], ink(face), 0.13));
    }
    if (shown.length == 0) view.label(view.width / 2, view.height / 2, "Empty detail", 3, view.width);
    // The frame hides the joint lines that clipping leaves along the crop.
    view.marks.push(Line(view.px(west), view.py(south), view.px(east), view.py(south), Sheet.accent, 0.25));
    view.marks.push(Line(view.px(west), view.py(north), view.px(east), view.py(north), Sheet.accent, 0.25));
    view.marks.push(Line(view.px(west), view.py(south), view.px(west), view.py(north), Sheet.accent, 0.25));
    view.marks.push(Line(view.px(east), view.py(south), view.px(east), view.py(north), Sheet.accent, 0.25));
    annotate(view, notes(shown), view.px(east), view.py(north), view.py(south));
    return view;
  }

  static function outline(face:SectionFace):Array<DetailPoint> {
    final path = face.outline;
    if (path != null) return [for (p in path) {x: p.u, y: p.z}];
    return [
      {x: face.left, y: face.bottom},
      {x: face.right, y: face.bottom},
      {x: face.right, y: face.top},
      {x: face.left, y: face.top}
    ];
  }

  static function ink(face:SectionFace):String {
    final color = face.layer?.definition?.visual?.baseColor;
    if (color == null) {
      return switch face.kind {
        case Floor: "#cdd3d6";
        case WallBody: "#eef0f0";
        case Cover: "#9db0bd";
        case Girder: "#7193a3";
        case Flight, Post, Door: "#c89262";
        case Window: "#a7dae3";
      }
    }
    // Section fills need contrast with their outlines, so lift dark finishes towards the paper.
    function channel(i:Int):String return std.text.Format.hex(Math.round((color[i] * 0.7 + 0.3) * 255).clamp(0, 255),
      2);
    return "#" + channel(0) + channel(1) + channel(2);
  }

  static function name(face:SectionFace):String {
    final layer = face.layer;
    if (layer != null) {
      // Upright strips store their height as the layer thickness. The narrow side of a rectangle is what gets built.
      final depth = face.outline == null ? Math.min(face.right - face.left, face.top - face.bottom) : layer.thickness;
      return '${layer.definition?.name ?? layer.material} · ${Numbers.fixed(depth, 1).replace(".0", "")} mm';
    }
    return switch face.kind {
      case Floor: "Concrete";
      case WallBody: "Framed wall core";
      case Cover: "Roof frame";
      case Girder: "Beam";
      case Flight: "Stair";
      case Post: "Column";
      case Door: "Door";
      case Window: "Window";
    }
  }

  /** Later faces paint over earlier ones, so a pointer must land where its own face stays on top. */
  static function notes(shown:Array<{face:SectionFace, path:Array<DetailPoint>}>):Array<DetailNote> {
    final result:Array<DetailNote> = [];
    for (i in 0...shown.length) {
      final text = name(shown[i].face);
      if (result.exists(n -> n.text == text)) continue;
      final path = shown[i].path;
      var low = path[0].y, high = low;
      for (p in path) {
        low = Math.min(low, p.y);
        high = Math.max(high, p.y);
      }
      var best:Null<DetailNote> = null, width = 0.0;
      for (step in 1...16) {
        final y = low + (high - low) * step / 16;
        final cuts = crossings(path, y);
        var j = 1;
        while (j < cuts.length) {
          final x = (cuts[j - 1] + cuts[j]) / 2, span = cuts[j] - cuts[j - 1];
          j += 2;
          if (span <= width + 0.001) continue;
          var hidden = false;
          for (k in i + 1...shown.length) {
            if (inside(shown[k].path, x, y)) hidden = true;
          }
          if (hidden) continue;
          best = {text: text, x: x, y: y};
          width = span;
        }
      }
      if (best != null) result.push(best);
    }
    return result;
  }

  static function crossings(path:Array<DetailPoint>, y:Float):Array<Float> {
    final result:Array<Float> = [];
    var a = path[path.length - 1];
    for (b in path) {
      if ((a.y > y) != (b.y > y)) result.push(a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y));
      a = b;
    }
    result.sort((l, r) -> std.Comparison.compare(l, r));
    return result;
  }

  static function inside(path:Array<DetailPoint>, x:Float, y:Float):Bool
    return crossings(path, y).count(cut -> cut > x) % 2 == 1;

  static function annotate(view:Viewport, notes:Array<DetailNote>, edge:Float, top:Float, bottom:Float):Void {
    notes.sort((a, b) -> std.Comparison.compare(b.y, a.y));
    // Keep each label near its own height, then push the column up if it runs past the frame.
    final rows:Array<Float> = [];
    for (n in notes) {
      rows.push(Math.max(view.py(n.y),
        rows.length == 0 ? top + 2 : rows[rows.length - 1] + LABEL_PITCH));
    }
    var limit = bottom - 1;
    var last = rows.length - 1;
    while (last >= 0) {
      rows[last] = Math.min(rows[last], limit);
      limit = rows[last] - LABEL_PITCH;
      last--;
    }
    // Notes at one height fan out from a point, so trade rows until no two leaders cross.
    final column = edge + 4;
    for (_ in notes) {
      for (i in 1...notes.length) {
        final a = notes[i - 1];
        final b = notes[i];
        final x = Math.max(view.px(a.x), view.px(b.x));
        function height(n:DetailNote, row:Float):Float {
          final start = view.px(n.x);
          final y = view.py(n.y);
          return y + (row - y) * (x - start) / (column - start);
        }
        if (height(a, rows[i - 1]) <= height(b, rows[i]) + 0.0001) continue;
        notes[i - 1] = b;
        notes[i] = a;
      }
    }
    for (i in 0...notes.length) {
      final x = view.px(notes[i].x);
      final y = view.py(notes[i].y);
      view.marks.push(Box(x - 0.45, y - 0.45, 0.9, 0.9, Sheet.dark, 0));
      view.marks.push(Line(x, y, column, rows[i], Sheet.dark, 0.1));
      view.marks.push(Line(column, rows[i], edge + LABEL_WIDTH, rows[i], Sheet.dark, 0.1));
      view.label(column + (LABEL_WIDTH - 4) / 2, rows[i] - 1.7, notes[i].text, 2.4, LABEL_WIDTH - 5);
    }
  }

  /** Sutherland-Hodgman against the crop. Concave outlines may keep edges along the frame. */
  static function clip(path:Array<DetailPoint>, west:Float, south:Float, east:Float, north:Float):Array<DetailPoint> {
    var result = path;
    for (side in 0...4) {
      function depth(p:DetailPoint):Float return switch side {
        case 0: p.x - west;
        case 1: east - p.x;
        case 2: p.y - south;
        default: north - p.y;
      }
      final next:Array<DetailPoint> = [];
      if (result.length == 0) return next;
      var a = result[result.length - 1];
      for (b in result) {
        final from = depth(a);
        final to = depth(b);
        if ((from > 0) != (to > 0)) {
          final t = from / (from - to);
          next.push({x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t});
        }
        if (to > 0) next.push(b);
        a = b;
      }
      result = next;
    }
    return result;
  }
}
