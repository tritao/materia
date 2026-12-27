package app.editor.cad;

import app.editor.viewport.ViewportOverlayLayer;
import app.model.SceneCadFeatures;
import app.ui.EditorScene;
import app.ui.PerspectiveCamera;
import cadkit.modeling.Vector;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;

/**
 * CAD workbench viewport overlay painting exact developed fold intervals projected from an
 * active sheet-metal flat pattern onto `EditorPerspectiveViewport`.
 */
class SheetBendOverlayLayer implements ViewportOverlayLayer {
  final scene:EditorScene;

  public function new(scene:EditorScene) {
    this.scene = scene;
  }

  public function key():String {
    final overlay = SceneCadFeatures.activeSheetFlatOverlay(scene);
    return overlay == null ? "sheet:none"
      : 'sheet:${scene.visualRevision}:${scene.selectionRevision}:${overlay.item.id}';
  }

  public function paint(canvas:Canvas, _fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final overlay = SceneCadFeatures.activeSheetFlatOverlay(scene);
    if (overlay == null) return;
    final item = overlay.item;
    final flat = overlay.flat;
    for (bend in flat.bends()) {
      final path = new PathBuilder();
      var visible = false;
      for (line in bend.lines()) {
        final a = flat.plane.toWorld(new Vector(line.start.x, line.start.y, 0));
        final b = flat.plane.toWorld(new Vector(line.end.x, line.end.y, 0));
        final projected = camera.projectSegment(item.x + a.x * 0.001,
          item.y + a.y * 0.001,
          item.z + a.z * 0.001,
          item.x + b.x * 0.001,
          item.y + b.y * 0.001,
          item.z + b.z * 0.001,
          width,
          height);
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
