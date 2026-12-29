import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertStages;
import materia.casting.InsertStages.InsertStage;
import materia.machine.assembly.MachineAssembly;
import materia.machine.design.DesignRequirement;
import materia.machine.milling.MillRailFasteners;
import materia.machine.milling.MillRailPlacement;
import materia.machine.structural.AssemblyDesignChecks;

class RailSeatTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  public static function main():Void {
    final larger = materia.machine.motion.LinearRail.metric("HGH25CA", 400, materia.machine.motion.LinearRail.MEASURED);
    final drilling = larger.mountingHole();
    check(drilling != null
      && drilling.diameter == 7 && drilling.counterboreDiameter == 11 && drilling.counterboreDepth == 9,
      "current HG family exposes its existing pinned drilling geometry");
    check(larger.mountingThread().designation == "M6" && larger.mountingThread().internal,
      "the rail table's mounting bolt produces a typed source thread");
    final frame = MillProject.smallFrame();
    final assembly = MachineAssembly();
    assembly.include("frame", frame);
    final xyAxis = frame.xyAxis;
    final zAxis = frame.zAxis;
    if (xyAxis == null || zAxis == null) throw "Missing mill frame axes";
    final groups = [
      {name: "xyStage",
        foundation: frame.base, prefix: "frame/base", rails: MillRailPlacement.y(xyAxis.guided())},
      {name: "zAxis", foundation: frame.column, prefix: "frame/column", rails: MillRailPlacement.z(zAxis)}
    ];
    for (group in groups) {
      final rails = MachineAssembly();
      for (placed in group.rails) rails.addComponent(placed.memberId, placed.rail, placed.pose);
      assembly.include(group.name, rails);
      MillRailFasteners.install(assembly, group.foundation, group.prefix, frame.casting.anchorRule.screwLengthsMm);
    }
    final poses = assembly.solvedPoses();
    var count = 0;
    for (group in groups) {
      for (location in group.foundation.insertLocations()) {
        final spec = location.part.insertSpec();
        final manufacturing = switch spec.origin {
          case Fabricated(plan):
            plan;
          case Catalogue(_):
            continue;
        };
        final raw = InsertStages.holes(spec, InsertStage.BeforeCasting);
        for (requirement in manufacturing.mountingRequirements) {
          count++;
          check(!raw.any(hole -> hole.id == requirement.holeId),
            "unresolved pre-cast budget schedules transfer drilling without a raw bore");
          final members = assembly.components().filter(member -> member.id == requirement.componentPath);
          final rail = cast(members[0].component, materia.machine.motion.LinearRail);
          final id = MillRailFasteners.idFor(location.id, requirement.holeId);
          final componentPose = poses.get(requirement.componentPath);
          final idPose = poses.get(id);
          if (componentPose == null || idPose == null) throw "Missing rail fastener poses";
          final local = F.compose(F.inverse(componentPose), idPose);
          final geometry = rail.mountingHole();
          final connector = rail.connector(requirement.connectorId).frame;
          check(geometry != null && Math.abs(local.y + geometry.counterboreDepth) < 1e-7
            && Math.abs(local.x - connector.x) < 1e-7 && Math.abs(local.z - connector.z) < 1e-7,
            "every real screw seats at its actual rail counterbore");
          final report = materia.tooling.casting.InsertManufacturingPlan.build({
            id: location.id,
            body: spec.body,
            holes: spec.holes,
            origin: spec.origin,
            anchorage: spec.anchorage,
            interfaces: spec.interfaces,
            pose: location.pose,
            role: cast(location.part.parameterToken("role"), materia.casting.InsertSpec.InsertRole),
            label: location.part.parameterToken("label"),
            finish: cast(location.part.parameterToken("finish"), materia.casting.InsertSpec.InsertFinish),
            positionTolerance: location.part.parameterNumber("positionTolerance"),
            material: location.part.insertMaterial()
          });
          check(report.holeBudgets.count(budget -> budget.holeId == requirement.holeId && budget.status == "pending"
            && budget.route == materia.casting.InsertManufacturing.InsertHoleRoute.TransferAfterCasting) == 1,
            "each hole reports its pending budget and explicit transfer route");
        }
      }
    }
    check(count > 0, "production guide seats derive real mounting patterns");
    final declarations = assembly.designRequirements().filter(requirement -> switch requirement {
      case Coaxial(_, _, _, _):
        true;
      default:
        false;
    });
    check(declarations.length == 2 * count, "every screw has rail-axis and source-seat coaxial requirements");
    final diagnostics = AssemblyDesignChecks.check(assembly);
    check(!diagnostics.hasErrors(),
      "actual rail and source interfaces: " + diagnostics.items.map(item -> item.message).join("; "));
    final restored = MachineAssembly.decode(assembly.encode(), materia.machine.milling.MillingComponents.registry());
    check(restored.encode() == assembly.encode(),
      "coaxial requirements and source routing round trip in assembly schema 23");

    final location = frame.base.insertLocations().filter(row -> switch row.part.insertSpec().origin {
      case Fabricated(plan):
        plan.mountingRequirements.length > 0;
      case Catalogue(_):
        false;
    })[0];
    final spec = location.part.insertSpec();
    final manufacturing = switch spec.origin {
      case Fabricated(plan):
        plan;
      default:
        throw "Made seat expected";
    };
    final requirement = manufacturing.mountingRequirements[0];
    final boltId = MillRailFasteners.idFor(location.id, requirement.holeId);
    final bolt = assembly.components().filter(member -> member.id == boltId)[0].component;
    final locationPose = poses.get("frame/base/" + location.id);
    final boltPose = poses.get(boltId);
    if (locationPose == null || boltPose == null) throw "Missing seat bolt poses";
    final relative = F.compose(F.inverse(locationPose), boltPose);
    for (tilt in [false, true]) {
      final bad = MachineAssembly();
      bad.addComponent("steel", location.part);
      final baseRot = F.identity();
      final rotation:AssemblyFrame = AssemblyFrame(baseRot.x, baseRot.y, baseRot.z,
        Math.sin(0.00005), baseRot.qy, baseRot.qz, Math.cos(0.00005));
      final changed = tilt ? F.compose(relative, rotation) : F.compose(F.translation(1, 0, 0), relative);
      bad.addComponent("screw", bolt, changed);
      bad.addDesignRequirement(Coaxial("deliberate-misalignment",
        {member: "screw", feature: "head"},
        {member: "steel", feature: requirement.holeId},
        1e-6));
      final failed = AssemblyDesignChecks.check(bad);
      check(failed.items.count(item -> item.code == "design.fastener-axis"
        && item.subject == "deliberate-misalignment") == 1,
        tilt ? "small angular mismatch is caught independently" : "real screw displacement is caught independently");
    }
    println('RailSeatTests: $assertions assertions passed; $count connector-derived service screws');
  }
}
