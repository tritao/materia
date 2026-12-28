package app.core.editor.viewport;

import app.core.drawing.DrawingSurface;
import app.core.ui.PerspectiveCamera;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import spatialkit.SpatialInference3D.DragInferenceResult;
import spatialkit.SpatialInference3D.InferenceKind;
import spatialkit.SpatialInference3D.InferenceResult;

/** Screen-space marker glyph for an inference cue. */
enum InferenceMarker {
  /** Filled square: an exact endpoint. */
  Square;
  /** Diamond: a midpoint or flush-height snap. */
  Diamond;
  /** Circle with crosshair: an arc / circle centre. */
  Crosshair;
  /** Small dot: axis, reference, on-geometry, and free points. */
  Dot;
}

/** An `InferenceResult` projected into viewport pixels, ready to paint (or hit-test in tests). */
struct ProjectedInference {
  public final x:Float;
  public final y:Float;
  public final kind:InferenceKind;
  public final marker:InferenceMarker;
  public final color:Color;
  public final label:String;
  /** Clipped guide line endpoints `[x0, y0, x1, y1]`, or null when there is no visible guide. */
  public final guide:Null<Array<Float>>;
}

/**
 * Renderer-agnostic 2D overlay for `SpatialInference3D` cues: a dashed guide line
 * (`guideStart -> guideEnd`), a snap marker, and a compact colored cue pill
 * ("On Red Axis", "Midpoint", "Flush", ...). Results must be in the camera's world units.
 * It paints with transient `Canvas` paths only, so Push/Pull, on-face sketching, and
 * assembly drags share one look without adding scene geometry.
 */
class ViewportInferenceOverlay {
  public static inline final DASH:Float = 6.0;
  public static inline final GAP:Float = 4.0;
  public static inline final MARKER_RADIUS:Float = 5.5;
  public static inline final PILL_OFFSET_X:Float = 16.0;
  public static inline final PILL_OFFSET_Y:Float = -18.0;

  /** Adapts a 1D drag result so drags and free placement share one painter. */
  public static function fromDrag(drag:DragInferenceResult):InferenceResult
    return InferenceResult(drag.point, drag.kind, drag.guideStart, drag.guideEnd, drag.label, drag.colorHex);

  /** `0xRRGGBB` to an opaque `Color`. */
  public static function color(hex:Int, alpha:Float = 1.0):Color
    return Color.rgba(((hex >> 16) & 0xFF) / 255.0, ((hex >> 8) & 0xFF) / 255.0, (hex & 0xFF) / 255.0, alpha);

  public static function markerFor(kind:InferenceKind):InferenceMarker return switch kind {
    case Vertex: Square;
    case Midpoint | FlushHeight: Diamond;
    case ArcCenter: Crosshair;
    case Free | AxisX | AxisY | AxisZ | LocalAxis | Parallel | Perpendicular | OnEdge | OnFace: Dot;
  };

  /** Project `result` with `camera`; null when its point is behind the eye. */
  public static function project(result:InferenceResult, camera:PerspectiveCamera, width:Float,
      height:Float):Null<ProjectedInference> {
    final at = camera.project(result.point.x, result.point.y, result.point.z, width, height);
    if (at == null) return null;
    final start = result.guideStart;
    final end = result.guideEnd;
    var guide:Null<Array<Float>> = null;
    if (start != null && end != null && start.distanceTo(end) > 1e-12) {
      final clipped = camera.projectSegment({
        x0: start.x,
        y0: start.y,
        z0: start.z,
        x1: end.x,
        y1: end.y,
        z1: end.z
      }, width, height);
      if (clipped != null) guide = [clipped[0].x, clipped[0].y, clipped[1].x, clipped[1].y];
    }
    return ProjectedInference(at.x, at.y, result.kind, markerFor(result.kind), color(result.colorHex), result.label,
      guide);
  }

