package materia.cad.ui;

import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface.SceneItemView;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.FlatPattern;

/** Active sheet-metal flat pattern overlay payload projected onto the 3D viewport. */
typedef SheetFlatOverlayData = {
  final item:SceneItemView;
  final flat:FlatPattern;
}

/** Minimal scene surface exposing an active sheet-metal flat pattern for viewport bend overlays. */
interface SheetBendOverlaySource {
  public function visualRevisionValue():Int;
  public function selectionRevisionValue():Int;
  public function activeSheetFlatOverlay():Null<SheetFlatOverlayData>;
}

/**
 * CAD workbench viewport overlay painting exact developed fold intervals projected from an
 * active sheet-metal flat pattern onto `EditorPerspectiveViewport`.
 */
class SheetBendOverlayLayer implements ViewportOverlayLayer {

  public function new(final scene:SheetBendOverlaySource) {}

  public function key():String {
    final overlay = scene.activeSheetFlatOverlay();
    return overlay == null ? "sheet:none"
      : 'sheet:${scene.visualRevisionValue()}:${scene.selectionRevisionValue()}:${overlay.item.id}';
  }

  public function paint(canvas:Canvas, _fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final overlay = scene.activeSheetFlatOverlay();
    if (overlay == null) return;
    final item = overlay.item;
    final flat = overlay.flat;
    for (bend in flat.bends()) {
      final path = PathBuilder();
      var visible = false;
      for (line in bend.lines()) {
        final a = flat.plane.toWorld(Vector(line.start.x, line.start.y, 0));
        final b = flat.plane.toWorld(Vector(line.end.x, line.end.y, 0));
        final projected = camera.projectSegment({
          x0: item.x + a.x * 0.001,
          y0: item.y + a.y * 0.001,
          z0: item.z + a.z * 0.001,
          x1: item.x + b.x * 0.001,
          y1: item.y + b.y * 0.001,
          z1: item.z + b.z * 0.001
        }, width, height);
        if (projected == null) continue;
        path.moveTo(projected[0].x, projected[0].y).lineTo(projected[1].x, projected[1].y);
        visible = true;
      }
      if (visible) {
        canvas.strokeTransient(path.build(),
          bend.up() ? Color.rgba(0.2, 0.65, 1, 1) : Color.rgba(1, 0.55, 0.15, 1),
          1.5);
      }
    }
  }
}
