package materia.cad.ui;

import app.core.ui.PerspectiveCamera;
import materia.cad.parametric.ShapeSnapIndex;
import materia.spatial.Vec3;

/** The `ShapeSnapIndex` of the open part in part millimetres, made again for each revision. */
class PartSnapGeometry {
  var revision:Int = -1;
  var cached:Null<ShapeSnapIndex> = null;

  public function new(final part:HxonPartProject) {}

  /** The part's snap features, or null while it has no solid. */
  public function index():Null<ShapeSnapIndex> {
    if (revision != part.revision) {
      revision = part.revision;
      cached = null;
    }
    final doc = part.current.partDocument;
    if (doc == null || !part.hasSolid) return null;
    if (cached == null) cached = ShapeSnapIndex(doc.result(), doc.document.metresPerUnit * 1000.0);
    return cached;
  }

  /** The face of the solid drawn at a viewport pixel, or -1. */
  public function pick(camera:PerspectiveCamera, x:Float, y:Float, width:Float, height:Float):Int {
    final ray = camera.screenRay(x, y, Math.max(1.0, width), Math.max(1.0, height));
    return index()?.pickFace(Vec3(ray.originX, ray.originY, ray.originZ).scale(1000.0),
      Vec3(ray.directionX, ray.directionY, ray.directionZ).normalized()) ?? -1;
  }
}
