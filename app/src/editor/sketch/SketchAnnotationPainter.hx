package app.editor.sketch;

import app.ui.PerspectiveCamera.PerspectiveScreenPoint;
import cadkit.sketch.edit.HudField;
import cadkit.sketch.edit.SketchAnnotation;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.TextLayout;
import haxeon.ui.TextStyle;
import std.collections.ReadonlyArray;

/** Draws a sketch's constraint glyphs and dimensions (see `SketchAnnotations`) over the canvas. */
class SketchAnnotationPainter implements std.Disposable {
  static inline final MAX_LAYOUTS = 256;
  static final DIMENSION_COLOR = Color.rgba(0.12, 0.32, 0.72, 1.0);
  static final REFERENCE_COLOR = Color.rgba(0.42, 0.45, 0.5, 1.0);
  static final GLYPH_COLOR = Color.rgba(0.2, 0.2, 0.24, 1.0);
  static final INACTIVE_COLOR = Color.rgba(0.55, 0.55, 0.58, 0.8);
  static final ERROR_COLOR = Color.rgba(0.8, 0.12, 0.12, 1.0);
  static final PILL = Color.rgba(1.0, 1.0, 1.0, 0.88);

  final fonts:FontCollection;
  final layouts:Map<String, TextLayout> = new Map();
  var count:Int = 0;
  /** Where each dimension's label was drawn last (screen pixels: x, y, width, height), for hit-testing clicks and drags. */
  final hitIds:Array<String> = [];
  final hitRects:Array<Rect> = [];
  final hitDimensions:Array<Bool> = [];

  public function new(fonts:FontCollection) {
    this.fonts = fonts;
  }

  /** Releases the shaped text. */
  public function dispose():Void {
    for (layout in layouts) layout.dispose();
    layouts.clear();
    count = 0;
  }

  function layout(text:String, color:Color, key:String):TextLayout {
    var found = layouts.get(key + text);
    if (found != null) return found;
    // Labels change as values are dragged; keep the cache from growing without bound.
    if (count >= MAX_LAYOUTS) dispose();
    var made = TextLayout.create(fonts, text, 240.0, new TextStyle(12.0));
    made.setColor(color);
    layouts.set(key + text, made);
    count++;
    return made;
  }

  /** The constraint whose glyph or label is at a screen point, or null. */
  public function constraintAt(x:Float, y:Float):Null<String> {
    var index = hitIndex(x, y);
    return index < 0 ? null : hitIds[index];
  }

  /** Whether what `constraintAt` found is a dimension (its label can be dragged and typed over). */
  public function isDimensionAt(x:Float, y:Float):Bool {
    var index = hitIndex(x, y);
    return index >= 0 && hitDimensions[index];
  }

  function hitIndex(x:Float, y:Float):Int {
    for (index in 0...hitIds.length) {
      var rect = hitRects[index];
      if (x >= rect.x && x <= rect.x + rect.width && y >= rect.y && y <= rect.y + rect.height) return index;
    }
    return -1;
  }

  function addHit(id:String, rect:Rect, dimension:Bool):Void {
    hitIds.push(id);
    hitRects.push(rect);
    hitDimensions.push(dimension);
  }

  /** Map raw CadKit constraint glyph tokens to crisp engineering symbols for the 3D sketch overlay. */
  public static function displayGlyph(raw:String):String {
    return switch raw {
      case "//": "∥";
      case "L": "⊥";
      case "T": "⌒";
      case "O": "◎";
      case "S": "⇄";
      default: raw;
    };
  }

