package materia.machine.milling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.design.DesignInterfaces;
import materia.machine.design.DesignRequirement;
import materia.machine.motion.LinearRail;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.structural.MineralFoundation;

/** Install real service screws from the actual placed rail and steel interfaces.
 * Numerical engagement uses the same source policy as fixtures and anchors.
 */
class MillRailFasteners {
  public static function install(assembly:MachineAssembly,
      foundation:MineralFoundation,
      prefix:String,
      preferredLengths:Array<Float>):Void {
    final poses = assembly.solvedPoses();
    final members:Map<String, materia.machine.component.MachineComponent> = [];
    for (member in assembly.components()) members.set(member.id, member.component);
    for (location in foundation.insertLocations()) {
      final spec = location.part.insertSpec();
      final manufacturing = switch spec.origin {
        case Fabricated(plan):
          plan;
        case Catalogue(_):
          continue;
      };
      final target = prefix + "/" + location.id;
      for (requirement in manufacturing.mountingRequirements) {
        final rail = members.get(requirement.componentPath) as? LinearRail
          ?? throw Exception("Source mounting rail is absent: " + requirement.componentPath);
        final pathParts = requirement.componentPath.split("/");
        final localId = pathParts[pathParts.length - 1];
        if (MillRailPlacement.fingerprint(rail,
          localId) != requirement.componentFingerprint) {
          throw "Placed rail differs from source hole provenance: "
            + target + "/" + requirement.holeId;
        }
        final geometry = rail.mountingHole();
        if (geometry == null) throw "Rail counterbore geometry is unsupported: " + requirement.componentPath;
        final localSeat = F.compose(rail.connector(requirement.connectorId).frame,
          F.translation(0, -geometry.counterboreDepth, 0));
        final railPose = poses.get(requirement.componentPath);
        if (railPose == null) throw "Missing solved pose for " + requirement.componentPath;
        final seat = F.compose(railPose, localSeat);
        final targetPart = members.get(target);
        final facet = targetPart == null ? null : DesignInterfaces.of(targetPart);
        if (facet == null) throw "Source steel interface is absent: " + target;
        final hole = facet.hole(requirement.holeId);
        final targetPose = poses.get(target);
        if (targetPose == null) throw "Missing solved pose for " + target;
        final holePose = F.compose(targetPose, hole.frame);
        final bolt = select(target + "/" + hole.id, rail, seat, hole, holePose, preferredLengths);
        final id = idFor(location.id, hole.id);
        final seatId = materia.tooling.ToolingIds.derive("rail-seat-", hole.id);
        assembly.addMemberConnector(requirement.componentPath, seatId, localSeat);
        assembly.addComponent(id, bolt);
        assembly.addMate("fix-" + id, "fixed", requirement.componentPath, seatId, id, "head");
        assembly.addDesignRequirement(Coaxial("seat-" + id,
          {member: id, feature: "head"},
          {member: target, feature: hole.id},
          1e-6));
        assembly.addDesignRequirement(Coaxial("rail-" + id,
          {member: id, feature: "head"},
          {member: requirement.componentPath, feature: requirement.connectorId},
          1e-6));
      }
    }
  }

  public static function idFor(insertId:String,
      holeId:String):String return materia.tooling.ToolingIds.derive("rail-bolt-",
    insertId,
    "-" + holeId);

  static function select(id:String,
      rail:LinearRail,
      seat:AssemblyFrame,
      hole:materia.machine.design.DesignInterfaces.HoleInterface,
      holePose:AssemblyFrame,
      preferredLengths:Array<Float>):SocketHeadCapScrew return materia.machine.structural.MountServiceScrews.select(id,
    materia.machine.structural.MountedElement.of(rail),
    seat,
    hole,
    holePose,
    preferredLengths);

}
