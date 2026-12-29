package materia.drawing;

import std.text.TextIndex;

/**
 * Paper millimetres, origin at the upper left (Y down).
 *
 * Angle convention for `Arc`:
 * - Angles are in paper-space degrees where `0°` points along `+X` (right) and `90°` points along `+Y` (down).
 * - Positive `sweepDeg` sweeps clockwise in paper space (increasing paper angle: `endDeg = startDeg + sweepDeg`),
 *   which corresponds to counter-clockwise in Y-up model space.
 * - All renderers (`SheetSvg`, `SheetPdf`, `SheetDxf`, and UI `Canvas`) interpret `Arc` identically.
 */
enum Mark {
  Polygon(points:Array<{x:Float, y:Float}>, ink:String, stroke:Float);
  Box(x:Float, y:Float, w:Float, h:Float, ink:String, stroke:Float);
  Line(x:Float, y:Float, endX:Float, endY:Float, ink:String, stroke:Float);
  Circle(cx:Float, cy:Float, r:Float, ink:String, stroke:Float);
  Arc(cx:Float, cy:Float, r:Float, startDeg:Float, sweepDeg:Float, ink:String, stroke:Float);
  VerticalLabel(x:Float, y:Float, text:String, size:Float, ink:String);
  Label(x:Float, y:Float, text:String, size:Float, ink:String);
}

/** Affine mapping between model millimetres (Y up) and viewport-local paper millimetres (Y down). */
struct ViewportTransform {
  /** Paper millimetres per model millimetre (e.g. `1.0 / scale`). */
  public final scaleFactor:Float;
  /** Model X coordinate mapped to `originX`. */
  public final minX:Float;
  /** Model Y coordinate (Y up) mapped to `originY`. */
  public final maxY:Float;
  /** Viewport-local paper X coordinate of `minX`. */
  public final originX:Float;
  /** Viewport-local paper Y coordinate of `maxY`. */
  public final originY:Float;

  /** Map model X (mm) to viewport-local paper X (mm). */
  public function localX(mx:Float):Float return originX + (mx - minX) * scaleFactor;

  /** Map model Y (mm, Y up) to viewport-local paper Y (mm, Y down). */
  public function localY(my:Float):Float return originY + (maxY - my) * scaleFactor;

  /** Map viewport-local paper X (mm) back to model X (mm). */
  public function modelX(lx:Float):Float {
    final s = scaleFactor > 1e-9 ? scaleFactor : 1.0;
    return minX + (lx - originX) / s;
  }

  /** Map viewport-local paper Y (mm, Y down) back to model Y (mm, Y up). */
  public function modelY(ly:Float):Float {
    final s = scaleFactor > 1e-9 ? scaleFactor : 1.0;
    return maxY - (ly - originY) / s;
  }
}

/** Optional SVG/stroke metadata attached to a mark by index without altering Mark's geometry enum. */
struct MarkStyle {
  public final dashArray:Null<String> = null;
  public final lineCap:Null<String> = null;
  public final styleName:Null<String> = null;
  public final faceName:Null<String> = null;
  public final textAnchor:Null<String> = null;
  public final fill:Null<String> = null;
}

/** Already laid out in local paper millimetres. */
struct PaperContent {
  public final width:Float;
  public final height:Float;
  public final marks:Array<Mark>;
  public final markStyles:Null<Map<Int, MarkStyle>> = null;
}

/** A place on the sheet, in whole paper millimetres. */
struct PaperPosition {
  public final x:Int;
  public final y:Int;
}

/** Text lines either side of the sheet title, such as the applicant and place, and the scale and date. */
struct TitleBlock {
  public final left:Array<String>;
  public final right:Array<String>;
}

/** Optional authorship and issue status metadata printed in the sheet footer. */
struct SheetDetails {
  public final drawnBy:String = "";
  public final checkedBy:String = "";
  public final status:String = "";
}

/** Latest issue entry printed in the sheet footer. */
struct DrawingRevision {
  public final code:String;
  public final date:String;
  public final description:String;
}

/** Model-space bounds in millimetres (Y up) for a `Viewport`. */
typedef ViewportBounds = {
  left:Float,
  bottom:Float,
  right:Float,
  top:Float
}

/** Optional extra margins, pre-laid paper content, caption inset, and transform for a `Viewport`. */
typedef ViewportOptions = {
  ?extraRight:Float,
  ?extraBottom:Float,
  ?content:PaperContent,
  ?captionInset:(Float) -> Float,
  ?transform:ViewportTransform
}

