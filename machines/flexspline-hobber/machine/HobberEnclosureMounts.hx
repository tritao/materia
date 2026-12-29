import hobber.HobberSkeleton;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.MachineAssembly;
import materia.machine.enclosure.GeneratedEnclosure;
import materia.machine.structural.BlockBracket;

/** Four dry-side mounting envelopes. Fastener sizing and insert retention are fabrication work. */
class HobberEnclosureMounts {
  public static function install(assembly:MachineAssembly, shell:GeneratedEnclosure, skeleton:HobberSkeleton):Void {
    assembly.group(HobberCell.shellGroup("frame/Base outriggers"));
    final poses = assembly.solvedPoses();
    final l = shell.layout;
    final root = "enclosure/frame/post00";
    var index = 0;
    for (seat in skeleton.enclosureSeats()) {
      final parent = "machine/bed/" + seat.id;
      final pad = poses.get(parent);
      if (pad == null) throw "Missing enclosure foundation insert " + parent;
      final face = F.compose(pad, assembly.memberConnectorFrame(parent, "top"));
      final side = face.x < l.centreX() ? -1 : 1;
      final outer = side < 0 ? l.lowX - 40 : l.highX + 40;
      final reach = Math.abs(outer - face.x);
      if (reach <= 10) throw "Frame support needs space outside the casting";
      // Local X points outwards, Y along the side, Z upwards. Top meets the lower extrusion underside.
      final top = l.input.floorZ - 40 - face.z;
      final pose = F.fromRotationMatrix(face.x,
        face.y,
        face.z,
        [side, 0, 0, 0, side, 0, 0, 0, 1]);
      final id = "enclosureBaseMount" + index;
      final part = BlockBracket("enclosure dry-side outrigger",
        [{min: [0.0, -40, -40], max: [10.0, 40, top]}, {min: [10.0, -40, top - 10], max: [reach, 40, top]}],
        "steel");
      assembly.addComponent(id, part, pose);
      assembly.addMemberConnector(id, "casting", F.compose(F.inverse(pose), face));
      assembly.addMate("enclosure-base-pad-" + index, "fixed", parent, "top", id, "casting");
      final contact = F.translation(side < 0 ? l.lowX - 20 : l.highX + 20, face.y, l.input.floorZ - 40);
      assembly.addMemberConnector(id, "frame", F.compose(F.inverse(pose), contact));
      final rootPose = poses.get(root);
      if (rootPose == null) throw "Missing pose for " + root;
      assembly.addMemberConnector(root, "baseMount" + index, F.compose(F.inverse(rootPose), contact));
      if (index == 0) assembly.addMate("enclosure-frame-base", "fixed", id, "frame", root, "baseMount" + index);
      else assembly.addConstraint("enclosure-frame-base-" + index,
        "fixed",
        id,
        "frame",
        root,
        "baseMount" + index,
        0.01);
      index++;
    }
  }
}
