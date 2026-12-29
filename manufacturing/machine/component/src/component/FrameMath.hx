package materia.machine.component;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.collections.ReadonlyArray;

/** Pure assembly-frame helpers shared across component, power, transmission, and assembly packages. */
class FrameMath {
  /** Frame whose local +Y points along `up` and local +Z along `along`: perpendicular unit vectors. */
  public static function orient(x:Float, y:Float, z:Float, up:ReadonlyArray<Float>, along:Array<Float>):AssemblyFrame {
    final xx = up[1] * along[2] - up[2] * along[1];
    final xy = up[2] * along[0] - up[0] * along[2];
    final xz = up[0] * along[1] - up[1] * along[0];
    return AssemblyFrames.fromRotationMatrix(x, y, z, [xx, up[0], along[0], xy, up[1], along[1], xz, up[2], along[2]]);
  }

  /** Canonical deterministic string key for an `AssemblyFrame` (used in revision fingerprints). */
  public static function frameKey(frame:AssemblyFrame):String {
    final number = ComponentNumberKey.encode;
    return [
      number(frame.x),
      number(frame.y),
      number(frame.z),
      number(frame.qx),
      number(frame.qy),
      number(frame.qz),
      number(frame.qw)
    ].join(",");
  }
}
