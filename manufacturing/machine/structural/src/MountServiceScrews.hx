package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.Diagnostics;
import materia.machine.design.DesignChecks;
import materia.machine.standard.PropertyClass;
import materia.machine.standard.SocketHeadCapScrew;

/** One engagement/counterbore/coaxial selection for all mounted elements. */
class MountServiceScrews {
  public static function select(id:String,
      element:MountedElement,
      seat:AssemblyFrame,
      hole:materia.machine.design.DesignInterfaces.HoleInterface,
      holePose:AssemblyFrame,
      preferredLengths:Array<Float>):SocketHeadCapScrew {
    final thread = hole.thread;
    if (thread == null) throw "Element mounting needs a source steel thread: " + id;
    final lengths = preferredLengths.copy();
    std.Comparison.sort(lengths);
    for (length in lengths) {
      if (!Math.isFinite(length) || length <= 0) throw "Invalid preferred service screw length";
      final screw = SocketHeadCapScrew.metric(thread.spec.designation, length, PropertyClass.Steel88);
      final geometry = element.bore;
      if (geometry == null || screw.spec.headDiameter > geometry.counterboreDiameter
        || screw.spec.headHeight > geometry.counterboreDepth || screw.diameter
        > geometry.diameter) {
        throw "Element mounting screw does not fit the declared bore and counterbore: " + id;
      }
      if (!screw.thread.matches(thread.spec)
        || !screw.thread.matches(element.thread)) {
        throw "Element and receiver threads differ: " + id;
      }
      final pose = F.compose(seat, F.inverse(screw.connector("head").frame));
      final bearing = F.compose(pose, screw.bearingFrame());
      final axis = F.transformVector(bearing, 0, 0, 1);
      final grip = (holePose.x
        - bearing.x) * axis.x + (holePose.y - bearing.y) * axis.y + (holePose.z - bearing.z) * axis.z;
      if (grip <= 0) throw "Element screw has no positive grip: " + id;
      final checks = Diagnostics();
      DesignChecks.coaxial(checks, id, bearing, holePose, 1e-6);
      DesignChecks.blindFastener(checks, id, {
        length: length,
        grip: grip,
        threadDepth: thread.usableDepth,
        cylindricalDrillDepth: thread.cylindricalDepth,
        drillTip: thread.point,
        thickness: thread.stock,
        minEngagement: thread.minEngagement,
        minTipGap: thread.minTipGap,
        minBack: thread.minBack,
        reliefStart: hole.relief?.start
      });
      if (length - screw.threadLength > grip + 1e-6) {
        checks.error("design.unthreaded-shank",
          id,
          "Unthreaded shank enters the insert thread");
      }
      if (!checks.hasErrors()) return screw;
    }
    throw "No preferred element screw satisfies source engagement, tip gap and back wall: " + id;
  }
}
