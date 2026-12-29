package materia.machine.component;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactBoardPattern;
import materia.project.SceneArtifact.SceneArtifactMarkerPattern;

/**
 * A pattern printed on a part's face, in the part's frame (millimetres): centred at `frame`, whose +X points into
 * the printed face; the image's rightward direction is the frame's -Y and its downward direction -Z. Exactly one
 * of `marker` and `board` is set.
 */
typedef PrintedPattern = {
  var frame:AssemblyFrame;
  var widthMm:Float;
  var heightMm:Float;
  @:optional var marker:SceneArtifactMarkerPattern;
  @:optional var board:SceneArtifactBoardPattern;
}

class PrintedPatterns {
  /**
   * The frame of a pattern printed on a face whose outward normal is the part's +Z, centred at (x, y, z) and read
   * with the image's right along +X and its top along +Y, as seen from above.
   */
  public static function onTopFace(x:Float, y:Float, z:Float):AssemblyFrame {
    // Columns: +X into the face is -Z, +Y (image left) is -X, +Z (image up) is +Y.
    return fromBasis(x, y, z, [0, 0, -1], [-1, 0, 0], [0, 1, 0]);
  }

  static function fromBasis(x:Float,
      y:Float,
      z:Float,
      ax:Array<Float>,
      ay:Array<Float>,
      az:Array<Float>):AssemblyFrame {
    final m00 = ax[0];
    final m10 = ax[1];
    final m20 = ax[2];
    final m01 = ay[0];
    final m11 = ay[1];
    final m21 = ay[2];
    final m02 = az[0];
    final m12 = az[1];
    final m22 = az[2];
    final trace = m00 + m11 + m22;
    var qx = 0.0;
    var qy = 0.0;
    var qz = 0.0;
    var qw = 1.0;
    if (trace > 0) {
      final s = 2 * Math.sqrt(trace + 1);
      qw = s / 4;
      qx = (m21 - m12) / s;
      qy = (m02 - m20) / s;
      qz = (m10 - m01) / s;
    } else if (m00 > m11 && m00 > m22) {
      final s = 2 * Math.sqrt(1 + m00 - m11 - m22);
      qw = (m21 - m12) / s;
      qx = s / 4;
      qy = (m01 + m10) / s;
      qz = (m02 + m20) / s;
    } else if (m11 > m22) {
      final s = 2 * Math.sqrt(1 + m11 - m00 - m22);
      qw = (m02 - m20) / s;
      qx = (m01 + m10) / s;
      qy = s / 4;
      qz = (m12 + m21) / s;
    } else {
      final s = 2 * Math.sqrt(1 + m22 - m00 - m11);
      qw = (m10 - m01) / s;
      qx = (m02 + m20) / s;
      qy = (m12 + m21) / s;
      qz = s / 4;
    }
    return AssemblyFrame(x, y, z, qx, qy, qz, qw);
  }
}
