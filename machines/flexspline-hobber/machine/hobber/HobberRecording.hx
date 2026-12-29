package hobber;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;

typedef RecordingBoxBounds = {
  final x0:Float;
  final x1:Float;
  final y0:Float;
  final y1:Float;
  final z0:Float;
  final z1:Float;
}

/**
 * Helpers for hobber parts that record in their own frame while the layout still gives their shapes in the part datum frame:
 * a datum-frame box as a box in the part's frame, and a frame as a recorded datum. As the layout moves to skeleton frames,
 * the calls fall away.
 */
class HobberRecording {
  /**
   * The axis-aligned box `bounds` of the frame `toOwn` maps from, as a box in the part's frame. The part's axes
   * are a permutation of that frame's, so the box stays axis-aligned.
   */
  public static function box(b:DocumentBuilder, toOwn:AssemblyFrame, bounds:RecordingBoxBounds):Feature {
    final lo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final hi = [
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    for (x in [bounds.x0, bounds.x1]) {
      for (y in [bounds.y0, bounds.y1]) {
        for (z in [bounds.z0, bounds.z1]) {
          final p = F.transformPoint(toOwn, x, y, z);
          final v = [p.x, p.y, p.z];
          for (i in 0...3) {
            lo[i] = Math.min(lo[i], v[i]);
            hi[i] = Math.max(hi[i], v[i]);
          }
        }
      }
    }
    return b.boxBetween(lo[0], hi[0], lo[1], hi[1], lo[2], hi[2]);
  }

  /** `frame` (in the part's frame) recorded as the datum `name`: its +Z is the plane's normal, its +X the plane's x direction. */
  public static function datum(b:DocumentBuilder, name:String, frame:AssemblyFrame):Void {
    final o = F.transformPoint(frame, 0, 0, 0);
    final x = F.transformVector(frame, 1, 0, 0);
    final z = F.transformVector(frame, 0, 0, 1);
    b.datum(name, Plane(Vector(o.x, o.y, o.z), Vector(x.x, x.y, x.z), Vector(z.x, z.y, z.z)));
  }
}
