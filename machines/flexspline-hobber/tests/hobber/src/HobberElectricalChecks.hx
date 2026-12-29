import hobber.HobberElectricalPanel;
import hobber.HobberSkeleton;
import materia.machine.assembly.PosedParts;

/** Geometric rack support and mounting checks; generic device mounting holes remain unspecified. */
class HobberElectricalChecks {
  public static function run(machine:FlexsplineHobber):Void {
    final members = machine.components();
    final poses = machine.solvedPoses();
    final cache = PosedParts();
    try {
      final rack = [for (m in members) if (m.id == "electricalPanel") m][0];
      final rackPose = poses.get(rack.id);
      if (rackPose == null) throw "Missing electricalPanel pose";
      final rackBox = cache.box(rack.component, rackPose);
      if (Math.abs(rackBox.minZ) > 1e-6) throw "Electrical stand is not on the machine floor datum";
      final panel = HobberSkeleton.reference().electricalPanelPose();
      var count = 0;
      final devices = [for (m in members) if (m.id == "powerSupply"
        || m.id == "supply48" || m.id == "bissMaster" || m.id.endsWith("-driver")) m];
      for (m in devices) {
        // The rack stands free in the machine frame (`HobberSkeleton.electricalPanelPose`), so its devices are compared there too.
        final pose = poses.get(m.id);
        if (pose == null) throw "Missing device pose " + m.id;
        final b = cache.box(m.component, pose);
        if (Math.abs(b.maxY - (panel.y - 10)) > 1e-6) throw '${m.id} mounting face does not meet the backplate';
        if (b.minX < panel.x - 210 || b.maxX > panel.x + 210 || b.minZ < panel.z + 20
          || b.maxZ > panel.z + HobberElectricalPanel.ELECTRICAL_HEIGHT) {
          throw '${m.id} extends beyond the supported backplate area';
        }
        final overlap = cache.overlap(m.component, pose, rack.component, rackPose);
        if (overlap > 0.001) throw '${m.id} penetrates the backplate/stand by $overlap mm3';
        for (other in devices) {
          if (other.id != m.id) {
            final otherPose = poses.get(other.id);
            if (otherPose == null) throw "Missing device pose " + other.id;
            if (cache.overlap(m.component,
              pose,
              other.component,
              otherPose) > 0.001) {
              throw 'Electrical items overlap: ${m.id} and ${other.id}';
            }
          }
        }
        count++;
      }
      if (count
        != 8) {
        throw "Electrical layout must mount the rectifier, the 48 V supply, the BiSS master and five drives (A has its own amplifier)";
      }
      cache.close();
      println("Electrical rack: floor support and eight flush, non-overlapping device mounts passed");
    } catch (error:Exception) {
      cache.close();
      throw error;
    }
  }
}
