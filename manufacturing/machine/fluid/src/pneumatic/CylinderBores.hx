package materia.machine.fluid.pneumatic;

import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;

/** The void a fluid-power cylinder's barrel is bored with, along +Z from its base at 0. */
class CylinderBores {
  /**
   * The piston bore of `bore` between the end caps (`cap` long at each end of a `length` barrel) and the rod bearing of
   * `rodBore` through the head cap, standing `overrun` past the head so the cut leaves it open.
   */
  public static function record(b:DocumentBuilder, bore:Float, rodBore:Float, cap:Float, length:Float,
      overrun:Float):Feature
    return Outline(0, cap).line(bore / 2, cap).line(bore / 2, length - cap).line(rodBore / 2,
      length - cap).line(rodBore / 2, length + overrun)
      .line(0, length + overrun).close().turned(b);
}