/** Optional title block, authorship details, revision, and custom paper size for a `Sheet`. */
typedef SheetOptions = {
  ?block:TitleBlock,
  ?details:SheetDetails,
  ?revision:DrawingRevision,
  ?customSize:{w:Int, h:Int}
}

class Viewport {
  public final width:Float;
  public final height:Float;
  public final transform:Null<ViewportTransform>;
  public final marks:Array<Mark> = [];
  public final markStyles:Map<Int, MarkStyle> = [];
  final left:Float;
  final top:Float;

  /** Paper content has no model scale, dimension margins or drawing caption unless `transform` is supplied. */
  public static function paper(id:String, x:Float, y:Float, content:PaperContent,
      ?transform:ViewportTransform):Viewport
    return Viewport(id, "", x, y, 1, {left: 0, bottom: 0, right: 0, top: 0}, {content: content, transform: transform});

  /** Bounds are in model millimetres with Y up. Keep annotations in paper units. */
  public function new(public final id:String, title:String, public final x:Float, public final y:Float,
      public final scale:Int, bounds:ViewportBounds, ?options:ViewportOptions) {
    left = bounds.left;
    final bottom = bounds.bottom;
    final right = bounds.right;
    top = bounds.top;
    final extraRight = options?.extraRight ?? 0.0;
    final extraBottom = options?.extraBottom ?? 0.0;
    final content = options?.content;
    final captionInset = options?.captionInset;
    final transform = options?.transform;
    final defaultFactor = scale > 0 ? 1.0 / scale : 1.0;
    this.transform = content == null
      ? (transform ?? ViewportTransform(defaultFactor, left, top, 6.0, 4.0))
      : transform;
    width = content?.width ?? Math.max(55, (right - left) / scale + 12 + extraRight);
    height = content?.height ?? (top - bottom) / scale + 27 + extraBottom;
    if (content != null) {
      for (mark in content.marks) marks.push(mark);
      final styles = content.markStyles;
      if (styles != null) {
        for (index => style in styles) markStyles.set(index, style);
      }
      return;
    }
    marks.push(Line(0, height - 10, width, height - 10, Sheet.accent, 0.35));
    // Keep the drawing footprint fixed when symbols share the caption.
    final inset = captionInset == null ? 0.0 : captionInset(width);
    final available = width - inset;
    if (inset > 0 && available < 48) {
      final cx = inset + available / 2;
      label(cx, height - 7, title, 3, available - 1);
      label(cx, height - 2.5, '1:$scale', 2.6, available - 1, Sheet.accent);
    } else {
      label(inset + (available - 20) / 2, height - 5, title, 3.4, available - 23);
      label(width - 10, height - 5, '1:$scale', 3, 19, Sheet.accent);
    }
  }

  public function px(value:Float):Float return 6 + (value - left) / scale;
  public function py(value:Float):Float return 4 + (top - value) / scale;

  /** Map a model-space point `(mx, my)` (mm, Y up) to sheet paper millimetres `(x, y)` (Y down). */
  public function modelToPaper(mx:Float, my:Float):Null<{x:Float, y:Float}> {
    final t = transform;
    if (t == null) return null;
    return {x: x + t.localX(mx), y: y + t.localY(my)};
  }

  /** Map a sheet paper coordinate `(px, py)` (mm, Y down) back to model millimetres `(x, y)` (Y up). */
  public function paperToModel(px:Float, py:Float):Null<{x:Float, y:Float}> {
    final t = transform;
    if (t == null) return null;
    return {x: t.modelX(px - x), y: t.modelY(py - y)};
  }

  public function label(cx:Float, cy:Float, text:String, size:Float, limit:Float, ink:String = Sheet.dark):Void {
    final actual = Math.min(size, limit / Math.max(1, text.codePointCount() * 0.73));
    if (actual >= 1.6) marks.push(Label(cx, cy, text, actual, ink));
  }

  public function rect(west:Float, south:Float, east:Float, north:Float, ink:String, stroke:Float = 0.18):Void
    marks.push(Box(px(west), py(north), (east - west) / scale, (north - south) / scale, ink, stroke));

  public function addMark(mark:Mark, ?style:MarkStyle):Void {
    final index = marks.length;
    marks.push(mark);
    if (style != null) markStyles.set(index, style);
  }

  public function contains(u:Float, v:Float):Bool return u >= x && u <= x + width && v >= y && v <= y + height;
}

class Sheet {
  public static inline final dark = "#203342";
  public static inline final accent = "#176a6a";
  public final width:Int;
  public final height:Int;
  public final views:Array<Viewport> = [];
  public final marks:Array<Mark> = [];
  public final markStyles:Map<Int, MarkStyle> = [];

