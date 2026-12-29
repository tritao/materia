package nativekit.scene.gizmo.uikit;

import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Paint.SolidPaint;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.TextLayout;
import haxeon.ui.TextStyle;
import materia.spatial.Vec3;
import nativekit.scene.gizmo.GizmoBasis;
import nativekit.scene.gizmo.GizmoCamera;
import nativekit.scene.gizmo.GizmoPoint;
import nativekit.scene.gizmo.RotationGizmo;
import nativekit.scene.gizmo.ScaleGizmo;
import nativekit.scene.gizmo.TranslationGizmo;
import nativekit.scene.gizmo.TranslationHandle;
import std.collections.ReadonlyArray;

/** Optional UIKit presentation of the pure gizmos. No documents, World, assets or history dependencies. */
class TransformGizmoOverlay implements std.Disposable {
  public private(set) var move:Null<TranslationGizmo>;
  public private(set) var rotate:Null<RotationGizmo>;
  public private(set) var scale:Null<ScaleGizmo>;
  public private(set) var tool:GizmoTool = Move;
  public var hover:Null<String>;
  var frameKey:Null<String>;
  var canvasWidth:Float = 0;
  var canvasHeight:Float = 0;
  final labels:Map<String, TextLayout> = Map();
  var labelPaint:Null<SolidPaint>;
  public function new(final fonts:FontCollection) {
    if (fonts == null) throw "Gizmo overlay requires font services";
  }
  public function valid(key:String):Bool return frameKey != null && frameKey == key;
  public function hide():Void {
    move = null;
    rotate = null;
    scale = null;
    frameKey = null;
    hover = null;
  }
  public function invalidateSize(width:Float, height:Float):Void {
    if (Math.abs(width - canvasWidth) > 0.5 || Math.abs(height - canvasHeight) > 0.5) hide();
  }
  public function layout(key:String,
      tool:GizmoTool,
      camera:GizmoCamera,
      pivot:Vec3,
      basis:GizmoBasis,
      localBasis:GizmoBasis):Void {
    if (key == null || key.length == 0 || tool == null
      || camera == null || !pivot.isFinite() || basis == null
      || localBasis == null) {
      throw "Invalid gizmo overlay layout";
    }
    var nextMove:Null<TranslationGizmo> = null;
    var nextRotate:Null<RotationGizmo> = null;
    var nextScale:Null<ScaleGizmo> = null;
    switch tool {
      case Move:
        nextMove = TranslationGizmo(camera, pivot, 90, 8, basis);
      case Rotate:
        nextRotate = RotationGizmo(camera, pivot, 75, basis);
      case Scale:
        nextScale = ScaleGizmo(camera, pivot, localBasis);
    }
    final previousHover = frameKey == key ? hover : null;
    hide();
    move = nextMove;
    rotate = nextRotate;
    scale = nextScale;
    hover = previousHover;
    frameKey = key;
    this.tool = tool;
    canvasWidth = camera.width;
    canvasHeight = camera.height;
  }
  public function pick(x:Float, y:Float):Null<String> return switch tool {
    case Move:
      final layout = move;
      final handle = layout?.pick(x, y);
      handle == null ? null : TranslationGizmo.label(handle);
    case Rotate:
      final layout = rotate;
      final handle = layout?.pick(x, y);
      handle == null ? null : TranslationGizmo.label(handle);
    case Scale:
      final layout = scale;
      final handle = layout?.pick(x, y);
      handle == null ? null : ScaleGizmo.label(handle);
  };
  public function shapes():Array<OverlayShape> {
    final result:Array<OverlayShape> = [];
    switch tool {
      case Move:
        final layout = move;
        if (layout != null) {
          for (shape in layout.shapes()) result.push(OverlayShape(shape.label, shape.points()));
        }
      case Rotate:
        final layout = rotate;
        if (layout != null) {
          for (shape in layout.shapes()) result.push(OverlayShape(shape.label, shape.points()));
        }
      case Scale:
        final layout = scale;
        if (layout != null) {
          for (shape in layout.shapes()) result.push(OverlayShape(shape.label, shape.points()));
        }
    }
    return result;
  }
  public function paint(canvas:Canvas, following:Bool, displacement:Vec3):Void {
    if (tool == Scale) {
      paintScale(canvas);
      return;
    }
    if (tool == Rotate) {
      paintRotation(canvas);
      return;
    }
    final layout = move;
    if (layout == null) return;
    final shapes = following ? layout.translatedShapes(displacement) : layout.shapes();
    canvas.save();
    canvas.clip(Rect(0, 0, canvasWidth, canvasHeight));
    for (shape in shapes) {
      final points = shape.points();
      final hot = shape.label == hover;
      final color = hot ? Color.rgba(1, 0.85, 0.2, 1) : switch shape.handle {
        case AxisX, PlaneYZ:
          Color.rgba(1, 0.3, 0.25, 1);
        case AxisY, PlaneXZ:
          Color.rgba(0.35, 0.95, 0.4, 1);
        case AxisZ, PlaneXY:
          Color.rgba(0.3, 0.6, 1, 1);
      };
      var path = PathBuilder().moveTo(points[0].x, points[0].y);
      for (index in 1...points.length) path.lineTo(points[index].x, points[index].y);
      if (points.length == 4) {
        path.close();
        canvas.fillTransient(path.build(), Color.rgba(hot ? 1 : 0.5, hot ? 0.85 : 0.65, hot ? 0.2 : 0.8, 0.35));
        path = PathBuilder().moveTo(points[0].x, points[0].y);
        for (index in 1...points.length) path.lineTo(points[index].x, points[index].y);
        path.close();
      }
      canvas.strokeTransient(path.build(), color, hot ? 4 : 2);
      if (points.length == 2) {
        final a = points[0];
        final b = points[1];
        var dx = b.x - a.x;
        var dy = b.y - a.y;
        final length = Math.sqrt(dx * dx + dy * dy);
        dx /= length;
        dy /= length;
        canvas.fillTransient(PathBuilder().moveTo(b.x, b.y).lineTo(b.x - 8 * dx - 4 * dy,
          b.y - 8 * dy + 4 * dx).lineTo(b.x - 8 * dx + 4 * dy,
          b.y - 8 * dy - 4 * dx).close().build(),
          color);
        if (labelPaint == null) labelPaint = SolidPaint.create(Color.rgba(1, 1, 1, 1));
        var label = labels.get(shape.label);
        if (label == null) {
          label = TextLayout.create(fonts, shape.label, 24, TextStyle(13));
          labels.set(shape.label, label);
        }
        canvas.setPaint(labelPaint);
        canvas.drawText(label, b.x + 5, b.y - 8);
      }
    }
    canvas.restore();
  }
  function paintRotation(canvas:Canvas):Void {
    final rings = rotate;
    if (rings == null) return;
    canvas.save();
    canvas.clip(Rect(0, 0, canvasWidth, canvasHeight));
    for (shape in rings.shapes()) {
      final color = shape.label == hover ? Color.rgba(1, 0.85, 0.2, 1) : switch shape.handle {
        case AxisX:
          Color.rgba(1, 0.3, 0.25, 1);
        case AxisY:
          Color.rgba(0.35, 0.95, 0.4, 1);
        default:
          Color.rgba(0.3, 0.6, 1, 1);
      };
      final points = shape.points();
      final path = PathBuilder();
      path.moveTo(points[0].x, points[0].y);
      for (i in 1...points.length) path.lineTo(points[i].x, points[i].y);
      canvas.strokeTransient(path.build(), color, shape.label == hover ? 3 : 2);
    }
    canvas.restore();
  }
  function paintScale(canvas:Canvas):Void {
    final layout = scale;
    if (layout == null) return;
    canvas.save();
    canvas.clip(Rect(0, 0, canvasWidth, canvasHeight));
    for (shape in layout.shapes()) {
      final hot = shape.label == hover;
      final color = hot ? Color.rgba(1, 0.85, 0.2, 1) : switch shape.handle {
        case ScaleX:
          Color.rgba(1, 0.3, 0.25, 1);
        case ScaleY:
          Color.rgba(0.35, 0.95, 0.4, 1);
        case ScaleZ:
          Color.rgba(0.3, 0.6, 1, 1);
        case Uniform:
          Color.rgba(0.95, 0.95, 0.95, 1);
      };
      final points = shape.points();
      final path = PathBuilder().moveTo(points[0].x, points[0].y);
      for (i in 1...points.length) path.lineTo(points[i].x, points[i].y);
      if (points.length == 4) {
        path.close();
        canvas.fillTransient(path.build(), color);
      } else {
        canvas.strokeTransient(path.build(), color, hot ? 4 : 2);
        final tip = points[1];
        canvas.fillRect(Rect(tip.x - 4, tip.y - 4, 8, 8), color);
      }
    }
    canvas.restore();
  }
  public function dispose():Void {
    hide();
    for (label in labels) label.dispose();
    labels.clear();
    labelPaint?.dispose();
    labelPaint = null;
  }
}

/** Detached projected points for accessibility/debug consumers, never authored data. */
struct OverlayShape {
  public final handle:String;
  public final points:ReadonlyArray<GizmoPoint>;
}