  /**
   * Paints every annotation; `project` maps sketch units to screen pixels (null when behind the eye). The dimension named by
   * `editing` shows `editText` with a caret (and `editError` under it) instead of its value.
   */
  public function paint(canvas:Canvas, annotations:Array<SketchAnnotation>,
      project:(Float, Float) -> Null<PerspectiveScreenPoint>, ?editing:String, editText:String = "",
      editError:String = "", ?selected:ReadonlyArray<String>):Void {
    hitIds.truncate(0);
    hitRects.truncate(0);
    hitDimensions.truncate(0);
    var measure = new PathBuilder(), reference = new PathBuilder();
    var hasMeasure = false, hasReference = false;
    for (item in annotations) {
      if (!item.dimension) continue;
      var path = item.reference ? reference : measure;
      var lines = item.lines;
      for (index in 0...(lines.length / 4).toInt()) {
        var a = project(lines[4 * index], lines[4 * index + 1]);
        var b = project(lines[4 * index + 2], lines[4 * index + 3]);
        if (a == null || b == null) continue;
        path.moveTo(a.x, a.y).lineTo(b.x, b.y);
        if (item.reference) hasReference = true;
        else hasMeasure = true;
      }
      var curve = item.curve;
      var started = false;
      for (index in 0...(curve.length / 2).toInt()) {
        var at = project(curve[2 * index], curve[2 * index + 1]);
        if (at == null) {
          started = false;
          continue;
        }
        if (started) path.lineTo(at.x, at.y);
        else path.moveTo(at.x, at.y);
        started = true;
        if (item.reference) hasReference = true;
        else hasMeasure = true;
      }
    }
    if (hasMeasure) canvas.strokeTransient(measure.build(), DIMENSION_COLOR, 1.0);
    if (hasReference) canvas.strokeTransient(reference.build(), REFERENCE_COLOR, 1.0);
    for (item in annotations) {
      var at = project(item.x, item.y);
      if (at == null) continue;
      if (item.dimension) {
        if (editing != null && item.constraintId == editing) {
          var rect = pill(canvas, editText + "|", at.x, at.y, DIMENSION_COLOR, "dim", true, true);
          if (editError != "") pill(canvas, editError, at.x, rect.y + 1.5 * rect.height + 4.0, ERROR_COLOR, "err");
          addHit(item.constraintId, rect, true);
        } else {
          var rect = pill(canvas, item.label, at.x, at.y,
            item.inactive ? INACTIVE_COLOR : item.reference ? REFERENCE_COLOR : DIMENSION_COLOR,
            item.inactive ? "off" : item.reference ? "ref" : "dim",
            selected != null && selected.contains(item.constraintId), true);
          addHit(item.constraintId, rect, true);
        }
      } else if (item.glyph == "o") {
        dot(canvas, at.x + item.slot * 10.0, at.y, item.inactive);
      } else {
        var rect = pill(canvas, displayGlyph(item.glyph), at.x + 12.0 + item.slot * 20.0, at.y - 12.0,
          item.inactive ? INACTIVE_COLOR : GLYPH_COLOR, item.inactive ? "off" : "glyph",
          selected != null && selected.contains(item.constraintId));
        addHit(item.constraintId, rect, false);
      }
    }
  }

  /** `text` centred on (x, y) on a light rounded backing. */
  function pill(canvas:Canvas, text:String, x:Float, y:Float, color:Color, kind:String, outlined:Bool = false,
      dimension:Bool = false):Rect {
    var shaped = layout(text, color, kind + ":");
    var size = shaped.measure();
    var ink = text.codePointCount() * 6.8;
    var width = ink + 8.0, height = size.height + 2.0;
    // Projection can put two distinct dimensions on the same pixels. Keep the
    // drawn label and its pointer target together, independent of zoom.
    if (dimension) {
      final anchor = y;
      var moved = true;
      while (moved) {
        moved = false;
        for (i in 0...hitRects.length) {
          if (!hitDimensions[i]) continue;
          final other = hitRects[i];
          if (x + width / 2 + 4 <= other.x || x - width / 2 >= other.x + other.width + 4
            || y + height / 2 + 4 <= other.y || y - height / 2 >= other.y + other.height + 4) {
            continue;
          }
          y = other.y + other.height + 5 + height / 2;
          moved = true;
        }
      }
      if (y != anchor) {
        final leader = new PathBuilder();
        leader.moveTo(x, anchor).lineTo(x, y - height / 2);
        canvas.strokeTransient(leader.build(), color, 1.0);
      }
    }
    var rect = new Rect(x - width / 2, y - height / 2, width, height);
    if (outlined) {
      canvas.fillRoundedRect(new Rect(rect.x - 1.5, rect.y - 1.5, rect.width + 3.0, rect.height + 3.0), 5.0,
        DIMENSION_COLOR);
    }
    canvas.fillRoundedRect(rect, 4.0, PILL);
    canvas.drawText(shaped, x - ink / 2, y - size.height / 2);
    return rect;
  }

  /** The heads-up fields of a gesture beside the cursor (`x`, `y` in pixels): "length  12.5", the focused one outlined, a locked one marked. */
  public function paintHud(canvas:Canvas, fields:Array<HudField>, focus:Int, x:Float, y:Float):Void {
    for (index in 0...fields.length) {
      var field = fields[index];
      var text = field.label + "  "
        + (field.typed != "" ? field.typed + "|" : formatNumber(field.value, field.kind == "angle"));
      if (field.locked) text += " *";
      var rect = pill(canvas, text, x + 70.0, y + 18.0 + index * 24.0,
        field.error != "" ? ERROR_COLOR : DIMENSION_COLOR, field.error != "" ? "err" : "dim",
        index == focus);
      if (field.error != "")
        pill(canvas, field.error, rect.x + rect.width / 2, rect.y + rect.height + 12.0, ERROR_COLOR, "err");
    }
  }

  static function formatNumber(value:Float, angle:Bool):String
    return '${value.roundTo(2)}' + (angle ? "°" : "");

  /** A coincident constraint: a small marker on the point it joins. */
  function dot(canvas:Canvas, x:Float, y:Float, inactive:Bool):Void {
    canvas.fillRect(new Rect(x - 2.5, y - 2.5, 5.0, 5.0), inactive ? INACTIVE_COLOR : DIMENSION_COLOR);
  }
}