  public static function size(format:String):Result<{w:Int, h:Int}, String> return switch format {
    case "A0": Ok({w: 1189, h: 841});
    case "A1": Ok({w: 841, h: 594});
    case "A2": Ok({w: 594, h: 420});
    case "A3": Ok({w: 420, h: 297});
    case "A4": Ok({w: 297, h: 210});
    case "A5": Ok({w: 210, h: 148});
    default: Err('Unknown sheet size "$format"');
  }

  public function new(public final id:String, project:String, title:String, number:String, format:String, portrait:Bool,
      ?options:SheetOptions) {
    final block = options?.block;
    final details = options?.details;
    final revision = options?.revision;
    final customSize = options?.customSize;
    final paper = if (customSize != null) {
      if (customSize.w <= 0
        || customSize.h <= 0) {
        throw Exception('Sheet $number: Custom sheet size must be positive');
      }
      customSize;
    } else {
      switch size(format) {
        case Ok(dimensions): dimensions;
        case Err(error): throw Exception('Sheet $number: $error');
      }
    };
    width = portrait ? paper.h : paper.w;
    height = portrait ? paper.w : paper.h;
    final y = height - 29;
    marks.push(Box(8, 8, width - 16, height - 16, "#ffffff", 0.35));
    marks.push(Line(8, y, width - 8, y, dark, 0.4));
    marks.push(Line(width - 53, y, width - 53, height - 8, dark, 0.25));
    if (block != null) {
      final side = (width - 61) * 0.36;
      final right = width < 190 ? (width - 61) * 0.3 : 48.0;
      final room = width - 61 - side - right;
      final cx = 8 + side + room / 2;
      marks.push(Label(cx, y + 6, project, Math.min(3.2, (room - 9) / Math.max(1, project.codePointCount())), accent));
      marks.push(Label(cx, y + 14, title, Math.min(5, (room - 9) / Math.max(1, title.codePointCount())), dark));
      column(block.left, 8, side, y);
      column(block.right, width - 53 - right, right, y);
      for (x in [8 + side, width - 53 - right]) marks.push(Line(x, y, x, height - 8, dark, 0.25));
    } else {
      function footerLabel(cx:Float, cy:Float, w:Float, text:String, preferred:Float):Void {
        final description = text.trim();
        // Balance long labels at the word boundary nearest the middle.
        final limit = (w - 4) / 0.75;
        final totalChars = description.codePointCount();
        final middle = totalChars / 2;
        var bestSplit:Null<TextIndex> = null;
        var bestDistance = totalChars + 1.0;
        if (totalChars * 3 > limit) {
          var count = 0;
          for (idx in description.indices()) {
            if (count > 0 && description.codePointAt(idx) == " ".code) {
              final dist = Math.abs(count - middle);
              if (dist < bestDistance) {
                bestDistance = dist;
                bestSplit = idx;
              }
            }
            count++;
          }
        }
        final lines = bestSplit == null ? [description] : [
          description.slice(description.startIndex(), bestSplit).trim(),
          description.slice(description.indexAfter(bestSplit)).trim()
        ];
        var textSize = lines.length == 1 ? preferred : Math.min(preferred, 3.8);
        for (line in lines) textSize = Math.min(textSize, limit / Math.max(1, line.codePointCount()));
        for (i in 0...lines.length)
          marks.push(Label(cx, cy + (lines.length == 1 ? 0 : i * 5 - 2.5), lines[i], textSize, dark));
      }
      var edge:Float = width - 53;
      if (revision != null) {
        final w = Math.min(88, width * 0.245);
        edge -= w;
        final revCx = edge + w / 2;
        marks.push(Line(edge, y, edge, y + 21, dark, 0.25));
        marks.push(Line(edge, y + 8, edge + w, y + 8, dark, 0.18));
        final code = "REV " + revision.code;
        marks.push(Label(edge + w * 0.23, y + 4, code, Math.min(3.2, (w * 0.46 - 3) / code.codePointCount()), accent));
        marks.push(Label(edge + w * 0.73, y + 4, revision.date, Math.min(2.8, (w * 0.54 - 3) / 10), dark));
        footerLabel(revCx, y + 14.5, w, revision.description, 3);
      }
      if (details != null && (details.drawnBy != "" || details.checkedBy != "" || details.status != "")) {
        final w = Math.min(76, width * 0.24);
        edge -= w;
        marks.push(Line(edge, y, edge, y + 21, dark, 0.25));
        function cell(left:Float, top:Float, span:Float, key:String, value:String):Void {
          marks.push(Label(left + span / 2, top + 2.6, key, 1.9, accent));
          if (value != "") {
            marks.push(Label(left + span / 2, top + 7, value, Math.min(3.2, (span - 3) / value.codePointCount()),
              dark));
          }
        }
        marks.push(Line(edge, y + 10.5, edge + w, y + 10.5, dark, 0.18));
        marks.push(Line(edge + w / 2, y + 10.5, edge + w / 2, y + 21, dark, 0.18));
        cell(edge, y, w, "STATUS", details.status);
        cell(edge, y + 10.5, w / 2, "DRAWN BY", details.drawnBy);
        cell(edge + w / 2, y + 10.5, w / 2, "CHECKED BY", details.checkedBy);
      }
      final cx = (8 + edge) / 2;
      marks.push(Label(cx, y + 6, project, Math.min(3.2, (edge - 17) / project.codePointCount()), accent));
      if (edge < width - 53) footerLabel(cx, y + 14, edge - 8, title, 5);
      else marks.push(Label(cx, y + 14, title, Math.min(5, (edge - 17) / title.codePointCount()), dark));
    }
    marks.push(Label(width - 30.5, y + 6, format + "   /   mm", 3, accent));
    marks.push(Label(width - 30.5, y + 14, number, Math.min(5, 39 / number.codePointCount()), dark));
  }