  /**
   * Dash runs `[x0, y0, x1, y1, ...]` covering segment `(x0, y0) -> (x1, y1)` with `dash`-long
   * strokes separated by `gap`; the final dash is trimmed to the segment end.
   */
  public static function dashes(x0:Float, y0:Float, x1:Float, y1:Float, dash:Float = DASH,
      gap:Float = GAP):Array<Float> {
    final out:Array<Float> = [];
    final dx = x1 - x0;
    final dy = y1 - y0;
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length < 1e-6 || dash <= 0.0 || gap < 0.0) return out;
    final ux = dx / length;
    final uy = dy / length;
    var at = 0.0;
    while (at < length) {
      final stop = Math.min(length, at + dash);
      out.push(x0 + ux * at);
      out.push(y0 + uy * at);
      out.push(x0 + ux * stop);
      out.push(y0 + uy * stop);
      at = stop + gap;
    }
    return out;
  }

  /** Paint the guide, marker, and cue pill for `result`. */
  public static function paint(canvas:Canvas, surface:DrawingSurface, fonts:Null<FontCollection>,
      camera:PerspectiveCamera, width:Float, height:Float, result:InferenceResult):Void {
    final projected = project(result, camera, width, height);
    if (projected != null) paintProjected(canvas, surface, fonts, width, height, projected);
  }

  /** Paint a 1D drag cue (Push/Pull flush height, assembly drag). */
  public static function paintDrag(canvas:Canvas, surface:DrawingSurface, fonts:Null<FontCollection>,
      camera:PerspectiveCamera, width:Float, height:Float, drag:DragInferenceResult):Void
    paint(canvas, surface, fonts, camera, width, height, fromDrag(drag));

  public static function paintProjected(canvas:Canvas, surface:DrawingSurface, fonts:Null<FontCollection>,
      width:Float, height:Float, projected:ProjectedInference):Void {
    final ink = projected.color;
    final halo = Color.rgba(0.04, 0.06, 0.09, 0.55);
    final guide = projected.guide;
    if (guide != null) {
      final runs = dashes(guide[0], guide[1], guide[2], guide[3]);
      if (runs.length > 0) {
        final path = PathBuilder();
        var i = 0;
        while (i + 3 < runs.length) {
          path.moveTo(runs[i], runs[i + 1]).lineTo(runs[i + 2], runs[i + 3]);
          i += 4;
        }
        final built = path.build();
        canvas.strokeTransient(built, halo, 3.5);
        canvas.strokeTransient(built, ink, 1.5);
      }
    }
    paintMarker(canvas, projected.x, projected.y, projected.marker, ink, halo);
    if (projected.label == "") return;
    ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
      cx: projected.x + PILL_OFFSET_X + Math.min(80.0, projected.label.codePointCount() * 3.4),
      cy: projected.y + PILL_OFFSET_Y,
      viewportWidth: width,
      viewportHeight: height,
      text: projected.label,
      bgColor: Color.rgba(0.06, 0.08, 0.12, 0.9),
      borderColor: ink,
      minWidth: 48.0
    });
  }

  static function paintMarker(canvas:Canvas, x:Float, y:Float, marker:InferenceMarker, ink:Color, halo:Color):Void {
    final r = MARKER_RADIUS;
    switch marker {
      case Square:
        canvas.fillRect(Rect(x - r - 1.0, y - r - 1.0, 2.0 * r + 2.0, 2.0 * r + 2.0), halo);
        canvas.fillRect(Rect(x - r, y - r, 2.0 * r, 2.0 * r), ink);
      case Diamond:
        final path = PathBuilder().moveTo(x, y - r - 1.5).lineTo(x + r + 1.5, y).lineTo(x, y + r + 1.5)
          .lineTo(x - r - 1.5, y).close().build();
        canvas.strokeTransient(path, halo, 4.0);
        canvas.fillTransient(path, ink);
      case Crosshair:
        final ring = PathBuilder().roundRect(x - r, y - r, 2.0 * r, 2.0 * r, r).build();
        final cross = PathBuilder()
          .moveTo(x - r - 3.0, y)
          .lineTo(x + r + 3.0, y)
          .moveTo(x, y - r - 3.0)
          .lineTo(x, y + r + 3.0)
          .build();
        canvas.strokeTransient(ring, halo, 4.0);
        canvas.strokeTransient(ring, ink, 1.8);
        canvas.strokeTransient(cross, ink, 1.4);
      case Dot:
        canvas.fillRoundedRect(Rect(x - 4.5, y - 4.5, 9.0, 9.0), 4.5, halo);
        canvas.fillRoundedRect(Rect(x - 3.0, y - 3.0, 6.0, 6.0), 3.0, ink);
    }
  }
}
