import machinekit.assembly.MachineAssembly;
import machinekit.design.DesignRequirement;
import machinekit.milling.MillRailFasteners;
import machinekit.milling.MillRailPlacement;
import machinekit.structural.AssemblyDesignChecks;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertStages;
import materia.casting.InsertStages.InsertStage;

class RailSeatTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  public static function main():Void {
    var larger = machinekit.motion.LinearRail.metric("HGH25CA", 400, machinekit.motion.LinearRail.MEASURED);
    var drilling = larger.mountingHole();
    check(drilling != null
      && drilling.diameter == 7 && drilling.counterboreDiameter == 11 && drilling.counterboreDepth == 9,
      "current HG family exposes its existing pinned drilling geometry");
    check(larger.mountingThread().designation == "M6" && larger.mountingThread().internal,
      "the rail table's mounting bolt produces a typed source thread");
    var frame = MillProject.smallFrame();
    var assembly = new MachineAssembly();
    assembly.include("frame", frame);
    var xyAxis = frame.xyAxis, zAxis = frame.zAxis;
    if (xyAxis == null || zAxis == null) throw "Missing mill frame axes";
    var groups = [
      {name: "xyStage",
        foundation: frame.base, prefix: "frame/base", rails: MillRailPlacement.y(xyAxis.guided())},
      {name: "zAxis", foundation: frame.column, prefix: "frame/column", rails: MillRailPlacement.z(zAxis)}
    ];
    for (group in groups) {
      var rails = new MachineAssembly();
      for (placed in group.rails) rails.addComponent(placed.memberId, placed.rail, placed.pose);
      assembly.include(group.name, rails);
      MillRailFasteners.install(assembly, group.foundation, group.prefix, frame.casting.anchorRule.screwLengthsMm);
    }
    var poses = assembly.solvedPoses(), count = 0;
    for (group in groups) {
      for (location in group.foundation.insertLocations()) {
        var spec = location.part.insertSpec();
        var manufacturing = switch spec.origin {
          case Fabricated(plan):
            plan;
          case Catalogue(_):
            continue;
        };
        var raw = InsertStages.holes(spec, InsertStage.BeforeCasting);
        for (requirement in manufacturing.mountingRequirements) {
          count++;
          check(!raw.any(hole -> hole.id == requirement.holeId),
            "unresolved pre-cast budget schedules transfer drilling without a raw bore");
          var members = assembly.components().filter(member -> member.id == requirement.componentPath);
          var rail = cast(members[0].component, machinekit.motion.LinearRail);
          var id = MillRailFasteners.idFor(location.id, requirement.holeId);
          var componentPose = poses.get(requirement.componentPath), idPose = poses.get(id);
          if (componentPose == null || idPose == null) throw "Missing rail fastener poses";
          var local = F.compose(F.inverse(componentPose), idPose);
          var geometry = rail.mountingHole(), connector = rail.connector(requirement.connectorId).frame;
          check(geometry != null && Math.abs(local.y + geometry.counterboreDepth) < 1e-7
            && Math.abs(local.x - connector.x) < 1e-7 && Math.abs(local.z - connector.z) < 1e-7,
            "every real screw seats at its actual rail counterbore");
          var report = materia.tooling.casting.InsertManufacturingPlan.build({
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
    var declarations = assembly.designRequirements().filter(requirement -> switch requirement {
      case Coaxial(_, _, _, _):
        true;
      default:
        false;
    });
    check(declarations.length == 2 * count, "every screw has rail-axis and source-seat coaxial requirements");
    var diagnostics = AssemblyDesignChecks.check(assembly);
    check(!diagnostics.hasErrors(),
      "actual rail and source interfaces: " + diagnostics.items.map(item -> item.message).join("; "));
    var restored = MachineAssembly.decode(assembly.encode(), machinekit.milling.MillingComponents.registry());
    check(restored.encode() == assembly.encode(),
      "coaxial requirements and source routing round trip in assembly schema 23");

    var location = frame.base.insertLocations().filter(row -> switch row.part.insertSpec().origin {
      case Fabricated(plan):
        plan.mountingRequirements.length > 0;
      case Catalogue(_):
        false;
    })[0];
    var spec = location.part.insertSpec(), manufacturing = switch spec.origin {
      case Fabricated(plan):
        plan;
      default:
        throw "Made seat expected";
    };
    var requirement = manufacturing.mountingRequirements[0];
    var boltId = MillRailFasteners.idFor(location.id, requirement.holeId);
    var bolt = assembly.components().filter(member -> member.id == boltId)[0].component;
    var locationPose = poses.get("frame/base/" + location.id), boltPose = poses.get(boltId);
    if (locationPose == null || boltPose == null) throw "Missing seat bolt poses";
    var relative = F.compose(F.inverse(locationPose), boltPose);
    for (tilt in [false, true]) {
      var bad = new MachineAssembly();
      bad.addComponent("steel", location.part);
      var baseRot = F.identity();
      var rotation:AssemblyFrame = new AssemblyFrame(baseRot.x, baseRot.y, baseRot.z,
        Math.sin(0.00005), baseRot.qy, baseRot.qz, Math.cos(0.00005));
      var changed = tilt ? F.compose(relative, rotation) : F.compose(F.translation(1, 0, 0), relative);
      bad.addComponent("screw", bolt, changed);
      bad.addDesignRequirement(Coaxial("deliberate-misalignment",
        {member: "screw", feature: "head"},
        {member: "steel", feature: requirement.holeId},
        1e-6));
      var failed = AssemblyDesignChecks.check(bad);
      check(failed.items.count(item -> item.code == "design.fastener-axis"
        && item.subject == "deliberate-misalignment") == 1,
        tilt ? "small angular mismatch is caught independently" : "real screw displacement is caught independently");
    }
    println('RailSeatTests: $assertions assertions passed; $count connector-derived service screws');
  }
}