  function column(lines:Array<String>, x:Float, span:Float, y:Float):Void {
    final step = 21 / (lines.length + 1);
    for (i in 0...lines.length) {
      marks.push(Label(x + span / 2, y + step * (i + 1), lines[i],
        Math.min(2.6, (span - 4) / lines[i].codePointCount() / 0.6), dark));
    }
  }

  public function addMark(mark:Mark, ?style:MarkStyle):Void {
    final index = marks.length;
    marks.push(mark);
    if (style != null) markStyles.set(index, style);
  }

  /** Check at issue time. Model growth must never prevent an otherwise valid building edit. */
  public function problem():String {
    final issues = problems(null, true);
    return issues.length == 0 ? "" : issues[0];
  }

  public function problems(?label:(String) -> String, firstOnly:Bool = false):Array<String> {
    final issues:Array<String> = [];
    final name = label ?? (item -> "#" + item);
    for (i in 0...views.length) {
      final a = views[i];
      if (a.x < 9 || a.y < 9 || a.x + a.width > width - 9 || a.y + a.height > height - 30) {
        issues.push('Viewport ${name(a.id)} exceeds the drawing area');
        if (firstOnly) return issues;
      }
      for (j in i + 1...views.length) {
        final b = views[j];
        if (a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height) {
          issues.push('Viewports ${name(a.id)} and ${name(b.id)} overlap');
          if (firstOnly) return issues;
        }
      }
    }
    return issues;
  }

  /** Search the free corners in reading order, with a 3 mm gap between drawings. */
  public function available(w:Float, h:Float):Null<PaperPosition> {
    final xs = [12];
    final ys = [12];
    for (v in views) {
      xs.push(Math.ceil(v.x + v.width + 3));
      ys.push(Math.ceil(v.y + v.height + 3));
    }
    xs.sort((a, b) -> std.Comparison.compare(a, b));
    ys.sort((a, b) -> std.Comparison.compare(a, b));
    for (y in ys) {
      for (x in xs) {
        if (x < 9 || y < 9 || x + w > width - 9 || y + h > height - 30) continue;
        if (!views.exists(v -> x < v.x + v.width + 3 && v.x < x + w + 3
          && y < v.y + v.height + 3 && v.y < y + h + 3)) {
          return PaperPosition(x, y);
        }
      }
    }
    return null;
  }

  /** Match like edges and centres. Each axis is independent and rounds to paper millimetres. */
  public function align(item:Viewport, x:Float, y:Float, tolerance:Float):PaperPosition {
    function axis(at:Float, span:Float, horizontal:Bool):Int {
      var best = at;
      var distance = tolerance;
      for (v in views) {
        if (v != item) {
          final start = horizontal ? v.x : v.y;
          final delta = (horizontal ? v.width : v.height) - span;
          for (target in [start, start + delta / 2, start + delta]) {
            final d = Math.abs(target - at);
            if (d < distance) {
              distance = d;
              best = target;
            }
          }
        }
      }
      return Math.round(best);
    }
    return PaperPosition(axis(x, item.width, true), axis(y, item.height, false));
  }

  public function viewportById(id:String):Null<Viewport> {
    for (view in views) {
      if (view.id == id) return view;
    }
    return null;
  }

  public function pick(x:Float, y:Float):Null<Viewport> {
    var index = views.length;
    while (index > 0) {
      final view = views[--index];
      if (view.contains(x, y)) return view;
    }
    return null;
  }
}
