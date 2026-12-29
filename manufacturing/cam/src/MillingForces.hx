package materia.cam;

import materia.toolpath.tool.Tool;

/** Cutting forces of milling, estimated from the chip section each tooth removes. */
class MillingForces {
  /**
   * The peak tangential force of one tooth taking the full depth of cut, in newtons:
   * Fc = kc · ap · fz, with kc the material's specific cutting force in N/mm², ap the depth of cut
   * and fz the feed per tooth, both in mm. A tooth never removes a thicker chip than fz, so this
   * bounds the tangential force of every tooth in a pass at that depth.
   */
  public static function peakToothForce(specificCuttingForce:Float,
      tool:Tool,
      feed:Float,
      spindleRpm:Float,
      depth:Float):Float {
    if (!(specificCuttingForce > 0) || !Math.isFinite(specificCuttingForce) || !(feed > 0) || !Math.isFinite(feed)
      || !(spindleRpm > 0) || !Math.isFinite(spindleRpm) || !(depth > 0) || !Math.isFinite(depth)) {
      throw "Milling force needs a positive specific cutting force, feed, spindle speed and depth";
    }
    if (tool.flutes < 1) throw 'Milling force needs the flute count of tool ${tool.number}';
    final feedPerTooth = feed * 1000 / (spindleRpm / 60 * tool.flutes);
    return specificCuttingForce * depth * 1000 * feedPerTooth;
  }
}
