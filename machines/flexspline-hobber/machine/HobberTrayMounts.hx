import hobber.HobberSkeleton;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.MachineAssembly;
import materia.machine.enclosure.GeneratedEnclosure;
import materia.machine.enclosure.TrayClamp;
import materia.machine.standard.SocketHeadCapScrew;

/** Separate clamp/bolt occurrences, anchored to local steel inserts rather than through the laminate. */
class HobberTrayMounts {
  public static function install(assembly:MachineAssembly, _shell:GeneratedEnclosure, skeleton:HobberSkeleton):Void {
    final poses = assembly.solvedPoses();
    final casting = poses.get("machine/bed/casting");
    var i = 0;
    if (casting == null) throw "Missing pose for machine/bed/casting";
    final tablePlate = poses.get("machine/bed/tablePlate");
    if (tablePlate == null) throw "Missing pose for machine/bed/tablePlate";
    // Group the clamps by the bed edge they hold: the two ends are named by the table they face (the column runs at the
    // other end), the long sides by the scene axis they face.
    final tableX = F.compose(F.inverse(casting), tablePlate).x;
    for (row in skeleton.trayClampSeats()) {
      final parent = "machine/bed/" + row.id;
      final parentPose = poses.get(parent);
      if (parentPose == null) throw "Missing pose for " + parent;
      final seat = F.compose(parentPose, assembly.memberConnectorFrame(parent, "top"));
      final out = Math.abs(row.pose.y) > 300 ? F.transformVector(casting,
        0, row.pose.y < 0 ? -1 : 1, 0) : F.transformVector(casting,
        row.pose.x < 0 ? -1 : 1,
        0,
        0);
      final pose = F.fromRotationMatrix(seat.x, seat.y, seat.z, [out.x, -out.y, 0, out.y, out.x, 0, 0, 0, 1]);
      final edge = if (Math.abs(row.pose.y) > 300)(if (Math.abs(out.x) > Math.abs(out.y))
        (if (out.x < 0) "-X side" else "+X side") else if (out.y < 0) "-Y side" else "+Y side")
        else if ((row.pose.x < 0) == (tableX < 0)) "Table end" else "Column end";
      assembly.group(HobberCell.shellGroup("Floor tray/Clamps/" + edge));
      final height = row.clampHeight ?? materia.machine.enclosure.TraySeat.TOP;
      final id = "enclosureTrayClamp" + i;
      final bolt = "enclosureTrayBolt" + i;
      final clamp = TrayClamp(height);
      final screw = SocketHeadCapScrew.metric("M6",
        height > 11 ? 35 : 30);
      assembly.addComponent(id, clamp, pose);
      assembly.addMemberConnector(id, "seat", F.compose(F.inverse(pose), seat));
      assembly.addMate("tray-clamp-seat-" + i, "fixed", parent, "top", id, "seat");
      assembly.addComponent(bolt, screw, F.compose(pose, F.translation(0, 0, height + 4)));
      assembly.addMate("tray-clamp-bolt-" + i, "fixed", id, "head", bolt, "head");
      i++;
    }
  }
}
