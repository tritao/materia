package hobber;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.BoltedFace;

/**
 * The guide-block land a made part offers a linear-rail block: the bolted face `JointFasteners` derives the block's screws,
 * holes and counterbores from. Parts now record their shapes (`MachineComponent.record`); only these interfaces stay shared.
 */
class HobberPartGeometry {
  /** The face a guide block is bolted to, at `frame` (origin on the land, +Z into the part, +X along the rail): clampedToSuit, the pocket from the far side leaving `sole` under the heads. */
  public static function blockFaceAt(id:String, frame:AssemblyFrame, block:materia.machine.motion.LinearRailBlock,
      thickness:Float, sole:Float):BoltedFace {
    final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get(block.spec.blockMountThread);
    final side = Math.max(block.spec.blockHoleSpacingAcross, block.spec.blockHoleSpacingAlong) + 4 * screw.diameter;
    return BoltedFace.clampedToSuit(id, frame, side, side, screw.clearanceMedium, sole, {
      size: block.spec.blockMountThread,
      recess: {diameter: screw.headDiameter + 2, depth: thickness - sole}
    });
  }
}
